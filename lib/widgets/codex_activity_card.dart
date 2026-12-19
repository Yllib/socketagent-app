import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../models/message.dart';
import 'scroll_passthrough.dart';
import 'structured_data_view.dart';
import 'tool_output_block.dart';
import '../config/app_palette.dart';
import 'second_ticker.dart';

class CodexActivityCard extends StatefulWidget {
  final ChatMessage message;

  const CodexActivityCard({super.key, required this.message});

  static bool supports(ChatMessage message) {
    return _supportsKind(_kindFor(message));
  }

  static String _kindFor(ChatMessage message) {
    final explicit = message.toolInput?['_codexItemType']?.toString() ?? '';
    if (explicit == 'mcpToolCall' &&
        const {
          'SendFile',
          'Speak',
          'ScheduleReminder',
          'Monitor',
          'Workflow',
          'ScheduleTask',
          'TaskBatch',
          'AgentSession',
          'SearchSkills',
          'ReadSkill',
          'NotifyUser',
        }.contains(message.toolName)) {
      return '';
    }
    if (explicit.isNotEmpty) return explicit;

    // History created before the app-server coverage audit does not contain
    // _codexItemType. Infer only unambiguous legacy tool names so old cards
    // receive the same renderer without rewriting session history.
    final toolName = message.toolName ?? '';
    if (toolName == 'WebSearch') return 'webSearch';
    if (toolName.startsWith('mcp:')) return 'mcpToolCall';
    return '';
  }

  static bool _supportsKind(String kind) {
    return const {
      'webSearch',
      'mcpToolCall',
      'dynamicToolCall',
      'reviewMode',
      'sleep',
      'hookPrompt',
      'modelRerouted',
      'safetyBuffering',
      'modelVerification',
      'autoApprovalReview',
      'unrecognized',
    }.contains(kind);
  }

  @override
  State<CodexActivityCard> createState() => _CodexActivityCardState();
}

class _CodexActivityCardState extends State<CodexActivityCard> {
  bool _expanded = false;

  Map<String, dynamic> get _input =>
      widget.message.toolInput ?? const <String, dynamic>{};
  String get _kind {
    final inferred = CodexActivityCard._kindFor(widget.message);
    return CodexActivityCard._supportsKind(inferred) ? inferred : '';
  }

  List<String> get _legacyMcpParts {
    final name = widget.message.toolName ?? '';
    if (!name.startsWith('mcp:')) return const [];
    return name.substring(4).split('/');
  }

  Color get _accent {
    switch (_kind) {
      case 'webSearch':
        return context.palette.lavender;
      case 'mcpToolCall':
        return context.palette.sky;
      case 'dynamicToolCall':
        return context.palette.mauve;
      case 'reviewMode':
        return context.palette.green;
      case 'sleep':
        return context.palette.yellow;
      case 'hookPrompt':
        return context.palette.pink;
      case 'modelRerouted':
        return context.palette.peach;
      case 'safetyBuffering':
        return context.palette.yellow;
      case 'modelVerification':
        return context.palette.red;
      case 'autoApprovalReview':
        return context.palette.teal;
      case 'unrecognized':
        return context.palette.peach;
      default:
        return context.palette.blue;
    }
  }

  IconData get _icon {
    switch (_kind) {
      case 'webSearch':
        return Icons.travel_explore;
      case 'mcpToolCall':
        return Icons.extension;
      case 'dynamicToolCall':
        return Icons.bolt;
      case 'reviewMode':
        return Icons.fact_check_outlined;
      case 'sleep':
        return Icons.timer_outlined;
      case 'hookPrompt':
        return Icons.account_tree_outlined;
      case 'modelRerouted':
        return Icons.swap_horiz;
      case 'safetyBuffering':
        return Icons.shield_outlined;
      case 'modelVerification':
        return Icons.verified_user_outlined;
      case 'autoApprovalReview':
        return Icons.policy_outlined;
      case 'unrecognized':
        return Icons.new_releases_outlined;
      default:
        return Icons.auto_awesome;
    }
  }

