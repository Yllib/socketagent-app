import 'running_task_menu.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../models/message.dart';
import '../services/chat_provider.dart';
import '../util/line_diff.dart';
import 'bash_command_view.dart';
import 'copy_button.dart';
import 'scroll_passthrough.dart';
import 'structured_data_view.dart';
import 'zoomable_image.dart';
import '../config/app_palette.dart';
import 'second_ticker.dart';

bool _isStructuredToolContent(dynamic value) {
  if (value is List) {
    return value.isNotEmpty && value.every(_isStructuredToolContent);
  }
  if (value is! Map) return false;
  final type = value['type']?.toString();
  if (type == 'input_text' || type == 'output_text' || type == 'text') {
    return true;
  }
  if (value['content'] is List &&
      (value['content'] as List).isNotEmpty &&
      (value['content'] as List).every(_isStructuredToolContent)) {
    const mcpEnvelopeKeys = {
      'content',
      'structuredContent',
      '_meta',
      'isError',
    };
    if (value.keys.every(mcpEnvelopeKeys.contains)) return true;
  }
  const execEnvelopeKeys = {
    'chunk_id',
    'session_id',
    'exit_code',
    'wall_time_seconds',
    'original_token_count',
  };
  return value.containsKey('output') &&
      value.keys.any(execEnvelopeKeys.contains);
}

List<String> _structuredToolContentText(dynamic value, [int depth = 0]) {
  if (value == null || depth > 4) return const [];
  if (value is List) {
    return value
        .expand((item) => _structuredToolContentText(item, depth + 1))
        .toList();
  }
  if (value is String) {
    final trimmed = value.trim();
    if ((trimmed.startsWith('{') && trimmed.endsWith('}')) ||
        (trimmed.startsWith('[') && trimmed.endsWith(']'))) {
      try {
        final decoded = jsonDecode(trimmed);
        if (_isStructuredToolContent(decoded)) {
          return _structuredToolContentText(decoded, depth + 1);
        }
      } catch (_) {
        // Keep ordinary text that merely resembles JSON.
      }
    }
    return value.isEmpty ? const [] : [value];
  }
  if (value is! Map) return [value.toString()];

  const execEnvelopeKeys = {
    'chunk_id',
    'session_id',
    'exit_code',
    'wall_time_seconds',
    'original_token_count',
  };
  final isExecEnvelope =
      value.containsKey('output') && value.keys.any(execEnvelopeKeys.contains);
  if (isExecEnvelope) {
    final output = value['output'];
    if (output == null || output == '') return const [];
    return output is String
        ? [output]
        : [const JsonEncoder.withIndent('  ').convert(output)];
  }
  if (value['text'] is String) {
    return _structuredToolContentText(value['text'], depth + 1);
  }
  if (value['content'] != null) {
    final content = _structuredToolContentText(value['content'], depth + 1);
    final data = _unrepeatedData(content, value['structuredContent']);
    if (data != null) {
      return [...content, const JsonEncoder.withIndent('  ').convert(data)];
    }
    if (content.isNotEmpty) return content;
  }
  return [const JsonEncoder.withIndent('  ').convert(value)];
}

/// An MCP result's `structuredContent`, or null when the tool sent none or
/// its text is only that same data written out as JSON.
Object? _unrepeatedData(List<String> content, Object? data) {
  if (data == null) return null;
  final written = decodeJsonDocument(content.join('\n'));
  return written != null && _sameJson(written, data) ? null : data;
}

bool _sameJson(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((key) => b.containsKey(key) && _sameJson(a[key], b[key]));
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var index = 0; index < a.length; index++) {
      if (!_sameJson(a[index], b[index])) return false;
    }
    return true;
  }
  return a == b;
}

/// An MCP tool result split into the text the tool wrote and the data it
/// returned beside it. Many tools write one line such as a count and put the
/// records themselves in the data.
typedef McpToolResult = ({String text, Object data});

