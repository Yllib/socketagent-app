import 'message.dart';

/// Which part of a call a chat message is.
enum CallMessagePart { placed, question, reply, hangUp, ended }

/// How the user's phone call from an agent went.
enum CallOutcome { open, completed, declined, noAnswer, cancelled, failed }

/// The part of a CallUser call [message] is, or null for any other message.
/// The computer sends a call's questions and its end as prompts that start
/// with `[Call]` (`agent-calls.ts` in the server writes them).
CallMessagePart? callMessagePart(ChatMessage message) {
  if (message.type == MessageType.toolCall && message.toolName == 'CallUser') {
    return switch (message.toolInput?['action']) {
      'reply' => CallMessagePart.reply,
      'hangup' => CallMessagePart.hangUp,
      _ => CallMessagePart.placed,
    };
  }
  if (message.type != MessageType.text ||
      message.sender != MessageSender.user ||
      !message.textContent.startsWith('[Call] ')) {
    return null;
  }
  return message.textContent.startsWith(_questionStart)
      ? CallMessagePart.question
      : CallMessagePart.ended;
}

const _questionStart =
    '[Call] The user is on the phone and waiting. The voice agent passes on:';

/// Notes to the agent that follow what was said.
const _answerNote = '\n\nAnswer now with CallUser ';
const _wordsNote = '\n\nWhat the user said is their own word';
const _unansweredStart = '\n\nYou did not answer these during the call:\n';
final _transcriptStart = RegExp(r'\n\nTranscript(?: so far)?:\n');
final _speaker = RegExp(r'^(User \(typed\)|User|Voice agent): ');
final _duration = RegExp(
  r'^\[Call\] [^\n]*? after ((?:\d+ min )?\d+ s)(?=[.:])',
);

/// One thing passed between the call and the agent that placed it. Without a
/// [question] the agent added something to say on its own.
class CallExchange {
  CallExchange({this.id, this.question, this.answer});

  final String? id;
  final String? question;
  String? answer;
}

typedef CallLine = ({bool byUser, bool typed, String text});

/// A whole call, read back out of the chat messages it left.
class CallRecord {
  CallRecord._();

  factory CallRecord.from(Iterable<ChatMessage> messages) {
    final record = CallRecord._();
    for (final message in messages) {
      switch (callMessagePart(message)) {
        case CallMessagePart.placed:
          record._readPlaced(message);
        case CallMessagePart.question:
          record._readQuestion(message.textContent);
        case CallMessagePart.reply:
          record._readReply(message);
        case CallMessagePart.hangUp:
          // An answered call reports its own end. One still ringing doesn't.
          if (message.toolOutput?.contains('stopped ringing') ?? false) {
            record.outcome = CallOutcome.cancelled;
          }
        case CallMessagePart.ended:
          record._readEnd(message.textContent);
        case null:
          break;
      }
    }
    return record;
  }

  String reason = '';

  /// What the agent told the voice agent before the call.
  String briefing = '';
  CallOutcome outcome = CallOutcome.open;

  /// "2 min 52 s", once an answered call has ended.
  String? lasted;
  String summary = '';

  /// Why the call failed or was cut off.
  String problem = '';
  final exchanges = <CallExchange>[];
  final transcript = <CallLine>[];

  /// The transcript was too long to keep whole.
  bool transcriptCut = false;

  /// The user picked up, as far as the chat shows.
  bool get answered =>
      lasted != null || exchanges.isNotEmpty || transcript.isNotEmpty;

  void _readPlaced(ChatMessage message) {
    reason = message.toolInput?['reason']?.toString().trim() ?? '';
    briefing = message.toolInput?['context']?.toString().trim() ?? '';
    final output = message.toolOutput?.trim() ?? '';
    if (output.isNotEmpty && !output.contains('phone is ringing')) {
      outcome = CallOutcome.failed;
      problem = output.replaceFirst('CallUser: ', '');
    }
  }

  void _readQuestion(String text) {
    exchanges.add(
      CallExchange(
        id: RegExp(r'question_id=(\w+)').firstMatch(text)?.group(1),
        question: _upTo(
          text,
          _answerNote,
        ).substring(_questionStart.length).trim(),
      ),
    );
  }

  void _readReply(ChatMessage message) {
    final answer = message.toolInput?['text']?.toString().trim() ?? '';
    if (answer.isEmpty) return;
    final id = message.toolInput?['question_id']?.toString();
    // Without an ID the computer matches the only open question.
    final open = exchanges.where((e) => e.question != null && e.answer == null);
    final exchange = id != null && id.isNotEmpty
        ? open.where((e) => e.id == id).firstOrNull
        : open.length == 1
        ? open.single
        : null;
    if (exchange == null) {
      exchanges.add(CallExchange(answer: answer));
    } else {
      exchange.answer = answer;
    }
  }

  void _readEnd(String text) {
    final head = text.split('\n').first.substring('[Call] '.length);
    lasted = _duration.firstMatch(text)?.group(1);
    if (head.startsWith('The user declined')) {
      outcome = CallOutcome.declined;
    } else if (head.startsWith('The user did not answer')) {
      outcome = CallOutcome.noAnswer;
    } else if (head.startsWith('Your call with the user ended')) {
      outcome = CallOutcome.completed;
    } else {
      outcome = CallOutcome.failed;
      problem = head.startsWith('The user answered but')
          ? head.substring(head.indexOf(': ') + 2)
          : head;
    }

    final start = _transcriptStart.firstMatch(text);
    final beforeTranscript = text.substring(0, start?.start ?? text.length);
    final summaryAt = beforeTranscript.indexOf('\n\nSummary: ');
    if (summaryAt >= 0) {
      summary = _upTo(
        _upTo(
          beforeTranscript.substring(summaryAt + '\n\nSummary: '.length),
          '\n\nNothing was said.',
        ),
        _unansweredStart,
      );
    }
    if (start == null) return;
    for (final line in _upTo(
      _upTo(text.substring(start.end), _wordsNote),
      _unansweredStart,
    ).split('\n')) {
      if (line == '(The start is cut.)') {
        transcriptCut = true;
        continue;
      }
      final speaker = _speaker.firstMatch(line);
      if (speaker == null) {
        // The rest of a line that had a break in it.
        if (transcript.isEmpty) continue;
        final last = transcript.removeLast();
        transcript.add((
          byUser: last.byUser,
          typed: last.typed,
          text: '${last.text}\n$line',
        ));
        continue;
      }
      transcript.add((
        byUser: speaker.group(1) != 'Voice agent',
        typed: speaker.group(1) == 'User (typed)',
        text: line.substring(speaker.end).trim(),
      ));
    }
  }

  static String _upTo(String text, String marker) {
    final end = text.lastIndexOf(marker);
    return (end < 0 ? text : text.substring(0, end)).trim();
  }
}
