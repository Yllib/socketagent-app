import 'dart:convert';

import 'computer_access.dart';
import 'memory_card.dart';
import 'message.dart';
import 'message_reconciliation.dart';
import 'user_prompt_text.dart';

/// Codex agent-control calls that are plumbing, not work worth a card.
const _codexAgentControlTypes = {
  'wait',
  'sendInput',
  'resumeAgent',
  'closeAgent',
};

/// Tools whose cards only make sense with the app's live state behind them.
const _hiddenTools = {'NotifyUser', 'HtmlPlan'};

final _taskNotification = RegExp(
  r'<task-notification>[\s\S]*?</task-notification>',
);
final _compactBoundary = RegExp(r'^\[compact_boundary:(\d+):(\w+)\]$');
final _bracketMarker = RegExp(
  r'^\[(session_lifecycle|cwd_changed|claude_auth|claude_auth_result|'
  r'outlook_auth|outlook_auth_result|ibs_auth|ibs_auth_result):',
);
final _taskStatus = RegExp(r'^\[Task (\w+)\] (.*)$');
final _serverRestart = RegExp(r'^\[Server restart .*\]$');

/// Turns stored transcript rows into chat messages, for the XR side chat
/// windows ([SessionChat]). The open chat builds its messages in
/// `ChatProvider._handleSessionHistory`, which also keeps the app's live
/// state (files, sign-ins, todos) in step; this covers what a window that
/// only shows the conversation needs, from the rows alone.
///
/// Every message carries its row's transcript position, so the chat view
/// keys it by entry and keeps its expanded state across rebuilds.
List<ChatMessage> messagesFromTranscriptRows(List<Map<String, dynamic>> rows) {
  final loaded = <ChatMessage>[];
  final skippedToolUseIds = <String>{};

  ChatMessage? toolCard(String toolUseId) {
    if (toolUseId.isEmpty) return null;
    for (var i = loaded.length - 1; i >= 0; i--) {
      final message = loaded[i];
      if (message.type == MessageType.toolCall &&
          message.toolUseId == toolUseId) {
        return message;
      }
    }
    return null;
  }

  void add(ChatMessage message, Map<String, dynamic> row) {
    applyTranscriptPosition(message, row);
    loaded.add(message);
  }

  for (final row in rows) {
    final role = row['role'] as String? ?? '';
    final content = row['content'] as String? ?? '';
    switch (role) {
      case 'error':
        if (content.isNotEmpty) add(ChatMessage.error(content), row);
      case 'user':
        final prompt = parseUserPrompt(content, decodeSecret: _decodeSecret);
        // A prompt the server sent, such as a message from another chat,
        // shows as its card.
        for (final (index, notice) in prompt.notices.indexed) {
          if (notice.detail == null) continue;
          add(
            promptNoticeMessage(
              notice,
              '${notice.toolName}_${row['entryId'] ?? row['uuid']}_$index',
            ),
            row,
          );
        }
        if (prompt.hidden ||
            (prompt.text.isEmpty && prompt.attachments.isEmpty)) {
          break;
        }
        add(
          ChatMessage.userText(prompt.text)
            ..attachments = prompt.attachments
            ..uuid = row['uuid'] as String?
            ..clientMessageId = row['clientMessageId'] as String?,
          row,
        );
      case 'assistant':
        final message = _assistantMessage(row, content);
        if (message != null) add(message, row);
      case 'notification':
        if (content.isEmpty) break;
        final status = row['status'] as String? ?? 'info';
        final origin = toolCard(row['originToolUseId'] as String? ?? '');
        if (origin != null && origin.toolName == 'Bash') {
          origin.toolStreaming = false;
          origin.isBackgrounded = false;
          origin.toolInput?['_task_status'] = status;
          break;
        }
        add(_notice(content, status), row);
      case 'task_state':
        _applyTaskState(row, content, toolCard);
      case 'monitor':
        if (content.isEmpty) break;
        final taskId = row['taskId'] as String? ?? '';
        final existing = loaded.lastWhereOrNull(
          (m) => m.type == MessageType.monitorOutput && m.toolUseId == taskId,
        );
        if (existing != null) {
          final previous = existing.toolOutput ?? '';
          existing.toolOutput = previous.isEmpty
              ? content
              : '$previous\n$content';
          break;
        }
        add(
          ChatMessage(
            id: 'monitor_${taskId}_${row['entryId']}',
            sender: MessageSender.system,
            type: MessageType.monitorOutput,
            timestamp: DateTime.now(),
            textContent: row['description'] as String? ?? 'Monitor',
            toolUseId: taskId,
            toolOutput: content,
          ),
          row,
        );
      case 'user_uuid':
        final user = loaded.lastWhereOrNull(
          (m) =>
              m.sender == MessageSender.user &&
              m.type == MessageType.text &&
              m.uuid == null,
        );
        if (content.isNotEmpty) user?.uuid = content;
      case 'tool_call':
        final toolName = normalizeSocketAgentToolName(
          row['toolName'] as String? ?? 'Tool',
        );
        final rawInput = row['toolInput'];
        final input = rawInput is Map
            ? Map<String, dynamic>.from(rawInput)
            : <String, dynamic>{};
        final toolUseId = row['toolUseId'] as String? ?? '';
        final hidden =
            _hiddenTools.contains(toolName) ||
            toolName.endsWith('RequestSecureInput') ||
            (toolName == 'Agent' &&
                _codexAgentControlTypes.contains(input['subagent_type']));
        if (hidden) {
          skippedToolUseIds.add(toolUseId);
          break;
        }
        add(
          ChatMessage.toolCall(
              tool: toolName,
              input: input,
              toolUseId: toolUseId,
            )
            ..uuid = row['uuid'] as String?
            ..parentToolUseId = row['parentToolUseId'] as String?,
          row,
        );
      case 'tool_result':
        final toolUseId = row['toolUseId'] as String? ?? '';
        if (skippedToolUseIds.contains(toolUseId)) break;
        final output = row['toolOutput'] as String? ?? '';
        if (output.startsWith('Todos have been modified successfully')) break;
        final card = toolCard(toolUseId);
        if (card == null) break;
        final backgroundPending = row['backgroundPending'] == true;
        card
          ..toolOutput = output
          ..fullOutputBytes = (row['fullOutputBytes'] as num?)?.toInt()
          ..toolStreaming = backgroundPending
          ..isBackgrounded = backgroundPending;
        if (row['subagentStatus'] != null) {
          card.toolInput?['_task_status'] = subagentDisplayStatus(
            row['subagentStatus'],
          );
        }
      case 'codex_plan':
        final rawInput = row['toolInput'];
        final input = rawInput is Map
            ? Map<String, dynamic>.from(rawInput)
            : const <String, dynamic>{};
        final turnId = row['toolUseId'] as String? ?? '';
        final steps = [
          for (final step in (input['steps'] as List? ?? const []))
            if (step is Map) Map<String, dynamic>.from(step),
        ];
        final explanation = input['explanation'] as String? ?? content;
        if (steps.isEmpty && explanation.trim().isEmpty) break;
        loaded.removeWhere(
          (m) => m.type == MessageType.codexPlan && m.toolUseId == turnId,
        );
        add(
          ChatMessage.codexPlan(
            turnId: turnId,
            explanation: explanation,
            steps: steps,
          ),
          row,
        );
      case 'question':
        final questionId = row['questionId'] as String? ?? '';
        final questions = [
          for (final q in (row['questions'] as List? ?? const []))
            if (q is Map) QuestionItem.fromJson(Map<String, dynamic>.from(q)),
        ];
        final answered = row['answered'] == true;
        final existing = loaded.lastWhereOrNull(
          (m) => m.type == MessageType.question && m.questionId == questionId,
        );
        if (existing != null && existing.answered && !answered) break;
        if (existing != null) loaded.remove(existing);
        final rawEmail = row['emailPreview'];
        add(
          ChatMessage.question(
            questionId: questionId,
            questions: questions,
            emailPreview: rawEmail is Map
                ? rawEmail.map((k, v) => MapEntry(k.toString(), '$v'))
                : null,
            answers: (row['answers'] as Map?)?.map(
              (k, v) => MapEntry(k.toString(), '$v'),
            ),
            asyncQuestion: row['asyncQuestion'] == true,
          )..answered = answered,
          row,
        );
      case 'memory':
        final memory = MemoryCard.fromJson(row);
        if (memory == null) break;
        final entryId = row['entryId'] as String?;
        loaded.removeWhere(
          (m) =>
              m.type == MessageType.memory &&
              entryId != null &&
              m.entryId == entryId,
        );
        add(ChatMessage.memory(memory, entryId: entryId), row);
      case 'computer_access':
        final request = ComputerAccessRequest.fromJson({
          if (row['computerAccess'] is Map) ...row['computerAccess'] as Map,
          if (row['sessionId'] is String) 'sessionId': row['sessionId'],
          if (row['questionId'] is String) 'requestId': row['questionId'],
        });
        if (request == null) break;
        final status =
            row['status'] as String? ??
            row['decision'] as String? ??
            request.status;
        final existing = loaded.lastWhereOrNull(
          (m) =>
              m.type == MessageType.computerAccess &&
              m.questionId == request.requestId,
        );
        if (existing != null) {
          existing.toolInput?['status'] = status;
          existing.answered = status != 'pending';
        } else {
          add(ChatMessage.computerAccess(request.withStatus(status)), row);
        }
      case 'run_boundary':
        add(ChatMessage.runBoundary(row), row);
    }
  }
  return loaded;
}

