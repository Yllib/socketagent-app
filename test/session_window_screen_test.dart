// A session window renders the full chat screen for its own session while
// the open chat stays on another one.
import 'package:app/services/chat_provider.dart';
import 'package:app/widgets/session_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'support/fake_tasks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterLocalNotificationsPlatform.instance =
      AndroidFlutterLocalNotificationsPlugin();
  setUp(() {
    mockProviderChannels();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dexterous.com/flutter/local_notifications'),
          (call) async => call.method == 'initialize' ? true : null,
        );
  });
  tearDown(unmockProviderChannels);

  Map<String, dynamic> created(String id, String title) => {
    'type': 'session_created',
    'sessionId': id,
    'title': title,
    'cwd': '/home/dev/$id',
    'backend': 'claude',
  };

  testWidgets('the window shows its session, the open chat keeps its own', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final provider = FakeTasksProvider();
    await tester.pumpWidget(
      ChangeNotifierProvider<ChatProvider>(
        create: (_) => provider,
        lazy: false,
        child: const MaterialApp(
          home: SessionWindow(serverId: 'tower', sessionId: 'other'),
        ),
      ),
    );
    // The main chat opens as it does in the app. The fake otherwise only
    // records the call, and a chat with no ID does not take another
    // session's announcement as its own.
    provider.opensResumedSessions = true;
    provider.resumeSession('main', serverId: 'tower');
    provider.opensResumedSessions = false;
    // Lets the resume's transcript cache wait run out.
    await tester.pump(const Duration(seconds: 2));
    await provider.handleServerMessageForTest(
      created('main', 'Main chat'),
      'tower',
    );
    await provider.handleServerMessageForTest(
      created('other', 'Window chat'),
      'tower',
    );
    await provider.handleServerMessageForTest({
      'type': 'text',
      'sessionId': 'other',
      'content': 'Reply in the window',
      'streamId': 'stream-1',
      'entryId': 'entry-1',
      'sessionSeq': 1,
      'revision': 1,
      'snapshot': true,
      'finalSnapshot': true,
      'deliveryId': 'delivery-1',
      'messagePhase': 'final_answer',
    }, 'tower');
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Window chat'), findsOneWidget);
    expect(find.text('Main chat'), findsNothing);
    expect(find.textContaining('Reply in the window'), findsOneWidget);
    expect(provider.activeSessionId, 'main');
    expect(provider.activeSessionTitle, 'Main chat');
    expect(provider.messages, isEmpty);

    // Closing the window drops its chat state.
    await tester.pumpWidget(const SizedBox());
    await provider.handleServerMessageForTest({
      'type': 'text',
      'sessionId': 'other',
      'content': 'After close',
      'streamId': 'stream-2',
      'entryId': 'entry-2',
      'sessionSeq': 2,
      'revision': 1,
      'snapshot': true,
      'finalSnapshot': true,
      'deliveryId': 'delivery-2',
      'messagePhase': 'final_answer',
    }, 'tower');
    expect(provider.messages, isEmpty);
  });
}
