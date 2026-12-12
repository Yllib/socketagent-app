import 'dart:ui';

import 'package:app/models/message.dart';
import 'package:app/services/xr_workspace.dart';
import 'package:app/widgets/xr_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Session _session(
  String id, {
  required DateTime lastActive,
  bool running = false,
  String? startedAt,
}) => Session(
  id: id,
  title: id,
  cwd: '/',
  createdAt: lastActive,
  lastActive: lastActive,
  messagePreview: 'preview $id',
  running: running,
  activeStartedAt: startedAt,
);

void main() {
  test('windows sit in a row to the right of the app window', () {
    final layout = xrCanvasLayout(const Size(800, 600), [
      XrWindow(kind: XrWindowKind.newChat, size: const Size(380, 640)),
      XrWindow(kind: XrWindowKind.board, size: const Size(700, 500)),
    ]);
    expect(layout.rects['newChat'], const Rect.fromLTWH(800, 0, 380, 640));
    expect(layout.rects['board'], const Rect.fromLTWH(1180, 0, 700, 500));
    expect(layout.canvas, const Size(1880, 640));
  });

  test('windows wrap to a new row past the widest canvas', () {
    XrWindow chat(String id) => XrWindow(
      kind: XrWindowKind.chat,
      size: const Size(500, 700),
      serverId: 's',
      sessionId: id,
    );
    final layout = xrCanvasLayout(const Size(800, 600), [
      chat('a'),
      chat('b'),
      chat('c'),
    ], maxWidth: 1900);
    expect(layout.rects['chat-a'], const Rect.fromLTWH(800, 0, 500, 700));
    expect(layout.rects['chat-b'], const Rect.fromLTWH(1300, 0, 500, 700));
    expect(layout.rects['chat-c'], const Rect.fromLTWH(0, 700, 500, 700));
    expect(layout.canvas, const Size(1800, 1400));
  });

  test('a saved window keeps its size and board', () {
    final window = XrWindow(
      kind: XrWindowKind.board,
      size: const Size(700, 500),
      projectId: 'p1',
      zoom: 1.4,
    );
    final back = XrWindow.fromJson(window.toJson())!;
    expect(back.kind, XrWindowKind.board);
    expect(back.size, const Size(700, 500));
    expect(back.projectId, 'p1');
    expect(back.zoom, 1.4);
    expect(XrWindow.fromJson({'kind': 'gone', 'width': 1, 'height': 1}), null);
  });

  test('zoom stays in range and rounds to a tenth', () {
    expect(xrClampZoom(1.23), 1.2);
    expect(xrClampZoom(9), xrMaxZoom);
    expect(xrClampZoom(0.1), xrMinZoom);
  });

  testWidgets('a zoomed window lays out smaller and draws it larger', (
    tester,
  ) async {
    Size? laidOut;
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 400,
            height: 600,
            child: XrZoom(
              zoom: 2,
              child: Builder(
                builder: (context) {
                  laidOut = MediaQuery.sizeOf(context);
                  return Align(
                    alignment: Alignment.topLeft,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => taps++,
                      child: const SizedBox(
                        key: Key('box'),
                        width: 50,
                        height: 50,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    expect(laidOut, const Size(200, 300));
    expect(
      tester.getBottomRight(find.byKey(const Key('box'))),
      const Offset(100, 100),
    );
    await tester.tapAt(const Offset(90, 90));
    await tester.pump();
    expect(taps, 1);
  });

  test('the strip grows with sessions up to its row limit', () {
    expect(xrStripSize(0).height, XrController.stripHeader + 44);
    expect(xrStripSize(3).height, XrController.stripHeader + 3 * 44);
    expect(xrStripSize(40).height, XrController.stripHeader + 6 * 44);
  });

  test('running sessions list first, then the most recent', () {
    final now = DateTime(2026, 12, 8, 12);
    final order = xrSessionOrder([
      _session('old', lastActive: now.subtract(const Duration(hours: 2))),
      _session('new', lastActive: now),
      _session(
        'running',
        lastActive: now.subtract(const Duration(days: 1)),
        running: true,
      ),
    ]);
    expect(order.map((s) => s.id), ['running', 'new', 'old']);
  });

  test('a running session shows how long it has worked', () {
    final now = DateTime.utc(2026, 12, 8, 12);
    String line(Duration ago) => xrSessionLine(
      _session(
        'a',
        lastActive: now,
        running: true,
        startedAt: now.subtract(ago).toIso8601String(),
      ),
      now,
    );
    expect(line(const Duration(seconds: 20)), 'Working');
    expect(line(const Duration(minutes: 12)), 'Working 12m');
    expect(line(const Duration(minutes: 75)), 'Working 1h 15m');
    expect(xrSessionLine(_session('b', lastActive: now), now), 'preview b');
  });
}
