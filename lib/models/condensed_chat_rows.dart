import 'call_record.dart';
import 'message.dart';
import 'package:flutter/foundation.dart';

/// Message objects can change in place while streaming. Snapshot the fields
/// that affect grouping/metrics; retain row objects for unrelated UI updates.
class CondensedChatRowsCache {
  List<Object?> _inputs = const [];
  List<CondensedChatRow> _rows = const [];

  List<CondensedChatRow> render(
    Iterable<ChatMessage> messages, {
    required String Function(ChatMessage) messageKey,
    required bool enabled,
    required bool isProcessing,
  }) {
    final entries = messages.toList(growable: false);
    // The clock is not an input. A live row's header ticks its own elapsed
    // label from [CondensedWorkMetrics.liveSince].
    final inputs = <Object?>[
      enabled,
      isProcessing,
      for (final message in entries)
        (
          message,
          messageKey(message),
          message.type,
          message.toolName,
          message.toolUseId,
          message.timestamp,
          message.toolStreaming,
          message.thinkingTokens,
          message.thinkingDurationMs,
          isCondensedConversationMessage(message),
          callMessagePart(message),
        ),
    ];
    if (listEquals(_inputs, inputs)) return _rows;
    _inputs = inputs;
    return _rows = buildCondensedChatRows(
      entries,
      messageKey: messageKey,
      enabled: enabled,
      isProcessing: isProcessing,
    );
  }
}

sealed class CondensedChatRow {
  const CondensedChatRow({required this.keySeed});

  final String keySeed;
}

final class CondensedVisibleRow extends CondensedChatRow {
  const CondensedVisibleRow({required this.message, required super.keySeed});

  final ChatMessage message;
}

/// A call an agent placed to the user. Its questions, the agent's replies and
/// how it ended all fold into the row where the call was placed.
final class CondensedCallRow extends CondensedChatRow {
  CondensedCallRow({required ChatMessage first, required super.keySeed})
    : messages = [first];

  final List<ChatMessage> messages;
}

/// Puts call messages into their rows while the rows are built in order.
class _CallFolder {
  CondensedCallRow? _open;
  bool _seen = false;

  /// The new row [message] starts, or whether it went into an earlier one.
  /// Neither for a message that isn't part of a call.
  ({CondensedCallRow? row, bool folded}) take(ChatMessage message, String key) {
    const none = (row: null, folded: false);
    final part = callMessagePart(message);
    if (part == null) return none;
    final open = _open;
    if (part != CallMessagePart.placed && open != null) {
      open.messages.add(message);
      if (part == CallMessagePart.ended) _open = null;
      return (row: null, folded: true);
    }
    // A reply or hang-up after the call ended failed, so it shows as a plain
    // tool call. Before any call, the call itself is in older history.
    final stray =
        part == CallMessagePart.reply || part == CallMessagePart.hangUp;
    if (stray && _seen) return none;
    _seen = true;
    final row = CondensedCallRow(first: message, keySeed: key);
    _open = part == CallMessagePart.ended ? null : row;
    return (row: row, folded: false);
  }
}

final class CondensedWorkRow extends CondensedChatRow {
  const CondensedWorkRow({
    required this.messages,
    required this.metrics,
    required this.isLive,
    required super.keySeed,
  });

  final List<ChatMessage> messages;
  final CondensedWorkMetrics metrics;
  final bool isLive;
}

class CondensedWorkMetrics {
  const CondensedWorkMetrics({
    required this.toolUses,
    required this.thinkingBlocks,
    required this.thinkingTokens,
    required this.thinkingDuration,
    required this.elapsed,
    this.liveSince,
    required this.subagents,
    required this.failures,
    required this.internalEvents,
  });

  final int toolUses;
  final int thinkingBlocks;
  final int thinkingTokens;
  final Duration thinkingDuration;

  /// Elapsed time when the rows were built. Use [elapsedAt] for live rows.
  final Duration elapsed;

