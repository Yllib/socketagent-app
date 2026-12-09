import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/app_palette.dart';
import '../models/message.dart';
import '../services/chat_provider.dart';
import '../services/session_chat.dart';
import '../services/xr_workspace.dart';
import 'chat_view.dart';
import 'xr_host.dart';

/// An XR chat window: one session's conversation with a composer, beside
/// the app window's own chat. It shows each message once the computer saves
/// it, answers questions, sends prompts and stops runs. Everything else
/// (attachments, approvals, settings) is in the app window, one tap away.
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

  void _openInAppWindow() {
    final provider = _provider;
    if (provider.activeSessionId != widget.sessionId ||
        provider.activeSessionServerId != widget.serverId) {
      provider.resumeSession(widget.sessionId, serverId: widget.serverId);
    }
    unawaited(openChatInAppWindow());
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
        return Column(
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
                  style: TextStyle(color: context.palette.danger, fontSize: 13),
                ),
              ),
            _composer(context, running),
          ],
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
          IconButton(
            tooltip: 'Open in the app window',
            constraints: BoxConstraints.tight(Size.square(button)),
            padding: EdgeInsets.zero,
            iconSize: icon,
            color: Colors.white70,
            icon: const Icon(Icons.open_in_new),
            onPressed: _openInAppWindow,
          ),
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
