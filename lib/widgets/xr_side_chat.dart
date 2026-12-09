import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/app_palette.dart';
import '../models/message.dart';
import '../services/chat_provider.dart';
import '../services/session_chat.dart';
import '../services/websocket_service.dart' show ConnectionStatus;
import '../services/xr_workspace.dart';
import 'chat_view.dart';
import 'session_backend_watermark.dart';
import 'session_header_parts.dart';
import 'xr_host.dart';

/// An XR chat window: one session's conversation with a composer, beside
/// the app window's own chat. Its header matches the app window's chat
/// header and changes the session's model, effort and mode. The window
/// shows each message once the computer saves it, answers questions, sends
/// prompts and stops runs. Everything else (attachments, approvals, session
/// details) is in the app window, one tap away.
class XrSideChat extends StatefulWidget {
  const XrSideChat({
    super.key,
    required this.serverId,
    required this.sessionId,
  });

  final String serverId;
  final String sessionId;

  @override
  State<XrSideChat> createState() => _XrSideChatState();
}

class _XrSideChatState extends State<XrSideChat> {
  late final ChatProvider _provider;
  late final SessionChat _chat;
  final _input = TextEditingController();

  @override
  void initState() {
    super.initState();
    _provider = context.read<ChatProvider>();
    _chat = _provider.sideChat(widget.serverId, widget.sessionId);
  }

  @override
  void dispose() {
    _provider.releaseSideChat(_chat);
    _input.dispose();
    super.dispose();
  }

  void _send() {
    final text = _input.text;
    if (text.trim().isEmpty) return;
    _provider.sendSidePrompt(_chat, text);
    _input.clear();
  }