/// Reads [raw] as an MCP call result that carries data. Returns null for
/// anything else, including a result whose text already is that data.
McpToolResult? parseMcpToolResult(String raw) {
  final decoded = decodeJsonDocument(raw);
  if (decoded is! Map || !_isStructuredToolContent(decoded)) return null;
  final content = _structuredToolContentText(decoded['content'], 1);
  final data = _unrepeatedData(content, decoded['structuredContent']);
  if (data == null) return null;
  return (text: content.join('\n').trim(), data: data);
}

/// Converts Codex dynamic-tool content blocks into the readable text the tool
/// actually returned, followed by any data an MCP tool returned beside its
/// text. Plain JSON produced by the user's command is preserved.
String normalizeStructuredToolOutput(String raw) {
  final trimmed = raw.trim();
  if (!((trimmed.startsWith('{') && trimmed.endsWith('}')) ||
      (trimmed.startsWith('[') && trimmed.endsWith(']')))) {
    return raw;
  }
  try {
    final decoded = jsonDecode(trimmed);
    if (!_isStructuredToolContent(decoded)) return raw;
    final blocks = _structuredToolContentText(decoded)
        .map((block) => block.trimRight())
        .where((block) => block.trim().isNotEmpty)
        .toList();
    return blocks.isEmpty ? raw : blocks.join('\n');
  } catch (_) {
    return raw;
  }
}

class _DiffStats {
  final int added;
  final int removed;

  const _DiffStats({required this.added, required this.removed});

  bool get hasChanges => added > 0 || removed > 0;
}

class ToolOutputBlock extends StatefulWidget {
  final ChatMessage message;
  final bool greenTheme;
  final int collapseSignal;
  final bool? expanded;
  final void Function(bool expanded, {required bool hasImage})?
  onExpansionChanged;
  final ValueChanged<bool>? onImageInspectionChanged;

  /// Renders the header row alone, for the copy the chat pins over the top
  /// of the viewport while the card's own header is scrolled away.
  final bool headerOnly;

  /// Moves this card's running Bash command to the background, by its
  /// tool use id. Null hides the menu, as when the server cannot do it.
  final ValueChanged<String>? onBackgroundTask;

  const ToolOutputBlock({
    super.key,
    required this.message,
    this.greenTheme = false,
    this.collapseSignal = 0,
    this.expanded,
    this.onExpansionChanged,
    this.onImageInspectionChanged,
    this.onBackgroundTask,
    this.headerOnly = false,
  });

  @override
  State<ToolOutputBlock> createState() => _ToolOutputBlockState();
}

class _ToolOutputBlockState extends State<ToolOutputBlock> {
  bool _expanded = false;
  // Showing the command's full output instead of what the agent saw.
  bool _showFullOutput = false;
  // Drives the output pane's draggable scrollbar. A block shows one output
  // pane at a time, so one controller is enough.
  final _outputScroll = ScrollController();
  String? _cachedImageData;
  Uint8List? _cachedImageBytes;
  MemoryImage? _cachedImageProvider;

  bool get _isBash => widget.message.toolName == 'Bash';
  bool get _isEditTool => widget.message.toolName == 'Edit';
  bool get _isApplyPatchTool => widget.message.toolName == 'ApplyPatch';
  bool get _isWriteTool => widget.message.toolName == 'Write';
  bool get _isTaskOutput => widget.message.toolName == 'TaskOutput';
  bool get _hasImage =>
      widget.message.toolImageData != null &&
      widget.message.toolImageData!.isNotEmpty;
  bool get _hasPendingImage =>
      widget.message.toolImageFilePath != null &&
      widget.message.toolImageFilePath!.isNotEmpty;
  bool get _isImageCard => _hasImage || _hasPendingImage;
  Map<String, dynamic> get _visibleToolInput {
    final input = widget.message.toolInput;
    if (input == null) return const {};
    return Map<String, dynamic>.fromEntries(
      input.entries.where((entry) => !entry.key.startsWith('_')),
    );
  }

