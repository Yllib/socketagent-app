import '../widgets/composer_editor_screen.dart';
import '../widgets/browser_profile_sheet.dart';
import '../widgets/extra_folders_dialog.dart';
import '../widgets/hold_to_stop_button.dart';
import '../widgets/light_backdrop.dart';
import '../widgets/offline_watermark.dart';
import '../models/session_scheduled_tasks.dart';
import 'tasks/linked_tasks_strip.dart';
import 'tasks/tasks_screen.dart';
import '../widgets/outgoing_queue_notice.dart';
import '../services/desktop_clipboard_attachments.dart';
import '../models/chat_find.dart';
import '../models/context_meter.dart';
import '../models/message.dart' show ChatMessage, MessageType;
import '../services/desktop_composer_keys.dart';
import '../services/desktop_shortcuts.dart';
import 'package:desktop_drop/desktop_drop.dart';
import '../services/desktop_workspace_controller.dart';
import '../widgets/desktop_split_view.dart';
import '../widgets/adaptive_action_sheet.dart';
import '../widgets/claude_account_usage.dart';
import '../widgets/gemini_account_usage.dart';
import '../widgets/context_window_breakdown.dart';
import '../widgets/codex_account_usage.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../util/format.dart';
import '../services/session_panel_preferences.dart';
import '../services/pending_panel_hides.dart';
import '../widgets/panel_hide_notice.dart';
import '../main.dart' show assistVoiceTrigger;
import '../services/chat_provider.dart';
import '../services/tts_engine.dart';
import '../services/kokoro_server_engine.dart';
import '../services/websocket_service.dart';
import '../models/harness_rate_limit.dart';
import '../models/active_browser_session.dart';
import 'file_manager_screen.dart';
import 'browser_session_screen.dart';
import 'project_instructions_screen.dart';
import 'terminal_screen.dart';
import 'settings/voice_speech_screen.dart';
import 'codex_realtime_screen.dart';
import '../widgets/chat_view.dart';
import '../widgets/conversation_rewind_notice.dart';
import '../widgets/active_tasks_pane.dart';
import '../widgets/active_browser_strip.dart';
import '../widgets/session_details_page.dart';
import '../widgets/voice_button.dart';
import '../widgets/secret_manager_sheet.dart';
import '../widgets/html_plan_manager_sheet.dart';
import '../widgets/tts_playback_bar.dart';
import '../widgets/codex_goal_manager_sheet.dart';
import 'session_memory_screen.dart';
import '../widgets/session_backend_watermark.dart';
import '../config/app_palette.dart';
import '../widgets/second_ticker.dart';
import '../widgets/app_bottom_sheet.dart';
import '../models/project_board.dart' show StatusKind;
import '../services/board_store.dart';
import 'boards/board_style.dart';
import 'boards/board_view.dart' show BoardScreen;
import 'package:app/platform/app_platform.dart';
import '../models/agent_backend.dart';
import '../widgets/xr_host.dart';
import '../services/xr_workspace.dart';

/// One row of the context dialog, optionally opening onto its own rows.
///
/// Used for both the legend (swatch and share of the fill) and the plain
/// rows under it. A category's breakdown belongs here, under the category,
/// rather than in a separate block further down repeating its name.
class _ContextRow extends StatefulWidget {
  const _ContextRow({
    required this.label,
    required this.value,
    this.color,
    this.share,
    this.children = const [],
  });

  final String label;
  final String value;

  /// Legend swatch, matching this category's segment in the bar.
  final Color? color;

  /// Percent of the bar's filled part, for legend rows.
  final double? share;

  final List<Widget> children;

  @override
  State<_ContextRow> createState() => _ContextRowState();
}

class _ContextRowState extends State<_ContextRow> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isLegend = widget.color != null;
    final canExpand = widget.children.isNotEmpty;

    final row = Padding(
      padding: EdgeInsets.symmetric(vertical: isLegend ? 3 : 2),
      child: Row(
        children: [
          SizedBox(
            width: 18,
            child: canExpand
                ? Icon(
                    _expanded
                        ? Icons.keyboard_arrow_down
                        : Icons.keyboard_arrow_right,
                    size: 16,
                    color: theme.colorScheme.onSurface.withAlpha(150),
                  )
                : null,
          ),
          if (isLegend) ...[
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: widget.color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              widget.label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: isLegend ? 13 : 12,
                color: isLegend
                    ? theme.colorScheme.onSurface
                    : theme.colorScheme.onSurface.withAlpha(178),
              ),
            ),
          ),
          Text(
            widget.value,
            style: TextStyle(
              fontSize: isLegend ? 13 : 12,
              fontWeight: isLegend ? FontWeight.w500 : FontWeight.normal,
              color: theme.colorScheme.onSurface.withAlpha(
                isLegend ? 178 : 200,
              ),
            ),
          ),
          if (widget.share != null)
            SizedBox(
              width: 44,
              child: Text(
                '${widget.share!.toStringAsFixed(0)}%',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 13,
                  color: theme.colorScheme.onSurface.withAlpha(128),
                ),
              ),
            ),
        ],
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        canExpand
            ? InkWell(
                onTap: () => setState(() => _expanded = !_expanded),
                child: row,
              )
            : row,
        if (_expanded)
          Padding(
            padding: const EdgeInsets.only(left: 18, bottom: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: widget.children,
            ),
          ),
      ],
    );
  }
}

/// A block of context rows behind its own header.
///
/// Collapsed by default: all three run long enough to bury the bar and the
/// legend, which are what the dialog is for. The header carries the block's
/// total so the useful number reads without opening it, and opening it leads
/// with a line saying what the block is, because the row names alone did not
/// say.
class _ContextSection extends StatefulWidget {
  const _ContextSection({
    required this.title,
    required this.total,
    required this.hint,
    required this.children,
  });

  final String title;
  final String total;
  final String hint;
  final List<Widget> children;

  @override
  State<_ContextSection> createState() => _ContextSectionState();
}

class _ContextSectionState extends State<_ContextSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Icon(
                  _expanded
                      ? Icons.keyboard_arrow_down
                      : Icons.keyboard_arrow_right,
                  size: 18,
                  color: theme.colorScheme.onSurface.withAlpha(150),
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    widget.title,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface.withAlpha(200),
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  widget.total,
                  style: TextStyle(
                    fontSize: 12,
                    color: theme.colorScheme.onSurface.withAlpha(150),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.only(left: 22, bottom: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    widget.hint,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.35,
                      color: theme.colorScheme.onSurface.withAlpha(140),
                    ),
                  ),
                ),
                ...widget.children,
              ],
            ),
          ),
      ],
    );
  }
}

Future<void> openConversation(
  BuildContext context, {
  bool autoStartVoice = false,
}) async {
  if (AppPlatform.isWindows) {
    context.read<DesktopWorkspaceController>().openConversation();
    Navigator.of(context).popUntil((route) => route.isFirst);
    return;
  }
  // From an extra XR window, the chat opens in the app window.
  if (XrWindowScope.contains(context)) {
    return openChatInAppWindow(autoStartVoice: autoStartVoice);
  }
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => HomeScreen(autoStartVoice: autoStartVoice),
    ),
  );
}

/// The chat window. Its theme takes the active session's backend color, so
/// accents throughout the conversation read as Claude or Codex.
class HomeScreen extends StatelessWidget {
  final bool autoStartVoice;

  final bool embedded;
  final bool visible;
  final bool sidebarVisible;
  final VoidCallback? onToggleSidebar;
  const HomeScreen({
    super.key,
    this.autoStartVoice = false,
    this.embedded = false,
    this.visible = true,
    this.sidebarVisible = false,
    this.onToggleSidebar,
  });

  @override
  Widget build(BuildContext context) => Selector<ChatProvider, String?>(
    selector: (_, provider) => provider.activeSessionBackend,
    builder: (context, backend, child) => Theme(
      data: backend == null
          ? Theme.of(context)
          : backendTheme(context, backend),
      child: child!,
    ),
    child: _ChatScreen(
      autoStartVoice: autoStartVoice,
      embedded: embedded,
      visible: visible,
      sidebarVisible: sidebarVisible,
      onToggleSidebar: onToggleSidebar,
    ),
  );
}

class _ChatScreen extends StatefulWidget {
  final bool autoStartVoice;
  final bool embedded;
  final bool visible;
  final bool sidebarVisible;
  final VoidCallback? onToggleSidebar;
  const _ChatScreen({
    required this.autoStartVoice,
    required this.embedded,
    required this.visible,
    required this.sidebarVisible,
    required this.onToggleSidebar,
  });

