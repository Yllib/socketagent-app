import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/context_meter.dart';
import '../models/message.dart';
import '../models/transcript_rows.dart';
import 'view_sync.dart';

/// One session's conversation, shown in an extra XR chat window while the
/// app window keeps its own open chat in [ChatProvider].
///
/// It follows the session's transcript view, which the server updates on
/// every stored row, so a window shows each message and tool call once it
/// is saved, not token by token. [ChatProvider] owns these: it subscribes
/// their views, hands them pages ([applyPage]) and sends what they send.
///
/// This is the start of per-session chat state. The app window still uses
/// the single-session state in [ChatProvider].
class SessionChat extends ChangeNotifier {
  SessionChat({required this.serverId, required this.sessionId});

  final String serverId;
  final String sessionId;

  /// Converted rows, oldest first. Empty until the first page arrives.
  List<ChatMessage> messages = const [];
  List<Map<String, dynamic>> todos = const [];
  bool loaded = false;

  /// The session's model, mode and usage, for the window's header.
  SessionHeader header = const SessionHeader();

  /// Prompts sent from this window that no stored row shows yet.
  final List<ChatMessage> pending = [];

  /// Why the last send failed, shown above the composer until the next one.
  String? sendError;

  /// How many rows of a page to show. A long session's page holds up to
  /// 2000 rows, and converting them all on every update would cost every
  /// window a frame.
  static const shownRows = 400;

  TranscriptPage? _page;
  Timer? _timer;
  DateTime _lastApplied = DateTime.fromMillisecondsSinceEpoch(0);
  bool _disposed = false;

  /// Shows [page], at most once per 250 ms during a burst.
  void applyPage(TranscriptPage page) {
    _page = page;
    if (_timer != null) return;
    final wait =
        const Duration(milliseconds: 250) -
        DateTime.now().difference(_lastApplied);
    _timer = Timer(wait.isNegative ? Duration.zero : wait, _show);
  }

  void _show() {
    _timer = null;
    final page = _page;
    if (page == null || _disposed) return;
    _lastApplied = DateTime.now();
    final rows = page.rows.length > shownRows
        ? page.rows.sublist(page.rows.length - shownRows)
        : page.rows;
    final firstSeq = (rows.firstOrNull?['sessionSeq'] as num?) ?? 0;
    final seen = {for (final row in rows) row['entryId']};
    // Task states ride in the meta; place them among the rows they follow.
    final taskStates = [
      for (final state in (page.meta['taskStates'] as List? ?? const []))
        if (state is Map &&
            !seen.contains(state['entryId']) &&
            ((state['sessionSeq'] as num?) ?? 0) >= firstSeq)
          Map<String, dynamic>.from(state),
    ];
    final ordered = [...rows, ...taskStates]
      ..sort(
        (a, b) => ((a['sessionSeq'] as num?) ?? 0).compareTo(
          (b['sessionSeq'] as num?) ?? 0,
        ),
      );
    messages = messagesFromTranscriptRows(ordered);
    todos = [
      for (final todo in (page.meta['todos'] as List? ?? const []))
        if (todo is Map) Map<String, dynamic>.from(todo),
    ];
    if (page.meta['header'] case final Map<String, dynamic> raw) {
      header = SessionHeader.fromJson(raw);
    }
    // A sent prompt shows as pending until a stored user row has its text.
    final stored = {
      for (final m in messages.reversed.take(60))
        if (m.sender == MessageSender.user) m.textContent.trim(),
    };
    pending.removeWhere((m) => stored.contains(m.textContent.trim()));
    loaded = true;
    notifyListeners();
  }

  /// What the chat view shows: the stored messages, then pending prompts.
  List<ChatMessage> get visible =>
      pending.isEmpty ? messages : [...messages, ...pending];

  void addPending(ChatMessage message) {
    pending.add(message);
    sendError = null;
    notifyListeners();
  }

  void failSend(String error) {
    pending.clear();
    sendError = error;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

/// What a chat header shows for one session: the `header` a transcript
/// view's meta carries. Servers before sidePrompt version 2 send none.
class SessionHeader {
  const SessionHeader({
    this.backend,
    this.model,
    this.effort = '',
    this.thinkingOff = false,
    this.codexFastMode = false,
    this.claudeAutoCompact = true,
    this.permissionMode = 'bypassPermissions',
    this.lastUsage,
    this.lastContextUsage,
  });

  factory SessionHeader.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic>? map(Object? value) =>
        value is Map ? Map<String, dynamic>.from(value) : null;
    return SessionHeader(
      backend: json['backend'] as String?,
      model: json['model'] as String?,
      effort: json['effort'] as String? ?? '',
      thinkingOff: map(json['thinking'])?['type'] == 'disabled',
      codexFastMode: json['codexFastMode'] == true,
      claudeAutoCompact: json['claudeAutoCompact'] != false,
      permissionMode: json['permissionMode'] as String? ?? 'bypassPermissions',
      lastUsage: map(json['lastUsage']),
      lastContextUsage: map(json['lastContextUsage']),
    );
  }

  final String? backend;
  final String? model;
  final String effort;
  final bool thinkingOff;
  final bool codexFastMode;
  final bool claudeAutoCompact;
  final String permissionMode;
  final Map<String, dynamic>? lastUsage;
  final Map<String, dynamic>? lastContextUsage;

  /// The context meter, measured as the open chat's header measures it.
  ContextMeter? get meter {
    final usage = lastUsage;
    if (usage == null) return null;
    return ContextMeter.from(
      usage: usage,
      context: lastContextUsage,
      autoCompact: backend != 'claude' || claudeAutoCompact,
    );
  }
}
