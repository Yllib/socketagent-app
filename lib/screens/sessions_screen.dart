import 'dart:async';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/account_crypto.dart';
import '../services/chat_provider.dart';
import '../services/desktop_shortcuts.dart';
import '../services/desktop_workspace_controller.dart';
import '../widgets/session_switcher_dialog.dart';
import '../services/session_teleport.dart';
import '../services/websocket_service.dart';
import '../models/message.dart';
import '../models/session_folder_tree.dart';
import '../models/session_grouping.dart';
import '../models/session_list_filter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../util/format.dart';
import '../widgets/extra_folders_dialog.dart';
import '../widgets/adaptive_action_sheet.dart';
import '../widgets/computer_picker.dart';
import '../widgets/transfer_history_dialog.dart';
import '../widgets/session_filter_dialog.dart';
import '../widgets/session_backend_watermark.dart';
import '../widgets/session_header_parts.dart' show shortModelName;
import '../widgets/session_subagent_rows.dart';
import '../widgets/session_compaction_notice.dart';
import '../widgets/folder_browser_screen.dart';
import 'archive_screen.dart';
import 'home_screen.dart';
import 'main_shell_screen.dart';
import 'onboarding_screen.dart';
import 'session_browser_screen.dart';
import 'tasks/task_editor.dart' show showTaskEditor, TaskEditorOutcome;
import 'tasks/task_feedback.dart' show showTaskSaveSnackBar;
import '../config/app_palette.dart';
import '../widgets/light_backdrop.dart';
import '../widgets/second_ticker.dart';
import '../widgets/fleeting_time_left.dart';
import '../widgets/app_bottom_sheet.dart';
import '../services/xr_workspace.dart';
import '../widgets/xr_host.dart';
import '../services/board_store.dart';
import 'boards/board_view.dart' show BoardScreen;
import 'package:app/platform/app_platform.dart';
import '../models/agent_backend.dart';

/// Teleport asks before sending a transcript at least this large, uncompressed.
const _largeTranscriptBytes = 100 * 1024 * 1024;

enum _SessionMenuAction {
  board,
  pin,
  project,
  notifications,
  rename,
  select,
  makePermanent,
  detach,
  fork,
  teleport,
  scheduleTask,
  startFresh,
  tools,
  archive,
  delete,
}

/// The session list's overflow menu, off the AppBar.
enum _SessionsOverflow { select, archived, transfers }

/// "None" or "2 folders", for an extra folders menu entry.
String _folderCount(int count) => switch (count) {
  0 => 'None',
  1 => '1 folder',
  _ => '$count folders',
};

enum _SessionToolsAction {
  compact,
  rollback,
  clearContext,
  blockedTools,
  extraFolders,
  instructions,
}

/// A run of chats in the session list. Project sections carry their project
/// ID. In the projects view a project with a running chat moves into Working
/// whole, marked [working].
typedef _SessionSection = ({
  String title,
  List<SessionTreeNode> roots,
  String? projectId,
  bool working,
});

class SessionsTab extends StatefulWidget {
  const SessionsTab({super.key, this.sidebar = false});

  final bool sidebar;

  @override
  State<SessionsTab> createState() => _SessionsTabState();
}

class _SessionsTabState extends State<SessionsTab> {
  String? _openingSessionKey;
  final Set<String> _selectedServerFilterIds = {};
  bool _connectedOnlyFilter = false;
  String? _backendFilter;
  bool _searchOpen = false;
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _expandedDelegatedParents = {};
  final Set<String> _selectedSessionKeys = {};
  bool _selectionMode = false;
  Timer? _globalSearchDebounce;
  int _globalSearchGeneration = 0;
  List<Map<String, dynamic>> _globalSearchResults = const [];

  /// Computers the current search is still waiting on, by server ID.
  final Set<String> _globalSearchWaiting = {};

  /// Computers that never answered the current search.
  final Set<String> _globalSearchSilent = {};

  /// Computers skipped because their server is too old to search.
  final Set<String> _globalSearchOutdated = {};
  bool _filtersChanged = false;
  StreamSubscription<DesktopShortcut>? _shortcutSub;
  SessionListView _view = SessionListView.sessions;

  /// Projects collapsed on this device.
  final Set<String> _collapsedProjects = {};

  /// Projects opened inside Working. They start collapsed there, showing only
  /// their running chats, and this isn't saved.
  final Set<String> _expandedWorkingProjects = {};

  /// Folders whose open state differs from the default: computers start
  /// open, folders start closed.
  final Set<String> _toggledFolders = {};
  static const _collapsedProjectsKey = 'session_list_collapsed_projects';
  static const _toggledFoldersKey = 'session_list_toggled_folders';

  /// Session rows already built, by root chat. [_sessionRow] reuses a row
  /// while its chats are unchanged, so one chat changing rebuilds one row
  /// instead of every row on screen. Everything else a row reads empties the
  /// cache: this widget's own state, the open tabs, the theme, the minute
  /// (rows show "5m ago") and [_shellOf].
  final _rowCache = <String, ({List<Object?> inputs, Widget row})>{};
  List<Object?> _rowCacheShell = const [];
  int _rowCacheMinute = 0;

  @override
  void setState(VoidCallback fn) {
    _rowCache.clear();
    super.setState(fn);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rowCache.clear();
  }

  @override
  void didUpdateWidget(SessionsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    _rowCache.clear();
  }

