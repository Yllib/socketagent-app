import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../screens/home_screen.dart';
import '../services/chat_provider.dart';
import '../services/session_state.dart';

/// The full chat screen for one session, beside the open chat. It opens a
/// window chat in ChatProvider and gives the screen below a [SessionView],
/// so every read and action in it applies to this session.
///
/// Put it inside its own Navigator so the pages and dialogs it opens stay
/// in its window.
class SessionWindow extends StatefulWidget {
  const SessionWindow({
    super.key,
    required this.serverId,
    required this.sessionId,
  });

  final String serverId;
  final String sessionId;

  @override
  State<SessionWindow> createState() => _SessionWindowState();
}

class _SessionWindowState extends State<SessionWindow> {
  late final ChatProvider _provider;
  late final SessionState _state;
  late final SessionView _view;

  @override
  void initState() {
    super.initState();
    _provider = context.read<ChatProvider>();
    _state = _provider.openSessionWindow(widget.serverId, widget.sessionId);
    _view = SessionView(_provider, _state);
  }

  @override
  void dispose() {
    _provider.closeSessionWindow(_state);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ChangeNotifierProvider<ChatProvider>.value(
        value: _view,
        child: const HomeScreen(),
      );
}
