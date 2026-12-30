import 'dart:async';
import 'dart:io';

import 'package:app/models/agent_call.dart';
import 'package:app/models/notification_navigation.dart';
import 'package:app/screens/codex_realtime_screen.dart';
import 'package:app/services/agent_call_controller.dart';
import 'package:app/services/call_window.dart';
import 'package:app/services/chat_provider.dart';
import 'package:app/services/codex_realtime_call.dart';
import 'package:app/services/codex_realtime_service.dart';
import 'package:app/services/notification_service.dart';
import 'package:app/services/push_notification_service.dart';
import 'package:app/widgets/agent_call_overlay.dart';
import 'package:app/widgets/call_startup.dart';
import 'package:app/widgets/full_screen_calls.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeWindow extends CallWindow {
  final log = <String>[];
  @override
  Future<void> holdMicrophone(String agent) async => log.add('hold $agent');
  @override
  Future<void> releaseMicrophone() async => log.add('release');
}

class _FakeCall implements RealtimeCall {
  _FakeCall([this.allowed]);

  /// Waits here for the user to allow the microphone.
  final Future<String>? allowed;
  int offers = 0;
  @override
  final ValueNotifier<RealtimeCallState> state = ValueNotifier(
    RealtimeCallState.negotiating,
  );
  @override
  Future<String> createOffer() async {
    offers++;
    return await allowed ?? 'offer';
  }

  @override
  Future<void> acceptAnswer(String sdp) async =>
      state.value = RealtimeCallState.connected;
  @override
  Future<RealtimeLevels> readLevels() async => (input: 0.0, output: 0.0);
  @override
  Future<void> setMuted(bool muted) async {}
  @override
  Future<void> setSpeakerphone(bool enabled) async {}
  @override
  Future<void> close() async {}
}

class _Fixture {
  _Fixture({this.reachable = true, this.popup = false}) {
    realtime = CodexRealtimeService(
      send: (message) => fail('A call must not go to the open chat'),
      sendTo: _send,
      callFactory: () => call,
    );
    calls = AgentCallController(
      realtime: realtime,
      connect: (_) async => reachable,
      send: _send,
      ring: (call, {required popup}) async {
        log.add(popup ? 'ring ${call.callId}' : 'screen ${call.callId}');
        return this.popup;
      },
      stopRinging: (call) => log.add('quiet ${call.callId}'),
    );
  }

  final bool reachable;

  /// Whether Android shows the ringing call in its pop-up.
  final bool popup;
  final call = _FakeCall();
  final log = <String>[];
  final sent = <Map<String, Object?>>[];
  late final CodexRealtimeService realtime;
  late final AgentCallController calls;

  bool _send(String serverId, Map<String, Object?> message) {
    expect(serverId, 'server-1');
    sent.add(message);
    return true;
  }

  void event(Map<String, Object?> event, {String? requestId}) =>
      realtime.handleServerMessage({
        'type': 'codex_realtime_event',
        'sessionId': 's1',
        'callId': 'call-1',
        'requestId': requestId ?? sent.first['requestId'],
        'event': event,
      });
}

AgentCall _call({String id = 'call-1', bool live = false, int seconds = 40}) =>
    AgentCall(
      serverId: 'server-1',
      callId: id,
      sessionId: 's1',
      agent: 'Release helper',
      project: 'socketagent',
      backend: 'claude',
      reason: 'The build is ready & signed',
      live: live,
      expiresAt: DateTime.now().add(Duration(seconds: seconds)),
    );