  @override
  void initState() {
    super.initState();
    if (widget.sidebar) {
      _shortcutSub = context
          .read<DesktopWorkspaceController>()
          .shortcuts
          .listen(_handleShortcut);
    }
    SessionListFilter.load().then((saved) {
      // A filter picked while this loaded wins over the saved one.
      if (!mounted || _filtersChanged) return;
      setState(() {
        _selectedServerFilterIds.addAll(saved.computerIds);
        _connectedOnlyFilter = saved.connectedOnly;
        _backendFilter = saved.backend;
        _view = saved.view;
      });
    });
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() {
        _collapsedProjects.addAll(
          prefs.getStringList(_collapsedProjectsKey) ?? const [],
        );
        _toggledFolders.addAll(
          prefs.getStringList(_toggledFoldersKey) ?? const [],
        );
      });
    });
  }

  /// Opens or closes a project or folder and remembers it on this device.
  void _toggleGroup(Set<String> set, String key, String prefsKey) {
    setState(() {
      if (!set.remove(key)) set.add(key);
    });
    final saved = set.toList();
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setStringList(prefsKey, saved),
    );
  }

  /// Call after any filter change, inside or after its setState.
  void _saveFilters() {
    _filtersChanged = true;
    SessionListFilter(
      computerIds: {..._selectedServerFilterIds},
      connectedOnly: _connectedOnlyFilter,
      backend: _backendFilter,
      view: _view,
    ).save();
  }

  @override
  void dispose() {
    _shortcutSub?.cancel();
    _globalSearchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _showSessionActionMenu(
    BuildContext context,
    ChatProvider provider,
  ) async {
    final mode = await showAdaptiveActionSheet<SessionBrowserMode>(
      context: context,
      sections: const [
        AdaptiveSheetSection([
          AdaptiveSheetAction(
            value: SessionBrowserMode.create,
            label: 'New session',
            subtitle: 'Choose a computer, then a working folder',
            icon: Icons.add_comment_outlined,
            trailing: Icon(Icons.chevron_right),
          ),
          AdaptiveSheetAction(
            value: SessionBrowserMode.resume,
            label: 'Resume session',
            subtitle: 'Browse Claude and Codex history',
            icon: Icons.history,
            trailing: Icon(Icons.chevron_right),
          ),
        ]),
      ],
    );
    if (mode == null || !context.mounted) return;

    // With more than one computer, say which one first, so the folder or
    // history browser never opens on a computer the user didn't choose.
    var serverId = _serverIdForNewSession(provider);
    if (provider.serverConfigs.length > 1) {
      serverId = await pickComputer(
        context,
        provider,
        title: mode == SessionBrowserMode.create
            ? 'New session on'
            : 'Resume a session from',
      );
      if (serverId == null || !context.mounted) return;
    }

    final result = await Navigator.of(context).push<SessionBrowserResult>(
      MaterialPageRoute(
        builder: (_) =>
            SessionBrowserScreen(mode: mode, initialServerId: serverId),
      ),
    );
    if (result == null || !context.mounted) return;

    if (mode == SessionBrowserMode.resume && result.sessionId != null) {
      await _openSession(
        context,
        sessionId: result.sessionId,
        cwd: result.cwd,
        serverId: result.serverId,
        backend: result.backend,
        sdkSession: !result.tracked,
      );
      return;
    }

    final supported = provider.backendsForServer(result.serverId);
    String backend = provider.preferredBackendForServer(result.serverId);
    if (supported.length > 1) {
      final selection = await pickServerAndBackend(
        context,
        provider,
        presetServerId: result.serverId,
      );
      if (selection == null || !context.mounted) return;
      backend = selection.backend;
    }
    await _openSession(
      context,
      cwd: result.cwd,
      serverId: result.serverId,
      backend: backend,
    );
  }

  void _handleSearchChanged(String value) {
    setState(() => _searchQuery = value);
    _globalSearchDebounce?.cancel();
    if (value.trim().isEmpty) {
      setState(_resetGlobalSearch);
      return;
    }
    _globalSearchDebounce = Timer(
      const Duration(milliseconds: 280),
      () => unawaited(_runGlobalSearch(value.trim())),
    );
  }

  /// Drops the current search and its results. Call inside setState.
  void _resetGlobalSearch() {
    _globalSearchDebounce?.cancel();
    _globalSearchGeneration++;
    _globalSearchResults = const [];
    _globalSearchWaiting.clear();
    _globalSearchSilent.clear();
    _globalSearchOutdated.clear();
  }

  /// Searches every connected computer. Each computer's results show as soon
  /// as it answers, so a slow or silent one doesn't hold back the rest. The
  /// previous results stay up until the first answer arrives.
  Future<void> _runGlobalSearch(String query) async {
    final provider = context.read<ChatProvider>();
    final generation = ++_globalSearchGeneration;
    final connected = provider.serverConfigs.where(
      (server) =>
          provider.connMgr.statusOf(server.id) == ConnectionStatus.connected,
    );
    final searchable = connected
        .where((server) => provider.serverSupportsSessionSearch(server.id))
        .toList();
    setState(() {
      _globalSearchWaiting
        ..clear()
        ..addAll(searchable.map((server) => server.id));
      _globalSearchSilent.clear();
      _globalSearchOutdated
        ..clear()
        ..addAll(
          connected
              .map((server) => server.id)
              .where((id) => !_globalSearchWaiting.contains(id)),
        );
      if (searchable.isEmpty) _globalSearchResults = const [];
    });
    final found = <String, Map<String, dynamic>>{};
    await Future.wait(
      searchable.map((server) async {
        SdkSessionPage? page;
        try {
          final computerMatches = server.name.toLowerCase().contains(
            query.toLowerCase(),
          );
          page = await provider.requestSdkSessions(
            '',
            serverId: server.id,
            all: true,
            query: computerMatches ? '' : query,
            limit: 500,
          );
        } catch (_) {}
        if (!mounted || generation != _globalSearchGeneration) return;
        for (final session in page?.sessions ?? const []) {
          final key = [
            server.id,
            session['backend'] ?? 'claude',
            session['sessionId'],
          ].join(':');
          found[key] = {
            ...session,
            '_serverId': server.id,
            '_serverName': server.name,
          };
        }
        setState(() {
          _globalSearchWaiting.remove(server.id);
          if (page == null || page.timedOut) {
            _globalSearchSilent.add(server.id);
          }
          _globalSearchResults = found.values.toList()
            ..sort(
              (left, right) => (right['lastActive']?.toString() ?? '')
                  .compareTo(left['lastActive']?.toString() ?? ''),
            );
        });
      }),
    );
  }

  /// One line each for computers the search is still waiting on, never heard
  /// from, or skipped. Computers hidden by the computer filter are left out.
  List<String> _globalSearchStatus(ChatProvider provider) {
    String names(Set<String> ids) => provider.serverConfigs
        .where(
          (server) =>
              ids.contains(server.id) &&
              _matchesComputerFilter(provider, server.id),
        )
        .map((server) => server.name)
        .join(', ');
    final waiting = names(_globalSearchWaiting);
    final silent = names(_globalSearchSilent);
    final outdated = names(_globalSearchOutdated);
    return [
      if (waiting.isNotEmpty) 'Searching $waiting',
      if (silent.isNotEmpty) "$silent didn't answer",
      if (outdated.isNotEmpty)
        '$outdated ${outdated.contains(', ') ? 'need' : 'needs'} a server update to search',
    ];
  }

  Future<bool> _requireSubscription({String? serverId}) async {
    final shell = context.findAncestorStateOfType<MainShellScreenState>();
    if (shell != null) {
      return shell.requireSubscription(serverId: serverId);
    }
    return true;
  }

  Future<void> _openSession(
    BuildContext context, {
    String? sessionId,
    String? cwd,
    String? serverId,
    String? backend,
    bool sdkSession = false,
    bool fleeting = false,
  }) async {
    final openKey = _openSessionKey(
      sessionId: sessionId,
      cwd: cwd,
      serverId: serverId,
      backend: backend,
      sdkSession: sdkSession,
    );
    if (_openingSessionKey != null) return;
    final provider = context.read<ChatProvider>();
    // On Windows a session already open in a tab or window comes forward
    // there.
    if (sessionId != null && !sdkSession && AppPlatform.isWindows) {
      final session = provider.sessions
          .where(
            (s) =>
                s.id == sessionId &&
                (serverId == null ||
                    serverId.isEmpty ||
                    s.serverId == serverId),
          )
          .firstOrNull;
      if (session != null) {
        final workspace = context.read<DesktopWorkspaceController>();
        final tab = DesktopTab(session.serverId, session.id);
        if (workspace.popouts.contains(tab)) {
          unawaited(workspace.popouts.open(tab, title: session.title));
          return;
        }
        if (workspace.tabs.contains(tab)) {
          workspace.tabs.open(tab);
          return;
        }
      }
    }
    // The open session is already loaded; resuming it again would clear the
    // chat and refetch its history.
    if (sessionId != null &&
        !sdkSession &&
        sessionId == provider.activeSessionId &&
        (serverId == null ||
            serverId.isEmpty ||
            serverId == provider.activeSessionServerId)) {
      await openConversation(context);
      return;
    }
    // On Windows another session opens in a new tab.
    if (sessionId != null &&
        !sdkSession &&
        AppPlatform.isWindows &&
        context.read<DesktopWorkspaceController>().tabs.keepsOpenChat(
          hasSession: (provider.activeSessionId ?? '').isNotEmpty,
          isNewChat: provider.isPendingNewSession,
        )) {
      final session = provider.sessions
          .where(
            (s) =>
                s.id == sessionId &&
                (serverId == null ||
                    serverId.isEmpty ||
                    s.serverId == serverId),
          )
          .firstOrNull;
      if (session != null &&
          provider.sessionWindowsSupported(session.serverId)) {
        context.read<DesktopWorkspaceController>().tabs.open(
          DesktopTab(session.serverId, session.id),
        );
        return;
      }
    }
    // On Android XR a session opens in a window of its own.
    if (sessionId != null && !sdkSession && XrController.shared.available) {
      final session = provider.sessions
          .where(
            (s) =>
                s.id == sessionId &&
                (serverId == null ||
                    serverId.isEmpty ||
                    s.serverId == serverId),
          )
          .firstOrNull;
      if (session != null) {
        await openXrChatWindow(context, session);
        return;
      }
    }
    setState(() => _openingSessionKey = openKey);
    var accessServerId = serverId;
    try {
      if (sessionId != null) {
        final session = provider.sessions
            .where(
              (session) =>
                  session.id == sessionId &&
                  (serverId == null ||
                      serverId.isEmpty ||
                      session.serverId == serverId),
            )
            .firstOrNull;
        accessServerId ??= session?.serverId;
      }

      if (!await _requireSubscription(serverId: accessServerId)) return;
      if (!context.mounted) return;

      if (sdkSession && sessionId != null && cwd != null) {
        provider.resumeSdkSession(
          sessionId,
          cwd,
          serverId: serverId,
          backend: backend,
        );
      } else if (sessionId != null) {
        provider.resumeSession(sessionId, serverId: serverId);
      } else {
        // The CWD picker now collects server + backend + cwd in one sheet,
        // so backend usually arrives already chosen. Only show the fallback
        // picker if backend is unset AND the upstream caller didn't pick
        // (e.g., a code path that bypasses the CWD picker).
        String? effectiveBackend = backend;
        if (effectiveBackend == null) {
          final needsServerPick =
              serverId == null && provider.serverConfigs.length > 1;
          final initialServer =
              serverId ?? provider.serverConfigs.firstOrNull?.id;
          final initialBackends = provider.backendsForServer(initialServer);
          final needsBackendPick =
              needsServerPick || initialBackends.length > 1;
          if (needsBackendPick) {
            final result = await pickServerAndBackend(
              context,
              provider,
              presetServerId: serverId,
            );
            if (result == null || !context.mounted) return;
            serverId = result.serverId;
            effectiveBackend = result.backend;
          } else if (initialBackends.isNotEmpty) {
            effectiveBackend = provider.preferredBackendForServer(
              initialServer,
            );
          }
        }
        provider.createNewSession(
          cwd: cwd,
          serverId: serverId,
          backend: effectiveBackend,
          fleeting: fleeting,
        );
      }

      await openConversation(context);
    } finally {
      if (mounted && _openingSessionKey == openKey) {
        setState(() => _openingSessionKey = null);
      }
    }
  }

  /// Opens [session] at the card of a subagent working in it.
  void _openSubagent(
    BuildContext context,
    Session session,
    SessionSubagent subagent,
  ) {
    if (_openingSessionKey != null) return;
    context.read<ChatProvider>().focusToolCard(
      subagent.toolUseId,
      sessionId: session.id,
      serverId: session.serverId,
    );
    unawaited(
      _openSession(context, sessionId: session.id, serverId: session.serverId),
    );
  }

  String _openSessionKey({
    String? sessionId,
    String? cwd,
    String? serverId,
    String? backend,
    bool sdkSession = false,
  }) {
    if (sessionId != null && sessionId.isNotEmpty) {
      return 'session:${serverId ?? ''}:$sessionId';
    }
    return 'new:${serverId ?? ''}:${backend ?? ''}:${cwd ?? ''}:$sdkSession';
  }

  /// Combined server + backend picker. Server section is hidden when there's
  /// only one server. Backend section is hidden when the chosen server only
  /// supports one backend (so claude-only servers feel exactly like before).

  Future<void> _validateAndOpen(
    BuildContext context,
    String path, {
    String? serverId,
    String? backend,
    bool fleeting = false,
  }) async {
    final provider = context.read<ChatProvider>();
    final exists = await provider.checkCwd(path, serverId: serverId);
    if (!context.mounted) return;

    if (exists) {
      _openSession(
        context,
        cwd: path,
        serverId: serverId,
        backend: backend,
        fleeting: fleeting,
      );
      return;
    }

    final canCreate = _canCreateCwd(provider.lastCwdCheck);
    final create = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Directory not found'),
        content: SingleChildScrollView(
          child: Text(_formatCwdCheckFailure(provider, path, serverId)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: canCreate ? () => Navigator.pop(ctx, true) : null,
            child: const Text('Create'),
          ),
        ],
      ),
    );

    if (create == true && context.mounted) {
      final created = await provider.createCwd(path, serverId: serverId);
      if (!context.mounted) return;
      if (created) {
        _openSession(
          context,
          cwd: path,
          serverId: serverId,
          backend: backend,
          fleeting: fleeting,
        );
      } else {
        final detail = _shortCwdFailure(provider.lastCwdCheck);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to create $path$detail')),
        );
      }
    }
  }

  String _formatCwdCheckFailure(
    ChatProvider provider,
    String path,
    String? serverId,
  ) {
    final check = provider.lastCwdCheck;
    final exists = check?['exists'] == true;
    final isDirectory = check?['isDirectory'] == true;
    final timedOut = check?['error'] == 'Timed out waiting for computer';
    final firstLine = timedOut
        ? '$path could not be checked.'
        : exists && !isDirectory
        ? '$path exists, but it is not a directory.'
        : '$path does not exist.';
    final lines = <String>[firstLine];
    final server = provider.serverConfigs
        .where((config) => config.id == serverId)
        .firstOrNull;
    final serverName = server?.name ?? provider.connMgr.activeConfig?.name;
    if (serverName != null && serverName.isNotEmpty) {
      lines.add('');
      lines.add('Computer: $serverName');
    }
    if (check != null) {
      final resolved = check['resolvedPath'] as String?;
      final expanded = check['expandedPath'] as String?;
      final user = check['user'] as String?;
      final home = check['home'] as String?;
      final platform = check['platform'] as String?;
      final errorCode = check['errorCode'] as String?;
      final error = check['error'] as String?;

      if (resolved != null && resolved.isNotEmpty && resolved != path) {
        lines.add('Resolved: $resolved');
      }
      if (expanded != null &&
          expanded.isNotEmpty &&
          expanded != path &&
          expanded != resolved) {
        lines.add('Expanded: $expanded');
      }
      if (user != null && user.isNotEmpty) lines.add('Computer user: $user');
      if (home != null && home.isNotEmpty) lines.add('Computer home: $home');
      if (platform != null && platform.isNotEmpty) {
        lines.add('Platform: $platform');
      }
      if ((errorCode != null && errorCode.isNotEmpty) ||
          (error != null && error.isNotEmpty)) {
        lines.add(
          'Error: ${[if (errorCode != null && errorCode.isNotEmpty) errorCode, if (error != null && error.isNotEmpty) error].join(' - ')}',
        );
      }
    }
    lines.add('');
    lines.add(
      _canCreateCwd(check) ? 'Create it?' : 'Choose another directory.',
    );
    return lines.join('\n');
  }

  bool _canCreateCwd(Map<String, dynamic>? check) {
    if (check == null) return true;
    return check['exists'] != true;
  }

  String _shortCwdFailure(Map<String, dynamic>? check) {
    if (check == null) return '';
    final errorCode = check['errorCode'] as String?;
    final error = check['error'] as String?;
    final detail = [
      if (errorCode != null && errorCode.isNotEmpty) errorCode,
      if (error != null && error.isNotEmpty) error,
    ].join(': ');
    return detail.isEmpty ? '' : ': $detail';
  }

  String? _serverIdForNewSession(ChatProvider provider) {
    final selected = _selectedServerFilterIds.length == 1
        ? _selectedServerFilterIds.single
        : null;
    if (selected != null &&
        provider.serverConfigs.any((c) => c.id == selected)) {
      return selected;
    }

    final activeServerId = provider.activeServerId;
    if (activeServerId != null &&
        provider.serverConfigs.any((c) => c.id == activeServerId)) {
      return activeServerId;
    }

    final connected = provider.serverConfigs
        .where(
          (c) => provider.connMgr.statusOf(c.id) == ConnectionStatus.connected,
        )
        .toList();
    if (connected.isNotEmpty) return connected.first.id;
    return provider.serverConfigs.firstOrNull?.id;
  }

  String? _initialCwdPickerServerId(
    ChatProvider provider,
    String? preferredServerId,
  ) {
    if (preferredServerId != null &&
        provider.serverConfigs.any((c) => c.id == preferredServerId)) {
      return preferredServerId;
    }

    final connected = provider.serverConfigs
        .where(
          (c) => provider.connMgr.statusOf(c.id) == ConnectionStatus.connected,
        )
        .toList();
    if (connected.isNotEmpty) return connected.first.id;
    return provider.serverConfigs.firstOrNull?.id;
  }

  String _defaultCwdForServer(ChatProvider provider, String? serverId) {
    final config = serverId == null
        ? null
        : provider.serverConfigs.where((c) => c.id == serverId).firstOrNull;
    final serverDefault = config?.defaultCwd.trim();
    if (serverDefault != null && serverDefault.isNotEmpty) {
      return serverDefault;
    }

    final globalDefault = provider.defaultCwd.trim();
    if (globalDefault.isNotEmpty &&
        (serverId == null ||
            serverId == provider.serverConfigs.firstOrNull?.id)) {
      return globalDefault;
    }
    return '';
  }

  /// Resume-prominent picker: a tall bottom sheet where past sessions in the
  /// chosen folder dominate the available space. Server + backend live as
  /// compact chips at the top (only visible when there's a real choice to
  /// make), recent paths collapse into a horizontal chip strip, and "Start
  /// new session here" is a single FilledButton CTA — so the user can either
  /// pick from past sessions or create a new one with one tap each.
  // Kept temporarily as a compatibility fallback while the new full-screen
  // launcher rolls out to older server versions.
  // ignore: unused_element
  void _showCwdPicker(BuildContext context, {String? initialServerId}) {
    final provider = context.read<ChatProvider>();
    final hasMultipleServers = provider.serverConfigs.length > 1;
    String? selectedServerId = _initialCwdPickerServerId(
      provider,
      initialServerId,
    );

    final controller = TextEditingController(
      text: _defaultCwdForServer(provider, selectedServerId),
    );
    List<Map<String, dynamic>> sdkSessions = [];
    bool loadingSdkSessions = false;
    bool loadingMoreSdkSessions = false;
    bool hasMoreSdkSessions = false;
    int sdkSessionTotal = 0;
    int sdkSessionLimit = 30;
    bool initialFetchDone = false;
    int sdkSessionsFetchGeneration = 0;
    Timer? fetchDebounce;
    String selectedBackend = provider.preferredBackendForServer(
      selectedServerId,
    );
    bool fleeting = false;

    showAppBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final recentCwds = provider.getRecentCwds(
              serverId: selectedServerId,
            );
            final supportedBackends = provider.backendsForServer(
              selectedServerId,
            );
            final showBackendChip = supportedBackends.length > 1;

            void fetchSdkSessions({bool loadMore = false}) {
              fetchDebounce?.cancel();
              final generation = ++sdkSessionsFetchGeneration;
              final path = controller.text.trim();
              final requestServerId = selectedServerId;
              if (!loadMore) sdkSessionLimit = 30;
              if (path.isEmpty) {
                setSheetState(() {
                  sdkSessions = [];
                  loadingSdkSessions = false;
                  loadingMoreSdkSessions = false;
                  hasMoreSdkSessions = false;
                  sdkSessionTotal = 0;
                });
                return;
              }
              setSheetState(() {
                if (loadMore) {
                  loadingMoreSdkSessions = true;
                } else {
                  loadingSdkSessions = true;
                }
              });
              fetchDebounce = Timer(const Duration(milliseconds: 250), () {
                provider
                    .requestSdkSessions(
                      path,
                      serverId: requestServerId,
                      limit: sdkSessionLimit,
                    )
                    .then((page) {
                      if (ctx.mounted &&
                          generation == sdkSessionsFetchGeneration &&
                          controller.text.trim() == path &&
                          selectedServerId == requestServerId) {
                        setSheetState(() {
                          sdkSessions = page.sessions;
                          sdkSessionTotal = page.total;
                          hasMoreSdkSessions = page.hasMore;
                          loadingSdkSessions = false;
                          loadingMoreSdkSessions = false;
                        });
                      }
                    });
              });
            }

            if (!initialFetchDone) {
              initialFetchDone = true;
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => fetchSdkSessions(),
              );
            }

            // Compact tappable chip used for server + backend selection.
            Widget miniChip({
              required IconData icon,
              Color? iconColor,
              required String label,
              required VoidCallback onTap,
            }) {
              return InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: onTap,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 14, color: iconColor),
                      const SizedBox(width: 6),
                      Text(label, style: const TextStyle(fontSize: 12)),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.arrow_drop_down,
                        size: 16,
                        color: Theme.of(
                          context,
                        ).colorScheme.onSurface.withAlpha(140),
                      ),
                    ],
                  ),
                ),
              );
            }

            // Build server chip (only when there's a choice to make).
            Widget? serverChipWidget;
            if (hasMultipleServers && selectedServerId != null) {
              final config = provider.serverConfigs.firstWhere(
                (c) => c.id == selectedServerId,
              );
              final isConnected =
                  provider.connMgr.statusOf(config.id) ==
                  ConnectionStatus.connected;
              serverChipWidget = PopupMenuButton<String>(
                initialValue: selectedServerId,
                tooltip: 'Switch computer',
                position: PopupMenuPosition.under,
                onSelected: (id) {
                  final previousDefault = _defaultCwdForServer(
                    provider,
                    selectedServerId,
                  );
                  final currentPath = controller.text.trim();
                  setSheetState(() {
                    selectedServerId = id;
                    final supported = provider.backendsForServer(id);
                    if (!supported.contains(selectedBackend) &&
                        supported.isNotEmpty) {
                      selectedBackend = provider.preferredBackendForServer(id);
                    }
                    if (currentPath.isEmpty || currentPath == previousDefault) {
                      final nextDefault = _defaultCwdForServer(provider, id);
                      controller.text = nextDefault;
                      controller.selection = TextSelection.fromPosition(
                        TextPosition(offset: nextDefault.length),
                      );
                    }
                  });
                  fetchSdkSessions();
                },
                itemBuilder: (_) => provider.serverConfigs.map((c) {
                  final connected =
                      provider.connMgr.statusOf(c.id) ==
                      ConnectionStatus.connected;
                  return PopupMenuItem(
                    value: c.id,
                    enabled: connected,
                    child: Row(
                      children: [
                        Icon(
                          connected ? Icons.cloud_done : Icons.cloud_off,
                          size: 16,
                          color: connected
                              ? context.palette.success
                              : Colors.grey,
                        ),
                        const SizedBox(width: 8),
                        Text(c.name),
                      ],
                    ),
                  );
                }).toList(),
                child: AbsorbPointer(
                  child: miniChip(
                    icon: isConnected ? Icons.cloud_done : Icons.cloud_off,
                    iconColor: isConnected
                        ? context.palette.success
                        : Colors.grey,
                    label: config.name,
                    onTap: () {},
                  ),
                ),
              );
            }

            // Build backend chip (only when the chosen server supports more
            // than one backend — claude-only servers stay clean).
            Widget? backendChipWidget;
            if (showBackendChip) {
              backendChipWidget = PopupMenuButton<String>(
                initialValue: selectedBackend,
                tooltip: 'Switch backend',
                position: PopupMenuPosition.under,
                onSelected: (b) => setSheetState(() => selectedBackend = b),
                itemBuilder: (_) => supportedBackends
                    .map(
                      (b) => PopupMenuItem(
                        value: b,
                        child: Row(
                          children: [
                            Icon(_backendIcon(b), size: 16),
                            const SizedBox(width: 8),
                            Text(_backendLabel(b)),
                          ],
                        ),
                      ),
                    )
                    .toList(),
                child: AbsorbPointer(
                  child: miniChip(
                    icon: _backendIcon(selectedBackend),
                    label: _backendLabel(selectedBackend),
                    onTap: () {},
                  ),
                ),
              );
            }

            void startNewSession() {
              final path = controller.text.trim();
              if (path.isEmpty) return;
              Navigator.pop(ctx);
              _validateAndOpen(
                context,
                path,
                serverId: selectedServerId,
                backend: selectedBackend,
                fleeting: fleeting,
              );
            }

            // Fleeting sessions are deleted after six idle hours unless the
            // user keeps them. Shown for every server; an older server
            // ignores the request and starts a permanent session.
            final lifetimeChipWidget = miniChip(
              icon: fleeting ? Icons.timer_outlined : Icons.all_inclusive,
              label: fleeting ? 'Fleeting' : 'Permanent',
              onTap: () => setSheetState(() => fleeting = !fleeting),
            );

            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: SizedBox(
                height: MediaQuery.of(ctx).size.height * 0.85,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Drag handle
                    Center(
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 8),
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.outlineVariant,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    // Compact server + backend chips only when there's a real
                    // choice; the lifetime chip is always a choice.
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ?serverChipWidget,
                          ?backendChipWidget,
                          lifetimeChipWidget,
                        ],
                      ),
                    ),
                    // Path field + browse icon button.
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: controller,
                              decoration: InputDecoration(
                                hintText: '/path/to/project',
                                prefixIcon: const Icon(
                                  Icons.folder_open,
                                  size: 18,
                                ),
                                filled: true,
                                fillColor: Theme.of(
                                  context,
                                ).colorScheme.surfaceContainerHighest,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide.none,
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                isDense: true,
                              ),
                              style: const TextStyle(fontSize: 14),
                              textInputAction: TextInputAction.search,
                              onChanged: (_) => fetchSdkSessions(),
                              onSubmitted: (_) => fetchSdkSessions(),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            icon: const Icon(Icons.account_tree_outlined),
                            tooltip: 'Browse computer filesystem',
                            onPressed: () async {
                              final picked = await _showFolderBrowser(
                                context,
                                provider,
                                serverId: selectedServerId,
                              );
                              if (picked != null && ctx.mounted) {
                                controller.text = picked;
                                controller.selection =
                                    TextSelection.fromPosition(
                                      TextPosition(offset: picked.length),
                                    );
                                fetchSdkSessions();
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                    // Recent CWDs as a single horizontal chip strip.
                    if (recentCwds.isNotEmpty)
                      SizedBox(
                        height: 40,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: recentCwds.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 6),
                          itemBuilder: (_, i) {
                            final cwd = recentCwds[i];
                            // Show the trailing path component for compactness;
                            // the full path is in the tooltip and the field itself
                            // when tapped.
                            final shortLabel =
                                cwd
                                    .split('/')
                                    .where((s) => s.isNotEmpty)
                                    .lastOrNull ??
                                cwd;
                            return InputChip(
                              label: Text(
                                shortLabel,
                                style: const TextStyle(fontSize: 12),
                              ),
                              tooltip: cwd,
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              onPressed: () {
                                controller.text = cwd;
                                controller.selection =
                                    TextSelection.fromPosition(
                                      TextPosition(offset: cwd.length),
                                    );
                                fetchSdkSessions();
                              },
                              onDeleted: () {
                                provider.removeRecentCwd(
                                  cwd,
                                  serverId: selectedServerId,
                                );
                                setSheetState(() {});
                              },
                              deleteIconColor: Theme.of(
                                context,
                              ).colorScheme.onSurface.withAlpha(120),
                            );
                          },
                        ),
                      ),
                    // Single primary CTA — "start new session here".
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: controller.text.trim().isEmpty
                              ? null
                              : startNewSession,
                          icon: const Icon(Icons.add, size: 18),
                          label: Text(
                            showBackendChip
                                ? 'Start new ${_backendLabel(selectedBackend)} session'
                                : 'Start new session here',
                          ),
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                    // Past sessions header with count.
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Row(
                        children: [
                          Text(
                            'Past sessions in this folder',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurface.withAlpha(140),
                            ),
                          ),
                          const Spacer(),
                          if (!loadingSdkSessions && sdkSessions.isNotEmpty)
                            Text(
                              sdkSessions.length < sdkSessionTotal
                                  ? '${sdkSessions.length} of $sdkSessionTotal'
                                  : '$sdkSessionTotal',
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurface.withAlpha(100),
                              ),
                            ),
                        ],
                      ),
                    ),
                    // Past sessions list — fills the remaining space.
                    Expanded(
                      child: loadingSdkSessions
                          ? const Center(
                              child: SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          : sdkSessions.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                  controller.text.trim().isEmpty
                                      ? 'Type or pick a path to see past sessions'
                                      : 'No past sessions in this folder',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurface.withAlpha(120),
                                  ),
                                ),
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.only(bottom: 16),
                              itemCount:
                                  sdkSessions.length +
                                  (hasMoreSdkSessions ? 1 : 0),
                              itemBuilder: (_, index) {
                                if (index == sdkSessions.length) {
                                  return Center(
                                    child: TextButton.icon(
                                      onPressed: loadingMoreSdkSessions
                                          ? null
                                          : () {
                                              sdkSessionLimit =
                                                  (sdkSessionLimit + 30).clamp(
                                                    1,
                                                    2000,
                                                  );
                                              fetchSdkSessions(loadMore: true);
                                            },
                                      icon: loadingMoreSdkSessions
                                          ? const SizedBox(
                                              width: 16,
                                              height: 16,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            )
                                          : const Icon(Icons.expand_more),
                                      label: const Text('View more'),
                                    ),
                                  );
                                }
                                final session = sdkSessions[index];
                                final preview =
                                    session['firstMessage'] as String? ?? '';
                                final sessionBackend =
                                    session['backend'] as String?;
                                final lastActive =
                                    DateTime.tryParse(
                                      session['lastActive'] as String? ?? '',
                                    ) ??
                                    DateTime.now();
                                final timeAgo = formatTimeAgo(lastActive);
                                return ListTile(
                                  dense: true,
                                  leading: Icon(
                                    Icons.history,
                                    size: 20,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.secondary,
                                  ),
                                  title: Text(
                                    preview,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  subtitle: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        timeAgo,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurface
                                              .withAlpha(128),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        _backendLabel(
                                          sessionBackend ?? 'claude',
                                        ),
                                      ),
                                    ],
                                  ),
                                  onTap: () {
                                    Navigator.pop(ctx);
                                    final isTracked =
                                        session['tracked'] == true;
                                    _openSession(
                                      context,
                                      sessionId: session['sessionId'] as String,
                                      cwd: controller.text.trim(),
                                      serverId: selectedServerId,
                                      sdkSession: !isTracked,
                                      backend: sessionBackend,
                                    );
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    ).then((_) {
      fetchDebounce?.cancel();
      controller.dispose();
    });
  }

  Future<String?> _showFolderBrowser(
    BuildContext context,
    ChatProvider provider, {
    String? serverId,
  }) async {
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) =>
            FolderBrowserScreen(provider: provider, serverId: serverId),
      ),
    );
  }

  Widget _buildConnectionIndicator(ChatProvider provider) {
    final configs = provider.serverConfigs;
    if (configs.length > 1) {
      final connectedCount = configs
          .where(
            (c) =>
                provider.connMgr.statusOf(c.id) == ConnectionStatus.connected,
          )
          .length;
      final expectedOfflineCount = configs
          .where(
            (c) =>
                c.expectedOnline &&
                provider.connMgr.statusOf(c.id) != ConnectionStatus.connected,
          )
          .length;
      final color = expectedOfflineCount > 0
          ? context.palette.warning
          : connectedCount > 0
          ? context.palette.success
          : Colors.grey;
      final tooltip = expectedOfflineCount > 0
          ? '$connectedCount online · $expectedOfflineCount expected offline'
          : '$connectedCount online';
      return Tooltip(
        message: tooltip,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color,
                  boxShadow: [
                    if (color == context.palette.success)
                      BoxShadow(
                        color: color.withAlpha(100),
                        blurRadius: 4,
                        spreadRadius: 1,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '$connectedCount online',
                style: TextStyle(
                  fontSize: 11,
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      );
    }

    Color color;
    String tooltip;
    switch (provider.connectionStatus) {
      case ConnectionStatus.connected:
        color = context.palette.success;
        tooltip = 'Connected';
        break;
      case ConnectionStatus.connecting:
        color = context.palette.warning;
        tooltip =
            configs.any((c) => provider.deviceAuthFor(c.id).awaitingApproval)
            ? 'Waiting for approval'
            : 'Connecting...';
        break;
      case ConnectionStatus.disconnected:
        color = Colors.grey;
        tooltip = 'Disconnected';
        break;
      case ConnectionStatus.error:
        color = context.palette.danger;
        tooltip = 'Connection error';
        break;
    }
    return Tooltip(
      message: tooltip,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            boxShadow: [
              if (color == context.palette.success)
                BoxShadow(
                  color: color.withAlpha(100),
                  blurRadius: 4,
                  spreadRadius: 1,
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _serverStatusLabel(ConnectionStatus status) {
    switch (status) {
      case ConnectionStatus.connected:
        return 'Connected';
      case ConnectionStatus.connecting:
        return 'Connecting';
      case ConnectionStatus.error:
        return 'Connection error';
      case ConnectionStatus.disconnected:
        return 'Offline';
    }
  }

  String _sessionKey(Session session) => '${session.serverId}:${session.id}';

  List<Session> _selectedSessions(ChatProvider provider) => provider.sessions
      .where((session) => _selectedSessionKeys.contains(_sessionKey(session)))
      .toList();

  void _enterSelection(Session session) {
    setState(() {
      _selectionMode = true;
      _selectedSessionKeys.add(_sessionKey(session));
    });
  }

  void _toggleSessionSelection(Session session) {
    setState(() {
      final key = _sessionKey(session);
      if (!_selectedSessionKeys.add(key)) {
        _selectedSessionKeys.remove(key);
      }
    });
  }

  void _exitSelection() {
    setState(() {
      _selectionMode = false;
      _selectedSessionKeys.clear();
    });
  }

  void _selectAllVisible(ChatProvider provider) {
    final visible = provider.sessions.where(
      (session) =>
          _matchesSessionFilters(provider, session) &&
          provider.isSessionAvailable(session),
    );
    setState(() {
      _selectedSessionKeys.addAll(visible.map(_sessionKey));
    });
  }

  Future<void> _archiveSelectedSessions(ChatProvider provider) async {
    final selected = _selectedSessions(provider);
    if (selected.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          'Archive ${selected.length} session${selected.length == 1 ? '' : 's'}?',
        ),
        content: const Text(
          'They will leave the session list but remain available in Archive.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.orange.shade700,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Archive'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    for (final session in selected) {
      provider.archiveSession(session.id, serverId: session.serverId);
    }
    _exitSelection();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${selected.length} sessions archived')),
    );
  }

  Future<void> _deleteSelectedSessions(ChatProvider provider) async {
    final selected = _selectedSessions(provider);
    if (selected.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          'Delete ${selected.length} session${selected.length == 1 ? '' : 's'}?',
        ),
        content: const Text('This permanently deletes their saved history.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    for (final session in selected) {
      provider.deleteSession(session.id, serverId: session.serverId);
    }
    _exitSelection();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${selected.length} sessions deleted')),
    );
  }

  String _projectLabelForCwd(String cwd) {
    final parts = cwd
        .split(RegExp(r'[\\/]'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) return cwd.isEmpty ? 'Untitled' : cwd;
    return parts.last;
  }

  /// What the backend and computer filters narrow the list to, or null when
  /// they show everything.
  String? _filterSummary(ChatProvider provider) {
    final selected = _selectedServerFilterIds;
    final parts = [
      if (_backendFilter == 'claude') 'Claude',
      if (_backendFilter == 'codex') 'Codex',
      if (_backendFilter == 'gemini') 'Gemini',
      if (selected.length == 1)
        provider.serverConfigs
                .where((c) => selected.contains(c.id))
                .firstOrNull
                ?.name ??
            '1 computer'
      else if (selected.length > 1)
        '${selected.length} computers',
      if (_connectedOnlyFilter) 'Connected',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  bool _matchesComputerFilter(ChatProvider provider, String serverId) =>
      SessionFilterSelection(
        _selectedServerFilterIds,
        _connectedOnlyFilter,
      ).includes(
        serverId,
        connected:
            provider.connMgr.statusOf(serverId) == ConnectionStatus.connected,
      );

  bool _matchesSessionFilters(ChatProvider provider, Session session) {
    if (!_matchesComputerFilter(provider, session.serverId)) return false;
    final backend = session.backend ?? 'claude';
    if (_backendFilter != null && backend != _backendFilter) return false;

    final query = _searchQuery.trim().toLowerCase();
    if (query.isEmpty) return true;
    return session.title.toLowerCase().contains(query) ||
        session.cwd.toLowerCase().contains(query) ||
        session.messagePreview.toLowerCase().contains(query) ||
        session.serverName.toLowerCase().contains(query) ||
        backend.toLowerCase().contains(query);
  }

  Future<void> _showFilters(BuildContext context, ChatProvider provider) async {
    final counts = <String, int>{};
    for (final session in provider.sessions) {
      counts.update(session.serverId, (count) => count + 1, ifAbsent: () => 1);
    }
    final selected = await showDialog<SessionFilterSelection>(
      context: context,
      builder: (_) => SessionFilterDialog(
        computers: [
          for (final config in provider.serverConfigs)
            ComputerFilterOption(
              id: config.id,
              name: config.name,
              sessionCount: counts[config.id] ?? 0,
              connected:
                  provider.connMgr.statusOf(config.id) ==
                  ConnectionStatus.connected,
            ),
        ],
        selection: SessionFilterSelection(
          {..._selectedServerFilterIds},
          _connectedOnlyFilter,
          _backendFilter,
        ),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _selectedServerFilterIds
        ..clear()
        ..addAll(selected.ids);
      _connectedOnlyFilter = selected.connectedOnly;
      _backendFilter = selected.backend;
    });
    _saveFilters();
  }

  void _clearFilters() {
    setState(() {
      _selectedServerFilterIds.clear();
      _connectedOnlyFilter = false;
      _backendFilter = null;
    });
    _saveFilters();
  }

  /// View menu, Filters button with a reset X, and on phones the search
  /// toggle. Fits one row on a narrow phone without scrolling.
  Widget _buildFilterChipBar(BuildContext context, ChatProvider provider) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_searchOpen || widget.sidebar)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
              child: TextField(
                controller: _searchController,
                autofocus: !widget.sidebar,
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  hintText: widget.sidebar
                      ? 'Search sessions'
                      : 'Search every computer and session...',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  suffixIcon: _searchQuery.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () {
                            setState(() {
                              _searchQuery = '';
                              _searchController.clear();
                              _resetGlobalSearch();
                            });
                          },
                        ),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onChanged: _handleSearchChanged,
              ),
            ),
          Divider(
            height: 1,
            color: theme.colorScheme.outlineVariant.withAlpha(80),
          ),
        ],
      ),
    );
  }

  void _handleShortcut(DesktopShortcut shortcut) {
    if (!mounted) return;
    final provider = context.read<ChatProvider>();
    switch (shortcut) {
      case DesktopShortcut.newSession:
        _showSessionActionMenu(context, provider);
      case DesktopShortcut.switchSession:
        unawaited(_switchSession(provider));
      case DesktopShortcut.nextSession:
        _openAdjacentSession(provider, 1);
      case DesktopShortcut.previousSession:
        _openAdjacentSession(provider, -1);
      default:
    }
  }

  List<Session> _sidebarOrder(ChatProvider provider) => [
    for (final section in _sessionSections(provider))
      for (final node in section.roots) node.session,
  ];

  Future<void> _switchSession(ChatProvider provider) async {
    final session = await showSessionSwitcher(context, _sidebarOrder(provider));
    if (session == null || !mounted) return;
    await _openSession(
      context,
      sessionId: session.id,
      serverId: session.serverId,
    );
  }

  void _openAdjacentSession(ChatProvider provider, int delta) {
    final order = _sidebarOrder(provider);
    if (order.isEmpty) return;
    final current = order.indexWhere(
      (session) =>
          session.id == provider.activeSessionId &&
          session.serverId == provider.activeSessionServerId,
    );
    final next = order[(current + delta) % order.length];
    _openSession(context, sessionId: next.id, serverId: next.serverId);
  }

  /// The sidebar's sections in display order. Ctrl+Tab follows this order.
  List<_SessionSection> _sessionSections(ChatProvider provider) {
    final forest = filterSessionForest(
      buildSessionForest(provider.sessions),
      (session) => _matchesSessionFilters(provider, session),
    );
    final byProject = _view == SessionListView.projects;
    final projects = provider.sessionProjects;

    // Most recently worked on first; empty projects last, by name.
    final latest = <String, DateTime>{};
    for (final session in provider.sessions) {
      final id = projects.projectOf(session.id);
      if (id == null) continue;
      final seen = latest[id];
      if (seen == null || session.lastActive.isAfter(seen)) {
        latest[id] = session.lastActive;
      }
    }
    final projectOrder = projects.sorted
      ..sort((a, b) {
        final left = latest[a.id];
        final right = latest[b.id];
        if (left != null && right != null) return right.compareTo(left);
        if (left != null || right != null) return left == null ? 1 : -1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    // One pass puts each chat in its section. A chat in a project goes
    // there, in the projects view. Any other goes to Working when it runs,
    // else Pinned when it is pinned, else Recent. So in the projects view a
    // pinned chat in a project stays in its project, at the top.
    final working = <SessionTreeNode>[];
    final pinned = <SessionTreeNode>[];
    final recent = <SessionTreeNode>[];
    final inProject = {
      for (final project in projectOrder) project.id: <SessionTreeNode>[],
    };
    final pinnedNodes = Set<SessionTreeNode>.identity();
    final workingProjects = <String>{};
    final seen = <String>{};
    for (final node in forest) {
      if (!seen.add(_sessionKey(node.session))) continue;
      final isPinned = node.sessions.any(
        (session) => provider.isSessionPinned(session.id),
      );
      if (isPinned) pinnedNodes.add(node);
      final project = byProject ? projects.projectOf(node.session.id) : null;
      if (project == null) {
        (node.isRunning
                ? working
                : isPinned
                ? pinned
                : recent)
            .add(node);
        continue;
      }
      if (node.isRunning) workingProjects.add(project);
      (inProject[project] ?? recent).add(node);
    }

    int newestFirst(SessionTreeNode left, SessionTreeNode right) =>
        right.lastActive.compareTo(left.lastActive);
    int pinnedThenNewest(SessionTreeNode left, SessionTreeNode right) {
      final pin =
          (pinnedNodes.contains(left) ? 0 : 1) -
          (pinnedNodes.contains(right) ? 0 : 1);
      return pin != 0 ? pin : newestFirst(left, right);
    }

    working.sort(compareWorkingSessionTreesByStart);
    recent.sort(newestFirst);
    final projectSections = <_SessionSection>[
      if (byProject)
        for (final project in projectOrder)
          (
            title: project.name,
            roots: inProject[project.id]!..sort(pinnedThenNewest),
            projectId: project.id,
            working: workingProjects.contains(project.id),
          ),
    ];
    return [
      (title: 'Working', roots: working, projectId: null, working: true),
      ...projectSections.where((section) => section.working),
      ...projectSections.where((section) => !section.working),
      (title: 'Pinned', roots: pinned, projectId: null, working: false),
      (title: 'Recent', roots: recent, projectId: null, working: false),
    ];
  }

  Widget _buildSectionedSessionList(
    BuildContext context,
    ChatProvider provider,
  ) {
    final sections = _sessionSections(provider);
    final empty = sections.every((section) => section.roots.isEmpty);
    if (!empty && _view == SessionListView.folders) {
      return _buildFolderList(context, provider, sections);
    }
    if (empty) {
      return Center(
        child: Text(
          provider.sessions.isEmpty
              ? (provider.isLoadingSessionCache
                    ? 'Loading sessions…'
                    : 'No sessions yet')
              : 'No matching sessions',
          style: TextStyle(
            fontSize: 14,
            color: Theme.of(context).colorScheme.outline,
          ),
        ),
      );
    }

    // Projects in Working sit under its heading. The rest get a Projects
    // heading when something comes before them.
    String groupOf(_SessionSection section) => section.working
        ? 'Working'
        : section.projectId != null
        ? 'Projects'
        : section.title;
    final groupCounts = <String, int>{};
    for (final section in sections) {
      // Working counts only running chats.
      final counted = section.working
          ? section.roots.where((node) => node.isRunning)
          : section.roots;
      final group = groupOf(section);
      groupCounts[group] =
          (groupCounts[group] ?? 0) +
          counted.fold(0, (n, node) => n + node.sessionCount);
    }

    final children = <({Key key, Widget Function() build})>[];
    String? shownGroup;
    void addSection(_SessionSection section) {
      final (:title, roots: sectionRoots, :projectId, :working) = section;
      // An empty project still shows, so a new one has somewhere to go.
      if (sectionRoots.isEmpty && projectId == null) return;
      final group = groupOf(section);
      if (group != shownGroup) {
        if (group != 'Projects' || shownGroup != null) {
          children.add((
            key: ValueKey('section-$group'),
            build: () => _buildSessionSectionHeader(
              context,
              group,
              groupCounts[group] ?? 0,
            ),
          ));
        }
        shownGroup = group;
      }
      if (projectId == null) {
        for (var i = 0; i < sectionRoots.length; i++) {
          final node = sectionRoots[i];
          children.add((
            key: ValueKey('session-${_sessionKey(node.session)}'),
            build: () => _sessionRow(context, node),
          ));
          if (i != sectionRoots.length - 1) {
            children.add((
              key: ValueKey('divider-${_sessionKey(node.session)}'),
              build: () => Divider(
                height: 1,
                indent: 48,
                color: Theme.of(
                  context,
                ).colorScheme.outlineVariant.withAlpha(80),
              ),
            ));
          }
        }
        return;
      }
      // A project in Working opens on its own and, closed, still shows its
      // running chats.
      final open = working
          ? _expandedWorkingProjects.contains(projectId)
          : !_collapsedProjects.contains(projectId);
      children.add((
        key: ValueKey('project-$projectId'),
        build: () => _buildGroupHeader(
          context,
          depth: 0,
          open: open,
          icon: Icons.folder_outlined,
          label: title,
          count: sectionRoots.fold(0, (n, node) => n + node.sessionCount),
          running: working,
          onTap: working
              ? () => setState(() {
                  if (!_expandedWorkingProjects.remove(projectId)) {
                    _expandedWorkingProjects.add(projectId);
                  }
                })
              : () => _toggleGroup(
                  _collapsedProjects,
                  projectId,
                  _collapsedProjectsKey,
                ),
          onMenu: () => _showProjectMenu(context, provider, projectId, title),
        ),
      ));
      if (open) {
        _addGroupSessions(context, children, sectionRoots, 1);
      } else if (working) {
        _addGroupSessions(
          context,
          children,
          sectionRoots.where((node) => node.isRunning).toList(),
          1,
        );
      }
    }

    for (final section in sections) {
      addSection(section);
    }
    return _keyedList(children);
  }

  /// The folder view: computers, then working directories. Chats in a
  /// folder follow its subfolders.
  Widget _buildFolderList(
    BuildContext context,
    ChatProvider provider,
    List<_SessionSection> sections,
  ) {
    final folders = buildSessionFolders(
      [for (final section in sections) ...section.roots],
      [
        for (final config in provider.serverConfigs)
          (id: config.id, name: config.name),
      ],
    );
    final children = <({Key key, Widget Function() build})>[];
    void addFolder(SessionFolder folder, int depth) {
      // Computers start open and folders closed; a toggle flips that.
      final open = (depth == 0) != _toggledFolders.contains(folder.key);
      children.add((
        key: ValueKey('folder-${folder.key}'),
        build: () => _treeGuides(
          depth,
          _buildGroupHeader(
            context,
            depth: depth,
            open: open,
            icon: depth == 0 ? Icons.computer : Icons.folder_outlined,
            label: folder.label,
            count: folder.sessionCount,
            running: folder.isRunning,
            onTap: () =>
                _toggleGroup(_toggledFolders, folder.key, _toggledFoldersKey),
          ),
        ),
      ));
      if (!open) return;
      for (final child in folder.folders) {
        addFolder(child, depth + 1);
      }
      _addGroupSessions(context, children, folder.sessions, depth + 1);
    }

    for (final folder in folders) {
      addFolder(folder, 0);
    }
    return _keyedList(children);
  }

  /// Adds [roots] as the contents of a group at [levels] deep, with the
  /// group's guide lines beside them.
  void _addGroupSessions(
    BuildContext context,
    List<({Key key, Widget Function() build})> children,
    List<SessionTreeNode> roots,
    int levels,
  ) {
    for (var i = 0; i < roots.length; i++) {
      final node = roots[i];
      children.add((
        key: ValueKey('session-${_sessionKey(node.session)}'),
        build: () => _treeGuides(levels, _sessionRow(context, node), pad: true),
      ));
      if (i != roots.length - 1) {
        children.add((
          key: ValueKey('divider-${_sessionKey(node.session)}'),
          build: () => _treeGuides(
            levels,
            Divider(
              height: 1,
              indent: 48,
              color: Theme.of(context).colorScheme.outlineVariant.withAlpha(80),
            ),
            pad: true,
          ),
        ));
      }
    }
  }

  Widget _keyedList(List<({Key key, Widget Function() build})> children) {
    final indices = {
      for (var i = 0; i < children.length; i++) children[i].key: i,
    };
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 80),
      itemCount: children.length,
      findChildIndexCallback: (key) => indices[key],
      itemBuilder: (context, index) => KeyedSubtree(
        key: children[index].key,
        child: children[index].build(),
      ),
    );
  }

  /// Left edge of a group header's arrow at [depth].
  static double _groupInset(int depth) => 8.0 + depth * 18;

  /// Draws a vertical line under the arrow of each of the [levels] groups
  /// that contain [child], so a group's contents read as inside it. With
  /// [pad], [child] also moves right of the lines.
  Widget _treeGuides(int levels, Widget child, {bool pad = false}) {
    if (levels == 0) return child;
    final color = Theme.of(context).colorScheme.outlineVariant;
    return Stack(
      children: [
        Padding(
          padding: EdgeInsets.only(left: pad ? _groupInset(levels) + 4 : 0),
          child: child,
        ),
        for (var level = 0; level < levels; level++)
          Positioned(
            left: _groupInset(level) + 11,
            top: 0,
            bottom: 0,
            child: Container(width: 2, color: color),
          ),
      ],
    );
  }

  /// A project or folder row: the open/closed arrow at a fixed left edge,
  /// then icon, name and count.
  Widget _buildGroupHeader(
    BuildContext context, {
    required int depth,
    required bool open,
    required IconData icon,
    required String label,
    required int count,
    required VoidCallback onTap,
    bool running = false,
    VoidCallback? onMenu,
  }) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withAlpha(150);
    return InkWell(
      onTap: onTap,
      onLongPress: onMenu,
      onSecondaryTapUp: onMenu == null ? null : (_) => onMenu(),
      child: SizedBox(
        height: 36,
        child: Row(
          children: [
            SizedBox(width: _groupInset(depth)),
            Icon(
              open ? Icons.expand_more : Icons.chevron_right,
              size: 18,
              color: theme.colorScheme.onSurface,
            ),
            const SizedBox(width: 4),
            Icon(
              open && icon == Icons.folder_outlined ? Icons.folder_open : icon,
              size: 18,
              color: running ? theme.colorScheme.primary : muted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: depth == 0 ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ),
            Text('$count', style: TextStyle(fontSize: 12, color: muted)),
            if (onMenu != null)
              IconButton(
                icon: const Icon(Icons.more_horiz, size: 18),
                tooltip: 'Options',
                visualDensity: VisualDensity.compact,
                onPressed: onMenu,
              )
            else
              const SizedBox(width: 16),
          ],
        ),
      ),
    );
  }

  Future<void> _showProjectMenu(
    BuildContext context,
    ChatProvider provider,
    String projectId,
    String name,
  ) async {
    final board = BoardStore.shared.board(projectId);
    final needsYou = board?.needsYou.length ?? 0;
    final action = await showAdaptiveActionSheet<String>(
      context: context,
      title: name,
      sections: [
        AdaptiveSheetSection([
          if (board != null)
            AdaptiveSheetAction(
              value: 'board',
              label: 'Open board',
              subtitle: needsYou > 0
                  ? '$needsYou need${needsYou == 1 ? 's' : ''} you'
                  : null,
              icon: Icons.view_kanban_outlined,
            )
          else if (provider.account.hasAccount)
            const AdaptiveSheetAction(
              value: 'board-on',
              label: 'Turn on board',
              subtitle: 'Cards and rules shared by every chat in this project',
              icon: Icons.view_kanban_outlined,
            ),
          const AdaptiveSheetAction(
            value: 'rename',
            label: 'Rename',
            icon: Icons.edit_outlined,
          ),
        ]),
        AdaptiveSheetSection([
          AdaptiveSheetAction(
            value: 'delete',
            label: 'Delete project',
            subtitle: 'Its sessions move to Recent',
            icon: Icons.delete_outline,
            iconColor: context.palette.shade(Colors.red, 300),
            textColor: context.palette.shade(Colors.red, 300),
          ),
        ]),
      ],
    );
    if (!context.mounted) return;
    switch (action) {
      case 'board':
        await BoardScreen.open(context, projectId);
      case 'board-on':
        // A second tap while the first still waits on the computers.
        if (provider.isTurningOnBoard(projectId)) return;
        // The project row may rebuild while the computers answer, so the
        // rest runs on the navigator's context, which outlives it.
        final navigator = Navigator.of(context);
        final messenger = ScaffoldMessenger.of(context);
        messenger.showSnackBar(
          const SnackBar(content: Text('Asking your computers for this board')),
        );
        final result = await provider.turnOnBoard(projectId);
        messenger.hideCurrentSnackBar();
        debugPrint('[Boards] Turn on $projectId: ${result.name}');
        if (!navigator.mounted) return;
        final here = navigator.context;
        if (!here.mounted) return;
        if (result == BoardTurnOn.noKeyFound) {
          if (!await _confirmEmptyBoard(here) || !here.mounted) return;
          await provider.turnOnBoard(projectId, startEmpty: true);
          if (!here.mounted) return;
        }
        await BoardScreen.open(here, projectId);
      case 'rename':
        final renamed = await _askProjectName(context, initial: name);
        if (renamed != null) provider.renameProject(projectId, renamed);
      case 'delete':
        provider.deleteProject(projectId);
    }
  }

  /// Asks before starting an empty board for a project whose old board no
  /// connected computer holds a key for.
  Future<bool> _confirmEmptyBoard(BuildContext context) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Start an empty board?'),
        content: const Text(
          'This project had a board, and no connected computer holds its '
          'key. Connect the computer that ran its chats to bring the cards '
          'back. An empty board replaces that key everywhere.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Start empty'),
          ),
        ],
      ),
    );
    return yes ?? false;
  }

  /// Asks for a project name. Null when cancelled or left empty.
  Future<String?> _askProjectName(
    BuildContext context, {
    String initial = '',
  }) async {
    final controller = TextEditingController(text: initial);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(initial.isEmpty ? 'New project' : 'Rename project'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Project name'),
          onSubmitted: (value) => Navigator.pop(ctx, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: Text(initial.isEmpty ? 'Create' : 'Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    final trimmed = name?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Moves [sessions] into a project the user picks or creates.
  Future<void> _moveToProject(
    BuildContext context,
    ChatProvider provider,
    List<Session> sessions, {
    Rect? anchor,
  }) async {
    if (sessions.isEmpty) return;
    const newProject = '\u0000new';
    const noProject = '\u0000none';
    final projects = provider.sessionProjects;
    final current = {for (final s in sessions) projects.projectOf(s.id)};
    final choice = await showAdaptiveActionSheet<String>(
      context: context,
      anchor: anchor,
      title: sessions.length == 1
          ? 'Move to project'
          : 'Move ${sessions.length} sessions to project',
      sections: [
        AdaptiveSheetSection([
          for (final project in projects.sorted)
            AdaptiveSheetAction(
              value: project.id,
              label: project.name,
              icon: current.length == 1 && current.single == project.id
                  ? Icons.check
                  : Icons.folder_outlined,
            ),
          const AdaptiveSheetAction(
            value: newProject,
            label: 'New project',
            icon: Icons.create_new_folder_outlined,
          ),
        ]),
        if (current.any((id) => id != null))
          const AdaptiveSheetSection([
            AdaptiveSheetAction(
              value: noProject,
              label: 'Remove from project',
              icon: Icons.folder_off_outlined,
            ),
          ]),
      ],
    );
    if (choice == null || !context.mounted) return;
    final ids = [for (final s in sessions) s.id];
    if (choice == noProject) {
      provider.setSessionProject(ids, null);
    } else if (choice == newProject) {
      final name = await _askProjectName(context);
      if (name == null) return;
      provider.setSessionProject(ids, provider.createProject(name));
    } else {
      provider.setSessionProject(ids, choice);
    }
  }

  /// Switches between the projects and folders views.
  Widget _viewMenu({required Widget child}) => PopupMenuButton<SessionListView>(
    tooltip: 'Group sessions by',
    initialValue: _view,
    onSelected: (view) {
      setState(() => _view = view);
      _saveFilters();
    },
    itemBuilder: (_) => [
      for (final view in SessionListView.values)
        PopupMenuItem(value: view, child: Text(view.label)),
    ],
    child: child,
  );

  Widget _buildGlobalSearchResults(
    BuildContext context,
    ChatProvider provider,
  ) {
    final visible = _globalSearchResults.where((session) {
      if (!_matchesComputerFilter(
        provider,
        session['_serverId'] as String? ?? '',
      )) {
        return false;
      }
      if (_backendFilter != null &&
          (session['backend'] ?? 'claude') != _backendFilter) {
        return false;
      }
      return true;
    }).toList();
    final status = _globalSearchStatus(provider);
    final statusStyle = TextStyle(color: Theme.of(context).colorScheme.outline);
    if (visible.isEmpty) {
      return Center(
        child: Text(
          [
            if (_globalSearchWaiting.isEmpty)
              'No matching sessions on connected computers',
            ...status,
          ].join('\n'),
          textAlign: TextAlign.center,
          style: statusStyle,
        ),
      );
    }
    return Column(
      children: [
        if (status.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(status.join('\n'), style: statusStyle),
            ),
          ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.only(bottom: 80),
            itemCount: visible.length,
            separatorBuilder: (_, _) => const Divider(height: 1, indent: 56),
            itemBuilder: (context, index) {
              final session = visible[index];
              final backend = session['backend']?.toString() ?? 'claude';
              final title = session['title']?.toString().trim();
              final preview = session['firstMessage']?.toString() ?? '';
              final cwd = session['cwd']?.toString() ?? '';
              final serverId = session['_serverId']?.toString() ?? '';
              final serverName = session['_serverName']?.toString() ?? '';
              return ListTile(
                leading: CircleAvatar(
                  child: Icon(_backendIcon(backend), size: 18),
                ),
                title: Text(
                  title != null && title.isNotEmpty ? title : preview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    serverName,
                    _backendLabel(backend),
                    if (cwd.isNotEmpty) _projectLabelForCwd(cwd),
                    if (DateTime.tryParse(
                          session['lastActive']?.toString() ?? '',
                        )
                        case final lastActive?)
                      formatTimeAgo(lastActive),
                  ].where((part) => part.isNotEmpty).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openSession(
                  context,
                  sessionId: session['sessionId']?.toString(),
                  cwd: cwd,
                  serverId: serverId,
                  backend: backend,
                  sdkSession: session['tracked'] != true,
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSessionSectionHeader(
    BuildContext context,
    String title,
    int count,
  ) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: theme.colorScheme.onSurface.withAlpha(140),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: TextStyle(
              fontSize: 11,
              color: theme.colorScheme.onSurface.withAlpha(100),
            ),
          ),
        ],
      ),
    );
  }

  /// Whether [session] is open, so its sidebar row is marked: on Windows
  /// in any tab or window, elsewhere as the open chat.
  bool _isOpen(ChatProvider provider, Session session) {
    final isOpenChat =
        session.id == provider.activeSessionId &&
        session.serverId == provider.activeSessionServerId;
    if (!AppPlatform.isWindows) return isOpenChat;
    final workspace = context.read<DesktopWorkspaceController>();
    final tab = DesktopTab(session.serverId, session.id);
    return (isOpenChat && workspace.tabs.hasOpenChat) ||
        workspace.tabs.contains(tab) ||
        workspace.popouts.contains(tab);
  }

  @override
  Widget build(BuildContext context) {
    if (!AppPlatform.isWindows || !widget.sidebar) return _buildList(context);
    // Open rows follow the tabs and windows.
    final workspace = context.read<DesktopWorkspaceController>();
    return ListenableBuilder(
      listenable: Listenable.merge([workspace.tabs, workspace.popouts]),
      builder: (context, _) {
        _rowCache.clear();
        return _buildList(context);
      },
    );
  }

  /// Everything the list reads from the provider besides the chats
  /// themselves.
  List<Object?> _shellOf(ChatProvider provider) => [
    provider.activeSessionId,
    provider.activeSessionServerId,
    provider.activeServerId,
    provider.connectionStatus,
    provider.isLoadingSessionCache,
    for (final config in provider.serverConfigs) ...[
      config,
      provider.connMgr.statusOf(config.id),
      provider.deviceAuthFor(config.id),
      ...provider.backendsForServer(config.id),
    ],
    ...provider.sessionProjects.sorted,
  ];

  Widget _buildList(BuildContext context) {
    return Selector<ChatProvider, List<Object?>>(
      selector: (context, provider) => [
        ..._shellOf(provider),
        for (final session in provider.sessions)
          (
            session,
            provider.isSessionPinned(session.id),
            provider.isNotifEnabled(session.id),
            provider.sessionProjects.projectOf(session.id),
          ),
      ],
      builder: (context, selection, _) {
        final provider = context.read<ChatProvider>();
        final shell = _shellOf(provider);
        final minute =
            DateTime.now().millisecondsSinceEpoch ~/
            Duration.millisecondsPerMinute;
        if (minute != _rowCacheMinute || !listEquals(shell, _rowCacheShell)) {
          _rowCache.clear();
          _rowCacheShell = shell;
          _rowCacheMinute = minute;
        }
        final configs = provider.serverConfigs;

        // No servers configured — show onboarding
        if (configs.isEmpty) {
          return const OnboardingScreen();
        }

        _selectedServerFilterIds.retainAll(configs.map((config) => config.id));
        final filterSummary = _filterSummary(provider);
        return Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: false,
            toolbarHeight: 56,
            titleSpacing: _selectionMode ? null : 8,
            titleTextStyle: widget.sidebar
                ? Theme.of(context).textTheme.titleMedium
                : null,
            leading: _selectionMode
                ? IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: 'Cancel selection',
                    onPressed: _exitSelection,
                  )
                : null,
            // The view menu is the title: "Sessions", "Projects" or
            // "Folders" with a dropdown arrow, and the active filters under
            // it. The old filter row is gone.
            title: _selectionMode
                ? Text('${_selectedSessions(provider).length} selected')
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _viewMenu(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(switch (_view) {
                              SessionListView.sessions => Icons.view_list,
                              SessionListView.projects =>
                                Icons.folder_special_outlined,
                              SessionListView.folders => Icons.folder_open,
                            }, size: 18),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                _view.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const Icon(Icons.arrow_drop_down, size: 20),
                          ],
                        ),
                      ),
                      if (filterSummary != null)
                        Text(
                          filterSummary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                    ],
                  ),
            actions: _selectionMode
                ? [
                    IconButton(
                      icon: const Icon(Icons.select_all),
                      tooltip: 'Select all visible',
                      onPressed: () => _selectAllVisible(provider),
                    ),
                    IconButton(
                      icon: const Icon(Icons.drive_file_move_outline),
                      tooltip: 'Move to project',
                      onPressed: _selectedSessions(provider).isEmpty
                          ? null
                          : () async {
                              await _moveToProject(
                                context,
                                provider,
                                _selectedSessions(provider),
                              );
                              if (mounted) _exitSelection();
                            },
                    ),
                    IconButton(
                      icon: const Icon(Icons.archive_outlined),
                      tooltip: 'Archive selected',
                      onPressed: _selectedSessions(provider).isEmpty
                          ? null
                          : () => _archiveSelectedSessions(provider),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: 'Delete selected',
                      onPressed: _selectedSessions(provider).isEmpty
                          ? null
                          : () => _deleteSelectedSessions(provider),
                    ),
                  ]
                : [
                    const XrZoomButton(),
                    const XrMenuButton(),
                    if (widget.sidebar)
                      IconButton(
                        icon: const Icon(Icons.add),
                        tooltip: 'New session',
                        onPressed: () =>
                            _showSessionActionMenu(context, provider),
                      ),
                    IconButton(
                      key: const ValueKey('session-filters'),
                      icon: const Icon(Icons.filter_list),
                      color: filterSummary == null
                          ? null
                          : Theme.of(context).colorScheme.primary,
                      tooltip: 'Filters',
                      onPressed: () => _showFilters(context, provider),
                    ),
                    if (filterSummary != null)
                      IconButton(
                        key: const ValueKey('clear-session-filters'),
                        tooltip: 'Clear filters',
                        icon: const Icon(Icons.close),
                        onPressed: _clearFilters,
                      ),
                    if (!widget.sidebar)
                      IconButton(
                        icon: Icon(
                          _searchOpen ? Icons.search_off : Icons.search,
                        ),
                        tooltip: _searchOpen
                            ? 'Hide search'
                            : 'Search sessions',
                        onPressed: () {
                          setState(() {
                            _searchOpen = !_searchOpen;
                            if (!_searchOpen) {
                              _searchQuery = '';
                              _searchController.clear();
                              _resetGlobalSearch();
                            }
                          });
                        },
                      ),
                    PopupMenuButton<_SessionsOverflow>(
                      tooltip: 'More',
                      icon: const Icon(Icons.more_vert),
                      onSelected: (choice) {
                        switch (choice) {
                          case _SessionsOverflow.select:
                            setState(() {
                              _selectionMode = true;
                              _searchOpen = false;
                              _searchQuery = '';
                              _searchController.clear();
                              _resetGlobalSearch();
                            });
                          case _SessionsOverflow.archived:
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const ArchiveScreen(),
                              ),
                            );
                          case _SessionsOverflow.transfers:
                            _showTeleportHistory(context);
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: _SessionsOverflow.select,
                          height: 36,
                          child: Text('Select sessions'),
                        ),
                        PopupMenuItem(
                          value: _SessionsOverflow.archived,
                          height: 36,
                          child: Text('Archived sessions'),
                        ),
                        PopupMenuItem(
                          value: _SessionsOverflow.transfers,
                          height: 36,
                          child: Text('Transfers'),
                        ),
                      ],
                    ),
                    _buildConnectionIndicator(provider),
                  ],
          ),
          body: LightBackdrop(
            child: Column(
              children: [
                _buildUpdateBanner(context),
                _buildFilterChipBar(context, provider),
                if (_searchQuery.trim().isNotEmpty)
                  Expanded(child: _buildGlobalSearchResults(context, provider))
                else if (provider.sessions.isEmpty)
                  Expanded(child: _buildEmptyState(context, provider))
                else
                  Expanded(
                    child: _buildSectionedSessionList(context, provider),
                  ),
              ],
            ),
          ),
          // Small, so it covers less of the last row.
          floatingActionButton: _selectionMode || widget.sidebar
              ? null
              : FloatingActionButton.small(
                  tooltip: 'New session',
                  onPressed: () => _showSessionActionMenu(context, provider),
                  child: const Icon(Icons.add),
                ),
        );
      },
    );
  }

  Widget _buildUpdateBanner(BuildContext context) {
    final shell = context.findAncestorStateOfType<MainShellScreenState>();
    if (shell == null) {
      return const SizedBox.shrink();
    }
    // This tab is a const child of the shell, so the shell rebuilding on update
    // progress never reaches it. Listen here so a click shows progress at once.
    return ListenableBuilder(
      listenable: Listenable.merge([
        shell.updateService,
        shell.updateBannerDismissed,
      ]),
      builder: (context, _) => _updateBannerContent(context, shell),
    );
  }

  Widget _updateBannerContent(
    BuildContext context,
    MainShellScreenState shell,
  ) {
    if (!shell.updateService.updateAvailable ||
        shell.updateBannerDismissed.value) {
      return const SizedBox.shrink();
    }
    final info = shell.updateService.updateInfo!;
    final updateService = shell.updateService;
    final downloading = updateService.isDownloading;
    final downloaded = updateService.hasDownloadedUpdate;
    final openingInstaller = updateService.isOpeningInstaller;
    final progress = updateService.downloadProgress;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Theme.of(context).colorScheme.primary.withAlpha(40),
            Theme.of(context).colorScheme.primary.withAlpha(20),
          ],
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: Theme.of(context).colorScheme.primary.withAlpha(80),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Icon(
              Icons.system_update,
              size: 20,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                info.fromPlay
                    ? 'Update available on Google Play'
                    : 'Update available: v${info.currentVersion} \u2192 v${info.latestVersion}',
                style: const TextStyle(fontSize: 13),
              ),
            ),
            TextButton(
              onPressed: shell.dismissUpdateBanner,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('Later', style: TextStyle(fontSize: 12)),
            ),
            const SizedBox(width: 4),
            FilledButton(
              onPressed: downloading || openingInstaller
                  ? null
                  : downloaded
                  ? updateService.installDownloaded
                  : () => unawaited(updateService.downloadUpdate()),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: openingInstaller
                  ? const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 6),
                        Text('Opening', style: TextStyle(fontSize: 12)),
                      ],
                    )
                  : downloading
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(
                            value: progress,
                            strokeWidth: 2,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          progress == null
                              ? 'Downloading'
                              : '${(progress * 100).round()}%',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    )
                  : Text(
                      downloaded
                          ? updateService.isDesktopUpdate
                                ? 'Install & restart'
                                : 'Install'
                          : 'Download',
                      style: const TextStyle(fontSize: 12),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  /// The empty session list. A computer still waiting to approve this
  /// device says so, with the code to compare, instead of looking empty.
  Widget _buildEmptyState(BuildContext context, ChatProvider provider) {
    final waiting = provider.serverConfigs
        .map((config) => provider.deviceAuthFor(config.id))
        .where((auth) => auth.awaitingApproval)
        .firstOrNull;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            waiting != null ? Icons.hourglass_top : Icons.chat_bubble_outline,
            size: 64,
            color: Theme.of(context).colorScheme.outline,
          ),
          const SizedBox(height: 16),
          Text(
            waiting != null ? 'Waiting for approval' : 'No sessions yet',
            style: TextStyle(
              fontSize: 18,
              color: Theme.of(context).colorScheme.outline,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            waiting != null
                ? 'Allow this device from another device.\nCode ${formatFingerprintCode(waiting.code)}'
                : 'Start a new session or resume an existing one',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              color: Theme.of(context).colorScheme.outline.withAlpha(178),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showSessionContextMenu(
    BuildContext context,
    Session session, {
    Rect? anchor,
  }) async {
    final provider = context.read<ChatProvider>();
    final notifEnabled = provider.isNotifEnabled(session.id);
    final isPinned = provider.isSessionPinned(session.id);
    final theme = Theme.of(context);
    final projectId = provider.sessionProjects.projectOf(session.id);
    final boards = BoardStore.shared;
    final hasBoard = projectId != null && boards.board(projectId) != null;
    final needsYou = boards.needsYouCount(projectId);
    final action = await showAdaptiveActionSheet<_SessionMenuAction>(
      context: context,
      anchor: anchor,
      title: session.title,
      sections: [
        AdaptiveSheetSection([
          if (hasBoard)
            AdaptiveSheetAction(
              value: _SessionMenuAction.board,
              label: 'Open board',
              subtitle: needsYou > 0
                  ? '$needsYou need${needsYou == 1 ? 's' : ''} you'
                  : provider.sessionProjects.names[projectId],
              icon: Icons.view_kanban_outlined,
            ),
          AdaptiveSheetAction(
            value: _SessionMenuAction.pin,
            label: isPinned ? 'Unpin' : 'Pin',
            icon: isPinned ? Icons.push_pin : Icons.push_pin_outlined,
            iconColor: isPinned ? theme.colorScheme.primary : null,
          ),
          AdaptiveSheetAction(
            value: _SessionMenuAction.project,
            label: 'Move to project',
            subtitle: switch (provider.sessionProjects.projectOf(session.id)) {
              final id? => provider.sessionProjects.names[id],
              null => null,
            },
            icon: Icons.drive_file_move_outline,
          ),
          AdaptiveSheetAction(
            value: _SessionMenuAction.notifications,
            label: notifEnabled
                ? 'Turn notifications off'
                : 'Turn notifications on',
            icon: notifEnabled
                ? Icons.notifications_active
                : Icons.notifications_off_outlined,
            iconColor: notifEnabled ? theme.colorScheme.primary : null,
          ),
          const AdaptiveSheetAction(
            value: _SessionMenuAction.rename,
            label: 'Rename',
            icon: Icons.edit_outlined,
          ),
          if (!_selectionMode)
            const AdaptiveSheetAction(
              value: _SessionMenuAction.select,
              label: 'Select',
              icon: Icons.checklist,
            ),
          if (session.isFleeting)
            AdaptiveSheetAction(
              value: _SessionMenuAction.makePermanent,
              label: 'Make permanent',
              subtitle: session.expiresAt == null
                  ? 'Fleeting. Deleted after 6 idle hours'
                  : 'Fleeting. Deleted in ${formatTimeLeft(session.expiresAt!.difference(DateTime.now()))}',
              icon: Icons.timer_off_outlined,
            ),
          if (session.delegatedBySessionId?.isNotEmpty ?? false)
            const AdaptiveSheetAction(
              value: _SessionMenuAction.detach,
              label: 'Move out from under agent',
              subtitle: 'Its questions come to you',
              icon: Icons.move_up,
            ),
        ]),
        AdaptiveSheetSection([
          if (session.backend != 'gemini')
            AdaptiveSheetAction(
              value: _SessionMenuAction.fork,
              label: session.backend == 'codex'
                  ? 'Fork thread'
                  : 'Fork session',
              icon: Icons.fork_right,
            ),
          const AdaptiveSheetAction(
            value: _SessionMenuAction.teleport,
            label: 'Teleport session',
            icon: Icons.move_up_outlined,
          ),
          const AdaptiveSheetAction(
            value: _SessionMenuAction.scheduleTask,
            label: 'Schedule a task that reports here',
            subtitle: 'Each result continues this session',
            icon: Icons.schedule_send_outlined,
          ),
          if (session.backend == 'codex')
            AdaptiveSheetAction(
              value: _SessionMenuAction.startFresh,
              label: session.freshThreadPending
                  ? 'Fresh thread ready'
                  : 'Start fresh thread',
              icon: session.freshThreadPending
                  ? Icons.check_circle_outline
                  : Icons.change_circle_outlined,
              enabled: !session.freshThreadPending,
            ),
          AdaptiveSheetAction(
            value: _SessionMenuAction.tools,
            label: session.backend == 'codex'
                ? 'Thread tools'
                : 'Session tools',
            icon: Icons.tune,
            trailing: const Icon(Icons.chevron_right),
          ),
        ]),
        AdaptiveSheetSection([
          AdaptiveSheetAction(
            value: _SessionMenuAction.archive,
            label: 'Archive',
            icon: Icons.archive_outlined,
            iconColor: context.palette.shade(Colors.orange, 300),
            textColor: context.palette.shade(Colors.orange, 300),
          ),
          AdaptiveSheetAction(
            value: _SessionMenuAction.delete,
            label: 'Delete',
            icon: Icons.delete_outline,
            iconColor: context.palette.shade(Colors.red, 300),
            textColor: context.palette.shade(Colors.red, 300),
          ),
        ]),
      ],
    );
    if (action == null || !context.mounted) return;

    switch (action) {
      case _SessionMenuAction.board:
        if (projectId != null) {
          await BoardScreen.open(context, projectId, chatId: session.id);
        }
      case _SessionMenuAction.pin:
        provider.toggleSessionPin(session.id);
      case _SessionMenuAction.project:
        await _moveToProject(context, provider, [session], anchor: anchor);
      case _SessionMenuAction.notifications:
        provider.toggleSessionNotifications(session.id);
      case _SessionMenuAction.rename:
        _showRenameDialog(context, session);
      case _SessionMenuAction.select:
        _enterSelection(session);
      case _SessionMenuAction.makePermanent:
        provider.makeSessionPermanent(session.id, serverId: session.serverId);
      case _SessionMenuAction.detach:
        provider.detachSession(session.id, serverId: session.serverId);
      case _SessionMenuAction.fork:
        await _forkSession(context, session);
      case _SessionMenuAction.teleport:
        _showTeleportSessionSheet(context, session);
      case _SessionMenuAction.scheduleTask:
        final outcome = await showTaskEditor(
          context,
          serverId: session.serverId.isEmpty ? null : session.serverId,
          linkSessionId: session.id,
        );
        if (outcome == TaskEditorOutcome.saved && context.mounted) {
          showTaskSaveSnackBar(context);
        }
      case _SessionMenuAction.startFresh:
        await _confirmStartFreshThread(context, session);
      case _SessionMenuAction.tools:
        await _showSessionToolsMenu(context, session, anchor: anchor);
      case _SessionMenuAction.archive:
        await _confirmArchiveSession(context, session);
      case _SessionMenuAction.delete:
        await _confirmDeleteSession(context, session);
    }
  }

  Future<void> _showSessionToolsMenu(
    BuildContext context,
    Session session, {
    Rect? anchor,
  }) async {
    final provider = context.read<ChatProvider>();
    final action = await showAdaptiveActionSheet<_SessionToolsAction>(
      context: context,
      anchor: anchor,
      title: session.backend == 'codex' ? 'Thread tools' : 'Session tools',
      sections: [
        AdaptiveSheetSection([
          if (session.backend == 'codex') ...[
            const AdaptiveSheetAction(
              value: _SessionToolsAction.compact,
              label: 'Compact thread',
              icon: Icons.compress,
            ),
            const AdaptiveSheetAction(
              value: _SessionToolsAction.rollback,
              label: 'Rollback last turn',
              icon: Icons.history,
            ),
          ],
          const AdaptiveSheetAction(
            value: _SessionToolsAction.clearContext,
            label: 'Clear context',
            icon: Icons.refresh,
          ),
          if (_isClaude(session.backend))
            AdaptiveSheetAction(
              value: _SessionToolsAction.blockedTools,
              label: 'Blocked tools',
              subtitle: () {
                final blocked = provider.getDisallowedTools(session.id);
                return blocked.isEmpty
                    ? 'None blocked'
                    : '${blocked.length} blocked';
              }(),
              icon: Icons.block,
            ),
          if (_isClaude(session.backend) &&
              provider.supportsAdditionalDirectories(session.serverId))
            AdaptiveSheetAction(
              value: _SessionToolsAction.extraFolders,
              label: 'Extra folders',
              subtitle: _folderCount(
                provider.getAdditionalDirectories(session.id).length,
              ),
              icon: Icons.create_new_folder_outlined,
            ),
          AdaptiveSheetAction(
            value: _SessionToolsAction.instructions,
            label: session.backend == 'codex'
                ? 'Additional instructions'
                : 'System prompt',
            icon: Icons.description_outlined,
          ),
        ]),
      ],
    );
    if (action == null || !context.mounted) return;

    switch (action) {
      case _SessionToolsAction.compact:
        provider.compactCodexThread(session.id);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Codex compact requested')),
        );
      case _SessionToolsAction.rollback:
        await _confirmCodexRollback(context, session);
      case _SessionToolsAction.clearContext:
        await _confirmClearContext(context, session);
      case _SessionToolsAction.blockedTools:
        _showBlockedToolsDialog(context, session);
      case _SessionToolsAction.extraFolders:
        await showExtraFoldersDialog(
          context,
          provider: provider,
          sessionId: session.id,
          serverId: session.serverId,
        );
      case _SessionToolsAction.instructions:
        _showSystemPromptDialog(context, session);
    }
  }

  void _showTeleportHistory(BuildContext context) {
    final provider = context.read<ChatProvider>();
    showDialog<void>(
      context: context,
      builder: (dialogContext) => TransferHistoryDialog(
        load: provider.sessionTeleportHistory,
        itemBuilder: (context, job) {
          final completed = job['phase'] == 'completed';
          final result = job['result'] as Map?;
          final session = result?['session'] as Map?;
          final destination = job['destinationServerId'] as String?;
          final source = provider.sessions
              .where(
                (s) =>
                    s.serverId == job['serverId'] && s.id == job['sessionId'],
              )
              .firstOrNull;
          final progress = teleportProgress(job);
          final label = switch (job['phase']) {
            'completed' => 'Complete',
            'failed' => 'Paused',
            'preparing' => 'Preparing',
            'importing' => 'Restoring session',
            'finalizing' => 'Finishing',
            'transferring' => 'Transferring',
            _ => 'Waiting for connection',
          };
          return ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              session?['title'] as String? ??
                  source?.title ??
                  'Session transfer',
            ),
            subtitle: Text(
              '${job['serverName']} → ${job['destinationServerName'] ?? 'Destination'}\n$label${progress.total > 0 && !completed ? ' · ${(progress.done / progress.total * 100).round()}%' : ''}${job['warning'] != null ? '\n${job['warning']}' : ''}${job['error'] != null ? '\n${job['error']}' : ''}',
            ),
            trailing: destination == null
                ? null
                : TextButton(
                    onPressed: completed && session != null
                        ? () {
                            Navigator.pop(dialogContext);
                            _openSession(
                              this.context,
                              sessionId: session['id'] as String,
                              serverId: destination,
                            );
                          }
                        : source == null
                        ? null
                        : () {
                            Navigator.pop(dialogContext);
                            _showTeleportSessionSheet(
                              this.context,
                              source,
                              resume: job,
                            );
                          },
                    child: Text(completed ? 'Open' : 'Resume'),
                  ),
          );
        },
      ),
    );
  }

  String _sessionTransferStageLabel(SessionTransferStage stage) {
    return switch (stage) {
      SessionTransferStage.exporting => 'Packing session history…',
      SessionTransferStage.waiting => 'Waiting for connection…',
      SessionTransferStage.transferring => 'Transferring between computers…',
      SessionTransferStage.importing => 'Restoring session…',
      SessionTransferStage.finalizing => 'Finishing transfer…',
    };
  }

  /// Asks how to transfer a very large transcript. Returns true to truncate,
  /// false to keep it whole, and null to cancel.
  Future<bool?> _confirmLargeTranscript(
    BuildContext context, {
    required int fullBytes,
    required int truncatedBytes,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Large transcript'),
        content: Text(
          'Full: ${formatBytes(fullBytes)}\n'
          'Truncated: ${formatBytes(truncatedBytes)}\n\n'
          'Truncating keeps the first 1 KB of each large tool output. '
          'Remember search finds the same results, but those outputs '
          'can no longer be read in full.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Truncate'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep full'),
          ),
        ],
      ),
    );
  }

  void _showTeleportSessionSheet(
    BuildContext context,
    Session session, {
    Map<String, dynamic>? resume,
  }) {
    final provider = context.read<ChatProvider>();
    final connectedServers = provider.serverConfigs
        .where(
          (server) =>
              provider.connMgr.statusOf(server.id) ==
              ConnectionStatus.connected,
        )
        .toList();
    if (connectedServers.isEmpty || session.serverId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'The source computer must be connected to transfer this session',
          ),
        ),
      );
      return;
    }

    var destinationServerId =
        connectedServers
            .where((server) => server.id != session.serverId)
            .firstOrNull
            ?.id ??
        connectedServers
            .where((server) => server.id == session.serverId)
            .firstOrNull
            ?.id ??
        connectedServers.first.id;

    String initialBackendFor(String serverId) {
      final backends = provider.backendsForServer(serverId);
      final sourceBackend = session.backend ?? 'claude';
      if (serverId == session.serverId && backends.length > 1) {
        return backends.firstWhere(
          (backend) => backend != sourceBackend,
          orElse: () => sourceBackend,
        );
      }
      return backends.contains(sourceBackend)
          ? sourceBackend
          : backends.firstOrNull ?? 'claude';
    }

    String initialCwdFor(String serverId) {
      if (serverId == session.serverId) return session.cwd;
      final configured = connectedServers
          .where((server) => server.id == serverId)
          .firstOrNull
          ?.defaultCwd;
      return configured?.isNotEmpty == true ? configured! : session.cwd;
    }

    destinationServerId =
        resume?['destinationServerId'] as String? ?? destinationServerId;
    var destinationBackend =
        resume?['targetBackend'] as String? ??
        initialBackendFor(destinationServerId);
    var move = resume == null || resume['mode'] == 'move';
    var transferring = false;
    SessionTransferStage? stage;
    var progressDone = 0;
    var progressTotal = 0;
    String? error;
    final cwdController = TextEditingController(
      text:
          resume?['targetCwd'] as String? ?? initialCwdFor(destinationServerId),
    );

    showAppBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            // Teleport lands in Claude or Codex; Gemini has no import yet.
            final destinationBackends = provider
                .backendsForServer(destinationServerId)
                .where((backend) => backend != 'gemini')
                .toList();
            if (!destinationBackends.contains(destinationBackend)) {
              destinationBackend = destinationBackends.firstOrNull ?? 'claude';
            }
            final sameNativeTarget =
                destinationServerId == session.serverId &&
                destinationBackend == (session.backend ?? 'claude');
            final exactClaudeMove =
                move &&
                destinationServerId != session.serverId &&
                (session.backend ?? 'claude') == 'claude' &&
                destinationBackend == 'claude';

            Future<void> startTransfer() async {
              if (cwdController.text.trim().isEmpty) {
                setSheetState(() => error = 'Choose a destination folder.');
                return;
              }
              if (move && sameNativeTarget) {
                setSheetState(
                  () => error =
                      'A move on the same computer must switch harnesses. '
                      'Choose Clone to duplicate it instead.',
                );
                return;
              }
              setSheetState(() {
                transferring = true;
                error = null;
                stage = SessionTransferStage.exporting;
              });
              try {
                // A resumed job keeps the choice it was started with.
                var truncateTranscript = resume?['transcript'] == 'truncated';
                if (resume == null) {
                  final size = await provider.estimateSessionTransfer(session);
                  if (size.fullBytes >= _largeTranscriptBytes &&
                      size.truncatedBytes < size.fullBytes) {
                    if (!sheetContext.mounted) return;
                    final truncate = await _confirmLargeTranscript(
                      sheetContext,
                      fullBytes: size.fullBytes,
                      truncatedBytes: size.truncatedBytes,
                    );
                    if (!sheetContext.mounted) return;
                    if (truncate == null) {
                      setSheetState(() {
                        transferring = false;
                        stage = null;
                      });
                      return;
                    }
                    truncateTranscript = truncate;
                  }
                }
                final result = await provider.transferSession(
                  source: session,
                  destinationServerId: destinationServerId,
                  destinationCwd: cwdController.text,
                  destinationBackend: destinationBackend,
                  move: move,
                  truncateTranscript: truncateTranscript,
                  resumeJobId: resume?['jobId'] as String?,
                  keepWatching: () => sheetContext.mounted,
                  onProgress: (done, total) {
                    if (!sheetContext.mounted) return;
                    setSheetState(() {
                      progressDone = done;
                      progressTotal = total;
                    });
                  },
                  onStage: (next) {
                    if (!sheetContext.mounted) return;
                    setSheetState(() => stage = next);
                  },
                );
                if (!sheetContext.mounted || result == null) return;
                Navigator.pop(sheetContext);
                final verb = move ? 'moved' : 'cloned';
                final resumeDescription = result.exactNativeResume
                    ? 'with its native Claude thread'
                    : 'with a new ${backendName(destinationBackend)} thread';
                if (!context.mounted) return;
                showDialog<void>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    title: Text('Session $verb'),
                    content: Text(
                      result.warning ?? 'Ready $resumeDescription.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialogContext),
                        child: const Text('Done'),
                      ),
                      FilledButton(
                        onPressed: () {
                          Navigator.pop(dialogContext);
                          _openSession(
                            context,
                            sessionId: result.session.id,
                            serverId: result.session.serverId,
                          );
                        },
                        child: const Text('Open session'),
                      ),
                    ],
                  ),
                );
              } catch (transferError) {
                if (!sheetContext.mounted) return;
                setSheetState(() {
                  transferring = false;
                  stage = null;
                  error = transferError.toString().replaceFirst(
                    RegExp(r'^(Bad state|StateError):\s*'),
                    '',
                  );
                });
              }
            }

            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                12,
                20,
                20 + MediaQuery.viewInsetsOf(sheetContext).bottom,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.move_up_outlined),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Teleport Session',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                session.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(
                                  sheetContext,
                                ).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(
                          value: true,
                          icon: Icon(Icons.drive_file_move_outline),
                          label: Text('Move'),
                        ),
                        ButtonSegment(
                          value: false,
                          icon: Icon(Icons.copy_outlined),
                          label: Text('Clone'),
                        ),
                      ],
                      selected: {move},
                      onSelectionChanged:
                          transferring || resume != null || resume != null
                          ? null
                          : (selection) {
                              setSheetState(() {
                                move = selection.first;
                                error = null;
                              });
                            },
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      key: ValueKey('teleport-server-$destinationServerId'),
                      initialValue: destinationServerId,
                      decoration: const InputDecoration(
                        labelText: 'Destination computer',
                        border: OutlineInputBorder(),
                      ),
                      items: connectedServers
                          .map(
                            (server) => DropdownMenuItem(
                              value: server.id,
                              child: Text(server.name),
                            ),
                          )
                          .toList(),
                      onChanged: transferring || resume != null
                          ? null
                          : (serverId) {
                              if (serverId == null) return;
                              setSheetState(() {
                                destinationServerId = serverId;
                                destinationBackend = initialBackendFor(
                                  serverId,
                                );
                                cwdController.text = initialCwdFor(serverId);
                                error = null;
                              });
                            },
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      key: ValueKey(
                        'teleport-backend-$destinationServerId-$destinationBackend',
                      ),
                      initialValue: destinationBackend,
                      decoration: const InputDecoration(
                        labelText: 'Harness',
                        border: OutlineInputBorder(),
                      ),
                      items: destinationBackends
                          .map(
                            (backend) => DropdownMenuItem(
                              value: backend,
                              child: Text(backendName(backend)),
                            ),
                          )
                          .toList(),
                      onChanged: transferring || resume != null
                          ? null
                          : (backend) {
                              if (backend == null) return;
                              setSheetState(() {
                                destinationBackend = backend;
                                error = null;
                              });
                            },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: cwdController,
                      enabled: !transferring && resume == null,
                      decoration: InputDecoration(
                        labelText: 'Destination project folder',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          tooltip: 'Browse',
                          onPressed: transferring
                              ? null
                              : () async {
                                  final selected = await _showFolderBrowser(
                                    sheetContext,
                                    provider,
                                    serverId: destinationServerId,
                                  );
                                  if (selected == null ||
                                      !sheetContext.mounted) {
                                    return;
                                  }
                                  setSheetState(() {
                                    cwdController.text = selected;
                                    error = null;
                                  });
                                },
                          icon: const Icon(Icons.folder_open),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Theme.of(
                          sheetContext,
                        ).colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        exactClaudeMove
                            ? 'The native Claude thread, SocketAgent history, '
                                  'tasks, and plans will resume intact.'
                            : 'SocketAgent history, tasks, and plans will move '
                                  'intact. The destination harness starts a new '
                                  'native thread with handoff context.',
                        style: Theme.of(sheetContext).textTheme.bodySmall,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Project files are not copied. The destination folder '
                      'must already contain the project checkout and any files '
                      'the session needs.',
                      style: Theme.of(sheetContext).textTheme.bodySmall,
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(sheetContext).colorScheme.error,
                        ),
                      ),
                    ],
                    if (transferring && stage != null) ...[
                      const SizedBox(height: 16),
                      Text(_sessionTransferStageLabel(stage!)),
                      if (progressTotal > 0) ...[
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          value: (progressDone / progressTotal).clamp(0, 1),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${(progressDone / progressTotal * 100).round()}%',
                        ),
                      ],
                      const SizedBox(height: 8),
                      const Text(
                        'You can close this view. The computers will keep transferring, even if your phone disconnects.',
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        child: const Text('Close'),
                      ),
                    ],
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: transferring ? null : startTransfer,
                      icon: Icon(move ? Icons.move_up : Icons.copy_outlined),
                      label: Text(
                        resume != null
                            ? 'Resume transfer'
                            : move
                            ? 'Move session'
                            : 'Clone session',
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    ).whenComplete(cwdController.dispose);
  }

  void _showBlockedToolsDialog(BuildContext context, Session session) {
    final provider = context.read<ChatProvider>();
    final allTools = provider.availableTools;
    final currentBlocked = Set<String>.from(
      provider.getDisallowedTools(session.id),
    );

    if (allTools.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No tools available yet — open the session first to load the tools list',
          ),
        ),
      );
      return;
    }

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            title: const Text('Blocked Tools'),
            content: SizedBox(
              width: double.maxFinite,
              height: 400,
              child: ListView.builder(
                itemCount: allTools.length,
                itemBuilder: (_, index) {
                  final tool = allTools[index];
                  final isBlocked = currentBlocked.contains(tool);
                  return CheckboxListTile(
                    dense: true,
                    title: Text(tool, style: const TextStyle(fontSize: 13)),
                    value: isBlocked,
                    onChanged: (val) {
                      setDialogState(() {
                        if (val == true) {
                          currentBlocked.add(tool);
                        } else {
                          currentBlocked.remove(tool);
                        }
                      });
                    },
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              if (currentBlocked.isNotEmpty)
                TextButton(
                  onPressed: () {
                    setDialogState(() => currentBlocked.clear());
                  },
                  child: const Text('Clear All'),
                ),
              TextButton(
                onPressed: () {
                  provider.setDisallowedTools(
                    session.id,
                    currentBlocked.toList(),
                  );
                  Navigator.pop(ctx);
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showSystemPromptDialog(BuildContext context, Session session) {
    final provider = context.read<ChatProvider>();
    final sessionPrompt = provider.getSessionSystemPrompt(session.id);
    final serverDefault = provider.getEffectiveSystemPrompt(session.id);
    final controller = TextEditingController(text: sessionPrompt);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          session.backend == 'codex'
              ? 'Additional Instructions'
              : 'System Prompt',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (serverDefault.isNotEmpty && sessionPrompt.isEmpty) ...[
              Text(
                'Computer default:',
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurface.withAlpha(128),
                ),
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  serverDefault.length > 200
                      ? '${serverDefault.substring(0, 200)}...'
                      : serverDefault,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(
                      context,
                    ).colorScheme.onSurface.withAlpha(178),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Override for this session (leave empty to use computer default):',
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurface.withAlpha(128),
                ),
              ),
              const SizedBox(height: 4),
            ] else ...[
              Text(
                session.backend == 'codex'
                    ? 'Developer instructions sent to Codex for this session:'
                    : 'Extra instructions appended to the default agent prompt:',
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurface.withAlpha(128),
                ),
              ),
              const SizedBox(height: 8),
            ],
            TextField(
              controller: controller,
              maxLines: 6,
              decoration: InputDecoration(
                hintText: 'e.g. Always respond in Spanish...',
                border: const OutlineInputBorder(),
                filled: true,
                fillColor: Theme.of(
                  context,
                ).colorScheme.surfaceContainerHighest,
              ),
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          if (sessionPrompt.isNotEmpty)
            TextButton(
              onPressed: () {
                provider.setSessionSystemPrompt(session.id, '');
                Navigator.pop(ctx);
              },
              child: const Text('Clear Override'),
            ),
          TextButton(
            onPressed: () {
              provider.setSessionSystemPrompt(
                session.id,
                controller.text.trim(),
              );
              Navigator.pop(ctx);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  void _showRenameDialog(BuildContext context, Session session) {
    final controller = TextEditingController(
      text: session.title == 'Untitled' ? '' : session.title,
    );
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename Session'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Session name'),
          onSubmitted: (value) {
            final name = value.trim();
            if (name.isNotEmpty) {
              context.read<ChatProvider>().renameSession(session.id, name);
            }
            Navigator.pop(ctx);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              final name = controller.text.trim();
              if (name.isNotEmpty) {
                context.read<ChatProvider>().renameSession(session.id, name);
              }
              Navigator.pop(ctx);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<bool> _confirmArchiveSession(
    BuildContext context,
    Session session,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Archive Session'),
        content: Text(
          'Archive "${session.title}"? Removes it from the list and stores history in the archive. You can restore it from the Archive screen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.orange.shade700,
            ),
            onPressed: () {
              Navigator.pop(ctx, true);
              context.read<ChatProvider>().archiveSession(
                session.id,
                serverId: session.serverId,
              );
            },
            child: const Text('Archive'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  Future<bool> _confirmDeleteSession(
    BuildContext context,
    Session session,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Session'),
        content: Text('Delete "${session.title}"? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () {
              Navigator.pop(ctx, true);
              context.read<ChatProvider>().deleteSession(
                session.id,
                serverId: session.serverId,
              );
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  Future<void> _confirmClearContext(
    BuildContext context,
    Session session,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Context'),
        content: const Text(
          'This will archive the conversation history and start fresh. '
          'The session will be kept but the agent will have no memory of previous messages.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              context.read<ChatProvider>().clearSessionContext(session.id);
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('Clearing context')));
            },
            child: const Text('Clear'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmStartFreshThread(
    BuildContext context,
    Session session,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Start a new thread?'),
        content: const Text(
          'Continue this session with less context. Its name, pin, and chat history stay here. '
          'The agent can use Remember to look up earlier transcripts.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Start new thread'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    try {
      await context.read<ChatProvider>().requestSessionMemoryRollover(
        sessionId: session.id,
        serverId: session.serverId,
      );
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Fresh thread ready')));
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not queue fresh thread: $error')),
      );
    }
  }

  Future<void> _forkSession(BuildContext context, Session session) async {
    if (!await _requireSubscription(serverId: session.serverId)) return;
    if (!context.mounted) return;

    try {
      context.read<ChatProvider>().forkSession(
        session.id,
        serverId: session.serverId,
      );
    } on StateError catch (error) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not fork: ${error.message}')),
      );
      return;
    }
    openConversation(context);
  }

  Future<void> _confirmCodexRollback(
    BuildContext context,
    Session session,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rollback Codex Turn?'),
        content: const Text(
          'This asks Codex to remove the latest turn from the native thread. It does not restore files.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Rollback'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    context.read<ChatProvider>().rollbackCodexThread(session.id);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Codex rollback requested')));
  }

  /// The row for a root chat and the agent chats under it, from
  /// [_rowCache] when nothing it shows has changed.
  Widget _sessionRow(BuildContext context, SessionTreeNode node) {
    final provider = context.read<ChatProvider>();
    final inputs = <Object?>[
      for (final session in node.sessions) ...[
        session,
        provider.isSessionPinned(session.id),
        provider.isSessionWaitingOnAgent(session),
      ],
    ];
    final key = _sessionKey(node.session);
    final cached = _rowCache[key];
    if (cached != null && listEquals(cached.inputs, inputs)) return cached.row;
    final row = _buildSessionTreeNode(context, node);
    _rowCache[key] = (inputs: inputs, row: row);
    return row;
  }

  Widget _buildSessionTreeNode(
    BuildContext context,
    SessionTreeNode node, {
    int depth = 0,
  }) {
    final tile = _buildSessionTile(
      context,
      node.session,
      compact: depth > 0,
      delegated: depth > 0,
    );
    final subagents = node.session.subagents;
    final row = subagents.isEmpty
        ? tile
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              tile,
              SessionSubagentRows(
                subagents: subagents,
                onOpen: _selectionMode
                    ? null
                    : (subagent) =>
                          _openSubagent(context, node.session, subagent),
              ),
            ],
          );
    if (node.children.isEmpty) return row;

    // Groups start collapsed and show only working agents (with the agents
    // above them). Searching shows every match.
    final groupKey = _sessionKey(node.session);
    final expanded =
        _expandedDelegatedParents.contains(groupKey) ||
        _searchQuery.trim().isNotEmpty;
    final visibleChildren = expanded
        ? node.children
        : filterSessionForest(
            node.children,
            (session) => session.running || session.subagents.isNotEmpty,
          );
    final descendantCount = node.sessionCount - 1;
    final runningCount = node.sessions
        .skip(1)
        .where((session) => session.running)
        .length;
    final theme = Theme.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        row,
        InkWell(
          key: Key('delegated-group-$groupKey'),
          onTap: () {
            setState(() {
              if (!_expandedDelegatedParents.remove(groupKey)) {
                _expandedDelegatedParents.add(groupKey);
              }
            });
          },
          child: Padding(
            padding: EdgeInsets.fromLTRB(20.0 + (depth * 16), 2, 12, 6),
            child: Row(
              children: [
                Icon(
                  Icons.account_tree_outlined,
                  size: 16,
                  color: theme.colorScheme.primary.withAlpha(180),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    '$descendantCount agent session'
                    '${descendantCount == 1 ? '' : 's'}'
                    '${runningCount > 0 ? ' · $runningCount working' : ''}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: runningCount > 0
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurface.withAlpha(145),
                    ),
                  ),
                ),
                Icon(
                  expanded ? Icons.expand_less : Icons.expand_more,
                  size: 19,
                  color: theme.colorScheme.onSurface.withAlpha(130),
                ),
              ],
            ),
          ),
        ),
        if (visibleChildren.isNotEmpty)
          Container(
            margin: EdgeInsets.only(left: 20.0 + (depth * 16)),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: theme.colorScheme.primary.withAlpha(75),
                  width: 2,
                ),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < visibleChildren.length; i++) ...[
                  _buildSessionTreeNode(
                    context,
                    visibleChildren[i],
                    depth: depth + 1,
                  ),
                  if (i != visibleChildren.length - 1)
                    Divider(
                      height: 1,
                      indent: 40,
                      color: theme.colorScheme.outlineVariant.withAlpha(65),
                    ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildSessionTile(
    BuildContext context,
    Session session, {
    bool compact = false,
    bool delegated = false,
  }) {
    // Accents in the row take the backend's brand color.
    final theme = backendTheme(context, session.backend);
    final provider = context.read<ChatProvider>();
    final status = provider.sessionServerStatus(session);
    final isAvailable = provider.isSessionAvailable(session);
    final openingThisSession =
        _openingSessionKey ==
        _openSessionKey(sessionId: session.id, serverId: session.serverId);
    final showRunning = session.running && isAvailable;
    final showBusy = showRunning || openingThisSession;
    final selected = _selectedSessionKeys.contains(_sessionKey(session));
    final active = widget.sidebar && _isOpen(provider, session);
    compact = compact || widget.sidebar;
    final timeAgo = formatTimeAgo(session.lastActive);

    String displayCwd = session.cwd;
    final homePattern = RegExp(r'^/home/[^/]+/');
    final homeExact = RegExp(r'^/home/[^/]+$');
    if (homePattern.hasMatch(displayCwd)) {
      displayCwd = '~/${displayCwd.replaceFirst(homePattern, '')}';
    } else if (homeExact.hasMatch(displayCwd)) {
      displayCwd = '~';
    }

    // Lead with the stable session name; keep recent conversation text as context.
    final hasTitle = session.title.isNotEmpty && session.title != 'Untitled';
    final primaryText = hasTitle
        ? session.title
        : _projectLabelForCwd(displayCwd);
    final statusText = openingThisSession
        ? 'Opening...'
        : showRunning
        ? provider.isSessionWaitingOnAgent(session)
              ? 'Waiting on agent'
              : 'Working...'
        : timeAgo;
    final turnCountText = session.turnCount > 0
        ? '${session.turnCount} turn${session.turnCount == 1 ? '' : 's'}'
        : '';
    final metaText = [
      if (session.model case final model? when model.isNotEmpty)
        shortModelName(model),
      if (turnCountText.isNotEmpty) turnCountText,
      statusText,
      if (displayCwd.isNotEmpty) displayCwd,
    ].join(' · ');

    return Theme(
      data: theme,
      child: Dismissible(
        key: Key('${session.serverId}:${session.id}'),
        direction: !_selectionMode && isAvailable && _openingSessionKey == null
            ? DismissDirection.horizontal
            : DismissDirection.none,
        background: Container(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.only(left: 20),
          color: Colors.blue.shade700,
          child: const Icon(Icons.cleaning_services, color: Colors.white),
        ),
        secondaryBackground: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20),
          color: Colors.orange.shade700,
          child: const Icon(Icons.archive, color: Colors.white),
        ),
        confirmDismiss: (dir) async {
          if (!isAvailable) {
            _showOfflineSessionSnack(context, session);
            return false;
          }
          if (dir == DismissDirection.endToStart) {
            return _confirmArchiveSession(context, session);
          }
          await _confirmClearContext(context, session);
          return false;
        },
        child: InkWell(
          onSecondaryTapUp:
              AppPlatform.isWindows &&
                  !_selectionMode &&
                  _openingSessionKey == null
              ? (details) {
                  if (isAvailable) {
                    _showSessionContextMenu(
                      context,
                      session,
                      anchor: details.globalPosition & Size.zero,
                    );
                  } else {
                    _showOfflineSessionSnack(context, session);
                  }
                }
              : null,
          onTap: _selectionMode
              ? isAvailable
                    ? () => _toggleSessionSelection(session)
                    : () => _showOfflineSessionSnack(context, session)
              // Offline sessions open read-only on the phone's cached copy.
              : _openingSessionKey == null
              ? () => _openSession(
                  context,
                  sessionId: session.id,
                  serverId: session.serverId,
                )
              : null,
          // Long-press opens the session menu, which has Select in it.
          onLongPress: isAvailable
              ? _openingSessionKey == null
                    ? () => _showSessionContextMenu(context, session)
                    : null
              : () => _showOfflineSessionSnack(context, session),
          child: Opacity(
            opacity: isAvailable ? 1 : 0.48,
            child: SessionBackendWatermark(
              backend: session.backend ?? 'claude',
              compact: compact,
              child: Container(
                decoration: BoxDecoration(
                  color: selected || active
                      ? theme.colorScheme.primary.withAlpha(28)
                      : null,
                  gradient: selected || active
                      ? null
                      : LinearGradient(
                          colors: [
                            theme.colorScheme.primary.withAlpha(30),
                            theme.colorScheme.primary.withAlpha(0),
                          ],
                          stops: const [0, .7],
                        ),
                  borderRadius: BorderRadius.circular(widget.sidebar ? 8 : 0),
                  border: active
                      ? Border.all(
                          color: theme.colorScheme.primary.withAlpha(90),
                        )
                      : null,
                ),
                margin: widget.sidebar
                    ? const EdgeInsets.symmetric(horizontal: 6, vertical: 2)
                    : null,
                padding: EdgeInsets.fromLTRB(compact ? 10 : 12, 8, 8, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2, right: 8),
                      child: _selectionMode
                          ? Checkbox(
                              value: selected,
                              onChanged: isAvailable
                                  ? (_) => _toggleSessionSelection(session)
                                  : null,
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                            )
                          : showBusy
                          ? RunningIndicator(
                              size: 20,
                              strokeWidth: 2,
                              color: theme.colorScheme.primary,
                            )
                          : Icon(
                              delegated
                                  ? Icons.subdirectory_arrow_right
                                  : provider.isSessionPinned(session.id)
                                  ? Icons.push_pin
                                  : isAvailable
                                  ? Icons.terminal
                                  : Icons.cloud_off_outlined,
                              size: compact ? 18 : 20,
                              color: provider.isSessionPinned(session.id)
                                  ? theme.colorScheme.primary.withAlpha(180)
                                  : theme.colorScheme.onSurface.withAlpha(128),
                            ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Line 1: title, or project folder if no title.
                          Text(
                            primaryText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: compact ? 13.5 : 14,
                              color: Color.lerp(
                                theme.colorScheme.onSurface,
                                theme.colorScheme.primary,
                                0.18,
                              ),
                            ),
                          ),
                          // Line 2: recent conversation text. It listens on
                          // its own, so a reply streaming into the open chat
                          // rebuilds this line and not the list.
                          Selector<ChatProvider, String>(
                            selector: (_, provider) =>
                                provider.listPreviewFor(session).trim(),
                            builder: (context, preview, _) =>
                                preview.isEmpty || preview == primaryText.trim()
                                ? const SizedBox.shrink()
                                : Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      preview,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: theme.palette.text,
                                      ),
                                    ),
                                  ),
                          ),
                          // Line 3: turns, status or time, folder, then
                          // computer and flags as plain text.
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  metaText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: showBusy
                                        ? theme.colorScheme.primary
                                        : theme.palette.text,
                                  ),
                                ),
                              ),
                              if (session.isFleeting) ...[
                                const SizedBox(width: 6),
                                FleetingTimeLeft(session: session),
                              ],
                              if (session.serverName.isNotEmpty &&
                                  provider.serverConfigs.length > 1) ...[
                                const SizedBox(width: 6),
                                Text(
                                  session.serverName,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    color: session.serverColor != null
                                        ? Color(session.serverColor!)
                                        : theme.colorScheme.primary,
                                  ),
                                ),
                              ],
                              if (!isAvailable)
                                _metaFlag(context, _serverStatusLabel(status)),
                              if (delegated) _metaFlag(context, 'Agent'),
                              if (session.scheduledTaskId != null)
                                _metaFlag(context, 'Scheduled'),
                            ],
                          ),
                          if (session.backend == 'codex' &&
                              session.freshThreadPending) ...[
                            const SizedBox(height: 7),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: theme.colorScheme.primary.withAlpha(
                                    150,
                                  ),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.check_circle_outline,
                                    size: 16,
                                    color: theme.colorScheme.primary,
                                  ),
                                  const SizedBox(width: 7),
                                  Text(
                                    'Fresh thread ready',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: theme.colorScheme.primary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ] else if (session.backend == 'codex' &&
                              session.compactionsSinceRollover > 10)
                            SessionCompactionNotice(
                              key: ValueKey(
                                'compaction-${_sessionKey(session)}',
                              ),
                              serverId: session.serverId,
                              sessionId: session.id,
                              compactions: session.compactionsSinceRollover,
                              onStartFresh: isAvailable && !_selectionMode
                                  ? () => _confirmStartFreshThread(
                                      context,
                                      session,
                                    )
                                  : null,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// A small upper-case flag in the meta line, in place of a filled pill.
  Widget _metaFlag(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.only(left: 6),
    child: Text(
      label.toUpperCase(),
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.5,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  void _showOfflineSessionSnack(BuildContext context, Session session) {
    final server = session.serverName.isNotEmpty
        ? session.serverName
        : 'computer';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '$server is offline. Reconnect it to change this session.',
        ),
      ),
    );
  }
}

/// Full-screen folder browser for navigating a server's filesystem.
// FolderBrowserScreen is now in widgets/folder_browser_screen.dart

/// Picks the backend for a new session, and the computer too unless
/// [presetServerId] fixed it. Null when cancelled.
Future<({String? serverId, String backend})?> pickServerAndBackend(
  BuildContext context,
  ChatProvider provider, {
  String? presetServerId,
}) async {
  final connectedServers = provider.serverConfigs
      .where(
        (c) => provider.connMgr.statusOf(c.id) == ConnectionStatus.connected,
      )
      .toList();
  String? selectedServer =
      presetServerId ??
      (connectedServers.isNotEmpty
          ? connectedServers.first.id
          : provider.serverConfigs.firstOrNull?.id);
  String selectedBackend = provider.preferredBackendForServer(selectedServer);

  return showAppBottomSheet<({String? serverId, String backend})>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: adaptiveActionSheetConstraints,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (ctx, setState) {
          final supported = provider.backendsForServer(selectedServer);
          // Snap back to a valid choice if the user just changed servers.
          if (!supported.contains(selectedBackend)) {
            selectedBackend = provider.preferredBackendForServer(
              selectedServer,
            );
          }
          // Hide the server radio when a server was preselected upstream
          // (e.g., in the CWD picker) — re-asking would be confusing.
          final showServers =
              provider.serverConfigs.length > 1 && presetServerId == null;
          final showBackends = supported.length > 1;

          return AdaptiveSheetBody(
            title: 'New session',
            children: [
              if (showServers) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
                  child: Text(
                    'Computer',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                RadioGroup<String>(
                  groupValue: selectedServer,
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => selectedServer = value);
                    }
                  },
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final config in provider.serverConfigs)
                        Builder(
                          builder: (context) {
                            final status = provider.connMgr.statusOf(config.id);
                            final isConnected =
                                status == ConnectionStatus.connected;
                            return RadioListTile<String>(
                              value: config.id,
                              enabled: isConnected,
                              title: Text(config.name),
                              subtitle: Text(
                                config.useRelay
                                    ? 'Relay'
                                    : '${config.host}:${config.port}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurface.withAlpha(128),
                                ),
                              ),
                              secondary: Icon(
                                isConnected
                                    ? Icons.cloud_done
                                    : Icons.cloud_off,
                                color: isConnected
                                    ? context.palette.success
                                    : Colors.grey,
                              ),
                              dense: true,
                            );
                          },
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1),
              ],
              if (showBackends) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
                  child: Text(
                    'Backend',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                RadioGroup<String>(
                  groupValue: selectedBackend,
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => selectedBackend = value);
                    }
                  },
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final backend in supported)
                        RadioListTile<String>(
                          value: backend,
                          title: Text(_backendLabel(backend)),
                          dense: true,
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: selectedServer == null
                          ? null
                          : () => Navigator.pop(ctx, (
                              serverId: selectedServer,
                              backend: selectedBackend,
                            )),
                      child: const Text('Create'),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      );
    },
  );
}

String _backendLabel(String b) => switch (b) {
  'codex' => 'Codex (ChatGPT)',
  'gemini' => 'Gemini (Google)',
  _ => 'Claude',
};

IconData _backendIcon(String? b) => switch (b) {
  'codex' => Icons.code,
  'gemini' => Icons.auto_awesome,
  _ => Icons.psychology_alt,
};

/// Claude-only session tools also cover sessions saved before backends.
bool _isClaude(String? backend) => backend == null || backend == 'claude';
