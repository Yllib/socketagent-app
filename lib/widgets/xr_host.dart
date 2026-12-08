import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/message.dart';
import '../screens/boards/board_view.dart';
import '../screens/home_screen.dart';
import '../services/chat_provider.dart';
import '../services/xr_workspace.dart';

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
              const Positioned.fill(child: XrSessionList(strip: true)),
            ],
          );
        }
        final main = xr.mainSize;
        if (main == null) {
          return Stack(children: [Positioned.fill(child: app)]);
        }
        final layout = xrCanvasLayout(main, xr.windows);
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
                  child: _XrWindowFrame(window: window),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// An extra window: a title row with close, then its content in its own
/// navigator so pages it opens stay inside it.
class _XrWindowFrame extends StatelessWidget {
  const _XrWindowFrame({required this.window});

  final XrWindow window;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: Colors.black,
      child: Column(
        children: [
          SizedBox(
            height: 36,
            child: Row(
              children: [
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    window.kind.title,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: Colors.white,
                    ),
                  ),
                ),
                InkWell(
                  key: Key('xr-close-${window.id}'),
                  onTap: () => XrController.shared.close(window.kind),
                  child: const SizedBox(
                    width: 44,
                    height: 36,
                    child: Icon(Icons.close, size: 18, color: Colors.white),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: switch (window.kind) {
              XrWindowKind.status => const XrSessionList(strip: false),
              XrWindowKind.board => _BoardWindow(projectId: window.projectId),
            },
          ),
        ],
      ),
    );
  }
}

class _BoardWindow extends StatelessWidget {
  const _BoardWindow({required this.projectId});

  final String? projectId;

  @override
  Widget build(BuildContext context) {
    final projectId = this.projectId;
    if (projectId == null) {
      return const Center(child: Text('No board for this chat'));
    }
    return Navigator(
      key: ValueKey(projectId),
      onGenerateRoute: (_) => MaterialPageRoute<void>(
        builder: (context) => BoardScreen(
          projectId: projectId,
          chatId: context.read<ChatProvider>().activeSessionId,
        ),
      ),
    );
  }
}

/// Sessions with what each is doing, running ones first. Tapping one opens
/// it in the app window, restoring the app first when it is minimized.
/// [strip] is the minimized form: at most [XrController.stripRows] rows
/// under a header that restores the app.
class XrSessionList extends StatefulWidget {
  const XrSessionList({super.key, required this.strip});

  final bool strip;

  @override
  State<XrSessionList> createState() => _XrSessionListState();
}

class _XrSessionListState extends State<XrSessionList> {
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
    final shown = widget.strip
        ? sessions.take(XrController.stripRows).toList()
        : sessions;
    final working = sessions.where((s) => s.running).length;
    final now = DateTime.now();
    return Material(
      color: Colors.black,
      child: Column(
        children: [
          if (widget.strip)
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
                    const Icon(
                      Icons.open_in_full,
                      size: 16,
                      color: Colors.white,
                    ),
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
  await XrController.shared.restore();
  final sameServer =
      provider.activeSessionServerId == null ||
      provider.activeSessionServerId == session.serverId;
  if (session.id != provider.activeSessionId || !sameServer) {
    provider.resumeSession(session.id, serverId: session.serverId);
  }
  final navigator = appNavigatorKey.currentState;
  if (navigator == null) return;
  navigator.popUntil((route) => route.isFirst);
  unawaited(
    navigator.push(MaterialPageRoute<void>(builder: (_) => const HomeScreen())),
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
