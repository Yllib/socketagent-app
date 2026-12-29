import 'running_task_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:google_fonts/google_fonts.dart';
import '../models/message.dart';
import '../services/socketagent_link_router.dart';
import 'tool_output_block.dart';
import 'message_bubble.dart';
import 'speak_card.dart';
import 'file_card.dart';
import 'reminder_card.dart';
import 'scroll_passthrough.dart';
import 'thinking_card.dart';
import 'inline_chat_images.dart';
import 'markdown_blocks.dart';
import 'message_timestamp.dart';
import '../config/app_palette.dart';
import 'second_ticker.dart';
import 'session_header_parts.dart' show shortModelName;

class SubAgentCard extends StatefulWidget {
  final ChatMessage message;
  final List<ChatMessage> childMessages;
  final bool isRunning;
  final GlobalKey? scrollKey;
  final bool greenTheme; // completion card styling
  final String? sourceServerId;
  final ValueChanged<String>? onReadAloud;

  /// Moves this running subagent to the background.
  final VoidCallback? onBackground;

  /// Stops this running subagent, by its tool use id. The menu hides when
  /// neither callback applies.
  final ValueChanged<String>? onStopTask;

  /// Open state owned by the parent, so it survives this widget being
  /// remounted. Null keeps the state local.
  final bool? expanded;
  final ValueChanged<bool>? onExpandedChanged;

  const SubAgentCard({
    super.key,
    required this.message,
    required this.childMessages,
    required this.isRunning,
    this.scrollKey,
    this.greenTheme = false,
    this.sourceServerId,
    this.onReadAloud,
    this.onBackground,
    this.onStopTask,
    this.expanded,
    this.onExpandedChanged,
  });

  @override
  State<SubAgentCard> createState() => _SubAgentCardState();
}