  /// Start of a row that is still running, for a label that keeps counting.
  final DateTime? liveSince;
  final int subagents;
  final int failures;
  final int internalEvents;

  Duration elapsedAt(DateTime now) {
    final since = liveSince;
    if (since == null) return elapsed;
    final span = now.difference(since);
    return span.isNegative ? Duration.zero : span;
  }

  factory CondensedWorkMetrics.fromMessages(
    List<ChatMessage> messages, {
    DateTime? completedAt,
    DateTime? liveNow,
  }) {
    final toolUses = <String>{};
    final subagents = <String>{};
    var thinkingBlocks = 0;
    var thinkingTokens = 0;
    var thinkingDurationMs = 0;
    var failures = 0;

    for (final message in messages) {
      if (message.type == MessageType.toolCall ||
          message.type == MessageType.toolResult) {
        toolUses.add(
          message.toolUseId?.isNotEmpty == true
              ? message.toolUseId!
              : message.id,
        );
      }
      if (message.type == MessageType.thinking) {
        thinkingBlocks++;
        thinkingTokens += message.thinkingTokens;
        thinkingDurationMs += message.thinkingDurationMs;
      }
      if (message.type == MessageType.toolCall &&
          const {'Agent', 'Task', 'AgentSession'}.contains(message.toolName)) {
        subagents.add(
          message.toolUseId?.isNotEmpty == true
              ? message.toolUseId!
              : message.id,
        );
      }
      if (message.type == MessageType.taskNotification &&
          message.toolName == 'failed') {
        failures++;
      }
    }

    var elapsed = Duration.zero;
    if (messages.length >= 2) {
      final span = messages.last.timestamp.difference(messages.first.timestamp);
      if (!span.isNegative) elapsed = span;
    }
    if (completedAt != null && messages.isNotEmpty) {
      final completedSpan = completedAt.difference(messages.first.timestamp);
      if (!completedSpan.isNegative) {
        elapsed = completedSpan;
      }
    }
    if (liveNow != null && messages.isNotEmpty) {
      final liveSpan = liveNow.difference(messages.first.timestamp);
      if (!liveSpan.isNegative) elapsed = liveSpan;
    }

    return CondensedWorkMetrics(
      liveSince: liveNow != null && messages.isNotEmpty
          ? messages.first.timestamp
          : null,
      toolUses: toolUses.length,
      thinkingBlocks: thinkingBlocks,
      thinkingTokens: thinkingTokens,
      thinkingDuration: Duration(milliseconds: thinkingDurationMs),
      elapsed: elapsed,
      subagents: subagents.length,
      failures: failures,
      internalEvents: messages.length,
    );
  }
}

/// `toolInput` of a notice that answers something the user did (sign-in,
/// rewind, branch, Codex compact or rollback, cancel), so it stays outside
/// the condensed ledger. These reuse the `success`, `failed` and `cancelled`
/// kinds that background task notices also use.
const Map<String, dynamic> actionResultNotice = {
  'notificationKind': 'action_result',
};

