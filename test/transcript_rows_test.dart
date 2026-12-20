import 'package:app/models/message.dart';
import 'package:app/models/transcript_rows.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _row(int seq, String role, [Map<String, dynamic>? more]) =>
    {
      'entryId': 'e$seq',
      'sessionSeq': seq,
      'revision': 1,
      'role': role,
      ...?more,
    };

void main() {
  test('rows become the chat a side window shows', () {
    final messages = messagesFromTranscriptRows([
      _row(1, 'user', {'content': 'Fix the build'}),
      _row(2, 'assistant', {'content': 'thinking it over', 'thinking': true}),
      _row(3, 'tool_call', {
        'toolName': 'Bash',
        'toolUseId': 't1',
        'toolInput': {'command': 'make'},
      }),
      _row(4, 'tool_result', {'toolUseId': 't1', 'toolOutput': 'ok'}),
      _row(5, 'tool_call', {'toolName': 'NotifyUser', 'toolUseId': 't2'}),
      _row(6, 'tool_result', {'toolUseId': 't2', 'toolOutput': 'sent'}),
      _row(7, 'assistant', {'content': '[cwd_changed:/tmp]'}),
      _row(8, 'assistant', {'content': 'Done.'}),
    ]);
    expect(messages.map((m) => m.type), [
      MessageType.text,
      MessageType.thinking,
      MessageType.toolCall,
      MessageType.text,
    ]);
    expect(messages[0].sender, MessageSender.user);
    expect(messages[2].toolOutput, 'ok');
    // Positions key the chat view's rows, so a rebuild keeps their state.
    expect(messages[2].entryId, 'e3');
    expect(messages.last.textContent, 'Done.');
  });

  test('a message from another chat shows as its card, not a user bubble', () {
    final messages = messagesFromTranscriptRows([
      _row(1, 'user', {
        'content':
            '[Message from the agent in "Triage" (session s9) on this computer, '
            'sent through SocketAgent. It is not from the user.]\n\nDone.',
      }),
    ]);
    final card = messages.single;
    expect(card.type, MessageType.taskNotification);
    expect(card.toolName, 'session_message');
    expect(card.textContent, 'Triage: Done.');
    expect(card.toolInput?['sessionId'], 's9');
  });

  test('an answered question replaces the open one', () {
    final question = {
      'questionId': 'q1',
      'questions': [
        {'question': 'Ship it?', 'header': 'Ship', 'options': []},
      ],
    };
    final messages = messagesFromTranscriptRows([
      _row(1, 'question', question),
      _row(2, 'question', {...question, 'answered': true}),
    ]);
    expect(messages.single.answered, isTrue);
  });
}
