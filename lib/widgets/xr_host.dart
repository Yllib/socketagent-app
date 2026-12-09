import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/message.dart';
import '../screens/boards/board_view.dart';
import '../screens/home_screen.dart';
import '../screens/sessions_screen.dart';
import '../services/chat_provider.dart';
import '../services/xr_workspace.dart';
import 'xr_side_chat.dart';

/// The app's root navigator, so XR windows outside it can open a chat in
/// the app window.
final appNavigatorKey = GlobalKey<NavigatorState>();

final _appKey = GlobalKey(debugLabel: 'xr-app');

/// Wraps the app in MaterialApp.builder. On Android XR it swaps the app for
/// the status strip while minimized, and lays out the extra windows on the
/// shared canvas ([xrCanvasLayout]). Everywhere else it is just [child].
/// The app keeps one GlobalKey in every mode so its state survives.
class XrHost extends StatelessWidget {
  const XrHost({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final xr = XrController.shared;
    return ListenableBuilder(
      listenable: xr,
      builder: (context, _) {
        final app = KeyedSubtree(key: _appKey, child: child);
        if (!xr.available) return app;
        final media = MediaQuery.of(context);
        if (xr.minimized) {
          return Stack(
            children: [
              Offstage(child: app),
              const Positioned.fill(child: XrStatusStrip()),
            ],
          );
        }
        final main = xr.mainSize;
        if (main == null) {
          return Stack(children: [Positioned.fill(child: app)]);
        }
        final layout = xr.canvasLayout();
        return Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              width: main.width,
              height: main.height,
              child: MediaQuery(
                data: media.copyWith(size: main),
                child: app,
              ),
            ),
            for (final window in xr.windows)
              Positioned.fromRect(
                key: ValueKey(window.id),
                rect: layout.rects[window.id]!,
                child: MediaQuery(
                  data: media.copyWith(
                    size: window.size,
                    padding: EdgeInsets.zero,
                    viewPadding: EdgeInsets.zero,
                    viewInsets: EdgeInsets.zero,
                  ),
                  // Its own layer, so a busy window does not repaint the rest.
                  child: RepaintBoundary(child: _XrWindowFrame(window: window)),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Marks a subtree as inside an extra XR window. Opening a session from
/// it opens a chat window of its own, and anything else that opens a chat
/// goes to the app window ([openConversation] checks it).
class XrWindowScope extends InheritedWidget {
  const XrWindowScope({super.key, required super.child});

  static bool contains(BuildContext context) =>
      context.getInheritedWidgetOfExactType<XrWindowScope>() != null;

  @override
  bool updateShouldNotify(XrWindowScope oldWidget) => false;
}

/// An extra window's content, in its own navigator so pages and dialogs it
/// opens stay inside it. The system's window frame carries the title and
/// close button.
class _XrWindowFrame extends StatelessWidget {
  const _XrWindowFrame({required this.window});

  final XrWindow window;

  @override
  Widget build(BuildContext context) {
    final projectId = window.projectId;
    final Widget page = switch (window.kind) {
      // The regular session list, in the desktop sidebar's form.
      XrWindowKind.status => const SessionsTab(sidebar: true),
      XrWindowKind.board when projectId != null => BoardScreen(
        projectId: projectId,
        chatId: context.read<ChatProvider>().activeSessionId,
      ),
      XrWindowKind.board => const Center(child: Text('No board for this chat')),
      XrWindowKind.chat => XrSideChat(
        serverId: window.serverId!,
        sessionId: window.sessionId!,
      ),
    };
    return XrWindowScope(
      child: Material(
        color: Colors.black,
        child: Column(
          children: [
            _XrWindowHeader(window: window),
            Expanded(
              child: Navigator(
                key: ValueKey('${window.id}:$projectId'),
                onGenerateRoute: (_) =>
                    MaterialPageRoute<void>(builder: (_) => page),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// An extra window's title bar. A chat's shows its session's current title
/// and whether it is working, and opens the chat in the app window.
class _XrWindowHeader extends StatelessWidget {
  const _XrWindowHeader({required this.window});

  final XrWindow window;

  @override
  Widget build(BuildContext context) {
    final serverId = window.serverId;
    final sessionId = window.sessionId;
    final session = sessionId == null
        ? null
        : context.select<ChatProvider, Session?>(
            (p) => p.sessions
                .where((s) => s.id == sessionId && s.serverId == serverId)
                .firstOrNull,
          );
    final title = session != null && session.title.isNotEmpty
        ? session.title
        : window.windowTitle;
    final scale = XrController.shared.available ? 1.4 : 1.0;
    return Container(
      height: 44,
      padding: const EdgeInsets.only(left: 14, right: 4),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.white12)),
      ),
      child: Row(
        children: [
          if (session != null) ...[
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: session.running
                    ? Theme.of(context).colorScheme.primary
                    : Colors.white24,
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (serverId != null && sessionId != null)
            IconButton(
              tooltip: 'Open in the app window',
              constraints: BoxConstraints.tight(Size.square(40 * scale)),
              padding: EdgeInsets.zero,
              iconSize: 20 * scale,
              color: Colors.white70,
              icon: const Icon(Icons.open_in_new),
              onPressed: () => openSessionInAppWindow(
                context.read<ChatProvider>(),
                serverId,
                sessionId,
              ),
            ),
        ],
      ),
    );
  }
}

/// The minimized app: up to [XrController.stripRows] sessions with what
/// each is doing, running ones first, under a header that restores the app.
/// Tapping a session restores the app on it.
class XrStatusStrip extends StatefulWidget {
  const XrStatusStrip({super.key});

  @override
  State<XrStatusStrip> createState() => _XrStatusStripState();
}

class _XrStatusStripState extends State<XrStatusStrip> {
  // Refreshes the "Working 12m" times. A timer, not an animation.
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ChatProvider>();
    final sessions = xrSessionOrder(provider.sessions);
    final shown = sessions.take(XrController.stripRows).toList();
    final working = sessions.where((s) => s.running).length;
    final now = DateTime.now();
    return Material(
      color: Colors.black,
      child: Column(
        children: [
          InkWell(
            key: const Key('xr-restore'),
            onTap: XrController.shared.restore,
            child: SizedBox(
              height: XrController.stripHeader,
              child: Row(
                children: [
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      working == 0 ? 'Nothing running' : '$working working',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const Icon(Icons.open_in_full, size: 16, color: Colors.white),
                  const SizedBox(width: 14),
                ],
              ),
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: EdgeInsets.zero,
              itemCount: shown.length,
              itemExtent: XrController.stripRowHeight,
              itemBuilder: (context, i) =>
                  _row(context, provider, shown[i], now),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    ChatProvider provider,
    Session session,
    DateTime now,
  ) {
    final accent = Theme.of(context).colorScheme.primary;
    final active =
        session.id == provider.activeSessionId &&
        session.serverId ==
            (provider.activeSessionServerId ?? session.serverId);
    return InkWell(
      key: Key('xr-session-${session.id}'),
      onTap: () => openXrSession(provider, session),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: session.running ? accent : Colors.white24,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    session.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  Text(
                    xrSessionLine(session, now),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Running sessions first, then the most recently active.
List<Session> xrSessionOrder(List<Session> sessions) {
  final sorted = sessions.toList()
    ..sort((a, b) {
      if (a.running != b.running) return a.running ? -1 : 1;
      return b.lastActive.compareTo(a.lastActive);
    });
  return sorted;
}

/// "Working 12m" for a running session, else its last message.
String xrSessionLine(Session session, DateTime now) {
  if (!session.running) return session.messagePreview;
  final started = DateTime.tryParse(session.activeStartedAt ?? '');
  if (started == null) return 'Working';
  final minutes = now.difference(started).inMinutes;
  if (minutes < 1) return 'Working';
  if (minutes < 60) return 'Working ${minutes}m';
  return 'Working ${minutes ~/ 60}h ${minutes % 60}m';
}

/// Opens [session] in the app window, restoring the app when minimized.
Future<void> openXrSession(ChatProvider provider, Session session) async {
  final sameServer =
      provider.activeSessionServerId == null ||
      provider.activeSessionServerId == session.serverId;
  if (session.id != provider.activeSessionId || !sameServer) {
    provider.resumeSession(session.id, serverId: session.serverId);
  }
  await openChatInAppWindow();
}

/// Shows the active chat in the app window, from anywhere: the status strip
/// or an extra window.
Future<void> openChatInAppWindow({bool autoStartVoice = false}) async {
  await XrController.shared.restore();
  final navigator = appNavigatorKey.currentState;
  if (navigator == null) return;
  navigator.popUntil((route) => route.isFirst);
  unawaited(
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => HomeScreen(autoStartVoice: autoStartVoice),
      ),
    ),
  );
}

/// The chat header's XR menu: minimize to the status strip, open the
/// sessions or board window, bring back the saved layout, close windows.
/// Shows only on Android XR.
class XrMenuButton extends StatelessWidget {
  const XrMenuButton({super.key, required this.projectId});

  /// The active chat's project, for the board window.
  final String? projectId;

  @override
  Widget build(BuildContext context) {
    final xr = XrController.shared;
    return ListenableBuilder(
      listenable: xr,
      builder: (context, _) {
        if (!xr.available) return const SizedBox.shrink();
        return PopupMenuButton<String>(
          key: const Key('xr-menu'),
          tooltip: 'Glasses',
          position: PopupMenuPosition.under,
          icon: const Icon(Icons.view_in_ar_outlined),
          onSelected: (value) {
            final provider = context.read<ChatProvider>();
            switch (value) {
              case 'minimize':
                unawaited(xr.minimize(provider.sessions.length));
              case 'status':
                unawaited(xr.open(XrWindowKind.status));
              case 'board':
                unawaited(xr.open(XrWindowKind.board, projectId: projectId));
              case 'recall':
                unawaited(xr.recall());
              case 'close':
                unawaited(xr.closeAll());
            }
          },
          itemBuilder: (context) => [
            if (!xr.workspaceOpen)
              const PopupMenuItem(
                value: 'minimize',
                child: Text('Minimize to status'),
              ),
            const PopupMenuItem(
              value: 'status',
              child: Text('Sessions window'),
            ),
            if (projectId != null)
              const PopupMenuItem(value: 'board', child: Text('Board window')),
            if (xr.canRecall)
              const PopupMenuItem(value: 'recall', child: Text('Saved layout')),
            if (xr.workspaceOpen)
              const PopupMenuItem(value: 'close', child: Text('Close windows')),
          ],
        );
      },
    );
  }
}
