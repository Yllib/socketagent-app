import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/message.dart';
import '../screens/boards/board_view.dart';
import '../screens/home_screen.dart';
import '../services/chat_provider.dart';
import '../services/xr_workspace.dart';
import 'session_window.dart';

/// The app's root navigator.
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
        final zoomedApp = XrZoom(zoom: xr.zoomOf(null), child: app);
        final main = xr.mainSize;
        if (main == null) {
          return Stack(children: [Positioned.fill(child: zoomedApp)]);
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
                child: zoomedApp,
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
                  child: RepaintBoundary(
                    child: XrWindowScope(
                      window: window,
                      child: XrZoom(
                        zoom: window.zoom,
                        child: _XrWindowFrame(window: window),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Draws [child] [zoom] times its normal size: it lays the child out in the
/// space divided by [zoom] and scales the result up to fill the space, so
/// text, icons and spacing grow together and less fits. The tree is the same
/// at every zoom, so changing it keeps the child's state.
class XrZoom extends StatelessWidget {
  const XrZoom({super.key, required this.zoom, required this.child});

  final double zoom;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest / zoom;
        return FittedBox(
          fit: BoxFit.fill,
          alignment: Alignment.topLeft,
          child: SizedBox.fromSize(
            size: size,
            child: MediaQuery(
              data: media.copyWith(
                size: size,
                padding: media.padding / zoom,
                viewPadding: media.viewPadding / zoom,
                viewInsets: media.viewInsets / zoom,
              ),
              child: child,
            ),
          ),
        );
      },
    );
  }
}

/// Tells the widgets inside an extra window which window they are in.
class XrWindowScope extends InheritedWidget {
  const XrWindowScope({super.key, required this.window, required super.child});

  final XrWindow window;

  /// The window [context] is in, or null in the app window.
  static XrWindow? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<XrWindowScope>()?.window;

  @override
  bool updateShouldNotify(XrWindowScope oldWidget) =>
      oldWidget.window != window;
}

/// Zoom for the window it sits in: a menu with Larger, Smaller and the
/// current size. Shows only on Android XR.
class XrZoomButton extends StatelessWidget {
  const XrZoomButton({super.key});

  @override
  Widget build(BuildContext context) {
    final xr = XrController.shared;
    if (!xr.available) return const SizedBox.shrink();
    final window = XrWindowScope.maybeOf(context);
    return ListenableBuilder(
      listenable: xr,
      builder: (context, _) {
        final zoom = xr.zoomOf(window);
        final percent = '${(zoom * 100).round()}%';
        return MenuAnchor(
          menuChildren: [
            MenuItemButton(
              closeOnActivate: false,
              leadingIcon: const Icon(Icons.add),
              onPressed: zoom < xrMaxZoom ? () => xr.stepZoom(window, 1) : null,
              child: const Text('Larger'),
            ),
            MenuItemButton(
              closeOnActivate: false,
              leadingIcon: const Icon(Icons.remove),
              onPressed: zoom > xrMinZoom
                  ? () => xr.stepZoom(window, -1)
                  : null,
              child: const Text('Smaller'),
            ),
            MenuItemButton(
              onPressed: zoom == 1 ? null : () => xr.stepZoom(window, 0),
              child: Text('$percent · reset'),
            ),
          ],
          builder: (context, menu, _) => IconButton(
            key: const Key('xr-zoom'),
            tooltip: 'Zoom $percent',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.format_size),
            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          ),
        );
      },
    );
  }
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
      XrWindowKind.newChat => const HomeScreen(),
      XrWindowKind.board when projectId != null => BoardScreen(
        projectId: projectId,
        chatId: context.read<ChatProvider>().activeSessionId,
      ),
      XrWindowKind.board => const Center(child: Text('No board for this chat')),
      XrWindowKind.chat => _XrChatWindow(
        serverId: window.serverId!,
        sessionId: window.sessionId!,
      ),
    };
    return Material(
      color: Colors.black,
      child: Column(
        children: [
          // A chat draws its own header.
          if (window.kind == XrWindowKind.board)
            _XrWindowHeader(title: window.windowTitle),
          Expanded(
            child: Navigator(
              key: ValueKey('${window.id}:$projectId'),
              onGenerateRoute: (_) =>
                  MaterialPageRoute<void>(builder: (_) => page),
            ),
          ),
        ],
      ),
    );
  }
}