  String get _title {
    switch (_kind) {
      case 'webSearch':
        final action = _asMap(_input['action']);
        switch (action['type']?.toString()) {
          case 'openPage':
            return 'Open Page';
          case 'findInPage':
            return 'Find on Page';
          default:
            return 'Web Search';
        }
      case 'mcpToolCall':
        final context = _asMap(_input['_codexAppContext']);
        if (context['appName']?.toString().trim().isNotEmpty == true) {
          return context['appName'].toString();
        }
        final server = _input['_codexServer']?.toString().trim() ?? '';
        if (server.isNotEmpty) return server;
        return _legacyMcpParts.isNotEmpty ? _legacyMcpParts.first : 'MCP';
      case 'dynamicToolCall':
        return _input['_codexNamespace']?.toString().trim().isNotEmpty == true
            ? _input['_codexNamespace'].toString()
            : 'Codex Tool';
      case 'reviewMode':
        return _input['phase'] == 'entered' ? 'Review Started' : 'Review';
      case 'sleep':
        return 'Waiting';
      case 'hookPrompt':
        return 'Hook Context';
      case 'modelRerouted':
        return 'Model Changed';
      case 'safetyBuffering':
        return 'Safety Check';
      case 'modelVerification':
        return 'Verification Required';
      case 'autoApprovalReview':
        return 'Approval Review';
      case 'unrecognized':
        return 'New Codex Item';
      default:
        return widget.message.toolName ?? 'Codex';
    }
  }

  String get _subtitle {
    switch (_kind) {
      case 'webSearch':
        final action = _asMap(_input['action']);
        final queries = action['queries'] as List?;
        return action['pattern']?.toString() ??
            action['url']?.toString() ??
            (queries?.isNotEmpty == true ? queries!.first.toString() : null) ??
            _input['query']?.toString() ??
            '';
      case 'mcpToolCall':
        final tool = _input['_codexTool']?.toString().trim() ?? '';
        if (tool.isNotEmpty) return tool;
        return _legacyMcpParts.length > 1
            ? _legacyMcpParts.skip(1).join('/')
            : widget.message.toolName ?? '';
      case 'dynamicToolCall':
        return _input['_codexTool']?.toString() ??
            widget.message.toolName ??
            '';
      case 'reviewMode':
        return _input['review']?.toString() ?? '';
      case 'sleep':
        final durationMs = (_input['durationMs'] as num?)?.toInt() ?? 0;
        return _formatDuration(durationMs);
      case 'hookPrompt':
        final fragments = _input['fragments'] as List? ?? const [];
        return '${fragments.length} context fragment${fragments.length == 1 ? '' : 's'}';
      case 'modelRerouted':
        return '${_input['fromModel'] ?? 'unknown'} → ${_input['toModel'] ?? 'unknown'}';
      case 'safetyBuffering':
        final model = _input['model']?.toString() ?? '';
        return model.isEmpty ? 'Checking response' : 'Checking $model response';
      case 'modelVerification':
        final verifications = _input['verifications'] as List? ?? const [];
        return '${verifications.length} requirement${verifications.length == 1 ? '' : 's'}';
      case 'autoApprovalReview':
        final action = _asMap(_input['action']);
        return action['type']?.toString() ?? 'Reviewing requested action';
      case 'unrecognized':
        return _input['itemType']?.toString() ?? 'Unknown event type';
      default:
        return '';
    }
  }

  bool get _hasDetails {
    if (_kind == 'sleep') return false;
    return _visibleArguments.isNotEmpty ||
        (widget.message.toolOutput?.trim().isNotEmpty ?? false) ||
        _input['review']?.toString().trim().isNotEmpty == true ||
        (_input['fragments'] as List?)?.isNotEmpty == true;
  }

