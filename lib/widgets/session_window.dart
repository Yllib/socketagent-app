import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../screens/home_screen.dart';
import '../services/chat_provider.dart';
import '../services/session_state.dart';
import 'pause_while_hidden.dart';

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
    this.embedded = false,
    this.visible = true,
    this.sidebarVisible = false,
    this.onToggleSidebar,
  });

  final String serverId;
  final String sessionId;

  /// Passed to [HomeScreen]: a desktop tab beside the sidebar.
  final bool embedded;
  final bool visible;
  final bool sidebarVisible;
  final VoidCallback? onToggleSidebar;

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
        // A tab behind another tab would otherwise rebuild its whole chat
        // on every change to any session.
        child: PauseWhileHidden<ChatProvider>(
          child: HomeScreen(
            embedded: widget.embedded,
            visible: widget.visible,
            sidebarVisible: widget.sidebarVisible,
            onToggleSidebar: widget.onToggleSidebar,
          ),
        ),
      );
}
