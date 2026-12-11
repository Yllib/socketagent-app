import 'package:app/models/message.dart';
import 'package:app/widgets/chat_view.dart';
import 'package:app/widgets/message_bubble.dart';
import 'package:app/widgets/message_timestamp.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('timestamps show the local time in the device clock format', (
    tester,
  ) async {
    final timestamp = DateTime.utc(2026, 9, 22, 17, 42);
    for (final use24Hours in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(alwaysUse24HourFormat: use24Hours),
            child: Scaffold(body: MessageTimestamp(timestamp: timestamp)),
          ),
        ),
      );
      final context = tester.element(find.byType(MessageTimestamp));
      final localization = MaterialLocalizations.of(context);
      final local = timestamp.toLocal();
      final expected = localization.formatTimeOfDay(
        TimeOfDay.fromDateTime(local),
        alwaysUse24HourFormat: use24Hours,
      );
      expect(find.text(expected), findsOneWidget);
      expect(
        find.textContaining(localization.formatShortDate(local)),
        findsNothing,
      );
    }
  });

  testWidgets('sent messages show how far delivery has got', (tester) async {
    Future<void> show(ChatMessage message) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MessageBubble(message: message)),
      ),
    );
    ChatMessage sent({MessageDelivery? delivery, String? uuid}) => ChatMessage(
      id: 'sent',
      sender: MessageSender.user,
      type: MessageType.text,
      timestamp: DateTime(2026, 10, 6, 19, 0),
      textContent: 'Hello',
      delivery: delivery,
      uuid: uuid,
    );

    await show(sent(delivery: MessageDelivery.queued));
    expect(find.byType(Tooltip), findsNothing);
    await show(sent(delivery: MessageDelivery.received));
    expect(find.byTooltip('Received by the computer'), findsOneWidget);
    await show(sent(delivery: MessageDelivery.failed));
    expect(find.byTooltip('Not delivered'), findsOneWidget);
    // Once the agent has it, an earlier failure no longer matters. The read
    // mark then sits with the time, which shows after a tap.
    await show(sent(delivery: MessageDelivery.failed, uuid: 'saved'));
    expect(find.byType(Tooltip), findsNothing);
    await tester.tap(find.byType(SelectableText));
    await tester.pump();
    expect(find.byTooltip('Read by the agent'), findsOneWidget);
  });

  testWidgets('text timestamps sit outside selectable message content', (
    tester,
  ) async {
    for (final sender in [MessageSender.user, MessageSender.assistant]) {
      final message = ChatMessage(
        id: 'text-${sender.name}',
        sender: sender,
        type: MessageType.text,
        timestamp: DateTime(2026, 9, 22, 13, 42),
        textContent: 'Message body',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MessageBubble(message: message)),
        ),
      );
      expect(find.byType(MessageTimestamp), findsNothing);
      // A tap on the words, which the selection would otherwise take.
      await tester.tap(find.text('Message body', findRichText: true));
      await tester.pump();
      expect(find.byType(MessageTimestamp), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byType(MessageTimestamp),
          matching: find.byType(SelectionArea),
        ),
        findsNothing,
      );
      expect(
        find.ancestor(
          of: find.byType(MessageTimestamp),
          matching: find.byType(SelectableText),
        ),
        findsNothing,
      );
    }
  });

  testWidgets('a tap shows and hides the time on just that card', (
    tester,
  ) async {
    final messages = [
      ChatMessage(
        id: 'user',
        sender: MessageSender.user,
        type: MessageType.text,
        timestamp: DateTime(2026, 9, 20, 10),
        textContent: 'Run it',
      ),
      ChatMessage(
        id: 'reply',
        sender: MessageSender.assistant,
        type: MessageType.text,
        timestamp: DateTime(2026, 9, 21, 11),
        textContent: 'Done',
      ),
      ChatMessage(
        id: 'error',
        sender: MessageSender.system,
        type: MessageType.error,
        timestamp: DateTime(2026, 9, 22, 12),
        textContent: 'Command failed',
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatView(
            messages: messages,
            isProcessing: false,
            followLatest: false,
            todos: const [],
            onAnswer: (_, _) {},
            onSecureInputSubmit: (_, _) {},
            onSecureInputUseStored: (_, _) {},
            onSecureInputCancel: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Iterable<DateTime> shown() => tester
        .widgetList<MessageTimestamp>(find.byType(MessageTimestamp))
        .map((widget) => widget.timestamp);
    expect(shown(), isEmpty);

    await tester.tap(find.text('Done', findRichText: true));
    await tester.pump();
    expect(shown(), [messages[1].timestamp]);

    await tester.tap(find.text('Command failed', findRichText: true));
    await tester.pump();
    expect(
      shown(),
      unorderedEquals([messages[1].timestamp, messages[2].timestamp]),
    );

    await tester.tap(find.text('Done', findRichText: true));
    await tester.pump();
    expect(shown(), [messages[2].timestamp]);
  });

  testWidgets('a tap on a button inside a card leaves its time alone', (
    tester,
  ) async {
    var pressed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimestampedChatCard(
            id: 'card',
            timestamp: DateTime(2026, 9, 22, 13, 42),
            child: Column(
              children: [
                const Text('Card body'),
                TextButton(
                  onPressed: () => pressed++,
                  child: const Text('Act'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Act'));
    await tester.pump();
    expect(pressed, 1);
    expect(find.byType(MessageTimestamp), findsNothing);

    await tester.tap(find.text('Card body'));
    await tester.pump();
    expect(find.byType(MessageTimestamp), findsOneWidget);
  });
}
