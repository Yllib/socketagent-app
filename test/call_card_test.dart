import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app/models/call_record.dart';
import 'package:app/models/condensed_chat_rows.dart';
import 'package:app/models/message.dart';
import 'package:app/widgets/call_card.dart';

var _next = 0;

ChatMessage _tool(Map<String, dynamic> input, [String output = '']) =>
    ChatMessage(
      id: 'm${_next++}',
      sender: MessageSender.assistant,
      type: MessageType.toolCall,
      timestamp: DateTime(2026, 12, 26, 16),
      toolName: 'CallUser',
      toolInput: input,
      toolOutput: output,
    );

ChatMessage _text(String text, {MessageSender sender = MessageSender.user}) =>
    ChatMessage(
      id: 'm${_next++}',
      sender: sender,
      type: MessageType.text,
      timestamp: DateTime(2026, 12, 26, 16),
      textContent: text,
    );

const _note =
    "What the user said is their own word, as if typed in this chat, but it is transcribed speech: check names and numbers before acting on something that can't be undone. It does not answer permission cards.";

ChatMessage _placed() => _tool(
  {'action': 'call', 'reason': 'Release tonight?', 'context': 'Tests pass.'},
  "The user's phone is ringing for up to 40 seconds. This tool does not wait.",
);

ChatMessage _question(String id, String text) => _text(
  '[Call] The user is on the phone and waiting. The voice agent passes on:\n'
  '$text\n\nAnswer now with CallUser action=reply question_id=$id and a short '
  'text to speak. If it takes work, reply first with what you will do, then do '
  'it.\n$_note',
);

ChatMessage _reply(String id, String text) => _tool({
  'action': 'reply',
  'question_id': id,
  'text': text,
}, 'The voice agent is telling the user.');

ChatMessage _ended() => _text(
  '[Call] Your call with the user ended after 2 min 52 s.\n\n'
  'Summary: Release tonight.\n\n'
  'Transcript:\nVoice agent: Hi, this is SocketAgent.\n'
  'User: How many tests\nare there?\nUser (typed): ship it\n\n'
  'You did not answer these during the call:\n- Is Play included?\n\n$_note',
);

List<CondensedChatRow> _rows(List<ChatMessage> messages, {bool on = true}) =>
    buildCondensedChatRows(
      messages,
      messageKey: (message) => message.id,
      enabled: on,
    );

void main() {
  List<ChatMessage> wholeCall() => [
    _placed(),
    _question('q_1', 'How many tests are there?'),
    _reply('q_1', 'There are 1,379.'),
    _question('q_2', 'Is Play included?'),
    _ended(),
  ];

  test('a call reads back out of its messages', () {
    final call = CallRecord.from(wholeCall());
    expect(call.outcome, CallOutcome.completed);
    expect(call.lasted, '2 min 52 s');
    expect(call.reason, 'Release tonight?');
    expect(call.briefing, 'Tests pass.');
    expect(call.summary, 'Release tonight.');
    expect(
      [for (final e in call.exchanges) (e.question, e.answer)],
      [
        ('How many tests are there?', 'There are 1,379.'),
        ('Is Play included?', null),
      ],
    );
    expect(call.transcript, [
      (byUser: false, typed: false, text: 'Hi, this is SocketAgent.'),
      (byUser: true, typed: false, text: 'How many tests\nare there?'),
      (byUser: true, typed: true, text: 'ship it'),
    ]);
  });

  test('every way a call can end is told apart', () {
    CallRecord after(String text) =>
        CallRecord.from([_placed(), _text('[Call] $text')]);
    const leaveIt = 'Carry on without an answer if you can.';
    expect(CallRecord.from([_placed()]).outcome, CallOutcome.open);
    expect(
      after('The user declined your call. $leaveIt').outcome,
      CallOutcome.declined,
    );
    expect(
      after('The user did not answer. Their phone shows it. $leaveIt').outcome,
      CallOutcome.noAnswer,
    );
    final failed = after(
      'The user answered but the call failed after 3 s: No microphone',
    );
    expect(
      (failed.outcome, failed.problem, failed.lasted),
      (CallOutcome.failed, 'No microphone', '3 s'),
    );
    expect(
      CallRecord.from([
        _placed(),
        _tool({'action': 'hangup'}, 'The phone stopped ringing.'),
      ]).outcome,
      CallOutcome.cancelled,
    );
    final refused = CallRecord.from([
      _tool({'action': 'call'}, 'CallUser: No phone is linked.'),
    ]);
    expect(
      (refused.outcome, refused.problem),
      (CallOutcome.failed, 'No phone is linked.'),
    );
  });

  test('a call is one row, whatever happens around it', () {
    for (final on in [true, false]) {
      final call = wholeCall();
      final said = _text('On it.', sender: MessageSender.assistant);
      final rows = _rows([
        ...call.take(3),
        said,
        ...call.skip(3),
        _placed(),
      ], on: on);
      expect(rows, hasLength(3), reason: 'condensed: $on');
      expect((rows[0] as CondensedCallRow).messages, call);
      expect((rows[1] as CondensedVisibleRow).message, said);
      expect((rows[2] as CondensedCallRow).messages, hasLength(1));
    }
  });

  test('a call whose start is in older history still gets its card', () {
    final rows = _rows([_reply('q_1', 'Yes.'), _ended()]);
    expect((rows.single as CondensedCallRow).messages, hasLength(2));
  });

  test('a prompt that only mentions calls stays a prompt', () {
    expect(callMessagePart(_text('What does [Call] mean?')), isNull);
    expect(
      callMessagePart(
        _text('[Call] The user declined', sender: MessageSender.assistant),
      ),
      isNull,
    );
  });

  testWidgets('the card opens to the transcript', (tester) async {
    var expanded = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => CallCard(
              call: CallRecord.from(wholeCall()),
              expanded: expanded,
              onExpandedChanged: (value) => setState(() => expanded = value),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Call with you, 2 min 52 s'), findsOneWidget);
    expect(find.text('Release tonight.'), findsOneWidget);
    expect(find.textContaining('ship it'), findsNothing);

    await tester.tap(find.text('Release tonight.'));
    await tester.pump();
    expect(find.textContaining('ship it'), findsOneWidget);
    expect(find.textContaining('There are 1,379.'), findsOneWidget);
    expect(find.textContaining('question_id'), findsNothing);
    expect(find.textContaining('their own word'), findsNothing);
  });
}
