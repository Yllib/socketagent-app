import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../main.dart' show routeObserver;
import '../services/chat_provider.dart';
import '../services/desktop_shortcuts.dart';
import '../services/desktop_workspace_controller.dart';
import '../widgets/computer_access_dialog.dart';
import '../widgets/device_approval_dialog.dart';
import '../widgets/desktop_chat_tabs.dart';
import '../widgets/desktop_split_view.dart';
import '../widgets/pause_while_hidden.dart';
import '../services/connection_manager.dart';
import '../services/update_service.dart';
import '../services/websocket_service.dart';
import '../models/notification_navigation.dart';
import 'sessions_screen.dart';
import 'tasks/tasks_screen.dart';
import 'computers/backend_auth.dart' show showBackendSignIn;
import 'computers/computers_screen.dart';
import 'connect_computer_screen.dart' show ComputerInstallScreen;
import '../platform/web_install.dart';
import 'settings/account_pin_dialogs.dart';
import 'settings/settings_v2_screen.dart';
import 'paywall_screen.dart';
import 'package:app/platform/app_platform.dart';

class MainShellScreen extends StatefulWidget {
  const MainShellScreen({super.key, this.initialIndex = 0});

  final int initialIndex;

  @override
  State<MainShellScreen> createState() => MainShellScreenState();
}