class _SubAgentCardState extends State<SubAgentCard> {
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _expanded = widget.expanded ?? false;
  }

  @override
  void didUpdateWidget(covariant SubAgentCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expanded != null) _expanded = widget.expanded!;
  }

  void _toggleExpanded() {
    final next = !_expanded;
    setState(() => _expanded = next);
    widget.onExpandedChanged?.call(next);
  }

  String get _description {
    final input = widget.message.toolInput;
    if (input == null) return 'Sub agent task';
    return input['description'] as String? ?? 'Sub agent task';
  }

  String get _agentType {
    final input = widget.message.toolInput;
    if (input == null) return '';
    return input['subagent_type'] as String? ?? '';
  }

  String get _model => switch (widget.message.toolInput?['model']) {
    final String model when model.isNotEmpty => shortModelName(model),
    _ => '',
  };

  String get _prompt {
    final input = widget.message.toolInput;
    if (input == null) return '';
    return input['prompt'] as String? ?? '';
  }

  String get _resultOutput {
    return widget.message.toolOutput ?? '';
  }

  String get _taskStatus {
    return widget.message.toolInput?['_task_status']?.toString() ??
        (widget.isRunning ? 'running' : 'completed');
  }

  bool get _isDelegatedResponse =>
      widget.message.toolInput?['_delegated_response'] == true;

  String get _progressSummary {
    return widget.message.toolInput?['_progress_summary']?.toString() ?? '';
  }

  String get _lastToolName {
    return widget.message.toolInput?['_last_tool_name']?.toString() ?? '';
  }

  Map<String, dynamic> get _taskUsage {
    final raw = widget.message.toolInput?['_task_usage'];
    return raw is Map ? Map<String, dynamic>.from(raw) : const {};
  }

  String get _activityDetail {
    final parts = <String>[];
    if (_progressSummary.isNotEmpty) {
      parts.add(_progressSummary);
    } else if (_lastToolName.isNotEmpty) {
      parts.add('Using $_lastToolName');
    }
    final durationMs =
        (_taskUsage['durationMs'] as num?)?.toInt() ??
        (_taskUsage['duration_ms'] as num?)?.toInt() ??
        0;
    final totalTokens =
        (_taskUsage['totalTokens'] as num?)?.toInt() ??
        (_taskUsage['total_tokens'] as num?)?.toInt() ??
        0;
    final metrics = <String>[];
    if (durationMs > 0) metrics.add('${(durationMs / 1000).round()}s');
    if (totalTokens > 0) metrics.add('$totalTokens tokens');
    if (metrics.isNotEmpty) parts.add(metrics.join(' · '));
    return parts.join('  •  ');
  }

  @override
  Widget build(BuildContext context) {
    final isDone = !widget.isRunning;
    final hasChildren = widget.childMessages.isNotEmpty;
    final hasPrompt = _prompt.isNotEmpty;
    final hasResult = _resultOutput.isNotEmpty;
    final hasExpandableContent = hasChildren || hasPrompt || hasResult;
    final green = widget.greenTheme;
    final failed = _taskStatus == 'failed' || _taskStatus == 'errored';
    final stopped = _taskStatus == 'stopped' || _taskStatus == 'interrupted';
    final accentColor = failed
        ? context.palette.red
        : stopped
        ? context.palette.yellow
        : green || isDone
        ? context.palette.green
        : context.palette.blue;
    final statusLabel = widget.isRunning
        ? 'Sub Agent'
        : failed
        ? _isDelegatedResponse
              ? 'Subagent failed'
              : 'Failed'
        : stopped
        ? _isDelegatedResponse
              ? 'Subagent stopped'
              : 'Stopped'
        : _isDelegatedResponse
        ? 'Subagent response'
        : 'Completed';

    return Container(
      key: widget.scrollKey,
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: widget.isRunning
              ? accentColor.withAlpha(100)
              : green
              ? context.palette.green.withAlpha(60)
              : context.palette.border,
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          InkWell(
            onTap: isDone && hasExpandableContent ? _toggleExpanded : null,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        failed
                            ? Icons.error_outline
                            : stopped
                            ? Icons.stop_circle_outlined
                            : isDone
                            ? Icons.check_circle
                            : Icons.account_tree,
                        size: 16,
                        color: accentColor,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        statusLabel,
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: accentColor,
                        ),
                      ),
                      Expanded(
                        child: Row(
                          children: [
                            if (_agentType.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              // Gives way first when the line is full.
                              Flexible(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: context.palette.green.withAlpha(25),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    _agentType,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.jetBrainsMono(
                                      fontSize: 9,
                                      fontWeight: FontWeight.bold,
                                      color: context.palette.green,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                            if (_model.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Text(
                                _model,
                                style: GoogleFonts.jetBrainsMono(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: context.palette.text,
                                ),
                              ),
                            ],
                            const SizedBox(width: 8),
                          ],
                        ),
                      ),
                      if (widget.isRunning) ...[
                        if ((widget.message.toolUseId ?? '')
                            case final toolUseId
                            when toolUseId.isNotEmpty &&
                                ((widget.onBackground != null &&
                                        !widget.message.isBackgrounded) ||
                                    widget.onStopTask != null))
                          RunningTaskMenu(
                            onBackground: widget.message.isBackgrounded
                                ? null
                                : widget.onBackground,
                            onStop: widget.onStopTask != null
                                ? () => widget.onStopTask!(toolUseId)
                                : null,
                          ),
                        if (widget.message.toolElapsedSeconds > 0)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Text(
                              '${widget.message.toolElapsedSeconds.toStringAsFixed(0)}s',
                              style: GoogleFonts.jetBrainsMono(
                                fontSize: 10,
                                color: context.palette.textMuted,
                              ),
                            ),
                          ),
                        RunningIndicator(
                          size: 14,
                          strokeWidth: 2,
                          color: context.palette.blue,
                        ),
                      ] else if (hasExpandableContent)
                        Icon(
                          _expanded ? Icons.expand_less : Icons.expand_more,
                          size: 18,
                          color: context.palette.textMuted,
                        )
                      else
                        Icon(
                          Icons.check,
                          size: 16,
                          color: context.palette.textMuted,
                        ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 24, top: 3),
                    child: Text(
                      _description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.jetBrainsMono(
                        fontSize: 11,
                        color: context.palette.text,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_activityDetail.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(36, 0, 12, 8),
              child: Text(
                _activityDetail,
                style: GoogleFonts.jetBrainsMono(
                  fontSize: 10,
                  color: context.palette.textSecondary,
                  height: 1.35,
                ),
                maxLines: widget.isRunning ? 2 : 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          // Response section (always visible when completed with result)
          if (isDone && hasResult && !_expanded)
            Container(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Text(
                _resultOutput,
                style: GoogleFonts.jetBrainsMono(
                  fontSize: 10,
                  color: context.palette.text,
                  height: 1.4,
                ),
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          // Expanded content (prompt + child messages)
          if (_expanded && hasExpandableContent) ...[
            Container(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: context.palette.border, width: 1),
                ),
              ),
              constraints: const BoxConstraints(maxHeight: 400),
              child: ScrollPassthrough(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Prompt
                      if (hasPrompt)
                        _buildSection(
                          label: 'PROMPT',
                          labelColor: context.palette.blue,
                          content: _prompt,
                        ),
                      if (hasResult)
                        _buildSection(
                          label: _isDelegatedResponse ? 'RESPONSE' : 'RESULT',
                          labelColor: accentColor,
                          content: _resultOutput,
                        ),
                      // Child messages
                      ...widget.childMessages.map(
                        (child) => _buildChildMessage(child),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSection({
    required String label,
    required Color labelColor,
    required String content,
  }) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: context.palette.border, width: 1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 9,
              fontWeight: FontWeight.w600,
              color: labelColor,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 4),
          MarkdownSelectionArea(
            child: MarkdownBody(
              data: content,
              inlineSyntaxes: SocketAgentLinkRouter.inlineSyntaxes,
              imageBuilder: (uri, title, alt) => buildChatMarkdownImage(
                uri,
                title,
                alt,
                widget.sourceServerId,
              ),
              blockSyntaxes: const [ChatCompareSyntax()],
              builders: {
                'socketagent-compare': ChatCompareBuilder(
                  widget.sourceServerId,
                ),
                'pre': CodeBlockBuilder(
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 10,
                    color: context.palette.text,
                  ),
                  padding: const EdgeInsets.all(8),
                  background: context.palette.panelLow,
                ),
              },
              onTapLink: (text, href, title) {
                SocketAgentLinkRouter.open(
                  context,
                  href,
                  sourceServerId: widget.sourceServerId,
                );
              },
              styleSheet: MarkdownStyleSheet(
                p: GoogleFonts.jetBrainsMono(
                  fontSize: 10,
                  color: context.palette.text,
                  height: 1.4,
                ),
                code: GoogleFonts.jetBrainsMono(
                  fontSize: 10,
                  color: context.palette.pink,
                  backgroundColor: context.palette.panelLow,
                ),
                codeblockDecoration: BoxDecoration(
                  color: context.palette.panelLow,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChildMessage(ChatMessage msg) {
    final content = _buildChildContent(msg);
    if (msg.type == MessageType.text || content is SizedBox) return content;
    return TimestampedChatCard(
      id: msg.id,
      timestamp: msg.timestamp,
      child: content,
    );
  }

  Widget _buildChildContent(ChatMessage msg) {
    switch (msg.type) {
      case MessageType.text:
        return MessageBubble(
          message: msg,
          sourceServerId: widget.sourceServerId,
          onReadAloud: widget.onReadAloud,
        );
      case MessageType.toolCall:
        if (msg.toolName == 'Speak') return SpeakCard(message: msg);
        if (msg.toolName == 'SendFile') return FileCard(message: msg);
        if (msg.toolName == 'ScheduleReminder') {
          return ReminderCard(message: msg);
        }
        return ToolOutputBlock(message: msg);
      case MessageType.toolResult:
        return ToolOutputBlock(message: msg);
      case MessageType.thinking:
        return ThinkingCard(message: msg);
      default:
        if (msg.textContent.isNotEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Text(
              msg.textContent,
              style: TextStyle(
                fontSize: 12,
                color: context.palette.textSecondary,
              ),
            ),
          );
        }
        return const SizedBox.shrink();
    }
  }
}
