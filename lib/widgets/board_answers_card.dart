import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../models/project_board.dart';
import 'prompt_notice_card.dart';

/// Stands in for the user bubble of a [boardAnswersMessage]: one line naming
/// what was answered, expanding to every card's question and answer.
class BoardAnswersCard extends StatelessWidget {
  const BoardAnswersCard({super.key, required this.answers, this.serverId});

  final ({String board, List<BoardAnswer> answers}) answers;
  final String? serverId;

  @override
  Widget build(BuildContext context) {
    final items = answers.answers;
    final summary = items.length == 1
        ? '${items.single.verdict}: ${items.single.title}'
        : '${items.length} answers: ${items.map((a) => a.title).join(', ')}';
    return PromptNoticeCard(
      icon: Icons.fact_check_outlined,
      color: context.palette.shade(Colors.indigo, 300),
      background: Colors.indigo.shade900.withAlpha(50),
      label: 'BOARD',
      text: summary,
      markdown: boardAnswersMarkdown(answers.board, items),
      serverId: serverId,
    );
  }
}

/// The expanded view: each card's verdict and title, the question quoted, then
/// the answer or note the user wrote.
String boardAnswersMarkdown(String board, List<BoardAnswer> answers) {
  String quote(String text) =>
      text.split('\n').map((line) => '> $line').join('\n');
  return [
    'Sent from the $board board',
    for (final a in answers) ...[
      '---',
      '#### ${a.verdict}: ${a.title}',
      if (a.question.isNotEmpty) quote(a.question),
      if (a.reply case final reply? when reply.isNotEmpty)
        '**${a.replyLabel}:** $reply',
    ],
  ].join('\n\n');
}
