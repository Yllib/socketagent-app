import 'package:app/services/notification_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('macOS asks for alerts and posts a tappable completion', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    FlutterLocalNotificationsPlatform.instance =
        MacOSFlutterLocalNotificationsPlugin();
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const window = MethodChannel('com.socketagent.app/desktop_window');
    messenger.setMockMethodCallHandler(window, (_) async => null);
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'getNotificationAppLaunchDetails' => {'notificationLaunchedApp': false},
        'getActiveNotifications' => [],
        'checkPermissions' => {'isEnabled': true},
        _ => true,
      };
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(window, null);
      debugDefaultTargetPlatformOverride = null;
    });

    final service = NotificationService();
    await service.initialize();
    final request = calls.singleWhere((c) => c.method == 'requestPermissions');
    expect(request.arguments['alert'], isTrue);
    expect(await service.areNotificationsEnabled(), isTrue);
    const payload = 'session:one:server';
    await service.showSessionCompletion(
      id: 1,
      title: 'Finished',
      body: 'Ready to review',
      payload: payload,
    );
    final shown = calls.singleWhere((c) => c.method == 'show');
    expect(shown.arguments['payload'], payload);
  });
}