  /// The arguments listed under INPUT. A tool's own arguments all show. The
  /// other kinds drop the fields the card already shows elsewhere.
  Map<String, dynamic> get _visibleArguments {
    final arguments = Map<String, dynamic>.fromEntries(
      _input.entries.where((entry) => !entry.key.startsWith('_')),
    );
    if (_kind == 'mcpToolCall' || _kind == 'dynamicToolCall') return arguments;
    return arguments..removeWhere(
      (key, _) =>
          key == 'action' ||
          key == 'query' ||
          key == 'review' ||
          key == 'phase' ||
          key == 'durationMs' ||
          key == 'fragments',
    );
  }

  @override
  Widget build(BuildContext context) {
    final isStreaming = widget.message.toolStreaming;
    final output = widget.message.toolOutput?.trim() ?? '';
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _accent.withAlpha(85)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: _hasDetails
                ? () => setState(() => _expanded = !_expanded)
                : null,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: [
                  Icon(_icon, size: 17, color: _accent),
                  const SizedBox(width: 8),
                  Text(
                    _title,
                    style: GoogleFonts.jetBrainsMono(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: _accent,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.jetBrainsMono(
                        fontSize: 10.5,
                        color: context.palette.textSecondary,
                      ),
                    ),
                  ),
                  if (isStreaming)
                    RunningIndicator(size: 14, strokeWidth: 2, color: _accent)
                  else if (_hasDetails)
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
            ),
          ),
          if (_expanded) ...[
            if (_kind == 'webSearch' && output.isNotEmpty)
              _buildWebResults(output)
            else ...[
              if (_visibleArguments.isNotEmpty)
                _section('INPUT', _pretty(_visibleArguments)),
              if (_kind == 'reviewMode' &&
                  _input['review']?.toString().trim().isNotEmpty == true)
                _section('REVIEW', _input['review'].toString()),
              if (_kind == 'hookPrompt')
                _section(
                  'CONTEXT',
                  (_input['fragments'] as List? ?? const [])
                      .map((fragment) => _asMap(fragment)['text']?.toString())
                      .whereType<String>()
                      .where((text) => text.trim().isNotEmpty)
                      .join('\n\n'),
                ),
              if (output.isNotEmpty &&
                  !(_kind == 'reviewMode' &&
                      output == _input['review']?.toString()) &&
                  _kind != 'hookPrompt')
                _buildResult(output),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildWebResults(String raw) {
    dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return _section('RESULTS', raw);
    }
    if (decoded is! List || decoded.isEmpty) {
      return _section('RESULTS', _pretty(decoded));
    }
    final results = decoded.whereType<Map>().take(12).toList();
    if (results.isEmpty) return _section('RESULTS', _pretty(decoded));
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.palette.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionLabel('RESULTS'),
          ...results.map((rawResult) {
            final result = Map<String, dynamic>.from(rawResult);
            final title =
                result['title']?.toString() ??
                result['name']?.toString() ??
                result['url']?.toString() ??
                'Result';
            final url =
                result['url']?.toString() ?? result['link']?.toString() ?? '';
            final snippet =
                result['snippet']?.toString() ??
                result['description']?.toString() ??
                result['text']?.toString() ??
                '';
            return Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(
                    title,
                    style: TextStyle(
                      color: context.palette.text,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (url.isNotEmpty)
                    SelectableText(
                      url,
                      style: TextStyle(
                        color: context.palette.blue,
                        fontSize: 9.5,
                      ),
                    ),
                  if (snippet.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        snippet,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: context.palette.textSecondary,
                          fontSize: 10,
                          height: 1.3,
                        ),
                      ),
                    ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  /// The RESULT section. An MCP result that carries data shows its text line
  /// and then the data: emails as rows, anything else as a tree.
  Widget _buildResult(String output) {
    final result = parseMcpToolResult(output);
    if (result == null) {
      return _section('RESULT', normalizeStructuredToolOutput(output));
    }
    final data = result.data;
    final emails = data is Map ? _emailRecords(data['emails']) : null;
    final rest = emails == null
        ? data
        : (Map.of(data as Map)
            ..remove('emails')
            ..removeWhere((_, value) => value == null));
    return _sectionBox([
      _sectionLabel('RESULT', padding: EdgeInsets.zero),
      if (result.text.isNotEmpty) _plainText(result.text),
      if (emails != null) ...emails.map(_emailRow),
      if (rest is! Map || rest.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: StructuredDataView(value: rest, accent: _accent),
        ),
    ]);
  }

  /// [value] as email records, or null when it is not a list of them.
  static List<Map<String, dynamic>>? _emailRecords(Object? value) {
    if (value is! List || value.isEmpty) return null;
    final records = value.whereType<Map>().toList();
    if (records.length != value.length ||
        !records.every((record) => record['subject'] is String)) {
      return null;
    }
    return records.map(Map<String, dynamic>.from).toList();
  }

  Widget _emailRow(Map<String, dynamic> email) {
    String field(List<String> keys) {
      for (final key in keys) {
        final value = email[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
      return '';
    }

    final sender = field(const ['from_', 'from', 'sender']);
    final subject = field(const ['subject']);
    final snippet = field(const ['snippet']);
    final sent = DateTime.tryParse(field(const ['email_ts', 'date']));
    final unread = email['is_read'] == false;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  sender,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.palette.text,
                    fontSize: 11,
                    fontWeight: unread ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              if (email['has_attachment'] == true)
                Icon(
                  Icons.attach_file,
                  size: 11,
                  color: context.palette.textMuted,
                ),
              if (sent != null)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Text(
                    DateFormat('MMM d, h:mm a').format(sent.toLocal()),
                    style: TextStyle(
                      color: context.palette.textMuted,
                      fontSize: 9.5,
                    ),
                  ),
                ),
            ],
          ),
          if (subject.isNotEmpty)
            SelectableText(
              subject,
              style: TextStyle(color: context.palette.text, fontSize: 11),
            ),
          if (snippet.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                snippet,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: context.palette.textSecondary,
                  fontSize: 10,
                  height: 1.3,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _section(String label, String content) {
    if (content.trim().isEmpty) return const SizedBox.shrink();
    final structured = decodeJsonDocument(content);
    return _sectionBox([
      _sectionLabel(label, padding: EdgeInsets.zero),
      if (structured != null)
        StructuredDataView(value: structured, accent: _accent)
      else
        _plainText(content),
    ]);
  }

  /// A section's scrolling box, capped so a long result stays inside the card.
  Widget _sectionBox(List<Widget> children) {
    return Container(
      constraints: const BoxConstraints(maxHeight: 280),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.palette.border)),
      ),
      child: ScrollPassthrough(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 9, 12, 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
  }

  Widget _plainText(String text) {
    return SelectableText(
      text,
      style: GoogleFonts.jetBrainsMono(
        fontSize: 10.5,
        color: context.palette.text,
        height: 1.4,
      ),
    );
  }

  Widget _sectionLabel(String label, {EdgeInsets? padding}) {
    return Padding(
      padding: padding ?? const EdgeInsets.fromLTRB(12, 9, 12, 7),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w700,
          color: _accent,
          letterSpacing: 0.6,
        ),
      ),
    );
  }

  static Map<String, dynamic> _asMap(dynamic value) {
    return value is Map ? Map<String, dynamic>.from(value) : {};
  }

  static String _pretty(dynamic value) {
    if (value is String) return value;
    try {
      return const JsonEncoder.withIndent('  ').convert(value);
    } catch (_) {
      return value.toString();
    }
  }

  static String _formatDuration(int milliseconds) {
    if (milliseconds < 1000) return '${milliseconds}ms';
    final seconds = milliseconds / 1000;
    return seconds == seconds.roundToDouble()
        ? '${seconds.round()}s'
        : '${seconds.toStringAsFixed(1)}s';
  }
}