  @override
  Widget build(BuildContext context) {
    final running = context.select<ChatProvider, bool>(
      (p) => p.sessions.any(
        (s) =>
            s.id == widget.sessionId &&
            s.serverId == widget.serverId &&
            s.running,
      ),
    );
    final condensed = context.select<ChatProvider, bool>(
      (p) => p.condensedToolUsage,
    );
    return ListenableBuilder(
      listenable: _chat,
      builder: (context, _) {
        final messages = _chat.visible;
        return _SideChatHeaderTheme(
          header: _chat.header,
          child: Scaffold(
            backgroundColor: Colors.black,
            appBar: _SideChatHeader(chat: _chat),
            body: Column(
              children: [
                Expanded(
                  child: !_chat.loaded
                      ? const Center(
                          child: Text(
                            'Loading',
                            style: TextStyle(color: Colors.white70),
                          ),
                        )
                      : ChatView(
                          messages: messages,
                          allMessages: messages,
                          serverId: widget.serverId,
                          sessionStorageKey: 'xr:${widget.sessionId}',
                          isProcessing: running,
                          condensedToolUsage: condensed,
                          todos: _chat.todos,
                          showCodexPlan: false,
                          onAnswer: (questionId, answers) => unawaited(
                            _provider.answerSideQuestion(
                              _chat,
                              questionId,
                              answers,
                            ),
                          ),
                          onSecureInputSubmit: (_, _) {},
                          onSecureInputUseStored: (_, _) {},
                          onSecureInputCancel: (_) {},
                        ),
                ),
                if (_chat.sendError case final error?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
                    child: Text(
                      error,
                      style: TextStyle(
                        color: context.palette.danger,
                        fontSize: 13,
                      ),
                    ),
                  ),
                _composer(context, running),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _composer(BuildContext context, bool running) {
    final theme = Theme.of(context);
    // Same 1.4x targets as the app window's composer on XR.
    final button = 40 * (XrController.shared.available ? 1.4 : 1.0);
    final icon = 22 * (XrController.shared.available ? 1.4 : 1.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: _input,
              minLines: 1,
              maxLines: 5,
              textInputAction: TextInputAction.newline,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: running ? 'Message while it works' : 'Message',
                isDense: true,
                filled: true,
                fillColor: theme.colorScheme.surfaceContainerHighest,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Send',
            constraints: BoxConstraints.tight(Size.square(button)),
            padding: EdgeInsets.zero,
            iconSize: icon,
            color: theme.colorScheme.primary,
            icon: const Icon(Icons.send),
            onPressed: _send,
          ),
          if (running)
            IconButton(
              tooltip: 'Stop',
              constraints: BoxConstraints.tight(Size.square(button)),
              padding: EdgeInsets.zero,
              iconSize: icon,
              color: context.palette.danger,
              icon: const Icon(Icons.stop_circle),
              onPressed: () => _provider.stopSideSession(_chat),
            ),
        ],
      ),
    );
  }
}

/// The app window's chat header theme for a side chat: tinted by its
/// permission or fast mode, else by its backend.
class _SideChatHeaderTheme extends StatelessWidget {
  const _SideChatHeaderTheme({required this.header, required this.child});

  final SessionHeader header;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final dark = base.brightness == Brightness.dark;
    final backend = header.backend;
    final tint = backend == 'codex' && header.codexFastMode
        ? fastModeTheme(dark: dark)
        : permissionModeTheme(
            displayPermissionMode(header.permissionMode, backend),
            dark: dark,
          );
    final AppBarTheme? bar = tint != null
        ? AppBarTheme(
            backgroundColor: tint.barColor,
            foregroundColor: tint.textColor,
          )
        : backend == null
        ? null
        : AppBarTheme(
            backgroundColor: Color.alphaBlend(
              backendColor(base.palette, backend).withAlpha(40),
              base.colorScheme.surface,
            ),
          );
    return bar == null
        ? child
        : Theme(
            data: base.copyWith(appBarTheme: bar),
            child: child,
          );
  }
}

/// A side chat's header, laid out as the app window's chat header: title;
/// computer and permission mode; model, effort and More; then the board,
/// the context meter and the connection dot. Session details open in the
/// app window.
class _SideChatHeader extends StatelessWidget implements PreferredSizeWidget {
  const _SideChatHeader({required this.chat});

  final SessionChat chat;

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    final provider = context.read<ChatProvider>();
    final serverId = chat.serverId;
    final sessionId = chat.sessionId;
    final session = context.select<ChatProvider, Session?>(
      (p) => p.sessions
          .where((s) => s.id == sessionId && s.serverId == serverId)
          .firstOrNull,
    );
    final computer = context.select<ChatProvider, String>(
      (p) =>
          p.serverConfigs.where((c) => c.id == serverId).firstOrNull?.name ??
          'Computer',
    );
    final status = context.select<ChatProvider, ConnectionStatus>(
      (p) => p.connMgr.statusOf(serverId),
    );
    final projectId = context.select<ChatProvider, String?>(
      (p) => p.sessionProjects.projectOf(sessionId),
    );
    final header = chat.header;
    final backend = header.backend ?? session?.backend;
    final editable = provider.sideSettingsSupported(chat);
    final mode = displayPermissionMode(header.permissionMode, backend);
    final theme = Theme.of(context);
    final textColor = theme.appBarTheme.foregroundColor;
    final muted = (textColor ?? theme.colorScheme.onSurface).withAlpha(178);
    void openInApp() => openSessionInAppWindow(provider, serverId, sessionId);

    final modeLabel = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(permissionModeIcon(mode), size: 11, color: muted),
        const SizedBox(width: 4),
        Text(
          permissionModeLabel(mode, backend: backend),
          style: TextStyle(fontSize: 11, color: muted),
        ),
        if (editable)
          Icon(Icons.arrow_drop_down, size: 14, color: muted.withAlpha(128)),
      ],
    );

    return AppBar(
      toolbarHeight: 64,
      automaticallyImplyLeading: false,
      title: _watermark(
        backend,
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: openInApp,
                    child: Text(
                      _title(session, header, backend),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: textColor,
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      Flexible(
                        child: Tooltip(
                          message: session?.cwd ?? '',
                          child: Text(
                            computer,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: muted),
                          ),
                        ),
                      ),
                      Text(' · ', style: TextStyle(fontSize: 11, color: muted)),
                      if (editable)
                        PopupMenuButton<String>(
                          tooltip: 'Permission mode',
                          padding: EdgeInsets.zero,
                          position: PopupMenuPosition.under,
                          onSelected: (value) =>
                              provider.setSidePermissionMode(chat, value),
                          itemBuilder: (context) => permissionModeMenuItems(
                            context,
                            backend: backend,
                            displayMode: mode,
                          ),
                          child: modeLabel,
                        )
                      else
                        modeLabel,
                    ],
                  ),
                  HeaderControlsLine(
                    controls: [
                      _modelControl(context, provider),
                      _effortControl(context, provider),
                      HeaderMoreControl(onTap: openInApp),
                    ],
                  ),
                ],
              ),
            ),
            BoardHeaderButton(projectId: projectId, chatId: sessionId),
            IconButton(
              tooltip: 'Open in the app window',
              icon: const Icon(Icons.open_in_new),
              onPressed: openInApp,
            ),
            if (header.lastUsage != null)
              ContextMeterIndicator(meter: header.meter, onTap: openInApp),
            ConnectionDot(status: status),
          ],
        ),
      ),
    );
  }

  static Widget _watermark(String? backend, Widget child) => backend == null
      ? child
      : SessionBackendWatermark(backend: backend, compact: true, child: child);

  /// The session's title with its mode flags, or its folder when untitled.
  static String _title(
    Session? session,
    SessionHeader header,
    String? backend,
  ) {
    final title = session?.title ?? '';
    final flags = [
      if (backend == 'codex' && header.codexFastMode) 'FAST',
      if (header.permissionMode == 'plan') backend == 'codex' ? 'READ' : 'PLAN',
    ];
    final suffix = flags.isEmpty ? '' : ' [${flags.join('·')}]';
    if (title.isNotEmpty && title != 'Untitled') return title + suffix;
    final folder = (session?.cwd ?? '')
        .split(RegExp(r'[\\/]'))
        .lastWhere((part) => part.isNotEmpty, orElse: () => '');
    return (folder.isEmpty ? 'Chat' : folder) + suffix;
  }

  Widget _modelControl(BuildContext context, ChatProvider provider) {
    final model = chat.header.model ?? '';
    final models = provider.sideModels(chat);
    final name = model.isEmpty ? 'Model' : modelDisplayName(models, model);
    final control = HeaderControl(
      name,
      dropdown: models.isNotEmpty,
      maxWidth: 200,
    );
    if (models.isEmpty || !provider.sideSettingsSupported(chat)) {
      return control;
    }
    return PopupMenuButton<String>(
      tooltip: 'Model: $name',
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      onSelected: (value) => provider.setSideModel(chat, value),
      itemBuilder: (context) => modelMenuItems(context, models, model),
      child: control,
    );
  }

  Widget _effortControl(BuildContext context, ChatProvider provider) {
    final header = chat.header;
    final claude = (header.backend ?? 'claude') == 'claude';
    final thinkingOff = claude && header.thinkingOff;
    final label = thinkingOff ? thinkingOffLabel : effortLabel(header.effort);
    final editable = provider.sideSettingsSupported(chat);
    final control = HeaderControl(
      label,
      color: effortColor(context, header.effort, off: thinkingOff),
      dropdown: editable,
    );
    if (!editable) return control;
    return PopupMenuButton<String>(
      tooltip: claude ? 'Effort: $label' : 'Reasoning effort: $label',
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      onSelected: (value) => value == thinkingOffValue
          ? provider.setSideThinkingOff(chat, true)
          : provider.setSideEffort(chat, value),
      itemBuilder: (context) => effortMenuItems(
        context,
        options: provider.sideEffortLevels(chat),
        effort: header.effort,
        claude: claude,
        thinkingOff: thinkingOff,
      ),
      child: control,
    );
  }
}

/// Shows [sessionId] in the app window, opening it there first when the
/// app window has another chat open.
void openSessionInAppWindow(
  ChatProvider provider,
  String serverId,
  String sessionId,
) {
  if (provider.activeSessionId != sessionId ||
      provider.activeSessionServerId != serverId) {
    provider.resumeSession(sessionId, serverId: serverId);
  }
  unawaited(openChatInAppWindow());
}

/// Opens [session] in its own XR chat window. Tells the user when the
/// window limit is reached.
Future<void> openXrChatWindow(BuildContext context, Session session) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final opened = await XrController.shared.openChat(
    serverId: session.serverId,
    sessionId: session.id,
    title: session.title.isEmpty ? 'Chat' : session.title,
  );
  if (opened) return;
  messenger?.showSnackBar(
    const SnackBar(
      content: Text(
        'Up to ${XrController.maxChatWindows} chat windows. Close one first.',
      ),
    ),
  );
}
