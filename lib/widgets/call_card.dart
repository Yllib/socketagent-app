import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../models/call_record.dart';
import 'scroll_passthrough.dart';

/// One phone call from an agent: how it went, and on a tap the transcript and
/// what the voice agent and the agent passed to each other.
class CallCard extends StatelessWidget {
  const CallCard({
    super.key,
    required this.call,
    required this.expanded,
    required this.onExpandedChanged,
  });

  final CallRecord call;
  final bool expanded;
  final ValueChanged<bool> onExpandedChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (icon, color, title) = switch (call.outcome) {
      CallOutcome.open when call.answered => (
        Icons.phone_in_talk,
        p.success,
        'On a call with you',
      ),
      CallOutcome.open => (Icons.ring_volume, p.success, 'Calling you'),
      CallOutcome.completed => (Icons.call, p.success, 'Call with you'),
      CallOutcome.declined => (Icons.call_end, p.danger, 'You declined'),
      CallOutcome.noAnswer => (Icons.call_missed, p.danger, 'Missed call'),
      CallOutcome.cancelled => (
        Icons.call_end,
        p.textMuted,
        'The agent stopped calling',
      ),
      CallOutcome.failed => (Icons.error_outline, p.danger, 'Call failed'),
    };
    final line = [
      call.problem,
      call.summary,
      call.reason,
    ].firstWhere((text) => text.isNotEmpty, orElse: () => '');
    final body = TextStyle(fontSize: 13, height: 1.4, color: p.text);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: p.panelLow,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => onExpandedChanged(!expanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: color),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          [title, ?call.lasted].join(', '),
                          style: body.copyWith(fontWeight: FontWeight.w600),
                        ),
                        if (line.isNotEmpty)
                          Text(
                            line,
                            maxLines: expanded ? null : 2,
                            overflow: expanded ? null : TextOverflow.ellipsis,
                            style: body.copyWith(color: p.textSecondary),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: p.textMuted,
                  ),
                ],
              ),
            ),
          ),
          if (expanded)
            Container(
              constraints: const BoxConstraints(maxHeight: 480),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: p.border)),
              ),
              child: ScrollPassthrough(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                  child: SelectionArea(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: _details(p, body, line),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _details(AppPalette p, TextStyle body, String shown) {
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Text(
        text,
        style: body.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: p.textMuted,
        ),
      ),
    );
    Widget said(String who, Color color, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$who  ',
              style: TextStyle(color: color, fontWeight: FontWeight.w600),
            ),
            TextSpan(text: text),
          ],
        ),
        style: body,
      ),
    );

    return [
      if (call.reason.isNotEmpty && call.reason != shown) ...[
        heading('Reason'),
        Text(call.reason, style: body),
      ],
      if (call.exchanges.isNotEmpty) ...[
        heading('Passed to the agent'),
        for (final exchange in call.exchanges) ...[
          if (exchange.question case final question?)
            said('Voice agent', p.textMuted, question),
          if (exchange.answer case final answer?)
            said('Agent', p.blue, answer)
          else if (call.outcome != CallOutcome.open)
            said('Agent', p.blue, 'No answer during the call'),
        ],
      ],
      if (call.transcript.isNotEmpty) ...[
        heading(
          call.transcriptCut ? 'Transcript, without its start' : 'Transcript',
        ),
        for (final line in call.transcript)
          said(
            line.byUser
                ? line.typed
                      ? 'You, typed'
                      : 'You'
                : 'Voice agent',
            line.byUser ? p.success : p.textMuted,
            line.text,
          ),
      ] else if (call.outcome == CallOutcome.open)
        Text(
          'The transcript shows here when the call ends.',
          style: body.copyWith(color: p.textMuted),
        ),
      if (call.briefing.isNotEmpty) ...[
        heading('What the voice agent was told'),
        Text(call.briefing, style: body.copyWith(color: p.textSecondary)),
      ],
    ];
  }
}
