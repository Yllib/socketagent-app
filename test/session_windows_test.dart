import 'package:app/models/message.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

import 'multi_client_prompt_test.dart' show withSession;

/// A second chat opened in its own window keeps its own transcript, run
/// status and settings, and its requests name its session.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // A heartbeat listing running sessions updates their notifications.
  FlutterLocalNotificationsPlatform.instance =
      AndroidFlutterLocalNotificationsPlugin();
  final notifications = const MethodChannel(
    'dexterous.com/flutter/local_notifications',
  );
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          notifications,
          (call) async => call.method == 'initialize' ? true : null,
        );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notifications, null);
  });

  Map<String, dynamic> text(String sessionId, String entryId, String body) => {
    'type': 'text',
    'sessionId': sessionId,
    'content': body,
    'streamId': 'stream-$entryId',
    'entryId': entryId,
    'sessionSeq': 2,
    'revision': 1,
    'snapshot': true,
    'finalSnapshot': true,
    'deliveryId': 'delivery-$entryId',
    'messagePhase': 'final_answer',
  };

  test('an old server is known to lack window chats once it has said what '
      'it supports', () async {
    await withSession((provider, send) async {
      const server = 'multi-client-server';
      // Before the computer answers, nothing says it is out of date.
      expect(provider.serverCapabilitiesKnown(server), isFalse);
      expect(provider.sessionWindowsSupported(server), isFalse);
      await send({
        'type': 'server_capabilities',
        'backends': ['claude'],
      });
      expect(provider.serverCapabilitiesKnown(server), isTrue);
      expect(provider.sessionWindowsSupported(server), isFalse);
    });
  });

  test('a window chat gets its own events and names its session', () async {
    final sent = <Map<String, dynamic>>[];
    await withSession((provider, send) async {
      await send({
        'type': 'server_capabilities',
        'backends': ['claude'],
        'multiSession': {'version': 1},
      });
      expect(provider.sessionWindowsSupported('multi-client-server'), isTrue);

      final window = provider.openSessionWindow(
        'multi-client-server',
        'other-session',
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));
      final resume = sent.lastWhere((m) => m['type'] == 'resume_session');
      expect(resume['sessionId'], 'other-session');
      // Opening a window leaves the open chat where it was.
      expect(provider.activeSessionId, 'shared-session');
      expect(
        provider.inSession(window, () => provider.activeSessionId),
        'other-session',
      );

      List<String> texts([Object? state]) =>
          (state == null
                  ? provider.messages
                  : provider.inSession(window, () => provider.messages))
              .where((m) => m.sender == MessageSender.assistant)
              .map((m) => m.textContent)
              .toList();

      await send(text('other-session', 'w1', 'from the window session'));
      await send(text('shared-session', 'p1', 'from the open session'));
      expect(texts(window), ['from the window session']);
      expect(texts(), ['from the open session']);

      await send({
        'type': 'status_sync',
        'sessionId': null,
        'runningSessions': ['other-session'],
      });
      expect(provider.inSession(window, () => provider.isProcessing), isTrue);
      expect(provider.isProcessing, isFalse);

      // Commands run in the window act on its session, across awaits.
      await provider.inSession(window, () async {
        await Future<void>.delayed(Duration.zero);
        provider.setEffort('low');
      });
      provider.setEffort('max');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      final efforts = sent.where((m) => m['type'] == 'set_effort').toList();
      expect(efforts.map((m) => [m['sessionId'], m['effort']]), [
        ['other-session', 'low'],
        ['shared-session', 'max'],
      ]);
      expect(provider.inSession(window, () => provider.effort), 'low');
      expect(provider.effort, 'max');

      provider.closeSessionWindow(window);
      await send(text('other-session', 'w2', 'after closing'));
      expect(texts(window), ['from the window session']);
      expect(texts(), ['from the open session']);
    }, onClientMessage: sent.add);
  });
  test('listeners read the open chat while a window chat loads', () async {
    await withSession((provider, send) async {
      await send({
        'type': 'server_capabilities',
        'backends': ['claude'],
        'multiSession': {'version': 1},
      });
      // The desktop tab strip follows the open chat this way. When a
      // window's load notified from inside the window's scope, the strip
      // read the window's session as the open chat and swapped them in a
      // loop.
      final seen = <String?>{};
      void listener() => seen.add(provider.activeSessionId);
      provider.addListener(listener);
      final window = provider.openSessionWindow(
        'multi-client-server',
        'other-session',
      );
      await send(text('other-session', 'w1', 'from the window session'));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      provider.removeListener(listener);
      expect(seen, {'shared-session'});
      provider.closeSessionWindow(window);
    });
  });
}