  Uint8List? get _inlineImageBytes {
    final imageData = widget.message.toolImageData;
    if (imageData == null || imageData.isEmpty) return null;
    if (_cachedImageData != imageData || _cachedImageBytes == null) {
      final bytes = base64Decode(imageData);
      _cachedImageData = imageData;
      _cachedImageBytes = bytes;
      _cachedImageProvider = MemoryImage(bytes);
    }
    return _cachedImageBytes;
  }

  MemoryImage? get _inlineImageProvider {
    _inlineImageBytes;
    return _cachedImageProvider;
  }

  @override
  void initState() {
    super.initState();
    _expanded = widget.expanded ?? false;
  }

  @override
  void dispose() {
    _outputScroll.dispose();
    super.dispose();
  }

  void _toggleExpanded() {
    final nextExpanded = !_expanded;
    setState(() => _expanded = nextExpanded);
    widget.onExpansionChanged?.call(nextExpanded, hasImage: _isImageCard);
  }

  @override
  void didUpdateWidget(covariant ToolOutputBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expanded != null && widget.expanded != _expanded) {
      _expanded = widget.expanded!;
    }
    if (widget.collapseSignal != oldWidget.collapseSignal && _expanded) {
      _expanded = false;
    }
  }

  /// Parse TaskOutput XML-like result into structured fields
  Map<String, String>? get _parsedTaskOutput {
    if (!_isTaskOutput) return null;
    final raw = widget.message.toolOutput;
    if (raw == null || raw.isEmpty) return null;
    final result = <String, String>{};
    for (final tag in [
      'retrieval_status',
      'task_id',
      'task_type',
      'status',
      'exit_code',
    ]) {
      final match = RegExp('<$tag>(.*?)</$tag>', dotAll: true).firstMatch(raw);
      if (match != null) result[tag] = match.group(1)!.trim();
    }
    // Extract <output> content
    final outputMatch = RegExp(
      r'<output>(.*?)</output>',
      dotAll: true,
    ).firstMatch(raw);
    if (outputMatch != null) result['output'] = outputMatch.group(1)!.trim();
    return result.isEmpty ? null : result;
  }

  String get _toolDescription {
    final input = widget.message.toolInput;
    if (input == null) return '';
    if (input.containsKey('command')) return input['command'] as String? ?? '';
    if (input.containsKey('file_path')) {
      return input['file_path'] as String? ?? '';
    }
    if (input.containsKey('pattern')) return input['pattern'] as String? ?? '';
    if (input.containsKey('query')) return input['query'] as String? ?? '';
    if (input.containsKey('task_id')) {
      final taskDesc = input['_taskDescription'] as String?;
      if (taskDesc != null) return taskDesc;
      final taskId = input['task_id'] as String? ?? '';
      final timeout = input['timeout'] as num?;
      final blocking = input['block'] == true;
      final parts = <String>[taskId];
      if (blocking && timeout != null) {
        parts.add('${(timeout / 1000).round()}s timeout');
      }
      return parts.join(' · ');
    }
    return '';
  }

  String get _bashCommand =>
      widget.message.toolInput?['command'] as String? ?? '';

  /// Short single-line summary for Bash header when collapsed
  String get _bashSummary {
    final input = widget.message.toolInput;
    if (input == null) return '';
    // Use description if available, otherwise first segment of command
    final desc = input['description'] as String?;
    if (desc != null && desc.isNotEmpty) {
      // Some harnesses repeat the exact wrapped command as the description.
      // Treat that as a command, not as a human-readable summary.
      if (desc == input['command'] ||
          RegExp(r'(?:^|/)\b(?:bash|sh)\s+-[A-Za-z]*c').hasMatch(desc)) {
        return shellCommandSummary(desc);
      }
      return desc;
    }
    return shellCommandSummary(input['command'] as String? ?? '');
  }

  // A card rebuilds on every chat update, usually while collapsed. Parsing
  // its output and diffing its edit run once per change, not once per build.
  String? _normalizedFrom;
  String? _normalized;
  ({String filePath, String oldStr, String newStr})? _editDiffFrom;
  String? _editDiffText;
  String? _diffStatsFrom;
  _DiffStats? _diffStatsValue;

  String _normalizedOutput(String raw) {
    if (!identical(raw, _normalizedFrom)) {
      _normalizedFrom = raw;
      _normalized = normalizeStructuredToolOutput(raw);
    }
    return _normalized!;
  }

  _DiffStats? _cachedDiffStats(String diff) {
    if (!identical(diff, _diffStatsFrom)) {
      _diffStatsFrom = diff;
      _diffStatsValue = _diffStats(diff);
    }
    return _diffStatsValue;
  }

  String? get _editDiff {
    if (!_isEditTool) return null;
    final input = widget.message.toolInput;
    if (input == null) return null;
    final filePath = input['file_path'] as String? ?? '';
    final oldStr = input['old_string'] as String? ?? '';
    final newStr = input['new_string'] as String? ?? '';
    if (oldStr.isEmpty && newStr.isEmpty) return null;
    final from = (filePath: filePath, oldStr: oldStr, newStr: newStr);
    if (from != _editDiffFrom) {
      _editDiffFrom = from;
      _editDiffText = _buildEditDiff(filePath, oldStr, newStr);
    }
    return _editDiffText;
  }

  String _buildEditDiff(String filePath, String oldStr, String newStr) {
    final buf = StringBuffer();
    if (filePath.isNotEmpty) {
      buf.writeln('--- $filePath');
      buf.writeln('+++ $filePath');
    }
    for (final line in lineDiff(oldStr, newStr)) {
      final prefix = switch (line.op) {
        DiffOp.same => ' ',
        DiffOp.removed => '-',
        DiffOp.added => '+',
      };
      buf.writeln('$prefix ${line.text}');
    }
    return buf.toString().trimRight();
  }

  @override
  Widget build(BuildContext context) {
    final rawToolName = widget.message.toolName ?? 'Tool';
    final parsed = _parsedTaskOutput;
    final taskStatus = parsed?['retrieval_status'] ?? parsed?['status'];
    final toolName = _isTaskOutput
        ? (widget.message.toolInput?['block'] == true
              ? 'Waiting'
              : 'Checking Task')
        : rawToolName;
    final rawOutput = widget.message.toolOutput;
    final output = rawOutput == null ? null : _normalizedOutput(rawOutput);
    final gotResult = rawOutput != null;
    final hasOutput = output != null && output.isNotEmpty;
    final isStreaming = widget.message.toolStreaming;
    final elapsed = widget.message.toolElapsedSeconds;
    final editDiff = _editDiff;
    final patchDiff = _isApplyPatchTool && hasOutput ? output : null;
    final diffSource = patchDiff ?? editDiff;
    final diffStats = diffSource == null ? null : _cachedDiffStats(diffSource);

    final accentColor = widget.greenTheme ? context.palette.green : _toolAccent;
    final showBody = _expanded && !widget.headerOnly;

    // Always expandable if there's content to show
    final writeContent = _isWriteTool
        ? (widget.message.toolInput?['content'] as String?)
        : null;
    final hasExpandableContent =
        _isBash ||
        _isWriteTool ||
        _visibleToolInput.isNotEmpty ||
        hasOutput ||
        editDiff != null ||
        patchDiff != null ||
        _hasImage;
    final isBg = widget.message.isBackgrounded;
    final toolUseId = widget.message.toolUseId;
    final onBackground = widget.onBackgroundTask;
    final canBackground =
        onBackground != null &&
        _isBash &&
        !isBg &&
        !(gotResult && !isStreaming) &&
        toolUseId != null &&
        toolUseId.isNotEmpty;

    return Container(
      margin: widget.headerOnly
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: isBg ? context.palette.panelHigh : context.palette.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isBg ? accentColor.withAlpha(120) : context.palette.border,
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          InkWell(
            onTap: _toggleExpanded,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                // An expanded card shows its whole summary, so the icons
                // stay on the first line while the text wraps below it.
                crossAxisAlignment: showBody
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  Icon(_toolIcon(rawToolName), size: 16, color: accentColor),
                  const SizedBox(width: 8),
                  Text(
                    toolName,
                    style: GoogleFonts.jetBrainsMono(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: accentColor,
                    ),
                  ),
                  if (isBg) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: context.palette.yellow.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        'BG',
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                          color: context.palette.yellow,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 8),
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(top: showBody ? 1 : 0),
                      child: Text(
                        _isBash ? _bashSummary : _toolDescription,
                        key: const ValueKey('tool-card-summary'),
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 11,
                          color: context.palette.textSecondary,
                        ),
                        maxLines: showBody ? null : 1,
                        overflow: showBody ? null : TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  // TaskOutput status badge
                  if (_isTaskOutput && taskStatus != null) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: _taskStatusColor(taskStatus).withAlpha(30),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        taskStatus,
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                          color: _taskStatusColor(taskStatus),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  if (_isImageCard && !_expanded) ...[
                    Icon(Icons.image, size: 14, color: context.palette.green),
                    const SizedBox(width: 4),
                  ],
                  if (diffStats != null && !_expanded) ...[
                    _buildDiffStatBadges(diffStats),
                    const SizedBox(width: 6),
                  ],
                  if (hasExpandableContent && gotResult && !isStreaming)
                    Icon(
                      _expanded ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                      color: context.palette.textMuted,
                    )
                  else if (gotResult && !isStreaming)
                    Icon(
                      Icons.check,
                      size: 16,
                      color: context.palette.textMuted,
                    )
                  else ...[
                    if (canBackground)
                      RunningTaskMenu(
                        onBackground: () => onBackground(toolUseId),
                      ),
                    if (elapsed > 0)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Text(
                          '${elapsed.toStringAsFixed(0)}s',
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: 10,
                            color: context.palette.textMuted,
                          ),
                        ),
                      ),
                    RunningIndicator(
                      size: 14,
                      strokeWidth: 2,
                      color: accentColor,
                    ),
                  ],
                ],
              ),
            ),
          ),
          // Bash: show formatted command + output when expanded
          if (_isBash && showBody) ...[
            Container(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: context.palette.border, width: 1),
                ),
              ),
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.message.toolInput?['cwd']
                          ?.toString()
                          .trim()
                          .isNotEmpty ==
                      true) ...[
                    Text(
                      widget.message.toolInput!['cwd'].toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.jetBrainsMono(
                        fontSize: 9.5,
                        color: context.palette.textMuted,
                      ),
                    ),
                    const SizedBox(height: 7),
                  ],
                  BashCommandView(command: _bashCommand),
                ],
              ),
            ),
            if (_showFullOutput && widget.message.fullOutputBytes != null)
              _buildFullOutput()
            else if (hasOutput)
              _buildOutputContainer(output)
            else if (gotResult && !isStreaming)
              _buildOutputContainer('(no output)', muted: true),
            if (widget.message.fullOutputBytes != null && !isStreaming)
              _buildFullOutputToggle(),
          ],
          // Diff view for Edit tool
          if (_isEditTool && editDiff != null && showBody)
            _withCopyButton(
              widget.message.toolInput?['new_string'] as String? ?? '',
              Container(
                constraints: const BoxConstraints(maxHeight: 300),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(color: context.palette.border, width: 1),
                  ),
                ),
                child: ScrollPassthrough(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(8),
                    child: _buildDiffView(editDiff),
                  ),
                ),
              ),
            ),
          // Unified diff view for Codex ApplyPatch/file_change output
          if (_isApplyPatchTool && patchDiff != null && showBody)
            Container(
              constraints: const BoxConstraints(maxHeight: 300),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: context.palette.border, width: 1),
                ),
              ),
              child: ScrollPassthrough(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(8),
                  child: _buildDiffView(patchDiff),
                ),
              ),
            ),
          // Write: show file content when expanded
          if (_isWriteTool && writeContent != null && showBody)
            _buildWriteContent(writeContent),
          // TaskOutput: show parsed content
          if (_isTaskOutput && hasOutput && showBody) _buildTaskOutputContent(),
          // Regular output (for non-Bash, non-Edit, non-TaskOutput, non-Write tools)
          if (!_isBash &&
              !_isEditTool &&
              !_isApplyPatchTool &&
              !_isWriteTool &&
              !_isTaskOutput &&
              showBody) ...[
            if (_visibleToolInput.isNotEmpty)
              _buildStructuredInputContainer(_visibleToolInput),
            if (hasOutput) _buildOutputContainer(output),
          ],
          // Inline image (visible when expanded)
          if (_hasImage && showBody) _buildInlineImage(),
          // Placeholder for images loading from history
          if (showBody &&
              widget.message.toolImageFilePath != null &&
              widget.message.toolImageFilePath!.isNotEmpty &&
              !_hasImage)
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: context.palette.border, width: 1),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RunningIndicator(
                    size: 14,
                    strokeWidth: 2,
                    color: context.palette.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Loading image...',
                    style: GoogleFonts.jetBrainsMono(
                      fontSize: 11,
                      color: context.palette.textMuted,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Color _taskStatusColor(String status) {
    switch (status) {
      case 'success':
        return context.palette.green; // green
      case 'completed':
        return context.palette.green;
      case 'timeout':
        return context.palette.yellow; // yellow
      case 'running':
        return context.palette.blue; // blue
      case 'error':
        return context.palette.red; // red
      default:
        return context.palette.textSecondary; // grey
    }
  }

  Widget _buildTaskOutputContent() {
    final parsed = _parsedTaskOutput;
    if (parsed == null) return _buildOutputContainer(widget.message.toolOutput);

    final taskOutput = parsed['output'];
    final exitCode = parsed['exit_code'];
    final status = parsed['retrieval_status'] ?? parsed['status'];

    // If no meaningful content, show nothing
    if (taskOutput == null && status == null) {
      return _buildOutputContainer(widget.message.toolOutput);
    }

    final pane = Container(
      constraints: const BoxConstraints(maxHeight: 300),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: context.palette.border, width: 1),
        ),
      ),
      child: ScrollPassthrough(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (exitCode != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    'Exit code: $exitCode',
                    style: GoogleFonts.jetBrainsMono(
                      fontSize: 10,
                      color: exitCode == '0'
                          ? context.palette.green
                          : context.palette.red,
                    ),
                  ),
                ),
              if (taskOutput != null)
                SelectableText(
                  taskOutput,
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 11,
                    color: context.palette.text,
                    height: 1.4,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return _withCopyButton(taskOutput ?? '', pane);
  }

  Widget _buildInlineImage() {
    final bytes = _inlineImageBytes;
    final provider = _inlineImageProvider;
    if (bytes == null || provider == null) return const SizedBox.shrink();
    return GestureDetector(
      onTap: () => _showFullscreenImage(bytes),
      child: Container(
        constraints: const BoxConstraints(maxHeight: 300),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: context.palette.border, width: 1),
          ),
        ),
        padding: const EdgeInsets.all(8),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image(
            // The card shows at most 300 points high. Decoding a 4K
            // screenshot at full size would hold about 33 MB for it; the
            // full-screen view still decodes the original.
            image: ResizeImage(
              provider,
              width: 1600,
              height: 1600,
              policy: ResizeImagePolicy.fit,
            ),
            fit: BoxFit.contain,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
          ),
        ),
      ),
    );
  }

  void _showFullscreenImage(List<int> bytes) {
    widget.onImageInspectionChanged?.call(true);
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: EdgeInsets.zero,
        child: Stack(
          children: [
            ZoomableImage(
              child: Image.memory(
                bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
                fit: BoxFit.contain,
              ),
            ),
            Positioned(
              top: 40,
              right: 16,
              child: IconButton(
                icon: const Icon(Icons.close, color: Colors.white, size: 28),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      if (!mounted) return;
      widget.onImageInspectionChanged?.call(false);
    });
  }

  Widget _buildWriteContent(String content) {
    final lines = content.split('\n');
    final pane = Container(
      constraints: const BoxConstraints(maxHeight: 400),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: context.palette.border, width: 1),
        ),
      ),
      child: ScrollPassthrough(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Line count header
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '${lines.length} lines',
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 10,
                    color: context.palette.textMuted,
                  ),
                ),
              ),
              // File content with line numbers
              ...List.generate(lines.length, (i) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 36,
                      child: Text(
                        '${i + 1}',
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 11,
                          color: context.palette.textMuted,
                          height: 1.4,
                        ),
                        textAlign: TextAlign.right,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SelectableText(
                        lines[i],
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 11,
                          color: context.palette.green,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                );
              }),
            ],
          ),
        ),
      ),
    );
    return _withCopyButton(content, pane);
  }

  /// Overlays a copy button on the top-right corner of a text pane.
  Widget _withCopyButton(String text, Widget pane) {
    if (text.isEmpty) return pane;
    return Stack(
      children: [
        pane,
        Positioned(top: 4, right: 4, child: CopyButton(text: text)),
      ],
    );
  }

  /// Switches between the agent's output and the stored full output, which
  /// loads from the server the first time.
  Widget _buildFullOutputToggle() {
    final message = widget.message;
    final kb = ((message.fullOutputBytes ?? 0) / 1024).ceil();
    return InkWell(
      onTap: () {
        if (!_showFullOutput && message.fullOutput == null) {
          context.read<ChatProvider>().requestFullOutput(message);
        }
        setState(() => _showFullOutput = !_showFullOutput);
      },
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: context.palette.border, width: 1),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Text(
          _showFullOutput ? 'Agent output' : 'Full output, $kb KB',
          style: GoogleFonts.jetBrainsMono(
            fontSize: 11,
            color: context.palette.blue,
          ),
        ),
      ),
    );
  }

  // Laying out megabytes of text stalls the UI; copy still takes all of it.
  static const _fullOutputDisplayChars = 256 * 1024;

  Widget _buildFullOutput() {
    final message = widget.message;
    final full = message.fullOutput;
    if (full == null) {
      return _buildOutputContainer('Loading...', muted: true);
    }
    if (full.isEmpty) {
      return _buildOutputContainer(
        '(full output no longer stored)',
        muted: true,
      );
    }
    if (full.length <= _fullOutputDisplayChars) {
      return _buildOutputContainer(full);
    }
    final shown = full.substring(full.length - _fullOutputDisplayChars);
    final hiddenKb = ((full.length - shown.length) / 1024).ceil();
    return _buildOutputContainer(
      '[first $hiddenKb KB not shown, Copy takes all]\n$shown',
      copyText: full,
    );
  }

  Widget _buildOutputContainer(
    String? text, {
    bool muted = false,
    String? copyText,
  }) {
    final structured = text == null ? null : decodeJsonDocument(text);
    final pane = Container(
      // Full width, so the whole pane scrolls and not just the text's width.
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 300),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: context.palette.border, width: 1),
        ),
      ),
      child: ScrollPassthrough(
        child: RawScrollbar(
          controller: _outputScroll,
          thumbVisibility: true,
          interactive: true,
          thickness: 10,
          radius: const Radius.circular(5),
          thumbColor: context.palette.textMuted.withAlpha(140),
          // Starts below the copy button so the thumb never sits under it.
          padding: const EdgeInsets.only(top: 36, bottom: 4, right: 2),
          child: SingleChildScrollView(
            controller: _outputScroll,
            padding: const EdgeInsets.fromLTRB(8, 8, 20, 8),
            child: structured != null
                ? StructuredDataView(value: structured, accent: _toolAccent)
                : SelectableText(
                    text ?? '',
                    style: GoogleFonts.jetBrainsMono(
                      fontSize: 11,
                      color: muted
                          ? context.palette.textMuted
                          : context.palette.text,
                      height: 1.4,
                      fontStyle: muted ? FontStyle.italic : FontStyle.normal,
                    ),
                  ),
          ),
        ),
      ),
    );
    return muted ? pane : _withCopyButton(copyText ?? text ?? '', pane);
  }

  Widget _buildStructuredInputContainer(Map<String, dynamic> input) {
    return Container(
      constraints: const BoxConstraints(maxHeight: 300),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: context.palette.border, width: 1),
        ),
      ),
      child: ScrollPassthrough(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'INPUT',
                style: TextStyle(
                  color: _toolAccent,
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 7),
              StructuredDataView(value: input, accent: _toolAccent),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDiffView(String diff) {
    final lines = diff.split('\n');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: lines.map((line) {
        Color textColor;
        Color? bgColor;
        if (line.startsWith('---') ||
            line.startsWith('+++') ||
            line.startsWith('@@')) {
          textColor = context.palette.textSecondary;
          bgColor = null;
        } else if (line.startsWith('-')) {
          textColor = context.palette.red; // red
          bgColor = context.palette.red.withAlpha(20);
        } else if (line.startsWith('+')) {
          textColor = context.palette.green; // green
          bgColor = context.palette.green.withAlpha(20);
        } else {
          textColor = context.palette.text;
          bgColor = null;
        }
        return Container(
          color: bgColor,
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 1),
          child: SelectableText(
            line,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 11,
              color: textColor,
              height: 1.4,
            ),
          ),
        );
      }).toList(),
    );
  }

  _DiffStats? _diffStats(String diff) {
    var added = 0;
    var removed = 0;
    for (final line in diff.split('\n')) {
      if (line.startsWith('+++') || line.startsWith('---')) continue;
      if (line.startsWith('+')) added++;
      if (line.startsWith('-')) removed++;
    }
    final stats = _DiffStats(added: added, removed: removed);
    return stats.hasChanges ? stats : null;
  }

  Widget _buildDiffStatBadges(_DiffStats stats) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (stats.added > 0)
          Text(
            '+${stats.added}',
            style: GoogleFonts.jetBrainsMono(
              fontSize: 10,
              fontWeight: FontWeight.bold,
              color: context.palette.green,
            ),
          ),
        if (stats.added > 0 && stats.removed > 0) const SizedBox(width: 5),
        if (stats.removed > 0)
          Text(
            '-${stats.removed}',
            style: GoogleFonts.jetBrainsMono(
              fontSize: 10,
              fontWeight: FontWeight.bold,
              color: context.palette.red,
            ),
          ),
      ],
    );
  }

  /// Tool cards take the session's accent, which follows its backend.
  Color get _toolAccent => Theme.of(context).colorScheme.primary;

  IconData _toolIcon(String toolName) {
    switch (toolName) {
      case 'Bash':
      case 'Exec':
        return Icons.terminal;
      case 'Read':
        return Icons.description;
      case 'Write':
        return Icons.edit_document;
      case 'Edit':
        return Icons.edit;
      case 'Grep':
        return Icons.search;
      case 'Glob':
        return Icons.folder_open;
      case 'WebSearch':
        return Icons.travel_explore;
      case 'WebFetch':
        return Icons.download;
      case 'ViewImage':
        return Icons.image_search;
      case 'ImageGeneration':
        return Icons.auto_awesome;
      case 'TodoWrite':
        return Icons.checklist;
      case 'TaskOutput':
        return Icons.hourglass_top;
      case 'Task':
      case 'Agent':
        return Icons.account_tree;
      default:
        return Icons.build;
    }
  }
}
