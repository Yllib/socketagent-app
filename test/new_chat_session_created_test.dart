import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

import 'multi_client_prompt_test.dart' show withSession;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterLocalNotificationsPlatform.instance =
      AndroidFlutterLocalNotificationsPlugin();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('dexterous.com/flutter/local_notifications'),
        (call) async => call.method == 'initialize' ? true : null,
      );

  test('another chat starting a turn does not take over a new chat', () async {
    await withSession((provider, send) async {
      provider.createNewSession(serverId: 'multi-client-server');
      expect(provider.activeSessionId, isNull);

      // The chat this connection opened earlier starts a turn on its own,
      // for example from another agent's message, and announces itself.
      await send({
        'type': 'session_created',
        'cwd': '/home/dev/other',
        'backend': 'claude',
      });
      expect(provider.activeSessionId, isNull);

      await provider.sendPrompt('first message');
      await send({
        'type': 'session_created',
        'sessionId': 'new-chat',
        'cwd': '/home/dev/new',
        'backend': 'claude',
      });
      expect(provider.activeSessionId, 'new-chat');
    });
  });
}