class MainShellScreenState extends State<MainShellScreen>
    with RouteAware, WidgetsBindingObserver {
  static const sessionsIndex = 0;
  static const scheduledTasksIndex = 1;
  static const computersIndex = 2;
  static const settingsIndex = 3;
  static const _updateCheckInterval = Duration(minutes: 5);
  static const _foregroundUpdateThrottle = Duration(minutes: 1);
  late int _currentIndex;
  DesktopWorkspaceController? _desktopController;
  bool _desktopRouteVisible = true;
  StreamSubscription? _backendAuthRequiredSub;
  StreamSubscription? _pendingDeviceSub;
  StreamSubscription? _appWideAccessSub;
  StreamSubscription? _backendAuthResolvedSub;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>?
  _backendAuthSnackBar;
  String? _backendAuthSnackBarServerId;
  String? _backendAuthSnackBarBackend;
  Future<bool>? _paywallFuture;
  final UpdateService _updateService = UpdateService();
  final ValueNotifier<bool> _updateBannerDismissed = ValueNotifier(false);
  String? _dismissedUpdateVersion;
  DateTime? _lastUpdateCheckAt;
  Future<void>? _updateCheckInFlight;
  Timer? _updateCheckTimer;
  Timer? _scheduledTaskRefreshTimer;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex.clamp(0, settingsIndex).toInt();
    WidgetsBinding.instance.addObserver(this);
    if (AppPlatform.isWindows) {
      HardwareKeyboard.instance.addHandler(_handleDesktopShortcut);
    }
    _updateService.addListener(_onUpdateChange);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final provider = context.read<ChatProvider>();
      // Web: back from Google's sign-in page, started from Settings.
      unawaited(resumeGoogleSignIn(context, provider.account));
      _pendingDeviceSub = provider.pendingDeviceEvents.listen((pending) {
        if (!mounted) return;
        showDeviceApprovalDialog(context, pending);
      });
      // Requests that arrived before this screen was listening, such as a
      // notice fetched during a cold start from a notification.
      for (final pending in provider.takeUnpromptedPendingDevices()) {
        showDeviceApprovalDialog(context, pending);
      }
      // Approval cards from AI clients, which belong to no chat.
      _appWideAccessSub = provider.appWideAccessEvents.listen((card) {
        if (!mounted) return;
        showComputerAccessDialog(context, card);
      });
      for (final card in provider.takeUnpromptedAppWideAccess()) {
        showComputerAccessDialog(context, card);
      }
      _backendAuthRequiredSub = provider.backendAuthRequiredEvents.listen((
        event,
      ) {
        if (!mounted) return;
        final isMcp = event['authScope']?.toString() == 'mcp';
        final backend = isMcp
            ? (event['mcpServerName']?.toString() ?? 'Connected app')
            : switch (event['backend']?.toString()) {
                'codex' => 'OpenAI',
                'gemini' => 'Google',
                _ => 'Backend',
              };
        _backendAuthSnackBar?.close();
        _backendAuthSnackBarServerId = event['serverId']?.toString();
        _backendAuthSnackBarBackend = event['backend']?.toString();
        final controller = ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$backend sign-in required'),
            action: SnackBarAction(
              label: isMcp ? 'Settings' : 'Sign in',
              onPressed: () {
                if (!mounted) return;
                final serverId = event['serverId']?.toString() ?? '';
                if (!isMcp && serverId.isNotEmpty) {
                  showBackendSignIn(
                    context,
                    provider,
                    serverId,
                    event['backend']?.toString() == 'gemini'
                        ? 'gemini'
                        : 'codex',
                    force: true,
                  );
                  return;
                }
                setState(() => _currentIndex = settingsIndex);
              },
            ),
          ),
        );
        _backendAuthSnackBar = controller;
        controller.closed.whenComplete(() {
          if (!identical(_backendAuthSnackBar, controller)) return;
          _backendAuthSnackBar = null;
          _backendAuthSnackBarServerId = null;
          _backendAuthSnackBarBackend = null;
        });
      });
      _backendAuthResolvedSub = provider.backendAuthResolvedEvents.listen((
        event,
      ) {
        if (!mounted || _backendAuthSnackBar == null) return;
        final serverId = event['serverId']?.toString();
        final backend = event['backend']?.toString();
        if (serverId != _backendAuthSnackBarServerId ||
            backend != _backendAuthSnackBarBackend) {
          return;
        }
        _backendAuthSnackBar?.close();
        _backendAuthSnackBar = null;
        _backendAuthSnackBarServerId = null;
        _backendAuthSnackBarBackend = null;
      });
      await provider.connectToServer();
      provider.refreshSubscriptionStatusIfStale();
      provider.requestSessionList();
      // Play builds ask Google Play; the rest read GitHub release metadata.
      unawaited(_checkForAppUpdate(force: true));
      _updateCheckTimer = Timer.periodic(
        _updateCheckInterval,
        (_) => unawaited(_checkForAppUpdate()),
      );
    });
  }

  Future<void> _checkForAppUpdate({bool force = false}) {
    final active = _updateCheckInFlight;
    if (active != null) return active;
    final lastCheck = _lastUpdateCheckAt;
    if (!force &&
        lastCheck != null &&
        DateTime.now().difference(lastCheck) < _foregroundUpdateThrottle) {
      return Future.value();
    }

    late final Future<void> check;
    check = _runAppUpdateCheck().whenComplete(() {
      if (identical(_updateCheckInFlight, check)) {
        _updateCheckInFlight = null;
      }
    });
    _updateCheckInFlight = check;
    return check;
  }

  Future<void> _runAppUpdateCheck() async {
    _lastUpdateCheckAt = DateTime.now();
    final result = await _updateService.checkForUpdate();
    if (!mounted || result?.updateAvailable != true) return;
    if (result!.latestVersion != _dismissedUpdateVersion) {
      _updateBannerDismissed.value = false;
    }
  }

  void _onUpdateChange() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppPlatform.isWindows && _desktopController == null) {
      _desktopController = context.read<DesktopWorkspaceController>();
      _desktopController!.addListener(_openDesktopConversation);
    }
    final route = ModalRoute.of(context);
    if (route != null) {
      routeObserver.subscribe(this, route);
    }
  }

  @override
  void dispose() {
    _desktopController?.removeListener(_openDesktopConversation);
    HardwareKeyboard.instance.removeHandler(_handleDesktopShortcut);
    WidgetsBinding.instance.removeObserver(this);
    _updateCheckTimer?.cancel();
    _scheduledTaskRefreshTimer?.cancel();
    _backendAuthRequiredSub?.cancel();
    _pendingDeviceSub?.cancel();
    _appWideAccessSub?.cancel();
    _backendAuthResolvedSub?.cancel();
    _updateService.removeListener(_onUpdateChange);
    _updateBannerDismissed.dispose();
    routeObserver.unsubscribe(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Returning from Android's package installer must re-read the running
      // version immediately so a completed install is not shown as pending.
      unawaited(_checkForAppUpdate(force: _updateService.hasDownloadedUpdate));
      if (_currentIndex == scheduledTasksIndex &&
          _scheduledTaskRefreshTimer == null) {
        _startScheduledTaskRefresh();
      }
    } else if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      // A window that only lost focus is still on screen, so keep polling.
      _scheduledTaskRefreshTimer?.cancel();
      _scheduledTaskRefreshTimer = null;
    }
  }

  /// Runs before focus dispatch. Ignored while a dialog, sheet, or pushed
  /// screen covers the shell, so those keep their own keys.
  bool _handleDesktopShortcut(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted || !_desktopRouteVisible) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    final shortcut = desktopShortcutFor(
      event.logicalKey,
      control: keyboard.isControlPressed,
      shift: keyboard.isShiftPressed,
      alt: keyboard.isAltPressed,
    );
    if (shortcut == null) return false;
    if (shortcut == DesktopShortcut.newSession &&
        _currentIndex == scheduledTasksIndex) {
      // The Tasks tab makes Ctrl+N a new task through its own focus handler.
      return false;
    }
    switch (shortcut) {
      case DesktopShortcut.textLarger:
      case DesktopShortcut.textSmaller:
      case DesktopShortcut.textReset:
        final scale = DesktopTextScale.step(switch (shortcut) {
          DesktopShortcut.textLarger => 1,
          DesktopShortcut.textSmaller => -1,
          _ => 0,
        });
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('Text size ${(scale * 100).round()}%'),
              duration: const Duration(seconds: 1),
            ),
          );
      case DesktopShortcut.find:
        if (_currentIndex != sessionsIndex ||
            !_desktopController!.hasConversation) {
          return false;
        }
        _desktopController!.sendShortcut(shortcut);
      case DesktopShortcut.closeTab:
        final tabs = _desktopController!.tabs;
        final tab = tabs.selectedTab;
        if (_currentIndex != sessionsIndex || tab == null) return false;
        tabs.close(tab);
      case DesktopShortcut.nextSession || DesktopShortcut.previousSession
          when _currentIndex == sessionsIndex &&
              _desktopController!.tabs.tabs.length > 1:
        // With tabs open, Ctrl+Tab moves between them.
        _desktopController!.tabs.cycle(
          shortcut == DesktopShortcut.nextSession ? 1 : -1,
        );
      default:
        _onTabChanged(sessionsIndex);
        _desktopController!.sendShortcut(shortcut);
    }
    return true;
  }

  void _openDesktopConversation() {
    if (!mounted) return;
    _onTabChanged(sessionsIndex);
    setState(() {});
  }

  @override
  void didPushNext() {
    if (AppPlatform.isWindows) setState(() => _desktopRouteVisible = false);
  }

  @override
  void didPopNext() {
    if (AppPlatform.isWindows) setState(() => _desktopRouteVisible = true);
    // Returning from HomeScreen — refresh sessions
    context.read<ChatProvider>().requestSessionList();
  }

  Future<bool> _showPaywall() async {
    final existing = _paywallFuture;
    if (existing != null) return existing;

    final future = _openPaywall();
    _paywallFuture = future;
    try {
      return await future;
    } finally {
      if (_paywallFuture == future) {
        _paywallFuture = null;
      }
    }
  }

  Future<bool> _openPaywall() async {
    final result = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const PaywallScreen()));
    final signedIn = result == true;
    if (signedIn && mounted) {
      context.read<ChatProvider>().connectToServer();
    }
    return signedIn;
  }

  /// Expose update service to child widgets
  UpdateService get updateService => _updateService;

  /// Listenable because the tabs showing the banner are const children that
  /// this state's rebuilds never reach.
  ValueListenable<bool> get updateBannerDismissed => _updateBannerDismissed;
  void dismissUpdateBanner() {
    _dismissedUpdateVersion = _updateService.updateInfo?.latestVersion;
    _updateBannerDismissed.value = true;
  }

  /// Check subscription — callable from child tabs via context.findAncestorStateOfType
  Future<bool> requireSubscription({String? serverId}) async {
    final provider = context.read<ChatProvider>();
    final mode = connectionModeForServerId(
      provider.serverConfigs,
      serverId,
      fallback: provider.connectionMode,
    );
    if (mode != ConnectionMode.relay) return true;
    if (provider.hasCachedRelayAccess) {
      provider.refreshSubscriptionStatusIfStale();
      return true;
    }
    return await _showPaywall();
  }

  /// The browser build's Install destination. It opens the install page
  /// instead of switching tabs, and is gone once the web app runs installed;
  /// Settings links the page there instead.
  static const _installIndex = 4;
  static final _showInstallTab = AppPlatform.isWeb && !WebInstall.installed;

  void _openInstall() => Navigator.of(context).push(
    MaterialPageRoute<bool>(builder: (_) => const ComputerInstallScreen()),
  );

  void _onTabChanged(int index) {
    if (index == _currentIndex) return;
    setState(() => _currentIndex = index);

    final provider = context.read<ChatProvider>();
    if (index == sessionsIndex) {
      _scheduledTaskRefreshTimer?.cancel();
      _scheduledTaskRefreshTimer = null;
      provider.requestSessionList();
    } else if (index == scheduledTasksIndex) {
      _startScheduledTaskRefresh();
    } else {
      _scheduledTaskRefreshTimer?.cancel();
      _scheduledTaskRefreshTimer = null;
    }
  }

  /// Switches to the Computers tab, for settings rows that summarize them.
  void showComputers() => _onTabChanged(computersIndex);

  void showNotificationParent(NotificationParentDestination destination) {
    _onTabChanged(
      destination == NotificationParentDestination.scheduledTasks
          ? scheduledTasksIndex
          : sessionsIndex,
    );
  }

  void _startScheduledTaskRefresh() {
    final provider = context.read<ChatProvider>();
    provider.requestScheduledTasks();
    _scheduledTaskRefreshTimer?.cancel();
    _scheduledTaskRefreshTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => provider.requestScheduledTasks(),
    );
  }

  Widget _desktopSessions() {
    final controller = _desktopController!;
    return DesktopSplitView(
      hasConversation: controller.hasConversation,
      openRevision: controller.revision,
      active: _currentIndex == sessionsIndex && _desktopRouteVisible,
      sidebar: const SessionsTab(sidebar: true),
      conversationBuilder: (context, visible, sidebarVisible, toggleSidebar) {
        if (!controller.hasConversation) {
          return const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.forum_outlined, size: 48),
                SizedBox(height: 16),
                Text('Choose a session', style: TextStyle(fontSize: 22)),
                SizedBox(height: 8),
                Text('Or start a new session from the sidebar.'),
              ],
            ),
          );
        }
        return DesktopChatTabs(
          tabs: controller.tabs,
          popouts: controller.popouts,
          visible: visible,
          sidebarVisible: sidebarVisible,
          onToggleSidebar: toggleSidebar,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _currentIndex == sessionsIndex,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          setState(() => _currentIndex = sessionsIndex);
        }
      },
      child: Scaffold(
        body: Row(
          children: [
            if (AppPlatform.isWindows) ...[
              Selector<ChatProvider, int>(
                selector: (_, provider) => provider.unreadScheduledTaskCount,
                builder: (context, unreadTasks, _) => NavigationRail(
                  minWidth: 76,
                  selectedIndex: _currentIndex,
                  onDestinationSelected: _onTabChanged,
                  labelType: NavigationRailLabelType.all,
                  leading: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Icon(Icons.computer, size: 32),
                  ),
                  destinations: [
                    const NavigationRailDestination(
                      icon: Icon(Icons.chat_bubble_outline),
                      label: Text('Sessions'),
                    ),
                    NavigationRailDestination(
                      icon: unreadTasks > 0
                          ? Badge(
                              label: Text('$unreadTasks'),
                              child: const Icon(Icons.schedule),
                            )
                          : const Icon(Icons.schedule),
                      label: const Text('Tasks'),
                    ),
                    const NavigationRailDestination(
                      icon: Icon(Icons.devices_outlined),
                      label: Text('Computers'),
                    ),
                    const NavigationRailDestination(
                      icon: Icon(Icons.settings_outlined),
                      label: Text('Settings'),
                    ),
                  ],
                ),
              ),
              const VerticalDivider(width: 1),
            ],
            Expanded(
              child: IndexedStack(
                index: _currentIndex,
                // IndexedStack keeps hidden children animating, so a
                // covered tab's spinners stop under its TickerMode.
                children: [
                  for (final (index, tab) in [
                    // The desktop tab holds the open chat beside the
                    // sidebar, so it keeps listening while covered.
                    if (AppPlatform.isWindows)
                      _desktopSessions()
                    else
                      const PauseWhileHidden<ChatProvider>(
                        child: SessionsTab(),
                      ),
                    const PauseWhileHidden<ChatProvider>(child: TasksScreen()),
                    const PauseWhileHidden<ChatProvider>(child: ComputersTab()),
                    PauseWhileHidden<ChatProvider>(
                      child: SettingsV2Screen(updateService: _updateService),
                    ),
                  ].indexed)
                    TickerMode(enabled: index == _currentIndex, child: tab),
                ],
              ),
            ),
          ],
        ),
        bottomNavigationBar: AppPlatform.isWindows
            ? null
            : Selector<ChatProvider, int>(
                selector: (_, provider) => provider.unreadScheduledTaskCount,
                builder: (context, unreadTasks, _) {
                  return NavigationBar(
                    selectedIndex: _currentIndex,
                    onDestinationSelected: (index) => index == _installIndex
                        ? _openInstall()
                        : _onTabChanged(index),
                    destinations: [
                      const NavigationDestination(
                        icon: Icon(Icons.chat_bubble_outline),
                        selectedIcon: Icon(Icons.chat_bubble),
                        label: 'Sessions',
                      ),
                      NavigationDestination(
                        icon: unreadTasks > 0
                            ? Badge(
                                label: Text('$unreadTasks'),
                                child: const Icon(Icons.schedule_outlined),
                              )
                            : const Icon(Icons.schedule_outlined),
                        selectedIcon: unreadTasks > 0
                            ? Badge(
                                label: Text('$unreadTasks'),
                                child: const Icon(Icons.schedule),
                              )
                            : const Icon(Icons.schedule),
                        label: 'Tasks',
                      ),
                      const NavigationDestination(
                        icon: Icon(Icons.devices_outlined),
                        selectedIcon: Icon(Icons.devices),
                        label: 'Computers',
                      ),
                      const NavigationDestination(
                        icon: Icon(Icons.settings_outlined),
                        selectedIcon: Icon(Icons.settings),
                        label: 'Settings',
                      ),
                      if (_showInstallTab)
                        const NavigationDestination(
                          icon: Icon(Icons.download_outlined),
                          label: 'Install',
                        ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}
