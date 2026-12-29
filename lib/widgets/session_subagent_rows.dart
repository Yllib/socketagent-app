import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../models/message.dart';
import 'session_header_parts.dart' show shortModelName;

/// One line per subagent at work inside a chat, under its row in the session
/// list. A subagent started by another is indented below it.
class SessionSubagentRows extends StatelessWidget {
  const SessionSubagentRows({super.key, required this.subagents, this.onOpen});

  final List<SessionSubagent> subagents;
  final ValueChanged<SessionSubagent>? onOpen;

  /// Every subagent after the one that started it, with its depth. One whose
  /// parent has finished counts as started by the chat.
  static List<({SessionSubagent subagent, int depth})> nested(
    List<SessionSubagent> subagents,
  ) {
    final ids = {for (final subagent in subagents) subagent.toolUseId};
    final byParent = <String?, List<SessionSubagent>>{};
    for (final subagent in subagents) {
      final parent = subagent.parentToolUseId;
      final known = ids.contains(parent) && parent != subagent.toolUseId;
      (byParent[known ? parent : null] ??= []).add(subagent);
    }
    final rows = <({SessionSubagent subagent, int depth})>[];
    void add(String? parent, int depth) {
      for (final subagent in byParent[parent] ?? const <SessionSubagent>[]) {
        rows.add((subagent: subagent, depth: depth));
        add(subagent.toolUseId, depth + 1);
      }
    }

    add(null, 0);
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (:subagent, :depth) in nested(subagents))
          InkWell(
            key: ValueKey('subagent-${subagent.toolUseId}'),
            onTap: onOpen == null ? null : () => onOpen!(subagent),
            child: Padding(
              padding: EdgeInsets.fromLTRB(20 + depth * 16, 7, 12, 7),
              child: Row(
                children: [
                  Icon(
                    Icons.subdirectory_arrow_right,
                    size: 16,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      subagent.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: theme.palette.text,
                      ),
                    ),
                  ),
                  if (subagent.model case final model? when model.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(
                        shortModelName(model),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