/// A chat window's content: the chat screen when the computer can run chats
/// side by side, and a line asking for an update when its server is too old.
class _XrChatWindow extends StatelessWidget {
  const _XrChatWindow({required this.serverId, required this.sessionId});

  final String serverId;
  final String sessionId;

  @override
  Widget build(BuildContext context) {
    final (supported, known, name) = context.select(
      (ChatProvider provider) => (
        provider.sessionWindowsSupported(serverId),
        provider.serverCapabilitiesKnown(serverId),
        provider.serverConfigs
            .where((config) => config.id == serverId)
            .firstOrNull
            ?.name,
      ),
    );
    if (supported) {
      return SessionWindow(serverId: serverId, sessionId: sessionId);
    }
    final computer = name == null || name.isEmpty ? 'this computer' : name;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          // Nothing is known about a computer until it connects.
          known
              ? 'Update $computer to use SocketAgent in XR.'
              : 'Connecting to $computer',
          key: const Key('xr-chat-unavailable'),
          textAlign: TextAlign.center,
          style: TextStyle(
            color: known ? Colors.white : Colors.white70,
            fontSize: 15,
          ),
        ),
      ),
    );
  }
}

/// Opens [session] in its own XR chat window. Tells the user when the
/// window limit is reached.
Future<void> openXrChatWindow(BuildContext context, Session session) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final opened = await openXrSessionWindow(
    context.read<ChatProvider>(),
    session,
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

/// An extra window's title bar, for windows other than chats.
class _XrWindowHeader extends StatelessWidget {
  const _XrWindowHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Container(
    height: 44,
    padding: const EdgeInsets.only(left: 14, right: 4),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: Colors.white12)),
    ),
    child: Row(
      children: [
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
        const XrZoomButton(),
      ],
    ),
  );
}

/// The minimized app: up to [XrController.stripRows] sessions with what
/// each is doing, running ones first, under a header that restores the app.
/// Tapping a session restores the app and opens the session's window.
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
      onTap: () => openXrSessionWindow(provider, session),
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

/// Opens [session] in a window of its own, or brings its window to the
/// front. When it is the app's open chat and the new chat window shows it,
/// that window comes forward instead, so a session never has two windows.
/// False when [XrController.maxChatWindows] chats are already open.
Future<bool> openXrSessionWindow(ChatProvider provider, Session session) {
  final xr = XrController.shared;
  if (session.id == provider.activeSessionId &&
      session.serverId ==
          (provider.activeSessionServerId ?? session.serverId) &&
      xr.isOpen(XrWindowKind.newChat)) {
    return xr.open(XrWindowKind.newChat).then((_) => true);
  }
  return xr.openChat(
    serverId: session.serverId,
    sessionId: session.id,
    title: session.title.isEmpty ? 'Chat' : session.title,
  );
}

/// Shows the app's open chat on Android XR, where the app window never
/// shows a chat: in the new chat window when it is open or the chat has no
/// session ID yet, else in its session's window.
Future<void> openOpenChatInXr(ChatProvider provider) async {
  final xr = XrController.shared;
  final id = provider.activeSessionId;
  final serverId = provider.activeSessionServerId;
  final session = id == null || id.isEmpty
      ? null
      : provider.sessions
            .where(
              (s) => s.id == id && (serverId == null || s.serverId == serverId),
            )
            .firstOrNull;
  if (session == null || xr.isOpen(XrWindowKind.newChat)) {
    return xr.open(XrWindowKind.newChat);
  }
  await openXrSessionWindow(provider, session);
}

/// The XR menu in the session list header: minimize to the status strip
/// or close every window. Shows only on Android XR.
class XrMenuButton extends StatelessWidget {
  const XrMenuButton({super.key});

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
            if (xr.workspaceOpen)
              const PopupMenuItem(value: 'close', child: Text('Close windows')),
          ],
        );
      },
    );
  }
}