bool isCondensedConversationMessage(ChatMessage message) {
  switch (message.type) {
    case MessageType.text:
    case MessageType.question:
    case MessageType.secureInput:
    case MessageType.computerAccess:
    case MessageType.memory:
    case MessageType.browserSession:
    case MessageType.result:
    case MessageType.error:
    case MessageType.outlookAuth:
    case MessageType.ibsAuth:
    case MessageType.claudeAuth:
    case MessageType.backendAuth:
    case MessageType.elicitationUrl:
    case MessageType.skillInvocation:
    case MessageType.codexPlan:
    case MessageType.codexCommand:
    case MessageType.htmlPlan:
    case MessageType.runBoundary:
    case MessageType.compactBoundary:
      return true;
    case MessageType.toolCall:
      // These tool cards are themselves user-facing outputs. Everything else
      // is internal work and belongs in the condensed ledger.
      return const {
        'SendFile',
        'Speak',
        'ScheduleReminder',
      }.contains(message.toolName);
    case MessageType.taskNotification:
      // Setting changes, model warnings, the user's own actions and their
      // results describe the session, not the agent's work, so they stay
      // readable outside the ledger.
      if (const {
        'model_change',
        'model_old',
        'model_refusal',
        'permission_mode',
        'codex_mode',
        'secure_attached',
        'secure_input_saved',
        'outlook_auth_success',
        'outlook_auth_failure',
        'ibs_auth_success',
        'ibs_auth_failure',
        'stopping',
        'delegation_question',
        'manual',
        'restarted',
      }.contains(message.toolName)) {
        return true;
      }
      final kind = message.toolInput?['notificationKind'];
      // A card standing in for a prompt the server sent, such as a reminder
      // or a scheduled task's result, starts the turn after it.
      if (kind == 'server_recovery' ||
          kind == 'action_result' ||
          kind == 'prompt_notice') {
        return true;
      }
      // Older servers saved recovery notices as plain info notifications.
      return message.toolName == 'info' &&
          const {
            'Server restart prepared. Interrupted work will resume after startup.',
            'Attempting to resume interrupted work.',
            'Recovery run failed. Open the session to review the error and retry.',
            'Could not resume after five attempts. Send a message to retry.',
            'Could not start the backend. Recovery will retry automatically.',
          }.contains(message.textContent.trim());
    case MessageType.toolResult:
    case MessageType.toolSummary:
    case MessageType.thinking:
    case MessageType.monitorOutput:
      return false;
  }
}

List<CondensedChatRow> buildCondensedChatRows(
  Iterable<ChatMessage> messages, {
  required String Function(ChatMessage message) messageKey,
  bool enabled = true,
  bool isProcessing = false,
  DateTime? now,
}) {
  final rows = <CondensedChatRow>[];
  final calls = _CallFolder();
  if (!enabled) {
    for (final message in messages) {
      final key = messageKey(message);
      final call = calls.take(message, key);
      if (call.folded) continue;
      rows.add(call.row ?? CondensedVisibleRow(message: message, keySeed: key));
    }
    return rows;
  }

  final pending = <ChatMessage>[];
  String? previousVisibleKey;

  void flush({
    String? nextVisibleKey,
    DateTime? completedAt,
    bool live = false,
  }) {
    // The ordinary processing indicator owns the run's working state. A
    // condensed row exists only when there is real internal activity to show.
    if (pending.isEmpty) return;
    final keySeed = previousVisibleKey != null
        ? 'condensed:after:$previousVisibleKey'
        : nextVisibleKey != null
        ? 'condensed:before:$nextVisibleKey'
        : pending.isNotEmpty
        ? 'condensed:only:${messageKey(pending.first)}'
        : 'condensed:empty';
    final workMessages = List<ChatMessage>.unmodifiable(pending);
    rows.add(
      CondensedWorkRow(
        keySeed: keySeed,
        messages: workMessages,
        metrics: CondensedWorkMetrics.fromMessages(
          workMessages,
          completedAt: completedAt,
          liveNow: live ? (now ?? DateTime.now()) : null,
        ),
        isLive: live || workMessages.any((message) => message.toolStreaming),
      ),
    );
    pending.clear();
  }

  for (final message in messages) {
    final key = messageKey(message);
    final call = calls.take(message, key);
    if (call.folded) continue;
    if (call.row != null || isCondensedConversationMessage(message)) {
      // The next visible message is the durable endpoint of the preceding
      // activity block. Its persisted timestamp keeps the elapsed duration
      // stable after live processing ends and across history reloads.
      flush(nextVisibleKey: key, completedAt: message.timestamp);
      rows.add(call.row ?? CondensedVisibleRow(message: message, keySeed: key));
      previousVisibleKey = key;
    } else {
      pending.add(message);
    }
  }
  flush(live: isProcessing);
  return rows;
}