  @override
  State<_ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<_ChatScreen> {
  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final GlobalKey<ChatViewState> _chatViewKey = GlobalKey();
  StreamSubscription? _speechSub;
  StreamSubscription<String>? _speechErrorSub;
  StreamSubscription<DesktopShortcut>? _findShortcutSub;
  String? _trackedSessionId;
  bool _showCommandPicker = false;
  String _commandFilter = '';
  bool _pttPressed = false;
  bool _pttStartChecking = false;
  bool _followLatest = true;
  bool _fileDragOver = false;
  final _findController = TextEditingController();
  late final _findFocus = FocusNode(onKeyEvent: _handleFindKey);
  bool _findOpen = false;
  List<ChatMessage> _findMatches = const [];
  int _findIndex = 0;

  /// The match ChatView still has to scroll to; cleared once it arrives so
  /// the user can scroll away without the view pulling back.
  String? _findTargetId;
  SessionPanelPreferences? _panelPreferences;
  final _pendingPanelHides = PendingPanelHides();

  void _panelHidesChanged() {
    if (mounted) setState(() {});
  }

  Widget? _panelHideNotice(
    ChatProvider provider,
    SessionPanel panel,
    String label,
  ) {
    final server = provider.activeSessionServerId;
    final session = provider.activeSessionId;
    if (!_pendingPanelHides.contains(server, session, panel)) return null;
    return PanelHideNotice(
      label: label,
      onCancel: () => _pendingPanelHides.cancel(server, session, panel),
    );
  }

  bool _panelHidden(ChatProvider provider, SessionPanel panel) =>
      _panelPreferences?.isHidden(
        provider.activeSessionServerId,
        provider.activeSessionId,
        panel,
        _panelContent(provider, panel),
      ) ??
      false;

  /// What [panel] shows right now, as ids. A hide covers these items only,
  /// so a new browser, plan, task list or agent brings the panel back.
  List<String> _panelContent(ChatProvider provider, SessionPanel panel) =>
      switch (panel) {
        SessionPanel.browser => [
          for (final browser in provider.activeBrowserSessions) browser.key,
        ],
        SessionPanel.codexPlan => [
          // Only Codex sessions have plans; skip the scan for the rest.
          if (provider.activeSessionBackend == 'codex')
            if (provider.messages.reversed
                    .where((m) => m.type == MessageType.codexPlan)
                    .firstOrNull
                    ?.id
                case final id?)
              id,
        ],
        SessionPanel.tasks => [
          for (final todo in provider.todos) '${todo['content'] ?? ''}',
        ],
        SessionPanel.activity => provider.activePaneTasks.keys.toList(),
      };

  /// Panels hidden while they still have something to show.
  List<SessionPanel> _hiddenPanels(ChatProvider provider) => [
    for (final panel in SessionPanel.values)
      if (_panelContent(provider, panel).isNotEmpty &&
          _panelHidden(provider, panel))
        panel,
  ];

  void _setPanelHidden(ChatProvider provider, SessionPanel panel, bool hidden) {
    final preferences = _panelPreferences;
    final server = provider.activeSessionServerId;
    final session = provider.activeSessionId;
    if (preferences == null || server == null || session == null) return;
    if (hidden) {
      final content = _panelContent(provider, panel);
      _pendingPanelHides.request(server, session, panel, () {
        unawaited(
          preferences.setHidden(server, session, panel, true, content: content),
        );
      });
      return;
    }
    _pendingPanelHides.cancel(server, session, panel);
    setState(() {
      unawaited(
        preferences.setHidden(
          provider.activeSessionServerId,
          provider.activeSessionId,
          panel,
          hidden,
        ),
      );
    });
  }

  Future<void> _openBrowserSession(ActiveBrowserSession browser) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BrowserSessionScreen.forBrowser(browser),
      ),
    );
  }

  /// Shows the session's browser, or lets the user pick one of several.
  /// With none open, starts one on the default profile.
  Future<void> _openActiveBrowser(List<ActiveBrowserSession> browsers) async {
    if (browsers.isEmpty) {
      final provider = context.read<ChatProvider>();
      final browser = await openNewBrowser(context, provider);
      if (browser != null && mounted) await _openBrowserSession(browser);
      return;
    }
    if (browsers.length == 1) {
      await _openBrowserSession(browsers.single);
      return;
    }
    final selected = await showAppBottomSheet<ActiveBrowserSession>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (sheetContext) => SafeArea(
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: browsers.length,
          itemBuilder: (_, index) {
            final browser = browsers[index];
            return ListTile(
              leading: const Icon(Icons.public),
              title: Text(browser.label),
              subtitle: Text(
                browser.url,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => Navigator.pop(sheetContext, browser),
            );
          },
        ),
      ),
    );
    if (selected != null && mounted) await _openBrowserSession(selected);
  }

  late final ChatProvider _lifecycleProvider;

  @override
  void initState() {
    super.initState();
    _pendingPanelHides.addListener(_panelHidesChanged);
    SharedPreferences.getInstance().then((preferences) {
      if (!mounted) return;
      setState(() => _panelPreferences = SessionPanelPreferences(preferences));
    });
    final provider = context.read<ChatProvider>();
    _lifecycleProvider = provider;
    if (AppPlatform.isWindows) {
      _findShortcutSub = context
          .read<DesktopWorkspaceController>()
          .shortcuts
          .where((shortcut) => shortcut == DesktopShortcut.find)
          .listen((_) {
            if (mounted && widget.visible) openFind();
          });
      _focusNode.onKeyEvent = (focus, event) => handleDesktopComposerKey(
        event,
        context: focus.context!,
        controller: _textController,
        onSend: () => _sendMessage(
          provider,
          priority: provider.isProcessing ? 'next' : null,
        ),
        onRecallPrompt: () => lastSentPrompt(provider.messages),
        onEscape: () {
          if (_findOpen) {
            _closeFind();
          } else if (_showCommandPicker) {
            setState(() => _showCommandPicker = false);
          } else if (provider.isProcessing) {
            provider.abortQuery();
          } else {
            return false;
          }
          return true;
        },
        onPasteAttachments: () async {
          try {
            final paths = await clipboardAttachmentPaths();
            provider.attachFilePaths(paths);
            return paths.isNotEmpty;
          } catch (error) {
            provider.showError('clipboard_paste', 'Paste failed: $error');
            return true;
          }
        },
      );
    }

    // Listen to speech results and fill text field
    _speechErrorSub = provider.speech.onError.listen((error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error)));
      }
    });
    _speechSub = provider.speech.onResult.listen((text) {
      if (!widget.visible) return;
      _textController.text = text;
      _textController.selection = TextSelection.fromPosition(
        TextPosition(offset: text.length),
      );
    });

    // Sync text field edits back to STT isolate and save draft on every change
    _textController.addListener(() {
      if (provider.isListening) {
        provider.speech.onTextFieldChanged(_textController.text);
      }
      provider.saveDraft(_textController.text.trim());
      // Show/hide slash command picker.
      final text = _textController.text;
      final shouldShow = _isSlashCommandPrefix(text);
      if (shouldShow && provider.slashCommands.isEmpty) {
        provider.requestActiveSkills();
      }
      final filter = shouldShow ? text.substring(1).toLowerCase() : '';
      if (shouldShow != _showCommandPicker || filter != _commandFilter) {
        setState(() {
          _showCommandPicker = shouldShow;
          _commandFilter = filter;
        });
      }
    });

    // Track active session for draft swapping and notifications
    _trackedSessionId = provider.activeSessionId;
    provider.setViewingSession(
      provider.activeSessionId,
      chatScreenVisible: widget.visible,
      owner: this,
    );

    // Restore saved draft for this session
    final draft = provider.getDraft();
    if (draft.isNotEmpty) {
      _textController.text = draft;
      _textController.selection = TextSelection.fromPosition(
        TextPosition(offset: draft.length),
      );
    }

    // Listen for assist button presses while already on this screen
    assistVoiceTrigger.addListener(_onAssistVoiceTrigger);

    if (widget.autoStartVoice) {
      Future.delayed(const Duration(milliseconds: 500), () {
        if (mounted) {
          provider.toggleListening(existingText: _textController.text);
        }
      });
    }
  }

  void _onAssistVoiceTrigger() {
    if (!widget.visible) return;
    startVoiceInput();
  }

  @override
  void didUpdateWidget(covariant _ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) {
      final provider = context.read<ChatProvider>();
      provider.setViewingSession(
        provider.activeSessionId,
        chatScreenVisible: widget.visible,
        owner: this,
      );
      if (!widget.visible) _focusNode.unfocus();
    }
  }

  @override
  void dispose() {
    _pendingPanelHides.removeListener(_panelHidesChanged);
    _pendingPanelHides.dispose();
    // Save draft before disposing
    final provider = _lifecycleProvider;
    provider.saveDraft(_textController.text.trim());
    provider.clearViewingSession(this);
    assistVoiceTrigger.removeListener(_onAssistVoiceTrigger);
    _speechSub?.cancel();
    _speechErrorSub?.cancel();
    _findShortcutSub?.cancel();
    _textController.dispose();
    _focusNode.dispose();
    _findController.dispose();
    _findFocus.dispose();
    super.dispose();
  }

  /// Start voice input — callable from outside via GlobalKey or assistVoiceTrigger
  void startVoiceInput() {
    final provider = context.read<ChatProvider>();
    if (!provider.isListening) {
      provider.toggleListening(existingText: _textController.text);
    }
  }

  Future<void> _startPushToTalk(ChatProvider provider) async {
    _pttPressed = true;
    if (_pttStartChecking) return;
    _pttStartChecking = true;
    try {
      // iOS uses Apple's recognizer, which needs no download.
      final installed =
          AppPlatform.isIOS ||
          await provider.asrModelManager.isModelInstalled();
      if (!mounted || !_pttPressed) return;
      if (!installed) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Download the speech model to use voice input'),
            action: SnackBarAction(
              label: 'Open',
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const VoiceSpeechScreen()),
                );
              },
            ),
          ),
        );
        return;
      }
      await provider.startListening(existingText: _textController.text);
    } finally {
      _pttStartChecking = false;
    }
  }

  void _stopPushToTalk(ChatProvider provider) {
    _pttPressed = false;
    provider.stopListening();
  }

  bool _isSlashCommandPrefix(String text) {
    if (!text.startsWith('/')) return false;
    final query = text.substring(1);
    return !query.contains(RegExp(r'\s'));
  }

  String _slashName(dynamic command) {
    if (command is Map) return (command['name'] ?? '').toString();
    return command.toString();
  }

  String _slashDescription(dynamic command) {
    if (command is Map) {
      return (command['description'] ?? '').toString();
    }
    return '';
  }

  String _slashArgumentHint(dynamic command) {
    if (command is Map) {
      return (command['argumentHint'] ?? command['argument-hint'] ?? '')
          .toString();
    }
    return '';
  }

  String _slashKind(dynamic command) {
    if (command is Map) return (command['kind'] ?? 'command').toString();
    return 'command';
  }

  String _slashAgent(dynamic command) {
    if (command is Map) return (command['agent'] ?? 'claude').toString();
    return 'claude';
  }

  void _insertSlashCommand(dynamic command) {
    final name = _slashName(command);
    if (name.isEmpty) return;
    _textController.text = '/$name ';
    _textController.selection = TextSelection.fromPosition(
      TextPosition(offset: _textController.text.length),
    );
    setState(() {
      _showCommandPicker = false;
      _commandFilter = '';
    });
    _focusNode.requestFocus();
  }

  void _sendMessage(ChatProvider provider, {String? priority}) {
    var text = _textController.text.trim();
    // If empty and there's a prompt suggestion, send the suggestion — but
    // only when there's no attachment, otherwise sending a file with no
    // typed text would silently bring along the suggestion the user never
    // asked to send.
    if (text.isEmpty &&
        !provider.hasAttachment &&
        provider.promptSuggestions.isNotEmpty) {
      text = provider.promptSuggestions.first;
      provider.clearPromptSuggestions();
    }
    if (text.isEmpty && !provider.hasAttachment) return;
    // Keep the submitted prompt and its Working row on screen immediately.
    if (!_followLatest) {
      setState(() => _followLatest = true);
    }
    final sessionId = provider.activeSessionId;
    provider.sendPrompt(text, priority: priority).then((sent) {
      // A message that never left comes back, ahead of anything typed since.
      if (sent || !mounted || text.trim().isEmpty) return;
      if (provider.activeSessionId != sessionId) return;
      final typed = _textController.text;
      final restored = typed.isEmpty ? text : '$text\n\n$typed';
      _textController.text = restored;
      _textController.selection = TextSelection.collapsed(
        offset: restored.length,
      );
      provider.saveDraft(restored.trim());
    });
    _textController.clear();
    provider.saveDraft(''); // Clear draft on send
    _focusNode.requestFocus();
  }

  void _showPriorityMenu(
    BuildContext context,
    Offset position,
    ChatProvider provider,
    ThemeData theme,
  ) {
    showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx - 150,
        position.dy - 160,
        position.dx,
        position.dy,
      ),
      items: [
        PopupMenuItem(
          value: 'now',
          child: ListTile(
            leading: Icon(
              Icons.flash_on,
              color: theme.colorScheme.primary,
              size: 20,
            ),
            title: const Text('Interrupt'),
            subtitle: const Text(
              'Stop the running tool right now',
              style: TextStyle(fontSize: 11),
            ),
            dense: true,
            contentPadding: EdgeInsets.zero,
          ),
        ),
        PopupMenuItem(
          value: 'next',
          child: ListTile(
            leading: Icon(
              Icons.arrow_forward,
              color: theme.colorScheme.secondary,
              size: 20,
            ),
            title: const Text('Next step'),
            subtitle: const Text(
              'When the current tool finishes (default)',
              style: TextStyle(fontSize: 11),
            ),
            dense: true,
            contentPadding: EdgeInsets.zero,
          ),
        ),
        PopupMenuItem(
          value: 'later',
          child: ListTile(
            leading: Icon(
              Icons.schedule,
              color: theme.colorScheme.tertiary,
              size: 20,
            ),
            title: const Text('Later'),
            subtitle: const Text(
              'Not until the whole task is done',
              style: TextStyle(fontSize: 11),
            ),
            dense: true,
            contentPadding: EdgeInsets.zero,
          ),
        ),
      ],
    ).then((value) {
      if (value != null) {
        _sendMessage(provider, priority: value);
      }
    });
  }

  /// Photos, files, a secure value, or a browser. A popup at the button on
  /// Windows, a bottom sheet on phones.
  Future<void> _showAttachmentMenu(
    ChatProvider provider, {
    Rect? anchor,
  }) async {
    final choice = await showAdaptiveActionSheet<String>(
      context: context,
      anchor: anchor,
      sections: [
        AdaptiveSheetSection([
          const AdaptiveSheetAction(
            value: 'photos',
            label: 'Photos',
            icon: Icons.photo_library_outlined,
          ),
          const AdaptiveSheetAction(
            value: 'files',
            label: 'Files',
            icon: Icons.attach_file,
          ),
          const AdaptiveSheetAction(
            value: 'secure',
            label: 'Secure value',
            subtitle: 'Attach to your next message',
            icon: Icons.lock_outline,
          ),
        ]),
      ],
    );
    switch (choice) {
      case 'photos':
        await provider.pickFiles(imagesOnly: true);
      case 'files':
        await provider.pickFiles();
      case 'secure':
        await _showSecureInputDialog(provider);
    }
  }

  Future<void> _showSecureInputDialog(ChatProvider provider) async {
    final labelController = TextEditingController();
    final envController = TextEditingController();
    final valueController = TextEditingController();
    String scope = 'session';
    bool obscure = true;
    String? labelError;
    String? valueError;

    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) {
          return StatefulBuilder(
            builder: (context, setDialogState) {
              // The env var hint stands in for a missing label, so the only
              // way to fail is leaving both empty or the value empty.
              void attach() {
                final envHint = envController.text.trim();
                final label = labelController.text.trim().isEmpty
                    ? envHint
                    : labelController.text.trim();
                final value = valueController.text;
                setDialogState(() {
                  labelError = label.isEmpty ? 'Enter a label' : null;
                  valueError = value.isEmpty ? 'Enter the secret' : null;
                });
                if (label.isEmpty || value.isEmpty) return;
                provider.queueSecureAttachment(
                  label: label,
                  value: value,
                  scope: scope,
                  envHint: envHint,
                );
                valueController.clear();
                Navigator.of(dialogContext).pop();
              }

              return AlertDialog(
                title: const Row(
                  children: [
                    Icon(Icons.lock_outline, size: 20),
                    SizedBox(width: 8),
                    Text('Secure input'),
                  ],
                ),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        "Waits in this session's composer until you send.",
                        style: TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: labelController,
                        decoration: InputDecoration(
                          labelText: 'Label',
                          hintText: 'OPENAI_API_KEY',
                          errorText: labelError,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: envController,
                        decoration: const InputDecoration(
                          labelText: 'Env var hint',
                          hintText: 'OPENAI_API_KEY',
                        ),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: scope,
                        decoration: const InputDecoration(labelText: 'Scope'),
                        items: const [
                          DropdownMenuItem(
                            value: 'session',
                            child: Text('Current session'),
                          ),
                          DropdownMenuItem(
                            value: 'project',
                            child: Text('Current project'),
                          ),
                          DropdownMenuItem(
                            value: 'global',
                            child: Text('This computer'),
                          ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          setDialogState(() => scope = value);
                        },
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: valueController,
                        obscureText: obscure,
                        enableSuggestions: false,
                        autocorrect: false,
                        onSubmitted: (_) => attach(),
                        decoration: InputDecoration(
                          labelText: 'Secret value',
                          errorText: valueError,
                          suffixIcon: IconButton(
                            tooltip: obscure ? 'Show' : 'Hide',
                            icon: Icon(
                              obscure
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                            onPressed: () {
                              setDialogState(() => obscure = !obscure);
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('Cancel'),
                  ),
                  FilledButton.icon(
                    icon: const Icon(Icons.lock_outline, size: 18),
                    label: const Text('Attach'),
                    onPressed: attach,
                  ),
                ],
              );
            },
          );
        },
      );
    } finally {
      labelController.dispose();
      envController.dispose();
      valueController.dispose();
    }
  }

  void _openRealtimeCall(ChatProvider provider) {
    if (provider.isListening) unawaited(provider.toggleListening());
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            CodexRealtimeScreen(sessionId: provider.activeSessionId),
      ),
    );
  }

  Future<void> _showSecretManager(ChatProvider provider) {
    return showAppBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SecretManagerSheet(provider: provider),
    );
  }

  void _showSessionScheduledTasks(ChatProvider provider) {
    final sessionId = provider.activeSessionId;
    final serverId = provider.activeSessionServerId;
    if (sessionId == null || serverId == null) return;
    provider.requestScheduledTasks();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TasksScreen(sessionId: sessionId, serverId: serverId),
      ),
    );
  }

  Future<void> _showHtmlPlanManager(ChatProvider provider) {
    return showAppBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => HtmlPlanManagerSheet(provider: provider),
    );
  }

  Widget _buildComposerAttachments(ChatProvider provider) {
    final attachments = <Widget>[
      for (final attachment in provider.pendingFileAttachments)
        InputChip(
          avatar: Icon(
            attachment.isImage
                ? Icons.image_outlined
                : Icons.insert_drive_file_outlined,
            size: 16,
          ),
          label: Text(attachment.name, overflow: TextOverflow.ellipsis),
          onDeleted: () => provider.removeFileAttachment(attachment.id),
        ),
      for (final attachment in provider.pendingSecretAttachments)
        InputChip(
          avatar: const Icon(Icons.lock_outline, size: 16),
          label: Text(
            '${attachment.label} (${attachment.scope})',
            overflow: TextOverflow.ellipsis,
          ),
          onDeleted: () => provider.removeSecretAttachment(attachment.id),
        ),
    ];
    return SizedBox(
      height: 42,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        scrollDirection: Axis.horizontal,
        itemCount: attachments.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (_, index) => ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 220),
          child: attachments[index],
        ),
      ),
    );
  }

  Widget _conversationLayout(Widget child) =>
      AppPlatform.isWindows ? DesktopConversationWidth(child: child) : child;

  /// Opens the find bar, or selects its query when it is already open.
  void openFind() {
    setState(() => _findOpen = true);
    _findController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _findController.text.length,
    );
    _findFocus.requestFocus();
  }

  void _closeFind() {
    setState(() {
      _findOpen = false;
      _findMatches = const [];
      _findTargetId = null;
    });
    _focusNode.requestFocus();
  }

  void _runFind(ChatProvider provider) {
    setState(() {
      _findMatches = findChatMatches(
        provider.filteredMessages,
        _findController.text,
      );
      _findIndex = 0;
      _findTargetId = _findMatches.firstOrNull?.id;
    });
  }

  /// Positive [delta] moves to older matches, up the chat.
  void _stepFind(int delta) {
    if (_findMatches.isEmpty) return;
    setState(() {
      _findIndex = (_findIndex + delta) % _findMatches.length;
      _findTargetId = _findMatches[_findIndex].id;
    });
  }

  KeyEventResult _handleFindKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _closeFind();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      _stepFind(HardwareKeyboard.instance.isShiftPressed ? -1 : 1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _buildFindBar(ChatProvider provider) {
    final muted = Theme.of(context).colorScheme.onSurface.withAlpha(178);
    final hasQuery = _findController.text.trim().isNotEmpty;
    final hasMatches = _findMatches.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
      child: Row(
        children: [
          Icon(Icons.search, size: 18, color: muted),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _findController,
              focusNode: _findFocus,
              decoration: const InputDecoration(
                hintText: 'Find in chat',
                border: InputBorder.none,
                isDense: true,
              ),
              onChanged: (_) => _runFind(provider),
            ),
          ),
          if (hasQuery)
            Text(
              hasMatches
                  ? '${_findIndex + 1} of ${_findMatches.length}'
                  : 'No matches',
              style: TextStyle(fontSize: 12, color: muted),
            ),
          IconButton(
            tooltip: 'Older match',
            icon: const Icon(Icons.keyboard_arrow_up),
            onPressed: hasMatches ? () => _stepFind(1) : null,
          ),
          IconButton(
            tooltip: 'Newer match',
            icon: const Icon(Icons.keyboard_arrow_down),
            onPressed: hasMatches ? () => _stepFind(-1) : null,
          ),
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close),
            onPressed: _closeFind,
          ),
        ],
      ),
    );
  }

  /// On Windows, files dragged from Explorer onto the chat attach to the
  /// composer. Folders are skipped; only files can be uploaded.
  Widget _fileDropTarget(ChatProvider provider, Widget child) {
    if (!AppPlatform.isWindows) return child;
    return DropTarget(
      enable: widget.visible,
      onDragEntered: (_) => setState(() => _fileDragOver = true),
      onDragExited: (_) => setState(() => _fileDragOver = false),
      onDragDone: (details) {
        setState(() => _fileDragOver = false);
        provider.attachFilePaths(details.files.map((file) => file.path));
        _focusNode.requestFocus();
      },
      child: Stack(
        children: [
          child,
          if (_fileDragOver)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: Colors.black.withAlpha(200),
                  alignment: Alignment.center,
                  child: const Text(
                    'Drop to attach',
                    style: TextStyle(fontSize: 18, color: Colors.white),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<ChatProvider>(
      builder: (context, provider, _) {
        // Swap drafts when active session changes
        final currentSessionId = provider.activeSessionId;
        if (currentSessionId != _trackedSessionId) {
          // Save draft for the old session
          if (_trackedSessionId != null) {
            provider.saveDraft(_textController.text.trim(), _trackedSessionId);
          }
          _trackedSessionId = currentSessionId;
          _followLatest = true;
          _findOpen = false;
          _findMatches = const [];
          _findTargetId = null;
          provider.setViewingSession(
            currentSessionId,
            chatScreenVisible: widget.visible,
            owner: this,
          );
          // Restore draft for the new session
          final draft = provider.getDraft();
          if (draft != _textController.text.trim()) {
            _textController.text = draft;
            _textController.selection = TextSelection.fromPosition(
              TextPosition(offset: draft.length),
            );
          }
        }
        final permMode = provider.permissionMode ?? 'bypassPermissions';
        final displayPermMode = _displayPermissionMode(
          permMode,
          provider.activeSessionBackend,
        );
        final isPlan = permMode == 'plan';
        final sessionTheme =
            provider.activeSessionBackend == 'codex' && provider.codexFastMode
            ? _fastModeTheme()
            : _permissionModeTheme(displayPermMode);
        // HomeScreen already themed the accents for the backend. The header
        // takes a tint of it unless permission or fast mode color it.
        final backend = provider.activeSessionBackend;
        final baseTheme = Theme.of(context);
        final chatSurfaceColor = baseTheme.colorScheme.surface;
        final notificationFocus = provider.notificationTranscriptFocus;
        final hasSession =
            provider.activeSessionId != null || provider.isPendingNewSession;
        final headerMuted =
            (sessionTheme?.textColor ?? baseTheme.colorScheme.onSurface)
                .withAlpha(178);
        return Theme(
          data: sessionTheme != null
              ? baseTheme.copyWith(
                  appBarTheme: AppBarTheme(
                    backgroundColor: sessionTheme.barColor,
                    foregroundColor: sessionTheme.textColor,
                  ),
                )
              : backend == null
              ? baseTheme
              : baseTheme.copyWith(
                  appBarTheme: AppBarTheme(
                    backgroundColor: Color.alphaBlend(
                      backendColor(baseTheme.palette, backend).withAlpha(40),
                      chatSurfaceColor,
                    ),
                  ),
                ),
          child: Scaffold(
            backgroundColor: chatSurfaceColor,
            resizeToAvoidBottomInset: true,
            appBar: AppBar(
              toolbarHeight: 64,
              automaticallyImplyLeading: !widget.embedded,
              leading: widget.embedded
                  ? IconButton(
                      tooltip: widget.sidebarVisible
                          ? 'Hide sessions'
                          : 'Show sessions',
                      icon: const Icon(Icons.view_sidebar_outlined),
                      onPressed: widget.onToggleSidebar,
                    )
                  : null,
              title: _withBackendWatermark(
                provider.activeSessionBackend,
                // Three lines on the left. Context usage and the connection
                // dot sit beside them, centered on the bar's height.
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // Line 1: title.
                          Row(
                            children: [
                              Expanded(
                                // The title opens the session details, as in
                                // chat apps.
                                child: GestureDetector(
                                  key: const ValueKey('session-header-title'),
                                  behavior: HitTestBehavior.opaque,
                                  onTap: hasSession
                                      ? () => unawaited(
                                          _showSessionDetails(provider),
                                        )
                                      : null,
                                  child: Text(
                                    _sessionHeaderTitle(
                                      provider,
                                      isPlan: isPlan,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: sessionTheme?.textColor,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          // Line 2: computer (folder in its tooltip) and
                          // permission mode.
                          Row(
                            children: [
                              Flexible(
                                child: Tooltip(
                                  message: provider.activeSessionCwd ?? '',
                                  child: Text(
                                    _activeComputerName(provider),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: headerMuted,
                                    ),
                                  ),
                                ),
                              ),
                              if (hasSession) ...[
                                Text(
                                  ' · ',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: headerMuted,
                                  ),
                                ),
                                GestureDetector(
                                  onTap: () =>
                                      _showPermissionModePicker(provider),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        _permissionModeIcon(displayPermMode),
                                        size: 11,
                                        color: headerMuted,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        _permissionModeLabel(
                                          displayPermMode,
                                          backend:
                                              provider.activeSessionBackend,
                                        ),
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: headerMuted,
                                        ),
                                      ),
                                      Icon(
                                        Icons.arrow_drop_down,
                                        size: 14,
                                        color: headerMuted.withAlpha(128),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                          // Line 3: model, effort, raw, more. Plain text, no
                          // chips.
                          if (hasSession) _buildHeaderControls(provider),
                        ],
                      ),
                    ),
                    if (hasSession) _buildBoardButton(provider),
                    XrMenuButton(
                      projectId: provider.activeSessionId == null
                          ? null
                          : provider.sessionProjects.projectOf(
                              provider.activeSessionId!,
                            ),
                    ),
                    if (provider.lastUsage != null)
                      _buildUsageIndicator(provider, provider.lastUsage!),
                    _buildConnectionIndicator(provider.activeSessionStatus),
                  ],
                ),
              ),
            ),
            body: _fileDropTarget(
              provider,
              LightBackdrop(
                child: _conversationLayout(
                  Column(
                    children: [
                      if (provider.weeklyRateLimit != null)
                        _buildRateLimitBanner(provider.weeklyRateLimit!),
                      if (provider.fiveHourRateLimit != null)
                        _buildRateLimitBanner(provider.fiveHourRateLimit!),
                      if (provider.conversationRewindStatus != null)
                        ConversationRewindNotice(
                          status: provider.conversationRewindStatus!,
                          onDismiss: provider.dismissConversationRewindNotice,
                        ),
                      LinkedTasksStrip(
                        tasks: scheduledTasksForSession(
                          provider.scheduledTasks,
                          sessionId: provider.activeSessionId,
                          serverId: provider.activeSessionServerId,
                          pendingOnly: true,
                        ),
                        onOpen: () => _showSessionScheduledTasks(provider),
                      ),
                      if (_panelPreferences != null &&
                          !_panelHidden(provider, SessionPanel.browser) &&
                          provider.activeBrowserSessions.isNotEmpty)
                        ActiveBrowserStrip(
                          browsers: provider.activeBrowserSessions,
                          hidingNotice: _panelHideNotice(
                            provider,
                            SessionPanel.browser,
                            'browser',
                          ),
                          onHide: () => _setPanelHidden(
                            provider,
                            SessionPanel.browser,
                            true,
                          ),
                          onOpen: () => unawaited(
                            _openActiveBrowser(provider.activeBrowserSessions),
                          ),
                        ),
                      if (provider.ttsPlaybackState.visible)
                        TtsPlaybackBar(
                          state: provider.ttsPlaybackState,
                          onPause: () => unawaited(provider.pauseReplaySpeak()),
                          onResume: () =>
                              unawaited(provider.resumeReplaySpeak()),
                          onRestart: () =>
                              unawaited(provider.restartReplaySpeak()),
                          onSeek: (fraction) =>
                              unawaited(provider.seekReplaySpeak(fraction)),
                          onClose: () => unawaited(provider.closeReplaySpeak()),
                          speed:
                              provider.ttsEngineMode == TtsEngineMode.elevenLabs
                              ? provider.elevenLabsSpeechRate
                              : null,
                          onSpeedChanged:
                              provider.ttsEngineMode == TtsEngineMode.elevenLabs
                              ? (speed) => unawaited(
                                  provider.setElevenLabsSpeechRate(speed),
                                )
                              : null,
                        ),
                      OutgoingQueueNotice(provider: provider),
                      if (provider.historyRefreshError != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(provider.historyRefreshError!),
                              ),
                              TextButton(
                                onPressed: provider.retryHistoryRefresh,
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      if (provider.isRefreshingHistory)
                        const LinearProgressIndicator(minHeight: 2),
                      if (_findOpen) _buildFindBar(provider),
                      Expanded(
                        child: OfflineWatermark(
                          offline: provider.activeSessionOffline,
                          child: ChatView(
                            key: _chatViewKey,
                            messages: provider.filteredMessages,
                            serverId: provider.activeSessionServerId,
                            sessionStorageKey:
                                '${provider.activeServerId ?? ''}:${provider.activeSessionId ?? ''}',
                            isProcessing: provider.isProcessing,
                            isWaitingOnAgent:
                                provider.activeSessionWaitingOnAgent,
                            followLatest: _followLatest,
                            condensedToolUsage: provider.condensedToolUsage,
                            onFollowLatestChanged: (follow) {
                              if (_followLatest != follow) {
                                setState(() => _followLatest = follow);
                              }
                            },
                            processingStartedAt:
                                provider.currentPromptStartedAt,
                            isCompacting: provider.isCompacting,
                            // Offline with nothing cached shows the empty
                            // transcript instead of a spinner that never ends.
                            isLoadingHistory:
                                provider.isLoadingHistory &&
                                !provider.activeSessionOffline,
                            isLoadingMore: provider.isLoadingMore,
                            hasMoreHistory: provider.hasMoreHistory,
                            olderHistoryCount: provider.olderHistoryCount,
                            historyWindowRevision:
                                provider.historyWindowRevision,
                            targetEntryId: _findTargetId == null
                                ? notificationFocus?.entryId
                                : null,
                            targetSessionSeq: _findTargetId == null
                                ? notificationFocus?.sessionSeq
                                : null,
                            targetMessageId: _findTargetId,
                            highlightMessageId: _findOpen
                                ? _findMatches.elementAtOrNull(_findIndex)?.id
                                : null,
                            onTranscriptTargetReached: _findTargetId != null
                                ? () => setState(() => _findTargetId = null)
                                : notificationFocus == null
                                ? null
                                : () =>
                                      provider.clearNotificationTranscriptFocus(
                                        notificationFocus,
                                      ),
                            todos: provider.todos,
                            onAnswer: provider.answerQuestion,
                            onSecureInputSubmit: provider.submitSecureInput,
                            onSecureInputUseStored:
                                provider.submitStoredSecureInput,
                            onSecureInputCancel: provider.cancelSecureInput,
                            availableSecrets: provider.secretInventory,
                            onLoadMore: provider.loadMoreHistory,
                            onStopTask: provider.stopTask,
                            onBackgroundTask: provider.canBackgroundClaudeTasks
                                ? provider.backgroundTask
                                : null,
                            onDismissTodos: () => _setPanelHidden(
                              provider,
                              SessionPanel.tasks,
                              true,
                            ),
                            showTodos:
                                _panelPreferences != null &&
                                !_panelHidden(provider, SessionPanel.tasks),
                            tasksHidingNotice: _panelHideNotice(
                              provider,
                              SessionPanel.tasks,
                              'tasks',
                            ),
                            codexPlanHidingNotice: _panelHideNotice(
                              provider,
                              SessionPanel.codexPlan,
                              'plan',
                            ),
                            showCodexPlan:
                                _panelPreferences != null &&
                                !_panelHidden(provider, SessionPanel.codexPlan),
                            onDismissCodexPlan: () => _setPanelHidden(
                              provider,
                              SessionPanel.codexPlan,
                              true,
                            ),
                            onDismissTasks: provider.dismissTasks,
                            onRewindConversation:
                                provider.activeSessionBackend == 'gemini'
                                ? null
                                : provider.rewindConversation,
                            codexRewind:
                                provider.activeSessionBackend == 'codex',
                            onBranch: provider.activeSessionIsClaude
                                ? provider.branchFromMessage
                                : null,
                            onRetractQueuedMessage: (messageId) {
                              final text = provider.retractQueuedMessage(
                                messageId,
                              );
                              if (text == null) return;
                              _textController.text = text;
                              _textController.selection =
                                  TextSelection.fromPosition(
                                    TextPosition(offset: text.length),
                                  );
                              provider.saveDraft(text.trim());
                              _focusNode.requestFocus();
                            },
                            onRemoveUndelivered: provider.discardOutgoing,
                            onReadAloud: provider.replaySpeak,
                            onReportAiResponse: provider.reportAiResponse,
                            onReportError: provider.reportError,
                            onRetryConnection:
                                provider.retryAfterConnectionFailure,
                            rawMode: provider.rawMode,
                            rawItems: provider.rawItems,
                            subagentTasks: provider.subagentTasks,
                            workflowTasks: provider.workflowTasks,
                            allMessages: provider.messages,
                          ),
                        ),
                      ),
                      if (provider.isRetrying) _buildRetryingBanner(),
                      if (provider.backendAuthRecoveryMessage != null)
                        _buildBackendRecoveryBanner(
                          provider.backendAuthRecoveryMessage!,
                        ),
                      if (provider.activeHookName != null)
                        _buildHookBanner(provider.activeHookName!),
                      if (provider.activePaneTasks.isNotEmpty &&
                          _panelPreferences != null &&
                          !_panelHidden(provider, SessionPanel.activity))
                        ActiveTasksPane(
                          key: ValueKey((
                            'activity',
                            provider.activeSessionServerId,
                            provider.activeSessionId,
                          )),
                          sessionId: provider.activeSessionId,
                          onHide: () => _setPanelHidden(
                            provider,
                            SessionPanel.activity,
                            true,
                          ),
                          hidingNotice: _panelHideNotice(
                            provider,
                            SessionPanel.activity,
                            'activity',
                          ),
                          backgroundTasks: provider.backgroundTasks,
                          subagentTasks: provider.subagentTasks,
                          workflowTasks: provider.workflowTasks,
                          messages: provider.messages,
                          sourceServerId: provider.activeSessionServerId,
                          onStopTask: provider.stopTask,
                          onScrollToTask: (toolUseId) {
                            _chatViewKey.currentState?.scrollToTask(toolUseId);
                          },
                          onReadAloud: provider.replaySpeak,
                        ),
                      // Keyed so a banner appearing above it, such as the
                      // brief hook banner, cannot take over its element and
                      // rebuild the text field, which drops keyboard focus.
                      KeyedSubtree(
                        key: const ValueKey('input-bar'),
                        child: _buildInputBar(provider),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  String _sessionHeaderTitle(ChatProvider provider, {required bool isPlan}) {
    final title = provider.activeSessionTitle;
    final hasTitle = title != null && title.isNotEmpty && title != 'Untitled';
    final flags = <String>[];
    if (provider.activeSessionBackend == 'codex' && provider.codexFastMode) {
      flags.add('FAST');
    }
    if (isPlan) {
      flags.add(provider.activeSessionBackend == 'codex' ? 'READ' : 'PLAN');
    }
    if (provider.rawMode) flags.add('RAW');
    final suffix = flags.isEmpty ? '' : ' [${flags.join('·')}]';
    // Untitled sessions go by their project folder, as in the session list.
    final folder = (provider.activeSessionCwd ?? '')
        .split(RegExp(r'[\\/]'))
        .lastWhere((part) => part.isNotEmpty, orElse: () => '');
    final fallback = folder.isEmpty ? 'New session' : folder;
    return (hasTitle ? title : fallback) + suffix;
  }

  String _activeComputerName(ChatProvider provider) {
    final id = provider.activeSessionServerId;
    return provider.serverConfigs
            .where((server) => server.id == id)
            .firstOrNull
            ?.name ??
        provider.connMgr.activeConfig?.name ??
        'Computer';
  }

  /// The session's backend logo, faint behind the header text, as in the session list.
  Widget _withBackendWatermark(String? backend, Widget child) => backend == null
      ? child
      : SessionBackendWatermark(backend: backend, compact: true, child: child);

  /// The header's third line. The model label gets the most room; the rest
  /// are short. Scaled down as one unit when the bar is narrow or text is
  /// large, so every control stays on screen.
  Widget _buildHeaderControls(ChatProvider provider) {
    final controls = <Widget>[
      if (provider.supportedModels.isNotEmpty)
        _buildModelChip(provider)
      else if (provider.isLoadingNewSessionModels)
        _buildLoadingModelChip(),
      _buildEffortChip(provider),
      if (provider.rawMode)
        Tooltip(
          message: 'Turn off raw events',
          child: InkWell(
            onTap: provider.toggleRawMode,
            child: _headerControl(
              'RAW',
              color: context.palette.shade(Colors.orange, 300),
            ),
          ),
        ),
      _buildSessionMoreChip(provider),
    ];
    return Align(
      alignment: Alignment.centerLeft,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, control) in controls.indexed) ...[
              if (index > 0) _headerDot(),
              control,
            ],
          ],
        ),
      ),
    );
  }

  /// Opens the board of the chat's project, as a full-height button just
  /// left of the context meter. Shows how many cards wait on the user, in
  /// that status's color. Nothing shows when the project has no board.
  Widget _buildBoardButton(ChatProvider provider) {
    final sessionId = provider.activeSessionId;
    final projectId = sessionId == null
        ? null
        : provider.sessionProjects.projectOf(sessionId);
    if (projectId == null) return const SizedBox.shrink();
    // Board changes don't notify the chat provider, so the button listens.
    return ListenableBuilder(
      listenable: BoardStore.shared,
      builder: (context, _) {
        if (BoardStore.shared.board(projectId) == null) {
          return const SizedBox.shrink();
        }
        final needsYou = BoardStore.shared.needsYouCount(projectId);
        final color = needsYou > 0
            ? StatusKind.user.color(context.palette)
            : _headerControlColor().withAlpha(220);
        return Tooltip(
          message: needsYou > 0
              ? "Project board: $needsYou need${needsYou == 1 ? 's' : ''} you"
              : 'Project board',
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: InkWell(
              key: const Key('header-board'),
              onTap: () =>
                  BoardScreen.open(context, projectId, chatId: sessionId),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                height: 46,
                constraints: const BoxConstraints(minWidth: 54),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  border: Border.all(color: color.withAlpha(110)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.view_kanban_outlined,
                          size: 20,
                          color: color,
                        ),
                        if (needsYou > 0) ...[
                          const SizedBox(width: 4),
                          Text(
                            '$needsYou',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: color,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Board',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _headerDot() => Text(
    ' · ',
    style: TextStyle(fontSize: 12, color: _headerControlColor().withAlpha(120)),
  );

  /// The AppBar's foreground, so the controls follow a permission or fast
  /// mode tint like the rest of the header.
  Color _headerControlColor() =>
      Theme.of(context).appBarTheme.foregroundColor ??
      Theme.of(context).colorScheme.onSurface;

  /// One control on the header's third line: plain text, an optional
  /// colour, and a dropdown arrow when tapping opens a menu.
  Widget _headerControl(
    String label, {
    Color? color,
    bool dropdown = false,
    bool active = false,
    Widget? leading,
    double maxWidth = double.infinity,
  }) {
    final base = _headerControlColor();
    final textColor =
        color ??
        (active ? Theme.of(context).colorScheme.primary : base.withAlpha(200));
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading != null) ...[leading, const SizedBox(width: 4)],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: textColor,
                ),
              ),
            ),
            if (dropdown)
              Icon(
                Icons.arrow_drop_down,
                size: 16,
                color: textColor.withAlpha(160),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingModelChip() => Tooltip(
    message: 'Loading models',
    child: _headerControl(
      'Loading models',
      leading: const SizedBox(
        width: 12,
        height: 12,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    ),
  );

  Widget _buildSessionMoreChip(ChatProvider provider) => Tooltip(
    message: 'Session details',
    child: InkWell(
      onTap: () => unawaited(_showSessionDetails(provider)),
      child: _headerControl(
        'More',
        leading: Icon(
          Icons.more_horiz,
          size: 14,
          color: _headerControlColor().withAlpha(200),
        ),
      ),
    ),
  );

  /// Opens the session details page. It rebuilds as settings change, and
  /// actions run against the session it was opened for.
  Future<void> _showSessionDetails(ChatProvider provider) {
    final sessionId = provider.activeSessionId;
    final serverId = provider.activeSessionServerId;
    if (provider.activeSessionBackend == 'codex') {
      provider.requestCodexCollaborationModes();
    }
    return showSessionDetails(
      context,
      (_) => ListenableBuilder(
        listenable: Listenable.merge([provider, _pendingPanelHides]),
        builder: (_, _) => _sessionDetails(
          provider,
          onAction: (action) {
            if (!mounted ||
                sessionId != provider.activeSessionId ||
                serverId != provider.activeSessionServerId) {
              return;
            }
            _handleSessionAction(provider, action);
          },
        ),
      ),
    );
  }

  Widget _sessionDetails(
    ChatProvider provider, {
    required ValueChanged<String> onAction,
  }) {
    final projectPath = _projectFilesPath(provider);
    final hasProject = projectPath != null && projectPath.isNotEmpty;
    final sessionId = provider.activeSessionId;
    final hasSession = sessionId != null;
    final codex = provider.activeSessionBackend == 'codex';
    final serverId = provider.activeSessionServerId;
    final activeSession = provider.sessions
        .where(
          (session) =>
              session.id == sessionId &&
              (serverId == null || session.serverId == serverId),
        )
        .firstOrNull;
    final fleeting = activeSession?.isFleeting == true;
    final hiddenPanels = _hiddenPanels(provider);
    final cwd = provider.activeSessionCwd?.trim() ?? '';
    final collaborationMode = provider.codexCollaborationModes
        .where(
          (mode) =>
              (mode['id'] as String? ?? 'default') ==
              provider.codexCollaborationMode,
        )
        .firstOrNull;
    final extraFolders = hasSession
        ? provider.getAdditionalDirectories(sessionId).length
        : 0;
    return SessionDetailsPage(
      title: _sessionHeaderTitle(provider, isPlan: false),
      facts: [
        SessionDetailsFact('Computer', _activeComputerName(provider)),
        if (cwd.isNotEmpty) SessionDetailsFact('Folder', cwd, copyable: true),
        SessionDetailsFact('Agent', backendName(provider.activeSessionBackend)),
        if (hasSession)
          SessionDetailsFact('Session ID', sessionId, copyable: true),
      ],
      quickActions: [
        SessionAction(
          'project_files',
          'Files',
          Icons.folder_open_outlined,
          enabled: hasProject,
        ),
        SessionAction(
          'terminal',
          'Terminal',
          Icons.terminal,
          enabled: serverId != null,
        ),
        if (provider.activeBrowserSessions.isNotEmpty ||
            provider.serverSupportsBrowserStart(null))
          const SessionAction('open_browser', 'Browser', Icons.public),
        if (fleeting)
          const SessionAction(
            'make_permanent',
            'Keep',
            Icons.timer_off_outlined,
          ),
      ],
      onAction: onAction,
      sections: [
        SessionDetailsSection('Open', [
          SessionAction(
            'project_instructions',
            'Project instructions',
            Icons.description_outlined,
            subtitle: 'AGENTS.md and CLAUDE.md',
            enabled: hasProject,
          ),
          const SessionAction(
            'manage_secrets',
            'Secrets',
            Icons.password_outlined,
          ),
          SessionAction(
            'session_scheduled_tasks',
            'Scheduled tasks',
            Icons.schedule,
            enabled: hasSession,
          ),
          SessionAction(
            'manage_html_plans',
            'HTML plans',
            Icons.view_quilt_outlined,
            enabled: hasSession,
          ),
          if (codex)
            SessionAction(
              'manage_codex_goal',
              'Goal',
              Icons.flag_outlined,
              enabled: hasSession && provider.activeServerSupportsCodexGoals,
              subtitle: provider.activeServerSupportsCodexGoals
                  ? null
                  : 'Requires an updated computer',
            ),
          if (codex)
            SessionAction(
              'session_memory',
              'Session memory',
              Icons.memory_outlined,
              enabled: hasSession && provider.activeServerSupportsSessionMemory,
            ),
        ]),
        SessionDetailsSection('Settings', [
          if (hasSession)
            SessionAction(
              'notifications_toggle',
              'Notifications',
              Icons.notifications_outlined,
              selected: provider.isNotifEnabled(sessionId),
            ),
          SessionAction(
            'tts_toggle',
            'Read replies aloud',
            Icons.volume_up_outlined,
            selected: provider.ttsEnabled,
          ),
          SessionAction(
            'tts_voice',
            'Voice',
            Icons.record_voice_over_outlined,
            subtitle: _selectedVoiceLabel(provider),
          ),
          if (codex)
            SessionAction(
              'codex_fast_mode',
              'Fast mode',
              Icons.flash_on_outlined,
              selected: provider.codexFastMode,
            ),
          if (codex && provider.codexCollaborationModes.isNotEmpty)
            SessionAction(
              'codex_mode',
              'Collaboration mode',
              Icons.groups_outlined,
              subtitle:
                  collaborationMode?['name'] as String? ??
                  _formatModeName(provider.codexCollaborationMode),
            ),
          if (!codex &&
              serverId != null &&
              provider.supportsAdditionalDirectories(serverId))
            SessionAction(
              'extra_folders',
              'Extra folders',
              Icons.create_new_folder_outlined,
              enabled: hasSession,
              subtitle: switch (extraFolders) {
                0 => 'None',
                1 => '1 folder',
                final count => '$count folders',
              },
            ),
          if (provider.activeSessionIsClaude)
            SessionAction(
              'claude_auto_compact',
              'Auto compact',
              Icons.memory_outlined,
              selected: provider.claudeAutoCompactEnabled,
            ),
          if (provider.activeSessionIsClaude)
            SessionAction(
              'claude_auto_compact_window',
              'Auto-compact window',
              Icons.straighten_outlined,
              subtitle: provider.claudeAutoCompactWindowOverride == null
                  ? provider.claudeAutoCompactWindowEffective == null
                        ? 'Inherit model default'
                        : 'Inherit computer: ${provider.claudeAutoCompactWindowEffective} tokens'
                  : 'Session override: ${provider.claudeAutoCompactWindowOverride} tokens',
            ),
          if (hiddenPanels.isNotEmpty)
            SessionAction(
              'show_hidden_panels',
              'Show hidden panels',
              Icons.visibility_outlined,
              subtitle: hiddenPanels.map(_panelLabel).join(', '),
            ),
        ]),
      ],
    );
  }

  static String _panelLabel(SessionPanel panel) => switch (panel) {
    SessionPanel.browser => 'Browser',
    SessionPanel.codexPlan => 'Plan',
    SessionPanel.tasks => 'Tasks',
    SessionPanel.activity => 'Activity',
  };

  void _showCodexModePicker(ChatProvider provider) {
    showAppBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final mode in provider.codexCollaborationModes)
              ListTile(
                title: Text(
                  mode['name'] as String? ??
                      _formatModeName(mode['id'] as String? ?? 'default'),
                ),
                trailing:
                    (mode['id'] as String? ?? 'default') ==
                        provider.codexCollaborationMode
                    ? const Icon(Icons.check)
                    : null,
                onTap: () {
                  provider.setCodexCollaborationMode(
                    mode['id'] as String? ?? 'default',
                  );
                  Navigator.pop(sheetContext);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _handleSessionAction(ChatProvider provider, String value) {
    final projectPath = _projectFilesPath(provider);
    final serverId = provider.activeSessionServerId;
    switch (value) {
      case 'make_permanent':
        final sessionId = provider.activeSessionId;
        if (sessionId != null) {
          provider.makeSessionPermanent(sessionId, serverId: serverId);
        }
        break;
      case 'open_browser':
        unawaited(_openActiveBrowser(provider.activeBrowserSessions));
        break;
      case 'show_hidden_panels':
        for (final panel in _hiddenPanels(provider)) {
          _setPanelHidden(provider, panel, false);
        }
        break;
      case 'codex_mode':
        Future.microtask(() {
          if (mounted) _showCodexModePicker(provider);
        });
        break;
      case 'project_files':
        _openProjectFiles(provider, projectPath);
        break;
      case 'project_instructions':
        _openProjectInstructions(provider, projectPath);
        break;
      case 'manage_secrets':
        Future.microtask(() {
          if (mounted) _showSecretManager(provider);
        });
        break;
      case 'session_scheduled_tasks':
        _showSessionScheduledTasks(provider);
        break;
      case 'manage_html_plans':
        Future.microtask(() {
          if (mounted) _showHtmlPlanManager(provider);
        });
        break;
      case 'manage_codex_goal':
        Future.microtask(() {
          if (mounted) showCodexGoalManagerSheet(context, provider);
        });
        break;
      case 'extra_folders':
        final sessionId = provider.activeSessionId;
        if (sessionId != null && serverId != null) {
          Future.microtask(() {
            if (mounted) {
              showExtraFoldersDialog(
                context,
                provider: provider,
                sessionId: sessionId,
                serverId: serverId,
              );
            }
          });
        }
        break;
      case 'session_memory':
        Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const SessionMemoryScreen()));
        break;
      case 'terminal':
        _openTerminal(provider, projectPath);
        break;
      case 'tts_toggle':
        provider.setTtsEnabled(!provider.ttsEnabled);
        break;
      case 'tts_voice':
        Future.microtask(() {
          if (!mounted) return;
          if (provider.ttsEngineMode == TtsEngineMode.kokoroServer ||
              provider.ttsEngineMode == TtsEngineMode.kokoroDevice) {
            _showKokoroVoicePicker(context, provider);
          } else if (provider.ttsEngineMode == TtsEngineMode.elevenLabs) {
            unawaited(_showElevenLabsVoicePicker(context, provider));
          } else {
            _showVoicePicker(context, provider);
          }
        });
        break;
      case 'notifications_toggle':
        final sessionId = provider.activeSessionId;
        if (sessionId != null) {
          provider.toggleSessionNotifications(sessionId);
        }
        break;
      case 'codex_fast_mode':
        provider.setCodexFastMode(!provider.codexFastMode);
        break;
      case 'claude_auto_compact':
        provider.setClaudeAutoCompactEnabled(
          !provider.claudeAutoCompactEnabled,
        );
        break;
      case 'claude_auto_compact_window':
        Future.microtask(() {
          if (mounted) _showClaudeAutoCompactWindowDialog(provider);
        });
        break;
    }
  }

  String? _projectFilesPath(ChatProvider provider) {
    final sessionCwd = provider.activeSessionCwd?.trim();
    if (sessionCwd != null && sessionCwd.isNotEmpty) return sessionCwd;

    final activeDefault = provider.connMgr.activeConfig?.defaultCwd.trim();
    if (activeDefault != null && activeDefault.isNotEmpty) {
      return activeDefault;
    }

    final defaultCwd = provider.defaultCwd.trim();
    if (defaultCwd.isNotEmpty) return defaultCwd;
    return null;
  }

  void _openProjectFiles(ChatProvider provider, String? projectPath) {
    if (projectPath == null || projectPath.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FileManagerScreen(
          serverId: provider.activeServerId,
          initialPath: projectPath,
        ),
      ),
    );
  }

  void _openProjectInstructions(ChatProvider provider, String? projectPath) {
    final serverId = provider.activeServerId;
    if (serverId == null || projectPath == null || projectPath.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProjectInstructionsScreen(
          serverId: serverId,
          projectPath: projectPath,
        ),
      ),
    );
  }

  void _openTerminal(ChatProvider provider, String? projectPath) {
    final serverId = provider.activeServerId;
    if (serverId == null) return;
    final serverName = provider.connMgr.activeConfig?.name;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TerminalScreen(
          serverId: serverId,
          serverName: serverName,
          initialCwd: projectPath,
        ),
      ),
    );
  }

  Widget _buildModelChip(ChatProvider provider) {
    final currentModel = provider.sessionModel ?? '';
    final name = currentModel.isEmpty
        ? 'Model'
        : _modelDisplayName(provider, currentModel);

    return PopupMenuButton<String>(
      onSelected: (value) => provider.setModel(value),
      tooltip: 'Model: $name',
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      child: _headerControl(name, dropdown: true, maxWidth: 200),
      itemBuilder: (context) => provider.supportedModels.map((model) {
        final value = (model['value'] ?? model['id'] ?? '').toString();
        final modelName = _modelDisplayNameForEntry(model, value);
        final description = model['description'] as String? ?? '';
        final isSelected = value == currentModel;
        return PopupMenuItem(
          value: value,
          height: 36,
          child: Row(
            children: [
              if (isSelected)
                Icon(
                  Icons.check,
                  size: 16,
                  color: Theme.of(context).colorScheme.primary,
                )
              else
                const SizedBox(width: 16),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      modelName,
                      style: TextStyle(
                        fontWeight: isSelected
                            ? FontWeight.bold
                            : FontWeight.normal,
                      ),
                    ),
                    if (description.isNotEmpty)
                      Text(
                        description,
                        style: TextStyle(
                          fontSize: 11,
                          color: Theme.of(
                            context,
                          ).colorScheme.onSurface.withAlpha(128),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  String _selectedVoiceLabel(ChatProvider provider) {
    if (provider.ttsEngineMode == TtsEngineMode.kokoroServer ||
        provider.ttsEngineMode == TtsEngineMode.kokoroDevice) {
      return provider.selectedTtsEngineVoice?.name ?? 'Default voice';
    }
    if (provider.ttsEngineMode == TtsEngineMode.elevenLabs) {
      return provider.selectedTtsEngineVoice?.name ?? 'ElevenLabs voice';
    }
    return provider.selectedTtsVoice?.name ?? 'System voice';
  }

  String _modelDisplayName(ChatProvider provider, String modelId) {
    for (final model in provider.supportedModels) {
      final value = (model['value'] ?? model['id'] ?? '').toString();
      if (value == modelId) return _modelDisplayNameForEntry(model, modelId);
    }
    return _modelName(modelId);
  }

  String _modelDisplayNameForEntry(Map<String, dynamic> model, String value) {
    final displayName = model['displayName'] ?? model['label'] ?? model['name'];
    final text = displayName?.toString().trim() ?? '';
    return text.isNotEmpty ? text : _modelName(value);
  }

  /// Effort for the session. Claude sessions also get "Thinking off" here,
  /// the one thinking setting that still matters on current models; picking
  /// any effort level turns adaptive thinking back on.
  Widget _buildEffortChip(ChatProvider provider) {
    final isClaude = provider.activeSessionIsClaude;
    final thinkingOff = isClaude && provider.thinking['type'] == 'disabled';
    final color = thinkingOff
        ? Theme.of(context).colorScheme.onSurfaceVariant
        : switch (provider.effort) {
            'minimal' ||
            'medium' => Theme.of(context).colorScheme.onSurfaceVariant,
            'low' => context.palette.shade(Colors.blue, 300),
            'max' ||
            'xhigh' ||
            'ultra' => context.palette.shade(Colors.orange, 300),
            _ => Theme.of(context).colorScheme.primary, // high
          };
    final label = thinkingOff
        ? _thinkingOffLabel
        : _effortLabel(provider.effort);
    final options = provider.selectedModelEffortLevels;

    Widget item(String text, bool selected) => Row(
      children: [
        if (selected)
          Icon(
            Icons.check,
            size: 16,
            color: Theme.of(context).colorScheme.primary,
          )
        else
          const SizedBox(width: 16),
        const SizedBox(width: 8),
        Text(text),
      ],
    );

    return PopupMenuButton<String>(
      onSelected: (value) {
        if (value == _thinkingOffValue) {
          provider.setThinking({'type': 'disabled'});
          return;
        }
        if (isClaude && provider.thinking['type'] != 'adaptive') {
          provider.setThinking({'type': 'adaptive'});
        }
        provider.setEffort(value);
      },
      tooltip: isClaude ? 'Effort: $label' : 'Reasoning effort: $label',
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      child: _headerControl(label, color: color, dropdown: true),
      itemBuilder: (context) => [
        for (final e in options)
          PopupMenuItem(
            value: e,
            height: 36,
            child: item(_effortLabel(e), !thinkingOff && e == provider.effort),
          ),
        if (isClaude) ...[
          const PopupMenuDivider(),
          PopupMenuItem(
            value: _thinkingOffValue,
            height: 36,
            child: item(_thinkingOffLabel, thinkingOff),
          ),
        ],
      ],
    );
  }

  static const _thinkingOffValue = 'thinking-off';
  static const _thinkingOffLabel = 'Thinking off';

  String _effortLabel(String effort) {
    switch (effort) {
      case 'minimal':
        return 'Minimal';
      case 'xhigh':
        return 'XHigh';
      case 'ultra':
        return 'Ultra';
      default:
        if (effort.isEmpty) return 'Default';
        return effort[0].toUpperCase() + effort.substring(1);
    }
  }

  String _formatModeName(String mode) {
    if (mode.isEmpty) return 'Default';
    return mode
        .split(RegExp(r'[-_\s]+'))
        .where((part) => part.isNotEmpty)
        .map((part) => part[0].toUpperCase() + part.substring(1))
        .join(' ');
  }

  static const _permModes = [
    (
      'bypassPermissions',
      'Yolo',
      'Auto-approve, ask on safety checks',
      Icons.speed,
    ),
    ('superYolo', 'Super Yolo', 'Auto-approve everything', Icons.flash_on),
    (
      'auto',
      'Smart Auto',
      'AI classifier approves safe actions',
      Icons.smart_toy,
    ),
    (
      'acceptEdits',
      'Auto-Edit',
      'Auto-approve edits, ask for commands',
      Icons.edit,
    ),
    ('default', 'Ask', 'Ask before risky actions', Icons.shield_outlined),
    ('plan', 'Plan', 'Plan only, no execution', Icons.edit_note),
  ];

  List<(String, String, String, IconData)> _permissionModesForBackend(
    String? backend,
  ) {
    if (backend == 'codex') {
      return const [
        (
          'bypassPermissions',
          'Yolo',
          'Auto-approve except protected files',
          Icons.speed,
        ),
        ('superYolo', 'Super Yolo', 'Auto-approve everything', Icons.flash_on),
        (
          'default',
          'Ask',
          'Ask before commands and file changes',
          Icons.shield_outlined,
        ),
        ('plan', 'Read Only', 'No commands or file writes', Icons.visibility),
      ];
    }
    // Gemini has no Smart Auto classifier.
    if (backend == 'gemini') {
      return _permModes.where((mode) => mode.$1 != 'auto').toList();
    }
    return _permModes;
  }

  String _displayPermissionMode(String mode, String? backend) {
    if (backend == 'codex' && (mode == 'auto' || mode == 'acceptEdits')) {
      return 'default';
    }
    if (backend == 'gemini' && mode == 'auto') return 'default';
    return mode;
  }

  bool get _darkMode => Theme.of(context).brightness == Brightness.dark;

  /// Header tint per permission mode: a deep bar with pale text in dark mode,
  /// a pale bar with deep text in light mode.
  _PermTheme? _permissionModeTheme(String mode) {
    final dark = _darkMode;
    switch (mode) {
      case 'plan':
        return dark
            ? const _PermTheme(Color(0xFF1A4D2E), Color(0xFFB8E6C8))
            : const _PermTheme(Color(0xFFD6F0DE), Color(0xFF14532D));
      case 'auto':
        return dark
            ? const _PermTheme(Color(0xFF1A3D4D), Color(0xFFA0D5E6))
            : const _PermTheme(Color(0xFFD5EBF2), Color(0xFF134E5E));
      case 'acceptEdits':
        return dark
            ? const _PermTheme(Color(0xFF4D3D1A), Color(0xFFE6D5A0))
            : const _PermTheme(Color(0xFFF3E8C6), Color(0xFF5C4813));
      case 'default':
        return dark
            ? const _PermTheme(Color(0xFF4D2A1A), Color(0xFFE6C0A0))
            : const _PermTheme(Color(0xFFF3DCCB), Color(0xFF5C2E14));
      case 'superYolo':
        return dark
            ? const _PermTheme(Color(0xFF4D1A3A), Color(0xFFE6A0C8))
            : const _PermTheme(Color(0xFFF3D2E4), Color(0xFF5C1A42));
      default:
        return null; // bypassPermissions — default theme
    }
  }

  _PermTheme _fastModeTheme() => _darkMode
      ? const _PermTheme(Color(0xFF641E1E), Color(0xFFFFC9C9))
      : const _PermTheme(Color(0xFFF8D7D7), Color(0xFF7A1F1F));

  IconData _permissionModeIcon(String mode) {
    for (final m in _permModes) {
      if (m.$1 == mode) return m.$4;
    }
    return Icons.speed;
  }

  String _permissionModeLabel(String mode, {String? backend}) {
    for (final m in _permissionModesForBackend(backend)) {
      if (m.$1 == mode) return m.$2;
    }
    return 'Yolo';
  }

  void _showPermissionModePicker(ChatProvider provider) {
    final mode = provider.permissionMode ?? 'bypassPermissions';
    final modes = _permissionModesForBackend(provider.activeSessionBackend);
    final displayMode = _displayPermissionMode(
      mode,
      provider.activeSessionBackend,
    );
    final RenderBox button = context.findRenderObject() as RenderBox;

    showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        0,
        kToolbarHeight + MediaQuery.of(context).padding.top,
        button.size.width,
        0,
      ),
      items: [
        for (final entry in modes)
          PopupMenuItem(
            value: entry.$1,
            height: 36,
            child: Row(
              children: [
                if (entry.$1 == displayMode)
                  Icon(
                    Icons.check,
                    size: 16,
                    color: Theme.of(context).colorScheme.primary,
                  )
                else
                  const SizedBox(width: 16),
                const SizedBox(width: 8),
                Icon(entry.$4, size: 16),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(entry.$2),
                      Text(
                        entry.$3,
                        style: TextStyle(
                          fontSize: 11,
                          color: Theme.of(
                            context,
                          ).colorScheme.onSurface.withAlpha(128),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    ).then((value) {
      if (value != null) provider.setPermissionMode(value);
    });
  }

  /// The meter the header and the context dialog share, so both measure the
  /// same thing. Claude sessions measure toward auto-compaction.
  ContextMeter? _contextMeter(
    ChatProvider provider,
    Map<String, dynamic> usage,
  ) {
    final claude = provider.activeSessionIsClaude;
    final reported = provider.contextUsage;
    return ContextMeter.from(
      usage: usage,
      context: reported?['sessionId'] == provider.activeSessionId
          ? reported
          : null,
      autoCompact: !claude || provider.claudeAutoCompactEnabled,
      pendingWindow: claude ? provider.claudeAutoCompactWindowEffective : null,
    );
  }

  Color _contextMeterColor(ContextMeter meter) => meter.fill >= 0.9
      ? context.palette.shade(Colors.red, 300)
      : meter.fill >= 0.7
      ? context.palette.shade(Colors.orange, 300)
      : Theme.of(context).colorScheme.onSurface.withAlpha(215);

  /// The header's context meter: how close the session is to compacting,
  /// with the numbers under it. The whole block opens the context dialog.
  Widget _buildUsageIndicator(
    ChatProvider provider,
    Map<String, dynamic> usage,
  ) {
    final meter = _contextMeter(provider, usage);
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final muted = onSurface.withAlpha(150);
    final color = meter == null ? muted : _contextMeterColor(meter);
    final percent = meter == null ? null : (meter.fill * 100).round();
    final detail = AppPlatform.isWindows
        ? 'Click for details'
        : 'Tap for details';
    return Tooltip(
      message: meter == null
          ? 'Context details'
          : meter.compactAt != null
          ? 'Context: $percent% of the way to compaction'
          : 'Context: $percent% full',
      child: InkWell(
        key: const ValueKey('session-header-usage'),
        onTap: () => _showContextDialog(usage),
        borderRadius: BorderRadius.circular(6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (meter != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$percent%',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: color,
                        ),
                      ),
                      const SizedBox(width: 6),
                      ContextMeterBar(meter: meter, color: color),
                    ],
                  ),
                const SizedBox(height: 3),
                Text(
                  meter == null
                      ? detail
                      : '${formatCompactCount(meter.usedTokens)} / '
                            '${formatCompactCount(meter.limit)}',
                  style: TextStyle(fontSize: 11, color: muted),
                ),
                if (meter != null)
                  Text(
                    detail,
                    style: TextStyle(
                      fontSize: 9.5,
                      color: muted.withAlpha(110),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showClaudeAutoCompactWindowDialog(ChatProvider provider) async {
    final inherited = provider.claudeAutoCompactWindowOverride == null;
    final controller = TextEditingController(
      text: provider.claudeAutoCompactWindowOverride?.toString() ?? '',
    );
    String? error;
    // Claude starts compacting this many tokens before the window fills.
    final reported = provider.contextUsage;
    final reserve =
        ((reported?['maxTokens'] as num?)?.toInt() ?? 0) -
        ((reported?['autoCompactThreshold'] as num?)?.toInt() ?? 0);
    final hasReserve = reported?['autoCompactThreshold'] != null && reserve > 0;
    final selected = await showDialog<int?>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Session auto-compact window'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [
                  inherited
                      ? provider.claudeAutoCompactWindowEffective == null
                            ? "This session uses the model's default window."
                            : "This session uses the computer's window, ${formatThousands(provider.claudeAutoCompactWindowEffective!)} tokens."
                      : 'This session has its own window.',
                  if (hasReserve)
                    'Compaction starts ${formatCompactCount(reserve)} tokens before the window fills.',
                ].join(' '),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Override tokens',
                  hintText: '100000–1000000',
                  helperText: 'Leave blank to inherit the computer setting.',
                  errorText: error,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final raw = controller.text.trim();
                if (raw.isEmpty) {
                  Navigator.pop(dialogContext, -1);
                  return;
                }
                final value = int.tryParse(raw);
                if (value == null || value < 100000 || value > 1000000) {
                  setDialogState(() {
                    error = 'Enter an integer from 100,000 to 1,000,000';
                  });
                  return;
                }
                Navigator.pop(dialogContext, value);
              },
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (!mounted || selected == null) return;
    provider.setClaudeAutoCompactWindowOverride(
      selected == -1 ? null : selected,
    );
  }

  Future<void> _showContextDialog(Map<String, dynamic> usage) async {
    final provider = context.read<ChatProvider>();
    final accountSessionId = provider.activeSessionId;
    final accountServerId = provider.connMgr.activeServerId;
    Map<String, dynamic>? codexStatus = provider.codexStatus;
    if (provider.activeSessionBackend == 'codex') {
      final navigator = Navigator.of(context, rootNavigator: true);
      var loadingOpen = true;
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (dlgCtx) => AlertDialog(
            content: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 14),
                Flexible(
                  child: Text(
                    'Loading Codex status...',
                    style: TextStyle(
                      color: Theme.of(dlgCtx).colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ).whenComplete(() => loadingOpen = false),
      );
      codexStatus = await provider.requestCodexStatus() ?? codexStatus;
      if (!mounted) return;
      if (loadingOpen) {
        navigator.pop();
      }
    }
    // Started before the dialog so the panel fills in without blocking the
    // tap; a FutureBuilder below renders it when it lands.
    final claudeUsageFuture = provider.activeSessionIsClaude
        ? provider.requestClaudeUsage()
        : null;
    final geminiUsageFuture = provider.activeSessionBackend == 'gemini'
        ? provider.requestGeminiUsage()
        : null;
    final ctx = provider.contextUsage;
    final inputTokens = (usage['inputTokens'] as num?)?.toInt() ?? 0;
    final outputTokens = (usage['outputTokens'] as num?)?.toInt() ?? 0;
    final cacheRead = (usage['cacheReadTokens'] as num?)?.toInt() ?? 0;
    final cacheCreate = (usage['cacheCreateTokens'] as num?)?.toInt() ?? 0;
    final numTurns = (usage['numTurns'] as num?)?.toInt();
    final stopReason = usage['stopReason'] as String?;
    final resultSubtype = usage['resultSubtype'] as String?;

    // Use SDK context usage if available, fall back to basic usage data
    final totalTokens =
        (ctx?['totalTokens'] as num?)?.toInt() ??
        (inputTokens + cacheRead + cacheCreate);
    final maxTokens =
        (ctx?['maxTokens'] as num?)?.toInt() ??
        (usage['contextWindow'] as num?)?.toInt() ??
        0;
    final freeTokens = maxTokens > totalTokens ? maxTokens - totalTokens : 0;
    final model = ctx?['model'] as String?;

    // Split the window by what each row is. Only the `used` rows occupy it,
    // and they are the only ones the bar and the headline may count.
    var breakdown = classifyContextCategories(
      ctx?['categories'],
      palette: context.palette,
    );
    if (breakdown.isEmpty) {
      // Codex and pre-SDK sessions report no categories, only raw counts.
      final fallback = <ContextCategory>[
        if (cacheRead > 0)
          ContextCategory('Cached', cacheRead, context.palette.blue),
        if (cacheCreate > 0)
          ContextCategory('New cache', cacheCreate, context.palette.green),
        if (inputTokens > 0)
          ContextCategory('Uncached', inputTokens, context.palette.yellow),
      ];
      breakdown = ContextBreakdown(
        used: fallback,
        usedTokens: fallback.fold(0, (sum, c) => sum + c.tokens),
        bufferTokens: 0,
        freeTokens: freeTokens,
        deferredTokens: 0,
      );
    }
    // The headline reads off the same number the bar is drawn from, so the
    // two cannot disagree.
    final usedTokens = breakdown.isEmpty ? totalTokens : breakdown.usedTokens;
    final usedRatio = maxTokens > 0 ? usedTokens / maxTokens : 0.0;

    final autoCompactThreshold = (ctx?['autoCompactThreshold'] as num?)
        ?.toInt();
    final isAutoCompact = ctx?['isAutoCompactEnabled'] == true;

    final theme = Theme.of(context);
    final meter = _contextMeter(provider, usage);
    // A session that compacts headlines the header meter's measure, how far
    // along it is to compaction, so the two numbers agree.
    final compactAt = meter?.compactAt;
    final headlineRatio = compactAt != null && compactAt > 0
        ? (usedTokens / compactAt).clamp(0.0, 1.0)
        : usedRatio;

    showDialog(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        titlePadding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
        contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        title: Row(
          children: [
            Icon(Icons.donut_small, size: 20, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                model != null ? 'Context ($model)' : 'Context Window',
                style: const TextStyle(fontSize: 16),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.pop(dlgCtx),
              icon: const Icon(Icons.close, size: 20),
            ),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Fill percentage headline
                Text(
                  maxTokens > 0
                      ? '${(headlineRatio * 100).round()}% used'
                      : 'No context data',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w600,
                    color: headlineRatio >= 0.9
                        ? context.palette.shade(Colors.red, 300)
                        : headlineRatio >= 0.7
                        ? context.palette.shade(Colors.orange, 300)
                        : theme.colorScheme.onSurface,
                  ),
                ),
                if (maxTokens > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    compactAt != null
                        ? '${formatCompactCount(usedTokens)} / ${formatCompactCount(compactAt)} tokens. '
                              'The window is ${formatCompactCount(meter!.windowTokens)}.'
                        : '${formatCompactCount(usedTokens)} / ${formatCompactCount(maxTokens)} tokens',
                    style: TextStyle(
                      fontSize: 13,
                      color: theme.colorScheme.onSurface.withAlpha(178),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                if (maxTokens > 0)
                  ContextUsageBar(
                    breakdown: breakdown,
                    maxTokens: maxTokens,
                    autoCompactThreshold: isAutoCompact
                        ? autoCompactThreshold
                        : null,
                  ),
                // Where this session compacts, measured the way the header
                // meter measures it, and the control that moves it.
                if (provider.activeSessionIsClaude)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          compactAt != null
                              ? 'Compacts at ${formatCompactCount(compactAt)}, the tick on the bar.'
                              : 'Auto-compact is off',
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.onSurface.withAlpha(178),
                          ),
                        ),
                      ),
                      TextButton(
                        key: const ValueKey('context-change-limit'),
                        onPressed: () {
                          Navigator.pop(dlgCtx);
                          unawaited(
                            _showClaudeAutoCompactWindowDialog(provider),
                          );
                        },
                        child: const Text('Change limit'),
                      ),
                    ],
                  ),
                const SizedBox(height: 14),
                // Legend for the bar above, in the same order and colours.
                // A category that has a breakdown opens to show it in place,
                // rather than repeating the category further down the dialog
                // under a heading of its own.
                ...breakdown.used.map(
                  (category) => _ContextRow(
                    label: category.name,
                    value: formatCompactCount(category.tokens),
                    color: category.color,
                    share: usedTokens > 0
                        ? category.tokens / usedTokens * 100
                        : null,
                    children: _categoryDetail(category.name, ctx, theme),
                  ),
                ),

                // Inside the window but unoccupied, plus the tool schemas
                // held outside it. None of these have a legend row to nest
                // under, because none of them count toward the percentage.
                ..._contextReserveRows(
                  breakdown,
                  freeTokens,
                  headlineRatio,
                  ctx,
                  theme,
                ),

                ..._accountRows(ctx?['account'], theme),

                if (claudeUsageFuture != null)
                  FutureBuilder<Map<String, dynamic>?>(
                    future: claudeUsageFuture,
                    builder: (_, snap) => snap.data == null
                        ? const SizedBox.shrink()
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Divider(height: 20),
                              ClaudeAccountUsage(usage: snap.data!),
                            ],
                          ),
                  ),

                if (geminiUsageFuture != null)
                  FutureBuilder<Map<String, dynamic>?>(
                    future: geminiUsageFuture,
                    builder: (_, snap) => snap.data == null
                        ? const SizedBox.shrink()
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Divider(height: 20),
                              GeminiAccountUsage(usage: snap.data!),
                            ],
                          ),
                  ),

                if (codexStatus != null) ...[
                  const Divider(height: 12),
                  CodexAccountUsage(
                    status: codexStatus,
                    consumeReset: provider.activeSessionBackend == 'codex'
                        ? (attemptId) => provider.consumeCodexReset(
                            attemptId,
                            sessionId: accountSessionId,
                            serverId: accountServerId,
                          )
                        : null,
                  ),
                ],

                // Metadata
                if (numTurns != null)
                  _contextDetailRow('Turns', '$numTurns', theme),
                // Last reply's output tokens. Not part of the window, which
                // is why it is here and no longer a legend row with a
                // colour that matched nothing in the bar.
                if (outputTokens > 0)
                  _contextDetailRow(
                    'Last output',
                    formatCompactCount(outputTokens),
                    theme,
                  ),
                if (stopReason != null)
                  _contextDetailRow('Stop reason', stopReason, theme),
                if (resultSubtype != null && resultSubtype.startsWith('error_'))
                  _contextDetailRow(
                    'Result',
                    resultSubtype.replaceAll('_', ' '),
                    theme,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Which Claude account the session runs under, from the SDK's
  /// `accountInfo`. Third-party providers report only the provider.
  List<Widget> _accountRows(Object? account, ThemeData theme) {
    if (account is! Map) return const [];
    String? field(String key) {
      final value = account[key];
      return value is String && value.trim().isNotEmpty ? value.trim() : null;
    }

    const providers = {
      'bedrock': 'Amazon Bedrock',
      'vertex': 'Google Vertex AI',
      'foundry': 'Microsoft Foundry',
      'gateway': 'Enterprise gateway',
    };
    final provider = field('apiProvider');
    final rows = [
      if (field('email') case final email?) ('Account', email),
      if (field('organization') case final org?) ('Organization', org),
      if (field('subscriptionType') case final plan?)
        ('Plan', plan[0].toUpperCase() + plan.substring(1)),
      if (provider != null && provider != 'firstParty')
        ('Provider', providers[provider] ?? provider),
    ];
    if (rows.isEmpty) return const [];
    return [
      const Divider(height: 20),
      for (final (label, value) in rows) _contextDetailRow(label, value, theme),
    ];
  }

  /// The parts of the window the percentage does not count.
  ///
  /// Deferred tools opens onto the MCP tools held outside the window, which
  /// is where nearly all of them live: they are listed but their schemas are
  /// not loaded, so they cost the session nothing until one is called.
  List<Widget> _contextReserveRows(
    ContextBreakdown breakdown,
    int fallbackFree,
    double usedRatio,
    Map<String, dynamic>? ctx,
    ThemeData theme,
  ) {
    final free = breakdown.freeTokens > 0 ? breakdown.freeTokens : fallbackFree;
    final rows = <(String, int, List<Widget>)>[
      if (free > 0) ('Free space', free, const <Widget>[]),
      if (breakdown.bufferTokens > 0)
        ('Compact buffer', breakdown.bufferTokens, const <Widget>[]),
      if (breakdown.deferredTokens > 0)
        (
          'Deferred tools',
          breakdown.deferredTokens,
          _tokenRows(_mcpTools(ctx, loaded: false), theme),
        ),
    ];
    if (rows.isEmpty) return const [];
    return [
      _ContextSection(
        title: "Not in the ${(usedRatio * 100).toStringAsFixed(0)}%",
        total: formatCompactCount(rows.fold(0, (sum, row) => sum + row.$2)),
        hint:
            'Window space nothing is using, the amount held back to run a '
            'compaction, and tool definitions kept outside the window until '
            'something calls for them.',
        children: [
          for (final row in rows)
            _ContextRow(
              label: row.$1,
              value: formatCompactCount(row.$2),
              children: row.$3,
            ),
        ],
      ),
    ];
  }

  /// What a legend category opens onto, or nothing when the payload carries
  /// no breakdown for it.
  ///
  /// System prompt and System tools have none: the SDK itemises those only at
  /// `detail: 'full'`, which token-counts every category over the API, and
  /// this runs on every session init.
  List<Widget> _categoryDetail(
    String name,
    Map<String, dynamic>? ctx,
    ThemeData theme,
  ) {
    switch (name) {
      case 'Messages':
        final breakdown = ctx?['messageBreakdown'] as Map<String, dynamic>?;
        return breakdown == null
            ? const []
            : _msgBreakdownRows(breakdown, theme);
      case 'Skills':
        return _tokenRows((ctx?['skills'] as Map?)?['skillFrontmatter'], theme);
      case 'Memory files':
        return _tokenRows(ctx?['memoryFiles'], theme, labelKey: 'path');
      case 'MCP tools':
        return _tokenRows(_mcpTools(ctx, loaded: true), theme);
      case 'Agents':
        return _tokenRows(ctx?['agents'], theme, labelKey: 'agentType');
      default:
        return const [];
    }
  }

  /// The MCP tools whose schemas are loaded into the window, or the ones
  /// held back. Tools predating `isLoaded` count as loaded.
  List<dynamic> _mcpTools(Map<String, dynamic>? ctx, {required bool loaded}) {
    final tools = ctx?['mcpTools'];
    if (tools is! List) return const [];
    return tools
        .where((tool) => ((tool as Map?)?['isLoaded'] != false) == loaded)
        .toList();
  }

  /// `{name, tokens}` records as rows, largest first. Paths show their last
  /// segment, since the directories are identical and eat the width.
  List<Widget> _tokenRows(
    dynamic list,
    ThemeData theme, {
    String labelKey = 'name',
  }) {
    if (list is! List) return const [];
    final rows =
        list
            .whereType<Map>()
            .map(
              (entry) => (
                '${entry[labelKey] ?? entry['name'] ?? ''}'.split('/').last,
                (entry['tokens'] as num?)?.toInt() ?? 0,
              ),
            )
            .where((row) => row.$1.isNotEmpty && row.$2 > 0)
            .toList()
          ..sort((a, b) => b.$2.compareTo(a.$2));
    return [
      for (final row in rows)
        _contextDetailRow(row.$1, formatCompactCount(row.$2), theme),
    ];
  }

  /// Non-zero slices of the Messages category, largest first.
  List<Widget> _msgBreakdownRows(
    Map<String, dynamic> breakdown,
    ThemeData theme,
  ) {
    const labels = {
      'userMessageTokens': 'User messages',
      'assistantMessageTokens': 'Assistant messages',
      'toolCallTokens': 'Tool calls',
      'toolResultTokens': 'Tool results',
      'attachmentTokens': 'Attachments',
      'redirectedContextTokens': 'Redirected context',
    };
    final rows =
        labels.entries
            .map((e) => (e.value, (breakdown[e.key] as num?)?.toInt() ?? 0))
            .where((row) => row.$2 > 0)
            .toList()
          ..sort((a, b) => b.$2.compareTo(a.$2));
    return [
      for (final row in rows)
        _contextDetailRow(row.$1, formatCompactCount(row.$2), theme),
    ];
  }

  Widget _contextDetailRow(String label, String value, ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: theme.colorScheme.onSurface.withAlpha(128),
            ),
          ),
          const Spacer(),
          Text(value, style: const TextStyle(fontSize: 12)),
        ],
      ),
    );
  }

  Widget _buildConnectionIndicator(ConnectionStatus status) {
    Color color;
    String tooltip;
    switch (status) {
      case ConnectionStatus.connected:
        color = context.palette.success;
        tooltip = 'Connected';
        break;
      case ConnectionStatus.connecting:
        color = context.palette.warning;
        tooltip = 'Connecting...';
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

    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Tooltip(
        message: tooltip,
        child: Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
      ),
    );
  }

  Future<void> _showVoicePicker(
    BuildContext context,
    ChatProvider provider,
  ) async {
    // Ensure voices are loaded
    await provider.initTtsVoices();
    if (!context.mounted) return;

    final voices = provider.ttsVoices;
    if (voices.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No voices available on this device')),
      );
      return;
    }

    showAppBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.5,
          minChildSize: 0.3,
          maxChildSize: 0.8,
          expand: false,
          builder: (_, scrollController) {
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Select Voice',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.builder(
                    controller: scrollController,
                    itemCount: voices.length,
                    itemBuilder: (_, i) {
                      final voice = voices[i];
                      final isSelected = voice == provider.selectedTtsVoice;
                      return ListTile(
                        title: Text(
                          voice.name,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: isSelected
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                        subtitle: Text(
                          voice.locale,
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: isSelected
                            ? Icon(
                                Icons.check,
                                color: Theme.of(context).colorScheme.primary,
                              )
                            : null,
                        onTap: () {
                          provider.setTtsVoice(voice);
                          Navigator.pop(ctx);
                        },
                        onLongPress: () {
                          provider.previewTtsVoice(voice);
                        },
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    'Long-press a voice to preview',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(
                        context,
                      ).colorScheme.onSurface.withAlpha(128),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showKokoroVoicePicker(BuildContext context, ChatProvider provider) {
    showAppBottomSheet(
      context: context,
      builder: (ctx) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Kokoro Voice',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const Divider(height: 1),
            ...kokoroVoices.map((voice) {
              final isSelected =
                  provider.selectedTtsEngineVoice?.id == voice.id;
              return ListTile(
                title: Text(
                  voice.name,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: isSelected
                        ? FontWeight.bold
                        : FontWeight.normal,
                  ),
                ),
                trailing: isSelected
                    ? Icon(
                        Icons.check,
                        color: Theme.of(context).colorScheme.primary,
                      )
                    : null,
                onTap: () {
                  provider.setKokoroVoice(voice);
                  Navigator.pop(ctx);
                },
                onLongPress: () => provider.previewKokoroVoice(voice),
              );
            }),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                'Long-press a voice to preview',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurface.withAlpha(128),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showElevenLabsVoicePicker(
    BuildContext context,
    ChatProvider provider,
  ) async {
    if (!provider.hasElevenLabsApiKey) {
      await Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const VoiceSpeechScreen()));
      return;
    }
    if (provider.elevenLabsVoices.length <= 1 &&
        !provider.elevenLabsVoicesLoading) {
      try {
        await provider.refreshElevenLabsVoices();
      } catch (_) {}
    }
    if (!context.mounted) return;
    await showAppBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => AnimatedBuilder(
        animation: provider,
        builder: (_, _) => DraggableScrollableSheet(
          initialChildSize: 0.55,
          minChildSize: 0.3,
          maxChildSize: 0.85,
          expand: false,
          builder: (_, scrollController) {
            final voices = provider.elevenLabsVoices;
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'ElevenLabs Voice',
                    style: Theme.of(sheetContext).textTheme.titleMedium,
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.builder(
                    controller: scrollController,
                    itemCount: voices.length,
                    itemBuilder: (_, index) {
                      final voice = voices[index];
                      final selected =
                          provider.selectedElevenLabsVoice?.id == voice.id;
                      final loading =
                          provider.elevenLabsPreviewLoadingVoiceId == voice.id;
                      return ListTile(
                        title: Text(
                          voice.name,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: selected
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                        trailing: loading
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : selected
                            ? Icon(
                                Icons.check,
                                color: Theme.of(
                                  sheetContext,
                                ).colorScheme.primary,
                              )
                            : null,
                        onTap: () {
                          provider.setElevenLabsVoice(voice);
                          Navigator.pop(sheetContext);
                        },
                        onLongPress: () => unawaited(
                          _previewElevenLabsVoice(
                            sheetContext,
                            provider,
                            voice,
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    'Long-press a voice to preview',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(
                        sheetContext,
                      ).colorScheme.onSurface.withAlpha(128),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
    await provider.stopElevenLabsVoicePreview();
  }

  Future<void> _previewElevenLabsVoice(
    BuildContext context,
    ChatProvider provider,
    TtsEngineVoice voice,
  ) async {
    try {
      await provider.previewElevenLabsVoice(voice);
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$error'.replaceFirst('Exception: ', ''))),
      );
    }
  }

  /// Derive a friendly model name from the model ID value.
  /// e.g. "claude-sonnet-4-5-20250929" -> "Sonnet 4.5"
  ///      "claude-opus-4-6" -> "Opus 4.6"
  ///      "claude-haiku-4-5-20251001" -> "Haiku 4.5"
  String _modelName(String modelId) {
    // Strip "claude-" prefix
    var s = modelId.replaceFirst(RegExp(r'^claude-'), '');
    // Strip date suffix (e.g. "-20250929")
    s = s.replaceFirst(RegExp(r'-\d{8}$'), '');
    // Parse family and version: "sonnet-4-5" -> family=sonnet, major=4, minor=5
    final match = RegExp(r'^(\w+)-(\d+)-(\d+)').firstMatch(s);
    if (match != null) {
      final family = match.group(1)!;
      final major = match.group(2)!;
      final minor = match.group(3)!;
      return '${family[0].toUpperCase()}${family.substring(1)} $major.$minor';
    }
    // Fallback: just capitalize
    if (s.isNotEmpty) return s[0].toUpperCase() + s.substring(1);
    return modelId;
  }

  Widget _buildRateLimitBanner(HarnessRateLimit limit) {
    final theme = Theme.of(context);
    final background = limit.isRejected
        ? theme.colorScheme.errorContainer
        : theme.colorScheme.secondaryContainer;
    final foreground = limit.isRejected
        ? theme.colorScheme.onErrorContainer
        : theme.colorScheme.onSecondaryContainer;
    final utilization = limit.utilizationPercent;
    final usage = utilization == null
        ? ''
        : ' · ${utilization.toStringAsFixed(0)}% used';
    final reset = _formatRateLimitReset(limit.resetsAt);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: background,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            limit.window == HarnessRateLimitWindow.weekly
                ? Icons.calendar_view_week
                : Icons.schedule,
            size: 14,
            color: foreground,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '${limit.label} ${limit.isRejected ? 'reached' : 'warning'}'
              '$usage · $reset',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatRateLimitReset(DateTime? reset) {
    if (reset == null) return 'reset time unavailable';
    final local = reset.toLocal();
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final date = DateTime(local.year, local.month, local.day);
    final String day;
    if (DateUtils.isSameDay(local, now)) {
      day = 'today';
    } else if (DateUtils.isSameDay(date, tomorrow)) {
      day = 'tomorrow';
    } else {
      day = DateFormat.MMMEd().format(local);
    }
    return 'resets $day at ${TimeOfDay.fromDateTime(local).format(context)}';
  }

  Widget _buildRetryingBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          RunningIndicator(
            size: 14,
            strokeWidth: 2,
            color: Theme.of(context).colorScheme.onSecondaryContainer,
          ),
          const SizedBox(width: 8),
          Text(
            'Retrying API call...',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: Theme.of(context).colorScheme.onSecondaryContainer,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBackendRecoveryBanner(String message) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: colors.secondaryContainer,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          RunningIndicator(
            size: 14,
            strokeWidth: 2,
            color: colors.onSecondaryContainer,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: colors.onSecondaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHookBanner(String hookName) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: Theme.of(context).colorScheme.tertiaryContainer,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          RunningIndicator(
            size: 14,
            strokeWidth: 2,
            color: Theme.of(context).colorScheme.onTertiaryContainer,
          ),
          const SizedBox(width: 8),
          Text(
            'Running hook: $hookName',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: Theme.of(context).colorScheme.onTertiaryContainer,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCommandPicker(ChatProvider provider, ThemeData theme) {
    final commands = provider.slashCommands;
    final filtered = _commandFilter.isEmpty
        ? commands
        : commands.where((c) {
            final name = _slashName(c).toLowerCase();
            final desc = _slashDescription(c).toLowerCase();
            return name.contains(_commandFilter) ||
                desc.contains(_commandFilter);
          }).toList();

    if (filtered.isEmpty) return const SizedBox.shrink();

    return Container(
      constraints: const BoxConstraints(maxHeight: 200),
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withAlpha(76),
        ),
      ),
      child: ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: filtered.length,
        itemBuilder: (context, index) {
          final cmd = filtered[index];
          final name = _slashName(cmd);
          final desc = _slashDescription(cmd);
          final argHint = _slashArgumentHint(cmd);
          final agent = _slashAgent(cmd);
          final kind = _slashKind(cmd);
          final isSkill = kind == 'skill';
          final badgeColor = isSkill
              ? context.palette.success
              : agent == 'codex'
              ? theme.colorScheme.tertiary
              : agent == 'gemini'
              ? context.palette.gemini
              : theme.colorScheme.primary;
          return InkWell(
            onTap: () => _insertSlashCommand(cmd),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  Text(
                    '/$name',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: theme.colorScheme.primary,
                      fontFamily: 'monospace',
                    ),
                  ),
                  if (argHint.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Text(
                      argHint,
                      style: TextStyle(
                        fontSize: 11,
                        color: theme.colorScheme.onSurface.withAlpha(128),
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ],
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      desc,
                      style: TextStyle(
                        fontSize: 11,
                        color: theme.colorScheme.onSurface.withAlpha(178),
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor.withAlpha(22),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      isSkill ? 'Skill' : 'Command',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: badgeColor.withAlpha(220),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// Opens the full-screen editor on the composer's draft.
  void _openFullEditor(ChatProvider provider) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => ComposerEditorScreen(
          controller: _textController,
          onSend: () => _sendMessage(provider),
        ),
      ),
    );
  }

  Widget _buildInputBar(ChatProvider provider) {
    final theme = Theme.of(context);

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant.withAlpha(76),
          ),
        ),
      ),
      padding: EdgeInsets.only(
        left: 8,
        right: 8,
        top: 4,
        bottom: MediaQuery.of(context).viewInsets.bottom > 0
            ? 4
            : MediaQuery.of(context).padding.bottom + 4,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (provider.hasAttachment) _buildComposerAttachments(provider),
          // Slash command picker
          if (_showCommandPicker && provider.slashCommands.isNotEmpty)
            _buildCommandPicker(provider, theme),
          // Prompt suggestions shown as hint text (see TextField hintText below)
          // Input area
          // In PTT mode with keyboard hidden: large centered mic button above input row
          if (provider.pushToTalk &&
              MediaQuery.of(context).viewInsets.bottom == 0) ...[
            Center(
              child: Listener(
                onPointerDown: (_) {
                  _startPushToTalk(provider);
                },
                onPointerUp: (_) {
                  _stopPushToTalk(provider);
                },
                onPointerCancel: (_) {
                  _stopPushToTalk(provider);
                },
                child: Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: provider.isListening
                        ? context.palette.danger
                        : theme.colorScheme.primaryContainer,
                  ),
                  child: Icon(
                    provider.isListening ? Icons.mic : Icons.mic_none,
                    size: 36,
                    color: provider.isListening
                        ? Colors.white
                        : theme.colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          // Input row — always shown, with inline PTT button when keyboard is up
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (provider.pushToTalk &&
                  MediaQuery.of(context).viewInsets.bottom > 0)
                // Inline PTT button when keyboard is showing
                _ComposerSlot(
                  child: Listener(
                    onPointerDown: (_) {
                      _startPushToTalk(provider);
                    },
                    onPointerUp: (_) {
                      _stopPushToTalk(provider);
                    },
                    onPointerCancel: (_) {
                      _stopPushToTalk(provider);
                    },
                    child: Container(
                      width: 40,
                      height: 40,
                      margin: const EdgeInsets.only(right: 4),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: provider.isListening
                            ? context.palette.danger
                            : theme.colorScheme.primaryContainer,
                      ),
                      child: Icon(
                        provider.isListening ? Icons.mic : Icons.mic_none,
                        size: 20,
                        color: provider.isListening
                            ? Colors.white
                            : theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                )
              else if (!provider.pushToTalk)
                _ComposerSlot(
                  child: VoiceButton(
                    isListening: provider.isListening,
                    onPressed: () => provider.toggleListening(
                      existingText: _textController.text,
                    ),
                  ),
                ),
              // Realtime voice is its own mode with its own model, so it
              // gets its own button next to the regular speech-to-text mic.
              if (provider.activeSessionBackend == 'codex')
                _ComposerSlot(
                  child: IconButton(
                    icon: Icon(
                      Icons.graphic_eq,
                      color: theme.colorScheme.onSurface.withAlpha(178),
                      size: 22,
                    ),
                    tooltip: 'Voice call',
                    onPressed: () => _openRealtimeCall(provider),
                    padding: const EdgeInsets.all(8),
                    constraints: const BoxConstraints(
                      minWidth: 40,
                      minHeight: 40,
                    ),
                  ),
                ),
              Expanded(
                // Grows to about 40% of the space the keyboard leaves, then
                // scrolls. Past three lines an expand button opens the
                // full-screen editor on the same draft.
                child: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _textController,
                  builder: (context, value, _) {
                    final media = MediaQuery.of(context);
                    final visible = media.size.height - media.viewInsets.bottom;
                    final maxLines = (visible * 0.4 / 22).floor().clamp(5, 30);
                    final long =
                        '\n'.allMatches(value.text).length >= 2 ||
                        value.text.length > 160;
                    return TextField(
                      controller: _textController,
                      focusNode: _focusNode,
                      decoration: InputDecoration(
                        hintText: provider.promptSuggestions.isNotEmpty
                            ? provider.promptSuggestions.first
                            : 'Type a message...',
                        hintMaxLines: 2,
                        filled: true,
                        fillColor: theme.colorScheme.surfaceContainerHighest,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        isDense: true,
                        // Attach lives inside the pill, so the text gets
                        // the width a separate button took.
                        prefixIconConstraints: BoxConstraints(
                          minWidth: 40 * _ComposerSlot.scale,
                          minHeight: 40 * _ComposerSlot.scale,
                        ),
                        prefixIcon: Builder(
                          builder: (buttonContext) => IconButton(
                            tooltip: 'Attach',
                            padding: EdgeInsets.zero,
                            constraints: BoxConstraints(
                              minWidth: 40 * _ComposerSlot.scale,
                              minHeight: 40 * _ComposerSlot.scale,
                            ),
                            icon: Icon(
                              Icons.attach_file,
                              color: theme.colorScheme.onSurface.withAlpha(178),
                              size: 20 * _ComposerSlot.scale,
                            ),
                            onPressed: () {
                              final box =
                                  buttonContext.findRenderObject()!
                                      as RenderBox;
                              _showAttachmentMenu(
                                provider,
                                anchor: AppPlatform.isWindows
                                    ? box.localToGlobal(Offset.zero) & box.size
                                    : null,
                              );
                            },
                          ),
                        ),
                        suffixIcon: long
                            ? IconButton(
                                icon: const Icon(Icons.open_in_full, size: 20),
                                tooltip: 'Edit full screen',
                                onPressed: () => _openFullEditor(provider),
                              )
                            : null,
                      ),
                      maxLines: maxLines,
                      minLines: 1,
                      textInputAction: TextInputAction.newline,
                    );
                  },
                ),
              ),
              const SizedBox(width: 4),
              if (provider.isProcessing) ...[
                // Send with priority: tap = next, long-press = popup menu
                _ComposerSlot(
                  child: GestureDetector(
                    onTap: () => _sendMessage(provider, priority: 'next'),
                    onLongPressStart: (details) {
                      _showPriorityMenu(
                        context,
                        details.globalPosition,
                        provider,
                        theme,
                      );
                    },
                    child: Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.send,
                        color: theme.colorScheme.secondary,
                      ),
                    ),
                  ),
                ),
                _ComposerSlot(
                  child: HoldToStopButton(
                    color: theme.colorScheme.error,
                    onStop: () => provider.abortQuery(),
                  ),
                ),
              ] else
                _ComposerSlot(
                  child: IconButton(
                    icon: Icon(Icons.send, color: theme.colorScheme.primary),
                    onPressed: () => _sendMessage(provider),
                    padding: const EdgeInsets.all(8),
                    constraints: const BoxConstraints(
                      minWidth: 40,
                      minHeight: 40,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One composer button's slot: a 44 px tall row cell around a 40 px button.
/// On Android XR the whole slot, tap area included, is [scale] times larger,
/// since a pinch aimed by eye lands less precisely than a finger.
class _ComposerSlot extends StatelessWidget {
  const _ComposerSlot({required this.child});

  final Widget child;

  static double get scale => XrController.shared.available ? 1.4 : 1;

  @override
  Widget build(BuildContext context) {
    final slot = SizedBox(height: 44, child: Center(child: child));
    final scale = _ComposerSlot.scale;
    if (scale == 1) return slot;
    return SizedBox(
      height: 44 * scale,
      child: FittedBox(child: slot),
    );
  }
}

class _PermTheme {
  final Color barColor;
  final Color textColor;
  const _PermTheme(this.barColor, this.textColor);
}