({String label, String scope})? _decodeSecret(String json) {
  try {
    final metadata = Map<String, dynamic>.from(jsonDecode(json) as Map);
    return (
      label: metadata['label'] as String? ?? 'Secret',
      scope: metadata['scope'] as String? ?? 'session',
    );
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}

ChatMessage? _assistantMessage(Map<String, dynamic> row, String content) {
  if (row['thinking'] == true) {
    return ChatMessage.thinking()
      ..textContent = content
      ..thinkingTokens = (row['thinkingTokens'] as num?)?.toInt() ?? 0
      ..thinkingDurationMs = (row['thinkingDurationMs'] as num?)?.toInt() ?? 0
      ..uuid = row['uuid'] as String?
      ..parentToolUseId = row['parentToolUseId'] as String?;
  }
  if (content.isEmpty) return null;
  if (row['toolSummary'] == true) {
    return ChatMessage.toolSummary(
      summary: content,
      precedingToolUseIds: [
        for (final id in (row['precedingToolUseIds'] as List? ?? const []))
          '$id',
      ],
      parentToolUseId: row['parentToolUseId'] as String?,
      uuid: row['uuid'] as String?,
    );
  }
  final compact = _compactBoundary.firstMatch(content);
  if (compact != null) {
    return ChatMessage.compactBoundary(
      trigger: compact.group(2) ?? 'auto',
      preTokens: int.tryParse(compact.group(1)!) ?? 0,
    );
  }
  // Sign-ins and session markers need the open chat's state; skip them.
  if (_bracketMarker.hasMatch(content)) return null;
  final task = _taskStatus.firstMatch(content);
  if (task != null) {
    return _notice(task.group(2) ?? '', task.group(1) ?? 'completed');
  }
  if (_serverRestart.hasMatch(content)) {
    return _notice(content.substring(1, content.length - 1), 'restarted');
  }
  final cleaned = content
      .replaceAll(systemNoiseRegex, '')
      .replaceAll(_taskNotification, '')
      .trim();
  if (cleaned.isEmpty) return null;
  return ChatMessage.assistantText('')
    ..textContent = cleaned
    ..uuid = row['uuid'] as String?
    ..messagePhase = row['messagePhase'] as String?
    ..parentToolUseId = row['parentToolUseId'] as String?;
}

ChatMessage _notice(String text, String status) => ChatMessage(
  id: 'notice_${DateTime.now().microsecondsSinceEpoch}',
  sender: MessageSender.system,
  type: MessageType.taskNotification,
  timestamp: DateTime.now(),
  textContent: text,
  toolName: status,
);

/// Shows a subagent's, workflow's or background task's state on the tool
/// card that started it.
void _applyTaskState(
  Map<String, dynamic> row,
  String content,
  ChatMessage? Function(String toolUseId) toolCard,
) {
  final kind = row['taskKind']?.toString() ?? 'background';
  if (kind == 'claude_task') return;
  final taskId = row['taskId']?.toString() ?? '';
  final card = toolCard(
    row['originToolUseId']?.toString() ?? row['toolUseId']?.toString() ?? '',
  );
  if (card == null || taskId.isEmpty) return;
  final workflow = row['workflowState'];
  final status = kind == 'workflow' && workflow is Map
      ? (workflow['status'] ?? row['status'] ?? 'running').toString()
      : row['status']?.toString() ?? 'running';
  final active =
      status == 'pending' || status == 'running' || status == 'paused';
  card
    ..toolStreaming = active
    ..isBackgrounded = active && row['isBackgrounded'] == true
    ..backgroundTaskId = taskId;
  card.toolInput?['_task_id'] = taskId;
  card.toolInput?['_task_status'] = status;
  if (kind == 'workflow' && workflow is Map) {
    card.toolInput?['_workflow_state'] = Map<String, dynamic>.from(workflow);
  }
  final description =
      row['taskDescription']?.toString() ?? row['taskSubject']?.toString();
  if (description != null && description.isNotEmpty) {
    card.toolInput?['description'] = description;
  }
  if (row['progressSummary'] != null) {
    card.toolInput?['_progress_summary'] = row['progressSummary'];
  }
  if (row['lastToolName'] != null) {
    card.toolInput?['_last_tool_name'] = row['lastToolName'];
  }
  if (!active && content.isNotEmpty) card.toolOutput ??= content;
}

extension<T> on List<T> {
  T? lastWhereOrNull(bool Function(T) test) {
    for (var i = length - 1; i >= 0; i--) {
      if (test(this[i])) return this[i];
    }
    return null;
  }
}