final _push = {
  'kind': 'agent_call',
  'title': 'Release helper is calling',
  'body': 'The build is ready',
  'serverId': 'server-1',
  'sessionId': 's1',
  'callId': 'call-1',
  'agent': 'Release helper',
  'project': 'socketagent',
  'backend': 'gemini',
  'urgent': 'false',
  'expiresAt': DateTime.now()
      .add(const Duration(seconds: 40))
      .toUtc()
      .toIso8601String(),
  'eventId': 'agent_call:call-1',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a call survives the notification payload and its action', () {
    final restored = AgentCall.parse(_call().encode())!;
    expect(restored.reason, 'The build is ready & signed');
    expect(restored.source, 'Claude, socketagent');
    expect(restored.expired, isFalse);

    final payload = PushNotificationService.payloadForData(_push)!;
    // MainActivity.kt matches this text to show the call on a locked phone.
    expect(payload, startsWith('agent_call:'));
    final action = parseNotificationAction(
      NotificationService.payloadForResponse(
        NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          actionId: callAnswerActionId,
          payload: payload,
        ),
      )!,
    )!;
    expect(action.actionId, callAnswerActionId);
    expect(AgentCall.parse(action.payload)?.callId, 'call-1');
    expect(AgentCall.parse('session:abc:server-1'), isNull);
  });

  test('ringing leaves the microphone alone; answering opens it', () async {
    final f = _Fixture();
    f.calls.onStatus('server-1', _call());
    f.calls.present(_call());
    expect(f.log, ['ring call-1']);
    expect(f.call.offers, 0);

    await f.calls.answer();
    expect(f.log, ['ring call-1', 'quiet call-1']);
    expect(f.call.offers, 1);
    expect(f.sent.single['type'], 'agent_call_answer');
    expect(f.sent.single['callId'], 'call-1');

    // Another device's events for the same call are not ours.
    f.event({'kind': 'answer', 'sdp': 'x'}, requestId: 'someone-else');
    expect(f.realtime.phase, CodexRealtimePhase.connecting);
    f.event({'kind': 'answer', 'sdp': 'answer'});
    await Future<void>.delayed(Duration.zero);
    expect(f.realtime.phase, CodexRealtimePhase.live);

    f.realtime.sendText('Ship it');
    expect(f.sent.last, {
      'type': 'agent_call_text',
      'callId': 'call-1',
      'text': 'Ship it',
    });
    await f.calls.close();
    expect(f.sent.last, {'type': 'agent_call_hangup', 'callId': 'call-1'});
    expect(f.calls.visible, isFalse);
  });

  test(
    'a call in the pop-up takes the screen only once it is opened',
    () async {
      final f = _Fixture(popup: true);
      f.calls.present(_call());
      await Future<void>.delayed(Duration.zero);
      expect(f.calls.ringing, isNotNull);
      expect(f.calls.onScreen, isFalse);
      // The computer reports the same call again while it rings.
      f.calls.onStatus('server-1', _call());
      expect(f.calls.onScreen, isFalse);
      f.calls.present(_call(), opened: true);
      expect(f.calls.onScreen, isTrue);
      expect(f.log, ['ring call-1', 'screen call-1']);
    },
  );

  test(
    'a call that Android opened the app for goes straight on screen',
    () async {
      final f = _Fixture(popup: true);
      f.calls.present(_call(), opened: true);
      expect(f.calls.onScreen, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(f.calls.onScreen, isTrue);
    },
  );

  test('without a pop-up the call shows in the app', () async {
    final f = _Fixture();
    f.calls.present(_call());
    await Future<void>.delayed(Duration.zero);
    expect(f.calls.onScreen, isTrue);
  });

  test('a declined call does not ring again', () async {
    final f = _Fixture();
    f.calls.present(_call());
    await f.calls.decline();
    expect(f.sent.single, {'type': 'agent_call_decline', 'callId': 'call-1'});
    f.calls.onStatus('server-1', _call());
    expect(f.calls.visible, isFalse);
    expect(f.call.offers, 0);
  });

  test('ringing stops when another device answers or the call ends', () {
    for (final next in [_call(live: true), null]) {
      final f = _Fixture();
      f.calls.onStatus('server-1', _call());
      // Another computer's status says nothing about this call.
      f.calls.onStatus('server-2', null);
      expect(f.calls.ringing, isNotNull);
      f.calls.onStatus('server-1', next);
      expect(f.calls.visible, isFalse);
      expect(f.log.last, 'quiet call-1');
    }
  });

  test('an expired call never rings', () {
    final f = _Fixture();
    f.calls.present(_call(seconds: -1));
    expect(f.calls.visible, isFalse);
    expect(f.log, isEmpty);
  });

  test('answering without a connection keeps the microphone closed', () async {
    final f = _Fixture(reachable: false);
    f.calls.present(_call());
    await f.calls.answer();
    expect(f.calls.error, isNotNull);
    expect(f.call.offers, 0);
  });

  test('a computer that drops the call ends it here', () async {
    final f = _Fixture();
    await f.calls.answer(_call());
    f.event({'kind': 'answer', 'sdp': 'answer'});
    await Future<void>.delayed(Duration.zero);
    f.calls.onStatus('server-1', null);
    await Future<void>.delayed(Duration.zero);
    expect(f.realtime.isLive, isFalse);
    // The screen stays, showing that the call ended.
    expect(f.calls.active, isNotNull);

    // It must not keep the next call from ringing.
    f.calls.onStatus('server-1', _call(id: 'call-2'));
    expect(f.calls.active, isNull);
    expect(f.calls.ringing?.callId, 'call-2');
    expect(f.log.last, 'ring call-2');
  });

  test('a call in progress keeps other calls off the screen', () async {
    final f = _Fixture();
    f.calls.present(_call());
    final answering = f.calls.answer();
    f.calls.present(_call(id: 'call-2'));
    await answering;
    f.calls.present(_call(id: 'call-2'));
    f.event({'kind': 'answer', 'sdp': 'answer'});
    await Future<void>.delayed(Duration.zero);
    f.calls.present(_call(id: 'call-2'));
    expect(f.calls.active?.callId, 'call-1');
    expect(f.calls.ringing, isNull);
  });

  group('notifications', () {
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    late List<MethodCall> log;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterLocalNotificationsPlatform.instance =
          AndroidFlutterLocalNotificationsPlugin();
      log = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            log.add(call);
            if (call.method == 'getNotificationAppLaunchDetails') {
              return {'notificationLaunchedApp': false};
            }
            return true;
          });
    });

    Future<void> receive(Map<String, Object?> data) =>
        PushNotificationService.handleRemoteMessage(
          RemoteMessage(messageId: '${data['eventId']}', data: Map.of(data)),
          foreground: false,
        );
    Iterable<Map<Object?, Object?>> shown() => log
        .where((call) => call.method == 'show')
        .map((call) => call.arguments as Map<Object?, Object?>);

    test('a push rings with Answer and Decline over the lock screen', () async {
      await receive(_push);
      final card = shown().single;
      expect(card['title'], 'Release helper is calling');
      final android = card['platformSpecifics']! as Map<Object?, Object?>;
      expect(android['fullScreenIntent'], isTrue);
      expect(android['channelId'], NotificationService.callChannelId);
      final actions = android['actions']! as List<Object?>;
      expect(actions.map((a) => (a! as Map<Object?, Object?>)['id']), [
        callAnswerActionId,
        callDeclineActionId,
      ]);
    }, skip: Platform.isWindows);

    test('the end of a call takes the card away for good', () async {
      final ended = {
        ..._push,
        'kind': 'agent_call_ended',
        'title': 'Missed call from Release helper',
        'missed': 'true',
        'eventId': 'agent_call_ended:call-1',
      };
      await receive(ended);
      expect(log.where((call) => call.method == 'cancel'), isNotEmpty);
      expect(shown().single['title'], 'Missed call from Release helper');
      // The ring arrives after the call it announces is over.
      await receive(_push);
      expect(shown(), hasLength(1));
    }, skip: Platform.isWindows);
  });

  group('overlay', () {
    late ChatProvider provider;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      for (final name in [
        'com.socketagent.app/desktop_window',
        'flutter_tts',
        'dexterous.com/flutter/local_notifications',
      ]) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(MethodChannel(name), (_) async => null);
      }
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => Directory.systemTemp.path,
          );
    });

    Future<void> pump(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      provider = ChatProvider();
      await tester.pumpWidget(
        ChangeNotifierProvider<ChatProvider>.value(
          value: provider,
          child: MaterialApp(
            builder: (_, child) => AgentCallOverlay(child: child!),
            home: const Scaffold(body: Center(child: Text('Private chat'))),
          ),
        ),
      );
    }

    testWidgets('a phone shows the caller and reason over the app', (
      tester,
    ) async {
      await pump(tester, const Size(400, 800));
      expect(find.text('Private chat').hitTestable(), findsOneWidget);
      provider.agentCalls.present(_call());
      await tester.pump();
      expect(find.text('Release helper'), findsOneWidget);
      expect(find.text('Claude, socketagent'), findsOneWidget);
      expect(find.text('The build is ready & signed'), findsOneWidget);
      expect(find.text('Private chat').hitTestable(), findsNothing);
      await tester.tap(find.byIcon(Icons.call_end));
      await tester.pump();
      expect(find.text('Private chat').hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      provider.dispose();
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('a wide window keeps its work in view', (tester) async {
      await pump(tester, const Size(1200, 800));
      provider.agentCalls.present(_call());
      await tester.pump();
      expect(find.text('Release helper is calling'), findsOneWidget);
      expect(find.text('Private chat').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Decline'));
      await tester.pump();
      expect(find.text('Release helper is calling'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      provider.dispose();
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('a call that cannot connect says so and closes', (
      tester,
    ) async {
      await pump(tester, const Size(400, 800));
      provider.agentCalls.present(_call());
      await tester.pump();
      await tester.tap(find.byIcon(Icons.call));
      // It first waits for the saved computers to load.
      for (var i = 0; i < 50 && provider.agentCalls.connecting; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(find.text('Could not reach the computer'), findsOneWidget);
      expect(find.text('Private chat').hitTestable(), findsNothing);
      await tester.tap(find.text('Close'));
      await tester.pump();
      expect(find.text('Private chat').hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      provider.dispose();
      await tester.pump(const Duration(minutes: 1));
    });
  });

  testWidgets('the keyboard opens above the navigator', (tester) async {
    final service = CodexRealtimeService(
      send: (_) => true,
      callFactory: _FakeCall.new,
    );
    await service.start(sessionId: 's0');
    service.handleServerMessage({
      'type': 'codex_realtime_event',
      'sessionId': 's0',
      'event': {'kind': 'answer', 'sdp': 'x'},
    });
    await tester.pumpWidget(
      MaterialApp(
        home: const Scaffold(body: TextField(autofocus: true)),
        builder: (context, child) => Stack(
          children: [
            ExcludeFocus(child: child!),
            Overlay.wrap(
              child: RealtimeCallView(
                service: service,
                title: 'Release helper',
                onEnd: () {},
                endedActions: const [],
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byIcon(Icons.keyboard_alt_outlined));
    await tester.pump();
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.pumpWidget(const SizedBox());
    await service.stop();
    service.dispose();
  });

  testWidgets('full-screen calls are offered only while Android has them off', (
    tester,
  ) async {
    const channel = MethodChannel('com.socketagent.app/call_notification');
    final messenger = tester.binding.defaultBinaryMessenger;
    var allowed = false;
    var opened = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'openFillScreenSettings') {
        opened++;
        return null;
      }
      return allowed;
    });
    await tester.pumpWidget(
      MaterialApp(
        home: FullScreenCallsOffer(
          builder: (context, open) =>
              TextButton(onPressed: open, child: const Text('Allow')),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Allow'));
    expect(opened, 1);

    // Back from the setting with it on.
    allowed = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('Allow'), findsNothing);
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('the microphone is held once it is open, until the call ends', () async {
    final allowed = Completer<String>();
    final window = _FakeWindow();
    final realtime = CodexRealtimeService(
      send: (_) => true,
      sendTo: (_, _) => true,
      callFactory: () => _FakeCall(allowed.future),
    );
    final calls = AgentCallController(
      realtime: realtime,
      connect: (_) async => true,
      send: (_, _) => true,
      ring: (_, {required popup}) async => popup,
      stopRinging: (_) {},
      window: window,
    );
    final answered = calls.answer(_call());
    await pumpEventQueue();
    expect(realtime.isLive, isTrue);
    expect(window.log, isEmpty, reason: 'Android still asks for permission');
    allowed.complete('offer');
    await answered;
    expect(window.log, ['hold Release helper']);
    await calls.close();
    expect(window.log, ['hold Release helper', 'release']);
    calls.dispose();
    realtime.dispose();
  });

  testWidgets('a call being connected hides the one before it', (tester) async {
    final service = CodexRealtimeService(
      send: (_) => true,
      callFactory: _FakeCall.new,
    );
    await service.start(sessionId: 's0');
    service.handleServerMessage({
      'type': 'codex_realtime_event',
      'sessionId': 's0',
      'event': {
        'kind': 'transcript_done',
        'role': 'user',
        'text': 'Old secret',
      },
    });
    await service.stop();
    Widget view({required bool pending}) => MaterialApp(
      home: RealtimeCallView(
        service: service,
        title: 'Release helper',
        pending: pending,
        onEnd: () {},
        endedActions: const [Text('Close')],
      ),
    );
    await tester.pumpWidget(view(pending: false));
    expect(find.text('Old secret'), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);
    await tester.pumpWidget(view(pending: true));
    expect(find.text('Old secret'), findsNothing);
    expect(find.text('Connecting'), findsOneWidget);
    expect(find.text('End'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    service.dispose();
  });

  test('a tapped notification hands its call over once', () {
    final notifications = NotificationService();
    String action(String id) =>
        'notification_action:$id:${Uri.encodeComponent(_call().encode())}';

    notifications.launchPayload = action(callAnswerActionId);
    final answered = notifications.takeLaunchCall()!;
    expect(answered.call.callId, 'call-1');
    expect(answered.answered, isTrue);
    expect(notifications.takeLaunchPayload(), isNull);

    notifications.launchPayload = _call().encode();
    expect(notifications.takeLaunchCall()!.answered, isFalse);

    // Decline has no screen, and other notifications are not calls.
    for (final other in [action(callDeclineActionId), 'session:s1']) {
      notifications.launchPayload = other;
      expect(notifications.takeLaunchCall(), isNull);
      expect(notifications.takeLaunchPayload(), other);
    }
  });

  testWidgets('a call that opened the app shows before the app has loaded', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final provider = ChatProvider();
    unawaited(provider.agentCalls.answer(_call()));
    await tester.pumpWidget(CallStartup(provider: provider));
    expect(find.text('Release helper'), findsOneWidget);
    expect(find.text('End'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    provider.dispose();
    await tester.pump(const Duration(minutes: 1));
  });
}
