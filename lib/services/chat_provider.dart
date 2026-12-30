import 'outgoing_queue.dart';
import 'run_finished_sound.dart';
import 'background_json_store.dart';
import 'session_list_loader.dart';
import 'session_teleport.dart';
import 'transfer_history.dart';
import 'package:http/http.dart' as http;
import 'windows_local_server.dart';
import 'desktop_window_service.dart';
import 'agent_call_controller.dart';
import 'codex_reset_attempts.dart';
import 'codex_realtime_service.dart';
import 'downloads_directory.dart';
import 'backend_warning.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals, setEquals;
import 'package:file_picker/file_picker.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';
import 'package:crypto/crypto.dart' as hashes;
import 'download_part.dart';
import 'download_retry.dart';
import 'resumable_http_download.dart';
import 'file_open_service.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/condensed_chat_rows.dart' show actionResultNotice;
import '../models/agent_call.dart';
import '../models/model_catalog.dart';
import '../models/session_projects.dart';
import '../models/message.dart';
import '../models/conversation_rewind_status.dart';
import '../models/ai_response_report.dart';
import '../models/traced_error.dart';
import 'error_log.dart';
import 'error_report_service.dart';
import '../models/message_reconciliation.dart';
import '../models/file_event_routing.dart';
import '../models/history_normalization.dart';
import '../models/history_response_gate.dart';
import '../models/hard_stop_protocol.dart';
import '../models/composer_attachment.dart';
import '../models/message_attachment.dart';
import '../models/html_plan.dart';
import '../models/archive_entry.dart';
import '../models/user_prompt_text.dart';
import '../models/file_manager_entry.dart';
import '../models/server_config.dart';
import '../models/raw_event.dart';
import '../models/scheduled_task_cache.dart';
import '../models/scheduled_task_unread.dart';
import '../models/scheduled_task_update.dart';
import '../models/task_display.dart';
import '../models/session_notification_policy.dart';
import '../models/harness_rate_limit.dart';
import '../models/private_integration_auth.dart';
import '../models/codex_goal.dart';
import '../models/session_memory.dart';
import '../models/push_delivery_capabilities.dart';
import '../models/computer_issue.dart';
import '../models/backend_config_file.dart';
import '../models/account_vault.dart';
import '../models/computer_access.dart';
import '../models/memory_card.dart';
import '../models/device_approval_notification.dart';
import '../models/device_registry.dart';
import 'account_crypto.dart';
import 'account_service.dart';
import 'board_store.dart';
import 'computer_links.dart';
import 'device_auth.dart';
import 'device_name.dart';
import '../models/active_browser_session.dart';
import 'session_state.dart';
import 'view_sync.dart';
import 'websocket_service.dart';
import 'upload_ack_gate.dart';
import 'secret_inventory_request_tracker.dart';
import 'connection_manager.dart';
import 'transport_v2.dart';
import 'local_route.dart';
import 'local_speech_service.dart';
import 'speech_recognition_settings.dart';
import 'asr_model_manager.dart';
import 'tts_service.dart';
import 'tts_engine.dart';
import 'system_tts_engine.dart';
import 'kokoro_server_engine.dart';
import 'kokoro_device_engine.dart';
import 'kokoro_model_manager.dart';
import 'elevenlabs_tts_engine.dart';
import 'notification_service.dart';
import 'push_keys.dart';
import 'push_notification_service.dart';
import 'firebase_project_configuration_service.dart';
import 'relay_push_service.dart';
import 'crypto_service.dart';
import 'server_connection_probe.dart';
import 'secure_storage_service.dart';
import 'config_transfer.dart';
import 'tool_event_reconciler.dart';
import 'session_transcript_cache.dart';
import 'hard_stop_target.dart';
import 'session_live_state.dart';
import 'session_identity_remap.dart';
import '../models/session_message_routing.dart';
import '../models/visible_transcript_ledger.dart';
import 'ai_response_report_service.dart';
import '../config/app_distribution.dart';
import '../util/format.dart';
import '../util/tool_preview.dart';
import 'package:app/platform/app_platform.dart';
import 'package:app/platform/browser_label.dart';
import 'package:pinenacl/api.dart' show PineNaClUtils;
import '../models/agent_backend.dart' as agent_backend;

part 'session_view.g.dart';

const _codexAgentControlTypes = {
  'wait',
  'sendInput',
  'resumeAgent',
  'closeAgent',
};

class SdkSessionPage {
  const SdkSessionPage({
    required this.sessions,
    required this.total,
    required this.hasMore,
    this.timedOut = false,
  });

  final List<Map<String, dynamic>> sessions;
  final int total;
  final bool hasMore;

  /// The computer never answered. Old servers ignore requests they don't know.
  final bool timedOut;
}

/// Whether a server at [version] can search all of its chats. Servers before
/// 1.1.10 answer that search with an error, and servers before 1.1.0 report
/// no version, so the app would wait out the timeout on them.
bool serverVersionSupportsSessionSearch(String? version) {
  final match = RegExp(r'^(\d+)\.(\d+)\.(\d+)').firstMatch(version ?? '');
  if (match == null) return false;
  final [major, minor, patch] = [
    for (var i = 1; i <= 3; i++) int.parse(match.group(i)!),
  ];
  if (major != 1) return major > 1;
  if (minor != 1) return minor > 1;
  return patch >= 10;
}

enum SessionTransferStage {
  exporting,
  waiting,
  transferring,
  importing,
  finalizing,
}

class SessionTransferResult {
  const SessionTransferResult({
    required this.session,
    required this.exactNativeResume,
    this.warning,
  });

  final Session session;
  final bool exactNativeResume;
  final String? warning;
}

class NotificationTranscriptFocus {
  const NotificationTranscriptFocus({
    required this.sessionId,
    required this.serverId,
    this.entryId,
    this.sessionSeq,
    this.toolUseId,
  });

  final String sessionId;
  final String? serverId;
  final String? entryId;
  final int? sessionSeq;

  /// A tool card to show, such as the one a running subagent has.
  final String? toolUseId;
}

String _stripTerminalControl(String value) {
  return value
      .replaceAll(
        RegExp(
          r'(?:\x1B\[[0-?]*[ -/]*[@-~]|\x9B[0-?]*[ -/]*[@-~]|\x1B\][^\x07]*(?:\x07|\x1B\\))',
        ),
        '',
      )
      .replaceAll(RegExp(r'\[(?:\d{1,3}(?:;\d{1,3})*)m'), '');
}

Map<String, String> _parseBackendDeviceAuth(String value) {
  final parsed = <String, String>{};
  final text = _stripTerminalControl(value);
  for (final match in RegExp(r'https?://[^\s)]+').allMatches(text)) {
    final candidate = (match.group(0) ?? '').replaceAll(RegExp(r'[,.]+$'), '');
    if (!(candidate.contains('/codex/device') ||
        candidate.contains('device'))) {
      continue;
    }
    parsed['authUrl'] ??= candidate;
    final urlCode = _parseBackendDeviceCodeFromUrl(candidate);
    if (urlCode != null && urlCode.isNotEmpty) {
      parsed['authCode'] ??= urlCode;
    }
  }

  final codeText = text.replaceAll(RegExp(r'https?://[^\s)]+'), ' ');
  final code =
      parsed['authCode'] ?? _parseBackendDeviceCodeAfterOneTime(codeText);

  if (code != null && code.isNotEmpty) {
    parsed['authCode'] = code;
  }
  return parsed;
}

String? _parseBackendDeviceCodeAfterOneTime(String text) {
  final oneTimeRe = RegExp(r'\bone-time\b', caseSensitive: false);
  final hyphenatedRe = RegExp(
    r'\b[A-Z0-9]{4,6}(?:-[A-Z0-9]{4,6})+\b',
    caseSensitive: false,
  );
  for (final marker in oneTimeRe.allMatches(text)) {
    final tail = text.substring(marker.end);
    final match = hyphenatedRe.firstMatch(tail);
    if (match == null) continue;
    final code = _normalizeBackendAuthCodeCandidate(
      match.group(0) ?? '',
      allowCompact: true,
    );
    if (code != null) return code;
  }
  return null;
}

String? _parseBackendDeviceCodeFromUrl(String candidate) {
  final uri = Uri.tryParse(candidate);
  if (uri == null) return null;
  for (final key in [
    'user_code',
    'userCode',
    'code',
    'device_code',
    'deviceCode',
  ]) {
    final value = uri.queryParameters[key];
    if (value == null || value.isEmpty) continue;
    final code = _normalizeBackendAuthCodeCandidate(value, allowCompact: true);
    if (code != null) return code;
  }
  return null;
}

const Set<String> _backendAuthCodeStopWords = {
  'STARTING',
  'AUTHORIZ',
  'AUTHORIZE',
  'AUTHCODE',
  'LOGINING',
  'LOGINCODE',
  'SIGNININ',
  'SIGNINCODE',
  'BROWSER',
  'OPENAI',
  'DEVICE',
  'DEVICECODE',
  'ENTERCODE',
  'TIMECODE',
  'ONETIMECODE',
  'VERIFICATIONCODE',
  'RUNNING',
  'WAITING',
  'PENDING',
  'COMPLETE',
  'CANCELLED',
};

bool _isBackendAuthCodeStopWord(String value) {
  final normalized = value.replaceAll(RegExp(r'[^A-Z0-9]'), '').toUpperCase();
  return _backendAuthCodeStopWords.contains(normalized);
}

String? _normalizeBackendAuthCodeCandidate(
  String value, {
  bool allowCompact = false,
}) {
  final trimmed = value.trim();
  final grouped = RegExp(
    r'^[A-Z0-9]{4}(?:[- \t][A-Z0-9]{4,6}){1,3}$',
    caseSensitive: false,
  ).firstMatch(trimmed)?.group(0);
  if (grouped != null) {
    final normalized = grouped.replaceAll(RegExp(r'[ \t]+'), '-').toUpperCase();
    if (!_isBackendAuthCodeStopWord(normalized) &&
        (allowCompact || RegExp(r'\d').hasMatch(normalized))) {
      return normalized;
    }
  }
  final compact = RegExp(
    r'^[A-Z0-9]{8,9}$',
    caseSensitive: false,
  ).firstMatch(trimmed)?.group(0);
  if (compact != null) {
    final normalized = compact.toUpperCase();
    if (!_isBackendAuthCodeStopWord(normalized) &&
        (allowCompact || RegExp(r'\d').hasMatch(normalized))) {
      return normalized;
    }
  }
  return null;
}

class BackendInstallState {
  BackendInstallState({
    required this.backend,
    required this.requestId,
    this.operation = 'repair',
    this.phase = 'install',
    this.status = 'running',
    this.message = '',
    this.authUrl,
    this.authCode,
    this.authMethod = 'device',
    this.running = true,
    List<String>? output,
  }) : output = output ?? <String>[];

  final String backend;
  final String requestId;
  String operation;
  String phase;
  String status;
  String message;
  String? authUrl;
  String? authCode;
  String authMethod;
  bool running;

  /// The user sent the sign-in code and the server has not answered yet.
  bool codeSubmitted = false;
  final List<String> output;
  String _authTextTail = '';

  bool get completedAuthentication =>
      operation == 'auth' && status == 'completed' && !running;

  void apply(Map<String, dynamic> msg) {
    void absorbAuth(String value, {bool accumulate = false}) {
      var source = value;
      if (accumulate) {
        _authTextTail = '$_authTextTail\n$value';
        if (_authTextTail.length > 12000) {
          _authTextTail = _authTextTail.substring(_authTextTail.length - 12000);
        }
        source = _authTextTail;
      }
      final parsed = _parseBackendDeviceAuth(source);
      final parsedUrl = parsed['authUrl'];
      if (parsedUrl != null && parsedUrl.isNotEmpty) {
        authUrl = parsedUrl;
      }
      final parsedCode = parsed['authCode'];
      if (parsedCode != null && parsedCode.isNotEmpty) {
        authCode = parsedCode;
      }
    }

    operation = msg['operation'] as String? ?? operation;
    phase = msg['phase'] as String? ?? phase;
    status = msg['status'] as String? ?? status;
    final rawMessage = msg['message'] as String?;
    if (rawMessage != null) {
      message = _stripTerminalControl(rawMessage).trimRight();
      absorbAuth(message, accumulate: true);
    }
    authMethod = msg['authMethod'] as String? ?? authMethod;
    final rawAuthUrl = msg['authUrl'] as String?;
    if (rawAuthUrl != null) {
      authUrl = _stripTerminalControl(rawAuthUrl).trim();
    }
    final rawAuthCode = msg['authCode'] as String?;
    if (rawAuthCode != null) {
      final normalizedAuthCode = _normalizeBackendAuthCodeCandidate(
        _stripTerminalControl(rawAuthCode),
        allowCompact: true,
      );
      if (normalizedAuthCode != null) {
        authCode = normalizedAuthCode;
      } else {
        authCode = null;
      }
    }

    final rawOutput = msg['output'] as String?;
    if (rawOutput != null && rawOutput.trim().isNotEmpty) {
      final cleanOutput = _stripTerminalControl(
        rawOutput,
      ).replaceAll('\r\n', '\n');
      absorbAuth(cleanOutput, accumulate: true);
      final lines = const LineSplitter()
          .convert(cleanOutput)
          .map((line) => line.trimRight())
          .where((line) => line.trim().isNotEmpty);
      output.addAll(lines);
      if (output.length > 120) {
        output.removeRange(0, output.length - 120);
      }
    }

    running =
        status == 'running' ||
        !(status == 'failed' || status == 'cancelled' || phase == 'probe');

    if (authCode != null &&
        _normalizeBackendAuthCodeCandidate(authCode!, allowCompact: true) ==
            null) {
      authCode = null;
    }
  }
}

class _RunningSessionInfo {
  const _RunningSessionInfo({
    required this.sessionId,
    required this.serverId,
    required this.serverName,
    required this.title,
    this.startedAt,
    this.compacting = false,
    this.suppressOngoingNotification = false,
  });

  final String sessionId;
  final String serverId;
  final String serverName;
  final String title;
  final DateTime? startedAt;
  final bool compacting;
  final bool suppressOngoingNotification;
}

class _DownloadProgressNotification {
  const _DownloadProgressNotification({
    required this.fileId,
    required this.fileName,
    required this.progress,
  });

  final String fileId;
  final String fileName;
  final double? progress;
}

class _PendingHardStop {
  _PendingHardStop({
    required this.requestId,
    required this.sessionId,
    required this.serverId,
    required this.cardId,
  });

  final String requestId;
  final String sessionId;
  final String serverId;
  final String cardId;
  Timer? retryTimer;
  int attempts = 0;

  PersistedHardStop toPersisted() => PersistedHardStop(
    requestId: requestId,
    sessionId: sessionId,
    serverId: serverId,
    cardId: cardId,
  );

  static _PendingHardStop fromPersisted(PersistedHardStop persisted) =>
      _PendingHardStop(
        requestId: persisted.requestId,
        sessionId: persisted.sessionId,
        serverId: persisted.serverId,
        cardId: persisted.cardId,
      );
}

/// A server `error` attributed to the Tasks screens. [serverId] is null when
/// the message came over the legacy single connection.
typedef ScheduledTaskError = ({String? serverId, String message});

/// A computer's answer to a task save that carried a request id. [error]
/// means nothing was saved.
typedef ScheduledTaskSaveResult = ({
  String? serverId,
  String requestId,
  String? taskId,
  String? error,
});

class ChatProvider extends ChangeNotifier with WidgetsBindingObserver {
  static const String _legacyCancelPrepend =
      '[The user cancelled your previous action. Follow their instructions below.]';
  static const String _sessionCachePrefsKey = 'cached_session_lists_v1';
  static const String _scheduledTaskCachePrefsKey =
      'cached_scheduled_task_lists_v1';
  static const String _pushRegisteredServersPrefsKey =
      'push_registered_server_ids';
  static const String _pendingHardStopsPrefsKey = 'pending_hard_stops_v1';
  static const String _serverBuildCachePrefsKey = 'server_build_cache_v1';
  static const Duration _downloadNotificationMinInterval = Duration(
    milliseconds: 750,
  );
  static const String _downloadActionCancel = 'download_cancel';
  static const String _downloadActionRetry = 'download_retry';
  static const String _downloadActionDismiss = 'download_dismiss';
  static const String _downloadActionOpenSession = 'download_open_session';
  static const String _downloadActionOpenFile = 'download_open_file';

  final ConnectionManager _connMgr = ConnectionManager();

  /// Backwards-compat getter — routes to active server's WebSocketService.
  /// Most existing _ws.send() calls work unchanged through this.
  WebSocketService get _ws =>
      (_windowState == null
          ? _connMgr.active
          : _connMgr.getConnection(_windowState!.serverId ?? '')) ??
      _fallbackWs;
  WebSocketService get _sessionWs {
    final serverId = _activeSessionServerId;
    if (serverId != null && serverId.isNotEmpty) {
      return _connMgr.getConnection(serverId) ?? _ws;
    }
    return _ws;
  }

  bool _sendToActiveSessionServer(Map<String, dynamic> message) {
    final serverId = _activeSessionServerId ?? _activeServerId;
    final scoped = _withSessionTarget(message, serverId);
    if (serverId != null && serverId.isNotEmpty) {
      return _connMgr.sendToServer(serverId, scoped);
    }
    return _ws.send(scoped);
  }

  /// Dummy WebSocketService for when no server is active (avoids null crashes).
  final WebSocketService _fallbackWs = WebSocketService();

  /// Live voice calls with Codex. One per provider so server events route
  /// to it regardless of which screen is open.
  late final CodexRealtimeService codexRealtime = CodexRealtimeService(
    send: _sendToActiveSessionServer,
    sendTo: _connMgr.sendToServer,
    onEnded: (sessionId, hadTranscript) {
      // The server persisted the transcript; pull it into the chat.
      if (hadTranscript && sessionId != null && sessionId == _activeSessionId) {
        retryHistoryRefresh();
      }
    },
  );

  /// Calls agents place to this device with CallUser.
  late final AgentCallController agentCalls = AgentCallController(
    realtime: codexRealtime,
    connect: (serverId) async {
      // A call can open the app, and is answered while it still loads.
      await _computersLoaded.future;
      // A late push can name a computer that is gone from this app.
      return _serverConfigs.any((server) => server.id == serverId) &&
          (_connMgr.statusOf(serverId) == ConnectionStatus.connected ||
              await _connMgr.reconnectAndWait(
                serverId,
                const Duration(seconds: 15),
              ));
    },
    send: _connMgr.sendToServer,
    ring: NotificationService().showAgentCall,
    stopRinging: (call) => unawaited(NotificationService().stopAgentCall(call)),
  );
  final AsrModelManager _asrModelManager = AsrModelManager();
  late final LocalSpeechService _speech = LocalSpeechService(_asrModelManager);
  final TtsService _tts = TtsService();
  late final SystemTtsEngine _systemEngine;
  final KokoroServerEngine _kokoroServerEngine = KokoroServerEngine();
  final KokoroModelManager _kokoroModelManager = KokoroModelManager();
  late KokoroDeviceEngine _kokoroDeviceEngine;
  final ElevenLabsTtsEngine _elevenLabsEngine = ElevenLabsTtsEngine();
  TtsEngineMode _ttsEngineMode = TtsEngineMode.system;
  bool _elevenLabsEnabled = false;
  ElevenLabsModel _elevenLabsModel = ElevenLabsModel.flashV25;
  bool _elevenLabsVoicesLoading = false;
  String? _elevenLabsPreviewLoadingVoiceId;
  String? _elevenLabsVoicesError;
  late TtsEngine _activeTtsEngine;
  int _ttsSourceChange = 0;
  final NotificationService _notifications = NotificationService();
  final CryptoService _crypto = CryptoService();
  final SecureStorageService _secureStorage = SecureStorageService();

  /// Set when this update couldn't read the computers saved by a much older
  /// app, so first-run setup can explain why they are gone.
  bool get savedComputersLost => _savedComputersLost;
  bool _savedComputersLost = false;
  final AiResponseReportService _aiResponseReports = AiResponseReportService();
  final ErrorLog _errorLog = ErrorLog();
  final ErrorReportService _errorReports = ErrorReportService();
  final _subscriptionRequiredController = StreamController<void>.broadcast();
  final _backendAuthRequiredController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _backendAuthResolvedController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _browserFrameController =
      StreamController<Map<String, dynamic>>.broadcast();

  /// The open chat's fields. The getters and setters below keep the
  /// handlers written against single-chat field names.
  final SessionState _primaryState = SessionState();

  /// Zone key for the chat a handler or command acts on. Inside
  /// [inSession] every field getter, server lookup and send resolves to
  /// that window's chat, across awaits and timers started there.
  static final Object _stateZoneKey = Object();

  /// The window chat in scope, or null for the open chat.
  SessionState? get _windowState {
    final state = Zone.current[_stateZoneKey];
    return state is SessionState ? state : null;
  }

  SessionState get _state => _windowState ?? _primaryState;

  /// The server of the chat in scope: a window's own computer, else the
  /// app's active one.
  String? get _activeServerId =>
      _windowState?.serverId ?? _connMgr.activeServerId;

  /// Sends [message] to the chat in scope's computer, naming its session on
  /// requests that act on one.
  bool _send(Map<String, dynamic> message) {
    final serverId = _activeServerId;
    final scoped = _withSessionTarget(message, serverId);
    if (serverId == null || serverId.isEmpty) return _connMgr.send(scoped);
    return _connMgr.sendToServer(serverId, scoped);
  }

  /// Requests the server applies to the connection's open session unless
  /// they name one. With windows, that open session is whichever chat
  /// resumed last, so the app names it whenever the server reads the name.
  static const _sessionScopedRequests = {
    'background_task',
    'codex_collaboration_modes',
    'consume_codex_reset',
    'get_claude_usage',
    'get_codex_status',
    'get_context_usage',
    'get_gemini_usage',
    'interrupt',
    'mcp_login',
    'mcp_reconnect',
    'mcp_status',
    'mcp_toggle',
    'retract_queued_prompt',
    'rewind',
    'set_claude_auto_compact',
    'set_claude_auto_compact_window',
    'set_codex_collaboration_mode',
    'set_codex_fast_mode',
    'set_effort',
    'set_model',
    'set_permission_mode',
    'set_thinking',
    'skills_list',
    'stop_monitor',
    'stop_task',
  };
  final Map<String, int> _serverMultiSessionVersions = {};

  Map<String, dynamic> _withSessionTarget(
    Map<String, dynamic> message,
    String? serverId,
  ) {
    final sessionId = _activeSessionId;
    if (sessionId == null ||
        message.containsKey('sessionId') ||
        !_sessionScopedRequests.contains(message['type']) ||
        (_serverMultiSessionVersions[serverId] ?? 0) < 1) {
      return message;
    }
    return {...message, 'sessionId': sessionId};
  }

  /// Runs [body] against [state]'s chat instead of the open chat. Getters
  /// read it, commands act on it and their replies land in it.
  R inSession<R>(SessionState state, R Function() body) =>
      _inState(state, body);

  R _inState<R>(SessionState? state, R Function() body) =>
      identical(state, _primaryState) || identical(state, _windowState)
      ? body()
      : runZoned(body, zoneValues: {_stateZoneKey: state});
  List<ChatMessage> get _messages => _state.messages;
  set _messages(List<ChatMessage> value) => _state.messages = value;
  List<Map<String, dynamic>> get _todos => _state.todos;
  set _todos(List<Map<String, dynamic>> value) => _state.todos = value;
  Set<String> get _dismissedTodoKeys => _state.dismissedTodoKeys;
  bool get _taskListDismissed => _state.taskListDismissed;
  set _taskListDismissed(bool value) => _state.taskListDismissed = value;
  int get _dismissedTasksLoadGeneration => _state.dismissedTasksLoadGeneration;
  set _dismissedTasksLoadGeneration(int value) =>
      _state.dismissedTasksLoadGeneration = value;
  Map<String, dynamic>? get _lastUsage => _state.lastUsage;
  set _lastUsage(Map<String, dynamic>? value) => _state.lastUsage = value;
  Map<String, dynamic>? get _codexStatus => _state.codexStatus;
  set _codexStatus(Map<String, dynamic>? value) => _state.codexStatus = value;
  String? get _activeSessionId => _state.sessionId;
  set _activeSessionId(String? value) => _state.sessionId = value;
  String? get _activeSessionServerId => _state.serverId;
  set _activeSessionServerId(String? value) => _state.serverId = value;
  VisibleTranscriptLedger get _visibleTranscript => _state.visibleTranscript;
  NotificationTranscriptFocus? get _notificationTranscriptFocus =>
      _state.notificationTranscriptFocus;
  set _notificationTranscriptFocus(NotificationTranscriptFocus? value) =>
      _state.notificationTranscriptFocus = value;
  String? get _activeSessionCwd => _state.cwd;
  set _activeSessionCwd(String? value) => _state.cwd = value;
  String? get _activeSessionTitle => _state.title;
  set _activeSessionTitle(String? value) => _state.title = value;
  String? get _activeSessionBackend => _state.backend;
  set _activeSessionBackend(String? value) => _state.backend = value;
  bool get _isProcessing => _state.isProcessing;
  set _isProcessing(bool value) => _state.isProcessing = value;
  DateTime? get _processingSetAt => _state.processingSetAt;
  set _processingSetAt(DateTime? value) => _state.processingSetAt = value;
  String? get _draftConversationId => _state.draftConversationId;
  set _draftConversationId(String? value) => _state.draftConversationId = value;
  DateTime? get _currentPromptStartedAt => _state.currentPromptStartedAt;
  set _currentPromptStartedAt(DateTime? value) =>
      _state.currentPromptStartedAt = value;
  Timer? get _promptRuntimeTimer => _state.promptRuntimeTimer;
  set _promptRuntimeTimer(Timer? value) => _state.promptRuntimeTimer = value;
  Timer? get _initialHistoryTimeout => _state.initialHistoryTimeout;
  set _initialHistoryTimeout(Timer? value) =>
      _state.initialHistoryTimeout = value;
  bool get _isCompacting => _state.isCompacting;
  set _isCompacting(bool value) => _state.isCompacting = value;
  bool get _requiresAction => _state.requiresAction;
  set _requiresAction(bool value) => _state.requiresAction = value;
  String? get _permissionMode => _state.permissionMode;
  set _permissionMode(String? value) => _state.permissionMode = value;
  bool get _isRetrying => _state.isRetrying;
  set _isRetrying(bool value) => _state.isRetrying = value;
  Timer? get _apiRetryTimer => _state.apiRetryTimer;
  set _apiRetryTimer(Timer? value) => _state.apiRetryTimer = value;
  String? get _activeHookName => _state.activeHookName;
  set _activeHookName(String? value) => _state.activeHookName = value;
  List<String> get _promptSuggestions => _state.promptSuggestions;
  set _promptSuggestions(List<String> value) =>
      _state.promptSuggestions = value;
  List<dynamic>? get _supportedCommands => _state.supportedCommands;
  set _supportedCommands(List<dynamic>? value) =>
      _state.supportedCommands = value;
  List<dynamic>? get _supportedAgents => _state.supportedAgents;
  set _supportedAgents(List<dynamic>? value) => _state.supportedAgents = value;
  List<String> get _pendingPrepends => _state.pendingPrepends;
  set _pendingPrepends(List<String> value) => _state.pendingPrepends = value;
  int get _pendingInjectedMessageCount => _state.pendingInjectedMessageCount;
  set _pendingInjectedMessageCount(int value) =>
      _state.pendingInjectedMessageCount = value;
  Set<String> get _pendingLocalUserMessageIds =>
      _state.pendingLocalUserMessageIds;
  Map<String, String> get _pendingCacheUserPromptContent =>
      _state.pendingCacheUserPromptContent;
  List<Map<String, String>> get _pendingImageLoads => _state.pendingImageLoads;
  bool get _isLoadingHistory => _state.isLoadingHistory;
  set _isLoadingHistory(bool value) => _state.isLoadingHistory = value;
  bool get _isRefreshingHistory => _state.isRefreshingHistory;
  set _isRefreshingHistory(bool value) => _state.isRefreshingHistory = value;
  String? get _historyRefreshError => _state.historyRefreshError;
  set _historyRefreshError(String? value) => _state.historyRefreshError = value;
  int get _initialHistoryAttempts => _state.initialHistoryAttempts;
  set _initialHistoryAttempts(int value) =>
      _state.initialHistoryAttempts = value;
  bool get _isLoadingMore => _state.isLoadingMore;
  set _isLoadingMore(bool value) => _state.isLoadingMore = value;
  int get _historyWindowRevision => _state.historyWindowRevision;
  set _historyWindowRevision(int value) => _state.historyWindowRevision = value;
  int get _historyOffset => _state.historyOffset;
  set _historyOffset(int value) => _state.historyOffset = value;
  String? get _initialHistoryRequestId => _state.initialHistoryRequestId;
  set _initialHistoryRequestId(String? value) =>
      _state.initialHistoryRequestId = value;
  bool get _initialHistoryRequestDispatched =>
      _state.initialHistoryRequestDispatched;
  set _initialHistoryRequestDispatched(bool value) =>
      _state.initialHistoryRequestDispatched = value;
  String? get _olderHistoryRequestId => _state.olderHistoryRequestId;
  set _olderHistoryRequestId(String? value) =>
      _state.olderHistoryRequestId = value;
  int get _historyRequestSequence => _state.historyRequestSequence;
  set _historyRequestSequence(int value) =>
      _state.historyRequestSequence = value;
  Map<String, DateTime> get _historyOpenTraceStartedAt =>
      _state.historyOpenTraceStartedAt;
  String get _effort => _state.effort;
  set _effort(String value) => _state.effort = value;
  bool get _codexFastMode => _state.codexFastMode;
  set _codexFastMode(bool value) => _state.codexFastMode = value;
  bool get _claudeAutoCompactEnabled => _state.claudeAutoCompactEnabled;
  set _claudeAutoCompactEnabled(bool value) =>
      _state.claudeAutoCompactEnabled = value;
  int? get _claudeAutoCompactWindowOverride =>
      _state.claudeAutoCompactWindowOverride;
  set _claudeAutoCompactWindowOverride(int? value) =>
      _state.claudeAutoCompactWindowOverride = value;
  String get _codexCollaborationMode => _state.codexCollaborationMode;
  set _codexCollaborationMode(String value) =>
      _state.codexCollaborationMode = value;
  Map<String, dynamic> get _thinking => _state.thinking;
  set _thinking(Map<String, dynamic> value) => _state.thinking = value;
  List<String> get _availableTools => _state.availableTools;
  set _availableTools(List<String> value) => _state.availableTools = value;
  Map<String, Map<String, dynamic>> get _backgroundTasks =>
      _state.backgroundTasks;
  Map<String, Map<String, dynamic>> get _subagentTasks => _state.subagentTasks;
  Map<String, Map<String, dynamic>> get _workflowTasks => _state.workflowTasks;
  ChatMessage? get _currentStreamingMessage => _state.currentStreamingMessage;
  set _currentStreamingMessage(ChatMessage? value) =>
      _state.currentStreamingMessage = value;
  String? get _currentStreamingStreamId => _state.currentStreamingStreamId;
  set _currentStreamingStreamId(String? value) =>
      _state.currentStreamingStreamId = value;
  ChatMessage? get _currentThinkingMessage => _state.currentThinkingMessage;
  set _currentThinkingMessage(ChatMessage? value) =>
      _state.currentThinkingMessage = value;
  Map<String, ChatMessage> get _streamingMessagesByKey =>
      _state.streamingMessagesByKey;
  Map<String, ChatMessage> get _thinkingMessagesByKey =>
      _state.thinkingMessagesByKey;
  Map<String, ChatMessage> get _assistantMessagesByStreamKey =>
      _state.assistantMessagesByStreamKey;
  Map<String, ChatMessage> get _thinkingMessagesByStreamKey =>
      _state.thinkingMessagesByStreamKey;
  Set<String> get _appliedSessionDeliveryIds =>
      _state.appliedSessionDeliveryIds;
  List<String> get _appliedSessionDeliveryOrder =>
      _state.appliedSessionDeliveryOrder;
  Set<String> get _appliedSessionEventKeys => _state.appliedSessionEventKeys;
  List<String> get _appliedSessionEventKeyOrder =>
      _state.appliedSessionEventKeyOrder;
  ToolEventReconciler get _toolEventReconciler => _state.toolEventReconciler;
  Set<String> get _suppressedToolUseIds => _state.suppressedToolUseIds;
  Map<String, dynamic>? get _contextUsage => _state.contextUsage;
  set _contextUsage(Map<String, dynamic>? value) => _state.contextUsage = value;
  String? get _sessionModel => _state.sessionModel;
  set _sessionModel(String? value) => _state.sessionModel = value;
  List<Map<String, dynamic>> get _supportedModels => _state.supportedModels;
  set _supportedModels(List<Map<String, dynamic>> value) =>
      _state.supportedModels = value;
  List<Map<String, dynamic>> get _mcpServers => _state.mcpServers;
  set _mcpServers(List<Map<String, dynamic>> value) =>
      _state.mcpServers = value;
  Map<String, Completer<String>> get _mcpLoginUrls => _state.mcpLoginUrls;
  Set<String> get _mcpLoginsPending => _state.mcpLoginsPending;
  Map<String, String> get _mcpLoginErrors => _state.mcpLoginErrors;
  List<SdkItem> get _rawItems => _state.rawItems;
  MessageGroup? get _currentMessageGroup => _state.currentMessageGroup;
  set _currentMessageGroup(MessageGroup? value) =>
      _state.currentMessageGroup = value;
  ContentBlock? get _currentContentBlock => _state.currentContentBlock;
  set _currentContentBlock(ContentBlock? value) =>
      _state.currentContentBlock = value;
  Timer? get _rawThrottle => _state.rawThrottle;
  set _rawThrottle(Timer? value) => _state.rawThrottle = value;
  List<PendingFileAttachment> get _pendingFileAttachments =>
      _state.pendingFileAttachments;
  List<PendingSecretAttachment> get _pendingSecretAttachments =>
      _state.pendingSecretAttachments;
  List<HtmlPlan> get _htmlPlans => _state.htmlPlans;
  set _htmlPlans(List<HtmlPlan> value) => _state.htmlPlans = value;
  bool get _htmlPlansLoading => _state.htmlPlansLoading;
  set _htmlPlansLoading(bool value) => _state.htmlPlansLoading = value;
  String? get _htmlPlansError => _state.htmlPlansError;
  set _htmlPlansError(String? value) => _state.htmlPlansError = value;
  String? get _htmlPlanListRequestId => _state.htmlPlanListRequestId;
  set _htmlPlanListRequestId(String? value) =>
      _state.htmlPlanListRequestId = value;
  Timer? get _htmlPlanListTimeout => _state.htmlPlanListTimeout;
  set _htmlPlanListTimeout(Timer? value) => _state.htmlPlanListTimeout = value;
  double? get _uploadProgress => _state.uploadProgress;
  set _uploadProgress(double? value) => _state.uploadProgress = value;
  String? get _pendingUploadId => _state.pendingUploadId;
  set _pendingUploadId(String? value) => _state.pendingUploadId = value;
  Completer<String>? get _uploadCompleter => _state.uploadCompleter;
  set _uploadCompleter(Completer<String>? value) =>
      _state.uploadCompleter = value;
  ({TranscriptPage page, String serverId})? get _pendingTranscriptView =>
      _state.pendingTranscriptView;
  set _pendingTranscriptView(({TranscriptPage page, String serverId})? value) =>
      _state.pendingTranscriptView = value;
  Timer? get _transcriptViewTimer => _state.transcriptViewTimer;
  set _transcriptViewTimer(Timer? value) => _state.transcriptViewTimer = value;
  DateTime get _lastTranscriptViewAt => _state.lastTranscriptViewAt;
  set _lastTranscriptViewAt(DateTime value) =>
      _state.lastTranscriptViewAt = value;
  String? get _lastTranscriptViewSuggestion =>
      _state.lastTranscriptViewSuggestion;
  set _lastTranscriptViewSuggestion(String? value) =>
      _state.lastTranscriptViewSuggestion = value;
  List<Session> _sessions = [];
  final Map<String?, int> _sessionListConnectionRevisions = {};
  bool _isLoadingSessionCache = true;
  bool get isLoadingSessionCache => _isLoadingSessionCache;
  List<Map<String, dynamic>> _scheduledTasks = [];
  final Map<String, List<Map<String, dynamic>>> _perServerScheduledTasks = {};
  List<ArchiveEntry> _archives = [];
  final Map<String, List<ArchiveEntry>> _perServerArchives = {};
  Completer<List<ArchiveEntry>>? _archivesCompleter;
  final Map<String, Completer<List<dynamic>>> _archiveHistoryCompleters = {};
  final StreamController<String> _archiveFeedback =
      StreamController.broadcast();

  /// Server errors that belong to the Tasks screens. The protocol sends every
  /// error as an untagged `error`, so a message counts when it matches a
  /// known scheduled-task error or lands shortly after a task write to that
  /// computer.
  final StreamController<ScheduledTaskError> _scheduledTaskErrors =
      StreamController.broadcast();
  final StreamController<ScheduledTaskSaveResult> _scheduledTaskSaveResults =
      StreamController.broadcast();

  /// Full run histories fetched with `get_scheduled_task_runs`, keyed
  /// `serverId|taskId`, oldest first as the server stores them.
  final Map<String, List<Map<String, dynamic>>> _scheduledTaskRuns = {};
  final Map<String, DateTime> _lastScheduledTaskWriteAt = {};
  final StreamController<Map<String, dynamic>> _terminalEvents =
      StreamController.broadcast();
  String? _terminalServerId;
  Map<String, dynamic>? _terminalStatus;
  // All file maps keyed on the unique SendFile delivery ID. Content/version
  // identity is tracked separately in _serverFileVersions.
  final Map<String, String> _receivedFiles = {}; // fileId → local path
  // fileId → server version of the bytes saved at _receivedFiles. A server
  // path keeps its fileId when the file is rebuilt, so this tells them apart.
  final Map<String, String> _receivedFileVersions = {};
  final Map<String, String> _serverFiles = {}; // fileId → server path
  final Map<String, String> _serverFileNames = {}; // fileId → display name
  final Map<String, int> _serverFileSizes = {}; // fileId → bytes
  final Map<String, String> _serverFileVersions =
      {}; // fileId → server identity
  final Map<String, String> _downloadServerIds = {}; // fileId → server id
  final Map<String, String> _downloadSessionIds = {}; // fileId → session id
  final Set<String> _downloadingFiles = {}; // fileId set
  final Set<String> _cancelledDownloads = {}; // fileId set
  final Map<String, double> _downloadProgress = {}; // fileId → progress
  final Map<String, String> _downloadErrors = {}; // fileId → error
  final Map<String, Timer> _downloadWatchdogs = {}; // fileId → watchdog timer
  final Map<String, int> _downloadRetryCounts = {}; // fileId → retry count
  final Map<String, double> _lastNotifiedProgress = {}; // throttle UI updates
  final Map<String, Timer> _downloadNotificationTimers = {};
  final Map<String, DateTime> _downloadNotificationLastShownAt = {};
  final Map<String, _DownloadProgressNotification>
  _pendingDownloadNotifications = {};
  final Map<String, int> _downloadReceivedBytes = {}; // fileId → bytes saved
  bool _downloadsDisposed = false;
  final Map<String, DownloadPart> _downloadParts = {};
  final Map<String, Future<void>> _downloadEventQueues = {};
  final Map<String, Future<void>> _downloadJobs = {};
  final Map<String, int> _downloadGenerations = {};
  final Map<String, ResumableHttpDownload> _httpDownloads = {};
  final Map<String, Timer> _downloadRetryTimers = {};
  final Set<String> _downloadStarting = {};
  final Set<String> _socketDownloadStarted = {};
  final Set<String> _resumeDownloadIds = {};
  final Map<String, String> _socketDownloadTokens = {};
  final Map<String, Completer<String?>> _fileBytesCompleters = {};
  final Map<String, Completer<Map<String, dynamic>>>
  _sessionTransferCompleters = {};
  final Map<String, String> _filePathToId = {}; // serverPath → latest fileId
  final Map<String, String> _authRequestServers = {};
  final Map<String, String> _authRequestSessions = {};
  final Map<String, Completer<PrivateIntegrationAuthChallenge>>
  _privateAuthChallengeCompleters = {};
  final Map<String, ({String serverId, String integration})>
  _privateAuthChallengeRoutes = {};
  final Map<String, Completer<PrivateIntegrationAuthOutcome>>
  _privateAuthOutcomeCompleters = {};
  final Set<String> _directPrivateAuthRequestIds = {};
  final Map<String, List<Map<String, dynamic>>> _skillsByServer = {};
  final Map<String, List<Map<String, dynamic>>> _codexSlashCommandsByServer =
      {};
  // Per-session notification toggles
  Set<String> _notifMutedSessions = {};
  final Set<String> _pushRegisteredServers = {};
  final Set<String> _pushDisabledServers = {};
  // Pinned sessions
  Set<String> _pinnedSessionIds = {};
  SessionProjects _projects = SessionProjects();
  final Map<String, Session> _pendingArchivedSessions = {};
  final Map<String, DateTime> _archivedSessionTombstones = {};
  static const Duration _archiveTombstoneTtl = Duration(seconds: 30);
  // Persistent recent CWDs per server (serverId → ordered list, most recent first)
  final Map<String, List<String>> _recentCwds = {};
  // Backends each server supports. Health/auth state is tracked separately in
  // _serverBackendHealth so unhealthy backends can remain visible and repairable.
  final Map<String, List<String>> _serverBackends = {};
  final Map<String, List<Map<String, dynamic>>> _serverCodexCollaborationModes =
      {};
  final Map<String, BackendInstallState> _backendInstallStates = {};
  final Map<String, Timer> _backendInstallAckTimers = {};
  final Map<String, List<Map<String, dynamic>>> _serverBackendHealth = {};
  final Map<String, List<ComputerIssue>> _serverIssues = {};
  final Map<String, Map<String, dynamic>> _serverRuntimeInfo = {};
  final Map<String, ActiveBrowserSession> _activeBrowserSessions = {};
  final Map<String, PushDeliveryCapabilities> _serverPushCapabilities = {};
  final Map<String, _RunningSessionInfo> _runningSessionNotifications = {};
  final SessionLiveState _sessionLiveState = SessionLiveState();
  final SessionTranscriptCache _transcriptCache = SessionTranscriptCache();
  static const _transcriptCacheLimitKey = 'transcript_cache_limit';
  final Map<String, Timer> _scheduledTaskRefreshRetries = {};
  final Map<String, String> _scheduledTaskLoadedRevisions = {};
  String? _viewingSessionId; // set by HomeScreen when user is on that screen
  String? _viewingServerId;
  // The chat screen that last set the viewing state; see clearViewingSession.
  Object? _viewingOwner;
  bool _chatScreenVisible = false;
  bool _appInForeground = true;

  /// What a new chat's drafts are filed under until it has a session ID.
  static const _newChatDraft = '';

  // Per-session input drafts (sessionId → unsent text)
  final Map<String, String> _sessionDrafts = {};
  final _draftStore = BackgroundJsonStore('session-drafts-v1');

  /// Composer files per session, kept and saved like text drafts so switching
  /// away and back keeps them. Secure values are never kept here.
  final Map<String, List<PendingFileAttachment>> _sessionFileDrafts = {};

  /// Composer secrets per session. Memory only, so a typed value never
  /// reaches disk and is gone when the app closes.
  final Map<String, List<PendingSecretAttachment>> _sessionSecretDrafts = {};
  final _fileDraftStore = BackgroundJsonStore('session-file-drafts-v1');
  final _sessionListStore = BackgroundJsonStore('session-lists-v1');

  /// Each server's session list rows as its view sent them, with their hash,
  /// so the first reconnect after a restart gets only what changed.
  final _sessionRowsStore = BackgroundJsonStore('session-rows-v1');
  Future<Map<String, dynamic>?>? _sessionRowsLoad;
  Timer? _sessionRowsSaveTimer;
  final Map<String, String> _savedSessionRowHashes = {};
  final _sessionSettingsStore = BackgroundJsonStore('session-settings-v1');
  // Server and session keys for supervisors whose own agent is idle while
  // delegated agents work, from each server's status_sync.
  final Set<String> _waitingSessionKeys = {};
  static const _maxCachedSessionSettings = 200;
  // Server and session key to its last session_settings, oldest first.
  final Map<String, Map<String, Object?>> _cachedSessionSettings = {};
  Timer? _sessionCacheSaveTimer;
  ConnectionStatus _connectionStatus = ConnectionStatus.disconnected;
  bool _isListening = false;
  bool _listeningStartInFlight = false;
  bool _stopListeningAfterStart = false;
  bool _pushToTalk = false;
  final Map<String, OutgoingRequest> _pendingPromptDispatches = {};
  final Map<String, int> _serverCommandReceiptVersions = {};
  final Map<String, ViewSync> _viewSyncs = {};

  /// A problem with the outbox itself, such as a record that could not be
  /// written. Shown above the composer until the next one replaces it.
  TracedError? outgoingQueueError;
  final OutgoingQueue _outgoingQueue = OutgoingQueue();
  late final Future<void> _outgoingReady;
  Timer? _outgoingTimer;
  final Map<String, int> _outgoingCancelEpochs = {};
  bool _drainingOutgoing = false;
  bool _outgoingDrainRequested = false;
  bool _outgoingDisposed = false;
  final Map<String, DateTime> _outgoingSentAt = {};

  /// Requests the computer answered "pending" for: it has them but has not
  /// saved them yet. They are retried to learn the outcome but no longer hold
  /// later messages to the same chat behind them.
  final Set<String> _outgoingHeldByComputer = {};

  /// The last error for requests that are still retrying, so a send that
  /// keeps failing shows why instead of sitting queued.
  final Map<String, TracedError> _outgoingRetryErrors = {};

  /// Why request [id] is in trouble: its failure, or the error it keeps
  /// retrying past.
  TracedError? deliveryProblem(String id) =>
      _pendingPromptDispatches[id]?.failure ?? _outgoingRetryErrors[id];
  List<OutgoingRequest> get pendingOutgoing =>
      _pendingPromptDispatches.values.toList();
  List<OutgoingRequest> get activeDeliveryProblems =>
      _pendingPromptDispatches.values.where((request) {
        if (deliveryProblem(request.id) == null ||
            request.serverId != (_activeSessionServerId ?? _activeServerId)) {
          return false;
        }
        final sessionId = request.payload['sessionId'];
        return (sessionId != null && sessionId == _activeSessionId) ||
            (_activeSessionId == null &&
                _draftConversationId != null &&
                request.payload['clientConversationId'] ==
                    _draftConversationId) ||
            _messages.any(
              (message) =>
                  message.id == request.id || message.uuid == request.id,
            );
      }).toList();
  final HarnessRateLimitStore _rateLimitStore = HarnessRateLimitStore();
  Timer? _rateLimitExpiryTimer;
  final Map<String, String> _backendAuthRecoveryBySession = {};
  bool _taskPaneCollapsed = false;
  final Map<String, _PendingHardStop> _pendingHardStops = {};
  Future<void> _pendingHardStopPersistence = Future<void>.value();
  bool _ttsEnabled = false;
  // Per-session disallowed tools and system prompt caches
  final Map<String, List<String>> _sessionDisallowedTools = {};
  final Map<String, List<String>> _sessionAdditionalDirectories = {};
  final Map<String, String> _sessionSystemPrompts = {};
  final Map<String, bool> _sessionCodexFastModes = {};
  final Map<String, bool> _sessionClaudeAutoCompact = {};
  final Map<String, int> _sessionClaudeAutoCompactWindows = {};
  final Map<String, int> _serverClaudeAutoCompactWindows = {};
  // Days each server keeps SendFile snapshots; 0 keeps them forever. Absent
  // for servers too old to report it.
  final Map<String, int> _serverSentFileRetentionDays = {};
  final Set<String> _locallyClearedSessions = {};
  String? _lastServerStartedAt; // detect server restarts

  bool _rawMode = false;

  List<SecretMetadata> _secretInventory = [];
  bool _secretInventoryLoading = false;
  String? _secretInventoryError;
  final SecretInventoryRequestTracker _secretInventoryRequestTracker =
      SecretInventoryRequestTracker();
  final Map<String, Completer<SecretMetadata>> _secretWriteCompleters = {};

  /// rerun_windows_setup_elevated requests by requestId. Each completes with
  /// null when setup started, or the reason it did not.
  final Map<String, Completer<String?>> _windowsSetupElevations = {};
  final Map<String, Completer<void>> _secretDeleteCompleters = {};
  final Map<String, Completer<HtmlPlan>> _htmlPlanRenameCompleters = {};
  final Map<String, Completer<void>> _htmlPlanDeleteCompleters = {};
  final Map<String, Completer<List<HtmlPlanRevisionSummary>>>
  _htmlPlanRevisionListCompleters = {};
  final Map<String, Completer<HtmlPlanRevisionDetail>>
  _htmlPlanRevisionDetailCompleters = {};
  final Map<String, Completer<HtmlPlan>> _htmlPlanRollbackCompleters = {};
  final Map<String, ConversationRewindStatus> _conversationRewinds = {};
  final Map<String, Timer> _conversationRewindTimers = {};
  final Map<String, Completer<String>> _outgoingUploadCompleters = {};
  // Per-upload state used to drive UI progress, gate the chunk send-loop on
  // server acks (backpressure), and detect stalled uploads.
  final Map<String, _UploadState> _uploadStates = {};
  final Map<String, UploadAckGate> _uploadAckGates = {};

  // Settings
  String _serverHost = '';
  int _serverPort = 8085;
  String _authToken = '';
  String _defaultCwd = '';
  bool _autoVoiceOnAssist = true;
  bool _condensedToolUsage = false;
  bool _runFinishedSoundEnabled = true;
  final _runFinishedSound = RunFinishedSound();

  // Multi-server
  List<ServerConfig> _serverConfigs = [];
  // Per-server session lists, merged into _sessions
  final Map<String, List<Session>> _perServerSessions = {};
  // Per-server parsed session rows, so a list update re-parses only the rows
  // that changed and every other Session keeps its identity.
  final Map<String, SessionListMemo> _sessionListMemos = {};
  // Per-server installed plugin names (from status_sync)
  final Map<String, List<String>> _serverPlugins = {};
  final Map<String, int> _serverSecretManagementVersions = {};
  final Map<String, int> _serverSessionTransferVersions = {};
  final Map<String, int> _serverCodexGoalVersions = {};
  final Map<String, int> _serverSessionMemoryVersions = {};
  // Servers whose browser sessions take streamed pointer and key events.
  final Set<String> _serversWithBrowserNativeInput = {};
  final Set<String> _serversWithBrowserClose = {};
  final Set<String> _serversWithBrowserStart = {};
  final Set<String> _serversWithBrowserProfileDelete = {};
  final Set<String> _serversWithBrowserProfiles = {};
  final Set<String> _serversWithBackendConfig = {};
  final Set<String> _serversWithBackendSwitch = {};

  /// Computers that keep helper sessions quiet until the user turns one on.
  final Set<String> _serversWithQuietHelpers = {};

  /// Browser starts, profile switches and saves by request ID, waiting for
  /// the server to report the browser running or failed.
  final Map<String, _BrowserRequest> _browserRequests = {};
  int _browserRequestCount = 0;
  final List<Completer<List<BrowserProfile>>> _browserProfileRequests = [];
  final Set<String> _serversWithClaudeBackgroundTasks = {};
  final Set<String> _serversWithToolControls = {};
  final Set<String> _serversWithClaudeAdditionalDirectories = {};
  // Servers that store task dismissals for every device (dismiss_tasks).
  final Set<String> _serversWithTaskDismissals = {};
  final Map<String, CodexGoal?> _codexGoals = {};
  final Set<String> _loadedCodexGoals = {};
  final Set<String> _loadingCodexGoals = {};
  final Map<String, String> _codexGoalErrors = {};
  final Map<String, Completer<CodexGoal?>> _codexGoalCompleters = {};
  final Map<String, SessionMemoryState> _sessionMemories = {};
  final Set<String> _loadingSessionMemories = {};
  final Map<String, String> _sessionMemoryErrors = {};
  final Map<String, Completer<SessionMemoryState>> _sessionMemoryCompleters =
      {};

  // Subscription
  String _subscriberEmail = '';
  String _subscriberToken = ''; // HMAC-signed token from relay
  bool _subscriptionActive = false;
  bool _subscriptionChecked = false;
  String _subscriptionStatus = ''; // "active", "trialing", "owner"
  String _subscriptionProvider = ''; // "google_play", "stripe", "owner"
  DateTime? _trialEnd;
  DateTime? _periodEnd;
  bool _cancelAtPeriodEnd = false;
  DateTime? _subscriptionCheckedAt;
  Future<bool>? _subscriptionCheckInFlight;
  static const Duration _subscriptionRefreshInterval = Duration(hours: 6);

  final Completer<void> _settingsLoaded = Completer<void>();

  /// Done once the saved computers are known and connecting, or never will be.
  final Completer<void> _computersLoaded = Completer<void>();
  Completer<Map<String, dynamic>>? _pendingCwdCheck;
  String? _pendingCwdCheckRequestId;
  String? _pendingCwdCheckServerId;
  Map<String, dynamic>? _lastCwdCheck;
  final Map<String, Completer<Map<String, dynamic>>> _directoryCompleters = {};
  final Map<String, Completer<SdkSessionPage>> _sdkSessionCompleters = {};
  final Map<String, String?> _sdkSessionRequestServers = {};
  final Map<String, String> _sdkSessionRequestCwds = {};
  final Map<String, int> _sdkSessionRequestLimits = {};
  final Map<String, Completer<FileManagerListing>> _fileManagerListCompleters =
      {};
  final Map<String, Completer<FileManagerEntry>> _fileManagerStatCompleters =
      {};
  final Map<String, Completer<Map<String, dynamic>>>
  _fileManagerProtectedCompleters = {};
  final Map<String, Completer<Map<String, dynamic>>>
  _fileManagerOperationCompleters = {};
  final Map<String, Completer<Map<String, dynamic>>>
  _fileManagerTextCompleters = {};
  final Map<String, Completer<Map<String, dynamic>>> _memoryCompleters = {};
  final Map<String, Completer<Map<String, dynamic>>> _backendConfigCompleters =
      {};
  int _sdkSessionsRequestSeq = 0;
  int _directoryRequestSeq = 0;
  Completer<Map<String, dynamic>>? _pendingVersionCheck;
  String? _pendingVersionCheckServerId;
  Completer<Map<String, dynamic>>? _pendingForceUpdate;
  Completer<Map<String, dynamic>?>? _pendingCodexStatus;
  Completer<Map<String, dynamic>?>? _pendingClaudeUsage;
  Completer<Map<String, dynamic>?>? _pendingGeminiUsage;
  final Map<String, Completer<Map<String, dynamic>>> _pendingCodexResets = {};
  final Map<String, String?> _codexResetServers = {};
  final _codexResetAttempts = CodexResetAttempts();
  final Map<String, Completer<bool>> _pushRegistrationCompleters = {};
  final Map<String, Timer> _pushRegistrationRetryTimers = {};
  final Map<String, int> _pushRegistrationRetryAttempts = {};
  StreamSubscription? _messageSub;
  StreamSubscription? _statusSub;
  StreamSubscription<String>? _relaySubscriptionRequiredSub;
  StreamSubscription<ServerPairingChange>? _pairingChangeSub;
  StreamSubscription? _speechResultSub;
  StreamSubscription? _speechStatusSub;
  Timer? _foregroundResumeTimer;

  /// When the OS paused the app. Only a paused app can lose its sockets
  /// silently, so only then does coming back reconnect and resync.
  DateTime? _suspendedAt;

  /// When the app stopped being the resumed one, such as a desktop window
  /// losing focus.
  DateTime? _inactiveSince;

  /// How long the app must have been out of focus before coming back checks
  /// that its socket still answers.
  @visibleForTesting
  Duration idleConnectionCheckAfter = const Duration(seconds: 30);

  /// How long a phone app stays connected after it leaves the screen, or null
  /// on a desktop or in a browser, which stay connected. Pushes come through
  /// Firebase, so nothing is missed while the sockets are closed.
  @visibleForTesting
  Duration? backgroundDisconnectAfter =
      AppPlatform.isAndroid || AppPlatform.isIOS
      ? const Duration(seconds: 20)
      : null;
  Timer? _backgroundDisconnectTimer;

  List<ChatMessage> get messages => _messages;
  List<Session> get sessions => _sessions;
  List<Map<String, dynamic>> get todos =>
      _taskListDismissed ? const [] : visibleTasks(_todos, _dismissedTodoKeys);
  List<Map<String, dynamic>> get scheduledTasks => _scheduledTasks;
  int get unreadScheduledTaskCount =>
      _scheduledTasks.where(scheduledTaskHasUnreadResult).length;
  Stream<ScheduledTaskError> get scheduledTaskErrors =>
      _scheduledTaskErrors.stream;
  Stream<ScheduledTaskSaveResult> get scheduledTaskSaveResults =>
      _scheduledTaskSaveResults.stream;

  /// The full run history of a task once [requestScheduledTaskRuns] got an
  /// answer, else null.
  List<Map<String, dynamic>>? scheduledTaskRuns(
    String serverId,
    String taskId,
  ) => _scheduledTaskRuns['$serverId|$taskId'];

  /// Asks [serverId] for one task's full run history.
  bool requestScheduledTaskRuns(String serverId, String taskId) =>
      _connMgr.sendToServer(serverId, {
        'type': 'get_scheduled_task_runs',
        'taskId': taskId,
      });

  /// Revision of the last task list loaded from [serverId]. It changes with
  /// every list the server sends after a change, so a save is confirmed once
  /// it moves and the list carries the edit.
  String? scheduledTaskRevision(String serverId) =>
      _scheduledTaskLoadedRevisions[serverId];
  List<ArchiveEntry> get archives => _archives;
  Stream<String> get archiveFeedback => _archiveFeedback.stream;
  Stream<Map<String, dynamic>> get terminalEvents => _terminalEvents.stream;
  Stream<Map<String, dynamic>> get backendAuthRequiredEvents =>
      _backendAuthRequiredController.stream;
  Stream<Map<String, dynamic>> get backendAuthResolvedEvents =>
      _backendAuthResolvedController.stream;
  Stream<Map<String, dynamic>> get browserFrameEvents =>
      _browserFrameController.stream;
  Map<String, dynamic>? get terminalStatus => _terminalStatus;
  String? get terminalServerId => _terminalServerId;
  Map<String, dynamic>? get lastUsage => _lastUsage;
  Map<String, dynamic>? get codexStatus => _codexStatus;
  String? get activeSessionId => _activeSessionId;
  String? get activeSessionServerId =>
      _activeSessionServerId ?? _activeServerId;
  String? get activeSessionCwd => _activeSessionCwd;
  String? get activeSessionTitle => _activeSessionTitle;

  /// The open chat's newest agent message, by the rule the server uses for a
  /// session row: the latest main-thread agent text, or for Claude a tool
  /// call written as `[Tool] target`. The session list shows it for the open
  /// session, so the row is as current as the chat instead of waiting for the
  /// next session list. Null when the chat holds no such message.
  String? get activeSessionListPreview {
    final claude =
        _activeSessionBackend == null ||
        _activeSessionBackend!.isEmpty ||
        _activeSessionBackend == 'claude';
    for (final message in _messages.reversed) {
      if (message.sender != MessageSender.assistant ||
          message.parentToolUseId != null) {
        continue;
      }
      final String text;
      if (message.type == MessageType.text) {
        text = message.textContent;
      } else if (claude &&
          message.type == MessageType.toolCall &&
          message.toolName != null) {
        text = toolCallPreview(
          message.toolName!,
          message.toolInput ?? const <String, dynamic>{},
        );
      } else {
        continue;
      }
      final cleaned = _previewStart(text);
      if (cleaned.isEmpty) continue;
      return cleaned;
    }
    return null;
  }

  static final _whitespaceRun = RegExp(r'\s+');

  /// The first 200 characters of [text] with whitespace collapsed. It reads
  /// only the start of the text, so a long streaming reply costs no more
  /// than a short one on every update.
  static String _previewStart(String text) {
    const limit = 200;
    final head = text.length > limit * 5 ? text.substring(0, limit * 5) : text;
    final cleaned = head.replaceAll(_whitespaceRun, ' ').trim();
    if (cleaned.length >= limit) return cleaned.substring(0, limit);
    if (identical(head, text)) return cleaned;
    // Mostly whitespace at the start: read the whole text.
    final all = text.replaceAll(_whitespaceRun, ' ').trim();
    return all.length > limit ? all.substring(0, limit) : all;
  }

  /// The text a session row shows under its title.
  String listPreviewFor(Session session) {
    final open =
        session.id == _activeSessionId &&
        session.serverId == activeSessionServerId;
    return (open ? activeSessionListPreview : null) ?? session.messagePreview;
  }

  List<ActiveBrowserSession> get activeBrowserSessions {
    final sessionId = _activeSessionId;
    final serverId = activeSessionServerId;
    if (sessionId == null || serverId == null) return const [];
    return _activeBrowserSessions.values
        .where(
          (browser) =>
              browser.serverId == serverId && browser.sessionId == sessionId,
        )
        .toList(growable: false);
  }

  SessionRunStats? get activeSessionRunStats {
    final sessionId = _activeSessionId;
    if (sessionId == null) return null;
    return _sessions
        .where(
          (session) =>
              session.id == sessionId &&
              (_activeSessionServerId == null ||
                  session.serverId == _activeSessionServerId),
        )
        .firstOrNull
        ?.runStats;
  }

  List<ChatMessage> get completedRunBoundaries =>
      _messages
          .where((message) => message.type == MessageType.runBoundary)
          .toList()
        ..sort((left, right) => right.timestamp.compareTo(left.timestamp));

  void _applySessionRunStats(
    String sessionId,
    String? serverId,
    SessionRunStats stats,
  ) {
    void updateList(List<Session> sessions) {
      for (var index = 0; index < sessions.length; index++) {
        if (sessions[index].id == sessionId) {
          sessions[index] = sessions[index].copyWith(runStats: stats);
        }
      }
    }

    if (serverId != null && serverId.isNotEmpty) {
      final sessions = _perServerSessions[serverId];
      if (sessions != null) updateList(sessions);
      _rebuildSessionList();
    } else {
      updateList(_sessions);
      for (final sessions in _perServerSessions.values) {
        updateList(sessions);
      }
    }
    _saveSessionCacheSoon();
    if (sessionId == _activeSessionId &&
        (serverId == null ||
            _activeSessionServerId == null ||
            serverId == _activeSessionServerId)) {
      final runtimeServerId =
          serverId ?? _activeSessionServerId ?? _activeServerId;
      final liveRunning = _sessionLiveState.isRunning(
        runtimeServerId,
        sessionId,
      );
      if (stats.current != null) {
        if (shouldRestoreWorkingFromStoredRun(
          hasStoredRun: true,
          liveRunning: liveRunning,
        )) {
          _markSessionRunning(
            sessionId,
            serverId: runtimeServerId,
            startedAt: stats.current!.startedAt,
          );
          _isProcessing = true;
          _startPromptRuntime(
            startedAt: stats.current!.startedAt,
            replace: true,
          );
        } else if (liveRunning == false && !_awaitingPromptStart) {
          _markSessionIdle(sessionId, serverId: runtimeServerId);
          _isProcessing = false;
          _stopPromptRuntime();
        }
      } else if (!_awaitingPromptStart &&
          !_hasPendingHardStop(sessionId, serverId: runtimeServerId)) {
        _markSessionIdle(sessionId, serverId: runtimeServerId);
        _isProcessing = false;
        _stopPromptRuntime();
      }
    }
  }

  bool get _awaitingPromptStart => _isProcessing && _processingSetAt != null;

  // Session notifications
  bool isNotifEnabled(String sessionId) {
    if (_notifMutedSessions.contains(sessionId)) return false;
    final helper = _quietHelper(sessionId);
    return helper == null || helper.notifyUser == true;
  }

  /// The session when it is a helper whose computer decides its
  /// notifications: quiet until the user turns them on there. Null for every
  /// other session, which only this device's own mute silences.
  Session? _quietHelper(String sessionId) {
    for (final session in _sessions) {
      if (session.id != sessionId) continue;
      final onQuietServer = _serversWithQuietHelpers.contains(
        session.serverId.isNotEmpty ? session.serverId : _activeServerId,
      );
      return session.delegatedBySessionId != null && onQuietServer
          ? session
          : null;
    }
    return null;
  }

  bool isPushRegisteredForServer(String serverId) =>
      _pushRegisteredServers.contains(serverId);

  bool isPushDisabledForServer(String serverId) =>
      _pushDisabledServers.contains(serverId);

  PushDeliveryCapabilities? pushCapabilitiesForServer(String serverId) =>
      _serverPushCapabilities[serverId];

  PushDeliveryRouteState pushDeliveryRouteForServer(String serverId) {
    final config = _serverConfigs
        .where((item) => item.id == serverId)
        .firstOrNull;
    return PushDeliveryRouteState.evaluate(
      capabilities: _serverPushCapabilities[serverId],
      relayPaired: config?.isRelayPaired == true,
      hasSubscriberToken: _subscriberToken.isNotEmpty,
      hasRelayAccess: hasCachedRelayAccess,
      activeFirebaseProjectId: PushNotificationService().projectId,
      usesCustomFirebase:
          PushNotificationService().projectId != null &&
          FirebaseProjectConfigurationService.instance.bundledProjectId !=
              null &&
          PushNotificationService().projectId !=
              FirebaseProjectConfigurationService.instance.bundledProjectId,
    );
  }

  int get pushRegisteredServerCount => _pushRegisteredServers.length;

  void toggleSessionNotifications(String sessionId) {
    final helper = _quietHelper(sessionId);
    if (helper != null) {
      // The computer sends the list again with the new choice.
      final msg = {
        'type': 'set_session_notifications',
        'sessionId': sessionId,
        'enabled': !isNotifEnabled(sessionId),
      };
      final serverId = helper.serverId;
      if (serverId.isNotEmpty) {
        _connMgr.sendToServer(serverId, msg);
      } else {
        _ws.send(msg);
      }
      if (_notifMutedSessions.remove(sessionId)) _persistMutedSessions();
      return;
    }
    if (_notifMutedSessions.contains(sessionId)) {
      _notifMutedSessions.remove(sessionId);
    } else {
      _notifMutedSessions.add(sessionId);
    }
    _persistMutedSessions();
    _syncOngoingSessionNotifications();
    notifyListeners();
  }

  void _persistMutedSessions() {
    SharedPreferences.getInstance().then((prefs) {
      prefs.setStringList('notif_muted_sessions', _notifMutedSessions.toList());
    });
  }

  // Session pinning
  bool isSessionPinned(String sessionId) =>
      _pinnedSessionIds.contains(sessionId);

  List<Session> get pinnedSessions =>
      _sessions.where((s) => _pinnedSessionIds.contains(s.id)).toList();

  List<Session> get unpinnedSessions =>
      _sessions.where((s) => !_pinnedSessionIds.contains(s.id)).toList();

  void toggleSessionPin(String sessionId) {
    if (_pinnedSessionIds.contains(sessionId)) {
      _pinnedSessionIds.remove(sessionId);
      account.recordRemoval(VaultList.pins, sessionId);
    } else {
      _pinnedSessionIds.add(sessionId);
    }
    _persistPinnedSessions();
    account.syncSoon();
    notifyListeners();
  }

  void _persistPinnedSessions() {
    SharedPreferences.getInstance().then((prefs) {
      prefs.setStringList('pinned_sessions', _pinnedSessionIds.toList());
    });
  }

  // Projects: the user's named groups of chats. Read them through
  // [sessionProjects] and change them only through the methods below, which
  // save and sync.
  SessionProjects get sessionProjects => _projects;

  /// Creates a project and returns its ID.
  String createProject(String name) {
    final id = _projects.create(name.trim());
    _projectsChanged();
    return id;
  }

  void renameProject(String id, String name) {
    if (!_projects.names.containsKey(id)) return;
    _projects.names[id] = name.trim();
    _projectsChanged();
  }

  void deleteProject(String id) {
    final chats = [
      for (final MapEntry(:key, :value) in _projects.members.entries)
        if (value == id) key,
    ];
    _projects.delete(id);
    account.recordRemoval(VaultList.projects, id);
    for (final sessionId in chats) {
      account.recordRemoval(VaultList.members, sessionId);
    }
    _projectsChanged();
  }

  /// Puts chats in a project, or ungroups them when [projectId] is null.
  void setSessionProject(Iterable<String> sessionIds, String? projectId) {
    final ids = sessionIds.toList();
    _projects.assign(ids, projectId);
    if (projectId == null) {
      for (final sessionId in ids) {
        account.recordRemoval(VaultList.members, sessionId);
      }
    }
    _projectsChanged();
  }

  void _projectsChanged() {
    _persistProjects();
    account.syncSoon();
    notifyListeners();
  }

  void _persistProjects() {
    final encoded = jsonEncode(_projects.toJson());
    SharedPreferences.getInstance().then((prefs) {
      prefs.setString('session_projects', encoded);
    });
  }

  void setViewingSession(
    String? sessionId, {
    String? serverId,
    bool chatScreenVisible = true,
    Object? owner,
  }) {
    _viewingOwner = owner;
    _chatScreenVisible = chatScreenVisible;
    final resolvedServerId = sessionId == null || !chatScreenVisible
        ? null
        : serverId ?? _activeServerId;
    _viewingSessionId = chatScreenVisible ? sessionId : null;
    _viewingServerId = resolvedServerId;
    if (chatScreenVisible && sessionId != null) {
      unawaited(
        _notifications.markSessionCompletionRead(
          _sessionCompletionNotificationId(
            sessionId,
            serverId: resolvedServerId,
          ),
          payload: NotificationService.sessionPayload(
            sessionId,
            serverId: resolvedServerId,
          ),
        ),
      );
    }
    _syncOngoingSessionNotifications();
  }

  /// Clears the viewing state only while [owner] still holds it. A chat
  /// screen replaced by another one is disposed after its successor's
  /// initState, so clearing blindly there would wipe the successor's state.
  void clearViewingSession(Object owner) {
    if (!identical(_viewingOwner, owner)) return;
    setViewingSession(null, chatScreenVisible: false);
  }

  @visibleForTesting
  String? get viewingSessionId => _viewingSessionId;

  /// Get recent CWDs (server-side, keyed by serverId).
  List<String> getRecentCwds({String? serverId}) {
    final key = serverId ?? '';
    return _recentCwds[key] ?? [];
  }

  /// Request recent CWDs from a server.
  void requestRecentCwds({String? serverId}) {
    if (serverId != null) {
      _connMgr.sendToServer(serverId, {'type': 'get_recent_cwds'});
    } else {
      _connMgr.sendToAll({'type': 'get_recent_cwds'});
    }
  }

  /// Record a CWD as recently used (sends to server for persistence).
  void addRecentCwd(String path, {String? serverId}) {
    final sid = serverId ?? _activeServerId;
    if (sid != null) {
      _connMgr.sendToServer(sid, {'type': 'add_recent_cwd', 'cwd': path});
    }
    // Optimistic local update
    final key = sid ?? '';
    final list = _recentCwds[key] ?? [];
    list.remove(path);
    list.insert(0, path);
    if (list.length > 20) list.removeLast();
    _recentCwds[key] = list;
    notifyListeners();
  }

  /// Remove a CWD from the recent list (sends to server for persistence).
  void removeRecentCwd(String path, {String? serverId}) {
    final sid = serverId ?? _activeServerId;
    if (sid != null) {
      _connMgr.sendToServer(sid, {'type': 'remove_recent_cwd', 'cwd': path});
    }
    // Optimistic local update
    final key = sid ?? '';
    _recentCwds[key]?.remove(path);
    notifyListeners();
  }

  void attachTerminal({
    String? serverId,
    String? cwd,
    int cols = 100,
    int rows = 30,
  }) {
    final sid = serverId ?? _activeServerId;
    if (sid == null || sid.isEmpty) return;
    _terminalServerId = sid;
    _connMgr.sendToServer(sid, {
      'type': 'terminal_attach',
      if (cwd != null && cwd.trim().isNotEmpty) 'cwd': cwd.trim(),
      'cols': cols,
      'rows': rows,
    });
  }

  void sendTerminalInput(String data, {String? serverId}) {
    if (data.isEmpty) return;
    final sid = serverId ?? _terminalServerId ?? _activeServerId;
    if (sid == null || sid.isEmpty) return;
    _connMgr.sendToServer(sid, {'type': 'terminal_input', 'data': data});
  }

  void resizeTerminal({
    required int cols,
    required int rows,
    String? serverId,
  }) {
    final sid = serverId ?? _terminalServerId ?? _activeServerId;
    if (sid == null || sid.isEmpty) return;
    _connMgr.sendToServer(sid, {
      'type': 'terminal_resize',
      'cols': cols,
      'rows': rows,
    });
  }

  void detachTerminal({String? serverId}) {
    final sid = serverId ?? _terminalServerId;
    if (sid == null || sid.isEmpty) return;
    _connMgr.sendToServer(sid, {'type': 'terminal_detach'});
  }

  void killTerminal({String? serverId}) {
    final sid = serverId ?? _terminalServerId ?? _activeServerId;
    if (sid == null || sid.isEmpty) return;
    _connMgr.sendToServer(sid, {'type': 'terminal_kill'});
  }

  int _sessionCompletionNotificationId(String sessionId, {String? serverId}) {
    return NotificationService.sessionCompletionId(
      sessionId,
      serverId: serverId,
    );
  }

  bool _isViewingSession(String sessionId, {String? serverId}) {
    if (!_appInForeground || _viewingSessionId != sessionId) return false;
    if (AppPlatform.isWindows &&
        (!DesktopWindowService.instance.value.visible ||
            !DesktopWindowService.instance.value.active)) {
      return false;
    }
    final viewingServerId = _viewingServerId;
    if (serverId != null &&
        serverId.isNotEmpty &&
        viewingServerId != null &&
        viewingServerId.isNotEmpty) {
      return viewingServerId == serverId;
    }
    return true;
  }

  String _runningSessionKey(String serverId, String sessionId) {
    return '$serverId\u0001$sessionId';
  }

  void _syncOngoingSessionNotifications() {
    // WebSocket state never creates Android notifications. FCM owns creation;
    // authoritative session state is only allowed to remove stale FCM cards.
  }

  Future<void> _settleOngoingSessionNotification(
    String sessionId,
    String serverId, {
    DateTime? runStartedAt,
  }) async {
    // Persist the terminal boundary before cancelling. If an older periodic
    // session_running push arrives late, the FCM handler will reject it rather
    // than resurrecting the ongoing card we just removed.
    await PushNotificationService.recordSessionFinished(
      sessionId: sessionId,
      serverId: serverId,
      runStartedAt: runStartedAt,
    );
    await _notifications.cancel(
      NotificationService.sessionOngoingId(sessionId, serverId: serverId),
    );
  }

  Future<void> _reconcileOngoingSessionNotificationsForServer(
    String serverId,
    Set<String> runningSessionIds,
    Set<String> expectedNotificationSessionIds,
  ) async {
    final expectedNotificationIds = expectedNotificationSessionIds
        .map(
          (sessionId) => NotificationService.sessionOngoingId(
            sessionId,
            serverId: serverId,
          ),
        )
        .toSet();
    final recovered = await _notifications.removeStaleActiveSessionsForServer(
      serverId: serverId,
      expectedNotificationIds: expectedNotificationIds,
    );
    for (final notification in recovered) {
      // Quiet scheduled work is still running; its card is intentionally
      // absent, but it must not be marked finished and poison this run's FCM
      // startedAt boundary.
      if (runningSessionIds.contains(notification.sessionId)) continue;
      await PushNotificationService.recordSessionFinished(
        sessionId: notification.sessionId,
        serverId: notification.serverId ?? serverId,
        runStartedAt: notification.startedAt,
      );
    }
  }

  String _sessionTitleFor(String sessionId, {String? serverId}) {
    final exact = _sessions
        .where(
          (s) =>
              s.id == sessionId &&
              (serverId == null || serverId.isEmpty || s.serverId == serverId),
        )
        .firstOrNull;
    if (exact != null) {
      return exact.title.isNotEmpty ? exact.title : exact.cwd;
    }
    if (sessionId == _activeSessionId) return _sessionTitle();
    return 'Session';
  }

  void _markSessionRunning(
    String? sessionId, {
    String? serverId,
    String? titleOverride,
    DateTime? startedAt,
    bool compacting = false,
    bool suppressOngoingNotification = false,
    bool sync = true,
  }) {
    if (sessionId == null || sessionId.isEmpty) return;
    final sid = serverId ?? _activeServerId ?? '';
    final config = sid.isEmpty
        ? null
        : _serverConfigs.where((c) => c.id == sid).firstOrNull;
    _runningSessionNotifications[_runningSessionKey(
      sid,
      sessionId,
    )] = _RunningSessionInfo(
      sessionId: sessionId,
      serverId: sid,
      serverName: config?.name ?? '',
      title: titleOverride?.trim().isNotEmpty == true
          ? titleOverride!.trim()
          : _sessionTitleFor(sessionId, serverId: sid),
      startedAt: startedAt,
      compacting: compacting,
      suppressOngoingNotification: suppressOngoingNotification,
    );
    if (sync) _syncOngoingSessionNotifications();
  }

  void _markSessionIdle(
    String? sessionId, {
    String? serverId,
    bool notifyCompletion = true,
  }) {
    if (sessionId == null || sessionId.isEmpty) return;
    if (AppPlatform.isWindows && notifyCompletion) {
      final sid = serverId ?? _activeServerId ?? '';
      final running =
          _runningSessionNotifications[_runningSessionKey(sid, sessionId)];
      if (running != null &&
          !running.suppressOngoingNotification &&
          !_isViewingSession(sessionId, serverId: sid)) {
        unawaited(
          _notifications.showSessionCompletion(
            id: _sessionCompletionNotificationId(sessionId, serverId: sid),
            title: running.title,
            body: 'Agent finished. Open the session to review.',
            payload: NotificationService.sessionPayload(
              sessionId,
              serverId: sid,
            ),
          ),
        );
      }
    }
    final matchingKeys = _runningSessionNotifications.keys.where((key) {
      final info = _runningSessionNotifications[key];
      if (info == null || info.sessionId != sessionId) return false;
      if (serverId == null || serverId.isEmpty) return true;
      return info.serverId == serverId;
    }).toList();
    final targets = <String, DateTime?>{
      for (final key in matchingKeys)
        if (_runningSessionNotifications[key] case final info?)
          info.serverId: info.startedAt,
    };
    if (targets.isEmpty) {
      targets[serverId ?? _activeServerId ?? ''] = null;
    }
    for (final key in matchingKeys) {
      _runningSessionNotifications.remove(key);
    }
    for (final target in targets.entries) {
      unawaited(
        _settleOngoingSessionNotification(
          sessionId,
          target.key,
          runStartedAt: target.value,
        ),
      );
    }
    _syncOngoingSessionNotifications();
    if (sessionId == _activeSessionId) {
      scheduleMicrotask(_verifyVisibleTranscript);
    }
  }

  void _replaceRunningSessionsForServer(
    String? serverId,
    Set<String> runningSessionIds,
    Map<String, DateTime?> startedAtBySessionId, {
    Map<String, String> titlesBySessionId = const <String, String>{},
    Set<String> compactingSessionIds = const <String>{},
    Set<String> suppressOngoingSessionIds = const <String>{},
  }) {
    final sid = serverId ?? '';
    final prefix = '$sid\u0001';
    final stoppedSessions = _runningSessionNotifications.values
        .where(
          (info) =>
              info.serverId == sid &&
              !runningSessionIds.contains(info.sessionId),
        )
        .toList();
    for (final info in stoppedSessions) {
      unawaited(
        _settleOngoingSessionNotification(
          info.sessionId,
          sid,
          runStartedAt: info.startedAt,
        ),
      );
    }
    _runningSessionNotifications.removeWhere(
      (key, _) => key.startsWith(prefix),
    );
    for (final sessionId in runningSessionIds) {
      _markSessionRunning(
        sessionId,
        serverId: sid,
        titleOverride: titlesBySessionId[sessionId],
        startedAt: startedAtBySessionId[sessionId],
        compacting: compactingSessionIds.contains(sessionId),
        suppressOngoingNotification: suppressOngoingSessionIds.contains(
          sessionId,
        ),
        sync: false,
      );
    }
    final expectedNotificationSessions = runningSessionIds.difference(
      suppressOngoingSessionIds,
    );
    unawaited(
      _reconcileOngoingSessionNotificationsForServer(
        sid,
        runningSessionIds,
        expectedNotificationSessions,
      ),
    );
    _syncOngoingSessionNotifications();
  }

  bool _shouldDisplayForegroundPushNotification(Map<String, dynamic> data) {
    final kind = data['kind'] as String? ?? '';
    final pushServerId = data['serverId'] as String?;
    final pendingServerId = _activeSessionServerId ?? _activeServerId;
    if (_appInForeground &&
        _chatScreenVisible &&
        isPendingNewSession &&
        kind == 'session_started' &&
        (pushServerId == null ||
            pushServerId.isEmpty ||
            pendingServerId == null ||
            pendingServerId.isEmpty ||
            pushServerId == pendingServerId)) {
      return false;
    }
    return shouldDisplayForegroundSessionNotification(
      data: data,
      appInForeground: _appInForeground,
      viewingSessionId: _viewingSessionId,
      viewingServerId: _viewingServerId,
      mutedSessionIds: _notifMutedSessions,
    );
  }

  String _sessionTitle() {
    for (final s in _sessions) {
      if (s.id == _activeSessionId) {
        return s.title.isNotEmpty ? s.title : s.cwd;
      }
    }
    return 'Session';
  }

  /// Save a draft for the current session (persists to disk).
  void saveDraft(String text, [String? sessionId]) {
    final id = sessionId ?? _activeSessionId ?? _newChatDraft;
    if ((_sessionDrafts[id] ?? '') == text) return;
    if (text.isEmpty) {
      _sessionDrafts.remove(id);
    } else {
      _sessionDrafts[id] = text;
    }
    _persistDrafts();
  }

  /// The new chat got its ID: what is in its composer goes with it.
  void _moveNewChatDrafts(String sessionId) {
    if (moveSessionMapEntry(_sessionDrafts, _newChatDraft, sessionId)) {
      _persistDrafts();
    }
    moveSessionMapEntry(_sessionSecretDrafts, _newChatDraft, sessionId);
    if (moveSessionMapEntry(_sessionFileDrafts, _newChatDraft, sessionId)) {
      _saveFileDrafts();
    }
  }

  /// Get the saved draft for a session (or current session).
  String getDraft([String? sessionId]) {
    return _sessionDrafts[sessionId ?? _activeSessionId ?? _newChatDraft] ?? '';
  }

  void _persistDrafts() {
    unawaited(
      _draftStore.save(Map<String, dynamic>.from(_sessionDrafts)).catchError((
        Object error,
      ) {
        debugPrint('[Drafts] Failed to save drafts: $error');
      }),
    );
  }

  /// Records the open session's composer files and secrets. Call after each
  /// change.
  void _composerAttachmentsChanged() {
    final id = _activeSessionId ?? _newChatDraft;
    if (_pendingSecretAttachments.isEmpty) {
      _sessionSecretDrafts.remove(id);
    } else {
      _sessionSecretDrafts[id] = [..._pendingSecretAttachments];
    }
    if (_pendingFileAttachments.isEmpty) {
      if (_sessionFileDrafts.remove(id) == null) return;
    } else {
      _sessionFileDrafts[id] = [..._pendingFileAttachments];
    }
    _saveFileDrafts();
  }

  void _saveFileDrafts() {
    unawaited(
      _fileDraftStore
          .save({
            for (final entry in _sessionFileDrafts.entries)
              entry.key: [for (final file in entry.value) file.toJson()],
          })
          .catchError((Object error) {
            debugPrint('[Drafts] Failed to save attachments: $error');
          }),
    );
  }

  /// Puts the open session's saved files and secrets back in the composer,
  /// skipping files that no longer exist.
  void _restoreComposerAttachments() {
    final id = _activeSessionId ?? _newChatDraft;
    final files = _sessionFileDrafts[id];
    if (files != null && _pendingFileAttachments.isEmpty) {
      _pendingFileAttachments.addAll(files.where((file) => file.exists));
    }
    final secrets = _sessionSecretDrafts[id];
    if (secrets != null && _pendingSecretAttachments.isEmpty) {
      _pendingSecretAttachments.addAll(secrets);
    }
  }

  Future<void> _loadDrafts() async {
    try {
      final data = await _fileDraftStore.load();
      for (final MapEntry(:key, :value) in (data ?? const {}).entries) {
        if (value is! List) continue;
        final files = value.map(PendingFileAttachment.fromJson).nonNulls;
        if (files.isNotEmpty) {
          _sessionFileDrafts.putIfAbsent(key, () => files.toList());
        }
      }
      _restoreComposerAttachments();
    } catch (error) {
      debugPrint('[Drafts] Failed to load attachments: $error');
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = await _draftStore.load(
        legacyPreferences: prefs,
        legacyKey: 'session_drafts',
      );
      if (data == null) return;
      for (final entry in data.entries) {
        if (entry.value is String) {
          _sessionDrafts.putIfAbsent(entry.key, () => entry.value as String);
        }
      }
      // The composer may already be up without its saved text.
      notifyListeners();
    } catch (error) {
      debugPrint('[Drafts] Failed to load drafts: $error');
    }
  }

  ConnectionStatus get connectionStatus => _connectionStatus;
  bool get isListening => _isListening;
  bool get pushToTalk => _pushToTalk;
  set pushToTalk(bool v) {
    _pushToTalk = v;
    SharedPreferences.getInstance().then((p) => p.setBool('push_to_talk', v));
    notifyListeners();
  }

  bool get isProcessing => _isProcessing;

  /// When the running prompt started. The chat's status row ticks its own
  /// elapsed label from this, so the provider does not notify every second.
  DateTime? get currentPromptStartedAt =>
      _isProcessing ? _currentPromptStartedAt : null;

  bool get isCompacting => _isCompacting;
  bool get requiresAction => _requiresAction;
  String? get permissionMode => _permissionMode;
  bool get isPlanMode => _permissionMode == 'plan';
  HarnessRateLimit? get fiveHourRateLimit =>
      _activeRateLimit(HarnessRateLimitWindow.fiveHour);
  HarnessRateLimit? get weeklyRateLimit =>
      _activeRateLimit(HarnessRateLimitWindow.weekly);
  bool get isRateLimited =>
      fiveHourRateLimit != null || weeklyRateLimit != null;
  double? get rateLimitUtilization =>
      fiveHourRateLimit?.utilizationPercent ??
      weeklyRateLimit?.utilizationPercent;
  bool get isRetrying => _isRetrying;
  String? get activeHookName => _activeHookName;
  String? get backendAuthRecoveryMessage => _activeSessionId == null
      ? null
      : _backendAuthRecoveryBySession[_activeSessionId];
  List<String> serverPlugins(String serverId) => _serverPlugins[serverId] ?? [];
  List<Map<String, dynamic>> backendHealthForServer(String serverId) =>
      _serverBackendHealth[serverId] ?? const <Map<String, dynamic>>[];
  Map<String, dynamic> serverRuntimeInfo(String serverId) =>
      Map.unmodifiable(_serverRuntimeInfo[serverId] ?? const {});

  /// Whether the computer's server can search all of its chats.
  bool serverSupportsSessionSearch(String serverId) =>
      serverVersionSupportsSessionSearch(
        _serverRuntimeInfo[serverId]?['version']?.toString(),
      );

  /// True when a Windows computer was installed without administrator rights.
  bool isLimitedWindowsInstall(String serverId) =>
      _serverRuntimeInfo[serverId]?['windowsElevated'] == false;

  /// Whether [serverId] can rerun its own setup as administrator.
  bool canRerunWindowsSetupElevated(String serverId) =>
      _serverRuntimeInfo[serverId]?['windowsSetupElevationVersion'] is int;

  /// Asks [serverId] to rerun its setup as administrator. Windows shows its
  /// consent prompt on that computer, so someone there has to approve it.
  /// Returns null once setup is running, or why it is not.
  Future<String?> rerunWindowsSetupElevated(String serverId) {
    final requestId = 'elevate_${DateTime.now().microsecondsSinceEpoch}';
    final completer = Completer<String?>();
    _windowsSetupElevations[requestId] = completer;
    final sent = _connMgr.sendToServer(serverId, {
      'type': 'rerun_windows_setup_elevated',
      'requestId': requestId,
    });
    if (!sent) {
      _windowsSetupElevations.remove(requestId);
      return Future.value('${_computerName(serverId)} is offline');
    }
    // The computer waits up to 10 minutes for someone to answer the prompt.
    return completer.future.timeout(
      const Duration(minutes: 11),
      onTimeout: () {
        _windowsSetupElevations.remove(requestId);
        return '${_computerName(serverId)} did not answer';
      },
    );
  }

  /// Problems on the computer to fix by hand. See [ComputerIssue].
  List<ComputerIssue> issuesForServer(String serverId) =>
      _serverIssues[serverId] ?? const [];

  /// See [backendWarningFor] for the rule.
  Map<String, dynamic>? backendWarningForServer(String serverId) =>
      backendWarningFor(backendHealthForServer(serverId));

  Map<String, dynamic>? get contextUsage => _contextUsage;
  List<String> get promptSuggestions => _promptSuggestions;
  List<dynamic>? get supportedCommands => _supportedCommands;
  List<dynamic>? get supportedAgents => _supportedAgents;
  String get codexCollaborationMode => _codexCollaborationMode;

  DateTime? _parseServerDateTime(dynamic value) {
    if (value is! String || value.isEmpty) return null;
    return DateTime.tryParse(value)?.toLocal();
  }

  DateTime? _activeStartedAtFromStatusSync(Map<String, dynamic> msg) {
    final sessionId = _activeSessionId;
    final values = msg['sessionActiveStartedAt'];
    if (sessionId == null || values is! Map) return null;
    return _parseServerDateTime(values[sessionId]);
  }

  void _startPromptRuntime({
    DateTime? startedAt,
    bool replace = false,
    String? titleOverride,
    bool suppressOngoingNotification = false,
  }) {
    final effectiveStartedAt = startedAt ?? DateTime.now();
    if (replace || _currentPromptStartedAt == null) {
      _currentPromptStartedAt = effectiveStartedAt;
    }
    // Only a safety net that clears the start time if processing ends
    // without an explicit stop. The elapsed label ticks on its own.
    _promptRuntimeTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_isProcessing || _currentPromptStartedAt == null) {
        _stopPromptRuntime();
      }
    });
    _markSessionRunning(
      _activeSessionId,
      serverId: _activeServerId,
      titleOverride: titleOverride,
      startedAt: _currentPromptStartedAt,
      compacting: _isCompacting,
      suppressOngoingNotification: suppressOngoingNotification,
    );
  }

  void _stopPromptRuntime() {
    _processingSetAt = null;
    _currentPromptStartedAt = null;
    _promptRuntimeTimer?.cancel();
    _promptRuntimeTimer = null;
  }

  List<Map<String, dynamic>> get codexCollaborationModes {
    final serverId = _activeServerId ?? _serverConfigs.firstOrNull?.id;
    if (serverId == null) {
      return const [
        {'id': 'default', 'name': 'Default'},
      ];
    }
    return _serverCodexCollaborationModes[serverId] ??
        const [
          {'id': 'default', 'name': 'Default'},
        ];
  }

  String _cleanSlashName(String value) {
    final trimmed = value.trim();
    if (trimmed.length >= 2) {
      final first = trimmed[0];
      final last = trimmed[trimmed.length - 1];
      if ((first == '"' && last == '"') || (first == "'" && last == "'")) {
        return trimmed.substring(1, trimmed.length - 1);
      }
    }
    return trimmed;
  }

  List<Map<String, dynamic>> get slashCommands {
    if (_activeSessionBackend == 'gemini') {
      final merged = <String, Map<String, dynamic>>{};
      for (final raw in _supportedCommands ?? const []) {
        if (raw is! Map) continue;
        final mapped = Map<String, dynamic>.from(raw);
        if (mapped['agent'] != null && mapped['agent'] != 'gemini') continue;
        final name = _cleanSlashName(
          (mapped['name'] ?? '').toString(),
        ).replaceFirst(RegExp(r'^/+'), '');
        if (name.isEmpty) continue;
        merged[name.toLowerCase()] = {
          ...mapped,
          'name': name,
          'kind': mapped['kind'] ?? 'command',
          'agent': 'gemini',
        };
      }
      final result = merged.values.toList()
        ..sort((a, b) => (a['name'] as String).compareTo(b['name'] as String));
      return result;
    }
    if (_activeSessionBackend == 'codex') {
      final serverId = _activeServerId;
      if (serverId == null) return const [];
      final nativeCommands = (_codexSlashCommandsByServer[serverId] ?? const [])
          .map((command) {
            final mapped = Map<String, dynamic>.from(command);
            return {
              ...mapped,
              'name': _cleanSlashName((mapped['name'] ?? '').toString()),
              'kind': 'command',
              'agent': 'codex',
            };
          })
          .where((command) {
            return (command['name'] as String? ?? '').isNotEmpty &&
                (command['name'] as String) != 'skills';
          })
          .toList();
      final skills = _skillsByServer[serverId] ?? const [];
      final skillCommands = skills
          .where(
            (skill) =>
                skill['agent'] == 'codex' &&
                skill['format'] == 'skill' &&
                (skill['name'] as String? ?? '').isNotEmpty,
          )
          .map((skill) {
            final cleanName = _cleanSlashName(skill['name'] as String? ?? '');
            return {
              ...skill,
              'name': cleanName,
              'kind': 'skill',
              'agent': 'codex',
            };
          })
          .toList();
      // The session's own list from Codex (skills/list and installed plugin
      // skills) knows paths and enabled state, so its entries replace the
      // SKILL.md scan's by name. The scan still covers a session whose list
      // has not arrived.
      final fromCodex = (_supportedCommands ?? const [])
          .whereType<Map>()
          .map((command) => Map<String, dynamic>.from(command))
          .where((command) => command['agent'] == 'codex')
          .map(
            (command) => {
              ...command,
              'name': _cleanSlashName((command['name'] ?? '').toString()),
            },
          )
          .where((command) => (command['name'] as String).isNotEmpty)
          .toList();
      final merged = <String, Map<String, dynamic>>{};
      for (final command in fromCodex) {
        merged[(command['name'] as String).toLowerCase()] = command;
      }
      for (final command in [...nativeCommands, ...skillCommands]) {
        merged.putIfAbsent(
          (command['name'] as String).toLowerCase(),
          () => command,
        );
      }
      final result = merged.values.toList();
      result.sort((a, b) {
        final kindOrder =
            (a['kind'] == 'command' ? 0 : 1) - (b['kind'] == 'command' ? 0 : 1);
        if (kindOrder != 0) return kindOrder;
        return (a['name'] as String? ?? '').compareTo(
          b['name'] as String? ?? '',
        );
      });
      return result;
    }

    final merged = <String, Map<String, dynamic>>{};
    final commands = _supportedCommands ?? const [];
    for (final command
        in commands
            .map((cmd) {
              if (cmd is Map) {
                final mapped = Map<String, dynamic>.from(cmd);
                return {
                  ...mapped,
                  'name': _cleanSlashName((mapped['name'] ?? '').toString()),
                  'kind': 'command',
                  'agent': 'claude',
                };
              }
              return {
                'name': _cleanSlashName(cmd.toString()),
                'description': '',
                'kind': 'command',
                'agent': 'claude',
              };
            })
            .where((cmd) => (cmd['name'] as String? ?? '').isNotEmpty)) {
      merged[(command['name'] as String).toLowerCase()] = command;
    }

    final serverId = _activeServerId;
    final skills = serverId == null
        ? const <Map<String, dynamic>>[]
        : _skillsByServer[serverId] ?? const <Map<String, dynamic>>[];
    final localClaudeCommands = skills
        .where(
          (skill) =>
              skill['agent'] == 'claude' &&
              (skill['name'] as String? ?? '').isNotEmpty,
        )
        .map((skill) {
          final cleanName = _cleanSlashName(skill['name'] as String? ?? '');
          return {
            ...skill,
            'name': cleanName,
            'kind': skill['format'] == 'skill' ? 'skill' : 'command',
            'agent': 'claude',
          };
        })
        .where((cmd) => (cmd['name'] as String? ?? '').isNotEmpty);
    for (final command in localClaudeCommands) {
      merged.putIfAbsent(
        (command['name'] as String).toLowerCase(),
        () => command,
      );
    }

    final result = merged.values.toList();
    result.sort(
      (a, b) =>
          (a['name'] as String? ?? '').compareTo(b['name'] as String? ?? ''),
    );
    return result;
  }

  bool get taskPaneCollapsed => _taskPaneCollapsed;
  set taskPaneCollapsed(bool v) {
    _taskPaneCollapsed = v;
    notifyListeners();
  }

  void clearPromptSuggestions() {
    _promptSuggestions = [];
    notifyListeners();
  }

  bool get isLoadingHistory => _isLoadingHistory;
  String? get historyRefreshError => _historyRefreshError;
  bool get isRefreshingHistory => _isRefreshingHistory;
  bool get isLoadingMore => _isLoadingMore;
  int get historyWindowRevision => _historyWindowRevision;
  bool get hasMoreHistory => _historyOffset > 0;

  /// History entries before the oldest loaded one.
  int get olderHistoryCount => _historyOffset;

  /// Set before the chat opens, which may be in a tab or window with a state
  /// of its own, so it is kept outside every chat's state.
  NotificationTranscriptFocus? _toolCardFocus;

  /// Makes the chat scroll to a tool card once it is open.
  void focusToolCard(
    String toolUseId, {
    required String sessionId,
    required String serverId,
  }) {
    _toolCardFocus = NotificationTranscriptFocus(
      sessionId: sessionId,
      serverId: serverId,
      toolUseId: toolUseId,
    );
    notifyListeners();
  }

  NotificationTranscriptFocus? get notificationTranscriptFocus =>
      _focusForOpenChat(_toolCardFocus) ??
      _focusForOpenChat(_notificationTranscriptFocus);

  NotificationTranscriptFocus? _focusForOpenChat(
    NotificationTranscriptFocus? focus,
  ) {
    if (focus == null || focus.sessionId != _activeSessionId) return null;
    final focusServerId = focus.serverId;
    if (focusServerId != null &&
        focusServerId.isNotEmpty &&
        _activeSessionServerId != null &&
        _activeSessionServerId!.isNotEmpty &&
        focusServerId != _activeSessionServerId) {
      return null;
    }
    return focus;
  }

  bool get rawMode => _rawMode;
  List<SdkItem> get rawItems => _rawItems;
  bool get ttsEnabled => _ttsEnabled;
  String get effort => _effort;
  bool get codexFastMode => _codexFastMode;
  bool get claudeAutoCompactEnabled => _claudeAutoCompactEnabled;
  int? get claudeAutoCompactWindowOverride => _claudeAutoCompactWindowOverride;
  int? get claudeAutoCompactWindowEffective =>
      _claudeAutoCompactWindowOverride ??
      serverClaudeAutoCompactWindow(_activeSessionServerId ?? _activeServerId);
  Map<String, dynamic> get thinking => _thinking;
  Map<String, Map<String, dynamic>> get backgroundTasks => _backgroundTasks;

  Set<String> _activeBackgroundTaskIds() {
    final ids = _backgroundTasks.entries
        .where((entry) {
          final status = entry.value['status']?.toString() ?? 'running';
          return status == 'running' || status == 'started';
        })
        .map((entry) => entry.key)
        .toSet();
    for (final entry in _subagentTasks.entries) {
      final task = entry.value;
      final status = task['status']?.toString() ?? 'running';
      if (task['isBackgrounded'] == true &&
          (status == 'running' || status == 'pending' || status == 'paused')) {
        ids.add(entry.key);
        final taskId = task['taskId']?.toString();
        if (taskId != null && taskId.isNotEmpty) ids.add(taskId);
      }
    }
    for (final entry in _workflowTasks.entries) {
      final status = entry.value['status']?.toString() ?? 'running';
      if (status == 'running' || status == 'pending' || status == 'paused') {
        ids.add(entry.key);
      }
    }
    return ids;
  }

  Map<String, Map<String, dynamic>> get subagentTasks => _subagentTasks;
  Map<String, Map<String, dynamic>> get workflowTasks => _workflowTasks;

  /// Active tasks for the bottom pane: bg tasks + non-dismissed subagents
  Map<String, Map<String, dynamic>> get activePaneTasks {
    final combined = <String, Map<String, dynamic>>{};
    for (final e in _backgroundTasks.entries) {
      combined[e.key] = {...e.value, '_kind': 'bash'};
    }
    for (final e in _subagentTasks.entries) {
      if (e.value['dismissed'] == true) continue;
      combined[e.key] = {...e.value, '_kind': 'subagent'};
    }
    for (final e in _workflowTasks.entries) {
      if (e.value['dismissed'] == true) continue;
      combined[e.key] = {...e.value, '_kind': 'workflow'};
    }
    return combined;
  }

  void dismissSubagent(String toolUseId) {
    if (_subagentTasks.containsKey(toolUseId)) {
      _subagentTasks[toolUseId]!['dismissed'] = true;
      _saveDismissedSubagents();
      notifyListeners();
    }
  }

  void dismissWorkflow(String taskId) {
    if (_workflowTasks.containsKey(taskId)) {
      _workflowTasks[taskId]!['dismissed'] = true;
      _saveDismissedWorkflows();
      notifyListeners();
    }
  }

  void _saveDismissedWorkflows() {
    if (_activeSessionId == null) return;
    final ids = _workflowTasks.entries
        .where((entry) => entry.value['dismissed'] == true)
        .map((entry) => entry.key)
        .toList();
    SharedPreferences.getInstance().then((prefs) {
      prefs.setStringList('dismissed_workflows_$_activeSessionId', ids);
    });
  }

  void _loadDismissedWorkflows() {
    if (_activeSessionId == null) return;
    SharedPreferences.getInstance().then((prefs) {
      final ids =
          prefs.getStringList('dismissed_workflows_$_activeSessionId') ?? [];
      for (final id in ids) {
        if (_workflowTasks.containsKey(id)) {
          _workflowTasks[id]!['dismissed'] = true;
        }
      }
      if (ids.isNotEmpty) notifyListeners();
    });
  }

  void _saveDismissedSubagents() {
    if (_activeSessionId == null) return;
    final ids = _subagentTasks.entries
        .where((e) => e.value['dismissed'] == true)
        .map((e) => e.key)
        .toList();
    SharedPreferences.getInstance().then((prefs) {
      prefs.setStringList('dismissed_subagents_$_activeSessionId', ids);
    });
  }

  void _loadDismissedSubagents() {
    if (_activeSessionId == null) return;
    SharedPreferences.getInstance().then((prefs) {
      final ids =
          prefs.getStringList('dismissed_subagents_$_activeSessionId') ?? [];
      for (final id in ids) {
        if (_subagentTasks.containsKey(id)) {
          _subagentTasks[id]!['dismissed'] = true;
        }
      }
      if (ids.isNotEmpty) notifyListeners();
    });
  }

  /// Messages filtered for main chat: excludes subagent children
  List<ChatMessage> get filteredMessages {
    final visible = _messages.where((m) {
      if (m.parentToolUseId == null) return true;
      // Keep if parent is not a tracked subagent (could be other nesting)
      return !_subagentTasks.containsKey(m.parentToolUseId);
    }).toList();

    // Pending injected prompts are a live queue affordance, not settled
    // transcript position. Keep them visually pinned to the bottom until the
    // server confirms the agent received them; then they fall back into the
    // normal message order used by history.
    if (_pendingInjectedMessageCount == 0) return visible;

    final queued = visible.where(_isPendingInjectedMessage).toList();
    if (queued.isEmpty) return visible;

    return [...visible.where((m) => !queued.contains(m)), ...queued];
  }

  /// Get child messages for a subagent by its toolUseId
  List<ChatMessage> getSubagentChildren(String toolUseId) {
    return _messages.where((m) => m.parentToolUseId == toolUseId).toList();
  }

  bool get hasAttachment =>
      _pendingFileAttachments.isNotEmpty ||
      _pendingSecretAttachments.isNotEmpty;
  List<PendingFileAttachment> get pendingFileAttachments =>
      List.unmodifiable(_pendingFileAttachments);
  List<PendingSecretAttachment> get pendingSecretAttachments =>
      List.unmodifiable(_pendingSecretAttachments);
  List<SecretMetadata> get secretInventory =>
      List.unmodifiable(_secretInventory);
  bool get secretInventoryLoading => _secretInventoryLoading;
  String? get secretInventoryError => _secretInventoryError;
  List<HtmlPlan> get htmlPlans => List.unmodifiable(_htmlPlans);
  bool get htmlPlansLoading => _htmlPlansLoading;
  String? get htmlPlansError => _htmlPlansError;
  double? get uploadProgress => _uploadProgress;
  List<TtsVoice> get ttsVoices => _tts.availableVoices;
  TtsVoice? get selectedTtsVoice => _tts.selectedVoice;
  TtsEngineMode get ttsEngineMode => _ttsEngineMode;
  bool get elevenLabsEnabled => _elevenLabsEnabled;
  bool get hasElevenLabsApiKey => _elevenLabsEngine.hasApiKey;
  ElevenLabsModel get elevenLabsModel => _elevenLabsModel;
  double get elevenLabsSpeechRate => _elevenLabsEngine.speechRate;
  String? get elevenLabsPreviewLoadingVoiceId =>
      _elevenLabsPreviewLoadingVoiceId;
  List<TtsEngineVoice> get elevenLabsVoices =>
      _elevenLabsEngine.availableVoices;
  TtsEngineVoice? get selectedElevenLabsVoice =>
      _elevenLabsEngine.selectedVoice;
  bool get elevenLabsVoicesLoading => _elevenLabsVoicesLoading;
  String? get elevenLabsVoicesError => _elevenLabsVoicesError;
  TtsEngine get activeTtsEngine => _activeTtsEngine;
  TtsPlaybackState get ttsPlaybackState {
    final engineState = _activeTtsEngine.playbackState.value;
    if (engineState.visible) return engineState;
    final pendingText = _replaySpeakingText;
    if (pendingText != null && pendingText.isNotEmpty) {
      return TtsPlaybackState(
        status: TtsPlaybackStatus.loading,
        text: pendingText,
      );
    }
    return engineState;
  }

  KokoroModelManager get kokoroModelManager => _kokoroModelManager;
  KokoroDeviceEngine get kokoroDeviceEngine => _kokoroDeviceEngine;
  List<TtsEngineVoice> get ttsEngineVoices => _activeTtsEngine.availableVoices;
  TtsEngineVoice? get selectedTtsEngineVoice => _activeTtsEngine.selectedVoice;
  String get serverHost => _serverHost;
  int get serverPort => _serverPort;
  String get authToken => _authToken;
  String get defaultCwd => _defaultCwd;
  bool get autoVoiceOnAssist => _autoVoiceOnAssist;
  bool get condensedToolUsage => _condensedToolUsage;

  /// Whether a run finishing in the session on screen plays a short sound.
  /// That session gets no popup notification, so this is the cue instead.
  bool get runFinishedSoundEnabled => _runFinishedSoundEnabled;
  WebSocketService get ws => _ws;
  ConnectionManager get connMgr => _connMgr;
  List<ServerConfig> get serverConfigs => _serverConfigs;
  String? get activeServerId => _activeServerId;
  Map<String, dynamic>? get lastCwdCheck => _lastCwdCheck;

  ConnectionStatus sessionServerStatus(Session session) {
    if (session.serverId.isNotEmpty) {
      return _connMgr.statusOf(session.serverId);
    }
    return _connectionStatus;
  }

  /// How many sessions keep their transcript on this device for offline use.
  int get transcriptCacheLimit => _transcriptCache.limit;

  Future<void> setTranscriptCacheLimit(int value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_transcriptCacheLimitKey, value);
    await _transcriptCache.setLimit(value);
    notifyListeners();
  }

  Future<({int count, int bytes})> transcriptCacheUsage() =>
      _transcriptCache.usage();

  /// Whether [session]'s own agent is idle while agents it delegated to
  /// are still working. A prompt sent now starts a fresh turn.
  bool isSessionWaitingOnAgent(Session session) =>
      _waitingSessionKeys.contains('${session.serverId}\u0001${session.id}');

  bool get activeSessionWaitingOnAgent =>
      !_isProcessing &&
      _waitingSessionKeys.contains(
        '${_activeSessionServerId ?? _activeServerId ?? ''}'
        '\u0001$_activeSessionId',
      );

  bool isSessionAvailable(Session session) =>
      sessionServerStatus(session) == ConnectionStatus.connected;

  /// The connection to the open session's computer, which the header's dot
  /// shows. With no session open, or one not tied to a computer, it is the
  /// app's overall status: connected when any computer is.
  ConnectionStatus get activeSessionStatus {
    final serverId = _activeSessionServerId ?? '';
    if (_activeSessionId == null || serverId.isEmpty) return _connectionStatus;
    return _connMgr.statusOf(serverId);
  }

  /// Whether the open session's computer is unreachable, so the transcript is
  /// the phone's cached copy. Reconnecting resumes it and refreshes history.
  bool get activeSessionOffline =>
      _activeSessionId != null &&
      activeSessionStatus != ConnectionStatus.connected;

  Future<String?> fetchServerFileBase64(
    String filePath, {
    String? serverId,
    Duration timeout = const Duration(minutes: 3),
  }) async {
    final saved = await _savedToolImageBase64(filePath, serverId);
    if (saved != null) return saved;
    return fetchFileManagerFileBase64(
      path: filePath,
      fileName: filePath.split('/').last,
      serverId: serverId,
      timeout: timeout,
    );
  }

  /// The bytes of a tool image this device already downloaded, or null. The
  /// computer writes each file in its tool-images folder once, so a finished
  /// copy is final and needs no check with the computer. Other files can
  /// change and always go through [fetchFileManagerFileBase64].
  Future<String?> _savedToolImageBase64(String path, String? serverId) async {
    if (AppPlatform.isWeb || !path.contains(_toolImagesFolder)) return null;
    final id = _previewDownloadId(
      path,
      resolveDownloadServerId(serverId, _activeServerId),
    );
    // Still arriving: join that download instead.
    if (_fileBytesCompleters.containsKey(id)) return null;
    try {
      _registerPreviewDownload(id, path, path.split('/').last, serverId);
      final part = await _downloadPart(id);
      final length = await part.length;
      if (part.metadata['state'] != 'complete' ||
          length == 0 ||
          length != part.total) {
        return null;
      }
      return base64Encode(await part.file.readAsBytes());
    } on FileSystemException catch (error) {
      debugPrint('[File] Could not read a saved tool image: $error');
      return null;
    }
  }

  static final _toolImagesFolder = RegExp(r'[/\\]tool-images[/\\]');

  LocalSpeechService get speech => _speech;
  AsrModelManager get asrModelManager => _asrModelManager;
  SpeechRecognitionSettings get recognitionSettings => _speech.settings;
  Future<void> setRecognitionSettings(SpeechRecognitionSettings value) async {
    await _speech.configure(value);
    notifyListeners();
  }

  CryptoService get crypto => _crypto;
  ConnectionMode get connectionMode => _connMgr.active?.mode ?? _ws.mode;
  Future<void> get settingsReady => _settingsLoaded.future;
  String get subscriberEmail => _subscriberEmail;
  String get subscriberToken => _subscriberToken;
  bool get subscriptionActive => _subscriptionActive;
  bool get subscriptionChecked => _subscriptionChecked;
  String get subscriptionStatus => _subscriptionStatus;
  String get subscriptionProvider => _subscriptionProvider;
  DateTime? get trialEnd => _trialEnd;
  DateTime? get periodEnd => _periodEnd;
  bool get cancelAtPeriodEnd => _cancelAtPeriodEnd;
  bool get hasCachedRelayAccess =>
      _subscriberToken.isNotEmpty &&
      (!_subscriptionChecked || _subscriptionActive);
  Stream<void> get onSubscriptionRequired =>
      _subscriptionRequiredController.stream;
  String? get sessionModel => _sessionModel;
  List<Map<String, dynamic>> get supportedModels => _supportedModels;
  bool get isPendingNewSession =>
      _activeSessionId == null &&
      _activeSessionBackend != null &&
      _activeSessionCwd != null;
  bool get isLoadingNewSessionModels =>
      isPendingNewSession && _supportedModels.isEmpty;
  List<String> get availableTools => _availableTools;
  List<Map<String, dynamic>> get mcpServers => _mcpServers;

  ChatProvider() {
    _systemEngine = SystemTtsEngine(_tts);
    _kokoroDeviceEngine = KokoroDeviceEngine(_kokoroModelManager);
    _activeTtsEngine = _systemEngine;
    _systemEngine.playbackState.addListener(_onTtsPlaybackChanged);
    _kokoroServerEngine.playbackState.addListener(_onTtsPlaybackChanged);
    _kokoroDeviceEngine.playbackState.addListener(_onTtsPlaybackChanged);
    _elevenLabsEngine.playbackState.addListener(_onTtsPlaybackChanged);
    _kokoroServerEngine.sendToServer = (msg) => _send(msg);
    WidgetsBinding.instance.addObserver(this);
    PushNotificationService.onTokenRefresh = _handlePushTokenRefresh;
    PushNotificationService.shouldDisplayForegroundNotification =
        _shouldDisplayForegroundPushNotification;
    PushNotificationService.shouldBadgeForegroundSessionCompletion = (data) {
      final sessionId = data['sessionId'] as String? ?? '';
      final serverId = data['serverId'] as String?;
      return sessionId.isEmpty ||
          !_isViewingSession(sessionId, serverId: serverId);
    };
    _outgoingReady = _restoreOutgoingQueue();
    _outgoingTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(_drainOutgoingQueue());
    });
    unawaited(
      _loadSettings().catchError((Object error, StackTrace stack) {
        if (!_computersLoaded.isCompleted) _computersLoaded.complete();
        if (!_settingsLoaded.isCompleted) {
          _settingsLoaded.completeError(error, stack);
        } else {
          debugPrint(
            '[Startup] Optional initialization failed: ${error.runtimeType}',
          );
        }
      }),
    );
    _setupListeners();
  }

  void _onTtsPlaybackChanged() {
    if (!_activeTtsEngine.playbackState.value.visible) {
      _replaySpeakingText = null;
    }
    notifyListeners();
  }

  @override
  void notifyListeners() {
    _inState(null, _watchTranscriptViews);
    if (BoardStore.shared.secrets.isNotEmpty || _sentBoardGrants.isNotEmpty) {
      _scheduleBoardGrants();
    }
    if (_pendingInjectedMessageCount > 0) {
      _keepPendingInjectedMessagesAtEnd();
    }
    // Listeners read the open chat. A window's handler can notify from
    // inside that window's scope, and a listener run there would take the
    // window's session for the open chat.
    _inState(null, super.notifyListeners);
  }

  /// Applies a computer's heartbeat to the chat in scope: whether its
  /// session runs or compacts, its monitors, background tasks and model.
  void _applyStatusSyncToChat(Map<String, dynamic> msg) {
    final runningSessions = (msg['runningSessions'] as List?)
        ?.map((e) => e.toString())
        .toSet();
    final compactingSessions = (msg['compactingSessions'] as List?)
        ?.map((e) => e.toString())
        .toSet();
    final notificationSuppressedSessions =
        (msg['notificationSuppressedSessions'] as List?)
            ?.map((e) => e.toString())
            .toSet();
    final waitingSessions = (msg['waitingSessions'] as List?)
        ?.map((e) => e.toString())
        .toSet();
    // Check if THIS session is running, not just any session
    final serverActiveStartedAt = _activeStartedAtFromStatusSync(msg);
    final serverSaysCompacting =
        compactingSessions != null &&
        _activeSessionId != null &&
        compactingSessions.contains(_activeSessionId);
    final serverSuppressesOngoing =
        notificationSuppressedSessions != null &&
        _activeSessionId != null &&
        notificationSuppressedSessions.contains(_activeSessionId);
    final rawActiveSessionTitle = msg['sessionTitles'] is Map
        ? (msg['sessionTitles'] as Map)[_activeSessionId]?.toString()
        : null;
    final serverActiveSessionTitle =
        rawActiveSessionTitle?.trim().isNotEmpty == true
        ? rawActiveSessionTitle!.trim()
        : null;
    bool serverSaysRunning;
    if (runningSessions != null) {
      // Modern server sends a per-session list. Our session is running
      // iff it's in the list. If we don't have a session id yet (e.g.,
      // brand-new codex session before thread.started fires), it can't
      // be in the list, so we are NOT running — falling back to the
      // global msg['running'] would wrongly inherit another session's
      // running state and trip the "queued:next" UI on the first send.
      // A supervisor waiting on delegated agents is listed too, but
      // its own agent is idle, so a prompt now is not queued.
      serverSaysRunning =
          _activeSessionId != null &&
          runningSessions.contains(_activeSessionId) &&
          !(waitingSessions?.contains(_activeSessionId) ?? false);
    } else {
      // Pre-runningSessions servers: best effort with the global flag.
      serverSaysRunning = msg['running'] == true;
    }
    serverSaysRunning = serverSaysRunning || serverSaysCompacting;
    // A heartbeat describing the moment before prompt acceptance must
    // never cancel the prompt the user just submitted. Explicit
    // prompt_failed/result events terminate this state instead of a
    // wall-clock guess.
    if (!serverSaysRunning && _isProcessing && _processingSetAt != null) {
      // Keep _isProcessing true — server has not acknowledged start yet.
    } else {
      _isProcessing = serverSaysRunning;
      if (serverSaysRunning) _processingSetAt = null; // server confirmed
    }
    final serverTaskIds =
        (msg['backgroundTaskIds'] as List?)?.map((e) => e.toString()).toSet() ??
        <String>{};
    final durableMonitors = msg['durableMonitors'] as List?;
    if (durableMonitors != null && _activeSessionId != null) {
      for (final rawMonitor in durableMonitors) {
        if (rawMonitor is! Map ||
            rawMonitor['sessionId']?.toString() != _activeSessionId) {
          continue;
        }
        final taskId = rawMonitor['taskId']?.toString() ?? '';
        if (taskId.isEmpty) continue;
        _backgroundTasks[taskId] = {
          ...?_backgroundTasks[taskId],
          'status': 'running',
          'summary':
              rawMonitor['description']?.toString() ?? 'Monitored process',
          'isMonitor': true,
          'startedAt': rawMonitor['startedAt']?.toString(),
        };
      }
    }
    if (!_isProcessing) {
      _isCompacting = false;
      _stopPromptRuntime();
      _closeLiveStreamsForParent(null);
      settleIdleToolCards(_messages, activeBackgroundTaskIds: serverTaskIds);
    } else {
      _isCompacting = serverSaysCompacting;
      _startPromptRuntime(
        startedAt: serverActiveStartedAt,
        replace: serverActiveStartedAt != null,
        titleOverride: serverActiveSessionTitle,
        suppressOngoingNotification: serverSuppressesOngoing,
      );
    }
    // Reconcile background tasks — remove any not reported by server
    _backgroundTasks.removeWhere((id, _) => !serverTaskIds.contains(id));
    if (msg['backgroundTaskIds'] is List) {
      _settleTasksMissingFromServer(serverTaskIds);
    }
    // Update session model from heartbeat
    final sessionModels = msg['sessionModels'] as Map<String, dynamic>?;
    if (sessionModels != null && _activeSessionId != null) {
      final model = sessionModels[_activeSessionId] as String?;
      if (model != null) _sessionModel = model;
    }
  }

  bool _isPendingInjectedMessage(ChatMessage m) {
    return m.sender == MessageSender.user &&
        m.isPending &&
        m.injectionPriority != null;
  }

  void _recountPendingInjectedMessages() {
    _pendingInjectedMessageCount = _messages
        .where(_isPendingInjectedMessage)
        .length;
  }

  void _keepPendingInjectedMessagesAtEnd() {
    final pending = _messages.where(_isPendingInjectedMessage).toList();
    _pendingInjectedMessageCount = pending.length;
    if (pending.isEmpty) return;

    final pendingIds = pending.map((m) => m.id).toSet();
    _messages.removeWhere((m) => pendingIds.contains(m.id));
    _messages.addAll(pending);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    _appInForeground = resumed;
    _connMgr.noteAll('app ${state.name}');
    if (state == AppLifecycleState.paused) {
      _suspendedAt ??= DateTime.now();
      _scheduleBackgroundDisconnect();
    }
    if (!resumed) _inactiveSince ??= DateTime.now();
    if (resumed) {
      _syncOngoingSessionNotifications();
      final suspendedAt = _suspendedAt;
      final inactiveSince = _inactiveSince;
      _suspendedAt = null;
      _inactiveSince = null;
      _backgroundDisconnectTimer?.cancel();
      _backgroundDisconnectTimer = null;
      // A desktop window losing focus, or the Android notification shade,
      // only makes the app inactive. It keeps running and its sockets stay
      // live, so coming back from that needs no reconnect. After a long
      // stretch, only check that the socket still answers.
      if (suspendedAt == null) {
        if (inactiveSince != null &&
            DateTime.now().difference(inactiveSince) >=
                idleConnectionCheckAfter) {
          unawaited(_checkConnectionAfterIdle());
        }
        return;
      }
      if (_connMgr.suspended) {
        // Every connection opens fresh, and connecting syncs the open chat.
        _connMgr.resume();
        return;
      }
      _connMgr.refreshRoutes();
      requestServerSettings();
      _resumeActiveSessionAfterSuspend(DateTime.now().difference(suspendedAt));
    } else {
      if (_sessionCacheSaveTimer != null) unawaited(_saveSessionCache());
      _syncOngoingSessionNotifications();
    }
  }

  void _handleAgentCallStatus(Object? value, String serverId) {
    final call = AgentCall.fromStatus(value, serverId);
    // A muted chat or computer may not ring this device.
    final silenced =
        call != null &&
        (_notifMutedSessions.contains(call.sessionId) ||
            isPushDisabledForServer(serverId));
    agentCalls.onStatus(serverId, silenced && !call.live ? null : call);
  }

  void _scheduleBackgroundDisconnect() {
    final wait = backgroundDisconnectAfter;
    if (wait == null || _connMgr.suspended) return;
    _backgroundDisconnectTimer?.cancel();
    _backgroundDisconnectTimer = Timer(wait, () {
      if (_appInForeground) return;
      if (_needsConnectionInBackground) {
        _scheduleBackgroundDisconnect();
      } else {
        debugPrint('[Connection] In the background, closing connections');
        _connMgr.suspend();
      }
    });
  }

  /// Work that a closed socket would cut off or leave unsent.
  bool get _needsConnectionInBackground =>
      _downloadingFiles.isNotEmpty ||
      _uploadStates.isNotEmpty ||
      _pendingHardStops.isNotEmpty ||
      _pendingPromptDispatches.values.any((r) => r.error == null) ||
      _isListening ||
      codexRealtime.isLive ||
      agentCalls.needsConnection ||
      _activeTtsEngine.playbackState.value.isPlaying ||
      _activeTtsEngine.playbackState.value.isLoading ||
      // Another device approves this one over the connection it is held on.
      _serverConfigs.any(
        (server) =>
            _connMgr.getConnection(server.id)?.deviceAuth.awaitingApproval ==
            true,
      );

  /// A socket can die without noticing until a ping goes unanswered, up to
  /// 40 seconds later. Ask the server for its status: a reply proves the
  /// socket is live and changes nothing on screen, and silence reconnects.
  Future<void> _checkConnectionAfterIdle() async {
    final serverId = _activeServerId;
    final ws = serverId == null ? null : _connMgr.getConnection(serverId);
    // A socket that already knows it is down is reconnecting on its own.
    if (serverId == null ||
        ws == null ||
        ws.status != ConnectionStatus.connected) {
      return;
    }
    final answered = Completer<void>();
    final subscription = ws.messages.listen((message) {
      if (message['type'] == 'status_sync' && !answered.isCompleted) {
        answered.complete();
      }
    });
    _connMgr.sendToServer(serverId, {'type': 'get_status_sync'});
    try {
      await answered.future.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      if (identical(_connMgr.getConnection(serverId), ws) &&
          ws.status == ConnectionStatus.connected) {
        debugPrint('[Connection] No answer after idle, reconnecting');
        _connMgr.note(serverId, 'no answer after idle');
        ws.connect(force: true);
      }
    } finally {
      await subscription.cancel();
    }
  }

  void _resumeActiveSessionAfterSuspend(Duration wasAwayFor) {
    _foregroundResumeTimer?.cancel();
    _foregroundResumeTimer = Timer(const Duration(milliseconds: 250), () {
      final sessionId = _activeSessionId;
      final serverId = _activeServerId;
      if (sessionId == null || serverId == null) return;

      final ws = _connMgr.getConnection(serverId);
      if (ws == null) return;

      // Android can suspend a socket without us immediately seeing onDone.
      // Reconnect after a real background stint; otherwise just reattach.
      if (wasAwayFor > const Duration(seconds: 1) ||
          ws.status != ConnectionStatus.connected) {
        ws.connect(force: wasAwayFor > const Duration(seconds: 1));
      } else {
        // The still-open socket is already attached to this session. Asking
        // for a full resume here creates a history snapshot on every brief
        // Android lifecycle wobble, which can race live stream events.
        _connMgr.sendToServer(serverId, {'type': 'get_status_sync'});
      }
    });
  }

  /// Migrate sensitive credentials from SharedPreferences to SecureStorage (one-time)
  Future<void> _migrateToSecureStorage() async {
    final migrated = await _secureStorage.isMigrated();
    if (migrated) return;

    final prefs = await SharedPreferences.getInstance();

    // Migrate auth token
    final authToken = prefs.getString('auth_token');
    if (authToken != null && authToken.isNotEmpty) {
      await _secureStorage.setAuthToken(authToken);
    }

    // Migrate subscriber credentials
    final subscriberToken = prefs.getString('subscriber_token');
    if (subscriberToken != null && subscriberToken.isNotEmpty) {
      await _secureStorage.setSubscriberToken(subscriberToken);
    }
    final subscriberEmail = prefs.getString('subscriber_email');
    if (subscriberEmail != null && subscriberEmail.isNotEmpty) {
      await _secureStorage.setSubscriberEmail(subscriberEmail);
    }

    // Migrate server configs (contains auth tokens, pairing tokens, server pubkeys)
    final configsJson = prefs.getString('server_configs');
    if (configsJson != null && configsJson.isNotEmpty) {
      await _secureStorage.setServerConfigs(configsJson);
    }

    // Mark migration complete
    await _secureStorage.markMigrationComplete();

    // Clean up old plaintext credentials from SharedPreferences
    await prefs.remove('auth_token');
    await prefs.remove('subscriber_token');
    await prefs.remove('subscriber_email');
    await prefs.remove('server_configs');
  }

  Future<void> _loadSettings() async {
    _savedComputersLost = await _secureStorage.lostDataInUpgrade();
    // First-time migration from SharedPreferences to SecureStorage
    await _migrateToSecureStorage();

    final prefs = await SharedPreferences.getInstance();
    _serverHost = prefs.getString('server_host') ?? '';
    _serverPort = prefs.getInt('server_port') ?? 8085;
    _defaultCwd = prefs.getString('default_cwd') ?? '';
    _autoVoiceOnAssist = prefs.getBool('auto_voice_on_assist') ?? true;
    _condensedToolUsage = prefs.getBool('condensed_tool_usage') ?? false;
    _runFinishedSoundEnabled = prefs.getBool('run_finished_sound') ?? true;
    _pushToTalk = prefs.getBool('push_to_talk') ?? false;

    // Load sensitive credentials from SecureStorage
    _authToken = await _secureStorage.getAuthToken() ?? '';
    _subscriberEmail = await _secureStorage.getSubscriberEmail() ?? '';
    _subscriberToken = await _secureStorage.getSubscriberToken() ?? '';

    // Load multi-server configs (or migrate from single-server)
    final configsJson = await _secureStorage.getServerConfigs();
    if (configsJson != null) {
      try {
        final list = jsonDecode(configsJson) as List;
        _serverConfigs = list
            .map((j) => ServerConfig.fromJson(j as Map<String, dynamic>))
            .toList();
      } catch (_) {
        _serverConfigs = [];
      }
      // A stored relay address is used as it was stored. [ServerConfig]
      // has already moved the relay's first address to the default relay
      // and no other address is ever swapped for another host.
      final dedupedConfigs = dedupeServerConfigs(_serverConfigs);
      final duplicateConfigsRemoved =
          dedupedConfigs.length != _serverConfigs.length;
      _serverConfigs = dedupedConfigs;
      if (duplicateConfigsRemoved) {
        await _saveServerConfigs();
      }
    }
    // Migrate old single-server config if no multi-server configs exist
    if (_serverConfigs.isEmpty && _serverHost.isNotEmpty) {
      // Migrate global relay pairing data into the server config
      final relayUrl = prefs.getString('relay_url') ?? '';
      final pairingToken = prefs.getString('pairing_token') ?? '';
      final serverPubkey = prefs.getString('server_pubkey') ?? '';
      final useRelay = prefs.getBool('use_relay') ?? false;
      final migrated = ServerConfig(
        id: ServerConfig.generateId(),
        name: 'Computer',
        host: _serverHost,
        port: _serverPort,
        token: _authToken,
        useRelay: useRelay,
        relayUrl: relayUrl,
        pairingToken: pairingToken,
        serverPubkey: serverPubkey,
      );
      _serverConfigs = [migrated];
      await _saveServerConfigs();
    }

    _savedComputerKeys = {
      for (final c in _serverConfigs)
        if (c.isShareable) c.id: VaultComputer.keyFor(c),
    };
    await PushKeys.sync(_serverConfigs);
    _loadServerBuildCache(prefs);
    _loadScheduledTaskCache(prefs);
    _pushRegisteredServers
      ..clear()
      ..addAll(
        prefs.getStringList(_pushRegisteredServersPrefsKey) ?? const <String>[],
      );
    _pushRegisteredServers.retainAll(_serverConfigs.map((c) => c.id).toSet());
    _pushDisabledServers
      ..clear()
      ..addAll(
        prefs.getStringList(
              PushNotificationService.pushDisabledServersPrefsKey,
            ) ??
            const <String>[],
      )
      ..retainAll(_serverConfigs.map((c) => c.id).toSet());

    // Restore the lightweight TTS preferences before connecting so the first
    // server sync carries the correct values. Loading voices and warming the
    // native speech engine happens later and must never delay networking.
    _ttsEnabled = prefs.getBool('tts_enabled') ?? false;
    final savedVoice = prefs.getString('tts_voice');
    _tts.prepareVoice(savedVoice);
    final savedEngine = prefs.getString('tts_engine_mode');
    if (savedEngine != null) {
      try {
        _ttsEngineMode = TtsEngineMode.values.firstWhere(
          (e) => e.name == savedEngine,
        );
      } catch (_) {}
    }
    switch (_ttsEngineMode) {
      case TtsEngineMode.system:
        _activeTtsEngine = _systemEngine;
        break;
      case TtsEngineMode.kokoroServer:
        _activeTtsEngine = _kokoroServerEngine;
        break;
      case TtsEngineMode.kokoroDevice:
        _activeTtsEngine = _kokoroDeviceEngine;
        break;
      case TtsEngineMode.elevenLabs:
        _activeTtsEngine = _elevenLabsEngine;
        break;
    }
    _elevenLabsEnabled = prefs.getBool('elevenlabs_enabled') ?? false;
    final savedElevenLabsModel = prefs.getString('elevenlabs_model');
    if (savedElevenLabsModel != null) {
      _elevenLabsModel = ElevenLabsModel.values.firstWhere(
        (model) => model.name == savedElevenLabsModel,
        orElse: () => ElevenLabsModel.flashV25,
      );
    }
    _elevenLabsEngine.setModel(_elevenLabsModel);
    await _elevenLabsEngine.setSpeechRate(
      prefs.getDouble('elevenlabs_speech_rate') ?? 1.0,
    );
    final elevenLabsKey = await _secureStorage.getElevenLabsApiKey();
    _elevenLabsEngine.setApiKey(elevenLabsKey ?? '');
    final savedElevenLabsVoice = prefs.getString('elevenlabs_voice');
    if (savedElevenLabsVoice != null) {
      await _elevenLabsEngine.restoreVoice(savedElevenLabsVoice);
    }
    if (_ttsEngineMode == TtsEngineMode.elevenLabs &&
        (!_elevenLabsEnabled || !_elevenLabsEngine.hasApiKey)) {
      _ttsEngineMode = TtsEngineMode.system;
      _activeTtsEngine = _systemEngine;
    }
    final savedKokoroVoice = prefs.getString('kokoro_voice');
    if (savedKokoroVoice != null) {
      await _kokoroServerEngine.restoreVoice(savedKokoroVoice);
      await _kokoroDeviceEngine.restoreVoice(savedKokoroVoice);
    }

    // Initialize ConnectionManager with server configs (per-server relay)
    _connMgr.setSubscriberToken(_subscriberToken);
    _connMgr.onRouteChanged = _saveAutoRoute;
    await _prepareDeviceIdentity();
    await _connMgr.setServers(_serverConfigs);
    await _restoreDownloads();
    _connMgr.connectAll();
    _computersLoaded.complete();

    await _speech.loadSettings();

    _restorePendingHardStops(prefs);
    _lastServerStartedAt = prefs.getString('server_started_at');
    _notifMutedSessions = (prefs.getStringList('notif_muted_sessions') ?? [])
        .toSet();
    _pinnedSessionIds = (prefs.getStringList('pinned_sessions') ?? []).toSet();
    try {
      _projects = SessionProjects.fromJson(
        jsonDecode(prefs.getString('session_projects') ?? 'null'),
      );
    } on FormatException {
      _projects = SessionProjects();
    }
    _transcriptCache.limit =
        prefs.getInt(_transcriptCacheLimitKey) ??
        SessionTranscriptCache.defaultLimit;
    await _loadDrafts();
    if (_outgoingDisposed) return;
    if (!_settingsLoaded.isCompleted) _settingsLoaded.complete();
    notifyListeners();
    unawaited(_initAccount());

    // These services do not gate the first usable screen. Transcript files and
    // native speech engines load on demand instead of competing with startup.
    unawaited(_loadSessionCache(prefs));
    unawaited(_loadCachedSessionSettings());
    unawaited(_discoverLocalServer(prefs));
    unawaited(_registerPushNotifications());
  }

  Future<void> _discoverLocalServer(SharedPreferences prefs) async {
    if (AppPlatform.isWindows) {
      final seen = (prefs.getStringList('windows_local_servers_seen') ?? [])
          .toSet();
      try {
        for (final candidate in await WindowsLocalServer().discover()) {
          final identity = '${candidate.port}:${candidate.serverPubkey}';
          final plan = LocalServerPlan.of(_serverConfigs, candidate);
          for (final id in plan.remove) {
            await removeServer(id, record: false);
          }
          final update = plan.update;
          // The server's own files are where this pairing comes from, so it
          // is stored whether or not the server answers right now.
          if (update != null) await updateServer(update);
          final replace = plan.replace;
          final add = plan.add;
          // A user who deleted this computer's entry doesn't get it back.
          final next =
              replace ?? (add != null && !seen.contains(identity) ? add : null);
          if (next != null) {
            // Without a token the first connection waits for the owner to
            // approve this device, so there is nothing to probe yet. The
            // same goes for an entry with a pairing secret, which a locked
            // computer holds for approval too.
            if (next.token.isNotEmpty && !next.isV2) {
              final probe = await const ServerConnectionProbe().verify(
                next,
                subscriberToken: '',
                identity: _connMgr.deviceIdentity,
                timeout: const Duration(seconds: 3),
              );
              if (!probe.success) continue;
            }
            if (_outgoingDisposed) return;
            if (replace != null) {
              await updateServer(replace);
            } else {
              await addServer(next.copyWith(id: ServerConfig.generateId()));
            }
          }
          seen.add(identity);
        }
        if (seen.length !=
            (prefs.getStringList('windows_local_servers_seen') ?? []).length) {
          await prefs.setStringList(
            'windows_local_servers_seen',
            seen.toList(),
          );
        }
      } catch (_) {
        debugPrint(
          '[Desktop] Local computer discovery unavailable; use Add computer.',
        );
      }
    }
  }

  Future<void> saveSettings({
    required String host,
    required int port,
    required String token,
    required String cwd,
    required bool autoVoice,
  }) async {
    _serverHost = host;
    _serverPort = port;
    _authToken = token;
    _defaultCwd = cwd;
    _autoVoiceOnAssist = autoVoice;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('server_host', host);
    await prefs.setInt('server_port', port);
    await _secureStorage.setAuthToken(token); // SecureStorage for auth token
    await prefs.setString('default_cwd', cwd);
    await prefs.setBool('auto_voice_on_assist', autoVoice);
    notifyListeners();
  }

  Future<void> setAutoVoiceOnAssist(bool value) async {
    _autoVoiceOnAssist = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('auto_voice_on_assist', value);
    notifyListeners();
  }

  Future<void> setCondensedToolUsage(bool value) async {
    if (_condensedToolUsage == value) return;
    _condensedToolUsage = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('condensed_tool_usage', value);
  }

  Future<void> setRunFinishedSoundEnabled(bool value) async {
    if (_runFinishedSoundEnabled == value) return;
    _runFinishedSoundEnabled = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('run_finished_sound', value);
  }

  // ── Multi-server CRUD ──

  /// The vault key each shareable computer had at the last save, by id.
  Map<String, String> _savedComputerKeys = {};

  /// A computer re-paired or edited in place is filed in the vault under a
  /// new key. The old key is recorded as removed, or the vault would keep
  /// listing it and give it back to every device.
  void _recordChangedComputerKeys() {
    final now = {
      for (final c in _serverConfigs)
        if (c.isShareable) c.id: VaultComputer.keyFor(c),
    };
    final kept = now.values.toSet();
    for (final MapEntry(key: id, value: old) in _savedComputerKeys.entries) {
      final key = now[id];
      if (key != null && key != old && !kept.contains(old)) {
        account.recordRemoval(VaultList.computers, old);
      }
    }
    _savedComputerKeys = now;
  }

  Future<void> _saveServerConfigs() async {
    _recordChangedComputerKeys();
    final json = jsonEncode(_serverConfigs.map((c) => c.toJson()).toList());
    await _secureStorage.setServerConfigs(json);
    // Every pairing secret arrives through a save, so the keys that open
    // sealed pushes are never behind the secrets.
    await PushKeys.sync(_serverConfigs);
  }

  Future<void> _savePushRegisteredServers() async {
    final prefs = _cachedPrefs ?? await SharedPreferences.getInstance();
    _cachedPrefs = prefs;
    await prefs.setStringList(
      _pushRegisteredServersPrefsKey,
      _pushRegisteredServers.toList(),
    );
    await prefs.setStringList(
      PushNotificationService.pushDisabledServersPrefsKey,
      _pushDisabledServers.toList(),
    );
  }

  void _markPushRegistered(String? serverId) {
    if (serverId == null || serverId.isEmpty) return;
    if (_pushDisabledServers.contains(serverId)) return;
    _pushRegistrationRetryTimers.remove(serverId)?.cancel();
    _pushRegistrationRetryAttempts.remove(serverId);
    final completer = _pushRegistrationCompleters.remove(serverId);
    if (completer != null && !completer.isCompleted) {
      completer.complete(true);
    }
    if (_pushRegisteredServers.add(serverId)) {
      unawaited(_savePushRegisteredServers());
      notifyListeners();
    }
  }

  void _markPushUnregistered(
    String? serverId, {
    bool explicitlyDisabled = false,
  }) {
    if (serverId == null || serverId.isEmpty) return;
    if (explicitlyDisabled) {
      _pushRegistrationRetryTimers.remove(serverId)?.cancel();
      _pushRegistrationRetryAttempts.remove(serverId);
    }
    final completer = _pushRegistrationCompleters.remove(serverId);
    if (completer != null && !completer.isCompleted) {
      completer.complete(true);
    }
    final registrationChanged = _pushRegisteredServers.remove(serverId);
    final disabledChanged = explicitlyDisabled
        ? _pushDisabledServers.add(serverId)
        : false;
    if (registrationChanged || disabledChanged) {
      unawaited(_savePushRegisteredServers());
      notifyListeners();
    }
  }

  void _handlePushTokenRefresh(String token) {
    for (final config in _serverConfigs) {
      if (_connMgr.statusOf(config.id) == ConnectionStatus.connected) {
        unawaited(_syncPushRegistrationForServer(config.id, fcmToken: token));
      }
    }
  }

  void _schedulePushRegistrationRetry(String serverId) {
    if (_pushDisabledServers.contains(serverId) ||
        _pushRegistrationRetryTimers.containsKey(serverId)) {
      return;
    }
    final attempt = (_pushRegistrationRetryAttempts[serverId] ?? 0) + 1;
    _pushRegistrationRetryAttempts[serverId] = attempt;
    final seconds = switch (attempt) {
      1 => 5,
      2 => 15,
      3 => 60,
      _ => 300,
    };
    _pushRegistrationRetryTimers[serverId] = Timer(
      Duration(seconds: seconds),
      () {
        _pushRegistrationRetryTimers.remove(serverId);
        if (_connMgr.statusOf(serverId) == ConnectionStatus.connected &&
            !_pushDisabledServers.contains(serverId)) {
          unawaited(_syncPushRegistrationForServer(serverId));
        }
      },
    );
  }

  Future<bool> _registerPushNotifications({
    String? serverId,
    String? fcmToken,
  }) async {
    final token = fcmToken ?? await PushNotificationService().getFcmToken();
    if (token == null || token.isEmpty) return false;
    final message = <String, dynamic>{
      'type': 'register_push_token',
      'fcmToken': token,
      'platform': 'android',
      'firebaseProjectId': ?PushNotificationService().projectId,
    };
    if (serverId != null) {
      final config = _serverConfigs
          .where((item) => item.id == serverId)
          .firstOrNull;
      if (config == null) return false;
      if (!shouldAutoEnrollComputerNotifications(
        explicitlyDisabled: _pushDisabledServers.contains(serverId),
      )) {
        return false;
      }
      final ws = _connMgr.getConnection(serverId);
      if (ws?.status != ConnectionStatus.connected) return false;
      final deliveryRoute = pushDeliveryRouteForServer(serverId);
      if (!deliveryRoute.isReady) return false;
      if (deliveryRoute.kind == PushDeliveryRouteKind.relay) {
        final relayRegistered = await RelayPushService.register(
          relayUrl: config.relayUrl,
          pairingToken: config.pairingToken,
          subscriberToken: _subscriberToken,
          fcmToken: token,
          serverId: serverId,
          sealed: config.transportPairing != null,
        );
        if (!relayRegistered) {
          debugPrint('[Push] Relay FCM registration failed for $serverId');
          return false;
        }
      }
      ws!.send({
        ...message,
        'appServerId': serverId,
        'deliveryRoute': deliveryRoute.kind == PushDeliveryRouteKind.relay
            ? 'relay'
            : 'direct',
      });
      return true;
    }
    var sent = false;
    for (final config in _serverConfigs) {
      if (!shouldAutoEnrollComputerNotifications(
        explicitlyDisabled: _pushDisabledServers.contains(config.id),
      )) {
        continue;
      }
      final ws = _connMgr.getConnection(config.id);
      if (ws?.status == ConnectionStatus.connected) {
        final deliveryRoute = pushDeliveryRouteForServer(config.id);
        if (!deliveryRoute.isReady) continue;
        if (deliveryRoute.kind == PushDeliveryRouteKind.relay) {
          final relayRegistered = await RelayPushService.register(
            relayUrl: config.relayUrl,
            pairingToken: config.pairingToken,
            subscriberToken: _subscriberToken,
            fcmToken: token,
            serverId: config.id,
            sealed: config.transportPairing != null,
          );
          if (!relayRegistered) {
            debugPrint('[Push] Relay FCM registration failed for ${config.id}');
            continue;
          }
        }
        ws!.send({
          ...message,
          'appServerId': config.id,
          'deliveryRoute': deliveryRoute.kind == PushDeliveryRouteKind.relay
              ? 'relay'
              : 'direct',
        });
        sent = true;
      }
    }
    return sent;
  }

  Future<bool> registerPushNotificationsNow() => _registerPushNotifications();

  Future<bool> registerPushNotificationsForServer(String serverId) async {
    final reenabled = _pushDisabledServers.remove(serverId);
    if (reenabled) {
      await _savePushRegisteredServers();
      notifyListeners();
    }
    _pushRegistrationCompleters.remove(serverId)?.complete(false);
    final completer = Completer<bool>();
    _pushRegistrationCompleters[serverId] = completer;

    final sent = await _registerPushNotifications(serverId: serverId);
    if (!sent) {
      _pushRegistrationCompleters.remove(serverId);
      if (!completer.isCompleted) completer.complete(false);
      _schedulePushRegistrationRetry(serverId);
      return false;
    }

    return completer.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        if (_pushRegistrationCompleters[serverId] == completer) {
          _pushRegistrationCompleters.remove(serverId);
        }
        return _pushRegisteredServers.contains(serverId);
      },
    );
  }

  Future<void> _sendPushUnregistration(
    String serverId,
    String token,
    WebSocketService ws,
  ) async {
    final config = _serverConfigs
        .where((item) => item.id == serverId)
        .firstOrNull;
    if (config?.isRelayPaired == true) {
      final relayUnregistered = await RelayPushService.unregister(
        relayUrl: config!.relayUrl,
        pairingToken: config.pairingToken,
        fcmToken: token,
      );
      if (!relayUnregistered) {
        debugPrint('[Push] Relay FCM unregistration failed for $serverId');
      }
    }
    ws.send({
      'type': 'unregister_push_token',
      'fcmToken': token,
      'appServerId': serverId,
    });
  }

  Future<bool> unregisterPushNotificationsForServer(String serverId) async {
    final disabledChanged = _pushDisabledServers.add(serverId);
    final registrationChanged = _pushRegisteredServers.remove(serverId);
    if (disabledChanged || registrationChanged) {
      await _savePushRegisteredServers();
      notifyListeners();
    }
    _pushRegistrationCompleters.remove(serverId)?.complete(false);
    final completer = Completer<bool>();
    _pushRegistrationCompleters[serverId] = completer;

    final token = await PushNotificationService().getFcmToken();
    final ws = _connMgr.getConnection(serverId);
    if (token == null ||
        token.isEmpty ||
        ws?.status != ConnectionStatus.connected) {
      _pushRegistrationCompleters.remove(serverId);
      if (!completer.isCompleted) completer.complete(true);
      return true;
    }

    await _sendPushUnregistration(serverId, token, ws!);

    return completer.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        if (_pushRegistrationCompleters[serverId] == completer) {
          _pushRegistrationCompleters.remove(serverId);
        }
        return _pushDisabledServers.contains(serverId);
      },
    );
  }

  Future<void> _syncPushRegistrationForServer(
    String serverId, {
    String? fcmToken,
  }) async {
    final ws = _connMgr.getConnection(serverId);
    if (ws?.status != ConnectionStatus.connected) return;

    if (_pushDisabledServers.contains(serverId)) {
      final token = fcmToken ?? await PushNotificationService().getFcmToken();
      if (token == null || token.isEmpty) return;
      await _sendPushUnregistration(serverId, token, ws!);
      return;
    }
    final sent = await _registerPushNotifications(
      serverId: serverId,
      fcmToken: fcmToken,
    );
    if (!sent) {
      _schedulePushRegistrationRetry(serverId);
    }
  }

  /// Keeps the provider's copy in step after auto routing switched a
  /// computer's route or LAN address.
  void _saveAutoRoute(ServerConfig config) {
    final index = _serverConfigs.indexWhere((c) => c.id == config.id);
    if (index < 0) return;
    _serverConfigs[index] = config;
    unawaited(_saveServerConfigs());
    notifyListeners();
  }

  /// Stores the LAN details a server reports, so an auto-routed computer
  /// paired over the relay can switch to a direct connection at home, and
  /// one whose address changed finds it again. Fixed-route computers keep
  /// what the user entered. A device approved without the token gets no
  /// token here and signs in on the LAN with its device key; a token it
  /// already has, such as one synced from another device, stays.
  Future<void> _captureDirectRouteFromCapabilities(
    String serverId,
    Map<String, dynamic> msg,
  ) async {
    final route = msg['directRoute'];
    if (route is! Map) return;
    final hosts = route['hosts'];
    final port = route['port'];
    // Transport v2 never carries AUTH_TOKEN, so one that turns up is ignored.
    final v2 = _serverConfigs.any((c) => c.id == serverId && c.isV2);
    final sent = v2 ? null : route['token'];
    if (hosts is! List || port is! int) return;
    final keyNewlyAllowed =
        (sent is! String || sent.isEmpty) &&
        _connMgr.allowDeviceKeyDirect(serverId);
    final addresses = hosts
        .whereType<String>()
        .where((h) => h.isNotEmpty)
        .toList();
    final before = _serverConfigs.where((c) => c.id == serverId).firstOrNull;
    if (before == null || !before.autoRoute || addresses.isEmpty) return;
    // A socket with no pinned key delivered this unsealed.
    if (before.serverPubkey.isEmpty) return;
    // A direct socket is already on a working address; keep it. Otherwise
    // store one that answers from here: the server can't tell its LAN from
    // a VPN adapter, so its first address may be the wrong one. Away from
    // its network nothing answers and the server's order stands.
    final host = !before.useRelay && addresses.contains(before.host)
        ? before.host
        : await firstReachable(addresses, port) ??
              (addresses.contains(before.host) ? before.host : addresses.first);
    final index = _serverConfigs.indexWhere((c) => c.id == serverId);
    if (index < 0) return;
    final existing = _serverConfigs[index];
    final token = sent is String && sent.isNotEmpty ? sent : existing.token;
    if (existing.host == host &&
        existing.port == port &&
        existing.token == token) {
      if (keyNewlyAllowed && existing.useRelay) {
        unawaited(_connMgr.routeServer(serverId, force: true));
      }
      return;
    }
    final updated = existing.copyWith(host: host, port: port, token: token);
    _serverConfigs[index] = updated;
    await _saveServerConfigs();
    await _connMgr.setServers(_serverConfigs);
    // Over the relay, check whether this phone can reach it directly now.
    if (updated.useRelay) {
      unawaited(_connMgr.routeServer(serverId, force: true));
    }
    notifyListeners();
  }

  /// Takes a new relay room from a computer's sealed capabilities, which is
  /// how a computer on the old transport tells its devices that Reset
  /// pairing code moved it, and how a computer found on this machine gets a
  /// room at all. Nothing else is taken from the wire here. The pinned
  /// public key never changes: it comes from a pairing code, the account or
  /// an import. The relay address is the one already stored, or the app's
  /// own. A socket with no pinned key seals nothing, so it teaches nothing.
  Future<void> _captureRelayPairingFromCapabilities(
    String serverId,
    Map<String, dynamic> msg,
  ) async {
    final relay = msg['relayPairing'];
    if (relay is! Map) return;
    final idx = _serverConfigs.indexWhere((c) => c.id == serverId);
    if (idx < 0) return;
    final existing = _serverConfigs[idx];
    if (existing.serverPubkey.isEmpty) return;
    // On transport v2 the room comes with the pairing secret, from
    // `pairing_update`, and capabilities teach nothing about the pairing.
    if (existing.isV2) return;
    final claimedKey = relay['serverPubkey'];
    if (claimedKey is String &&
        claimedKey.isNotEmpty &&
        claimedKey != existing.serverPubkey) {
      debugPrint('[Relay] Ignoring a relay pairing for another computer key');
      return;
    }
    final pairingToken = relay['pairingToken'];
    if (pairingToken is! String ||
        pairingToken.isEmpty ||
        pairingToken == existing.pairingToken) {
      return;
    }
    // The relay socket closes when its room changes, so open it again in
    // the new one.
    final pairingChanged = existing.pairingToken.isNotEmpty;

    _serverConfigs[idx] = existing.copyWith(
      relayUrl: existing.relayOrDefault,
      pairingToken: pairingToken,
    );
    await _saveServerConfigs();
    if (pairingChanged) _answerPairingReset(serverId);
    await _connMgr.setServers(_serverConfigs);
    if (pairingChanged) {
      _connMgr.getConnection(serverId)?.connect();
    }
    await _registerPushNotifications();
    notifyListeners();
  }

  /// Stores a pairing its computer handed over in a sealed record on its
  /// own control channel. The answer to a carry-over request, and the grant
  /// to a request made of the server on this machine, move the computer to
  /// transport v2, for good, and reconnect that way. A grant also replaces
  /// a v2 pairing that server stopped answering. A new secret on a v2
  /// channel leaves the open channel alone and is proved by the next
  /// handshake. Called only with what a socket's `pairingChanges` gave.
  @visibleForTesting
  Future<void> applyPairingChange(String serverId, PairingChange change) async {
    final idx = _serverConfigs.indexWhere((c) => c.id == serverId);
    if (idx < 0) return;
    final existing = _serverConfigs[idx];
    final route = change.route;
    // The entry may have been given another computer's key since the
    // channel opened. A pairing goes only to the key that sealed it.
    if (existing.serverPubkey.isEmpty ||
        existing.serverPubkey != change.computerKey) {
      return;
    }
    // A carry-over is for a computer still on the old transport, an update
    // for one already on v2. A grant is for either: the server on this
    // machine hands a new one to an app whose pairing it no longer knows.
    if (!change.local && (route == null) != existing.isV2) return;
    var updated = existing.copyWith(
      relayUrl: change.local ? null : existing.relayOrDefault,
      pairingToken: change.roomId,
      pairingSecret: change.secret,
      transport: 2,
    );
    // Fixed-route computers keep the address the user entered.
    if (route != null && existing.autoRoute && route.hosts.isNotEmpty) {
      updated = updated.copyWith(
        host: route.hosts.contains(existing.host) ? null : route.hosts.first,
        port: route.port,
      );
    }
    final reconnect = _requiresServerReconnect(existing, updated);
    if (!reconnect && existing.pairingSecret == updated.pairingSecret) return;
    _serverConfigs[idx] = updated;
    // Saved before the socket hears of it, so the first v2 dial is never
    // ahead of what is stored.
    await _saveServerConfigs();
    final ws = _connMgr.getConnection(serverId);
    if (reconnect && route == null) _answerPairingReset(serverId);
    if (reconnect) ws?.disconnect();
    await _connMgr.setServers(_serverConfigs);
    if (reconnect) ws?.connect();
    if (existing.pairingToken != updated.pairingToken) {
      await _registerPushNotifications();
    }
    account.syncSoon();
    notifyListeners();
  }

  Future<void> addServer(ServerConfig config) async {
    _serverConfigs.add(config);
    await _saveServerConfigs();
    await _connMgr.setServers(_serverConfigs);
    await _registerPushNotifications();
    // Connect the new server
    final ws = _connMgr.getConnection(config.id);
    ws?.connect();
    account.syncSoon();
    notifyListeners();
  }

  /// Whether [candidate] is a computer already in the list, over either the
  /// relay or a direct connection. Both use the same server public key.
  bool hasServerConnection(ServerConfig candidate) => _serverConfigs.any(
    (existing) =>
        existing.connectionIdentity == candidate.connectionIdentity ||
        (candidate.serverPubkey.isNotEmpty &&
            existing.serverPubkey == candidate.serverPubkey),
  );

  Future<ServerProbeResult> probeServerConnection(
    ServerConfig candidate, {
    Duration timeout = const Duration(seconds: 30),
  }) {
    return const ServerConnectionProbe().verify(
      candidate,
      subscriberToken: _subscriberToken,
      identity: _connMgr.deviceIdentity,
      timeout: timeout,
    );
  }

  /// Saves [update] over the entry with its ID. The v2 pairing stays with
  /// the computer it was made with: an update that keeps the public key
  /// keeps the pairing, whoever built it, and one that changes the key
  /// starts with what it carries.
  Future<void> updateServer(ServerConfig update) async {
    final idx = _serverConfigs.indexWhere((c) => c.id == update.id);
    final previous = idx >= 0 ? _serverConfigs[idx] : null;
    final config = previous == null ? update : update.after(previous);
    final systemPromptEditable =
        _connMgr.statusOf(config.id) == ConnectionStatus.connected;
    if (idx >= 0) {
      _serverConfigs[idx] = config;
    } else {
      _serverConfigs.add(config);
    }
    await _saveServerConfigs();
    final reconnect =
        previous == null || _requiresServerReconnect(previous, config);
    if (reconnect) {
      _connMgr.getConnection(config.id)?.disconnect();
    }
    await _connMgr.setServers(_serverConfigs);
    await _registerPushNotifications();
    if (reconnect) {
      _connMgr.getConnection(config.id)?.connect();
    }
    _sendServerSettings(
      config.id,
      defaultCwd: config.defaultCwd,
      systemPrompt: systemPromptEditable ? config.systemPrompt : null,
    );
    account.syncSoon();
    notifyListeners();
  }

  bool _requiresServerReconnect(ServerConfig previous, ServerConfig next) {
    return previous.host != next.host ||
        previous.port != next.port ||
        previous.token != next.token ||
        previous.useRelay != next.useRelay ||
        previous.relayUrl != next.relayUrl ||
        previous.pairingToken != next.pairingToken ||
        previous.serverPubkey != next.serverPubkey ||
        // A new pairing secret alone does not reconnect: the open channel
        // stays, and the next handshake proves the new one.
        previous.transport != next.transport;
  }

  /// Removes a computer from this device. [record] tells the account vault
  /// so the user's other devices drop it too; removals that follow the
  /// vault or replace a duplicate entry pass false.
  Future<void> removeServer(String serverId, {bool record = true}) async {
    final gone = _serverConfigs.where((c) => c.id == serverId).toList();
    _serverConfigs.removeWhere((c) => c.id == serverId);
    if (record) {
      final kept = {for (final c in _serverConfigs) VaultComputer.keyFor(c)};
      for (final config in gone) {
        // An entry that is never uploaded has nothing to remove, and
        // another entry for the same computer keeps it listed.
        final key = VaultComputer.keyFor(config);
        if (!config.isShareable || kept.contains(key)) continue;
        account.recordRemoval(VaultList.computers, key);
      }
    }
    if (_serverRuntimeInfo.remove(serverId) != null) {
      unawaited(_persistServerBuildCache());
    }
    _serverPushCapabilities.remove(serverId);
    _perServerSessions.remove(serverId);
    _sessionListMemos.remove(serverId);
    _perServerScheduledTasks.remove(serverId);
    _scheduledTaskLoadedRevisions.remove(serverId);
    _scheduledTaskRefreshRetries.remove(serverId)?.cancel();
    _rebuildScheduledTaskList();
    final removedPushRegistration = _pushRegisteredServers.remove(serverId);
    final removedPushDisablement = _pushDisabledServers.remove(serverId);
    await _saveServerConfigs();
    if (removedPushRegistration || removedPushDisablement) {
      await _savePushRegisteredServers();
    }
    await _saveSessionCache();
    await _saveScheduledTaskCache();
    await _connMgr.setServers(_serverConfigs);
    await _registerPushNotifications();
    _rebuildSessionList();
    _deviceRegistries.remove(serverId);
    _computerLinks.remove(serverId);
    _pendingDevices.removeWhere((p) => p.serverId == serverId);
    account.syncSoon();
    notifyListeners();
  }

  void _rebuildSessionList() {
    _sessions = _perServerSessions.values.expand((list) => list).toList()
      ..sort((a, b) => b.lastActive.compareTo(a.lastActive));
  }

  void _rebuildScheduledTaskList() {
    _scheduledTasks = combineScheduledTaskLists(_perServerScheduledTasks);
  }

  void _loadScheduledTaskCache(SharedPreferences prefs) {
    final loaded = decodeScheduledTaskCache(
      prefs.getString(_scheduledTaskCachePrefsKey),
      _serverConfigs.map((config) => config.id).toSet(),
    );
    if (loaded.isEmpty) return;
    _perServerScheduledTasks
      ..clear()
      ..addAll(loaded);
    _rebuildScheduledTaskList();
  }

  Future<void> _saveScheduledTaskCache() async {
    try {
      final prefs = _cachedPrefs ?? await SharedPreferences.getInstance();
      _cachedPrefs = prefs;
      final encoded = encodeScheduledTaskCache(
        _perServerScheduledTasks,
        _serverConfigs.map((config) => config.id),
      );
      await prefs.setString(_scheduledTaskCachePrefsKey, encoded);
    } catch (e) {
      debugPrint('[ScheduledTasks] Failed to save task cache: $e');
    }
  }

  void _saveScheduledTaskCacheSoon() {
    unawaited(_saveScheduledTaskCache());
  }

  Future<void> _loadSessionCache(SharedPreferences prefs) async {
    try {
      if (_serverConfigs.isEmpty) return;
      final decoded = await _sessionListStore.load(
        legacyPreferences: prefs,
        legacyKey: _sessionCachePrefsKey,
      );
      if (decoded == null) return;

      final configsById = {
        for (final config in _serverConfigs) config.id: config,
      };
      final loaded = <String, List<Session>>{};
      for (final entry in decoded.entries) {
        final serverId = entry.key.toString();
        final config = configsById[serverId];
        if (config == null || entry.value is! List) continue;

        final sessions = await loadSessionList(
          entry.value as List,
          server: config,
          cached: true,
        );
        sessions.removeWhere(
          (session) => _isSessionArchiveHidden(serverId, session.id),
        );
        loaded[serverId] = sessions;
      }

      if (_outgoingDisposed) return;
      for (final entry in loaded.entries) {
        if (_serverConfigs.any((config) => config.id == entry.key)) {
          _perServerSessions.putIfAbsent(entry.key, () => entry.value);
        }
      }
      _rebuildSessionList();
    } catch (e) {
      debugPrint('[Sessions] Failed to load session cache: $e');
    } finally {
      _isLoadingSessionCache = false;
      if (!_outgoingDisposed) notifyListeners();
    }
  }

  Future<void> _saveSessionCache() async {
    _sessionCacheSaveTimer?.cancel();
    _sessionCacheSaveTimer = null;
    try {
      final payload = <String, List<Map<String, dynamic>>>{};
      for (final config in _serverConfigs) {
        final sessions = _perServerSessions[config.id] ?? const <Session>[];
        payload[config.id] = sessions
            .map(
              (session) => session
                  .copyWith(running: false, subagents: const [])
                  .toJson(),
            )
            .toList();
      }
      await _sessionListStore.save(payload);
    } catch (e) {
      debugPrint('[Sessions] Failed to save session cache: $e');
    }
  }

  void _saveSessionCacheSoon() {
    _sessionCacheSaveTimer ??= Timer(const Duration(milliseconds: 500), () {
      unawaited(_saveSessionCache());
    });
  }

  String _archivePendingKey(String? serverId, String sessionId) {
    return '${serverId ?? ''}\u0001$sessionId';
  }

  String _archiveKeySessionId(String key) {
    final separator = key.indexOf('\u0001');
    return separator >= 0 ? key.substring(separator + 1) : key;
  }

  void _pruneArchivedSessionTombstones() {
    final cutoff = DateTime.now().subtract(_archiveTombstoneTtl);
    _archivedSessionTombstones.removeWhere((_, at) => at.isBefore(cutoff));
  }

  void _markArchivedSessionHidden(String? serverId, String sessionId) {
    _pruneArchivedSessionTombstones();
    _archivedSessionTombstones[_archivePendingKey(serverId, sessionId)] =
        DateTime.now();
  }

  bool _isSessionArchiveHidden(String? serverId, String sessionId) {
    _pruneArchivedSessionTombstones();
    if (_pendingArchivedSessions.containsKey(
      _archivePendingKey(serverId, sessionId),
    )) {
      return true;
    }
    if (_archivedSessionTombstones.containsKey(
      _archivePendingKey(serverId, sessionId),
    )) {
      return true;
    }
    // Exact Claude transfers briefly use the same native session ID on two
    // servers. A source tombstone must not hide the destination copy.
    if (serverId != null && serverId.isNotEmpty) return false;
    return _pendingArchivedSessions.values.any((s) => s.id == sessionId) ||
        _archivedSessionTombstones.keys.any(
          (key) => _archiveKeySessionId(key) == sessionId,
        );
  }

  void _clearArchiveMarkers(String? serverId, String sessionId) {
    _pendingArchivedSessions.remove(_archivePendingKey(serverId, sessionId));
    _archivedSessionTombstones.remove(_archivePendingKey(serverId, sessionId));
    _pendingArchivedSessions.removeWhere(
      (_, session) => session.id == sessionId,
    );
    _archivedSessionTombstones.removeWhere(
      (key, _) => _archiveKeySessionId(key) == sessionId,
    );
  }

  void _removeSessionFromLists(String? serverId, String sessionId) {
    _sessions.removeWhere((s) => s.id == sessionId);
    if (serverId != null && serverId.isNotEmpty) {
      _perServerSessions[serverId]?.removeWhere((s) => s.id == sessionId);
    } else {
      for (final sessions in _perServerSessions.values) {
        sessions.removeWhere((s) => s.id == sessionId);
      }
    }
    if (_perServerSessions.isNotEmpty) {
      _rebuildSessionList();
    }
    _saveSessionCacheSoon();
  }

  Session? _takePendingArchivedSession(String? serverId, String sessionId) {
    final exact = _pendingArchivedSessions.remove(
      _archivePendingKey(serverId, sessionId),
    );
    if (exact != null) return exact;

    for (final entry in _pendingArchivedSessions.entries) {
      if (entry.value.id == sessionId &&
          (serverId == null || entry.value.serverId == serverId)) {
        _pendingArchivedSessions.remove(entry.key);
        return entry.value;
      }
    }
    return null;
  }

  void _dropPendingArchivedSession(String? serverId, String sessionId) {
    _takePendingArchivedSession(serverId, sessionId);
    _markArchivedSessionHidden(serverId, sessionId);
    _removeSessionFromLists(serverId, sessionId);
  }

  void _restorePendingArchivedSession(String? serverId, String sessionId) {
    final session = _takePendingArchivedSession(serverId, sessionId);
    _archivedSessionTombstones.removeWhere(
      (key, _) => _archiveKeySessionId(key) == sessionId,
    );
    if (session == null) return;

    if (session.serverId.isNotEmpty) {
      final list = _perServerSessions.putIfAbsent(session.serverId, () => []);
      if (!list.any((s) => s.id == session.id)) {
        list.add(session);
      }
      _rebuildSessionList();
      _saveSessionCacheSoon();
    } else if (!_sessions.any((s) => s.id == session.id)) {
      _sessions.add(session);
      _sessions.sort((a, b) => b.lastActive.compareTo(a.lastActive));
    }
  }

  /// Export all server configs as compact maps for QR transfer.
  List<Map<String, dynamic>> exportServerConfigs() {
    return _serverConfigs.map((c) => c.toJson()).toList();
  }

  /// Restore relay access before any imported computer opens a connection.
  /// The credential must also be restored when all computers are duplicates.
  /// [confirmedRelays] is as in [importServerConfigs].
  Future<int> importTransferredConfigs(
    ExportPayload payload, {
    Set<String> confirmedRelays = const {},
  }) async {
    if (payload.subscriberToken.isNotEmpty) {
      await saveSubscriberToken(
        payload.subscriberToken,
        payload.subscriberEmail,
      );
    }
    final imported = await importServerConfigs(
      payload.servers,
      confirmedRelays: confirmedRelays,
    );
    if (payload.subscriberToken.isNotEmpty) {
      await checkSubscriptionStatus();
    }
    return imported;
  }

  /// Import server configs from compact maps (from a transfer decode).
  /// A computer already in the list, matched by name plus host or pairing
  /// token, takes the transferred credentials instead of being added twice.
  /// A saved computer's pinned key is never changed here: a file that
  /// carries another key for it describes another computer, which is added
  /// as its own entry. An entry that would put a computer on a relay other
  /// than the app's own is applied only when [confirmedRelays] holds that
  /// relay's host as [importRelaysToConfirm] gave it. Otherwise it is left
  /// out, and nothing of it is saved or sent. Returns how many computers
  /// were added or changed.
  Future<int> importServerConfigs(
    List<Map<String, dynamic>> configs, {
    Set<String> confirmedRelays = const {},
  }) async {
    int imported = 0;
    for (final m in configs) {
      final change = _importChange(m);
      if (change == null) continue;
      final relay = relayToConfirm(change.next, change.existing);
      if (relay != null && !confirmedRelays.contains(relay)) continue;
      if (change.existing == null) {
        await addServer(change.next);
      } else {
        await updateServer(change.next);
      }
      imported++;
    }
    return imported;
  }

  /// The relays, other than the app's own, that importing [configs] would
  /// put a computer on, each by the host to show the user and each once.
  /// The user is asked about every one before the import runs.
  Set<String> importRelaysToConfirm(List<Map<String, dynamic>> configs) => {
    for (final m in configs)
      if (_importChange(m) case final change?)
        ?relayToConfirm(change.next, change.existing),
  };

  /// What importing [m] would save: the entry as it would be stored, and
  /// the saved entry it replaces when there is one. Null when [m] is not
  /// applied or changes nothing.
  ({ServerConfig next, ServerConfig? existing})? _importChange(
    Map<String, dynamic> m,
  ) {
    final name = m['name'] as String? ?? 'Imported';
    final host = m['host'] as String? ?? '';
    final pairingToken = m['pairingToken'] as String? ?? '';
    final port = m['port'] as int? ?? 8085;
    final token = m['token'] as String? ?? '';
    final useRelay = m['useRelay'] as bool? ?? false;
    // Same default as ServerConfig.fromJson: relay computers auto route.
    final autoRoute = m['autoRoute'] as bool? ?? useRelay;
    final relayUrl = m['relayUrl'] as String? ?? '';
    final serverPubkey = m['serverPubkey'] as String? ?? '';
    final pairingSecret = m['pairingSecret'] as String? ?? '';
    final transport = m['transport'] == 2 ? 2 : null;
    // A secret that does not decode can prove nothing, and stored it
    // would hold its computer on a pairing that never connects.
    if (pairingSecret.isNotEmpty && decodeKey32(pairingSecret) == null) {
      return null;
    }

    final sameRoute = _serverConfigs.where(
      (existing) =>
          existing.name == name &&
          ((host.isNotEmpty && existing.host == host) ||
              (pairingToken.isNotEmpty &&
                  existing.pairingToken == pairingToken)),
    );
    // The entry with this very key, else one where either side has no key
    // yet. An entry pinned to another key is never the match.
    final existing =
        sameRoute
            .where(
              (existing) =>
                  serverPubkey.isNotEmpty &&
                  existing.serverPubkey == serverPubkey,
            )
            .firstOrNull ??
        sameRoute
            .where(
              (existing) =>
                  existing.serverPubkey.isEmpty || serverPubkey.isEmpty,
            )
            .firstOrNull;
    if (existing != null) {
      // A file that names no key leaves the saved one alone. A key is
      // only ever set here on an entry that had none.
      final key = serverPubkey.isEmpty ? existing.serverPubkey : serverPubkey;
      final updated = existing
          .withComputerKey(key)
          .copyWith(
            host: host,
            port: port,
            token: token,
            useRelay: useRelay,
            autoRoute: autoRoute,
            relayUrl: relayUrl,
            pairingToken: pairingToken,
            pairingSecret: pairingSecret,
            transport: transport,
          )
          .after(existing);
      if (!_requiresServerReconnect(existing, updated) &&
          existing.autoRoute == updated.autoRoute &&
          existing.pairingSecret == updated.pairingSecret) {
        return null;
      }
      return (next: updated, existing: existing);
    }

    return (
      next: ServerConfig(
        id: ServerConfig.generateId(),
        name: name,
        host: host,
        port: port,
        token: token,
        useRelay: useRelay,
        autoRoute: autoRoute,
        sortOrder: _serverConfigs.length,
        relayUrl: relayUrl,
        pairingToken: pairingToken,
        serverPubkey: serverPubkey,
        pairingSecret: pairingSecret,
        transport: transport,
        defaultCwd: m['defaultCwd'] as String? ?? '',
        colorValue: m['colorValue'] as int?,
      ),
      existing: null,
    );
  }

  /// Saves a scanned pairing code on a computer and reconnects via relay.
  /// [pairingSecret] is set for an `SA3` code, which puts the computer on
  /// transport v2. A code for another key makes the entry that computer,
  /// with none of the token or pairing stored for the old one. An old code
  /// for a computer already on v2 leaves it there, in its room and on its
  /// relay: such a code brings no pairing, so [ServerConfig.after] keeps
  /// the one the entry has.
  Future<void> pairServerRelay(
    String serverId, {
    required String relayUrl,
    required String pairingToken,
    required String serverPubkey,
    String pairingSecret = '',
  }) async {
    final idx = _serverConfigs.indexWhere((c) => c.id == serverId);
    if (idx < 0) return;
    final existing = _serverConfigs[idx];
    _serverConfigs[idx] = existing
        .withComputerKey(serverPubkey)
        .copyWith(
          useRelay: true,
          relayUrl: relayUrl,
          pairingToken: pairingToken,
          pairingSecret: pairingSecret,
          transport: pairingSecret.isEmpty ? null : 2,
        )
        .after(existing);
    await _saveServerConfigs();
    // Disconnect and reconnect with relay
    final ws = _connMgr.getConnection(serverId);
    ws?.disconnect();
    await _connMgr.setServers(_serverConfigs);
    await _registerPushNotifications();
    ws?.connect();
    account.syncSoon();
    notifyListeners();
  }

  void _setupListeners() {
    // A socket was turned away for lack of a subscription. That signal is
    // unsealed, and a room's computer can send one that looks the same, so
    // on its own it only costs that connection. Whether the subscription
    // has lapsed is asked of the relay over HTTPS, and the app's state and
    // what the user sees follow that answer.
    _relaySubscriptionRequiredSub = _connMgr.subscriptionRequired.listen((
      _,
    ) async {
      if (await checkSubscriptionStatus()) return;
      if (!_subscriptionRequiredController.isClosed) {
        _subscriptionRequiredController.add(null);
      }
    });
    _pairingChangeSub = _connMgr.pairingChanges.listen(
      (update) => unawaited(applyPairingChange(update.serverId, update.change)),
    );
    _statusSub = _connMgr.statusStream.listen((update) {
      _sessionListConnectionRevisions[update.serverId] =
          (_sessionListConnectionRevisions[update.serverId] ?? 0) + 1;
      // Update overall connection status — connected if ANY server is connected
      if (_connMgr.anyConnected) {
        _connectionStatus = ConnectionStatus.connected;
      } else {
        // Use the status of the active server, or the update's status
        _connectionStatus = update.status;
      }
      notifyListeners();
      // Auto-sync state on every (re)connect for this server
      if (update.status == ConnectionStatus.connected) {
        _resumeDownloadsForServer(update.serverId);
        _retryPendingAbortForServer(update.serverId);
        _retryPendingPromptsForServer(update.serverId);
        _syncStateToServer(serverId: update.serverId);
        unawaited(_syncPushRegistrationForServer(update.serverId));
      } else {
        _pauseSocketDownloadsForServer(update.serverId);
        if (update.serverId == _activeSessionServerId) {
          // A request written to a socket that subsequently disconnected is
          // no longer in flight. Reuse its correlation ID after reconnect
          // instead of creating a second competing resume request.
          _initialHistoryRequestDispatched = false;
        }
      }
    });

    _messageSub = _connMgr.messages
        .asyncMap((serverMsg) {
          return _handleServerMessage(serverMsg.data, serverMsg.serverId);
        })
        .listen(
          (_) {},
          onError: (Object error) {
            debugPrint(
              '[Connection] Could not apply message: ${error.runtimeType}',
            );
          },
        );

    _speechResultSub = _speech.onResult.listen((text) {
      // Speech results are handled by the UI text controller
    });

    _speechStatusSub = _speech.onListeningStatus.listen((listening) {
      _isListening = listening;
      notifyListeners();
    });
  }

  /// Sync preferences and resume active session after (re)connect.
  /// If [serverId] is given, syncs only to that server; otherwise syncs to active.
  void _syncStateToServer({String? serverId}) {
    if (serverId != null) _sentBoardGrants.remove(serverId);
    if (BoardStore.shared.secrets.isNotEmpty) _scheduleBoardGrants();
    void sendTo(Map<String, dynamic> msg) {
      if (serverId != null) {
        _connMgr.sendToServer(serverId, msg);
      } else {
        _send(msg);
      }
    }

    sendTo({'type': 'set_tts', 'enabled': _ttsEnabled});
    sendTo({
      'type': 'set_raw_mode',
      'enabled': _rawMode,
      if (_activeSessionId != null) 'sessionId': _activeSessionId,
    });
    // Sync TTS engine mode
    final engineStr = _ttsEngineMode == TtsEngineMode.kokoroServer
        ? 'kokoro_server'
        : _ttsEngineMode == TtsEngineMode.kokoroDevice
        ? 'kokoro_device'
        : 'system';
    sendTo({
      'type': 'set_tts_engine',
      'engine': engineStr,
      'voice': _kokoroServerEngine.selectedVoice?.id ?? 'af_heart',
    });
    final config = _serverConfigs
        .where((item) => item.id == (serverId ?? _activeServerId))
        .firstOrNull;
    if (config != null && config.systemPrompt.isNotEmpty) {
      sendTo({
        'type': 'set_server_settings',
        'systemPromptIfUnset': config.systemPrompt,
      });
    }

    // Request session list from this server (or all if no serverId)
    if (serverId != null) {
      // The session list comes with this server's views, or is asked for in
      // [_subscribeToViews] when the server has none.
      _connMgr.sendToServer(serverId, {'type': 'get_server_settings'});
      _connMgr.sendToServer(serverId, {'type': 'list_scheduled_tasks'});
    } else {
      requestServerSettings();
      requestSessionList();
      requestScheduledTasks();
      _requestActiveCodexMetadata();
    }

    // Resume active session only on the server that owns it
    if (_activeSessionId != null &&
        serverId != null &&
        serverId == _activeServerId) {
      final sessionId = _activeSessionId!;
      final historyRequestId =
          _initialHistoryRequestId ?? _beginInitialHistoryRequest(sessionId);
      if (!_initialHistoryRequestDispatched) {
        unawaited(
          _sendResumeWithCache(serverId, sessionId, historyRequestId, {
            'type': 'resume_session',
            'sessionId': sessionId,
            'historyRequestId': historyRequestId,
            'openTraceId': historyRequestId,
          }),
        );
      }
      _connMgr.sendToServer(serverId, {'type': 'get_status_sync'});
    }
  }

  /// The resume fields that let the server send only what this phone lacks:
  /// the per-entry cursor, plus the window fields older servers understand.
  Map<String, dynamic> _resumeCursorFields(Map<String, dynamic>? snapshot) {
    final checkpoint = _transcriptCache.resumeCheckpoint(snapshot);
    if (checkpoint == null) return const {};
    final cursor = _transcriptCache.resumeCursor(snapshot);
    return {
      'knownSessionSeq': checkpoint.latestSessionSeq,
      'knownHistoryOffset': checkpoint.historyOffset,
      'knownHistoryEntryCount': checkpoint.entryCount,
      'knownHistoryDigest': _transcriptCache.historyDigest(snapshot),
      if (cursor != null) ...{
        'knownEntryRevisions': cursor.entryRevisions,
        'knownEntryIdentityDigest': cursor.identityDigest,
        if (cursor.olderRevisions.isNotEmpty)
          'knownOlderRevisions': cursor.olderRevisions,
      },
    };
  }

  /// Sends [resume] with the transcript cache's cursor. A cache that is not in
  /// memory yet is read from disk first, and drawn if the chat is still empty,
  /// so a cold open paints at once and still gets a delta. A slow read sends
  /// the resume without a cursor rather than hold the open.
  Future<void> _sendResumeWithCache(
    String serverId,
    String sessionId,
    String requestId,
    Map<String, dynamic> resume,
  ) async {
    var snapshot = _transcriptCache.peek(serverId, sessionId);
    if (snapshot == null) {
      snapshot = await _transcriptCache
          .load(serverId, sessionId)
          .timeout(const Duration(milliseconds: 1500), onTimeout: () => null);
      if (_activeSessionId != sessionId ||
          _initialHistoryRequestId != requestId ||
          _initialHistoryRequestDispatched) {
        return;
      }
      if (snapshot != null && _messages.isEmpty) {
        _handleSessionHistory(snapshot, serverId: serverId, fromCache: true);
      }
    }
    final sent = _connMgr.sendToServer(serverId, {
      ...resume,
      ..._resumeCursorFields(snapshot),
    });
    if (sent) _markInitialHistoryRequestDispatched(requestId, sessionId);
  }

  Future<void> _restoreOutgoingQueue() async {
    try {
      for (final request in await _outgoingQueue.load()) {
        _pendingPromptDispatches[request.id] = request;
      }
      if (!_outgoingDisposed) {
        _restoreOutgoingBubbles();
        notifyListeners();
      }
    } catch (error) {
      outgoingQueueError = traceError(
        'outbox_load',
        'Saved requests could not be loaded: $error',
      );
      if (!_outgoingDisposed) notifyListeners();
    }
  }

  void _restoreOutgoingBubbles() {
    for (final request in _pendingPromptDispatches.values) {
      if (request.payload['type'] != 'prompt' ||
          request.serverId != (_activeSessionServerId ?? _activeServerId) ||
          request.payload['sessionId'] != _activeSessionId ||
          _messages.any(
            (m) =>
                m.id == request.id ||
                m.uuid == request.id ||
                m.clientMessageId == request.id,
          )) {
        continue;
      }
      // Back in its place by send time, so an old unsent message does not
      // jump below newer replies each time the chat reloads.
      final later = _messages.indexWhere(
        (m) => m.timestamp.isAfter(request.createdAt),
      );
      _messages.insert(
        later < 0 ? _messages.length : later,
        ChatMessage(
          id: request.id,
          sender: MessageSender.user,
          type: MessageType.text,
          timestamp: request.createdAt,
          textContent: request.displayText,
          attachments: _outgoingAttachments(request),
          isPending: true,
          delivery: request.error == null
              ? MessageDelivery.queued
              : MessageDelivery.failed,
        ),
      );
      _pendingLocalUserMessageIds.add(request.id);
    }
  }

  List<MessageAttachment> _outgoingAttachments(OutgoingRequest request) => [
    for (final file in request.files)
      MessageAttachment(
        path: (file['serverPath'] ?? file['path']) as String,
        name: file['name'] as String,
        isLocal: file['serverPath'] == null,
      ),
  ];

  Future<bool> _sendDurableCommand(
    String serverId,
    Map<String, dynamic> payload,
    String label,
  ) async {
    if (_serverCommandReceiptVersions[serverId] == 0) {
      return _connMgr.sendToServer(serverId, payload);
    }
    final sendKey = '$serverId:${payload['sessionId']}';
    final sendEpoch = _outgoingCancelEpochs[sendKey] ?? 0;
    final id =
        'command_${DateTime.now().microsecondsSinceEpoch}_${payload['type']}';
    final request = OutgoingRequest(
      id: id,
      serverId: serverId,
      payload: {...payload, 'commandId': id},
      displayText: label,
      createdAt: DateTime.now(),
    );
    try {
      await _outgoingReady;
      await _outgoingQueue.stage(request);
      if ((_outgoingCancelEpochs[sendKey] ?? 0) != sendEpoch) {
        await _outgoingQueue.remove(id);
        return false;
      }
      // Staged on disk, so the next launch replays it even if we closed meanwhile.
      if (_outgoingDisposed) return true;
      _pendingPromptDispatches[id] = request;
      notifyListeners();
      unawaited(_drainOutgoingQueue());
      return true;
    } catch (error) {
      outgoingQueueError = traceError(
        'outbox_save',
        'Could not save request: $error',
      );
      if (!_outgoingDisposed) notifyListeners();
      return false;
    }
  }

  /// The server has this device's message [id]: mark it received and stop
  /// showing it as queued, unless it still waits on an injection or upload.
  void _markReceived(String id) {
    for (final message in _messages) {
      if (message.id != id || message.sender != MessageSender.user) continue;
      message.delivery = MessageDelivery.received;
      if (message.injectionPriority == null && message.uploadProgress == null) {
        message.isPending = false;
      }
    }
  }

  /// Stops retrying request [id] and keeps [failure] on it for the delivery
  /// notice. The caller traces the failure so a chat row can share its ID.
  void _failOutgoing(String id, TracedError failure) {
    for (final message in _messages) {
      if (message.id == id && message.sender == MessageSender.user) {
        message.delivery = MessageDelivery.failed;
      }
    }
    final request = _pendingPromptDispatches[id];
    if (request == null) return;
    if (request.error == failure.message) return;
    request.failure = failure;
    unawaited(
      _outgoingQueue.save(request).catchError((Object error) {
        outgoingQueueError = traceError(
          'outbox_save',
          'Could not save request status: $error',
        );
        if (!_outgoingDisposed) notifyListeners();
      }),
    );
    notifyListeners();
  }

  void _forgetOutgoing(String id) {
    _pendingPromptDispatches.remove(id);
    _outgoingSentAt.remove(id);
    _outgoingHeldByComputer.remove(id);
    _outgoingRetryErrors.remove(id);
    unawaited(
      _outgoingQueue.remove(id).catchError((Object error) {
        outgoingQueueError = traceError(
          'outbox_remove',
          'A delivered request could not be removed from this device: $error',
        );
        if (!_outgoingDisposed) notifyListeners();
      }),
    );
    scheduleMicrotask(() => unawaited(_drainOutgoingQueue()));
  }

  Future<void> discardOutgoing(String id) async {
    await _outgoingReady;
    // An already transmitted operation may have started. Discard only stops
    // retrying delivery; Stop remains the control for running work.
    _forgetOutgoing(id);
    // A bubble the computer acknowledged but never saved is no longer
    // pending, yet has no transcript row to replace it.
    _messages.removeWhere(
      (m) => m.id == id && (m.isPending || m.sessionSeq == null),
    );
    _pendingLocalUserMessageIds.remove(id);
    notifyListeners();
    // Discarded means gone, queued secret values included, before returning.
    await _outgoingQueue.flush();
  }

  void _retryPendingPromptsForServer(String serverId) {
    _outgoingSentAt.removeWhere(
      (id, _) => _pendingPromptDispatches[id]?.serverId == serverId,
    );
    unawaited(_drainOutgoingQueue());
  }

  Future<void> _drainOutgoingQueue() async {
    if (_windowState != null) return _inState(null, _drainOutgoingQueue);
    await _outgoingReady;
    if (_outgoingDisposed) return;
    if (_drainingOutgoing) {
      _outgoingDrainRequested = true;
      return;
    }
    _outgoingDrainRequested = false;
    _drainingOutgoing = true;
    try {
      final destinations = <String>{};
      for (final request in _pendingPromptDispatches.values.toList()) {
        // A failed request waits for the user and is never resent, so it must
        // not hold later messages to the same conversation behind it.
        if (request.error != null) continue;
        final destination =
            '${request.serverId}:${request.payload['sessionId'] ?? request.payload['clientConversationId'] ?? request.payload['cwd']}';
        if (!_outgoingHeldByComputer.contains(request.id) &&
            !destinations.add(destination)) {
          continue;
        }
        if (_pendingHardStops.containsKey(
          _hardStopKey(
            request.serverId,
            request.payload['sessionId']?.toString() ?? '',
          ),
        )) {
          continue;
        }
        if (request.payload['type'] != 'prompt' &&
            DateTime.now().difference(request.createdAt) >
                const Duration(minutes: 2)) {
          _failOutgoing(
            request.id,
            traceError(
              'request_expired',
              'This request expired. Check the conversation before trying again.',
              serverId: request.serverId,
            ),
          );
          continue;
        }
        if (request.payload['type'] != 'prompt') {
          final receiptVersion =
              _serverCommandReceiptVersions[request.serverId];
          if (receiptVersion == null) continue;
          if (receiptVersion < 1) {
            _failOutgoing(
              request.id,
              traceError(
                'server_outdated',
                'Update this computer before retrying saved requests.',
                serverId: request.serverId,
              ),
            );
            continue;
          }
        }
        final ws = _connMgr.getConnection(request.serverId);
        if (ws?.status != ConnectionStatus.connected) continue;
        final last = _outgoingSentAt[request.id];
        if (last != null &&
            DateTime.now().difference(last) < const Duration(seconds: 15)) {
          continue;
        }
        _outgoingSentAt[request.id] = DateTime.now();
        final sessionId = request.payload['sessionId'] as String?;
        await _inState(
          _windowStateFor(request.serverId, sessionId),
          () => _sendOutgoingRequest(request, ws!),
        );
      }
    } finally {
      _drainingOutgoing = false;
      if (!_outgoingDisposed) {
        notifyListeners();
        if (_outgoingDrainRequested) unawaited(_drainOutgoingQueue());
      }
    }
  }

  /// Uploads [request]'s attachments and sends it, inside the chat it
  /// belongs to so its bubble and run status update there.
  Future<void> _sendOutgoingRequest(
    OutgoingRequest request,
    WebSocketService ws,
  ) async {
    final bubble =
        _messages.where((m) => m.id == request.id).firstOrNull ??
        ChatMessage(
          id: request.id,
          sender: MessageSender.user,
          type: MessageType.text,
          timestamp: request.createdAt,
          textContent: request.displayText,
        );
    try {
      if (!await _deliverQueuedSecrets(request, bubble)) return;
      if (!_pendingPromptDispatches.containsKey(request.id)) return;
      for (var i = 0; i < request.files.length; i++) {
        final file = request.files[i];
        if (file['serverPath'] != null) continue;
        file['serverPath'] = await _uploadFromPath(
          path: file['path'] as String,
          name: file['name'] as String,
          progressTarget: bubble,
          targetServerId: request.serverId,
          targetSessionId: request.payload['sessionId'] as String?,
          targetCwd: request.payload['cwd'] as String?,
          progressBase: i / request.files.length,
          progressSpan: 1 / request.files.length,
        );
        if (!_pendingPromptDispatches.containsKey(request.id)) break;
        await _outgoingQueue.save(request);
        bubble.attachments = _outgoingAttachments(request);
        notifyListeners();
      }
      if (!_pendingPromptDispatches.containsKey(request.id)) return;
      if ((request.files.isNotEmpty || request.secrets.isNotEmpty) &&
          request.payload['attachmentsPrepared'] != true) {
        request.payload['text'] = [
          for (final file in request.files)
            '[Attached file: ${file['serverPath']}]',
          for (final secret in request.secrets)
            if (secret.saved case final saved?)
              '[Attached secret: ${jsonEncode({'label': saved.label, 'scope': saved.scope, 'envHint': saved.envHint, 'filePath': saved.filePath})}]',
          request.payload['text'],
        ].join('\n');
        request.payload['attachmentsPrepared'] = true;
        await _outgoingQueue.save(request);
      }
      bubble.attachments = _outgoingAttachments(request);
      bubble.uploadProgress = null;
      if (!_pendingPromptDispatches.containsKey(request.id) ||
          _outgoingDisposed) {
        return;
      }
      _pendingCacheUserPromptContent[request.id] =
          request.payload['text']?.toString() ?? '';
      final sent = ws.send(request.payload);
      if (sent) _outgoingRetryErrors.remove(request.id);
      if (sent &&
          request.payload['type'] == 'prompt' &&
          !_isProcessing &&
          request.payload['sessionId'] == _activeSessionId &&
          request.serverId == (_activeSessionServerId ?? _activeServerId)) {
        _isProcessing = true;
        _processingSetAt = DateTime.now();
        _startPromptRuntime(startedAt: _processingSetAt!);
      }
    } catch (error) {
      // Keep the staged files and prompt for the next connection/attempt.
      bubble.uploadProgress = null;
      final message = 'Not sent yet, will retry: $error';
      if (_outgoingRetryErrors[request.id]?.message != message) {
        _outgoingRetryErrors[request.id] = traceError(
          'outbox_retry',
          message,
          serverId: request.serverId,
          sessionId: request.payload['sessionId'] as String?,
        );
      }
    }
  }

  /// Saves [request]'s secrets on its computer before the prompt goes out.
  /// Returns false when the request failed and now waits for the user. A
  /// computer that never answers throws, and the next drain tries again with
  /// the same IDs, so the computer keeps one copy.
  Future<bool> _deliverQueuedSecrets(
    OutgoingRequest request,
    ChatMessage bubble,
  ) async {
    final sessionId = request.payload['sessionId'] as String?;
    for (final secret in request.secrets) {
      if (secret.saved != null) continue;
      if (_serverSecretManagementVersions[request.serverId] == 0) {
        _failOutgoing(
          request.id,
          traceError(
            'server_outdated',
            '${_computerName(request.serverId)} needs a SocketAgent update '
                'to receive secrets.',
            serverId: request.serverId,
            sessionId: sessionId,
          ),
        );
        return false;
      }
      final value = await _outgoingQueue.secretValue(request.id, secret);
      if (value == null || value.isEmpty) {
        _failOutgoing(
          request.id,
          traceError(
            'secret_value_lost',
            'The value for ${secret.label} is no longer on this device. '
                'Remove this message and attach the secret again.',
            serverId: request.serverId,
            sessionId: sessionId,
          ),
        );
        return false;
      }
      final SecretMetadata saved;
      try {
        saved = await storeSecureInput(
          label: secret.label,
          value: value,
          scope: secret.scope,
          envHint: secret.envHint,
          requestId: 'secret_create_${secret.id}',
          targetServerId: request.serverId,
          targetSessionId: sessionId,
          targetCwd: request.payload['cwd'] as String?,
        );
      } on SecretOperationError catch (rejection) {
        if (rejection.retryable) rethrow;
        _failOutgoing(
          request.id,
          traceError(
            'secret_store',
            '${secret.label} was not saved: ${rejection.message}',
            serverId: request.serverId,
            sessionId: sessionId,
          ),
        );
        return false;
      }
      secret.saved = saved;
      await _outgoingQueue.save(request);
      await _outgoingQueue.forgetSecretValue(request.id, secret);
      _resolveMatchingSecureInput(saved);
      final index = _messages.indexOf(bubble);
      if (index >= 0) {
        _messages.insert(
          index,
          ChatMessage(
            id: 'secret_attach_${request.id}_${secret.id}',
            sender: MessageSender.system,
            type: MessageType.taskNotification,
            timestamp: DateTime.now(),
            textContent: 'Attached secret: ${saved.label} (${saved.scope})',
            toolName: 'secure_attached',
          ),
        );
      }
      notifyListeners();
    }
    return true;
  }

  /// Switch connection mode for a specific server (or first relay server).
  Future<void> setConnectionMode(
    ConnectionMode mode, {
    String? serverId,
  }) async {
    if (serverId != null) {
      final idx = _serverConfigs.indexWhere((c) => c.id == serverId);
      if (idx >= 0) {
        _serverConfigs[idx] = _serverConfigs[idx].copyWith(
          useRelay: mode == ConnectionMode.relay,
        );
        await _saveServerConfigs();
        await _connMgr.setServers(_serverConfigs);
      }
    } else {
      // Legacy: find first relay server
      for (var i = 0; i < _serverConfigs.length; i++) {
        final config = _serverConfigs[i];
        if (config.useRelay || config.isRelayPaired) {
          _serverConfigs[i] = config.copyWith(
            useRelay: mode == ConnectionMode.relay,
          );
          break;
        }
      }
      await _saveServerConfigs();
      await _connMgr.setServers(_serverConfigs);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('use_relay', mode == ConnectionMode.relay);
    }
    connectToServer();
    notifyListeners();
  }

  /// Reload relay config for a specific server after pairing.
  Future<void> reloadRelayConfig({
    bool switchToRelay = true,
    String? serverId,
  }) async {
    if (serverId != null) {
      // Per-server relay — config is in the ServerConfig
      final idx = _serverConfigs.indexWhere((c) => c.id == serverId);
      if (idx >= 0) {
        final config = _serverConfigs[idx];
        if (config.isRelayPaired) {
          await _connMgr.configureServerRelay(
            serverId,
            relayUrl: config.relayUrl,
            pairingToken: config.pairingToken,
            serverPubkey: config.serverPubkey,
          );
          if (switchToRelay) {
            final updated = config.copyWith(useRelay: true);
            _serverConfigs[idx] = updated;
            await _saveServerConfigs();
          }
        }
      }
      return;
    }
    // Legacy: reload from shared prefs (for backwards compat)
    final prefs = await SharedPreferences.getInstance();
    final relayUrl = prefs.getString('relay_url');
    final pairingToken = prefs.getString('pairing_token');
    final serverPubkey = prefs.getString('server_pubkey');
    if (relayUrl != null && pairingToken != null && serverPubkey != null) {
      // Apply to the first server that uses relay, or the first server
      final target = _serverConfigs.firstWhere(
        (c) => c.useRelay,
        orElse: () => _serverConfigs.first,
      );
      final updated = target
          .withComputerKey(serverPubkey)
          .copyWith(
            useRelay: switchToRelay,
            relayUrl: relayUrl,
            pairingToken: pairingToken,
          );
      final idx = _serverConfigs.indexWhere((c) => c.id == target.id);
      if (idx >= 0) _serverConfigs[idx] = updated;
      await _saveServerConfigs();
      await _connMgr.setServers(_serverConfigs);
    }
  }

  Future<void> connectToServer() async {
    await _settingsLoaded.future;
    _connMgr.connectAll();
  }

  /// The HTTPS base URL of the app's built-in relay. The app's own account
  /// work goes here: subscription, billing, reports, the vault and
  /// credential handoffs. No computer, pairing code, import or vault entry
  /// can name another relay for it (wire spec 14).
  String get relayHttpUrl => _relayHttpUrlFromWs(defaultRelayUrl)!;

  /// [relayHttpUrl] as the list the account requests below walk. One entry,
  /// always the built-in relay.
  List<String> _accountRelayHttpUrls() => [relayHttpUrl];

  /// The other relays this device's computers are stored on, as HTTPS base
  /// URLs, each with TLS or on this machine. A relay the user runs issues
  /// its own tokens and access codes, so the subscription check and the
  /// access code fall back to these, but only after the built-in relay has
  /// answered no and never when it could not be reached. A token the
  /// built-in relay has just called inactive is worth nothing to a hostile
  /// relay. The one cost left is that a stored relay can answer "active" and
  /// hide the paywall, which gives it nothing else.
  List<String> _storedRelayHttpUrls() => {
    for (final config in _serverConfigs)
      if (config.isRelayPaired) ?_relayHttpUrlFromWs(config.relayUrl),
  }.where((url) => url != relayHttpUrl).toList();

  Future<String?> reportAiResponse(
    ChatMessage message,
    AiResponseReportCategory category,
  ) async {
    if (message.sender != MessageSender.assistant ||
        message.textContent.trim().isEmpty) {
      return 'There is no assistant response to report.';
    }
    final packageInfo = await PackageInfo.fromPlatform();
    return _aiResponseReports.submit(
      relayHttpUrls: _accountRelayHttpUrls(),
      category: category,
      content: message.textContent,
      subscriberToken: _subscriberToken,
      appVersion: '${packageInfo.version}+${packageInfo.buildNumber}',
      distribution: AppBuild.distributionName,
      backend: _activeSessionBackend ?? '',
    );
  }

  /// Records an error the user is about to see and returns it with its ID.
  /// The app's error log always gets it. The computer's log gets it too
  /// while connected, prefixed with the same ID, so either side can find it.
  TracedError traceError(
    String kind,
    String message, {
    String? serverId,
    String? sessionId,
  }) {
    final error = TracedError(
      kind: kind,
      message: message,
      serverId: serverId ?? _activeSessionServerId ?? _activeServerId,
      sessionId: sessionId ?? _activeSessionId,
    );
    debugPrint('[Error ${error.id}] $kind: $message');
    unawaited(
      _errorLog.record(error).catchError((Object failure) {
        debugPrint(
          '[Error ${error.id}] Could not write the error log: $failure',
        );
      }),
    );
    final target = error.serverId;
    if (target != null && target.isNotEmpty) {
      _connMgr.sendToServer(target, {
        'type': 'client_event_error',
        'sessionId': error.sessionId ?? '',
        'eventType': kind,
        'errorId': error.id,
        'message': '[${error.id}] $message',
      });
    }
    return error;
  }

  /// A chat error row whose error is already traced.
  ChatMessage _errorRow(
    String kind,
    String message, {
    String? serverId,
    String? sessionId,
    String? retrySessionId,
  }) => ChatMessage.error(
    message,
    trace: traceError(kind, message, serverId: serverId, sessionId: sessionId),
    retrySessionId: retrySessionId,
  );

  /// Sends a traced error to the SocketAgent relay. Only the user's Report
  /// tap calls this. Returns null on success, otherwise what went wrong.
  Future<String?> reportError(TracedError error) async {
    final packageInfo = await PackageInfo.fromPlatform();
    final serverVersion =
        _serverRuntimeInfo[error.serverId]?['version']?.toString() ?? '';
    final failure = await _errorReports.submit(
      relayHttpUrls: _accountRelayHttpUrls(),
      error: error,
      subscriberToken: _subscriberToken,
      appVersion: '${packageInfo.version}+${packageInfo.buildNumber}',
      distribution: AppBuild.distributionName,
      platform:
          '${AppPlatform.operatingSystem} ${AppPlatform.operatingSystemVersion}',
      serverVersion: serverVersion,
      backend: _activeSessionBackend ?? '',
    );
    if (failure != null) {
      debugPrint('[Error ${error.id}] Report not sent: $failure');
    }
    return failure;
  }

  String? _relayHttpUrlFromWs(String relayUrl) {
    var value = relayUrl.trim();
    if (value.isEmpty) return null;
    if (value == 'ws://jarofdirt.info:9988' ||
        value == 'http://jarofdirt.info:9988') {
      value = 'wss://relay.jarofdirt.info';
    }
    final httpUrl = value
        .replaceFirst('wss://', 'https://')
        .replaceFirst('ws://', 'http://');
    return httpUrl.replaceFirst(RegExp(r'/+$'), '');
  }

  SharedPreferences? _cachedPrefs;

  bool get _subscriptionRefreshDue {
    if (_subscriberToken.isEmpty) return false;
    if (_subscriptionCheckInFlight != null) return false;
    if (!_subscriptionChecked) return true;
    final checkedAt = _subscriptionCheckedAt;
    if (checkedAt == null) return true;
    return DateTime.now().difference(checkedAt) >= _subscriptionRefreshInterval;
  }

  void refreshSubscriptionStatusIfStale() {
    if (!_subscriptionRefreshDue) return;
    unawaited(checkSubscriptionStatus());
  }

  /// Check subscription status via relay HTTP API (uses signed token).
  /// Calls are coalesced so several UI surfaces cannot stampede the relay.
  Future<bool> checkSubscriptionStatus() {
    final inFlight = _subscriptionCheckInFlight;
    if (inFlight != null) return inFlight;

    final future = _checkSubscriptionStatus();
    _subscriptionCheckInFlight = future;
    return future.whenComplete(() {
      if (_subscriptionCheckInFlight == future) {
        _subscriptionCheckInFlight = null;
      }
    });
  }

  /// What the relay at [httpUrl] says about [token], or null when it did not
  /// answer. The built-in relay takes the token in an `Authorization`
  /// header, so there it is in no URL. Another stored relay may be an older
  /// build that reads only the query string, so it gets that form. The log
  /// line names neither the URL nor the error text, which can hold it.
  Future<Map<String, dynamic>?> _subscriptionStatusAt(
    String httpUrl,
    String token,
  ) async {
    final status = Uri.parse('$httpUrl/api/subscription-status');
    try {
      final response =
          await (httpUrl == relayHttpUrl
                  ? http.get(
                      status,
                      headers: {'Authorization': 'Bearer $token'},
                    )
                  : http.get(status.replace(queryParameters: {'token': token})))
              .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      return jsonDecode(response.body) as Map<String, dynamic>;
    } catch (error) {
      debugPrint('[Subscription] Status check failed: ${error.runtimeType}');
      return null;
    }
  }

  Future<bool> _checkSubscriptionStatus() async {
    final token = _subscriberToken;
    if (token.isEmpty) {
      _subscriptionActive = false;
      _subscriptionChecked = true;
      _subscriptionCheckedAt = DateTime.now();
      notifyListeners();
      return false;
    }

    // The built-in relay answers first. Another relay is asked only when
    // the built-in one has answered that this token is not active with it.
    var statusData = await _subscriptionStatusAt(relayHttpUrl, token);
    if (_subscriberToken != token) return _subscriptionActive;
    if (statusData != null && statusData['active'] != true) {
      for (final httpUrl in _storedRelayHttpUrls()) {
        final data = await _subscriptionStatusAt(httpUrl, token);
        if (_subscriberToken != token) return _subscriptionActive;
        if (data?['active'] == true) {
          statusData = data;
          break;
        }
      }
    }

    if (statusData != null) {
      _subscriptionActive = statusData['active'] == true;
      _subscriptionProvider = statusData['provider'] as String? ?? '';
      final responseEmail = statusData['email'] as String?;
      if (responseEmail != null && responseEmail.isNotEmpty) {
        _subscriberEmail = responseEmail;
        await _secureStorage.setSubscriberEmail(responseEmail);
      }
      if (_subscriptionActive) {
        _subscriptionStatus = statusData['status'] as String? ?? '';
        final trialEnd = statusData['trialEnd'];
        _trialEnd = trialEnd is num
            ? DateTime.fromMillisecondsSinceEpoch(trialEnd.toInt())
            : null;
        final periodEnd = statusData['periodEnd'];
        _periodEnd = periodEnd is num
            ? DateTime.fromMillisecondsSinceEpoch(periodEnd.toInt())
            : null;
        _cancelAtPeriodEnd = statusData['cancelAtPeriodEnd'] == true;
      } else {
        _subscriptionStatus = '';
        _trialEnd = null;
        _periodEnd = null;
        _cancelAtPeriodEnd = false;
      }
    } else {
      // Keep the saved credential usable while the built-in relay is
      // unavailable. A later refresh will replace this cached state.
      _subscriptionActive = true;
      if (_subscriptionStatus.isEmpty) _subscriptionStatus = 'unknown';
    }

    _subscriptionChecked = true;
    _subscriptionCheckedAt = DateTime.now();
    notifyListeners();
    return _subscriptionActive;
  }

  Future<Map<String, dynamic>> createDirectCheckoutSession(String email) async {
    final normalizedEmail = email.trim();
    if (normalizedEmail.isEmpty) return {'error': 'Enter your email address.'};

    Object? lastError;
    for (final httpUrl in _accountRelayHttpUrls()) {
      try {
        final response = await http
            .post(
              Uri.parse('$httpUrl/api/direct/checkout'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({'email': normalizedEmail}),
            )
            .timeout(const Duration(seconds: 20));
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        if (response.statusCode == 200) return data;
        return {
          'error': data['error']?.toString() ?? 'Could not start checkout.',
        };
      } catch (error) {
        lastError = error;
        debugPrint('[Subscription] Direct checkout failed: $error');
      }
    }
    debugPrint('[Subscription] Direct checkout unavailable: $lastError');
    return {'error': 'Could not reach the relay to start checkout.'};
  }

  Future<String?> verifyDirectCheckoutSession(String sessionId) async {
    if (sessionId.trim().isEmpty) return 'Checkout session is missing.';

    Object? lastError;
    for (final httpUrl in _accountRelayHttpUrls()) {
      try {
        final response = await http
            .post(
              Uri.parse('$httpUrl/api/direct/checkout/verify'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({'sessionId': sessionId.trim()}),
            )
            .timeout(const Duration(seconds: 20));
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        if (response.statusCode != 200) {
          return data['error']?.toString() ?? 'Could not verify checkout.';
        }
        final relayToken = data['token'] as String?;
        if (relayToken == null || relayToken.isEmpty) {
          return 'The relay did not return an access token.';
        }
        final email = data['email'] as String? ?? '';
        await saveSubscriberToken(relayToken, email);
        _applySubscriptionDetails(data);
        notifyListeners();
        return null;
      } catch (error) {
        lastError = error;
        debugPrint(
          '[Subscription] Direct checkout verification failed: $error',
        );
      }
    }
    debugPrint(
      '[Subscription] Direct checkout verification unavailable: $lastError',
    );
    return 'Could not reach the relay to verify checkout.';
  }

  Future<String?> getDirectBillingPortalUrl() async {
    if (_subscriberToken.isEmpty) return null;

    for (final httpUrl in _accountRelayHttpUrls()) {
      try {
        final response = await http
            .post(
              Uri.parse('$httpUrl/api/direct/billing-portal'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({'subscriberToken': _subscriberToken}),
            )
            .timeout(const Duration(seconds: 20));
        if (response.statusCode != 200) continue;
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final url = data['url'] as String?;
        if (url != null && url.isNotEmpty) return url;
      } catch (error) {
        debugPrint('[Subscription] Direct billing portal failed: $error');
      }
    }
    return null;
  }

  /// Verify a Google Play purchase through the relay and save its access token.
  /// A null result means the purchase was verified.
  Future<String?> verifyGooglePlayPurchase(
    String purchaseToken,
    String productId,
  ) async {
    if (purchaseToken.trim().isEmpty || productId.trim().isEmpty) {
      return 'Google Play did not return a valid purchase.';
    }
    Object? lastError;
    for (final httpUrl in _accountRelayHttpUrls()) {
      try {
        final uri = Uri.parse('$httpUrl/api/google-play/verify');
        final response = await http
            .post(
              uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'purchaseToken': purchaseToken.trim(),
                'productId': productId.trim(),
              }),
            )
            .timeout(const Duration(seconds: 20));

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body) as Map<String, dynamic>;
          final relayToken = data['token'] as String?;
          if (relayToken == null || relayToken.isEmpty) {
            return 'The relay did not return an access token.';
          }
          await saveSubscriberToken(relayToken);
          _applySubscriptionDetails(data);
          notifyListeners();
          return null;
        }
        try {
          final errBody = jsonDecode(response.body) as Map<String, dynamic>;
          return errBody['error']?.toString() ??
              'Purchase verification failed (${response.statusCode}).';
        } catch (_) {
          return 'Purchase verification failed (${response.statusCode}).';
        }
      } catch (e) {
        lastError = e;
        debugPrint('[Subscription] Google Play verification failed: $e');
      }
    }
    debugPrint('[Subscription] Relay verification unavailable: $lastError');
    return 'Could not reach the relay to verify this purchase.';
  }

  /// Exchange an owner or comp access code for a signed relay access token.
  /// The built-in relay is asked first. A relay the user runs has a code of
  /// its own, so the other stored relays are asked too, but only once the
  /// built-in relay has answered that the code is not one of its own. A code
  /// the built-in relay could not be reached to judge goes nowhere else.
  Future<String?> requestAccessCode(String code) async {
    if (code.trim().isEmpty) return 'Enter your access code.';
    for (final httpUrl in [relayHttpUrl, ..._storedRelayHttpUrls()]) {
      final int status;
      try {
        final response = await http
            .post(
              Uri.parse('$httpUrl/api/access-code'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({'code': code.trim()}),
            )
            .timeout(const Duration(seconds: 15));
        status = response.statusCode;
        if (status == 200) {
          final data = jsonDecode(response.body) as Map<String, dynamic>;
          final relayToken = data['token'] as String?;
          if (relayToken == null || relayToken.isEmpty) {
            return 'The relay did not return an access token.';
          }
          await saveSubscriberToken(relayToken);
          _applySubscriptionDetails(data);
          notifyListeners();
          return null;
        }
      } catch (e) {
        debugPrint('[Subscription] Access code failed: ${e.runtimeType}');
        return 'Could not reach the relay.';
      }
      if (status != 403) return 'Could not reach the relay.';
    }
    return 'That access code is not valid.';
  }

  /// Exchange a Play Console review code for temporary relay access.
  Future<String?> requestPlayReviewAccess(String reviewCode) async {
    if (reviewCode.trim().isEmpty) return 'Enter the review code.';
    for (final httpUrl in _accountRelayHttpUrls()) {
      try {
        final response = await http
            .post(
              Uri.parse('$httpUrl/api/play-review-access'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({'reviewCode': reviewCode.trim()}),
            )
            .timeout(const Duration(seconds: 15));
        if (response.statusCode == 200) {
          final data = jsonDecode(response.body) as Map<String, dynamic>;
          final relayToken = data['token'] as String?;
          if (relayToken == null || relayToken.isEmpty) {
            return 'The relay did not return an access token.';
          }
          await saveSubscriberToken(relayToken);
          _applySubscriptionDetails(data);
          notifyListeners();
          return null;
        }
        if (response.statusCode == 403) return 'The review code is not valid.';
      } catch (e) {
        debugPrint('[Subscription] Play review access failed: $e');
      }
    }
    return 'Could not reach the relay.';
  }

  void _applySubscriptionDetails(Map<String, dynamic> data) {
    _subscriptionActive = data['active'] == true;
    _subscriptionChecked = true;
    _subscriptionCheckedAt = DateTime.now();
    _subscriptionStatus = data['status'] as String? ?? '';
    _subscriptionProvider = data['provider'] as String? ?? '';
    final email = data['email'] as String?;
    if (email != null && email.isNotEmpty) {
      _subscriberEmail = email;
      unawaited(_secureStorage.setSubscriberEmail(email));
    }
    final periodEnd = data['periodEnd'];
    _periodEnd = periodEnd is num
        ? DateTime.fromMillisecondsSinceEpoch(periodEnd.toInt())
        : null;
    final trialEnd = data['trialEnd'];
    _trialEnd = trialEnd is num
        ? DateTime.fromMillisecondsSinceEpoch(trialEnd.toInt())
        : null;
    _cancelAtPeriodEnd = data['cancelAtPeriodEnd'] == true;
  }

  /// Save subscriber token and email
  Future<void> saveSubscriberToken(String token, [String email = '']) async {
    _subscriberToken = token;
    _subscriberEmail = email;
    await _secureStorage.setSubscriberToken(token);
    if (email.isEmpty) {
      await _secureStorage.deleteSubscriberEmail();
    } else {
      await _secureStorage.setSubscriberEmail(email);
    }
    // Update subscriber token on all relay connections
    _connMgr.setSubscriberToken(_subscriberToken);
    await _connMgr.setServers(_serverConfigs);
    // Old connections can report a rejection while credentials are being
    // persisted and replaced. Set the new credential's state only after every
    // connection has been reconfigured, and allow an immediate status refresh.
    _subscriptionActive = true;
    _subscriptionChecked = false;
    _subscriptionCheckedAt = null;
    _subscriptionCheckInFlight = null;
    _subscriptionStatus = '';
    _subscriptionProvider = '';
    _trialEnd = null;
    _periodEnd = null;
    _cancelAtPeriodEnd = false;
    _connMgr.connectAll();
    await _registerPushNotifications();
    account.syncSoon();
    notifyListeners();
  }

  /// Clear subscriber token (sign out)
  Future<void> clearSubscriberToken() async {
    _subscriberToken = '';
    _subscriberEmail = '';
    _subscriptionActive = false;
    _subscriptionChecked = false;
    _subscriptionStatus = '';
    _subscriptionProvider = '';
    _trialEnd = null;
    _periodEnd = null;
    _cancelAtPeriodEnd = false;
    _subscriptionCheckedAt = null;
    _subscriptionCheckInFlight = null;
    await _secureStorage.deleteSubscriberToken();
    await _secureStorage.deleteSubscriberEmail();
    // Update subscriber token on all relay connections
    _connMgr.setSubscriberToken('');
    await _connMgr.setServers(_serverConfigs);
    notifyListeners();
  }

  /// Mark subscription as active
  void setSubscriptionActive(bool active) {
    _subscriptionActive = active;
    _subscriptionChecked = true;
    _subscriptionCheckedAt = DateTime.now();
    notifyListeners();
  }

  void disconnect() {
    _connMgr.disconnectAll();
  }

  void toggleRawMode() {
    _rawMode = !_rawMode;
    _ws.send({
      'type': 'set_raw_mode',
      'enabled': _rawMode,
      if (_activeSessionId != null) 'sessionId': _activeSessionId,
    });
    if (_rawMode && _activeSessionId != null && _rawItems.isEmpty) {
      _ws.send({
        'type': 'get_sdk_event_history',
        'sessionId': _activeSessionId,
        'limit': 300,
      });
    }
    notifyListeners();
  }

  void clearRawEvents() {
    _rawItems.clear();
    _currentMessageGroup = null;
    _currentContentBlock = null;
    notifyListeners();
  }

  void _processRawEvent(Map<String, dynamic> msg) {
    final sdkType = msg['sdkType'] as String? ?? '';
    final event = msg['event'] as Map<String, dynamic>?;
    final eventType = event?['type'] as String? ?? '';

    if (sdkType == 'stream_event') {
      switch (eventType) {
        case 'message_start':
          final message = event?['message'] as Map<String, dynamic>? ?? {};
          final usage = message['usage'] as Map<String, dynamic>?;
          final group = MessageGroup(
            timestamp: DateTime.now(),
            model: message['model'] as String?,
            inputUsage: usage,
          );
          _currentMessageGroup = group;
          _currentContentBlock = null;
          _addRawItem(SdkItem.message(group));
          break;

        case 'content_block_start':
          final cb = event?['content_block'] as Map<String, dynamic>? ?? {};
          final block = ContentBlock(
            index: (event?['index'] as num?)?.toInt() ?? 0,
            blockType: cb['type'] as String? ?? 'unknown',
            toolName: cb['name'] as String?,
            toolUseId: cb['id'] as String?,
          );
          _currentContentBlock = block;
          _currentMessageGroup?.contentBlocks.add(block);
          break;

        case 'content_block_delta':
          if (_currentContentBlock != null) {
            final delta = event?['delta'] as Map<String, dynamic>? ?? {};
            final deltaType = delta['type'] as String? ?? '';
            if (deltaType == 'text_delta') {
              _currentContentBlock!.accumulatedText +=
                  delta['text'] as String? ?? '';
            } else if (deltaType == 'input_json_delta') {
              _currentContentBlock!.accumulatedText +=
                  delta['partial_json'] as String? ?? '';
            } else if (deltaType == 'thinking_delta') {
              _currentContentBlock!.accumulatedText +=
                  delta['thinking'] as String? ?? '';
            }
            _currentContentBlock!.deltaCount++;
          }
          break;

        case 'content_block_stop':
          if (_currentContentBlock != null) {
            _currentContentBlock!.complete = true;
            _currentContentBlock = null;
          }
          break;

        case 'message_delta':
          if (_currentMessageGroup != null) {
            final usage = event?['usage'] as Map<String, dynamic>?;
            final delta = event?['delta'] as Map<String, dynamic>? ?? {};
            _currentMessageGroup!.outputTokens =
                (usage?['output_tokens'] as num?)?.toInt();
            _currentMessageGroup!.stopReason = delta['stop_reason'] as String?;
          }
          break;

        case 'message_stop':
          if (_currentMessageGroup != null) {
            _currentMessageGroup!.complete = true;
            _currentMessageGroup = null;
            _currentContentBlock = null;
          }
          break;
      }
    } else if (sdkType == 'system') {
      _addRawItem(
        SdkItem.system(
          timestamp: DateTime.now(),
          subtype: msg['subtype'] as String?,
          sessionId: msg['sessionId'] as String?,
          status: msg['status'] as String?,
          compactMetadata: msg['compactMetadata'] is Map
              ? Map<String, dynamic>.from(msg['compactMetadata'])
              : null,
          taskId: msg['taskId'] as String?,
          summary: msg['summary'] as String?,
          trigger: msg['trigger'] as String?,
          rawData: msg,
        ),
      );
    } else if (sdkType == 'tool_progress') {
      _addRawItem(
        SdkItem.toolProgress(
          timestamp: DateTime.now(),
          toolName: msg['toolName'] as String?,
          toolUseId: msg['toolUseId'] as String?,
          elapsed: (msg['elapsed'] as num?)?.toDouble(),
          rawData: msg,
        ),
      );
    } else if (sdkType == 'result') {
      _addRawItem(
        SdkItem.result(
          timestamp: DateTime.now(),
          cost: (msg['cost'] as num?)?.toDouble(),
          numTurns: (msg['numTurns'] as num?)?.toInt(),
          durationMs: (msg['durationMs'] as num?)?.toInt(),
          isError: msg['isError'] as bool?,
          modelUsage: msg['modelUsage'] as Map<String, dynamic>?,
          rawData: msg,
        ),
      );
    } else if (sdkType == 'codex_app_server') {
      final method = msg['method'] as String? ?? 'codex';
      final params = msg['params'];
      _addRawItem(
        SdkItem.standalone(
          timestamp:
              DateTime.tryParse(msg['ts'] as String? ?? '') ?? DateTime.now(),
          role: method,
          blocks: [
            {
              'type': params == null ? 'event' : 'json',
              'text': params == null
                  ? method
                  : const JsonEncoder.withIndent('  ').convert(params),
            },
          ],
          rawData: msg,
        ),
      );
    } else if (sdkType == 'assistant') {
      // Redundant — message card already has streamed content blocks.
    } else if (sdkType == 'user') {
      // User events carry tool results — match to the message that has
      // the corresponding tool_use block (by tool_use_id)
      final blocks = (msg['blocks'] as List?)
          ?.map((b) => Map<String, dynamic>.from(b as Map))
          .toList();
      if (blocks != null) {
        // Collect tool_use_ids from these results
        final resultIds = blocks
            .where(
              (b) => b['type'] == 'tool_result' && b['tool_use_id'] != null,
            )
            .map((b) => b['tool_use_id'] as String)
            .toSet();

        // Search backwards for the message group with matching tool_use blocks
        for (int i = _rawItems.length - 1; i >= 0; i--) {
          final item = _rawItems[i];
          if (item.itemType == SdkItemType.message &&
              item.messageGroup != null) {
            final g = item.messageGroup!;
            final hasMatch = g.contentBlocks.any(
              (cb) =>
                  cb.blockType == 'tool_use' &&
                  cb.toolUseId != null &&
                  resultIds.contains(cb.toolUseId),
            );
            if (hasMatch) {
              g.toolResults = [...?g.toolResults, ...blocks];
              break;
            }
          }
        }
      }
    }

    // Throttle UI rebuilds to ~10/sec when in raw mode
    if (_rawMode) {
      _rawThrottle ??= Timer(const Duration(milliseconds: 100), () {
        _rawThrottle = null;
        notifyListeners();
      });
    }
  }

  void _addRawItem(SdkItem item) {
    _rawItems.add(item);
    if (_rawItems.length > 300) {
      _rawItems.removeRange(0, _rawItems.length - 300);
      if (_currentMessageGroup != null) {
        final found = _rawItems.any(
          (i) => i.messageGroup == _currentMessageGroup,
        );
        if (!found) {
          _currentMessageGroup = null;
          _currentContentBlock = null;
        }
      }
    }
  }

  void _restoreSdkEvents(List events) {
    _rawItems.clear();
    _currentMessageGroup = null;
    _currentContentBlock = null;

    MessageGroup? currentGroup;

    for (final raw in events) {
      if (raw is! Map) continue;
      final e = Map<String, dynamic>.from(raw);
      final sdkType = e['sdkType'] as String? ?? '';
      final ts = DateTime.tryParse(e['ts'] as String? ?? '') ?? DateTime.now();

      switch (sdkType) {
        case 'message_start':
          currentGroup = MessageGroup(
            timestamp: ts,
            model: e['model'] as String?,
            inputUsage: e['usage'] as Map<String, dynamic>?,
          );
          _rawItems.add(SdkItem.message(currentGroup));
          break;
        case 'content_block':
          if (currentGroup != null) {
            currentGroup.contentBlocks.add(
              ContentBlock(
                index: (e['blockIndex'] as num?)?.toInt() ?? 0,
                blockType: e['blockType'] as String? ?? 'unknown',
                toolName: e['toolName'] as String?,
                toolUseId: e['toolUseId'] as String?,
                accumulatedText: e['text'] as String? ?? '',
                deltaCount: (e['deltaCount'] as num?)?.toInt() ?? 0,
                complete: true,
              ),
            );
          }
          break;
        case 'message_delta':
          if (currentGroup != null) {
            currentGroup.outputTokens =
                (e['usage'] as Map?)?['output_tokens'] as int?;
            currentGroup.stopReason = e['stopReason'] as String?;
          }
          break;
        case 'message_stop':
          if (currentGroup != null) {
            currentGroup.complete = true;
            currentGroup = null;
          }
          break;
        case 'system':
          _rawItems.add(
            SdkItem.system(
              timestamp: ts,
              subtype: e['subtype'] as String?,
              sessionId: e['sessionId'] as String?,
              status: e['status'] as String?,
              compactMetadata: e['compactMetadata'] is Map
                  ? Map<String, dynamic>.from(e['compactMetadata'])
                  : null,
              taskId: e['taskId'] as String?,
              summary: e['summary'] as String?,
              trigger: e['trigger'] as String?,
              rawData: e,
            ),
          );
          break;
        case 'tool_progress':
          _rawItems.add(
            SdkItem.toolProgress(
              timestamp: ts,
              toolName: e['toolName'] as String?,
              toolUseId: e['toolUseId'] as String?,
              elapsed: (e['elapsed'] as num?)?.toDouble(),
              rawData: e,
            ),
          );
          break;
        case 'assistant':
          // Redundant — message card already has streamed content blocks
          break;
        case 'user':
          // Tool results — match by tool_use_id to the message that requested them
          final userBlocks = (e['blocks'] as List?)
              ?.map((b) => Map<String, dynamic>.from(b as Map))
              .toList();
          if (userBlocks != null) {
            final resultIds = userBlocks
                .where(
                  (b) => b['type'] == 'tool_result' && b['tool_use_id'] != null,
                )
                .map((b) => b['tool_use_id'] as String)
                .toSet();
            for (int i = _rawItems.length - 1; i >= 0; i--) {
              final item = _rawItems[i];
              if (item.itemType == SdkItemType.message &&
                  item.messageGroup != null) {
                final g = item.messageGroup!;
                final hasMatch = g.contentBlocks.any(
                  (cb) =>
                      cb.blockType == 'tool_use' &&
                      cb.toolUseId != null &&
                      resultIds.contains(cb.toolUseId),
                );
                if (hasMatch) {
                  g.toolResults = [...?g.toolResults, ...userBlocks];
                  break;
                }
              }
            }
          }
          break;
        case 'result':
          _rawItems.add(
            SdkItem.result(
              timestamp: ts,
              cost: (e['cost'] as num?)?.toDouble(),
              numTurns: (e['numTurns'] as num?)?.toInt(),
              durationMs: (e['durationMs'] as num?)?.toInt(),
              isError: e['isError'] as bool?,
              modelUsage: e['modelUsage'] as Map<String, dynamic>?,
              rawData: e,
            ),
          );
          break;
        case 'codex_app_server':
          final method = e['method'] as String? ?? 'codex';
          final params = e['params'];
          _rawItems.add(
            SdkItem.standalone(
              timestamp: ts,
              role: method,
              blocks: [
                {
                  'type': params == null ? 'event' : 'json',
                  'text': params == null
                      ? method
                      : const JsonEncoder.withIndent('  ').convert(params),
                },
              ],
              rawData: e,
            ),
          );
          break;
      }
    }
    if (_rawItems.length > 300) {
      _rawItems.removeRange(0, _rawItems.length - 300);
    }
    notifyListeners();
  }

  bool _handleNotificationOnlyServerMessage(
    String type,
    Map<String, dynamic> msg,
    String? serverId,
  ) {
    switch (type) {
      case 'session_state_changed':
        final sessionState = msg['state'] as String? ?? 'idle';
        final stateSessionId = msg['sessionId'] as String? ?? '';
        if (stateSessionId.isEmpty) return true;
        _sessionLiveState.setRunning(
          serverId,
          stateSessionId,
          sessionState != 'idle',
        );
        final serverActiveStartedAt = _parseServerDateTime(
          msg['activeStartedAt'],
        );
        if (sessionState == 'running') {
          _markSessionRunning(
            stateSessionId,
            serverId: serverId,
            startedAt: serverActiveStartedAt,
          );
        } else if (sessionState == 'idle') {
          _markSessionIdle(stateSessionId, serverId: serverId);
        }
        return true;
      case 'result':
        final sessionId = msg['sessionId'] as String? ?? '';
        if (sessionId.isEmpty) return true;
        _sessionLiveState.setRunning(serverId, sessionId, false);
        _markSessionIdle(sessionId, serverId: serverId);
        return true;
    }
    return false;
  }

  Future<void> _handleServerMessage(
    Map<String, dynamic> msg, [
    String? serverId,
  ]) async {
    final type = msg['type'] as String?;
    if (type == null) return;

    // App-wide approval cards belong to no chat, so they skip session
    // routing and prompt wherever the app is.
    if (type == 'computer_access_request' && msg['appWide'] == true) {
      _handleAppWideAccessRequest(msg, serverId);
      return;
    }
    if (type == 'computer_access_resolved' &&
        _appWideAccess.any((m) => m.questionId == msg['requestId'])) {
      _handleComputerAccessResolved(msg);
      return;
    }

    final messageSessionId = msg['sessionId'] as String?;
    // A chat open in a window handles its own session's events.
    if (_windowState == null) {
      final window = _windowStateFor(
        serverId,
        messageSessionId ?? _outgoingSessionId(msg),
      );
      if (window != null) {
        return _inState(window, () => _handleServerMessage(msg, serverId));
      }
    }
    _cacheDurableLiveEvent(msg, serverId);
    final isForActiveSession = sessionMessageBelongsToActiveChat(
      messageSessionId: messageSessionId,
      messageServerId: serverId,
      activeSessionId: _activeSessionId,
      activeServerId: _activeSessionServerId ?? _activeServerId,
    );

    // Messages that should be processed from ANY server
    const globalTypes = {
      'session_list',
      'status_sync',
      'codex_realtime_event',
      'view_transition',
      'view_error',
      'directory_listing',
      'file_manager_list_result',
      'file_manager_stat_result',
      'file_manager_protected_result',
      'file_manager_operation_result',
      'file_manager_text_result',
      'memory_read_result',
      'memory_action_result',
      'backend_config_list_result',
      'backend_config_text_result',
      'backend_config_write_result',
      'device_list_result',
      'device_approve_result',
      'device_deny_result',
      'device_remove_result',
      'pairing_reset_result',
      'device_pending',
      'device_pending_cleared',
      'device_auth_result',
      'link_room_info_result',
      'computer_link_list_result',
      'computer_link_result',
      'cwd_check',
      'sdk_session_list',
      'version_info',
      'update_result',
      'recent_cwds',
      'archive_list',
      'archive_history',
      'session_archived',
      'session_archive_failed',
      'archive_restored',
      'archive_restore_failed',
      'archive_deleted',
      'server_capabilities',
      'codex_goal_state',
      'session_memory_state',
      'session_memory_error',
      'secret_inventory',
      'html_plan_list',
      'html_plan_operation_result',
      'html_plan_revision_list',
      'html_plan_revision',
      'server_settings',
      'backend_install_progress',
      'backend_auth_callback_result',
      'backend_auth_required',
      'terminal_status',
      'terminal_output',
      'terminal_exited',
      'terminal_error',
      'file',
      'file_data',
      'file_start',
      'file_chunk',
      'file_complete',
      'file_error',
      'upload_complete',
      'upload_progress',
      'upload_chunk_ack',
      'push_token_registered',
      'push_token_unregistered',
      'push_registration_status',
      'private_integration_auth_result',
      'browser_session_state',
      'browser_frame',
      'browser_clipboard',
      'browser_focus',
      'browser_prompt',
      'browser_prompt_closed',
      'browser_tabs',
      'browser_session_error',
      'browser_runtime_install_progress',
      'command_receipt',
      'prompt_received',
      'prompt_failed',
      'abort_ack',
      'scheduled_task_notification',
      'codex_reset_result',
      'reminder',
      'rate_limit_event',
      'session_transfer_job_result',
      'session_transfer_estimate_result',
      'session_transfer_export_result',
      'session_transfer_import_result',
      'session_transfer_discard_result',
    };
    final pendingPrivateAuthChallengeId = _pendingPrivateAuthChallengeRequestId(
      type,
      serverId,
    );
    final isGlobalType =
        globalTypes.contains(type) ||
        isScheduledTaskStateMessage(type) ||
        isDirectPrivateIntegrationAuthMessage(
          type,
          msg,
          directAuthRequestIds: _directPrivateAuthRequestIds,
          hasPendingChallenge: pendingPrivateAuthChallengeId != null,
          hasPendingOutcome: _privateAuthOutcomeCompleters.containsKey(
            msg['authRequestId'],
          ),
        );

    // Route: only process non-global messages from the active server
    final fromInactiveServer =
        !isGlobalType &&
        !isForActiveSession &&
        serverId != null &&
        _activeServerId != null &&
        serverId != _activeServerId;
    if (fromInactiveServer) {
      _handleNotificationOnlyServerMessage(type, msg, serverId);
      _ackDeferredSessionDelivery(msg, serverId);
      return;
    }

    // Visible chat state is single-session. If a long-running session emits
    // messages after the user has opened another session, do not append those
    // events to the current chat; they will be restored from that session's
    // persisted history when the user opens it again.
    final replacementSessionId = type == 'session_created'
        ? msg['replacesSessionId'] as String?
        : null;
    final replacesActiveSession =
        replacementSessionId != null &&
        replacementSessionId.isNotEmpty &&
        replacementSessionId == _activeSessionId;
    if (!isGlobalType &&
        messageSessionId != null &&
        messageSessionId.isNotEmpty) {
      if (_activeSessionId == null) {
        // A new chat has no ID to match on. It takes only the announcement
        // of its own session, never one from another chat's turn.
        if (type != 'session_created' ||
            !sessionCreatedBelongsToNewChat(
              sessionId: messageSessionId,
              replacesSessionId: replacementSessionId,
              firstMessageSubmitted: _messages.isNotEmpty,
            )) {
          _handleNotificationOnlyServerMessage(type, msg, serverId);
          _ackDeferredSessionDelivery(msg, serverId);
          return;
        }
      } else if (!isForActiveSession && !replacesActiveSession) {
        _handleNotificationOnlyServerMessage(type, msg, serverId);
        _ackDeferredSessionDelivery(msg, serverId);
        return;
      }
    }

    final transcriptKey = _activeTranscriptKey();
    if (transcriptKey != null && messageSessionId == _activeSessionId) {
      _visibleTranscript.record(transcriptKey, [msg]);
    }

    // Capture SDK events for raw debug mode (coalesced)
    if (type == 'sdk_event') {
      _processRawEvent(msg);
      return; // Don't process sdk_event further — it's debug-only
    }

    final deliveryId = msg['deliveryId'] as String?;
    final deliverySessionId = msg['sessionId'] as String?;
    final acknowledgesDelivery =
        deliveryId != null &&
        deliveryId.isNotEmpty &&
        deliverySessionId != null &&
        deliverySessionId.isNotEmpty &&
        (type == 'tool_call' ||
            type == 'tool_result' ||
            type == 'user_message_uuid' ||
            type == 'file' ||
            type == 'html_plan' ||
            type == 'browser_session_open' ||
            type == 'monitor_output' ||
            type == 'text' ||
            type == 'thinking');
    final deliveryEventKey = acknowledgesDelivery
        ? acknowledgedSessionEventKey(msg)
        : null;
    if (acknowledgesDelivery &&
        (_appliedSessionDeliveryIds.contains(deliveryId) ||
            (deliveryEventKey != null &&
                _appliedSessionEventKeys.contains(deliveryEventKey)))) {
      _ackSessionDelivery(deliverySessionId, deliveryId, serverId);
      return;
    }
    if (isStaleTranscriptRevision(_messages, msg)) {
      if (acknowledgesDelivery) {
        _rememberAppliedSessionDelivery(deliveryId);
        if (deliveryEventKey != null) {
          _rememberAppliedSessionEventKey(deliveryEventKey);
        }
        _ackSessionDelivery(deliverySessionId, deliveryId, serverId);
      }
      return;
    }

    try {
      switch (type) {
        case 'text':
          _handleTextMessage(msg);
          break;
        case 'thinking':
          _handleThinkingMessage(msg);
          break;
        case 'thinking_tokens':
          _handleThinkingTokens(msg);
          break;
        case 'tool_call':
          _handleToolCall(msg);
          break;
        case 'tool_result':
          _handleToolResult(msg);
          break;
        case 'tool_result_chunk':
          _handleToolResultChunk(msg);
          break;
        case 'tool_image':
          _handleToolImage(msg);
          break;
        case 'codex_plan':
          _handleCodexPlan(msg);
          break;
        case 'tool_progress':
          _handleToolProgress(msg);
          break;
        case 'history_retracted':
          _handleHistoryRetraction(msg, serverId);
          break;
        case 'tool_stderr':
          _handleToolStderr(msg);
          break;
        case 'full_output':
          _handleFullOutput(msg);
          break;
        case 'question':
          _handleQuestion(msg);
          break;
        case 'secure_input_request':
          _handleSecureInputRequest(msg);
          break;
        case 'secure_input_saved':
          _handleSecureInputSaved(msg);
          break;
        case 'secure_input_cancelled':
          _handleSecureInputCancelled(msg);
          break;
        case 'secret_inventory':
          _handleSecretInventory(msg, serverId);
          break;
        case 'secret_operation_result':
          _handleSecretOperationResult(msg);
          break;
        case 'html_plan':
          _handleHtmlPlan(msg);
          break;
        case 'html_plan_list':
          _handleHtmlPlanList(msg);
          break;
        case 'html_plan_operation_result':
          _handleHtmlPlanOperationResult(msg);
          break;
        case 'html_plan_revision_list':
          _handleHtmlPlanRevisionList(msg);
          break;
        case 'html_plan_revision':
          _handleHtmlPlanRevision(msg);
          break;
        case 'result':
          _handleResult(msg);
          break;
        case 'abort_ack':
          _handleAbortAck(msg, serverId);
          break;
        case 'subagent_result':
          _handleSubagentResult(msg);
          break;
        case 'active_subagents':
          _handleActiveSubagents(msg);
          break;
        case 'session_created':
          _handleSessionCreated(msg, serverId);
          break;
        case 'session_history':
          _handleSessionHistory(msg, serverId: serverId);
          break;
        case 'session_run_completed':
          final boundary = msg['boundary'];
          if (boundary is Map) {
            _handleSessionHistory({
              'type': 'session_history',
              'sessionId': msg['sessionId'],
              'messages': [Map<String, dynamic>.from(boundary)],
              'historyKind': 'append',
              if (msg['runStats'] is Map) 'runStats': msg['runStats'],
            }, serverId: serverId);
          }
          break;
        case 'session_list':
          await _handleSessionList(msg, serverId);
          break;
        case 'project_board_member':
          _handleProjectBoardMember(msg);
          break;
        case 'project_board_key':
          _handleProjectBoardKey(msg, serverId);
          break;
        case 'view_transition':
          if (serverId != null) {
            if (msg['start'] == 0) _connMgr.note(serverId, 'views received');
            await _applyViewTransition(msg, serverId);
          }
          break;
        case 'view_error':
          if (serverId != null) {
            if (_viewSyncs[serverId] case final viewSync?) {
              _connMgr.sendToServer(
                serverId,
                viewSync.resetMessage(
                  'view_error ${msg['reason']} ${msg['message'] ?? msg['expected'] ?? ''}',
                ),
              );
            }
          }
          break;
        case 'server_capabilities':
          {
            final raw = msg['backends'];
            final backends = (raw is List)
                ? raw.whereType<String>().toList()
                : <String>['claude'];
            if (serverId != null) {
              _subscribeToViews(serverId, msg['views']);
              _serverCommandReceiptVersions[serverId] =
                  (msg['commandReceiptVersion'] as num?)?.toInt() ?? 0;
              unawaited(_drainOutgoingQueue());
              _captureServerRuntimeInfo(msg, serverId);
              _serverPushCapabilities[serverId] =
                  PushDeliveryCapabilities.fromServerValue(
                    msg['pushNotifications'],
                  );
              _serverBackends[serverId] = backends;
              final secretManagement = msg['secretManagement'];
              _serverSecretManagementVersions[serverId] =
                  secretManagement is Map
                  ? (secretManagement['version'] as num?)?.toInt() ?? 0
                  : 0;
              final sessionTransfer = msg['sessionTransfer'];
              _serverSessionTransferVersions[serverId] = sessionTransfer is Map
                  ? (sessionTransfer['version'] as num?)?.toInt() ?? 0
                  : 0;
              final multiSession = msg['multiSession'];
              _serverMultiSessionVersions[serverId] = multiSession is Map
                  ? (multiSession['version'] as num?)?.toInt() ?? 0
                  : 0;
              final codexGoals = msg['codexGoals'];
              _serverCodexGoalVersions[serverId] = codexGoals is Map
                  ? (codexGoals['version'] as num?)?.toInt() ?? 0
                  : 0;
              final sessionMemory = msg['sessionMemory'];
              _serverSessionMemoryVersions[serverId] = sessionMemory is Map
                  ? (sessionMemory['version'] as num?)?.toInt() ?? 0
                  : 0;
              if (msg['taskDismissals'] is Map) {
                _serversWithTaskDismissals.add(serverId);
              } else {
                _serversWithTaskDismissals.remove(serverId);
              }
              if (msg['claudeAdditionalDirectories'] is Map) {
                _serversWithClaudeAdditionalDirectories.add(serverId);
              } else {
                _serversWithClaudeAdditionalDirectories.remove(serverId);
              }
              if (msg['claudeBackgroundTasks'] is Map) {
                _serversWithClaudeBackgroundTasks.add(serverId);
              } else {
                _serversWithClaudeBackgroundTasks.remove(serverId);
              }
              if (msg['toolControls'] is Map) {
                _serversWithToolControls.add(serverId);
              } else {
                _serversWithToolControls.remove(serverId);
              }
              final browserSessions = msg['browserSessions'];
              if (browserSessions is Map &&
                  browserSessions['nativeInput'] == true) {
                _serversWithBrowserNativeInput.add(serverId);
              } else {
                _serversWithBrowserNativeInput.remove(serverId);
              }
              if (browserSessions is Map && browserSessions['close'] == true) {
                _serversWithBrowserClose.add(serverId);
              } else {
                _serversWithBrowserClose.remove(serverId);
              }
              if (browserSessions is Map && browserSessions['start'] == true) {
                _serversWithBrowserStart.add(serverId);
              } else {
                _serversWithBrowserStart.remove(serverId);
              }
              if (browserSessions is Map &&
                  browserSessions['deleteProfile'] == true) {
                _serversWithBrowserProfileDelete.add(serverId);
              } else {
                _serversWithBrowserProfileDelete.remove(serverId);
              }
              if (browserSessions is Map &&
                  browserSessions['profiles'] == true) {
                _serversWithBrowserProfiles.add(serverId);
              } else {
                _serversWithBrowserProfiles.remove(serverId);
              }
              if (msg['backendConfig'] is Map) {
                _serversWithBackendConfig.add(serverId);
              } else {
                _serversWithBackendConfig.remove(serverId);
              }
              if (msg['backendSwitch'] is Map) {
                _serversWithBackendSwitch.add(serverId);
              } else {
                _serversWithBackendSwitch.remove(serverId);
              }
              if (msg['sessionNotifications'] is Map) {
                _serversWithQuietHelpers.add(serverId);
              } else {
                _serversWithQuietHelpers.remove(serverId);
              }
              _captureDeviceCapabilities(msg, serverId);
              _captureCodexDriverSettings(msg, serverId);
              unawaited(
                (() async {
                  await _captureRotatedToken(serverId, msg);
                  await _captureRelayPairingFromCapabilities(serverId, msg);
                  await _captureDirectRouteFromCapabilities(serverId, msg);
                  if (_connMgr.statusOf(serverId) ==
                      ConnectionStatus.connected) {
                    await _syncPushRegistrationForServer(serverId);
                  }
                })(),
              );
              notifyListeners();
            }
            break;
          }
        case 'server_settings':
          {
            if (serverId != null) {
              _captureCodexDriverSettings(msg, serverId);
              notifyListeners();
            }
            break;
          }
        case 'backend_auth_callback_result':
          final callbackKey = '$serverId::${msg['requestId']}';
          final pending = _backendAuthCallbackReplies.remove(callbackKey);
          if (pending != null && !pending.isCompleted) {
            pending.complete(msg['success'] == true);
          }
          break;
        case 'backend_install_progress':
          _handleBackendInstallProgress(msg, serverId);
          break;
        case 'backend_auth_required':
          _handleBackendAuthRequired(msg, serverId);
          break;
        case 'backend_auth_recovery':
          final recoverySessionId = msg['sessionId']?.toString() ?? '';
          if (recoverySessionId.isNotEmpty) {
            if (msg['active'] == true) {
              _backendAuthRecoveryBySession[recoverySessionId] =
                  msg['message']?.toString() ??
                  'Refreshing backend authentication...';
            } else {
              _backendAuthRecoveryBySession.remove(recoverySessionId);
            }
            notifyListeners();
          }
          break;
        case 'terminal_status':
        case 'terminal_output':
        case 'terminal_exited':
        case 'terminal_error':
          _handleTerminalMessage(msg, serverId);
          break;
        case 'push_token_registered':
          {
            final appServerId = msg['appServerId'];
            _markPushRegistered(
              serverId ?? (appServerId is String ? appServerId : null),
            );
            break;
          }
        case 'push_token_unregistered':
          {
            final appServerId = msg['appServerId'];
            _markPushUnregistered(
              serverId ?? (appServerId is String ? appServerId : null),
              explicitlyDisabled: true,
            );
            break;
          }
        case 'push_registration_status':
          {
            final appServerId = msg['appServerId'];
            final effectiveServerId =
                serverId ?? (appServerId is String ? appServerId : null);
            if (msg['registered'] == true) {
              _markPushRegistered(effectiveServerId);
            } else {
              _markPushUnregistered(effectiveServerId);
            }
            break;
          }
        case 'codex_collaboration_modes':
          {
            final key = serverId ?? _activeServerId;
            if (key != null) {
              final modes =
                  (msg['modes'] as List?)
                      ?.whereType<Map>()
                      .map((m) => Map<String, dynamic>.from(m))
                      .toList() ??
                  const <Map<String, dynamic>>[
                    {'id': 'default', 'name': 'Default'},
                  ];
              _serverCodexCollaborationModes[key] = modes;
              final currentMode = msg['currentMode'] as String?;
              if (currentMode != null && currentMode.isNotEmpty) {
                _codexCollaborationMode = currentMode;
              }
              notifyListeners();
            }
            break;
          }
        case 'codex_collaboration_mode_changed':
          {
            final mode = msg['mode'] as String? ?? 'default';
            _codexCollaborationMode = mode;
            _messages.add(
              ChatMessage(
                id: 'codex_mode_${DateTime.now().microsecondsSinceEpoch}',
                sender: MessageSender.system,
                type: MessageType.taskNotification,
                timestamp: DateTime.now(),
                textContent: 'Codex collaboration mode set to $mode',
                toolName: 'codex_mode',
              ),
            );
            notifyListeners();
            break;
          }
        case 'codex_reset_result':
          {
            final requestId = msg['requestId']?.toString();
            if (requestId != null &&
                _codexResetServers[requestId] == serverId) {
              _pendingCodexResets
                  .remove(requestId)
                  ?.complete(Map<String, dynamic>.from(msg));
              _codexResetServers.remove(requestId);
            }
            break;
          }
        case 'codex_status':
          {
            if (msg['error'] == null && msg['payload'] is Map) {
              _codexStatus = Map<String, dynamic>.from(msg['payload'] as Map);
              _pendingCodexStatus?.complete(_codexStatus);
              _pendingCodexStatus = null;
              notifyListeners();
            } else {
              _pendingCodexStatus?.complete(null);
              _pendingCodexStatus = null;
            }
            break;
          }
        case 'claude_usage':
          {
            // fetchedAt marks a saved reading: no Claude process was
            // running on the server to ask.
            final usage = msg['error'] == null && msg['usage'] is Map
                ? {
                    ...Map<String, dynamic>.from(msg['usage'] as Map),
                    if (msg['fetchedAt'] is String)
                      'fetched_at': msg['fetchedAt'],
                  }
                : null;
            _pendingClaudeUsage?.complete(usage);
            _pendingClaudeUsage = null;
            break;
          }
        case 'gemini_usage':
          {
            final usage = msg['error'] == null && msg['usage'] is Map
                ? {
                    ...Map<String, dynamic>.from(msg['usage'] as Map),
                    if (msg['fetchedAt'] is String)
                      'fetched_at': msg['fetchedAt'],
                  }
                : null;
            _pendingGeminiUsage?.complete(usage);
            _pendingGeminiUsage = null;
            break;
          }
        case 'usage_restore':
          if (msg['usage'] != null) {
            _lastUsage = Map<String, dynamic>.from(msg['usage'] as Map);
            notifyListeners();
          }
          break;
        case 'usage_update':
          // Mid-query usage update from message_start and message_delta events
          _lastUsage ??= <String, dynamic>{};
          _lastUsage!['inputTokens'] = msg['inputTokens'] ?? 0;
          _lastUsage!['outputTokens'] = msg['outputTokens'] ?? 0;
          _lastUsage!['cacheReadTokens'] = msg['cacheReadTokens'] ?? 0;
          _lastUsage!['cacheCreateTokens'] = msg['cacheCreateTokens'] ?? 0;
          if ((msg['contextWindow'] as num?)?.toInt() != null &&
              (msg['contextWindow'] as num).toInt() > 0) {
            _lastUsage!['contextWindow'] = msg['contextWindow'];
          }
          notifyListeners();
          break;
        case 'speak':
          final text = msg['text'] as String? ?? '';
          // A live voice call already speaks; chat TTS would talk over it.
          if (_ttsEnabled && text.isNotEmpty && !codexRealtime.isLive) {
            if (_ttsEngineMode == TtsEngineMode.kokoroServer) {
              // Audio generated by the server arrives separately. Publish a
              // loading state now so the wait is visible to the user.
              _kokoroServerEngine.expectAudio(text);
            } else if (_ttsEngineMode == TtsEngineMode.kokoroDevice) {
              unawaited(_kokoroDeviceEngine.speak(text));
            } else if (_ttsEngineMode == TtsEngineMode.elevenLabs) {
              unawaited(() async {
                try {
                  await _elevenLabsEngine.speak(text);
                } catch (error) {
                  debugPrint('[ElevenLabs] Speak failed: $error');
                }
              }());
            } else {
              unawaited(_systemEngine.speak(text));
            }
          }
          if (text.isNotEmpty) {
            final messageSessionId = msg['sessionId'] as String? ?? '';
            final belongsToActiveSession =
                messageSessionId.isEmpty ||
                _activeSessionId == null ||
                messageSessionId == _activeSessionId;
            if (belongsToActiveSession) {
              final hasVisibleCard = _messages.any(
                (m) =>
                    m.type == MessageType.toolCall &&
                    m.toolName == 'Speak' &&
                    m.toolInput?['text'] == text,
              );
              if (!hasVisibleCard) {
                _messages.add(
                  ChatMessage.toolCall(
                    tool: 'Speak',
                    input: {'text': text},
                    toolUseId: 'speak_${DateTime.now().microsecondsSinceEpoch}',
                  ),
                );
                notifyListeners();
              }
            }
          }
          break;
        case 'tts_audio':
          final audioData = msg['audioData'] as String? ?? '';
          if ((_ttsEnabled ||
                  _kokoroServerEngine.playbackState.value.visible) &&
              audioData.isNotEmpty &&
              !codexRealtime.isLive &&
              _ttsEngineMode == TtsEngineMode.kokoroServer) {
            unawaited(
              _kokoroServerEngine.playAudioData(
                audioData,
                text: msg['text'] as String?,
              ),
            );
          }
          break;
        case 'file':
          _handleFileMessage(msg, serverId);
          break;
        case 'file_data':
        case 'file_start':
        case 'file_chunk':
        case 'file_complete':
        case 'file_error':
          _enqueueDownloadEvent(msg, serverId);
          break;
        case 'session_transfer_job_result':
        case 'session_transfer_estimate_result':
        case 'session_transfer_export_result':
        case 'session_transfer_import_result':
        case 'session_transfer_discard_result':
          final requestId = msg['requestId'] as String? ?? '';
          final completer = _sessionTransferCompleters.remove(requestId);
          if (completer != null && !completer.isCompleted) {
            completer.complete(Map<String, dynamic>.from(msg));
          }
          break;
        case 'todos':
          final rawTodos = msg['todos'] as List?;
          if (rawTodos != null) {
            final newTodos = rawTodos
                .map((t) => Map<String, dynamic>.from(t as Map))
                .toList();
            _reconcileTodoDismissals(newTodos);
            // Skip if identical to current state (prevents spurious cards on reconnect/re-send)
            if (_todosEqual(_todos, newTodos)) break;
            final diff = _computeTodoDiff(_todos, newTodos);
            _todos = newTodos;
            _taskListDismissed = false;
            if (diff.isNotEmpty) {
              _messages.add(
                ChatMessage(
                  id: 'todo_update_${DateTime.now().microsecondsSinceEpoch}',
                  sender: MessageSender.system,
                  type: MessageType.taskNotification,
                  timestamp: DateTime.now(),
                  textContent: diff,
                  toolName: 'todos_updated',
                ),
              );
            }
            notifyListeners();
          }
          break;
        case 'sdk_event_history':
          _restoreSdkEvents(msg['events'] as List? ?? []);
          break;
        case 'cwd_check':
          final result = Map<String, dynamic>.from(msg);
          if (serverId != null && serverId.isNotEmpty) {
            result['serverId'] = serverId;
          }
          _lastCwdCheck = result;
          final requestId = result['requestId'] as String?;
          final responseServerId = result['serverId'] as String?;
          final serverMatches =
              _pendingCwdCheckServerId == null ||
              responseServerId == null ||
              responseServerId == _pendingCwdCheckServerId;
          if (_pendingCwdCheck != null &&
              serverMatches &&
              (_pendingCwdCheckRequestId == null ||
                  requestId == null ||
                  requestId == _pendingCwdCheckRequestId)) {
            _pendingCwdCheck?.complete(result);
            _pendingCwdCheck = null;
            _pendingCwdCheckRequestId = null;
            _pendingCwdCheckServerId = null;
          }
          break;
        case 'directory_listing':
          final requestId = msg['requestId'] as String? ?? '';
          var directoryCompleter = _directoryCompleters.remove(requestId);
          // Compatibility with servers that predate correlated directory
          // requests. Only route an untagged response when it is unambiguous.
          if (directoryCompleter == null &&
              requestId.isEmpty &&
              _directoryCompleters.length == 1) {
            final legacyId = _directoryCompleters.keys.single;
            directoryCompleter = _directoryCompleters.remove(legacyId);
          }
          if (directoryCompleter != null && !directoryCompleter.isCompleted) {
            directoryCompleter.complete(Map<String, dynamic>.from(msg));
          }
          break;
        case 'file_manager_list_result':
          {
            final requestId = msg['requestId'] as String? ?? '';
            final completer = _fileManagerListCompleters.remove(requestId);
            if (completer != null && !completer.isCompleted) {
              if (msg['ok'] == true) {
                completer.complete(FileManagerListing.fromJson(msg));
              } else {
                completer.completeError(
                  Exception(msg['error'] as String? ?? 'Failed to list files'),
                );
              }
            }
            break;
          }
        case 'file_manager_stat_result':
          {
            final requestId = msg['requestId'] as String? ?? '';
            final completer = _fileManagerStatCompleters.remove(requestId);
            if (completer != null && !completer.isCompleted) {
              if (msg['ok'] == true && msg['entry'] is Map) {
                completer.complete(
                  FileManagerEntry.fromJson(
                    Map<String, dynamic>.from(msg['entry'] as Map),
                  ),
                );
              } else {
                completer.completeError(
                  Exception(
                    msg['error'] as String? ?? 'Failed to inspect file',
                  ),
                );
              }
            }
            break;
          }
        case 'file_manager_protected_result':
          {
            final requestId = msg['requestId'] as String? ?? '';
            final completer = _fileManagerProtectedCompleters.remove(requestId);
            if (completer != null && !completer.isCompleted) {
              if (msg['ok'] == true) {
                completer.complete(Map<String, dynamic>.from(msg));
              } else {
                completer.completeError(
                  Exception(
                    msg['error'] as String? ?? 'Failed to update protection',
                  ),
                );
              }
            }
            break;
          }
        case 'file_manager_operation_result':
          {
            final requestId = msg['requestId'] as String? ?? '';
            final completer = _fileManagerOperationCompleters.remove(requestId);
            if (completer != null && !completer.isCompleted) {
              if (msg['ok'] == true) {
                completer.complete(Map<String, dynamic>.from(msg));
              } else {
                completer.completeError(
                  Exception(msg['error'] as String? ?? 'File operation failed'),
                );
              }
            }
            break;
          }
        case 'file_manager_text_result':
          {
            final requestId = msg['requestId'] as String? ?? '';
            final completer = _fileManagerTextCompleters.remove(requestId);
            if (completer != null && !completer.isCompleted) {
              if (msg['ok'] == true) {
                completer.complete(Map<String, dynamic>.from(msg));
              } else {
                completer.completeError(
                  Exception(msg['error'] as String? ?? 'Failed to read text'),
                );
              }
            }
            break;
          }
        case 'backend_config_list_result':
        case 'backend_config_text_result':
        case 'backend_config_write_result':
          {
            final requestId = msg['requestId'] as String? ?? '';
            final completer = _backendConfigCompleters.remove(requestId);
            if (completer == null || completer.isCompleted) break;
            // A write conflict is a result, not a failure; the caller reads it.
            if (msg['ok'] == true || msg['conflict'] == true) {
              completer.complete(Map<String, dynamic>.from(msg));
            } else {
              completer.completeError(
                Exception(msg['error'] as String? ?? 'Config request failed'),
              );
            }
            break;
          }
        case 'device_list_result':
          {
            if (serverId != null) {
              final registry = DeviceRegistry.fromJson(msg, serverId: serverId);
              _deviceRegistries[serverId] = registry;
              _removeRevokedDevicesOn(serverId, registry);
              _mergePendingDevices(serverId, registry.pending);
            }
            _completeDeviceRequest(serverId, type, msg);
            notifyListeners();
            break;
          }
        case 'device_approve_result':
        case 'device_deny_result':
        case 'device_remove_result':
        case 'pairing_reset_result':
        case 'link_room_info_result':
        case 'computer_link_result':
          _completeDeviceRequest(serverId, type, msg);
          break;
        case 'computer_link_list_result':
          {
            if (serverId != null) {
              final links = _storeComputerLinks(serverId, msg);
              unawaited(_refreshComputerLinkTickets(serverId, links));
            }
            _completeDeviceRequest(serverId, type, msg);
            break;
          }
        case 'account_pass_key_result':
          _handleAccountPassKeyResult(msg);
          break;
        case 'device_pending':
          _handleDevicePending(msg, serverId);
          break;
        case 'device_pending_cleared':
          _handleDevicePendingCleared(msg, serverId);
          break;
        case 'device_auth_result':
          break;
        case 'computer_access_request':
          _handleComputerAccessRequest(msg);
          break;
        case 'computer_access_resolved':
          _handleComputerAccessResolved(msg);
          break;
        case 'memory_card':
          _handleMemoryCard(msg);
          break;
        case 'memory_read_result':
        case 'memory_action_result':
          {
            final requestId = msg['requestId'] as String? ?? '';
            final completer = _memoryCompleters.remove(requestId);
            if (completer == null || completer.isCompleted) break;
            if (msg['ok'] == true) {
              completer.complete(Map<String, dynamic>.from(msg));
            } else {
              completer.completeError(
                Exception(msg['error'] as String? ?? 'Memory action failed'),
              );
            }
            break;
          }
        case 'windows_setup_elevation_result':
          _windowsSetupElevations
              .remove(msg['requestId'])
              ?.complete(
                msg['ok'] == true
                    ? null
                    : msg['error'] as String? ?? 'Setup did not start',
              );
          break;
        case 'recent_cwds':
          final cwds = (msg['cwds'] as List?)?.cast<String>() ?? [];
          final key = serverId ?? '';
          _recentCwds[key] = cwds;
          notifyListeners();
          break;
        case 'sdk_session_list':
          final sessions =
              (msg['sessions'] as List?)
                  ?.map((e) => Map<String, dynamic>.from(e as Map))
                  .toList() ??
              <Map<String, dynamic>>[];
          final requestId = msg['requestId'] as String?;
          if (requestId != null && requestId.isNotEmpty) {
            final expectedServer = _sdkSessionRequestServers[requestId];
            if (expectedServer != null &&
                serverId != null &&
                serverId != expectedServer) {
              break;
            }
            _sdkSessionRequestServers.remove(requestId);
            _sdkSessionRequestCwds.remove(requestId);
            final requestedLimit =
                _sdkSessionRequestLimits.remove(requestId) ?? 30;
            final completer = _sdkSessionCompleters.remove(requestId);
            if (completer != null && !completer.isCompleted) {
              completer.complete(
                SdkSessionPage(
                  sessions: sessions,
                  total: msg['total'] as int? ?? sessions.length,
                  hasMore:
                      msg['hasMore'] as bool? ??
                      sessions.length >= requestedLimit,
                ),
              );
            }
            break;
          }

          // Compatibility with servers that predate request IDs. Route by the
          // echoed cwd/server, preferring the newest identical lookup. Identical
          // requests have interchangeable results, and the picker separately
          // ignores callbacks from older UI generations.
          final responseCwd = msg['cwd'] as String?;
          final matchingIds = _sdkSessionRequestServers.entries
              .where(
                (entry) =>
                    (entry.value == null ||
                        serverId == null ||
                        entry.value == serverId) &&
                    (responseCwd == null ||
                        _sdkSessionRequestCwds[entry.key] == responseCwd),
              )
              .map((entry) => entry.key)
              .toList();
          if (matchingIds.isNotEmpty) {
            final legacyId = matchingIds.last;
            _sdkSessionRequestServers.remove(legacyId);
            _sdkSessionRequestCwds.remove(legacyId);
            final requestedLimit =
                _sdkSessionRequestLimits.remove(legacyId) ?? 30;
            final completer = _sdkSessionCompleters.remove(legacyId);
            if (completer != null && !completer.isCompleted) {
              completer.complete(
                SdkSessionPage(
                  sessions: sessions,
                  total: msg['total'] as int? ?? sessions.length,
                  hasMore:
                      msg['hasMore'] as bool? ??
                      sessions.length >= requestedLimit,
                ),
              );
            }
          }
          break;
        case 'version_info':
          if (_pendingVersionCheckServerId != null &&
              serverId != null &&
              serverId != _pendingVersionCheckServerId) {
            break;
          }
          if (serverId != null) {
            _captureServerRuntimeInfo(msg, serverId);
          }
          _pendingVersionCheck?.complete(Map<String, dynamic>.from(msg));
          _pendingVersionCheck = null;
          _pendingVersionCheckServerId = null;
          break;
        case 'update_result':
          _pendingForceUpdate?.complete(Map<String, dynamic>.from(msg));
          _pendingForceUpdate = null;
          break;
        case 'compacting':
          _isCompacting = msg['active'] == true;
          notifyListeners();
          break;
        case 'rate_limit_event':
          _applyRateLimitEvent(msg, serverId);
          notifyListeners();
          break;
        case 'api_retry':
          _apiRetryTimer?.cancel();
          _isRetrying = true;
          notifyListeners();
          final rawDelayMs = (msg['delayMs'] as num?)?.toInt() ?? 0;
          final delayMs = rawDelayMs.clamp(0, 5 * 60 * 1000).toInt();
          _apiRetryTimer = Timer(Duration(milliseconds: delayMs), () {
            _apiRetryTimer = null;
            if (_isRetrying) {
              _isRetrying = false;
              notifyListeners();
            }
          });
          break;
        case 'task_started':
          _handleTaskStarted(msg);
          break;
        case 'bg_task_progress':
          _handleTaskProgress(msg);
          break;
        case 'task_updated':
          _handleTaskUpdated(msg);
          break;
        case 'background_tasks_changed':
          _handleBackgroundTasksChanged(msg);
          break;
        case 'workflow_state':
          _handleWorkflowState(msg);
          break;
        case 'hook_started':
          _activeHookName = msg['hookName'] as String?;
          notifyListeners();
          break;
        case 'hook_progress':
          // Hook is still running — keep indicator active
          break;
        case 'hook_response':
          _activeHookName = null;
          notifyListeners();
          break;
        case 'local_command_output':
          final cmdContent = msg['content'] as String? ?? '';
          if (cmdContent.isNotEmpty) {
            _messages.add(
              ChatMessage(
                id: 'cmd_${DateTime.now().microsecondsSinceEpoch}',
                sender: MessageSender.system,
                type: MessageType.text,
                timestamp: DateTime.now(),
                textContent: cmdContent,
              ),
            );
            notifyListeners();
          }
          break;
        case 'prompt_suggestion':
          final suggestion = msg['suggestion'] as String? ?? '';
          if (suggestion.isNotEmpty) {
            _promptSuggestions = [suggestion];
            notifyListeners();
          }
          break;
        case 'session_lifecycle':
          final lcEvent = msg['event'] as String? ?? '';
          final lcModel = msg['model'] as String?;
          if (lcEvent == 'start' && lcModel != null && lcModel.isNotEmpty) {
            _sessionModel = lcModel;
          }
          // Claude Code reports a start after each compaction; the session
          // continues and the compaction marker already shows it.
          if (lcEvent == 'start' && msg['source'] == 'compact') break;
          // Show as a subtle system notification in chat
          final lcReason = msg['reason'] as String? ?? '';
          String lcText;
          if (lcEvent == 'start') {
            lcText =
                'Session started${lcModel != null && lcModel.isNotEmpty ? ' ($lcModel)' : ''}';
          } else {
            lcText =
                'Session ended${lcReason.isNotEmpty ? ' ($lcReason)' : ''}';
          }
          _messages.add(
            ChatMessage(
              id: 'lifecycle_${DateTime.now().microsecondsSinceEpoch}',
              sender: MessageSender.system,
              type: MessageType.taskNotification,
              timestamp: DateTime.now(),
              textContent: lcText,
              toolName: lcEvent == 'start' ? 'session_start' : 'session_end',
            ),
          );
          notifyListeners();
          break;
        case 'session_settings':
          _handleSessionSettings(msg, serverId: serverId);
          break;
        case 'task_completed_hook':
          // Compatibility with servers that predate durable native-task
          // snapshots. Claude Task hooks describe checklist items, not agents.
          _applyClaudeTaskHook(msg, status: 'completed');
          notifyListeners();
          break;
        case 'session_state_changed':
          final sessionState = msg['state'] as String? ?? 'idle';
          final stateSessionId =
              msg['sessionId'] as String? ?? _activeSessionId;
          final serverActiveStartedAt = _parseServerDateTime(
            msg['activeStartedAt'],
          );
          final runtimeServerId =
              serverId ?? _activeSessionServerId ?? _activeServerId;
          _sessionLiveState.setRunning(
            runtimeServerId,
            stateSessionId,
            sessionState != 'idle',
          );
          _requiresAction = sessionState == 'requires_action';
          // Use SDK state as authoritative source for running status
          if (sessionState == 'running') {
            _markSessionRunning(
              stateSessionId,
              serverId: runtimeServerId,
              startedAt: serverActiveStartedAt,
            );
            _isProcessing = true;
            _processingSetAt = null; // server confirmed
            _startPromptRuntime(
              startedAt: serverActiveStartedAt,
              replace: serverActiveStartedAt != null,
            );
          } else if (sessionState == 'idle') {
            if (!_awaitingPromptStart) {
              _markSessionIdle(stateSessionId, serverId: runtimeServerId);
              _isProcessing = false;
              _processingSetAt = null;
              _stopPromptRuntime();
              _closeLiveStreamsForParent(null);
              settleIdleToolCards(
                _messages,
                activeBackgroundTaskIds: _activeBackgroundTaskIds(),
              );
            }
          }
          // requires_action keeps _isProcessing true (still mid-query)
          notifyListeners();
          break;
        case 'cwd_changed':
          final newCwd = msg['newCwd'] as String? ?? '';
          if (newCwd.isNotEmpty) {
            _activeSessionCwd = newCwd;
            // Update the session in the session list too
            final idx = _sessions.indexWhere((s) => s.id == _activeSessionId);
            if (idx >= 0) {
              final old = _sessions[idx];
              _sessions[idx] = old.copyWith(cwd: newCwd);
            }
            notifyListeners();
          }
          break;
        case 'context_usage':
          final previous = _contextUsage;
          final previousAccount =
              previous != null && previous['sessionId'] == msg['sessionId']
              ? previous['account']
              : null;
          _contextUsage = Map<String, dynamic>.from(msg);
          // Only the dialog's own request carries the account; the updates
          // pushed after each turn keep the last one.
          if (_contextUsage!['account'] == null && previousAccount != null) {
            _contextUsage!['account'] = previousAccount;
          }
          notifyListeners();
          break;
        case 'codex_compact_result':
          _messages.add(
            ChatMessage(
              id: 'codex_compact_${DateTime.now().microsecondsSinceEpoch}',
              sender: MessageSender.system,
              type: MessageType.taskNotification,
              timestamp: DateTime.now(),
              textContent: msg['success'] == true
                  ? 'Codex thread compaction started'
                  : 'Codex compaction failed: ${msg['error'] ?? 'unknown error'}',
              toolName: msg['success'] == true ? 'success' : 'failed',
              toolInput: actionResultNotice,
            ),
          );
          notifyListeners();
          break;
        case 'codex_rollback_result':
          final turns = (msg['numTurns'] as num?)?.toInt() ?? 1;
          _messages.add(
            ChatMessage(
              id: 'codex_rollback_${DateTime.now().microsecondsSinceEpoch}',
              sender: MessageSender.system,
              type: MessageType.taskNotification,
              timestamp: DateTime.now(),
              textContent: msg['success'] == true
                  ? 'Rolled back $turns Codex turn${turns == 1 ? '' : 's'}'
                  : 'Codex rollback failed: ${msg['error'] ?? 'unknown error'}',
              toolName: msg['success'] == true ? 'success' : 'failed',
              toolInput: actionResultNotice,
            ),
          );
          notifyListeners();
          break;
        case 'task_created_hook':
          // Compatibility with older servers. Keep native Claude tasks in the
          // task list rather than fabricating SubAgentCard state.
          _applyClaudeTaskHook(msg, status: 'pending');
          notifyListeners();
          break;
        case 'injection_ack':
          // Server confirmed the injected message was processed by the SDK
          final ackMsgId = msg['messageId'] as String? ?? '';
          if (ackMsgId.isNotEmpty) {
            final idx = _messages.indexWhere(
              (m) => m.id == ackMsgId && m.isPending,
            );
            if (idx >= 0) {
              if (_isPendingInjectedMessage(_messages[idx]) &&
                  _pendingInjectedMessageCount > 0) {
                _pendingInjectedMessageCount--;
              }
              _messages[idx].isPending = false;
              _messages[idx].injectionPriority = null;
              _messages[idx].delivery = MessageDelivery.received;
              notifyListeners();
            }
          } else {
            // No messageId — promote the oldest pending message
            final idx = _messages.indexWhere(_isPendingInjectedMessage);
            if (idx >= 0) {
              if (_pendingInjectedMessageCount > 0) {
                _pendingInjectedMessageCount--;
              }
              _messages[idx].isPending = false;
              _messages[idx].injectionPriority = null;
              notifyListeners();
            }
          }
          break;
        case 'command_receipt':
          final commandId = msg['commandId']?.toString() ?? '';
          final pending = _pendingPromptDispatches[commandId];
          if (pending != null && pending.serverId == serverId) {
            if (msg['status'] == 'accepted' || msg['status'] == 'pending') {
              _markReceived(commandId);
            }
            if (msg['status'] == 'pending') {
              _outgoingHeldByComputer.add(commandId);
              unawaited(_drainOutgoingQueue());
            }
            if (msg['status'] == 'accepted' && pending.error == null) {
              _forgetOutgoing(commandId);
            } else if (msg['status'] == 'pending' &&
                pending.error == null &&
                DateTime.now().difference(pending.createdAt) >
                    const Duration(minutes: 10)) {
              _failOutgoing(
                commandId,
                traceError(
                  'command_unconfirmed',
                  'The computer has this message but never confirmed saving '
                      'it. Check the conversation, then discard it or send it '
                      'again.',
                  serverId: serverId,
                ),
              );
            } else if (msg['status'] == 'uncertain' ||
                msg['status'] == 'conflict') {
              _failOutgoing(
                commandId,
                traceError(
                  'command_${msg['status']}',
                  msg['message']?.toString() ??
                      'Check the conversation before trying again.',
                  serverId: serverId,
                ),
              );
            }
            notifyListeners();
          }
          break;
        case 'prompt_received':
          final receivedMessageId = msg['messageId']?.toString() ?? '';
          if (receivedMessageId.isNotEmpty) {
            if (_pendingPromptDispatches[receivedMessageId]?.serverId ==
                serverId) {
              _forgetOutgoing(receivedMessageId);
            }
            _markReceived(receivedMessageId);
            notifyListeners();
          }
          break;
        case 'prompt_failed':
          final failedMessageId = msg['messageId']?.toString() ?? '';
          final failedSessionId = msg['sessionId']?.toString() ?? '';
          final failureReason =
              msg['message']?.toString() ?? 'The prompt could not be started';
          final failure = traceError(
            'prompt_failed',
            failureReason,
            serverId: serverId,
            sessionId: failedSessionId,
          );
          var visibleMessageIndex = -1;
          if (failedMessageId.isNotEmpty) {
            _failOutgoing(failedMessageId, failure);
            _pendingLocalUserMessageIds.remove(failedMessageId);
            _pendingCacheUserPromptContent.remove(failedMessageId);
            visibleMessageIndex = _messages.indexWhere(
              (message) => message.id == failedMessageId,
            );
            if (visibleMessageIndex >= 0) {
              _messages[visibleMessageIndex].isPending = false;
            }
          }
          final belongsToVisibleSession =
              visibleMessageIndex >= 0 ||
              (failedSessionId.isNotEmpty &&
                  failedSessionId == _activeSessionId);
          if (belongsToVisibleSession) {
            _isProcessing = false;
            _processingSetAt = null;
            _stopPromptRuntime();
            // The session already showed a card naming the cause.
            if (msg['errorShown'] != true) {
              _messages.add(ChatMessage.error(failureReason, trace: failure));
            }
            notifyListeners();
          }
          break;
        case 'injection_failed':
          final failedMsgId = msg['messageId'] as String? ?? '';
          final reason = msg['message'] as String? ?? 'Message was not sent';
          final failure = traceError(
            'injection_failed',
            'Message was not sent: $reason',
            serverId: serverId,
          );
          var removed = false;
          if (failedMsgId.isNotEmpty) {
            _failOutgoing(failedMsgId, failure);
            final idx = _messages.indexWhere(
              (m) => m.id == failedMsgId && m.isPending,
            );
            if (idx >= 0) {
              if (_isPendingInjectedMessage(_messages[idx]) &&
                  _pendingInjectedMessageCount > 0) {
                _pendingInjectedMessageCount--;
              }
              _pendingLocalUserMessageIds.remove(failedMsgId);
              _pendingCacheUserPromptContent.remove(failedMsgId);
              _messages.removeAt(idx);
              removed = true;
            }
          }
          if (!removed) {
            final idx = _messages.indexWhere(_isPendingInjectedMessage);
            if (idx >= 0) {
              if (_pendingInjectedMessageCount > 0) {
                _pendingInjectedMessageCount--;
              }
              final messageId = _messages[idx].id;
              _pendingLocalUserMessageIds.remove(messageId);
              _pendingCacheUserPromptContent.remove(messageId);
              _messages.removeAt(idx);
            }
          }
          _messages.add(ChatMessage.error(failure.message, trace: failure));
          notifyListeners();
          break;
        case 'supported_commands':
          _supportedCommands = msg['commands'] as List<dynamic>?;
          notifyListeners();
          break;
        case 'supported_agents':
          _supportedAgents = msg['agents'] as List<dynamic>?;
          notifyListeners();
          break;
        case 'skills_list':
          if (serverId != null) {
            _skillsByServer[serverId] = (msg['skills'] as List? ?? [])
                .map((skill) => Map<String, dynamic>.from(skill as Map))
                .toList();
            _codexSlashCommandsByServer[serverId] =
                (msg['codexSlashCommands'] as List? ?? [])
                    .map((command) => Map<String, dynamic>.from(command as Map))
                    .toList();
            notifyListeners();
          }
          break;
        case 'codex_command_result':
          final command = msg['command'] as String? ?? 'command';
          final summary = msg['summary'] as String? ?? '';
          final status = msg['status'] as String? ?? 'completed';
          final payload = msg['payload'] is Map
              ? Map<String, dynamic>.from(msg['payload'] as Map)
              : <String, dynamic>{};
          _messages.add(
            ChatMessage.codexCommand(
              command: command,
              summary: summary,
              status: status,
              payload: payload,
            ),
          );
          notifyListeners();
          break;
        case 'codex_goal_state':
          _handleCodexGoalState(msg, serverId);
          break;
        case 'codex_realtime_event':
        case 'codex_realtime_voices':
          codexRealtime.handleServerMessage(msg);
          break;
        case 'session_memory_state':
          _handleSessionMemoryState(msg, serverId);
          break;
        case 'session_memory_error':
          _handleSessionMemoryError(msg, serverId);
          break;
        case 'model_changed':
          final content = msg['content'] as String? ?? '';
          if (content.isNotEmpty) {
            _messages.add(
              _modelChangeMessage(content, notice: msg['notice'] as String?),
            );
            notifyListeners();
          }
          break;
        case 'permission_mode_changed':
          final mode = msg['permissionMode'] as String?;
          if (mode != null && mode.isNotEmpty && mode != _permissionMode) {
            _permissionMode = mode;
            _messages.add(_permissionModeMessage(mode));
          } else {
            _permissionMode = mode;
          }
          notifyListeners();
          break;
        case 'status':
          final serverSaysCompacting = msg['compacting'] == true;
          final serverActiveStartedAt = _parseServerDateTime(
            msg['activeStartedAt'],
          );
          final awaitingAbort = _hasPendingHardStop(
            _activeSessionId,
            serverId: serverId,
          );
          final statusSaysRunning =
              msg['running'] == true || serverSaysCompacting || awaitingAbort;
          if (!statusSaysRunning && _awaitingPromptStart) {
            // This status belongs to the resume snapshot that preceded the
            // newly submitted prompt. Keep the optimistic run alive until the
            // server explicitly starts or rejects that prompt.
          } else {
            _isProcessing = statusSaysRunning;
          }
          if (!_isProcessing && !_awaitingPromptStart) {
            _markSessionIdle(_activeSessionId, serverId: _activeServerId);
            _isCompacting = false;
            _stopPromptRuntime();
            _closeLiveStreamsForParent(null);
            settleIdleToolCards(
              _messages,
              activeBackgroundTaskIds: _activeBackgroundTaskIds(),
            );
          } else if (statusSaysRunning) {
            _markSessionRunning(
              _activeSessionId,
              serverId: _activeServerId,
              startedAt: serverActiveStartedAt,
              compacting: serverSaysCompacting,
            );
            // Restore compacting state on resume. Compacting is active work even
            // if the agent turn itself is between running status updates.
            _isCompacting = serverSaysCompacting;
            _processingSetAt = null; // server confirmed
            _startPromptRuntime(
              startedAt: serverActiveStartedAt,
              replace: serverActiveStartedAt != null,
            );
          }
          // Restore permission mode (e.g., plan mode) on session resume
          final resumePermMode = msg['permissionMode'] as String?;
          if (resumePermMode != null) {
            _permissionMode = resumePermMode;
          }
          // Restore spinner on the active tool call after session resume
          if (_isProcessing) {
            final activeToolUseId = msg['activeToolUseId'] as String?;
            if (activeToolUseId != null) {
              final idx = _messages.lastIndexWhere(
                (m) =>
                    m.type == MessageType.toolCall &&
                    m.toolUseId == activeToolUseId,
              );
              if (idx >= 0) {
                _messages[idx].toolStreaming = true;
              }
            }
          }
          // Detect server restart
          final startedAt = msg['serverStartedAt'] as String?;
          if (startedAt != null &&
              _lastServerStartedAt != null &&
              startedAt != _lastServerStartedAt) {
            final pid = msg['serverPid'] ?? '';
            _messages.add(
              ChatMessage(
                id: 'restart_${DateTime.now().microsecondsSinceEpoch}',
                sender: MessageSender.system,
                type: MessageType.taskNotification,
                timestamp: DateTime.now(),
                textContent: 'SocketAgent restarted (PID $pid)',
                toolName: 'restarted',
              ),
            );
          }
          if (startedAt != null) {
            _lastServerStartedAt = startedAt;
            SharedPreferences.getInstance().then(
              (p) => p.setString('server_started_at', startedAt),
            );
          }
          notifyListeners();
          break;
        case 'status_sync':
          // Capture per-server plugin list from ALL servers (needed for server settings)
          if (serverId != null) {
            // Computers too old for calls leave the field out.
            if (msg.containsKey('agentCall')) {
              _handleAgentCallStatus(msg['agentCall'], serverId);
            }
            final rawBrowserSessions = msg['browserSessions'];
            if (rawBrowserSessions is List) {
              _replaceActiveBrowserSessions(serverId, rawBrowserSessions);
            }
            final rateLimits = msg['rateLimits'];
            if (rateLimits is List) {
              _rateLimitStore.replaceServerSnapshot(
                serverId: serverId,
                events: rateLimits
                    .whereType<Map>()
                    .map((entry) => Map<String, dynamic>.from(entry))
                    .toList(),
                now: DateTime.now().toUtc(),
              );
              _scheduleRateLimitExpiry();
            }
            final pluginsList = msg['plugins'] as List?;
            if (pluginsList != null) {
              _serverPlugins[serverId] = pluginsList
                  .map((e) => e.toString())
                  .toList();
            }
            _captureServerRuntimeInfo(msg, serverId);
            final taskRevision = msg['scheduledTaskRevision']?.toString();
            if (scheduledTaskRevisionNeedsRefresh(
              _scheduledTaskLoadedRevisions[serverId],
              taskRevision,
            )) {
              _requestScheduledTasksFromServer(serverId);
            }
          }
          final runningSessions = (msg['runningSessions'] as List?)
              ?.map((e) => e.toString())
              .toSet();
          final compactingSessions = (msg['compactingSessions'] as List?)
              ?.map((e) => e.toString())
              .toSet();
          final notificationSuppressedSessions =
              (msg['notificationSuppressedSessions'] as List?)
                  ?.map((e) => e.toString())
                  .toSet();
          final waitingSessions = (msg['waitingSessions'] as List?)
              ?.map((e) => e.toString())
              .toSet();
          if (serverId != null) {
            _waitingSessionKeys.removeWhere(
              (key) => key.startsWith('$serverId\u0001'),
            );
            for (final sessionId in waitingSessions ?? const <String>{}) {
              _waitingSessionKeys.add('$serverId\u0001$sessionId');
            }
          }
          if (serverId != null && runningSessions != null) {
            _sessionLiveState.replaceServer(serverId, runningSessions);
            final rawStartedAt = msg['sessionActiveStartedAt'];
            final startedAtBySession = <String, DateTime?>{};
            if (rawStartedAt is Map) {
              for (final entry in rawStartedAt.entries) {
                startedAtBySession[entry.key.toString()] = _parseServerDateTime(
                  entry.value,
                );
              }
            }
            final rawSessionTitles = msg['sessionTitles'];
            final titlesBySession = <String, String>{};
            if (rawSessionTitles is Map) {
              for (final entry in rawSessionTitles.entries) {
                final title = entry.value?.toString().trim() ?? '';
                if (title.isNotEmpty) {
                  titlesBySession[entry.key.toString()] = title;
                }
              }
            }
            _replaceRunningSessionsForServer(
              serverId,
              runningSessions,
              startedAtBySession,
              titlesBySessionId: titlesBySession,
              compactingSessionIds: compactingSessions ?? const <String>{},
              suppressOngoingSessionIds:
                  notificationSuppressedSessions ?? const <String>{},
            );
          }
          for (final window in _windowStates.values) {
            if (window.serverId == serverId) {
              _inState(window, () => _applyStatusSyncToChat(msg));
            }
          }
          // Only process remaining status_sync fields from the active server
          if (serverId != null && serverId != _activeServerId) break;
          _applyStatusSyncToChat(msg);
          notifyListeners();
          break;
        case 'error':
          if (_isLoadingHistory) {
            _isLoadingHistory = false;
            _initialHistoryTimeout?.cancel();
            _initialHistoryTimeout = null;
          }
          final errorSessionId = msg['sessionId']?.toString() ?? '';
          final errorMessage = _errorRow(
            'server_error',
            msg['message']?.toString() ?? 'Unknown error',
            serverId: serverId,
            sessionId: msg['sessionId']?.toString(),
            retrySessionId:
                msg['retryable'] == true && errorSessionId.isNotEmpty
                ? errorSessionId
                : null,
          );
          applyTranscriptPosition(errorMessage, msg);
          _messages.add(errorMessage);
          _forwardScheduledTaskError(
            msg['message']?.toString() ?? 'Unknown error',
            serverId,
          );
          // Unscoped errors are frequently produced by file, settings, auth,
          // or history operations. They are not evidence that the visible
          // agent run stopped. Prompt failures have their own correlated event.
          if (errorSessionId.isNotEmpty &&
              errorSessionId == _activeSessionId &&
              !_awaitingPromptStart) {
            _markSessionIdle(
              _activeSessionId,
              serverId: serverId ?? _activeSessionServerId,
            );
            _isProcessing = false;
            _stopPromptRuntime();
            settleIdleToolCards(_messages);
          }
          notifyListeners();
          break;
        case 'claude_auth':
          // Expire all previous auth cards — only the latest is valid
          for (final m in _messages) {
            if (m.type == MessageType.claudeAuth && !m.answered) {
              m.expired = true;
            }
          }
          _messages.add(
            ChatMessage(
              id: 'claude_auth_${DateTime.now().microsecondsSinceEpoch}',
              sender: MessageSender.system,
              type: MessageType.claudeAuth,
              timestamp: DateTime.now(),
              textContent: msg['url'] as String? ?? '',
              authRequestId: serverId,
            ),
          );
          _isProcessing = false;
          _stopPromptRuntime();
          notifyListeners();
          break;
        case 'claude_auth_result':
          final success = msg['success'] == true;
          _messages.add(
            ChatMessage(
              id: 'claude_auth_result_${DateTime.now().microsecondsSinceEpoch}',
              sender: MessageSender.system,
              type: MessageType.taskNotification,
              timestamp: DateTime.now(),
              textContent: success
                  ? 'Authentication successful. You can send your message again.'
                  : 'Authentication failed.',
              toolName: success ? 'success' : 'failed',
              toolInput: actionResultNotice,
            ),
          );
          notifyListeners();
          break;
        case 'archive_list':
          final serverConfig = serverId != null
              ? _serverConfigs.where((c) => c.id == serverId).firstOrNull
              : null;
          final archives = (msg['archives'] as List? ?? [])
              .map(
                (a) =>
                    ArchiveEntry.fromJson(
                      Map<String, dynamic>.from(a as Map),
                    ).withServer(
                      serverId: serverId ?? '',
                      serverName: serverConfig?.name ?? '',
                      serverColor: serverConfig?.colorValue,
                    ),
              )
              .toList();
          if (serverId != null) {
            _perServerArchives[serverId] = archives;
            _archives = _perServerArchives.values
                .expand((items) => items)
                .toList();
          } else {
            _archives = archives;
          }
          _archivesCompleter?.complete(_archives);
          _archivesCompleter = null;
          notifyListeners();
          break;
        case 'archive_history':
          final sid = msg['sid'] as String? ?? '';
          final ts = msg['ts'] as String? ?? '';
          final messages = (msg['messages'] as List? ?? []).cast<dynamic>();
          _archiveHistoryCompleters
              .remove('${serverId ?? ''}_${sid}_$ts')
              ?.complete(messages);
          _archiveHistoryCompleters.remove('${sid}_$ts')?.complete(messages);
          break;
        case 'session_archived':
          final archivedId = msg['sessionId'] as String? ?? '';
          if (archivedId.isNotEmpty) {
            _dropPendingArchivedSession(serverId, archivedId);
            notifyListeners();
          }
          break;
        case 'session_archive_failed':
          final failedId = msg['sessionId'] as String? ?? '';
          if (failedId.isNotEmpty) {
            _restorePendingArchivedSession(serverId, failedId);
          }
          _messages.add(
            _errorRow(
              'session_archive_failed',
              'Archive failed: ${msg['error'] ?? 'unknown error'}',
              serverId: serverId,
              sessionId: failedId,
            ),
          );
          notifyListeners();
          break;
        case 'archive_restored':
          final restoredId =
              (msg['session'] as Map?)?['id'] as String? ??
              msg['sid'] as String? ??
              '';
          if (restoredId.isNotEmpty) {
            _clearArchiveMarkers(serverId, restoredId);
          }
          _archiveFeedback.add(
            'Restored "${(msg['session'] as Map?)?['title'] ?? 'session'}"',
          );
          requestSessionList();
          fetchArchives();
          break;
        case 'archive_restore_failed':
          _archiveFeedback.add(
            'Restore failed: ${msg['reason'] ?? 'unknown error'}',
          );
          fetchArchives();
          break;
        case 'archive_deleted':
          _archiveFeedback.add('Archive deleted');
          break;
        case 'context_cleared':
          final clearedId = msg['sessionId'] as String?;
          if (clearedId != null && clearedId.isNotEmpty) {
            _locallyClearedSessions.add(clearedId);
          }
          if (clearedId == _activeSessionId) {
            _messages.clear();
            _pendingInjectedMessageCount = 0;
            _pendingLocalUserMessageIds.clear();
            _pendingCacheUserPromptContent.clear();
            _todos.clear();
            _dismissedTodoKeys.clear();
            _taskListDismissed = false;
            _dismissedTasksLoadGeneration++;
            _persistDismissedTasks();
            _clearLiveMessageStreams();
            _lastUsage = null;
          }
          // Refresh session list to show updated preview
          requestSessionList();
          notifyListeners();
          break;
        case 'backend_switched':
          final switchedId = msg['sessionId'] as String?;
          final backend = normalizeHarnessBackend(msg['backend']?.toString());
          if (switchedId == null || backend == null) break;
          // The session list arrives after this, and reopening reads the
          // chat's harness from its row.
          _sessions = [
            for (final session in _sessions)
              session.id == switchedId &&
                      (serverId == null || session.serverId == serverId)
                  ? session.copyWith(backend: backend)
                  : session,
          ];
          if (switchedId == _activeSessionId) {
            // Models, settings and the permission mode all belong to the
            // harness, so load the chat again.
            resumeSession(switchedId, serverId: serverId);
          } else {
            notifyListeners();
          }
          break;
        case 'backend_switch_failed':
          _messages.add(
            _errorRow(
              'backend_switch',
              msg['message']?.toString() ?? 'Could not switch the agent',
              serverId: serverId,
              sessionId: msg['sessionId']?.toString(),
            ),
          );
          notifyListeners();
          break;
        case 'reminder':
          _handleReminder(msg, serverId);
          break;
        case 'model_catalog':
          final backend = msg['backend'];
          if (serverId != null && backend is String) {
            _modelCatalogs['$serverId|$backend'] = parseModelCatalog(
              msg['models'],
            );
            notifyListeners();
          }
          break;
        case 'scheduled_task_list':
          if (serverId != null) {
            _scheduledTaskRefreshRetries.remove(serverId)?.cancel();
            final revision = msg['revision']?.toString();
            if (revision != null && revision.isNotEmpty) {
              _scheduledTaskLoadedRevisions[serverId] = revision;
            }
          }
          final tasks = (msg['tasks'] as List? ?? [])
              .map(
                (t) =>
                    Map<String, dynamic>.from(t as Map)
                      ..['_serverId'] = serverId ?? '',
              )
              .toList();
          if (serverId != null) {
            _perServerScheduledTasks[serverId] = tasks;
            _rebuildScheduledTaskList();
            _saveScheduledTaskCacheSoon();
          } else {
            _scheduledTasks = tasks;
          }
          notifyListeners();
          break;
        case 'scheduled_task_save_result':
          final requestId = msg['requestId'];
          if (requestId is! String) break;
          final taskId = msg['taskId'] is String
              ? msg['taskId'] as String
              : null;
          final error = msg['error'] is String ? msg['error'] as String : null;
          // A refused edit leaves the optimistic local copy wrong; reload.
          if (error != null && taskId != null && serverId != null) {
            _connMgr.sendToServer(serverId, {'type': 'list_scheduled_tasks'});
          }
          _scheduledTaskSaveResults.add((
            serverId: serverId,
            requestId: requestId,
            taskId: taskId,
            error: error,
          ));
          break;
        case 'scheduled_task_runs':
          final taskId = msg['taskId'];
          final runs = msg['runs'];
          if (serverId == null || taskId is! String || runs is! List) break;
          _scheduledTaskRuns['$serverId|$taskId'] = [
            for (final run in runs)
              if (run is Map) Map<String, dynamic>.from(run),
          ];
          notifyListeners();
          break;
        case 'scheduled_task_update':
          final task = Map<String, dynamic>.from(msg['task'] as Map)
            ..['_serverId'] = serverId ?? '';
          if (serverId != null) {
            final serverTasks = _perServerScheduledTasks.putIfAbsent(
              serverId,
              () => [],
            );
            final idx = serverTasks.indexWhere((t) => t['id'] == task['id']);
            if (idx >= 0) {
              serverTasks[idx] = task;
            } else {
              serverTasks.add(task);
            }
            _rebuildScheduledTaskList();
            _saveScheduledTaskCacheSoon();
          } else {
            final idx = _scheduledTasks.indexWhere(
              (t) => t['id'] == task['id'],
            );
            if (idx >= 0) {
              _scheduledTasks[idx] = task;
            } else {
              _scheduledTasks.add(task);
            }
          }
          notifyListeners();
          break;
        case 'scheduled_task_notification':
          final sid = msg['sessionId'] as String? ?? '';
          if (msg['sessionCompletion'] == true && sid.isNotEmpty) {
            _markSessionIdle(sid, serverId: serverId);
          }
          if (msg['kind'] == 'tool_notification' && isForActiveSession) {
            final eventId =
                msg['eventId']?.toString() ??
                'notify_${DateTime.now().microsecondsSinceEpoch}';
            if (!_messages.any((message) => message.id == eventId)) {
              final title = msg['title']?.toString().trim() ?? '';
              final body = msg['body']?.toString().trim() ?? '';
              final receipt = ChatMessage(
                id: eventId,
                sender: MessageSender.system,
                type: MessageType.taskNotification,
                timestamp: DateTime.now(),
                textContent: body.isEmpty ? title : '$title\n$body',
                toolName: 'manual',
                toolInput: {'title': title, 'body': body},
              );
              receipt.entryId = eventId;
              _messages.add(receipt);
              notifyListeners();
            }
          }
          break;
        case 'upload_chunk_ack':
          {
            final uploadId = msg['uploadId'] as String?;
            final receivedChunks =
                (msg['receivedChunks'] as num?)?.toInt() ?? 0;
            if (uploadId != null) {
              _uploadAckGates[uploadId]?.noteAck(receivedChunks);
            }
            break;
          }
        case 'upload_complete':
          final uploadId = msg['uploadId'] as String?;
          final serverPath = msg['serverPath'] as String?;
          final outgoingUpload = _outgoingUploadCompleters[uploadId];
          if (serverPath != null &&
              outgoingUpload != null &&
              !outgoingUpload.isCompleted) {
            outgoingUpload.complete(serverPath);
          }
          if (uploadId == _pendingUploadId && serverPath != null) {
            if (_uploadCompleter?.isCompleted == false) {
              _uploadCompleter!.complete(serverPath);
            }
            _uploadCompleter = null;
          }
          if (uploadId != null) {
            _uploadStates.remove(uploadId)?.dispose();
            _uploadAckGates.remove(uploadId)?.dispose();
          }
          break;
        case 'upload_progress':
          {
            final uploadId = msg['uploadId'] as String?;
            final received = (msg['bytesReceived'] as num?)?.toInt() ?? 0;
            final total = (msg['totalBytes'] as num?)?.toInt() ?? 0;
            final receivedChunks =
                (msg['receivedChunks'] as num?)?.toInt() ?? 0;
            if (uploadId == null || total <= 0) break;
            final state = _uploadStates[uploadId];
            if (state != null) {
              debugPrint(
                '[Upload] ack: chunks=$receivedChunks bytes=$received/$total',
              );
              state.target.uploadProgress =
                  state.progressBase +
                  (received / total).clamp(0.0, 1.0) * state.progressSpan;
              state.noteAck(receivedChunks);
              _uploadAckGates[uploadId]?.noteAck(receivedChunks);
              notifyListeners();
            }
            break;
          }
        case 'compact_boundary':
          _closeLiveStreamsForParent(null);
          final trigger = msg['trigger'] as String? ?? 'auto';
          final preTokens = (msg['preTokens'] as num?)?.toInt() ?? 0;
          // The history row's position lets a reload replace this marker
          // instead of showing it twice.
          final boundary = ChatMessage.compactBoundary(
            trigger: trigger,
            preTokens: preTokens,
          );
          applyTranscriptPosition(boundary, msg);
          _messages.add(boundary);
          notifyListeners();
          break;
        case 'bash_backgrounded':
          _handleBashBackgrounded(msg);
          break;
        case 'task_notification':
          _handleTaskNotification(msg);
          break;
        case 'session_forked':
          // The fork already has its own ID and a copy of the history, so
          // open it the same way as tapping it in the session list.
          final newId = msg['newSessionId'] as String?;
          if (newId != null && newId.isNotEmpty) {
            resumeSession(newId, serverId: serverId);
            requestSessionList();
          }
          break;
        case 'outlook_auth':
          _handleOutlookAuth(msg, serverId);
          break;
        case 'ibs_auth':
          _handleIBSAuth(msg, serverId);
          break;
        case 'ibs_auth_result':
          _handleIBSAuthResult(msg);
          break;
        case 'outlook_auth_result':
          _handleOutlookAuthResult(msg);
          break;
        case 'private_integration_auth_result':
          _handlePrivateIntegrationAuthStartResult(msg);
          break;
        case 'browser_session_open':
          _handleBrowserSessionOpen(msg);
          break;
        case 'browser_session_state':
          _handleBrowserSessionState(msg, serverId);
          break;
        case 'browser_profiles':
          final profiles = [
            for (final value in msg['profiles'] as List? ?? const [])
              ?BrowserProfile.fromPayload(value),
          ];
          final error = msg['error'];
          for (final request in _browserProfileRequests) {
            if (request.isCompleted) continue;
            if (error is String && error.isNotEmpty) {
              request.completeError(StateError(error));
            } else {
              request.complete(profiles);
            }
          }
          _browserProfileRequests.clear();
          break;
        case 'browser_frame':
        case 'browser_clipboard':
        case 'browser_focus':
        case 'browser_prompt':
        case 'browser_prompt_closed':
        case 'browser_tabs':
        case 'browser_session_error':
        case 'browser_runtime_install_progress':
          if (msg['type'] == 'browser_session_error') {
            _takeBrowserRequest(serverId, msg)?.completeError(
              StateError(
                msg['message'] as String? ?? 'The browser did not open.',
              ),
            );
          }
          _browserFrameController.add({...msg, '_serverId': serverId});
          break;
        case 'tool_summary':
          _handleToolSummary(msg);
          break;
        case 'session_init':
          _handleSessionInit(msg);
          break;
        case 'supported_models':
          _handleSupportedModels(msg);
          break;
        case 'mcp_status':
          _handleMcpStatus(msg);
          break;
        case 'mcp_login_started':
          _handleMcpLoginStarted(msg);
          break;
        case 'mcp_login_result':
          _handleMcpLoginResult(msg);
          break;
        case 'elicitation_url':
          _handleElicitationUrl(msg);
          break;
        case 'monitor_started':
          _handleMonitorStarted(msg);
          break;
        case 'monitor_output':
          _handleMonitorOutput(msg);
          break;
        case 'files_persisted':
          // Log but don't surface to user — file persistence is server-internal
          break;
        case 'auth_status':
          _handleAuthStatus(msg);
          break;
        case 'rewind_result':
          _handleRewindResult(msg);
          break;
        case 'rewind_conversation_result':
          _handleRewindConversationResult(msg, serverId: serverId);
          break;
        case 'branch_result':
          _handleBranchResult(msg);
          break;
        case 'user_message_uuid':
          _handleUserMessageUuid(msg);
          break;
        case 'question_answered':
          final answeredQId = msg['questionId'] as String? ?? '';
          if (answeredQId.isNotEmpty) {
            final answers = (msg['answers'] as Map?)?.map(
              (key, value) => MapEntry(key.toString(), value.toString()),
            );
            final idx = _messages.indexWhere(
              (m) =>
                  m.questionId == answeredQId &&
                  (m.type == MessageType.question ||
                      m.type == MessageType.elicitationUrl),
            );
            if (idx >= 0) {
              _messages[idx].answered = true;
              if (answers != null) {
                _messages[idx].answers = answers;
              }
              notifyListeners();
            }
          }
          break;
      }
    } catch (error, stackTrace) {
      final activeServer = serverId ?? _activeServerId;
      final errorText = error.toString();
      debugPrint(
        '[SessionEvent] Failed to apply $type delivery=$deliveryId: '
        '$errorText\n$stackTrace',
      );
      if (activeServer != null && activeServer.isNotEmpty) {
        _connMgr.sendToServer(activeServer, {
          'type': 'client_event_error',
          'sessionId': deliverySessionId ?? messageSessionId ?? '',
          'eventType': type,
          'deliveryId': deliveryId ?? '',
          'toolUseId': msg['toolUseId']?.toString() ?? '',
          'message': errorText,
        });
      }

      // A malformed or unexpectedly typed optional field must never erase the
      // whole tool event. Render the stable core fields so the result can still
      // reconcile into a visible, resumable card.
      if (type == 'tool_call') {
        final fallbackToolUseId = msg['toolUseId']?.toString() ?? '';
        final existing = fallbackToolUseId.isEmpty
            ? -1
            : _messages.lastIndexWhere(
                (message) =>
                    message.type == MessageType.toolCall &&
                    message.toolUseId == fallbackToolUseId,
              );
        if (existing < 0) {
          final rawInput = msg['input'];
          final fallbackInput = rawInput is Map
              ? Map<String, dynamic>.fromEntries(
                  rawInput.entries.map(
                    (entry) => MapEntry(entry.key.toString(), entry.value),
                  ),
                )
              : <String, dynamic>{};
          final fallback = ChatMessage.toolCall(
            tool: normalizeSocketAgentToolName(
              msg['tool']?.toString() ?? 'Tool',
            ),
            input: fallbackInput,
            toolUseId: fallbackToolUseId,
          );
          fallback.toolStreaming = true;
          fallback.parentToolUseId = msg['parentToolUseId']?.toString();
          applyTranscriptPosition(fallback, msg);
          _messages.add(fallback);
          notifyListeners();
        }
      }
    }

    // Nearly every event leaves the transcript in order, so check before
    // sorting it.
    if (!isInTranscriptOrder(_messages)) {
      _messages = orderByTranscriptPosition(_messages);
      notifyListeners();
    }

    // Card-defining session events are retained and retried by the server
    // until the live reducer confirms it actually applied them. A WebSocket
    // frame reaching the phone is not enough: session/provider transitions
    // can otherwise discard a tool card while ordinary text keeps streaming.
    if (acknowledgesDelivery) {
      _rememberAppliedSessionDelivery(deliveryId);
      if (deliveryEventKey != null) {
        _rememberAppliedSessionEventKey(deliveryEventKey);
      }
      _ackSessionDelivery(deliverySessionId, deliveryId, serverId);
    }
  }

  void _cacheDurableLiveEvent(
    Map<String, dynamic> msg,
    String? sourceServerId,
  ) {
    final sessionId = msg['sessionId']?.toString() ?? '';
    final serverId =
        sourceServerId ?? _activeSessionServerId ?? _activeServerId;
    if (sessionId.isEmpty || serverId == null || serverId.isEmpty) return;

    String? userContent;
    if (msg['type'] == 'user_message_uuid') {
      final clientMessageId = msg['clientMessageId']?.toString() ?? '';
      final uuid = msg['uuid']?.toString() ?? '';
      var localMessage = clientMessageId.isNotEmpty
          ? _messages
                .where((message) => message.id == clientMessageId)
                .firstOrNull
          : null;
      localMessage ??= _messages.reversed
          .where(
            (message) =>
                message.sender == MessageSender.user &&
                (message.type == MessageType.text ||
                    message.type == MessageType.skillInvocation) &&
                (uuid.isEmpty || message.uuid == null || message.uuid == uuid),
          )
          .firstOrNull;
      final cacheMessageId =
          clientMessageId.isNotEmpty &&
              _pendingCacheUserPromptContent.containsKey(clientMessageId)
          ? clientMessageId
          : localMessage?.id;
      // A prompt sent from another client has no local bubble to read, but the
      // event carries the stored text, which is what history holds anyway.
      userContent =
          (cacheMessageId == null
              ? null
              : _pendingCacheUserPromptContent.remove(cacheMessageId)) ??
          msg['content']?.toString() ??
          localMessage?.textContent;
    }
    final entry = transcriptCacheEntryFromServerEvent(
      msg,
      userContent: userContent,
    );
    if (entry != null) {
      unawaited(_transcriptCache.mergeLiveEntry(serverId, sessionId, entry));
    }
  }

  /// The server persists these transcript events before the user can open the
  /// session again. When an event belongs to another visible chat/server, the
  /// live reducer intentionally defers it to history; acknowledge that choice
  /// and remember the identity so queued relay copies cannot later masquerade
  /// as fresh live cards.
  void _ackDeferredSessionDelivery(Map<String, dynamic> msg, String? serverId) {
    final type = msg['type'] as String? ?? '';
    final deliveryId = msg['deliveryId'] as String? ?? '';
    final sessionId = msg['sessionId'] as String? ?? '';
    final tracked =
        deliveryId.isNotEmpty &&
        sessionId.isNotEmpty &&
        (type == 'tool_call' ||
            type == 'tool_result' ||
            type == 'user_message_uuid' ||
            type == 'file' ||
            type == 'html_plan' ||
            type == 'browser_session_open' ||
            type == 'text' ||
            type == 'thinking');
    if (!tracked) return;

    _rememberAppliedSessionDelivery(deliveryId);
    final eventKey = acknowledgedSessionEventKey(msg);
    if (eventKey != null) _rememberAppliedSessionEventKey(eventKey);
    _ackSessionDelivery(sessionId, deliveryId, serverId);
  }

  void _rememberAppliedSessionDelivery(String deliveryId) {
    if (!_appliedSessionDeliveryIds.add(deliveryId)) return;
    _appliedSessionDeliveryOrder.add(deliveryId);
    while (_appliedSessionDeliveryOrder.length > 2000) {
      final oldest = _appliedSessionDeliveryOrder.removeAt(0);
      _appliedSessionDeliveryIds.remove(oldest);
    }
  }

  void _rememberAppliedSessionEventKey(String eventKey) {
    if (!_appliedSessionEventKeys.add(eventKey)) return;
    _appliedSessionEventKeyOrder.add(eventKey);
    while (_appliedSessionEventKeyOrder.length > 2000) {
      final oldest = _appliedSessionEventKeyOrder.removeAt(0);
      _appliedSessionEventKeys.remove(oldest);
    }
  }

  void _ackSessionDelivery(
    String sessionId,
    String deliveryId,
    String? serverId,
  ) {
    final ack = {
      'type': 'session_event_ack',
      'sessionId': sessionId,
      'deliveryId': deliveryId,
    };
    if (serverId != null && serverId.isNotEmpty) {
      _connMgr.sendToServer(serverId, ack);
    } else {
      _send(ack);
    }
  }

  void _rememberAuthRequestRoute(
    String authRequestId,
    Map<String, dynamic> msg,
    String? serverId,
  ) {
    if (serverId != null && serverId.isNotEmpty) {
      _authRequestServers[authRequestId] = serverId;
    }
    final sessionId = msg['sessionId'] as String?;
    if (sessionId != null && sessionId.isNotEmpty) {
      _authRequestSessions[authRequestId] = sessionId;
    }
  }

  void _clearAuthRequestRoute(String authRequestId) {
    _authRequestServers.remove(authRequestId);
    _authRequestSessions.remove(authRequestId);
  }

  void _sendAuthAnswer(String authRequestId, Map<String, String> answers) {
    final serverId = _authRequestServers[authRequestId];
    final sessionId = _authRequestSessions[authRequestId];
    final msg = <String, dynamic>{
      'type': 'answer',
      'questionId': authRequestId,
      'answers': answers,
      if (sessionId != null && sessionId.isNotEmpty) 'sessionId': sessionId,
    };

    if (serverId != null && serverId.isNotEmpty) {
      _connMgr.sendToServer(serverId, msg);
    } else {
      _send(msg);
    }
  }

  void _handleBrowserSessionOpen(Map<String, dynamic> msg) {
    _closeLiveStreamsForParent(null);
    final card = browserSessionMessageFromPayload(msg);
    if (card == null) return;
    final existingIndex = _messages.lastIndexWhere(
      (message) => sameBrowserSessionCard(message, card),
    );
    if (existingIndex >= 0) {
      _messages[existingIndex] = card;
    } else {
      _messages.add(card);
    }
    notifyListeners();
  }

  void _replaceActiveBrowserSessions(String serverId, List<dynamic> values) {
    _activeBrowserSessions.removeWhere(
      (_, browser) => browser.serverId == serverId,
    );
    for (final value in values) {
      if (value is! Map || value['active'] == false) continue;
      final browser = ActiveBrowserSession.fromPayload(value, serverId);
      if (browser != null) _activeBrowserSessions[browser.key] = browser;
    }
  }

  void _handleBrowserSessionState(
    Map<String, dynamic> msg,
    String? messageServerId,
  ) {
    final serverId = messageServerId ?? activeSessionServerId;
    if (serverId == null || serverId.isEmpty) return;
    final browser = ActiveBrowserSession.fromPayload(msg, serverId);
    if (browser == null) return;
    if (msg['active'] == false) {
      _activeBrowserSessions.remove(browser.key);
    } else {
      _activeBrowserSessions[browser.key] = browser;
      _takeBrowserRequest(serverId, msg)?.complete(browser);
    }
    notifyListeners();
  }

  bool requestBrowserFrame({required String profile, String? serverId}) {
    final message = {'type': 'browser_frame_request', 'profile': profile};
    if (serverId != null && serverId.isNotEmpty) {
      return _connMgr.sendToServer(serverId, message);
    }
    return _sendToActiveSessionServer(message);
  }

  /// Switch the profile between a mobile and a desktop page layout.
  ///
  /// Viewers share one browser, so this sets the mode for the profile rather
  /// than for this viewer, and it sticks until something asks otherwise.
  bool setBrowserViewport({
    required String profile,
    required int width,
    required int height,
    String? serverId,
  }) {
    final message = {
      'type': 'browser_viewport',
      'profile': profile,
      'width': width,
      'height': height,
    };
    if (serverId != null && serverId.isNotEmpty) {
      return _connMgr.sendToServer(serverId, message);
    }
    return _sendToActiveSessionServer(message);
  }

  /// Ask the computer to stream the profile while a viewer is open.
  ///
  /// The server expires a watch that stops being renewed, so callers repeat
  /// this while their viewer is showing rather than relying on the stop
  /// reaching the computer.
  bool watchBrowserSession({
    required String profile,
    required bool watching,
    String? serverId,
  }) {
    final message = {
      'type': 'browser_watch',
      'profile': profile,
      'watching': watching,
    };
    if (serverId != null && serverId.isNotEmpty) {
      return _connMgr.sendToServer(serverId, message);
    }
    return _sendToActiveSessionServer(message);
  }

  /// Answer a dropdown, picker, dialog, file chooser, or sign-in the page
  /// asked for. The computer ignores an answer to a prompt it has closed.
  bool respondBrowserPrompt({
    required String profile,
    required String id,
    required bool accept,
    String? value,
    List<String>? files,
    String? username,
    String? password,
    String? serverId,
  }) {
    final message = {
      'type': 'browser_prompt_response',
      'profile': profile,
      'id': id,
      'accept': accept,
      'value': ?value,
      'files': ?files,
      'username': ?username,
      'password': ?password,
    };
    if (serverId != null && serverId.isNotEmpty) {
      return _connMgr.sendToServer(serverId, message);
    }
    return _sendToActiveSessionServer(message);
  }

  /// Tell the computer a streamed frame is on screen. It keeps only a couple
  /// of frames in transit, so a slow link drops frames instead of lagging.
  bool ackBrowserFrame({
    required String profile,
    required int seq,
    String? serverId,
  }) {
    final message = {
      'type': 'browser_frame_ack',
      'profile': profile,
      'seq': seq,
    };
    if (serverId != null && serverId.isNotEmpty) {
      return _connMgr.sendToServer(serverId, message);
    }
    return _sendToActiveSessionServer(message);
  }

  bool installBrowserRuntime({
    required String profile,
    required String url,
    required String label,
    String? serverId,
  }) {
    final message = {
      'type': 'browser_runtime_install',
      'profile': profile,
      'url': url,
      'label': label,
    };
    if (serverId != null && serverId.isNotEmpty) {
      return _connMgr.sendToServer(serverId, message);
    }
    return _sendToActiveSessionServer(message);
  }

  /// Whether a browser session on [serverId] (or the active session's
  /// server) takes `pointer` and `keyboard` input.
  bool serverSupportsBrowserNativeInput(String? serverId) {
    final id = serverId ?? activeSessionServerId;
    return id != null && _serversWithBrowserNativeInput.contains(id);
  }

  /// Whether [serverId] (or the active session's server) closes a browser
  /// when the viewer asks.
  bool serverSupportsBrowserClose(String? serverId) {
    final id = serverId ?? activeSessionServerId;
    return id != null && _serversWithBrowserClose.contains(id);
  }

  /// Whether [serverId] (or the active session's server) opens a browser
  /// the user asks for, without the agent.
  bool serverSupportsBrowserStart(String? serverId) {
    final id = serverId ?? activeSessionServerId;
    return id != null && _serversWithBrowserStart.contains(id);
  }

  /// Whether the active session's server deletes saved browser profiles.
  bool get serverSupportsBrowserProfileDelete {
    final id = activeSessionServerId;
    return id != null && _serversWithBrowserProfileDelete.contains(id);
  }

  /// The browser profiles saved on the active session's computer.
  Future<List<BrowserProfile>> requestBrowserProfiles() =>
      _browserProfiles({'type': 'browser_profiles_request'});

  /// Deletes [profile] and its sign-ins from the active session's computer.
  /// Completes with the profiles left, or fails with the computer's reason.
  Future<List<BrowserProfile>> deleteBrowserProfile(String profile) =>
      _browserProfiles({'type': 'browser_profile_delete', 'profile': profile});

  Future<List<BrowserProfile>> _browserProfiles(Map<String, Object> message) {
    final request = Completer<List<BrowserProfile>>();
    if (!_sendToActiveSessionServer(message)) {
      return Future.error(StateError('The computer is not connected.'));
    }
    _browserProfileRequests.add(request);
    return request.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () {
        _browserProfileRequests.remove(request);
        throw TimeoutException('The computer did not list its browsers.');
      },
    );
  }

  /// Whether [serverId] (or the active session's server) runs several
  /// browsers on one profile and switches and saves profiles from a browser.
  bool serverSupportsBrowserProfiles(String? serverId) {
    final id = serverId ?? activeSessionServerId;
    return id != null && _serversWithBrowserProfiles.contains(id);
  }

  /// Whether [serverId] lets the app edit Codex and Claude config files.
  bool serverSupportsBackendConfig(String serverId) =>
      _serversWithBackendConfig.contains(serverId);

  Future<Map<String, dynamic>> _sendBackendConfigRequest(
    String serverId,
    Map<String, dynamic> msg,
  ) {
    final requestId = DateTime.now().microsecondsSinceEpoch.toString();
    final completer = Completer<Map<String, dynamic>>();
    _backendConfigCompleters[requestId] = completer;
    _connMgr.sendToServer(serverId, {'requestId': requestId, ...msg});
    return completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _backendConfigCompleters.remove(requestId);
        throw TimeoutException('The computer did not answer');
      },
    );
  }

  /// Every config file the computer lets the app edit, existing or not.
  Future<List<BackendConfigFile>> listBackendConfigFiles(
    String serverId,
  ) async {
    final result = await _sendBackendConfigRequest(serverId, {
      'type': 'backend_config_list',
    });
    final files = result['files'];
    return [
      if (files is List)
        for (final raw in files) ?BackendConfigFile.fromPayload(raw),
    ];
  }

  Future<BackendConfigText> readBackendConfigFile(
    String serverId,
    String id,
  ) async {
    final result = await _sendBackendConfigRequest(serverId, {
      'type': 'backend_config_read',
      'id': id,
    });
    return _backendConfigText(result);
  }

  /// Saves [content] over the version the editor loaded. Throws
  /// [BackendConfigSaveConflict] when the file changed on the computer since;
  /// nothing is written in that case.
  Future<BackendConfigFile> writeBackendConfigFile(
    String serverId, {
    required String id,
    required String content,
    required String? expectedVersion,
  }) async {
    final result = await _sendBackendConfigRequest(serverId, {
      'type': 'backend_config_write',
      'id': id,
      'content': content,
      'expectedVersion': expectedVersion,
    });
    if (result['conflict'] == true) {
      throw BackendConfigSaveConflict(_backendConfigText(result));
    }
    final file = BackendConfigFile.fromPayload(result['file']);
    if (file == null) throw Exception('The computer sent no file details');
    return file;
  }

  BackendConfigText _backendConfigText(Map<String, dynamic> result) {
    final file = BackendConfigFile.fromPayload(result['file']);
    if (file == null) throw Exception('The computer sent no file details');
    final content = result['content'];
    return BackendConfigText(
      file: file,
      content: content is String ? content : '',
      truncated: result['truncated'] == true,
    );
  }

  // ── Devices, account and computer links ──

  /// The account vault: keys, sync, invites and rotation. Listeners on the
  /// provider see its changes too.
  final AccountService account = AccountService();
  final CryptoService _deviceCrypto = CryptoService();
  String _deviceName = '';
  final String _devicePlatform = AppPlatform.operatingSystem;
  StreamSubscription<ServerDeviceAuthUpdate>? _deviceAuthSub;
  final Map<String, DeviceAuthState> _deviceAuthStates = {};
  final Map<String, DeviceRegistry> _deviceRegistries = {};
  final Map<String, List<ComputerLink>> _computerLinks = {};
  final List<PendingDevice> _pendingDevices = [];
  final _pendingDeviceController = StreamController<PendingDevice>.broadcast();

  /// Prompts raised before the shell listened, shown once it does.
  final List<PendingDevice> _unpromptedDevices = [];
  final Set<String> _serversWithDeviceAuth = {};

  /// Computers that take `account_pass_key`, and the pass key and retired
  /// list each was last sent.
  final Set<String> _serversWithAccountPasses = {};
  final Map<String, String> _toldAccountPass = {};

  /// Pass keys of this account that a computer has refused as retired, and
  /// that already set off a sync.
  final Set<String> _refusedAccountPassKeys = {};
  final Set<String> _serversWithComputerLinks = {};

  /// `computerLinks.version` as each computer advertises it. From 2 a link
  /// can carry a link secret.
  final Map<String, int> _computerLinkVersions = {};
  final Set<String> _serversWithPairingReset = {};
  final Map<String, List<_DeviceRequestWaiter>> _deviceRequestCompleters = {};
  int _deviceRequestSeq = 0;
  final Set<String> _linkTicketRefreshes = {};

  /// Where the device registry handshake stands for [serverId]. Waiting for
  /// approval carries the six-digit code to match on another device.
  DeviceAuthState deviceAuthFor(String serverId) =>
      _deviceAuthStates[serverId] ?? _connMgr.deviceAuthOf(serverId);

  /// Devices waiting for this device's approval on some computer.
  List<PendingDevice> get pendingDevices => List.unmodifiable(_pendingDevices);

  /// Fires once per new `device_pending` notice so the shell can prompt.
  Stream<PendingDevice> get pendingDeviceEvents =>
      _pendingDeviceController.stream;

  /// Feeds one server message through the normal dispatcher.
  @visibleForTesting
  Future<void> handleServerMessageForTest(
    Map<String, dynamic> msg,
    String serverId,
  ) => _handleServerMessage(msg, serverId);

  /// Prompts that fired while nothing listened. The shell drains this when
  /// it subscribes, so a request fetched during a cold start still shows.
  List<PendingDevice> takeUnpromptedPendingDevices() {
    final queued = List<PendingDevice>.of(_unpromptedDevices);
    _unpromptedDevices.clear();
    return queued;
  }

  void _promptPendingDevice(PendingDevice pending) {
    if (_pendingDeviceController.hasListener) {
      _pendingDeviceController.add(pending);
    } else {
      _unpromptedDevices.removeWhere(
        (p) =>
            p.serverId == pending.serverId && p.publicKey == pending.publicKey,
      );
      _unpromptedDevices.add(pending);
    }
  }

  /// The request a device approval notification was about: from the local
  /// list, else from the computer, connecting first when needed. Null once
  /// it was answered or expired.
  Future<PendingDevice?> findPendingDevice(
    DeviceApprovalPayload approval,
  ) async {
    final local = _pendingDevices.where(approval.matches).firstOrNull;
    if (local != null) return local;
    if (_connMgr.statusOf(approval.serverId) != ConnectionStatus.connected) {
      await _connMgr.reconnectAndWait(
        approval.serverId,
        const Duration(seconds: 15),
      );
    }
    final registry = await loadDevices(approval.serverId);
    return registry.pending.where(approval.matches).firstOrNull;
  }

  /// Shows the dialog for the request a notification was about, whether or
  /// not it was prompted before. False when the request is gone.
  Future<bool> promptPendingDevice(DeviceApprovalPayload approval) async {
    final local = _pendingDevices.where(approval.matches).firstOrNull;
    if (local != null) {
      _promptPendingDevice(local);
      return true;
    }
    // Fetching merges the computer's list, and a request new to this
    // device prompts from that merge, so prompting here would show it twice.
    return await findPendingDevice(approval) != null;
  }

  /// Takes a settled request's notification out of the shade.
  void _cancelDeviceApprovalNotification(PendingDevice pending) {
    for (final id in deviceApprovalNotificationIds(
      serverId: pending.serverId,
      publicKey: pending.publicKey,
      code: pending.code,
    )) {
      unawaited(NotificationService().cancel(id));
    }
  }

  DeviceRegistry? deviceRegistryFor(String serverId) =>
      _deviceRegistries[serverId];

  /// Outgoing links the source computer [serverId] reported.
  List<ComputerLink> computerLinksFor(String serverId) =>
      _computerLinks[serverId] ?? const [];

  bool serverSupportsDeviceAuth(String serverId) =>
      _serversWithDeviceAuth.contains(serverId);
  bool serverSupportsComputerLinks(String serverId) =>
      _serversWithComputerLinks.contains(serverId);
  bool serverSupportsPairingReset(String serverId) =>
      _serversWithPairingReset.contains(serverId);

  /// This device's X25519 public key, as every computer knows it.
  String get devicePublicKey =>
      _deviceCrypto.hasKeyPair ? _deviceCrypto.publicKeyBase64 : '';
  String get deviceName => _deviceName;
  String get devicePlatform => _devicePlatform;

  /// The name and key this device uses in `device_auth`, before any socket
  /// opens. Nothing here may stop startup.
  Future<void> _prepareDeviceIdentity() async {
    try {
      _deviceName = await localDeviceName();
    } catch (_) {
      _deviceName = AppPlatform.localHostname;
    }
    try {
      await _deviceCrypto.ensureKeyPair();
    } catch (error) {
      debugPrint('[Devices] Device key unavailable: $error');
    }
    var appVersion = '';
    try {
      appVersion = (await PackageInfo.fromPlatform()).version;
    } catch (_) {}
    await _connMgr.setDeviceIdentity(
      name: _deviceName,
      platform: _devicePlatform,
      appVersion: appVersion,
    );
    _deviceAuthSub ??= _connMgr.deviceAuthStream.listen((update) {
      _deviceAuthStates[update.serverId] = update.state;
      notifyListeners();
    });
  }

  /// Web: this browser takes the account's shared web key as its device
  /// key. Called while signing in, before any computer is added.
  Future<void> _adoptWebDevice(VaultWebDevice web) async {
    await _secureStorage.setRelaySecretKey(web.privateKey);
    await _secureStorage.setRelayPublicKey(web.publicKey);
    await _deviceCrypto.loadKeyPair();
    account.devicePublicKey = devicePublicKey;
  }

  Future<String> _browserId() async {
    final stored = await _secureStorage.getBrowserId();
    if (stored != null && stored.isNotEmpty) return stored;
    final id = base64UrlEncode(PineNaClUtils.randombytes(12));
    await _secureStorage.setBrowserId(id);
    return id;
  }

  Future<void> _initAccount() async {
    account.readLocal = () => AccountLocalState(
      computers: _serverConfigs,
      subscriberToken: _subscriberToken,
      subscriberEmail: _subscriberEmail,
      pinnedSessionIds: _pinnedSessionIds,
      projects: _projects.names,
      sessionProjects: _projects.members,
      boardSecrets: BoardStore.shared.secrets,
    );
    account.applyMerged = _applyAccountVault;
    account.relayHttpUrl = () => relayHttpUrl;
    account.onDeviceJoined = _approveJoinedDevice;
    account.onDeviceRemoved = _removeDeviceEverywhere;
    account.deleteBoards = BoardStore.shared.deleteAll;
    account.deviceName = _deviceName;
    account.devicePlatform = _devicePlatform;
    account.devicePublicKey = devicePublicKey;
    account.deviceKey = () => _deviceCrypto.privateKey;
    _connMgr.devicePass = account.devicePass;
    if (AppPlatform.isWeb) {
      account.adoptWebDevice = _adoptWebDevice;
      account.browser = (id: await _browserId(), label: browserLabel());
    }
    account.addListener(notifyListeners);
    account.addListener(_announceAccountPass);
    await account.load();
    // Board secrets must be loaded before the first sync reads them, or
    // the sync would record every board as turned off. This waits for the
    // secrets only; the cached cards load in the background.
    final boards = BoardStore.shared;
    await boards.ensureLoaded();
    boards.onSecretsChanged = () {
      account.syncSoon();
      _scheduleBoardGrants();
    };
    boards.onTurnedOff = (projectId, secret, {required here}) =>
        unawaited(_boardTurnedOff(projectId, secret, here: here));
    boards.connect(() => relayHttpUrl);
    if (account.hasAccount) unawaited(account.sync());
  }

  /// Records a board's removal in the vault. A board found deleted on the
  /// relay ([here] false) may have been turned on again elsewhere with a
  /// new secret, so the vault is synced first and the removal recorded
  /// only if it still lists the deleted secret.
  Future<void> _boardTurnedOff(
    String projectId,
    String secret, {
    required bool here,
  }) async {
    if (!here) await account.sync();
    final listed = account.vault?.projectBoards
        .where((b) => b.projectId == projectId)
        .firstOrNull;
    if (listed == null ? here : listed.secret == secret) {
      account.recordRemoval(VaultList.boards, projectId);
    }
  }

  /// Brings this device in line with the merged vault: pins, projects and
  /// boards first, then computers and the subscription. Local-only
  /// computer fields (id, route, order) are kept, and so is the address of
  /// a computer that routes automatically.
  Future<void> _applyAccountVault(AccountVault merged) async {
    _applyVaultLists(merged);
    final byKey = {for (final c in _serverConfigs) VaultComputer.keyFor(c): c};
    for (final computer in merged.computers) {
      // An entry whose pairing secret does not decode is not applied.
      final secret = computer.fields['pairingSecret'];
      if (secret != null && secret != '' && decodeKey32(secret) == null) {
        continue;
      }
      final existing = byKey[computer.key];
      if (existing == null) {
        final json = {
          ...computer.fields,
          'id': ServerConfig.generateId(),
          'useRelay':
              (computer.fields['relayUrl'] as String? ?? '').isNotEmpty &&
              (computer.fields['pairingToken'] as String? ?? '').isNotEmpty,
          'sortOrder': _serverConfigs.length,
        };
        json['host'] ??= '';
        json['port'] ??= 8085;
        json['token'] ??= '';
        json['name'] ??= 'Computer';
        try {
          final config = ServerConfig.fromJson(json);
          // Older builds uploaded another machine's 127.0.0.1 entry.
          if (config.isLoopbackOnly) continue;
          if (hasServerConnection(config)) continue;
          await addServer(config);
        } catch (error) {
          debugPrint('[Account] Skipped a vault computer: $error');
        }
        continue;
      }
      final own = VaultComputer.sharedFields(existing);
      final fields = VaultComputer.withAddressOf(own, computer.fields);
      if (mapEquals(fields, own)) continue;
      // The server on this machine, paired from its own files. Those files
      // stay the truth for it here; the vault's relay entry is for other
      // devices.
      if (existing.isLoopbackOnly && existing.isShareable) continue;
      try {
        // The pairing is read from the vault entry alone. Laid over the
        // saved secret, an entry that names a room and no secret would
        // pass for a whole pairing. Without one, `updateServer` keeps the
        // pairing a v2 computer has.
        final incoming = ServerConfig.fromJson({
          ...existing.toJson()
            ..remove('pairingSecret')
            ..remove('transport'),
          ...fields,
          'id': existing.id,
          'useRelay': existing.useRelay,
          'sortOrder': existing.sortOrder,
        });
        // Another machine's loopback entry for this computer must not
        // replace the route this device actually uses.
        if (incoming.isLoopbackOnly && !existing.isLoopbackOnly) continue;
        // The vault never changes a saved computer's pinned key. An entry
        // filed under one key that carries another is not applied.
        if (existing.serverPubkey.isNotEmpty &&
            incoming.serverPubkey != existing.serverPubkey) {
          continue;
        }
        await updateServer(incoming);
      } catch (error) {
        debugPrint('[Account] Skipped a vault update: $error');
      }
    }
    final removed = {for (final t in merged.removedComputers) t.key};
    for (final config in _serverConfigs.toList()) {
      if (removed.contains(VaultComputer.keyFor(config))) {
        await removeServer(config.id, record: false);
      }
    }
    final subscription = merged.subscription;
    if (subscription != null &&
        subscription.token.isNotEmpty &&
        subscription.token != _subscriberToken) {
      await saveSubscriberToken(subscription.token, subscription.email);
      unawaited(checkSubscriptionStatus());
    }
  }

  /// Applies the vault's pins, projects and boards. It runs before any
  /// await, so a change made while the computers apply is not undone.
  /// Something held here goes only when the vault records its removal and
  /// it was here when the sync read this device; anything added since
  /// stays, and the next sync uploads it.
  void _applyVaultLists(AccountVault merged) {
    final read = account.lastReadKeys;
    Set<String> removedOf(List<VaultTombstone> stones, Set<String>? held) => {
      for (final t in stones)
        if (held == null || held.contains(t.key)) t.key,
    };
    final unpinned = removedOf(merged.unpinnedSessions, read?.pins);
    final pins = {
      for (final p in merged.pinnedSessions) p.sessionId,
      ..._pinnedSessionIds.where((id) => !unpinned.contains(id)),
    };
    if (!setEquals(pins, _pinnedSessionIds)) {
      _pinnedSessionIds = pins;
      _persistPinnedSessions();
      notifyListeners();
    }
    final removedProjects = removedOf(merged.removedProjects, read?.projects);
    final names = {
      for (final MapEntry(:key, :value) in _projects.names.entries)
        if (!removedProjects.contains(key)) key: value,
      for (final p in merged.projects) p.id: p.name,
    };
    final removedMembers = removedOf(
      merged.removedProjectMembers,
      read?.members,
    );
    final members = {
      for (final MapEntry(:key, :value) in _projects.members.entries)
        if (!removedMembers.contains(key) && names.containsKey(value))
          key: value,
      for (final m in merged.projectMembers) m.sessionId: m.projectId,
    };
    if (!mapEquals(names, _projects.names) ||
        !mapEquals(members, _projects.members)) {
      _projects = SessionProjects(names: names, members: members);
      _persistProjects();
      notifyListeners();
    }
    BoardStore.shared.applySecrets({
      for (final b in merged.projectBoards) b.projectId: b.secret,
    }, removed: removedOf(merged.removedProjectBoards, read?.boards));
  }

  Timer? _boardGrantsTimer;

  /// The grants message last sent to each computer, to skip repeats.
  final Map<String, String> _sentBoardGrants = {};

  void _scheduleBoardGrants() {
    _boardGrantsTimer ??= Timer(const Duration(seconds: 1), () {
      _boardGrantsTimer = null;
      _sendBoardGrants();
    });
  }

  /// Tells each connected computer which boards its agents may use: the
  /// boards of projects that hold at least one of its chats. Each message
  /// is the computer's full set and replaces what it held.
  void _sendBoardGrants() {
    final secrets = BoardStore.shared.secrets;
    for (final config in _serverConfigs) {
      if (_connMgr.statusOf(config.id) != ConnectionStatus.connected) continue;
      final members = <String, List<String>>{};
      for (final session in _sessions) {
        if (session.serverId != config.id) continue;
        final project = _projects.projectOf(session.id);
        if (project != null && secrets.containsKey(project)) {
          (members[project] ??= []).add(session.id);
        }
      }
      final sent = _sentBoardGrants[config.id];
      if (members.isEmpty && sent == null) continue;
      final message = {
        'type': 'project_board_grants',
        'boards': [
          for (final MapEntry(key: projectId, value: ids) in members.entries)
            {
              'projectId': projectId,
              'name': _projects.names[projectId] ?? '',
              'secret': secrets[projectId],
              'sessionIds': ids..sort(),
            },
        ],
      };
      final encoded = jsonEncode(message);
      if (encoded == sent) continue;
      if (_connMgr.sendToServer(config.id, message)) {
        _sentBoardGrants[config.id] = encoded;
      }
    }
  }

  /// Board key requests waiting on a computer's answer, by server and project.
  final Map<(String, String), Completer<String?>> _boardKeyRequests = {};

  /// Turn-ons in progress, by project, so a second tap waits on the first.
  final Map<String, Future<BoardTurnOn>> _turningOnBoards = {};

  /// Whether [turnOnBoard] is still working on [projectId].
  bool isTurningOnBoard(String projectId) =>
      _turningOnBoards.containsKey(projectId);

  /// Turns on [projectId]'s board. A key the vault lists is used first,
  /// then connected computers are asked for one they still hold, so a board
  /// this device lost comes back with its cards. A key whose board is gone
  /// from the relay does not count. When no key works and the vault shows
  /// the board was turned off before, nothing happens until the user
  /// confirms with [startEmpty]: a new key would replace the one a computer
  /// that is offline right now still holds.
  Future<BoardTurnOn> turnOnBoard(String projectId, {bool startEmpty = false}) {
    return _turningOnBoards[projectId] ??= _turnOnBoard(
      projectId,
      startEmpty,
    ).whenComplete(() => _turningOnBoards.remove(projectId));
  }

  Future<BoardTurnOn> _turnOnBoard(String projectId, bool startEmpty) async {
    final boards = BoardStore.shared;
    if (boards.board(projectId) != null) return BoardTurnOn.on;
    final listed = account.vault?.projectBoards
        .where((b) => b.projectId == projectId)
        .firstOrNull;
    if (listed != null && await boards.adopt(projectId, listed.secret)) {
      return BoardTurnOn.restored;
    }
    final asks = <Future<String?>>[];
    for (final config in _serverConfigs) {
      if (_connMgr.statusOf(config.id) != ConnectionStatus.connected) continue;
      final key = (config.id, projectId);
      final completer = _boardKeyRequests[key] ??= Completer<String?>();
      if (_connMgr.sendToServer(config.id, {
        'type': 'project_board_key_request',
        'projectId': projectId,
      })) {
        asks.add(
          completer.future.timeout(
            const Duration(seconds: 4),
            onTimeout: () => null,
          ),
        );
      } else {
        _boardKeyRequests.remove(key);
      }
    }
    final keys = await Future.wait(asks);
    for (final config in _serverConfigs) {
      _boardKeyRequests.remove((config.id, projectId));
    }
    if (boards.board(projectId) != null) return BoardTurnOn.on;
    for (final held in keys.whereType<String>().toSet()) {
      if (boards.board(projectId) != null) return BoardTurnOn.on;
      if (held == listed?.secret) continue;
      if (await boards.adopt(projectId, held)) return BoardTurnOn.restored;
    }
    if (boards.board(projectId) != null) return BoardTurnOn.on;
    final turnedOffBefore =
        account.vault?.removedProjectBoards.any((t) => t.key == projectId) ??
        false;
    if (turnedOffBefore && !startEmpty) return BoardTurnOn.noKeyFound;
    boards.enable(projectId);
    return BoardTurnOn.on;
  }

  void _handleProjectBoardKey(Map<String, dynamic> msg, String? serverId) {
    final projectId = msg['projectId'];
    final secret = msg['secret'];
    if (serverId == null || projectId is! String) return;
    final waiting = _boardKeyRequests[(serverId, projectId)];
    if (waiting == null || waiting.isCompleted) return;
    waiting.complete(secret is String && secret.isNotEmpty ? secret : null);
  }

  /// An agent on [serverId] started a child chat for a chat in a project:
  /// the child joins that project, so it can use the board too.
  void _handleProjectBoardMember(Map<String, dynamic> msg) {
    final projectId = msg['projectId'];
    final sessionId = msg['sessionId'];
    if (projectId is! String || sessionId is! String) return;
    if (!_projects.names.containsKey(projectId)) return;
    if (_projects.projectOf(sessionId) == projectId) return;
    setSessionProject([sessionId], projectId);
  }

  /// A key the account vault lists as one of the user's devices and has
  /// not revoked. Such devices are approved on computers without asking,
  /// because the user already proved the account through Google.
  bool _isAccountDevice(String publicKey) {
    final vault = account.vault;
    if (vault == null || vault.isRevoked(publicKey)) return false;
    return vault.devices.any((d) => d.publicKey == publicKey);
  }

  /// Whether [publicKey] may be approved from the vault copy held now, with
  /// no sync first: the vault lists it and was read in the last two minutes.
  /// An older copy may still list a device the account has since removed,
  /// and a key approved here gets a record the computer fully trusts.
  bool _isAccountDeviceNow(String publicKey) =>
      account.syncedWithin(AccountService.passKeyFreshness) &&
      _isAccountDevice(publicKey);

  /// A device joined the account. Computers that have no token in the
  /// vault can't enroll it by token, so approve it here.
  void _approveJoinedDevice(VaultDevice device) {
    for (final config in _serverConfigs) {
      if (!_serversWithDeviceAuth.contains(config.id)) continue;
      if (_connMgr.statusOf(config.id) != ConnectionStatus.connected) continue;
      _connMgr.sendToServer(config.id, {
        'type': 'device_approve',
        'publicKey': device.publicKey,
        'name': device.name,
      });
    }
  }

  void _removeDeviceEverywhere(String publicKey, {required bool keepToken}) {
    for (final config in _serverConfigs) {
      if (!_serversWithDeviceAuth.contains(config.id)) continue;
      if (_connMgr.statusOf(config.id) != ConnectionStatus.connected) continue;
      _connMgr.sendToServer(config.id, {
        'type': 'device_remove',
        'publicKey': publicKey,
        if (keepToken) 'keepToken': true,
      });
    }
  }

  /// A fresh device list from [serverId]: remove any key the account has
  /// revoked that the computer still lists, as a device that was offline
  /// during the removal catches up here.
  void _removeRevokedDevicesOn(String serverId, DeviceRegistry registry) {
    final vault = account.vault;
    if (vault == null) return;
    for (final device in registry.phones) {
      if (device.publicKey == registry.self) continue;
      if (!vault.isRevoked(device.publicKey)) continue;
      _connMgr.sendToServer(serverId, {
        'type': 'device_remove',
        'publicKey': device.publicKey,
        if (vault.isForgotten(device.publicKey)) 'keepToken': true,
      });
    }
  }

  /// Tells [serverId] this account's pass key, so it lets the account's
  /// other devices in without asking, and which pass keys the account
  /// retired. The computer only takes it from a device it already knows.
  /// With [onlyIfChanged], nothing is sent when the computer was already
  /// told the same on this connection.
  void _sendAccountPassKey(String serverId, {bool onlyIfChanged = false}) {
    final passKey = account.passKey;
    if (passKey == null) return;
    final retired = account.retiredPassKeys;
    final told = [passKey, ...retired].join(' ');
    if (onlyIfChanged && _toldAccountPass[serverId] == told) return;
    final pass = account.devicePass();
    if (pass == null) return;
    final sent = _connMgr.sendToServer(serverId, {
      'type': 'account_pass_key',
      'pass': pass,
      if (retired.isNotEmpty) 'retired': retired,
    });
    if (sent) _toldAccountPass[serverId] = told;
  }

  /// A computer refused this device's pass key as retired. The account has
  /// moved to a new master key and this device's vault copy is old, so it
  /// is read again at once. Once per pass key: a computer may go on
  /// refusing a key that is in fact current, and each of its capabilities
  /// messages brings another refusal.
  void _handleAccountPassKeyResult(Map<String, dynamic> msg) {
    if (msg['ok'] != false || msg['reason'] != 'retired') return;
    final passKey = account.passKey;
    if (passKey == null || !_refusedAccountPassKeys.add(passKey)) return;
    unawaited(account.sync());
  }

  /// The account changed. After a new master key, here or on another
  /// device, every connected computer hears the new pass key and the
  /// retired one now, not at its next connection: until then it would go on
  /// taking passes a removed device can still sign.
  void _announceAccountPass() {
    for (final serverId in _serversWithAccountPasses) {
      if (_connMgr.statusOf(serverId) != ConnectionStatus.connected) continue;
      _sendAccountPassKey(serverId, onlyIfChanged: true);
    }
  }

  void _captureDeviceCapabilities(Map<String, dynamic> msg, String serverId) {
    final deviceAuth = msg['deviceAuth'];
    if (deviceAuth is Map) {
      final fresh = _serversWithDeviceAuth.add(serverId);
      if (fresh || _deviceRegistries[serverId] == null) {
        // Refresh this device's listing before loading the registry.
        _connMgr.sendToServer(serverId, {
          'type': 'device_auth',
          'name': _deviceName,
          'platform': _devicePlatform,
        });
      }
      // Every connection reloads the list: a device_pending notice sent
      // while this device was away only lives in the computer's list.
      _connMgr.sendToServer(serverId, {'type': 'device_list'});
    } else {
      _serversWithDeviceAuth.remove(serverId);
      _deviceRegistries.remove(serverId);
    }
    if (deviceAuth is Map && msg['accountPasses'] is Map) {
      // Sent on every capabilities message: the first on a connection, and
      // after any change to the computer's record, which may have dropped
      // what it was told. A vault read more than two minutes ago is read
      // again, in case the account changed its master key while this app
      // sat open. The connection does not wait for that: the computer is
      // told what this device holds now, and _announceAccountPass tells it
      // again if the sync brings a new key or retires one.
      _serversWithAccountPasses.add(serverId);
      account.syncIfStale();
      _sendAccountPassKey(serverId);
    } else {
      _serversWithAccountPasses.remove(serverId);
      _toldAccountPass.remove(serverId);
    }
    if (msg['pairingReset'] is Map) {
      _serversWithPairingReset.add(serverId);
    } else {
      _serversWithPairingReset.remove(serverId);
    }
    final computerLinks = msg['computerLinks'];
    if (computerLinks is Map) {
      _serversWithComputerLinks.add(serverId);
      _computerLinkVersions[serverId] =
          (computerLinks['version'] as num?)?.toInt() ?? 0;
      _sendKnownComputers(serverId);
      _connMgr.sendToServer(serverId, {'type': 'computer_link_list'});
    } else {
      _serversWithComputerLinks.remove(serverId);
      _computerLinkVersions.remove(serverId);
      _computerLinks.remove(serverId);
    }
  }

  /// A computer rotated its AUTH_TOKEN (after a device was removed). The
  /// socket is already open, so store the new token without reconnecting.
  Future<void> _captureRotatedToken(
    String serverId,
    Map<String, dynamic> msg,
  ) async {
    final route = msg['directRoute'] ?? msg['direct'];
    final token = route is Map ? route['token'] : null;
    if (token is! String || token.isEmpty) return;
    final index = _serverConfigs.indexWhere((c) => c.id == serverId);
    if (index < 0 || _serverConfigs[index].token == token) return;
    // A socket with no pinned key delivered this unsealed.
    if (_serverConfigs[index].serverPubkey.isEmpty) return;
    // Transport v2 never carries AUTH_TOKEN.
    if (_serverConfigs[index].isV2) return;
    _serverConfigs[index] = _serverConfigs[index].copyWith(token: token);
    await _saveServerConfigs();
    await _connMgr.setServers(_serverConfigs);
    account.syncSoon();
    notifyListeners();
  }

  /// Tells [serverId] which computers this phone knows, so an agent there
  /// can ask for access to one by name.
  void _sendKnownComputers(String serverId) {
    _connMgr.sendToServer(serverId, {
      'type': 'known_computers',
      'computers': [
        for (final config in _serverConfigs)
          if (config.serverPubkey.isNotEmpty)
            {'name': config.name, 'serverPubkey': config.serverPubkey},
      ],
    });
  }

  /// Sends a device or link request and waits for its result. A computer
  /// answers these in milliseconds, so a timeout usually means the socket
  /// died without closing, for example right after the app resumes. Then
  /// the app reconnects and sends once more. Pass [retry] false when a
  /// timeout is an expected answer.
  Future<Map<String, dynamic>> _deviceRequest(
    String serverId,
    Map<String, dynamic> msg,
    String resultType, {
    Duration timeout = const Duration(seconds: 12),
    bool retry = true,
  }) async {
    try {
      return await _deviceRequestOnce(serverId, msg, resultType, timeout);
    } on TimeoutException {
      if (!retry) rethrow;
      debugPrint('[Devices] ${msg['type']} timed out; reconnecting $serverId');
      if (!await _connMgr.reconnectAndWait(
        serverId,
        const Duration(seconds: 15),
      )) {
        rethrow;
      }
      return _deviceRequestOnce(serverId, msg, resultType, timeout);
    }
  }

  Future<Map<String, dynamic>> _deviceRequestOnce(
    String serverId,
    Map<String, dynamic> msg,
    String resultType,
    Duration timeout,
  ) {
    final key = '$serverId::$resultType';
    final requestId = 'dev_${++_deviceRequestSeq}';
    final waiter = _DeviceRequestWaiter(requestId);
    _deviceRequestCompleters.putIfAbsent(key, () => []).add(waiter);
    if (!_connMgr.sendToServer(serverId, {'requestId': requestId, ...msg})) {
      _deviceRequestCompleters[key]?.remove(waiter);
      final name = _serverConfigs
          .where((c) => c.id == serverId)
          .firstOrNull
          ?.name;
      return Future.error(StateError('${name ?? 'The computer'} is offline'));
    }
    return waiter.completer.future.timeout(
      timeout,
      onTimeout: () {
        _deviceRequestCompleters[key]?.remove(waiter);
        throw TimeoutException('The computer did not answer');
      },
    );
  }

  /// Answers a reset this app is waiting on for [serverId] with the new
  /// pairing it has just stored, when the socket is about to close for it.
  /// A computer hands the new pairing to its devices before it sends
  /// `pairing_reset_result`, and the app leaves the old room on the first
  /// of the two, so the result can come too late to be read. A reset left
  /// waiting would time out and be sent again, which resets the computer a
  /// second time. The result itself still answers when it gets here first.
  void _answerPairingReset(String serverId) {
    final waiting = _deviceRequestCompleters.remove(
      '$serverId::pairing_reset_result',
    );
    for (final waiter in waiting ?? const <_DeviceRequestWaiter>[]) {
      if (waiter.completer.isCompleted) continue;
      waiter.completer.complete({'type': 'pairing_reset_result', 'ok': true});
    }
  }

  /// Hands a result to the request that asked for it, matched by the
  /// `requestId` every computer echoes. A result with no ID answers a
  /// request the app sent without one, such as the device list on each
  /// connect, so it completes nothing: taken as the answer to a waiting
  /// lock or removal it would report the state from before that request.
  /// The one exception is the link list, which no computer tags. It goes to
  /// the oldest request, and any list that arrives after the request was
  /// sent is as new as what the app already knows.
  void _completeDeviceRequest(
    String? serverId,
    String resultType,
    Map<String, dynamic> msg,
  ) {
    final waiting = _deviceRequestCompleters['$serverId::$resultType'];
    if (waiting == null || waiting.isEmpty) return;
    final requestId = msg['requestId'];
    final index = requestId is String && requestId.isNotEmpty
        ? waiting.indexWhere((w) => w.requestId == requestId)
        : resultType == 'computer_link_list_result'
        ? 0
        : -1;
    if (index < 0) return;
    final waiter = waiting.removeAt(index);
    if (!waiter.completer.isCompleted) waiter.completer.complete(msg);
  }

  /// Pending devices the computer reports in its list, for the ones that
  /// arrived while this device was away. New ones prompt like a notice.
  void _mergePendingDevices(String serverId, List<PendingDevice> pending) {
    final known = {
      for (final p in _pendingDevices)
        if (p.serverId == serverId) p.publicKey,
    };
    _pendingDevices.removeWhere((p) => p.serverId == serverId);
    for (final device in pending) {
      if (device.publicKey == devicePublicKey) continue;
      if (_isAccountDeviceNow(device.publicKey)) {
        unawaited(approveDevice(device).catchError((_) {}));
        continue;
      }
      _pendingDevices.add(device);
      if (!known.contains(device.publicKey)) {
        unawaited(_approveOrPrompt(device));
      }
    }
  }

  /// A device is waiting on a computer, and this one's vault copy either
  /// doesn't list it or is too old to go by. It may have just signed in to
  /// the account and written itself to the vault after this device last
  /// read it, or the account may have removed it since. So the vault is
  /// read again before the user is asked. An account device is approved
  /// without a prompt, but only on the word of a vault this sync just read:
  /// when the sync fails the user is asked. [pending] is already in
  /// [_pendingDevices]; a `device_pending_cleared` that comes in meanwhile
  /// removes it, and then nothing is shown.
  Future<void> _approveOrPrompt(PendingDevice pending) async {
    final synced =
        account.hasAccount && await account.sync() == AccountSyncOutcome.synced;
    bool same(PendingDevice p) =>
        p.serverId == pending.serverId && p.publicKey == pending.publicKey;
    if (!_pendingDevices.any(same)) return;
    if (synced && _isAccountDevice(pending.publicKey)) {
      await approveDevice(pending).catchError((_) {});
      return;
    }
    _promptPendingDevice(pending);
  }

  /// Asks [serverId] for its device registry.
  Future<DeviceRegistry> loadDevices(String serverId) async {
    final result = await _deviceRequest(serverId, {
      'type': 'device_list',
    }, 'device_list_result');
    return DeviceRegistry.fromJson(result, serverId: serverId);
  }

  Future<void> approveDevice(PendingDevice pending) async {
    final result = await _deviceRequest(pending.serverId, {
      'type': 'device_approve',
      'publicKey': pending.publicKey,
      'name': pending.name,
    }, 'device_approve_result');
    if (result['ok'] == false) {
      throw StateError(result['error'] as String? ?? 'Approval failed');
    }
    _pendingDevices.removeWhere(
      (p) => p.serverId == pending.serverId && p.publicKey == pending.publicKey,
    );
    _cancelDeviceApprovalNotification(pending);
    notifyListeners();
    unawaited(loadDevices(pending.serverId).catchError((_) => _emptyRegistry));
  }

  Future<void> denyDevice(PendingDevice pending) async {
    _pendingDevices.removeWhere(
      (p) => p.serverId == pending.serverId && p.publicKey == pending.publicKey,
    );
    _cancelDeviceApprovalNotification(pending);
    notifyListeners();
    await _deviceRequest(pending.serverId, {
      'type': 'device_deny',
      'publicKey': pending.publicKey,
    }, 'device_deny_result');
  }

  static const _emptyRegistry = DeviceRegistry(
    mode: 'learning',
    devices: [],
    self: '',
  );

  /// Removes [publicKey] from [serverId]'s registry. The computer rotates
  /// its AUTH_TOKEN for a device; a linked computer's key is just dropped.
  Future<void> removeRegisteredDevice(String serverId, String publicKey) async {
    final result = await _deviceRequest(serverId, {
      'type': 'device_remove',
      'publicKey': publicKey,
    }, 'device_remove_result');
    if (result['ok'] == false) {
      throw StateError(result['error'] as String? ?? 'Remove failed');
    }
    await loadDevices(serverId).catchError((_) => _emptyRegistry);
  }

  /// Gives [serverId] a new pairing code, so its old QR stops working. The
  /// computer sends the new code to connected devices that hold the old one,
  /// and this device reconnects with it.
  Future<void> resetPairing(String serverId) async {
    final result = await _deviceRequest(serverId, {
      'type': 'pairing_reset',
    }, 'pairing_reset_result');
    if (result['ok'] == false) {
      throw StateError(result['error'] as String? ?? 'Reset failed');
    }
  }

  /// `learning` becomes `enforced`: only listed devices may connect.
  Future<DeviceRegistry> lockDevices(String serverId) async {
    final result = await _deviceRequest(serverId, {
      'type': 'device_lock',
    }, 'device_list_result');
    return DeviceRegistry.fromJson(result, serverId: serverId);
  }

  Future<List<ComputerLink>> loadComputerLinks(String sourceId) async {
    final result = await _deviceRequest(sourceId, {
      'type': 'computer_link_list',
    }, 'computer_link_list_result');
    return _storeComputerLinks(sourceId, result);
  }

  List<ComputerLink> _storeComputerLinks(
    String sourceId,
    Map<String, dynamic> msg,
  ) {
    final links = [
      if (msg['links'] is List)
        for (final raw in msg['links'] as List) ?ComputerLink.fromJson(raw),
    ];
    _computerLinks[sourceId] = links;
    notifyListeners();
    return links;
  }

  /// Lets agents on [sourceId] act on [targetId], until [expiresAt] when
  /// given. The target records the grant and enforces it, the relay issues
  /// a ticket for the link room, and the source stores where to connect.
  /// Both must be online.
  Future<void> createComputerLink({
    required String sourceId,
    required String targetId,
    required ComputerAccess access,
    DateTime? expiresAt,
  }) async {
    final (source, target) = _linkPair(sourceId, targetId);
    final linkSecret = _linksTakeSecret(sourceId, targetId)
        ? newSharedSecret()
        : null;
    await _authorizeComputer(target, source, {
      'access': access.toJson(),
      'confirm': LinkConfirm.never.wire,
      if (expiresAt != null) 'expiresAt': expiresAt.millisecondsSinceEpoch,
      'linkSecret': ?linkSecret,
    });
    await _connectComputerLink(
      source,
      target,
      access: access,
      expiresAt: expiresAt,
      linkSecret: linkSecret,
    );
  }

  /// Whether a new link from [sourceId] to [targetId] gets a link secret.
  /// Both computers have to know what one is, or the link runs as it always
  /// has (wire spec 10.1).
  bool _linksTakeSecret(String sourceId, String targetId) =>
      (_computerLinkVersions[sourceId] ?? 0) >= 2 &&
      (_computerLinkVersions[targetId] ?? 0) >= 2;

  /// Lets agents on [sourceId] make the one request whose one-time digest is
  /// [digest] on [targetId]. An existing link keeps its settings. Without
  /// one, the source gets a link with no access that ends with the grant.
  Future<void> allowOneComputerAction({
    required String sourceId,
    required String targetId,
    required String digest,
  }) async {
    final (source, target) = _linkPair(sourceId, targetId);
    bool linked(List<ComputerLink> links) =>
        links.any((link) => link.targetPubkey == target.serverPubkey);
    // A link secret has to reach both computers or neither. So when one may
    // be needed, whether a link exists is settled before the target hears
    // of it. An existing link keeps the secret it has.
    var links = _linksTakeSecret(sourceId, targetId)
        ? await loadComputerLinks(sourceId)
        : null;
    final linkSecret = links != null && !linked(links)
        ? newSharedSecret()
        : null;
    await _authorizeComputer(target, source, {
      'access': const ComputerAccess(
        read: false,
        agents: false,
        commands: false,
      ).toJson(),
      'confirm': LinkConfirm.never.wire,
      'oneTime': {'digest': digest},
      'linkSecret': ?linkSecret,
    });
    links ??= await loadComputerLinks(sourceId);
    if (linked(links)) return;
    await _connectComputerLink(
      source,
      target,
      access: const ComputerAccess(read: false, agents: false, commands: false),
      // The target's grant lasts 15 minutes.
      expiresAt: DateTime.now().add(const Duration(minutes: 15)),
      linkSecret: linkSecret,
    );
  }

  (ServerConfig, ServerConfig) _linkPair(String sourceId, String targetId) {
    final source = _serverConfigs.where((c) => c.id == sourceId).firstOrNull;
    final target = _serverConfigs.where((c) => c.id == targetId).firstOrNull;
    if (source == null || target == null) {
      throw StateError('Choose two computers');
    }
    if (source.serverPubkey.isEmpty || target.serverPubkey.isEmpty) {
      throw StateError('Both computers need a relay pairing first');
    }
    if (source.serverPubkey == target.serverPubkey) {
      throw StateError('A computer cannot link to itself');
    }
    return (source, target);
  }

  /// Sends `device_authorize` for [source]'s key to [target] with [fields].
  Future<void> _authorizeComputer(
    ServerConfig target,
    ServerConfig source,
    Map<String, Object> fields,
  ) async {
    final authorized = await _deviceRequest(target.id, {
      'type': 'device_authorize',
      'publicKey': source.serverPubkey,
      'kind': 'computer',
      'name': source.name,
      ...fields,
    }, 'device_approve_result');
    if (authorized['ok'] == false) {
      throw StateError(
        authorized['error'] as String? ?? '${target.name} refused the link',
      );
    }
  }

  /// Gets a ticket for [target]'s link room and stores the link on [source].
  /// [linkSecret] is the one the target was just given, when there is one.
  Future<void> _connectComputerLink(
    ServerConfig source,
    ServerConfig target, {
    required ComputerAccess access,
    DateTime? expiresAt,
    String? linkSecret,
  }) async {
    final sourceId = source.id;
    final targetId = target.id;
    final room = await _deviceRequest(targetId, {
      'type': 'link_room_info',
    }, 'link_room_info_result');
    if (room['ok'] == false) {
      throw StateError(
        room['error'] as String? ?? '${target.name} has no link room',
      );
    }
    final relayUrl = _linkRelayUrl(target, room['relayUrl']);
    final linkRoom = room['linkRoom'] as String? ?? '';
    if (relayUrl == null || linkRoom.isEmpty) {
      throw StateError('${target.name} has no link room');
    }
    final ticket = await _computerLinkTicket(relayUrl, linkRoom);
    await _setComputerLink(
      sourceId,
      name: target.name,
      targetPubkey: target.serverPubkey,
      relayUrl: relayUrl,
      linkRoom: linkRoom,
      ticket: ticket,
      access: access,
      expiresAt: expiresAt,
      linkSecret: linkSecret,
    );
    unawaited(loadComputerLinks(sourceId).catchError((_) => <ComputerLink>[]));
    unawaited(loadDevices(targetId).catchError((_) => _emptyRegistry));
  }

  /// Changes what agents on [sourcePubkey] may do on [targetPubkey]. The
  /// target enforces the new settings right away. The source's copy, which
  /// agents see in their Computers list, refreshes now if the source is
  /// online and otherwise on its next connection. Pass the link's current
  /// [expiresAt] to keep it; null makes the link last until removed.
  Future<void> updateComputerLink({
    required String sourcePubkey,
    required String sourceName,
    required String targetPubkey,
    required ComputerAccess access,
    DateTime? expiresAt,
  }) async {
    final target = _configForKey(targetPubkey);
    if (target == null) {
      throw StateError('That computer is not one of this device\'s computers');
    }
    final authorized = await _deviceRequest(target.id, {
      'type': 'device_authorize',
      'publicKey': sourcePubkey,
      'kind': 'computer',
      'name': sourceName,
      'access': access.toJson(),
      'confirm': LinkConfirm.never.wire,
      if (expiresAt != null) 'expiresAt': expiresAt.millisecondsSinceEpoch,
    }, 'device_approve_result');
    if (authorized['ok'] == false) {
      throw StateError(
        authorized['error'] as String? ?? '${target.name} refused the change',
      );
    }
    unawaited(loadDevices(target.id).catchError((_) => _emptyRegistry));
    final source = _configForKey(sourcePubkey);
    if (source == null ||
        _connMgr.statusOf(source.id) != ConnectionStatus.connected) {
      return;
    }
    try {
      await _deviceRequest(
        source.id,
        {'type': 'computer_link_refresh', 'targetPubkey': targetPubkey},
        'computer_link_result',
        timeout: const Duration(seconds: 15),
      );
    } catch (error) {
      debugPrint('[Links] ${source.name} could not refresh: $error');
    }
  }

  /// The relay the app asks for a ticket to [target]'s link room, as a
  /// `wss://` URL, or `ws://` for one on this machine. It is the one stored
  /// in the target's config, or the app's default when that is empty or this
  /// device has no config for the target. Null when [named], the relay a
  /// computer reported for the link, is another one, or when the address
  /// stored for the target was refused. The request carries the subscriber
  /// token, and no computer may name where that goes (wire spec 14). The
  /// source is told this relay too, since the ticket is good only there.
  String? _linkRelayUrl(ServerConfig? target, Object? named) {
    final trusted = _relayHttpUrlFromWs(
      target == null ? defaultRelayUrl : target.relayOrDefault ?? '',
    );
    final relay = Uri.tryParse(trusted ?? '');
    if (trusted == null || relay == null || relay.host.isEmpty) return null;
    if (relay.scheme != 'https' &&
        !(relay.scheme == 'http' && isLoopbackHost(relay.host))) {
      return null;
    }
    if (named != null && named != '') {
      if (named is! String) return null;
      final other = Uri.tryParse(_relayHttpUrlFromWs(named) ?? '');
      if (other == null ||
          other.scheme != relay.scheme ||
          other.host != relay.host ||
          other.port != relay.port) {
        return null;
      }
    }
    return trusted.replaceFirst('http', 'ws');
  }

  /// Asks [relayUrl] for a ticket. Only ever called with [_linkRelayUrl]'s
  /// answer, because the subscriber token goes in the request.
  Future<ComputerLinkTicket> _computerLinkTicket(
    String relayUrl,
    String linkRoom,
  ) async {
    final httpUrl = _relayHttpUrlFromWs(relayUrl);
    if (httpUrl == null) throw StateError('Invalid relay address');
    try {
      return await requestComputerLinkTicket(
        relayHttpUrl: httpUrl,
        subscriberToken: _subscriberToken,
        linkRoom: linkRoom,
      );
    } on ComputerLinkSubscriptionRequired {
      throw StateError('Computer links need an active relay subscription');
    }
  }

  Future<void> _setComputerLink(
    String sourceId, {
    required String name,
    required String targetPubkey,
    required String relayUrl,
    required String linkRoom,
    required ComputerLinkTicket ticket,
    required ComputerAccess access,
    DateTime? expiresAt,
    String? linkSecret,
  }) async {
    final msg = {
      'type': 'computer_link_set',
      'name': name,
      'targetPubkey': targetPubkey,
      'relayUrl': relayUrl,
      'linkRoom': linkRoom,
      'ticket': ticket.ticket,
      'ticketExpiresAt': ticket.expiresAt,
      'access': access.toJson(),
      'confirm': LinkConfirm.never.wire,
      if (expiresAt != null) 'expiresAt': expiresAt.millisecondsSinceEpoch,
      'linkSecret': ?linkSecret,
    };
    try {
      final result = await _deviceRequest(
        sourceId,
        msg,
        'computer_link_result',
        timeout: const Duration(seconds: 8),
      );
      if (result['ok'] == false) {
        throw StateError(result['error'] as String? ?? 'Link not stored');
      }
    } on TimeoutException {
      // Older builds send no reply; the link list shows the result.
    }
  }

  /// Drops the link from both ends. Either computer may be offline; the
  /// other still forgets its side.
  Future<void> removeComputerLink({
    required String sourceId,
    required String targetPubkey,
  }) async {
    final errors = <String>[];
    final target = _serverConfigs
        .where((c) => c.serverPubkey == targetPubkey)
        .firstOrNull;
    final source = _serverConfigs.where((c) => c.id == sourceId).firstOrNull;
    if (target != null && source != null) {
      try {
        await _deviceRequest(target.id, {
          'type': 'device_remove',
          'publicKey': source.serverPubkey,
        }, 'device_remove_result');
      } catch (error) {
        errors.add('${target.name}: ${_errorText(error)}');
      }
    }
    try {
      await _deviceRequest(
        sourceId,
        {'type': 'computer_link_remove', 'targetPubkey': targetPubkey},
        'computer_link_result',
        timeout: const Duration(seconds: 5),
        retry: false,
      );
    } on TimeoutException {
      // Older builds send no reply.
    } catch (error) {
      errors.add(_errorText(error));
    }
    _computerLinks[sourceId]?.removeWhere(
      (l) => l.targetPubkey == targetPubkey,
    );
    notifyListeners();
    unawaited(loadComputerLinks(sourceId).catchError((_) => <ComputerLink>[]));
    if (target != null) {
      unawaited(loadDevices(target.id).catchError((_) => _emptyRegistry));
    }
    if (errors.isNotEmpty) throw StateError(errors.join('. '));
  }

  /// Removes a grant from the target side when the source isn't one of
  /// this phone's computers.
  Future<void> revokeComputerGrant(String targetId, String sourcePubkey) async {
    await removeRegisteredDevice(targetId, sourcePubkey);
    final source = _serverConfigs
        .where((c) => c.serverPubkey == sourcePubkey)
        .firstOrNull;
    final target = _serverConfigs.where((c) => c.id == targetId).firstOrNull;
    if (source == null || target == null) return;
    _connMgr.sendToServer(source.id, {
      'type': 'computer_link_remove',
      'targetPubkey': target.serverPubkey,
    });
    _computerLinks[source.id]?.removeWhere(
      (l) => l.targetPubkey == target.serverPubkey,
    );
    notifyListeners();
  }

  static String _errorText(Object error) => switch (error) {
    StateError(:final message) => message,
    TimeoutException(:final message?) => message,
    FormatException(:final message) => message,
    _ => error.toString(),
  };

  /// Renews link tickets on [sourceId] that expire within 7 days. Runs once
  /// per connection, only while this phone has an active subscription.
  Future<void> _refreshComputerLinkTickets(
    String sourceId,
    List<ComputerLink> links,
  ) async {
    if (!_subscriptionActive && _subscriberToken.isEmpty) return;
    if (!_linkTicketRefreshes.add(sourceId)) return;
    try {
      final now = DateTime.now();
      for (final link in links) {
        if (!link.needsTicketRefresh(now)) continue;
        final target = _serverConfigs
            .where((c) => c.serverPubkey == link.targetPubkey)
            .firstOrNull;
        // The relay the source or the target names. It is only compared
        // with the one stored here, never asked for a ticket by itself.
        Object? named = link.relayUrl;
        var linkRoom = link.linkRoom;
        if (linkRoom.isEmpty) {
          if (target == null ||
              _connMgr.statusOf(target.id) != ConnectionStatus.connected) {
            continue;
          }
          final room = await _deviceRequest(target.id, {
            'type': 'link_room_info',
          }, 'link_room_info_result');
          named = room['relayUrl'];
          linkRoom = room['linkRoom'] as String? ?? '';
          if (linkRoom.isEmpty) continue;
        }
        final relayUrl = _linkRelayUrl(target, named);
        if (relayUrl == null) continue;
        final ticket = await _computerLinkTicket(relayUrl, linkRoom);
        await _setComputerLink(
          sourceId,
          name: link.name,
          targetPubkey: link.targetPubkey,
          relayUrl: relayUrl,
          linkRoom: linkRoom,
          ticket: ticket,
          access: link.access,
          expiresAt: link.expiresAt,
        );
      }
    } catch (error) {
      debugPrint('[Links] Ticket refresh failed: $error');
    }
  }

  void _handleDevicePending(Map<String, dynamic> msg, String? serverId) {
    if (serverId == null) return;
    final pending = PendingDevice.fromJson(msg, serverId);
    if (pending == null) return;
    if (pending.publicKey == devicePublicKey) return;
    if (_isAccountDeviceNow(pending.publicKey)) {
      unawaited(approveDevice(pending).catchError((_) {}));
      return;
    }
    _pendingDevices.removeWhere(
      (p) => p.serverId == serverId && p.publicKey == pending.publicKey,
    );
    _pendingDevices.add(pending);
    unawaited(_approveOrPrompt(pending));
    notifyListeners();
  }

  /// The request was answered elsewhere or expired, so its notification
  /// and any queued prompt go too.
  void _handleDevicePendingCleared(Map<String, dynamic> msg, String? serverId) {
    final publicKey = msg['publicKey'];
    bool cleared(PendingDevice p) =>
        p.serverId == serverId &&
        (publicKey is! String || p.publicKey == publicKey);
    for (final pending in _pendingDevices.where(cleared)) {
      _cancelDeviceApprovalNotification(pending);
    }
    _pendingDevices.removeWhere(cleared);
    _unpromptedDevices.removeWhere(cleared);
    notifyListeners();
  }

  // ── Computer access cards ──

  void _handleComputerAccessRequest(Map<String, dynamic> msg) {
    _closeLiveStreamsForParent(msg['parentToolUseId'] as String?);
    final request = ComputerAccessRequest.fromJson(msg);
    if (request == null) return;
    final existingIdx = _messages.indexWhere(
      (m) =>
          m.type == MessageType.computerAccess &&
          m.questionId == request.requestId,
    );
    if (existingIdx >= 0) {
      applyTranscriptPosition(_messages[existingIdx], msg);
      notifyListeners();
      return;
    }
    final card = ChatMessage.computerAccess(request);
    applyTranscriptPosition(card, msg);
    _messages.add(card);
    notifyListeners();
  }

  /// Open app-wide cards, oldest first. Each leaves once it is answered,
  /// denied or expired.
  final List<ChatMessage> _appWideAccess = [];
  final Map<String, String> _appWideAccessServers = {};
  final _appWideAccessController = StreamController<ChatMessage>.broadcast();
  final List<ChatMessage> _unpromptedAppWideAccess = [];

  /// Fires once per new app-wide card so the shell can prompt.
  Stream<ChatMessage> get appWideAccessEvents =>
      _appWideAccessController.stream;

  /// Cards that arrived before the shell listened, such as the ones a
  /// computer sends again on connect after a notification opened the app.
  List<ChatMessage> takeUnpromptedAppWideAccess() {
    final queued = List<ChatMessage>.of(_unpromptedAppWideAccess);
    _unpromptedAppWideAccess.clear();
    return queued;
  }

  /// Prompts again for every open app-wide card, after something closed the
  /// dialogs that showed them.
  void promptOpenAppWideAccess() {
    for (final card in _appWideAccess) {
      if (_appWideAccessController.hasListener) {
        _appWideAccessController.add(card);
      } else if (!_unpromptedAppWideAccess.contains(card)) {
        _unpromptedAppWideAccess.add(card);
      }
    }
  }

  void _handleAppWideAccessRequest(Map<String, dynamic> msg, String? serverId) {
    final request = ComputerAccessRequest.fromJson(msg);
    if (request == null || request.status != 'pending') return;
    if (_appWideAccess.any((m) => m.questionId == request.requestId)) return;
    final card = ChatMessage.computerAccess(request);
    _appWideAccess.add(card);
    if (serverId != null) {
      _appWideAccessServers[request.requestId] = serverId;
    }
    if (_appWideAccessController.hasListener) {
      _appWideAccessController.add(card);
    } else {
      _unpromptedAppWideAccess.add(card);
    }
    notifyListeners();
  }

  void _handleComputerAccessResolved(Map<String, dynamic> msg) {
    final requestId = msg['requestId'] as String? ?? '';
    final decision = msg['decision'] as String? ?? 'expired';
    _setComputerAccessStatus(requestId, decision);
  }

  void _setComputerAccessStatus(String requestId, String status) {
    final appWide = _appWideAccess
        .where((m) => m.questionId == requestId)
        .firstOrNull;
    if (appWide != null) {
      appWide.toolInput?['status'] = status;
      appWide.answered = status != 'pending';
      if (appWide.answered) {
        _appWideAccess.remove(appWide);
        _unpromptedAppWideAccess.remove(appWide);
        _appWideAccessServers.remove(requestId);
      }
      notifyListeners();
      return;
    }
    final idx = _messages.indexWhere(
      (m) => m.type == MessageType.computerAccess && m.questionId == requestId,
    );
    if (idx < 0) return;
    _messages[idx].toolInput?['status'] = status;
    _messages[idx].answered = status != 'pending';
    notifyListeners();
  }

  /// A `memory_card` arrived: a new card, or a replacement for one already on
  /// screen after the user edited or deleted the memory from it.
  void _handleMemoryCard(Map<String, dynamic> msg) {
    final card = MemoryCard.fromJson(msg);
    if (card == null) return;
    final entryId = msg['entryId'] as String?;
    final existingIdx = entryId == null || entryId.isEmpty
        ? -1
        : _messages.indexWhere(
            (m) => m.type == MessageType.memory && m.entryId == entryId,
          );
    if (existingIdx >= 0) {
      final existing = _messages[existingIdx];
      existing.toolInput
        ?..clear()
        ..addAll(card.toJson());
      existing.textContent = card.name;
      applyTranscriptPosition(existing, msg);
      notifyListeners();
      return;
    }
    final message = ChatMessage.memory(card, entryId: entryId);
    applyTranscriptPosition(message, msg);
    _messages.add(message);
    notifyListeners();
  }

  String? get _memoryServerId => _activeSessionServerId ?? _activeServerId;

  Future<Map<String, dynamic>> _sendMemoryRequest(Map<String, dynamic> msg) {
    final requestId = DateTime.now().microsecondsSinceEpoch.toString();
    final completer = Completer<Map<String, dynamic>>();
    _memoryCompleters[requestId] = completer;
    final withId = {'requestId': requestId, ...msg};
    final serverId = _memoryServerId;
    if (serverId != null) {
      _connMgr.sendToServer(serverId, withId);
    } else {
      _ws.send(withId);
    }
    return completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _memoryCompleters.remove(requestId);
        throw TimeoutException('The computer did not answer');
      },
    );
  }

  /// The memory file's full text, frontmatter included, for the editor.
  Future<String> readMemoryFile(String path) async {
    final result = await _sendMemoryRequest({
      'type': 'memory_read',
      'path': path,
    });
    return result['content'] as String? ?? '';
  }

  /// Saves the whole file. The server then re-sends every card for it.
  Future<void> writeMemoryFile(String path, String content) =>
      _sendMemoryRequest({
        'type': 'memory_write',
        'sessionId': _activeSessionId,
        'path': path,
        'content': content,
      });

  /// Removes the file and its MEMORY.md line. Cards update from the server.
  Future<void> deleteMemoryFile(String path) => _sendMemoryRequest({
    'type': 'memory_delete',
    'sessionId': _activeSessionId,
    'path': path,
  });

  /// Puts a deleted memory back from the card's own history entry. The
  /// server takes the path and text from that entry, not from the app.
  Future<void> restoreMemory(String entryId) => _sendMemoryRequest({
    'type': 'memory_restore',
    'sessionId': _activeSessionId,
    'entryId': entryId,
  });

  /// Answers a `computer_access_request` card. For `once` and `chat` the
  /// answer carries an approval token boxed from this device's key to the
  /// target computer's key, so only the target can read it and the source
  /// can't forge one. On a link card, `action` allows the one request the
  /// card shows, `today` links until local midnight and `linked` links until
  /// removed. Both links also allow the card's request when their boxes
  /// cover it, so it runs without a second card.
  Future<void> answerComputerAccess(
    String requestId,
    String decision, {
    ComputerAccess? access,
  }) async {
    final card =
        _appWideAccess.where((m) => m.questionId == requestId).firstOrNull ??
        _messages
            .where(
              (m) =>
                  m.type == MessageType.computerAccess &&
                  m.questionId == requestId,
            )
            .firstOrNull;
    if (card == null) return;
    final request = ComputerAccessRequest.fromJson(card.toolInput);
    if (request == null) return;
    final appWideServer = _appWideAccessServers[requestId];
    final source = appWideServer != null
        ? _serverConfigs.where((c) => c.id == appWideServer).firstOrNull
        : _computerAccessSource(request);
    final sourceId = source?.id ?? '';
    if (sourceId.isEmpty) {
      throw StateError(
        '${request.sourceName} is not one of this device\'s computers',
      );
    }
    final answer = <String, dynamic>{
      'type': 'computer_access_answer',
      'requestId': requestId,
      'sessionId': request.sessionId,
      'decision': decision,
    };
    if (decision == 'once' || decision == 'chat') {
      if (!_deviceCrypto.hasKeyPair || request.targetPublicKey.isEmpty) {
        throw StateError('This device has no key to sign the approval');
      }
      answer['approval'] = ApprovalToken.seal(
        deviceKey: _deviceCrypto.privateKey,
        targetPublicKeyBase64: request.targetPublicKey,
        payload: request.approvalPayload(
          scope: decision,
          sourceKey: request.sourcePublicKey.isNotEmpty
              ? request.sourcePublicKey
              : source?.serverPubkey ?? '',
        ),
      ).toJson();
    } else if (decision == 'action' ||
        decision == 'today' ||
        decision == 'linked') {
      final target = _serverConfigs
          .where((c) => c.serverPubkey == request.targetPublicKey)
          .firstOrNull;
      if (target == null) {
        throw StateError(
          '${request.targetName} is not one of this device\'s computers',
        );
      }
      final granted = access ?? request.access;
      if (decision != 'action') {
        await createComputerLink(
          sourceId: sourceId,
          targetId: target.id,
          access: granted,
          expiresAt: decision == 'today'
              ? nextLocalMidnight(DateTime.now())
              : null,
        );
      }
      // A new link runs the card's request without a second card, unless
      // the user unchecked the box it needs.
      if (request.hasAction &&
          (decision == 'action' || request.accessCoversAction(granted))) {
        await allowOneComputerAction(
          sourceId: sourceId,
          targetId: target.id,
          digest: request.digest,
        );
      }
    }
    _connMgr.sendToServer(sourceId, answer);
    _setComputerAccessStatus(requestId, decision);
  }

  /// The computer that raised [request]. Current servers name their key on
  /// the card; for older ones this falls back to the computer on screen.
  ServerConfig? _computerAccessSource(ComputerAccessRequest request) {
    final activeId = _activeSessionServerId ?? _activeServerId;
    final active = _serverConfigs.where((c) => c.id == activeId).firstOrNull;
    final key = request.sourcePublicKey;
    if (key.isEmpty || active?.serverPubkey == key) return active;
    return _configForKey(key);
  }

  /// A saved computer with [serverPubkey], preferring one that is connected.
  ServerConfig? _configForKey(String serverPubkey) {
    final matches = _serverConfigs.where((c) => c.serverPubkey == serverPubkey);
    return matches
            .where((c) => _connMgr.statusOf(c.id) == ConnectionStatus.connected)
            .firstOrNull ??
        matches.firstOrNull;
  }

  /// Opens a new browser at [url] on [profile] for the active session,
  /// without the agent. Completes once the computer reports it running.
  Future<ActiveBrowserSession> startBrowserSession({
    String profile = 'default',
    required String url,
  }) {
    final serverId = activeSessionServerId;
    final sessionId = _activeSessionId;
    if (serverId == null || sessionId == null) {
      return Future.error(StateError('Open a session first.'));
    }
    return _sendBrowserRequest(serverId, profile, {
      'type': 'browser_session_start',
      'sessionId': sessionId,
      'profile': profile,
      'url': url,
    }, 'The browser did not open within a minute.');
  }

  /// Moves [browser] onto the saved profile [to]. The browser keeps its page.
  Future<ActiveBrowserSession> switchBrowserProfile(
    ActiveBrowserSession browser,
    String to,
  ) => _sendBrowserRequest(browser.serverId, browser.profile, {
    'type': 'browser_profile_switch',
    'profile': browser.profile,
    'to': to,
  }, 'The browser did not switch profiles within a minute.');

  /// Copies [browser]'s profile to a new profile [name] and moves the browser
  /// onto it. Other browsers on the old profile restart for the copy.
  Future<ActiveBrowserSession> saveBrowserProfileAs(
    ActiveBrowserSession browser,
    String name,
  ) => _sendBrowserRequest(browser.serverId, browser.profile, {
    'type': 'browser_profile_save',
    'profile': browser.profile,
    'name': name,
  }, 'The profile was not saved within a minute.');

  Future<ActiveBrowserSession> _sendBrowserRequest(
    String serverId,
    String profile,
    Map<String, Object> message,
    String timeoutMessage,
  ) {
    final requestId = 'browser-${++_browserRequestCount}';
    final request = _BrowserRequest(serverId, profile);
    _browserRequests[requestId] = request;
    if (!_connMgr.sendToServer(serverId, {
      ...message,
      'requestId': requestId,
    })) {
      _browserRequests.remove(requestId);
      return Future.error(StateError('The computer is not connected.'));
    }
    // Chrome can take a while to launch on a busy computer.
    return request.done.future.timeout(
      const Duration(seconds: 60),
      onTimeout: () {
        _browserRequests.remove(requestId);
        throw TimeoutException(timeoutMessage);
      },
    );
  }

  /// The pending request a browser state or error from [serverId] answers.
  /// Servers before browser profiles echo no request ID, so those match on
  /// the profile.
  Completer<ActiveBrowserSession>? _takeBrowserRequest(
    String? serverId,
    Map<String, dynamic> msg,
  ) {
    final requestId = msg['requestId'];
    final key = requestId is String
        ? requestId
        : _serversWithBrowserProfiles.contains(serverId)
        ? null
        : _browserRequests.entries
              .where(
                (entry) =>
                    entry.value.serverId == serverId &&
                    entry.value.profile == msg['profile'],
              )
              .firstOrNull
              ?.key;
    final done = _browserRequests.remove(key)?.done;
    return done == null || done.isCompleted ? null : done;
  }

  /// Closes the profile's browser on its computer. Sign-ins stay saved. The
  /// server answers with an inactive `browser_session_state` for every viewer.
  bool closeBrowserSession({required String profile, String? serverId}) {
    final message = {'type': 'browser_session_close', 'profile': profile};
    if (serverId != null && serverId.isNotEmpty) {
      return _connMgr.sendToServer(serverId, message);
    }
    return _sendToActiveSessionServer(message);
  }

  bool sendBrowserSessionInput({
    required String profile,
    required String action,
    String? serverId,
    double? x,
    double? y,
    String? text,
    String? key,
    double? deltaX,
    double? deltaY,
    String? url,
    String? phase,
    String? button,
    int? buttons,
    int? clickCount,
    int? modifiers,
    String? code,
    bool? repeat,
    String? tabId,
  }) {
    final message = <String, dynamic>{
      'type': 'browser_session_input',
      'profile': profile,
      'action': action,
      'x': ?x,
      'y': ?y,
      'text': ?text,
      'key': ?key,
      'deltaX': ?deltaX,
      'deltaY': ?deltaY,
      'url': ?url,
      'phase': ?phase,
      'button': ?button,
      'buttons': ?buttons,
      'clickCount': ?clickCount,
      'modifiers': ?modifiers,
      'code': ?code,
      'repeat': ?repeat,
      'tabId': ?tabId,
    };
    if (serverId != null && serverId.isNotEmpty) {
      return _connMgr.sendToServer(serverId, message);
    }
    return _sendToActiveSessionServer(message);
  }

  void _handleOutlookAuth(Map<String, dynamic> msg, [String? serverId]) {
    _closeLiveStreamsForParent(null);
    final authRequestId = msg['authRequestId'] as String? ?? '';
    if (authRequestId.isEmpty) return;

    _rememberAuthRequestRoute(authRequestId, msg, serverId);
    final startUrl = msg['startUrl'] as String?;
    final rawOrigins = msg['captureOrigins'];
    final captureOrigins = rawOrigins is List
        ? rawOrigins.whereType<String>().toList(growable: false)
        : <String>[];
    final directRequestId =
        msg['directRequestId'] as String? ??
        _pendingPrivateAuthChallengeRequestId('outlook_auth', serverId) ??
        '';
    if (directRequestId.isNotEmpty) {
      _completePrivateIntegrationAuthChallenge(
        directRequestId,
        integration: 'outlook-auth',
        authRequestId: authRequestId,
        startUrl: startUrl,
        captureOrigins: captureOrigins,
      );
      return;
    }
    _messages.add(
      ChatMessage.outlookAuth(
        authRequestId: authRequestId,
        startUrl: startUrl,
        captureOrigins: captureOrigins,
      ),
    );
    notifyListeners();
  }

  /// Submit outlook auth tokens as an answer (reuses the answer WebSocket flow)
  void submitOutlookAuth(String authRequestId, Map<String, String> answers) {
    // Mark the card as completed
    final idx = _messages.indexWhere(
      (m) =>
          m.type == MessageType.outlookAuth && m.authRequestId == authRequestId,
    );
    if (idx >= 0) {
      _messages[idx].answered = true;
    }
    _sendAuthAnswer(authRequestId, answers);
    notifyListeners();
  }

  void _handleOutlookAuthResult(Map<String, dynamic> msg) {
    final authRequestId = msg['authRequestId'] as String? ?? '';
    final isDirect = _directPrivateAuthRequestIds.remove(authRequestId);
    if (authRequestId.isNotEmpty) {
      _clearAuthRequestRoute(authRequestId);
    }
    final success = msg['success'] as bool? ?? false;
    final message =
        msg['message'] as String? ??
        (success ? 'Outlook auth completed' : 'Outlook auth failed');
    final directCompleter = _privateAuthOutcomeCompleters.remove(authRequestId);
    if (directCompleter != null || isDirect) {
      if (directCompleter != null && !directCompleter.isCompleted) {
        directCompleter.complete(
          PrivateIntegrationAuthOutcome(success: success, message: message),
        );
      }
      return;
    }
    _messages.add(
      ChatMessage(
        id: 'outlook_auth_result_${DateTime.now().microsecondsSinceEpoch}',
        sender: MessageSender.system,
        type: MessageType.taskNotification,
        timestamp: DateTime.now(),
        textContent: message,
        toolName: success ? 'outlook_auth_success' : 'outlook_auth_failure',
      ),
    );
    notifyListeners();
  }

  void _handleElicitationUrl(Map<String, dynamic> msg) {
    _closeLiveStreamsForParent(null);
    final questionId = msg['questionId'] as String? ?? '';
    final mcpServerName = msg['mcpServerName'] as String? ?? 'MCP Server';
    final message = msg['message'] as String? ?? '';
    final url = msg['url'] as String? ?? '';
    if (questionId.isEmpty || url.isEmpty) return;

    _messages.add(
      ChatMessage.elicitationUrl(
        questionId: questionId,
        mcpServerName: mcpServerName,
        message: message,
        url: url,
      ),
    );
    notifyListeners();
  }

  void _handleIBSAuth(Map<String, dynamic> msg, [String? serverId]) {
    _closeLiveStreamsForParent(null);
    final authRequestId = msg['authRequestId'] as String? ?? '';
    if (authRequestId.isEmpty) return;

    _rememberAuthRequestRoute(authRequestId, msg, serverId);
    final startUrl = msg['startUrl'] as String?;
    final rawOrigins = msg['captureOrigins'];
    final captureOrigins = rawOrigins is List
        ? rawOrigins.whereType<String>().toList(growable: false)
        : <String>[];
    final directRequestId =
        msg['directRequestId'] as String? ??
        _pendingPrivateAuthChallengeRequestId('ibs_auth', serverId) ??
        '';
    if (directRequestId.isNotEmpty) {
      _completePrivateIntegrationAuthChallenge(
        directRequestId,
        integration: 'ibs-auth',
        authRequestId: authRequestId,
        startUrl: startUrl,
        captureOrigins: captureOrigins,
      );
      return;
    }
    _messages.add(
      ChatMessage.ibsAuth(
        authRequestId: authRequestId,
        startUrl: startUrl,
        captureOrigins: captureOrigins,
      ),
    );
    notifyListeners();
  }

  /// Submit IBS auth cookies as an answer (reuses the answer WebSocket flow)
  void submitIBSAuth(String authRequestId, Map<String, String> answers) {
    // Submission is not success. Keep the card pending until the private
    // integration reports that its server-side validation completed.
    final idx = _messages.indexWhere(
      (m) => m.type == MessageType.ibsAuth && m.authRequestId == authRequestId,
    );
    if (idx >= 0) {
      _messages[idx].isPending = true;
    }
    _sendAuthAnswer(authRequestId, answers);
    notifyListeners();
  }

  void _handleIBSAuthResult(Map<String, dynamic> msg) {
    final authRequestId = msg['authRequestId'] as String? ?? '';
    final isDirect = _directPrivateAuthRequestIds.remove(authRequestId);
    if (authRequestId.isNotEmpty) {
      _clearAuthRequestRoute(authRequestId);
    }
    final success = msg['success'] as bool? ?? false;
    final message =
        msg['message'] as String? ??
        (success ? 'IBS auth completed' : 'IBS auth failed');
    final directCompleter = _privateAuthOutcomeCompleters.remove(authRequestId);
    if (directCompleter != null || isDirect) {
      if (directCompleter != null && !directCompleter.isCompleted) {
        directCompleter.complete(
          PrivateIntegrationAuthOutcome(success: success, message: message),
        );
      }
      return;
    }
    final idx = _messages.lastIndexWhere(
      (m) => m.type == MessageType.ibsAuth && m.authRequestId == authRequestId,
    );
    if (idx >= 0) {
      _messages[idx].isPending = false;
      _messages[idx].answered = true;
      _messages[idx].answers = {
        'status': success ? 'success' : 'failure',
        'message': message,
      };
    } else {
      _messages.add(
        ChatMessage(
          id: 'ibs_auth_result_${DateTime.now().microsecondsSinceEpoch}',
          sender: MessageSender.system,
          type: MessageType.taskNotification,
          timestamp: DateTime.now(),
          textContent: message,
          toolName: success ? 'ibs_auth_success' : 'ibs_auth_failure',
        ),
      );
    }
    notifyListeners();
  }

  Future<PrivateIntegrationAuthChallenge> requestPrivateIntegrationAuth({
    required String serverId,
    required String integration,
  }) {
    if (integration != 'outlook-auth' && integration != 'ibs-auth') {
      return Future.error('Unsupported private integration: $integration');
    }
    final requestId =
        'private_auth_${DateTime.now().microsecondsSinceEpoch}_${_historyRequestSequence++}';
    final completer = Completer<PrivateIntegrationAuthChallenge>();
    _privateAuthChallengeCompleters[requestId] = completer;
    _privateAuthChallengeRoutes[requestId] = (
      serverId: serverId,
      integration: integration,
    );
    final sent = _connMgr.sendToServer(serverId, {
      'type': 'private_integration_auth_request',
      'requestId': requestId,
      'integration': integration,
    });
    if (!sent) {
      _privateAuthChallengeCompleters.remove(requestId);
      _privateAuthChallengeRoutes.remove(requestId);
      return Future.error('Computer is not connected.');
    }
    return completer.future.timeout(
      const Duration(seconds: 30),
      onTimeout: () {
        _privateAuthChallengeCompleters.remove(requestId);
        _privateAuthChallengeRoutes.remove(requestId);
        final label = integration == 'ibs-auth' ? 'IBS' : 'Outlook';
        throw TimeoutException(
          'The selected computer did not return the $label sign-in page within 30 seconds.',
        );
      },
    );
  }

  String? _pendingPrivateAuthChallengeRequestId(String type, String? serverId) {
    final integration = switch (type) {
      'outlook_auth' => 'outlook-auth',
      'ibs_auth' => 'ibs-auth',
      _ => null,
    };
    if (integration == null) return null;
    for (final entry in _privateAuthChallengeRoutes.entries) {
      final route = entry.value;
      if (route.integration == integration &&
          (serverId == null || route.serverId == serverId)) {
        return entry.key;
      }
    }
    return null;
  }

  void _completePrivateIntegrationAuthChallenge(
    String directRequestId, {
    required String integration,
    required String authRequestId,
    required String? startUrl,
    required List<String> captureOrigins,
  }) {
    final completer = _privateAuthChallengeCompleters.remove(directRequestId);
    _privateAuthChallengeRoutes.remove(directRequestId);
    if (completer == null || completer.isCompleted) return;
    if (startUrl == null || startUrl.isEmpty || captureOrigins.isEmpty) {
      completer.completeError('The computer returned incomplete sign-in data.');
      return;
    }
    _directPrivateAuthRequestIds.add(authRequestId);
    completer.complete(
      PrivateIntegrationAuthChallenge(
        integration: integration,
        authRequestId: authRequestId,
        startUrl: startUrl,
        captureOrigins: captureOrigins,
      ),
    );
  }

  void _handlePrivateIntegrationAuthStartResult(Map<String, dynamic> msg) {
    if (msg['started'] == true) return;
    final requestId = msg['requestId'] as String? ?? '';
    final completer = _privateAuthChallengeCompleters.remove(requestId);
    _privateAuthChallengeRoutes.remove(requestId);
    if (completer != null && !completer.isCompleted) {
      completer.completeError(
        msg['error']?.toString() ?? 'Could not start private sign-in.',
      );
    }
  }

  Future<PrivateIntegrationAuthOutcome> completePrivateIntegrationAuth(
    PrivateIntegrationAuthChallenge challenge,
    Map<String, dynamic> result,
  ) {
    final completer = Completer<PrivateIntegrationAuthOutcome>();
    _privateAuthOutcomeCompleters[challenge.authRequestId] = completer;
    _sendAuthAnswer(challenge.authRequestId, {
      if (challenge.integration == 'ibs-auth')
        'cookies': jsonEncode(result)
      else
        'owaSession': jsonEncode(result),
    });
    return completer.future.timeout(
      const Duration(seconds: 75),
      onTimeout: () {
        _privateAuthOutcomeCompleters.remove(challenge.authRequestId);
        throw TimeoutException(
          'The selected computer did not finish validating the sign-in within 75 seconds.',
        );
      },
    );
  }

  void cancelPrivateIntegrationAuth(PrivateIntegrationAuthChallenge challenge) {
    _sendAuthAnswer(challenge.authRequestId, const {'cancelled': 'true'});
  }

  // Regex to match <task-notification>...</task-notification> blocks
  static final _taskNotifRegex = RegExp(
    r'<task-notification>\s*'
    r'<task-id>(.*?)</task-id>\s*'
    r'<output-file>(.*?)</output-file>\s*'
    r'<status>(.*?)</status>\s*'
    r'<summary>(.*?)</summary>\s*'
    r'</task-notification>',
    dotAll: true,
  );

  String _hierarchyStreamKey(Map<String, dynamic> msg) {
    final streamId = msg['streamId'] as String?;
    if (streamId != null && streamId.isNotEmpty) return 'stream:$streamId';
    final uuid = msg['uuid'] as String?;
    if (uuid != null && uuid.isNotEmpty) return 'uuid:$uuid';
    final parentToolUseId = msg['parentToolUseId'] as String?;
    if (parentToolUseId != null && parentToolUseId.isNotEmpty) {
      return 'parent:$parentToolUseId';
    }
    return 'main';
  }

  void _clearLiveMessageStreams() {
    _streamingMessagesByKey.clear();
    _thinkingMessagesByKey.clear();
    _assistantMessagesByStreamKey.clear();
    _thinkingMessagesByStreamKey.clear();
    _currentStreamingMessage = null;
    _currentStreamingStreamId = null;
    _closeThinkingMessage();
  }

  void _closeLiveStreamsForParent(String? parentToolUseId) {
    _streamingMessagesByKey.removeWhere(
      (_, message) => message.parentToolUseId == parentToolUseId,
    );
    _thinkingMessagesByKey.removeWhere((_, message) {
      final matches = message.parentToolUseId == parentToolUseId;
      if (matches) message.toolStreaming = false;
      return matches;
    });
    _assistantMessagesByStreamKey.removeWhere(
      (_, message) => message.parentToolUseId == parentToolUseId,
    );
    _thinkingMessagesByStreamKey.removeWhere((_, message) {
      final matches = message.parentToolUseId == parentToolUseId;
      if (matches) message.toolStreaming = false;
      return matches;
    });
    if (liveMessageMatchesParent(_currentStreamingMessage, parentToolUseId)) {
      _currentStreamingMessage = null;
      _currentStreamingStreamId = null;
    }
    if (liveMessageMatchesParent(_currentThinkingMessage, parentToolUseId)) {
      _currentThinkingMessage!.toolStreaming = false;
      _currentThinkingMessage = null;
    }
  }

  void _applyTurnCorrelation(
    ChatMessage message,
    Map<String, dynamic> payload,
  ) {
    final primary = payload['triggerUserMessageUuid']?.toString();
    if (primary != null && primary.isNotEmpty) {
      message.triggerUserMessageUuid = primary;
    }
    final rawAll = payload['triggerUserMessageUuids'];
    if (rawAll is List) {
      final all = rawAll
          .map((value) => value.toString())
          .where((value) => value.isNotEmpty)
          .toList(growable: false);
      if (all.isNotEmpty) message.triggerUserMessageUuids = all;
    }
  }

  void _handleTextMessage(Map<String, dynamic> msg) {
    if (msg['inlineImagesReady'] == true) {
      for (final message in _messages.reversed) {
        if (messageMatchesTranscriptPosition(message, msg)) {
          message.textContent =
              msg['content'] as String? ?? message.textContent;
          applyTranscriptPosition(message, msg);
          notifyListeners();
          break;
        }
      }
      return;
    }
    _processingSetAt = null; // server confirmed processing
    final content = msg['content'] as String? ?? '';
    final streamId = msg['streamId'] as String?;
    final isReplay = msg['replay'] == true;
    final isSnapshot = isReplay || msg['snapshot'] == true;
    final parentToolUseId = msg['parentToolUseId'] as String?;
    final streamKey = _hierarchyStreamKey(msg);
    final entryId = msg['entryId'] as String?;
    ChatMessage? positionedMessage;
    if (entryId != null && entryId.isNotEmpty) {
      for (final message in _messages.reversed) {
        if (messageMatchesTranscriptPosition(message, msg)) {
          positionedMessage = message;
          break;
        }
      }
    }

    final thinking = _thinkingMessagesByKey.remove(streamKey);
    if (thinking != null) thinking.toolStreaming = false;
    if (identical(_currentThinkingMessage, thinking)) {
      _currentThinkingMessage = null;
    }

    // Cumulative snapshots, including the final durable frame, must reconcile
    // with a bubble that was already created by deltas. A tool event can close
    // the stream maps before item/completed arrives; treating only retries as
    // snapshots creates a second full assistant bubble at that boundary.
    if (isSnapshot) {
      final existing =
          positionedMessage ??
          _streamingMessagesByKey[streamKey] ??
          _assistantMessagesByStreamKey[streamKey] ??
          _findReplayedAssistantMessage(
            content,
            parentToolUseId: parentToolUseId,
            incoming: msg,
          );
      if (existing != null) {
        existing.textContent = mergeLiveStreamContent(
          current: existing.textContent,
          incoming: content,
          isReplay: true,
          hasStreamId: streamId != null,
        );
        _streamingMessagesByKey[streamKey] = existing;
        _assistantMessagesByStreamKey[streamKey] = existing;
        existing.streamId = streamId;
        existing.messagePhase = msg['messagePhase'] as String?;
        _applyTurnCorrelation(existing, msg);
        applyTranscriptPosition(existing, msg);
        _currentStreamingMessage = existing;
        _currentStreamingStreamId = streamId;
        if (existing.textContent.trim().isNotEmpty &&
            !_hasLiveMessage(existing)) {
          _messages.add(existing);
        }
        notifyListeners();
        return;
      }
    }

    var streamMessage =
        positionedMessage ??
        _streamingMessagesByKey[streamKey] ??
        _assistantMessagesByStreamKey[streamKey];
    if (streamMessage != null && !_hasLiveMessage(streamMessage)) {
      final reconciled = _findReplayedAssistantMessage(
        content,
        parentToolUseId: parentToolUseId,
        incoming: msg,
      );
      if (reconciled != null) streamMessage = reconciled;
    }
    if (streamMessage == null) {
      streamMessage = ChatMessage.assistantText(msg['sessionId'] ?? '');
      _currentStreamingStreamId = streamId;
      // Forward SDK hierarchy fields
      streamMessage.parentToolUseId = parentToolUseId;
      streamMessage.uuid = msg['uuid'] as String?;
      _applyTurnCorrelation(streamMessage, msg);
      streamMessage.messagePhase = msg['messagePhase'] as String?;
      // Don't add to _messages yet — wait until there's visible content
    } else if (_currentStreamingStreamId == null && streamId != null) {
      _currentStreamingStreamId = streamId;
    }
    streamMessage.streamId = streamId;
    streamMessage.messagePhase = msg['messagePhase'] as String?;
    _applyTurnCorrelation(streamMessage, msg);
    applyTranscriptPosition(streamMessage, msg);
    _streamingMessagesByKey[streamKey] = streamMessage;
    _assistantMessagesByStreamKey[streamKey] = streamMessage;
    _currentStreamingMessage = streamMessage;

    streamMessage.textContent = mergeLiveStreamContent(
      current: streamMessage.textContent,
      incoming: content,
      isReplay: isSnapshot,
      hasStreamId: streamId != null,
    );

    // Extract task notifications and create notification messages
    final rawText = streamMessage.textContent;
    final notifMatches = _taskNotifRegex.allMatches(rawText).toList();
    if (notifMatches.isNotEmpty) {
      var cleaned = rawText;
      for (final match in notifMatches) {
        cleaned = cleaned.replaceFirst(match.group(0)!, '');
        final taskId = match.group(1)?.trim() ?? '';
        final status = match.group(3)?.trim() ?? '';
        final summary = match.group(4)?.trim() ?? '';
        // Add as a system notification message (avoid duplicates)
        final notifId = 'task_notif_$taskId';
        if (!_messages.any((m) => m.id == notifId)) {
          _messages.add(
            ChatMessage(
              id: notifId,
              sender: MessageSender.system,
              type: MessageType.taskNotification,
              timestamp: DateTime.now(),
              textContent: summary,
              toolName: status, // reuse toolName to store status
              parentToolUseId: parentToolUseId,
            ),
          );
        }
      }
      streamMessage.textContent = cleaned;
    }

    // Strip system-reminder blocks
    streamMessage.textContent = streamMessage.textContent.replaceAll(
      systemNoiseRegex,
      '',
    );

    // Only add to the message list once there's visible content
    if (streamMessage.textContent.trim().isNotEmpty &&
        !_hasLiveMessage(streamMessage)) {
      _messages.add(streamMessage);
    }

    notifyListeners();
  }

  /// Whether [message] is in the transcript. Searches from the end because
  /// a streaming message is almost always one of the last rows, which keeps
  /// the check off the full transcript on every delta.
  bool _hasLiveMessage(ChatMessage message) {
    for (var i = _messages.length - 1; i >= 0; i--) {
      if (identical(_messages[i], message)) return true;
    }
    return false;
  }

  void _closeThinkingMessage() {
    if (_currentThinkingMessage != null) {
      _currentThinkingMessage!.toolStreaming = false;
      _thinkingMessagesByKey.removeWhere(
        (_, message) => identical(message, _currentThinkingMessage),
      );
      _currentThinkingMessage = null;
    }
  }

  /// Live progress for redacted extended thinking. The server sends these
  /// instead of `thinking` messages when the API withholds the reasoning text,
  /// so this is the only way to show that the model is working rather than
  /// stalled. Reuses the live thinking card if one exists so text and token
  /// count never render as two separate bubbles.
  void _handleThinkingTokens(Map<String, dynamic> msg) {
    if (!_isProcessing) return;
    _processingSetAt = null; // server confirmed processing
    final tokens = (msg['estimatedTokens'] as num?)?.toInt() ?? 0;
    if (tokens <= 0) return;

    var thinkingMessage = _currentThinkingMessage;
    if (thinkingMessage == null) {
      thinkingMessage = ChatMessage.thinking();
      thinkingMessage.uuid = msg['uuid'] as String?;
      _messages.add(thinkingMessage);
      _currentThinkingMessage = thinkingMessage;
    }
    _applyTurnCorrelation(thinkingMessage, msg);
    thinkingMessage.thinkingTokens = tokens;
    thinkingMessage.toolStreaming = true;
    notifyListeners();
  }

  void _handleThinkingMessage(Map<String, dynamic> msg) {
    _processingSetAt = null; // server confirmed processing
    final content = msg['content'] as String? ?? '';
    final isReplay = msg['replay'] == true;
    final isSnapshot = isReplay || msg['snapshot'] == true;
    final isFinalSnapshot = msg['finalSnapshot'] == true;
    final thinkingTokens = (msg['thinkingTokens'] as num?)?.toInt() ?? 0;
    final thinkingDurationMs =
        (msg['thinkingDurationMs'] as num?)?.toInt() ?? 0;
    final parentToolUseId = msg['parentToolUseId'] as String?;
    final streamKey = _hierarchyStreamKey(msg);
    final entryId = msg['entryId'] as String?;
    ChatMessage? positionedMessage;
    if (entryId != null && entryId.isNotEmpty) {
      for (final message in _messages.reversed) {
        if (messageMatchesTranscriptPosition(message, msg)) {
          positionedMessage = message;
          break;
        }
      }
    }
    if (isReplay) {
      final existing =
          positionedMessage ??
          _thinkingMessagesByKey[streamKey] ??
          _thinkingMessagesByStreamKey[streamKey] ??
          _findReplayedThinkingMessage(
            content,
            parentToolUseId: parentToolUseId,
            incoming: msg,
          );
      if (existing != null) {
        existing.textContent = content;
        if (thinkingTokens > 0) existing.thinkingTokens = thinkingTokens;
        if (thinkingDurationMs > 0) {
          existing.thinkingDurationMs = thinkingDurationMs;
        }
        existing.toolStreaming = !isFinalSnapshot;
        _thinkingMessagesByKey[streamKey] = existing;
        _thinkingMessagesByStreamKey[streamKey] = existing;
        existing.streamId = msg['streamId'] as String?;
        _applyTurnCorrelation(existing, msg);
        applyTranscriptPosition(existing, msg);
        _currentThinkingMessage = existing;
        notifyListeners();
        return;
      }
    }
    var thinkingMessage =
        positionedMessage ??
        _thinkingMessagesByKey[streamKey] ??
        _thinkingMessagesByStreamKey[streamKey];
    // Adopt a token-only card from _handleThinkingTokens rather than stacking a
    // second bubble next to it once real thinking text starts arriving.
    if (thinkingMessage == null &&
        _currentThinkingMessage != null &&
        _currentThinkingMessage!.textContent.isEmpty) {
      thinkingMessage = _currentThinkingMessage;
    }
    if (thinkingMessage == null) {
      thinkingMessage = ChatMessage.thinking();
      thinkingMessage.parentToolUseId = parentToolUseId;
      thinkingMessage.uuid = msg['uuid'] as String?;
      _applyTurnCorrelation(thinkingMessage, msg);
      _messages.add(thinkingMessage);
    }
    thinkingMessage.streamId = msg['streamId'] as String?;
    _applyTurnCorrelation(thinkingMessage, msg);
    applyTranscriptPosition(thinkingMessage, msg);
    _thinkingMessagesByKey[streamKey] = thinkingMessage;
    _thinkingMessagesByStreamKey[streamKey] = thinkingMessage;
    thinkingMessage.textContent = isSnapshot
        ? content
        : thinkingMessage.textContent + content;
    if (thinkingTokens > 0) thinkingMessage.thinkingTokens = thinkingTokens;
    if (thinkingDurationMs > 0) {
      thinkingMessage.thinkingDurationMs = thinkingDurationMs;
    }
    thinkingMessage.toolStreaming = !isFinalSnapshot;
    _currentThinkingMessage = thinkingMessage;
    notifyListeners();
  }

  void _handleToolCall(Map<String, dynamic> msg) {
    _processingSetAt = null; // server confirmed processing

    final tool = normalizeSocketAgentToolName(
      msg['tool']?.toString() ?? 'Unknown',
    );
    final rawInput = msg['input'];
    final input = rawInput is Map
        ? Map<String, dynamic>.fromEntries(
            rawInput.entries.map(
              (entry) => MapEntry(entry.key.toString(), entry.value),
            ),
          )
        : <String, dynamic>{};

    // Enrich TaskOutput with the original task's description
    if (tool == 'TaskOutput') {
      final taskId = input['task_id'] as String?;
      if (taskId != null) {
        // Find the original backgrounded Bash command by matching task_id in output
        for (final m in _messages.reversed) {
          if (m.type == MessageType.toolCall &&
              m.isBackgrounded &&
              m.toolUseId == taskId) {
            final desc = m.toolInput?['description'] as String?;
            if (desc != null) input['_taskDescription'] = desc;
            break;
          }
        }
      }
    }

    final toolUseId = msg['toolUseId']?.toString() ?? '';
    final diagnosticItemType = input['itemType']?.toString() ?? '';
    if (tool == 'CodexItem' &&
        input['_codexItemType'] == 'unrecognized' &&
        (diagnosticItemType == 'agentMessage' ||
            diagnosticItemType == 'plan')) {
      if (toolUseId.isNotEmpty) {
        _toolEventReconciler.discard(toolUseId);
        _suppressedToolUseIds.add(toolUseId);
      }
      return;
    }
    final subagentType = input['subagent_type']?.toString() ?? '';
    final isSubagentTool =
        (tool == 'Task' || tool == 'Agent') &&
        !_codexAgentControlTypes.contains(subagentType);
    if (tool == 'HtmlPlan') {
      if (toolUseId.isNotEmpty) {
        _toolEventReconciler.discard(toolUseId);
        _suppressedToolUseIds.add(toolUseId);
      }
      return;
    }
    if (tool.endsWith('RequestSecureInput')) {
      if (toolUseId.isNotEmpty) {
        _toolEventReconciler.discard(toolUseId);
        _suppressedToolUseIds.add(toolUseId);
      }
      return;
    }
    if (tool == 'NotifyUser') {
      if (toolUseId.isNotEmpty) {
        _toolEventReconciler.discard(toolUseId);
        _suppressedToolUseIds.add(toolUseId);
      }
      return;
    }
    var syntheticSendFileIndex = -1;
    var syntheticSpeakIndex = -1;
    if (tool == 'SendFile') {
      final filePath = input['file_path']?.toString() ?? '';
      if (filePath.isNotEmpty) {
        syntheticSendFileIndex = _messages.lastIndexWhere(
          (message) =>
              message.type == MessageType.toolCall &&
              message.toolName == 'SendFile' &&
              message.toolUseId?.startsWith('file_') == true &&
              message.toolInput?['file_path'] == filePath,
        );
        if (syntheticSendFileIndex >= 0) {
          mergeSendFileTransportMetadata(
            input,
            _messages[syntheticSendFileIndex].toolInput,
          );
        }
      }
    }
    if (tool == 'Speak') {
      final text = input['text']?.toString() ?? '';
      if (text.isNotEmpty) {
        syntheticSpeakIndex = _messages.lastIndexWhere(
          (message) => isSyntheticSpeakCard(message, text),
        );
      }
    }
    var toolMsg = ChatMessage.toolCall(
      tool: tool,
      input: input,
      toolUseId: toolUseId,
    );
    toolMsg.toolStreaming = true; // tool is actively running
    toolMsg.parentToolUseId = msg['parentToolUseId']?.toString();
    toolMsg.uuid = msg['uuid']?.toString();
    applyTranscriptPosition(toolMsg, msg);
    final entryId = msg['entryId'] as String?;
    var existingIndex = entryId == null || entryId.isEmpty
        ? -1
        : _messages.lastIndexWhere(
            (message) => messageMatchesTranscriptPosition(message, msg),
          );
    if (existingIndex < 0 && toolUseId.isNotEmpty) {
      existingIndex = _messages.lastIndexWhere(
        (message) =>
            message.type == MessageType.toolCall &&
            message.toolUseId == toolUseId,
      );
    }
    final syntheticCardIndex = syntheticSendFileIndex >= 0
        ? syntheticSendFileIndex
        : syntheticSpeakIndex;
    final replacesSyntheticCard = existingIndex < 0 && syntheticCardIndex >= 0;
    if (replacesSyntheticCard) {
      existingIndex = syntheticCardIndex;
    }
    final isReplay = msg['replay'] == true;
    final materializeInTranscript = isSubagentTool
        ? shouldMaterializeSubagentReplayInTranscript(
            isReplay: isReplay,
            hasExistingCard: existingIndex >= 0,
          )
        : shouldMaterializeToolReplayInTranscript(
            isReplay: isReplay,
            hasExistingCard: existingIndex >= 0,
            sessionActive: _isProcessing,
          );
    // Retransmission is the same transcript event. Only a genuinely new tool
    // call closes the preceding assistant stream.
    if (existingIndex < 0 && materializeInTranscript) {
      _closeLiveStreamsForParent(msg['parentToolUseId']?.toString());
    }
    if (existingIndex >= 0) {
      final existing = _messages[existingIndex];
      if (replacesSyntheticCard ||
          shouldReplaceToolCardMetadata(
            existingName: existing.toolName,
            existingInput: existing.toolInput,
            incomingName: tool,
            incomingInput: input,
          )) {
        toolMsg.toolOutput = existing.toolOutput;
        toolMsg.toolStreaming = existing.toolStreaming;
        toolMsg.parentToolUseId ??= existing.parentToolUseId;
        toolMsg.uuid ??= existing.uuid;
        _messages[existingIndex] = toolMsg;
      } else {
        toolMsg = existing;
        applyTranscriptPosition(toolMsg, msg);
        // History settles unfinished calls with empty output, then a resume
        // status marks the live one streaming. Its replay must not undo that.
        toolMsg.toolStreaming =
            toolMsg.toolOutput == null || toolMsg.toolStreaming;
        toolMsg.parentToolUseId ??= msg['parentToolUseId']?.toString();
        toolMsg.uuid ??= msg['uuid']?.toString();
      }
    }
    final pendingResult = _toolEventReconciler.takeResult(toolUseId);
    final pendingStream = _toolEventReconciler.takeStream(toolUseId);
    if (pendingResult != null) {
      toolMsg.toolOutput = pendingResult.output;
      toolMsg.fullOutputBytes = pendingResult.fullOutputBytes;
      if (pendingResult.subagentStatus != null) {
        toolMsg.toolInput?['_task_status'] = subagentDisplayStatus(
          pendingResult.subagentStatus,
        );
      }
      toolMsg.toolStreaming = pendingResult.backgroundPending;
      toolMsg.isBackgrounded = pendingResult.backgroundPending;
      if (pendingResult.backgroundPending) {
        // Until task_started supplies Claude's durable task id, use the tool
        // id as the card's liveness key so the root result cannot settle it.
        toolMsg.backgroundTaskId ??= toolUseId;
      }
      toolMsg.parentToolUseId ??= pendingResult.parentToolUseId;
    } else if (pendingStream != null) {
      toolMsg.toolOutput = pendingStream.output;
      toolMsg.toolStreaming = !pendingStream.done;
    }
    if (existingIndex < 0 && materializeInTranscript) {
      _messages.add(toolMsg);
    }
    // A reliable-delivery replay can arrive after the turn's result/idle
    // event. Do not resurrect a spinner for work the server says is over.
    if (!_isProcessing &&
        !toolMsg.isBackgrounded &&
        !(isSubagentTool && isReplay)) {
      toolMsg.toolOutput ??= '';
      toolMsg.toolStreaming = false;
    }

    // Track Task/Agent tool calls as subagent tasks
    if (isSubagentTool) {
      final desc = input['description'] as String? ?? 'Sub agent task';
      final previous = _subagentTasks[toolUseId];
      final inferredStatus =
          isReplay && isActiveSubagentStatus(previous?['status'])
          ? previous!['status']
          : toolMsg.toolStreaming
          ? 'running'
          : (toolMsg.toolInput?['_task_status'] ?? 'completed');
      _subagentTasks[toolUseId] = mergeSubagentTaskState(previous, {
        'description': desc,
        'prompt': input['prompt'] as String? ?? '',
        'subagentType': subagentType,
        'status': inferredStatus,
        'toolUseId': toolUseId,
        if (previous?['source'] == null && _activeSessionBackend != null)
          'source': _activeSessionBackend,
        if (toolMsg.isBackgrounded) 'taskId': toolMsg.backgroundTaskId,
        if (toolMsg.isBackgrounded) 'isBackgrounded': true,
        if (input['agentId'] != null) 'agentId': input['agentId'],
        if (input['agentPath'] != null) 'agentPath': input['agentPath'],
        if (input['model'] != null) 'model': input['model'],
        if (input['reasoningEffort'] != null)
          'reasoningEffort': input['reasoningEffort'],
        if (toolMsg.parentToolUseId != null)
          'parentToolUseId': toolMsg.parentToolUseId,
      });
    }
    notifyListeners();
  }

  void _handleToolResult(Map<String, dynamic> msg) {
    final toolUseId = msg['toolUseId'] as String? ?? '';
    final output = msg['output'] as String? ?? '';
    final backgroundPending = msg['backgroundPending'] == true;
    final fullOutputBytes = (msg['fullOutputBytes'] as num?)?.toInt();

    if (_suppressedToolUseIds.remove(toolUseId)) return;

    // Skip TodoWrite boilerplate results
    if (output.startsWith('Todos have been modified successfully')) return;

    final toolCallIdx = _messages.lastIndexWhere(
      (m) => m.type == MessageType.toolCall && m.toolUseId == toolUseId,
    );

    if (toolCallIdx >= 0) {
      _messages[toolCallIdx].toolOutput = output;
      _messages[toolCallIdx].fullOutputBytes = fullOutputBytes;
      _messages[toolCallIdx].toolStreaming = backgroundPending;
      _messages[toolCallIdx].isBackgrounded = backgroundPending;
      if (backgroundPending) {
        _messages[toolCallIdx].backgroundTaskId ??= toolUseId;
      }

      // An async Agent tool result is a launch acknowledgement. The
      // task_notification/background snapshot owns terminal completion.
      if (_subagentTasks.containsKey(toolUseId)) {
        _subagentTasks[toolUseId]!['status'] = backgroundPending
            ? 'running'
            : subagentDisplayStatus(msg['subagentStatus']);
        if (msg['subagentStatus'] != null) {
          _messages[toolCallIdx].toolInput?['_task_status'] =
              subagentDisplayStatus(msg['subagentStatus']);
          _subagentTasks[toolUseId]!['terminalStatus'] = msg['subagentStatus'];
        }
        _subagentTasks[toolUseId]!['isBackgrounded'] = backgroundPending;
        if (backgroundPending) {
          _subagentTasks[toolUseId]!['taskId'] ??= toolUseId;
        }
      }
    } else if (toolUseId.isNotEmpty && output.trim().isNotEmpty) {
      _toolEventReconciler.bufferResult(
        toolUseId,
        output,
        subagentStatus: msg['subagentStatus'] as String?,
        parentToolUseId: msg['parentToolUseId'] as String?,
        backgroundPending: backgroundPending,
        fullOutputBytes: fullOutputBytes,
      );
    }
    notifyListeners();
  }

  /// Asks the server for a command's stored full output; see [ChatMessage.fullOutputBytes].
  void requestFullOutput(ChatMessage message) {
    final sessionId = _activeSessionId;
    final toolUseId = message.toolUseId;
    if (sessionId == null || toolUseId == null || message.fullOutputLoading) {
      return;
    }
    message.fullOutputLoading = true;
    _ws.send({
      'type': 'get_full_output',
      'sessionId': sessionId,
      'toolUseId': toolUseId,
    });
    notifyListeners();
  }

  void _handleFullOutput(Map<String, dynamic> msg) {
    if (msg['sessionId'] != _activeSessionId) return;
    final toolUseId = msg['toolUseId'] as String?;
    final idx = _messages.lastIndexWhere(
      (m) => m.type == MessageType.toolCall && m.toolUseId == toolUseId,
    );
    if (idx < 0) return;
    _messages[idx].fullOutputLoading = false;
    // An empty string marks a request that found nothing stored.
    _messages[idx].fullOutput = msg['content'] as String? ?? '';
    notifyListeners();
  }

  /// Handle streaming tool result chunk (progressive output rendering)
  void _handleToolResultChunk(Map<String, dynamic> msg) {
    final toolUseId = msg['toolUseId'] as String? ?? '';
    final content = msg['content'] as String? ?? '';
    final done = msg['done'] == true;
    final chunkIndex = msg['chunkIndex'] as int? ?? 0;
    final fullOutputBytes = (msg['fullOutputBytes'] as num?)?.toInt();

    final toolCallIdx = _messages.lastIndexWhere(
      (m) => m.type == MessageType.toolCall && m.toolUseId == toolUseId,
    );

    if (toolCallIdx >= 0) {
      if (_messages[toolCallIdx].isBackgrounded) return;
      // First chunk: clear any stderr output that accumulated while tool was running
      if (chunkIndex == 0) {
        _messages[toolCallIdx].toolOutput = '';
      }
      _messages[toolCallIdx].toolOutput =
          (_messages[toolCallIdx].toolOutput ?? '') + content;
      _messages[toolCallIdx].toolStreaming = !done;
      if (done) _messages[toolCallIdx].fullOutputBytes = fullOutputBytes;

      // Mark subagent task as completed when final chunk arrives
      if (done && _subagentTasks.containsKey(toolUseId)) {
        _subagentTasks[toolUseId]!['status'] = 'completed';
      }
    } else if (toolUseId.isNotEmpty && content.isNotEmpty) {
      _toolEventReconciler.bufferChunk(
        toolUseId,
        content,
        chunkIndex: chunkIndex,
        done: done,
      );
    }
    notifyListeners();
  }

  /// Handle tool_image — attach inline image data to matching tool_call message
  void _handleToolImage(Map<String, dynamic> msg) {
    final toolUseId = msg['toolUseId'] as String? ?? '';
    final imageData = msg['imageData'] as String? ?? '';
    final mimeType = msg['mimeType'] as String? ?? 'image/png';
    final filePath = msg['filePath'] as String? ?? '';

    if (imageData.isEmpty) return;

    final idx = _messages.lastIndexWhere(
      (m) => m.type == MessageType.toolCall && m.toolUseId == toolUseId,
    );
    if (idx >= 0) {
      _messages[idx].toolImageData = imageData;
      _messages[idx].toolImageMimeType = mimeType;
      _messages[idx].toolImageFilePath = filePath;
      notifyListeners();
    }
  }

  void _handleCodexPlan(Map<String, dynamic> msg) {
    final turnId = msg['turnId'] as String? ?? '';
    final explanation = msg['explanation'] as String? ?? '';
    final rawSteps = msg['plan'] as List? ?? const [];
    final steps = rawSteps
        .whereType<Map>()
        .map((step) => Map<String, dynamic>.from(step))
        .toList();
    if (steps.isEmpty && explanation.trim().isEmpty) return;

    final planMessage = ChatMessage.codexPlan(
      turnId: turnId,
      explanation: explanation,
      steps: steps,
    );
    final idx = _messages.lastIndexWhere(
      (m) => m.type == MessageType.codexPlan && m.toolUseId == turnId,
    );
    if (idx >= 0) {
      _messages[idx] = planMessage;
    } else {
      _messages.add(planMessage);
    }
    notifyListeners();
  }

  /// Handle tool progress (elapsed time while tool runs)
  void _handleToolProgress(Map<String, dynamic> msg) {
    final toolUseId = msg['toolUseId'] as String? ?? '';
    final elapsed = (msg['elapsedSeconds'] as num?)?.toDouble() ?? 0.0;

    final toolCallIdx = _messages.lastIndexWhere(
      (m) => m.type == MessageType.toolCall && m.toolUseId == toolUseId,
    );

    if (toolCallIdx >= 0) {
      _messages[toolCallIdx].toolElapsedSeconds = elapsed;
      // Ensure tool is marked as streaming (defensive fix for reconnects)
      if (!_messages[toolCallIdx].toolStreaming) {
        _messages[toolCallIdx].toolStreaming = true;
      }
      notifyListeners();
    }
  }

  void _handleHistoryRetraction(Map<String, dynamic> msg, String? serverId) {
    final uuids =
        (msg['uuids'] as List?)
            ?.map((uuid) => uuid.toString())
            .where((uuid) => uuid.isNotEmpty)
            .toSet() ??
        <String>{};
    if (uuids.isEmpty) return;

    bool isRetracted(ChatMessage message) =>
        message.uuid != null && uuids.contains(message.uuid);
    _messages.removeWhere(isRetracted);
    _streamingMessagesByKey.removeWhere((_, message) => isRetracted(message));
    _thinkingMessagesByKey.removeWhere((_, message) => isRetracted(message));
    _assistantMessagesByStreamKey.removeWhere(
      (_, message) => isRetracted(message),
    );
    _thinkingMessagesByStreamKey.removeWhere(
      (_, message) => isRetracted(message),
    );
    if (_currentStreamingMessage != null &&
        isRetracted(_currentStreamingMessage!)) {
      _currentStreamingMessage = null;
      _currentStreamingStreamId = null;
    }
    if (_currentThinkingMessage != null &&
        isRetracted(_currentThinkingMessage!)) {
      _currentThinkingMessage = null;
    }

    final sessionId = msg['sessionId'] as String?;
    final ownerServerId = serverId ?? _activeSessionServerId;
    if (sessionId != null && ownerServerId != null) {
      unawaited(_transcriptCache.invalidate(ownerServerId, sessionId));
    }
    notifyListeners();
  }

  /// Handle streaming bash output — append to the targeted or most recent running tool card
  void _handleToolStderr(Map<String, dynamic> msg) {
    final content = msg['content'] as String? ?? '';
    if (content.isEmpty) return;
    final targetToolUseId = msg['toolUseId'] as String?;

    // If toolUseId specified, route directly to that card (background tasks)
    if (targetToolUseId != null && targetToolUseId.isNotEmpty) {
      for (int i = _messages.length - 1; i >= 0; i--) {
        final m = _messages[i];
        if (m.type == MessageType.toolCall && m.toolUseId == targetToolUseId) {
          m.toolOutput = (m.toolOutput ?? '') + content;
          m.toolStreaming = true;
          notifyListeners();
          return;
        }
      }
    }

    // Find the most recent tool_call that is still streaming (no tool_result yet)
    for (int i = _messages.length - 1; i >= 0; i--) {
      final m = _messages[i];
      if (m.type == MessageType.toolCall) {
        // Check if a tool_result exists for this tool call
        final hasResult = _messages.any(
          (r) => r.type == MessageType.toolResult && r.toolUseId == m.toolUseId,
        );
        if (!hasResult) {
          m.toolOutput = (m.toolOutput ?? '') + content;
          m.toolStreaming = true;
          notifyListeners();
          return;
        }
      }
    }
  }

  /// The pane's one-line label for a Bash card: its description, else the
  /// first command before any && or ;.
  String _bashSummaryFromCard(ChatMessage card) {
    final desc = card.toolInput?['description'] as String?;
    if (desc != null && desc.isNotEmpty) return desc;
    final cmd = card.toolInput?['command'] as String?;
    if (cmd != null && cmd.isNotEmpty) {
      return cmd.split(RegExp(r'\s*&&\s*|\s*;\s*')).first;
    }
    return 'Bash command (backgrounded)';
  }

  /// Handle bash command moved to background (timeout)
  void _handleBashBackgrounded(Map<String, dynamic> msg) {
    final toolUseId = msg['toolUseId'] as String? ?? '';
    final taskId = msg['taskId'] as String? ?? '';

    // Find the tool card and extract command info, then mark as backgrounded
    String summary = 'Bash command (backgrounded)';
    final card = _toolCardFor(toolUseId);
    if (card != null) {
      card.isBackgrounded = true;
      card.backgroundTaskId = taskId;
      card.toolStreaming = true; // keep streaming
      summary = _bashSummaryFromCard(card);
    }

    // Add to background tasks bar
    _backgroundTasks[taskId] = {
      'status': 'running',
      'summary': summary,
      'originToolUseId': toolUseId,
    };
    notifyListeners();
  }

  void _handleQuestion(Map<String, dynamic> msg) {
    _closeLiveStreamsForParent(msg['parentToolUseId'] as String?);

    final questionId = msg['questionId'] as String? ?? '';

    // Deduplicate reconnect/replay frames. Completion is monotonic: a delayed
    // pending question must never revive a card the user already answered.
    final existingIdx = _messages.indexWhere(
      (m) => m.questionId == questionId && m.type == MessageType.question,
    );
    if (existingIdx >= 0) {
      if (!_messages[existingIdx].answered) {
        _messages[existingIdx].toolInput?['status'] = 'pending';
      }
      applyTranscriptPosition(_messages[existingIdx], msg);
      notifyListeners();
      return;
    }

    final rawQuestions = msg['questions'] as List? ?? [];
    final questions = rawQuestions
        .map((q) => QuestionItem.fromJson(q as Map<String, dynamic>))
        .toList();

    // Extract email preview if present
    Map<String, String>? emailPreview;
    if (msg['emailPreview'] != null) {
      final ep = msg['emailPreview'] as Map<String, dynamic>;
      emailPreview = {
        'to': ep['to'] as String? ?? '',
        'subject': ep['subject'] as String? ?? '',
        'body': ep['body'] as String? ?? '',
        if (ep['cc'] != null) 'cc': ep['cc'] as String,
        if (ep['attachment'] != null) 'attachment': ep['attachment'] as String,
        if (ep['scheduledTime'] != null)
          'scheduledTime': ep['scheduledTime'] as String,
      };
    }

    final questionMessage = ChatMessage.question(
      questionId: questionId,
      questions: questions,
      emailPreview: emailPreview,
      asyncQuestion: msg['asyncQuestion'] == true,
    );
    applyTranscriptPosition(questionMessage, msg);
    _messages.add(questionMessage);
    notifyListeners();
  }

  void _handleSecureInputRequest(Map<String, dynamic> msg) {
    _closeLiveStreamsForParent(msg['parentToolUseId'] as String?);
    final requestId = msg['requestId'] as String? ?? '';
    if (requestId.isEmpty) return;
    final existingIdx = _messages.indexWhere(
      (m) => m.type == MessageType.secureInput && m.questionId == requestId,
    );
    if (existingIdx >= 0) {
      if (!_messages[existingIdx].answered) {
        _messages[existingIdx].toolInput?['status'] = 'pending';
      }
      applyTranscriptPosition(_messages[existingIdx], msg);
      refreshSecretInventory();
      notifyListeners();
      return;
    }
    final label = msg['label'] as String? ?? 'Secret';
    final reason = msg['reason'] as String? ?? '';
    final envHint = msg['envHint'] as String? ?? '';
    final scope = msg['scope'] as String? ?? 'session';
    final secureMessage = ChatMessage.secureInput(
      requestId: requestId,
      label: label,
      reason: reason,
      envHint: envHint,
      scope: scope,
    );
    applyTranscriptPosition(secureMessage, msg);
    _messages.add(secureMessage);
    refreshSecretInventory();
    notifyListeners();
  }

  void _handleSecureInputSaved(Map<String, dynamic> msg) {
    final requestId = msg['requestId'] as String? ?? '';
    final label = msg['label'] as String? ?? 'Secret';
    final filePath = msg['filePath'] as String? ?? '';
    if (requestId.isNotEmpty) {
      final idx = _messages.indexWhere(
        (m) => m.type == MessageType.secureInput && m.questionId == requestId,
      );
      if (idx >= 0) {
        _messages[idx].answered = true;
        _messages[idx].toolInput?['status'] = 'saved';
      }
    }
    _messages.add(
      ChatMessage(
        id: 'secure_saved_${DateTime.now().microsecondsSinceEpoch}',
        sender: MessageSender.system,
        type: MessageType.taskNotification,
        timestamp: DateTime.now(),
        textContent: filePath.isNotEmpty
            ? 'Secure input saved: $label\n$filePath'
            : 'Secure input saved: $label',
        toolName: 'secure_input_saved',
      ),
    );
    notifyListeners();
  }

  void _handleSecureInputCancelled(Map<String, dynamic> msg) {
    final requestId = msg['requestId'] as String? ?? '';
    final idx = _messages.indexWhere(
      (m) => m.type == MessageType.secureInput && m.questionId == requestId,
    );
    if (idx >= 0) {
      _messages[idx].answered = true;
      _messages[idx].toolInput?['status'] = 'cancelled';
      notifyListeners();
    }
  }

  void _handleSecretInventory(Map<String, dynamic> msg, String? serverId) {
    if (serverId == null ||
        !_secretInventoryRequestTracker.accept(
          serverId: serverId,
          requestId: msg['requestId'] as String?,
          sessionId: msg['sessionId'] as String?,
        )) {
      return;
    }
    _secretInventory = (msg['secrets'] as List? ?? const [])
        .whereType<Map>()
        .map(
          (entry) => SecretMetadata.fromJson(Map<String, dynamic>.from(entry)),
        )
        .where((entry) => entry.secretId.isNotEmpty)
        .toList();
    _secretInventoryLoading = false;
    _secretInventoryError = null;
    notifyListeners();
  }

  void _handleSecretOperationResult(Map<String, dynamic> msg) {
    final requestId = msg['requestId'] as String? ?? '';
    final ok = msg['ok'] == true;
    final error = msg['error'] as String? ?? 'Secret operation failed';
    final writeCompleter = _secretWriteCompleters.remove(requestId);
    if (writeCompleter != null && !writeCompleter.isCompleted) {
      if (ok && msg['secret'] is Map) {
        writeCompleter.complete(
          SecretMetadata.fromJson(
            Map<String, dynamic>.from(msg['secret'] as Map),
          ),
        );
      } else {
        writeCompleter.completeError(SecretOperationError(error));
      }
    }
    final deleteCompleter = _secretDeleteCompleters.remove(requestId);
    if (deleteCompleter != null && !deleteCompleter.isCompleted) {
      if (ok) {
        deleteCompleter.complete();
      } else {
        deleteCompleter.completeError(SecretOperationError(error));
      }
    }
    refreshSecretInventory();
  }

  void _handleHtmlPlan(Map<String, dynamic> msg) {
    final plan = HtmlPlan.fromJson(msg);
    if (plan.planId.isEmpty || plan.html.isEmpty) return;
    final existingPlan = _htmlPlans.indexWhere(
      (item) => item.planId == plan.planId,
    );
    if (existingPlan >= 0) {
      _htmlPlans[existingPlan] = plan;
    } else {
      _htmlPlans.insert(0, plan);
    }
    final card = ChatMessage.htmlPlan(plan.toJson());
    applyTranscriptPosition(card, msg);
    final existingCard = _messages.indexWhere(
      (message) =>
          message.type == MessageType.htmlPlan &&
          message.toolUseId == plan.planId,
    );
    if (existingCard >= 0) {
      _messages[existingCard] = card;
    } else {
      _closeLiveStreamsForParent(null);
      _messages.add(card);
    }
    notifyListeners();
  }

  void _handleHtmlPlanList(Map<String, dynamic> msg) {
    final requestId = msg['requestId'] as String?;
    if (_htmlPlanListRequestId != null && requestId != _htmlPlanListRequestId) {
      return;
    }
    final sessionId = msg['sessionId'] as String? ?? '';
    if (_activeSessionId != null && sessionId != _activeSessionId) return;
    _htmlPlanListTimeout?.cancel();
    _htmlPlanListTimeout = null;
    _htmlPlanListRequestId = null;
    _htmlPlans = (msg['plans'] as List? ?? const [])
        .whereType<Map>()
        .map((entry) => HtmlPlan.fromJson(Map<String, dynamic>.from(entry)))
        .where((entry) => entry.planId.isNotEmpty)
        .toList();
    _htmlPlansLoading = false;
    _htmlPlansError = null;
    notifyListeners();
  }

  void _handleHtmlPlanOperationResult(Map<String, dynamic> msg) {
    final requestId = msg['requestId'] as String? ?? '';
    final ok = msg['ok'] == true;
    final error = msg['error'] as String? ?? 'HTML plan operation failed';
    final renameCompleter = _htmlPlanRenameCompleters.remove(requestId);
    if (renameCompleter != null && !renameCompleter.isCompleted) {
      if (ok && msg['plan'] is Map) {
        final plan = HtmlPlan.fromJson(
          Map<String, dynamic>.from(msg['plan'] as Map),
        );
        final planIndex = _htmlPlans.indexWhere(
          (item) => item.planId == plan.planId,
        );
        if (planIndex >= 0) _htmlPlans[planIndex] = plan;
        final cardIndex = _messages.indexWhere(
          (message) =>
              message.type == MessageType.htmlPlan &&
              message.toolUseId == plan.planId,
        );
        if (cardIndex >= 0) {
          _messages[cardIndex] = _updatedHtmlPlanCard(
            _messages[cardIndex],
            plan,
          );
        }
        renameCompleter.complete(plan);
      } else {
        renameCompleter.completeError(Exception(error));
      }
    }
    final deleteCompleter = _htmlPlanDeleteCompleters.remove(requestId);
    if (deleteCompleter != null && !deleteCompleter.isCompleted) {
      if (ok) {
        final planId = msg['planId'] as String? ?? '';
        _htmlPlans.removeWhere((plan) => plan.planId == planId);
        _messages.removeWhere(
          (message) =>
              message.type == MessageType.htmlPlan &&
              message.toolUseId == planId,
        );
        deleteCompleter.complete();
      } else {
        deleteCompleter.completeError(Exception(error));
      }
    }
    final rollbackCompleter = _htmlPlanRollbackCompleters.remove(requestId);
    if (rollbackCompleter != null && !rollbackCompleter.isCompleted) {
      if (ok && msg['plan'] is Map) {
        final plan = HtmlPlan.fromJson(
          Map<String, dynamic>.from(msg['plan'] as Map),
        );
        final planIndex = _htmlPlans.indexWhere(
          (item) => item.planId == plan.planId,
        );
        if (planIndex >= 0) {
          _htmlPlans[planIndex] = plan;
        } else {
          _htmlPlans.insert(0, plan);
        }
        final cardIndex = _messages.indexWhere(
          (message) =>
              message.type == MessageType.htmlPlan &&
              message.toolUseId == plan.planId,
        );
        if (cardIndex >= 0) {
          _messages[cardIndex] = _updatedHtmlPlanCard(
            _messages[cardIndex],
            plan,
          );
        }
        rollbackCompleter.complete(plan);
      } else {
        rollbackCompleter.completeError(Exception(error));
      }
    }
    notifyListeners();
  }

  ChatMessage _updatedHtmlPlanCard(ChatMessage previous, HtmlPlan plan) {
    final updated = ChatMessage.htmlPlan(plan.toJson());
    updated.entryId = previous.entryId;
    updated.sessionSeq = previous.sessionSeq;
    updated.revision = previous.revision + 1;
    updated.parentToolUseId = previous.parentToolUseId;
    updated.originToolUseId = previous.originToolUseId;
    return updated;
  }

  void _handleHtmlPlanRevisionList(Map<String, dynamic> msg) {
    final requestId = msg['requestId'] as String? ?? '';
    final completer = _htmlPlanRevisionListCompleters.remove(requestId);
    if (completer == null || completer.isCompleted) return;
    if (msg['ok'] != true) {
      completer.completeError(
        Exception(msg['error']?.toString() ?? 'Could not load revisions'),
      );
      return;
    }
    final revisions = (msg['revisions'] as List? ?? const [])
        .whereType<Map>()
        .map(
          (entry) => HtmlPlanRevisionSummary.fromJson(
            Map<String, dynamic>.from(entry),
          ),
        )
        .where((revision) => revision.revision >= 0)
        .toList();
    completer.complete(revisions);
  }

  void _handleHtmlPlanRevision(Map<String, dynamic> msg) {
    final requestId = msg['requestId'] as String? ?? '';
    final completer = _htmlPlanRevisionDetailCompleters.remove(requestId);
    if (completer == null || completer.isCompleted) return;
    if (msg['ok'] != true || msg['revision'] is! Map) {
      completer.completeError(
        Exception(msg['error']?.toString() ?? 'Could not load revision'),
      );
      return;
    }
    completer.complete(
      HtmlPlanRevisionDetail(
        revision: HtmlPlanRevision.fromJson(
          Map<String, dynamic>.from(msg['revision'] as Map),
        ),
        baseRevision: int.tryParse(msg['baseRevision']?.toString() ?? ''),
        diff: (msg['diff'] as List? ?? const [])
            .whereType<Map>()
            .map(
              (entry) => HtmlPlanDiffSegment.fromJson(
                Map<String, dynamic>.from(entry),
              ),
            )
            .toList(),
      ),
    );
  }

  HarnessRateLimit? _activeRateLimit(HarnessRateLimitWindow window) {
    final sessionId = _activeSessionId;
    final activeServerId = _activeSessionServerId ?? _activeServerId;
    final storedSession = sessionId == null
        ? null
        : _sessions
              .where(
                (session) =>
                    session.id == sessionId &&
                    (activeServerId == null ||
                        activeServerId.isEmpty ||
                        session.serverId == activeServerId),
              )
              .firstOrNull;
    final backend = resolveActiveHarnessBackend(
      activeBackend: _activeSessionBackend,
      storedSessionBackend: storedSession?.backend,
      hasActiveSession: sessionId?.isNotEmpty == true,
    );
    return _rateLimitStore.limitFor(
      serverId: activeServerId,
      backend: backend,
      window: window,
      now: DateTime.now().toUtc(),
    );
  }

  void _applyRateLimitEvent(
    Map<String, dynamic> message,
    String? sourceServerId,
  ) {
    final eventSessionId = message['sessionId']?.toString();
    final session = eventSessionId == null
        ? null
        : _sessions
              .where(
                (item) =>
                    item.id == eventSessionId &&
                    (sourceServerId == null ||
                        sourceServerId.isEmpty ||
                        item.serverId == sourceServerId),
              )
              .firstOrNull;
    final backend =
        normalizeHarnessBackend(message['backend']?.toString()) ??
        normalizeHarnessBackend(session?.backend) ??
        (eventSessionId == _activeSessionId
            ? normalizeHarnessBackend(_activeSessionBackend)
            : null);
    final serverId = sourceServerId?.isNotEmpty == true
        ? sourceServerId
        : session?.serverId.isNotEmpty == true
        ? session!.serverId
        : eventSessionId == _activeSessionId
        ? _activeSessionServerId ?? _activeServerId
        : null;
    if (backend == null || serverId == null || serverId.isEmpty) return;
    _rateLimitStore.apply(
      serverId: serverId,
      backend: backend,
      message: message,
      now: DateTime.now().toUtc(),
    );
    _scheduleRateLimitExpiry();
  }

  void _scheduleRateLimitExpiry() {
    _rateLimitExpiryTimer?.cancel();
    final now = DateTime.now().toUtc();
    final nextReset = _rateLimitStore.discardExpiredAndGetNextReset(now);
    if (nextReset == null) return;
    _rateLimitExpiryTimer = Timer(
      nextReset.difference(now) + const Duration(seconds: 1),
      () {
        final current = DateTime.now().toUtc();
        _rateLimitStore.discardExpiredAndGetNextReset(current);
        _scheduleRateLimitExpiry();
        notifyListeners();
      },
    );
  }

  void _handleResult(Map<String, dynamic> msg) {
    final awaitingAbort = _hasPendingHardStop(
      _activeSessionId,
      serverId: _activeServerId,
    );
    final continuationPending = msg['continuationPending'] == true;
    final runtimeServerId = _activeSessionServerId ?? _activeServerId;
    _sessionLiveState.setRunning(
      runtimeServerId,
      _activeSessionId,
      continuationPending,
    );
    if (!awaitingAbort && !continuationPending) {
      _markSessionIdle(_activeSessionId, serverId: _activeServerId);
      if (_runFinishedSoundEnabled && _appInForeground && _chatScreenVisible) {
        unawaited(_runFinishedSound.play());
      }
    }
    _closeLiveStreamsForParent(null);
    _isProcessing = awaitingAbort || continuationPending;
    if (!awaitingAbort && !continuationPending) {
      _stopPromptRuntime();
    }
    _isCompacting = false;
    _isRetrying = false;
    _apiRetryTimer?.cancel();
    _apiRetryTimer = null;
    // Upload-only pending bubbles can settle on result. Queued injection
    // bubbles wait for injection_ack so they can still be pulled back before
    // the server actually starts that queued turn.
    for (final m in _messages) {
      if (m.isPending && m.injectionPriority == null) {
        m.isPending = false;
      }
    }
    if (msg['usage'] != null) {
      _lastUsage = Map<String, dynamic>.from(msg['usage'] as Map);
      _lastUsage!['costUsd'] = msg['costUsd'];
      _lastUsage!['numTurns'] = msg['numTurns'];
      if (msg['stopReason'] != null) {
        _lastUsage!['stopReason'] = msg['stopReason'];
      }
      if (msg['resultSubtype'] != null) {
        _lastUsage!['resultSubtype'] = msg['resultSubtype'];
      }
      if (msg['errors'] != null) _lastUsage!['errors'] = msg['errors'];
      if (msg['durationApiMs'] != null) {
        _lastUsage!['durationApiMs'] = msg['durationApiMs'];
      }
      if (msg['permissionDenials'] != null) {
        _lastUsage!['permissionDenials'] = msg['permissionDenials'];
      }
      if (msg['totalUsage'] != null) {
        _lastUsage!['totalUsage'] = Map<String, dynamic>.from(
          msg['totalUsage'] as Map,
        );
      }
    }
    // Show error message for failed queries
    final subtype = msg['resultSubtype'] as String?;
    if (subtype != null && subtype.startsWith('error_')) {
      final errors = (msg['errors'] as List?)?.cast<String>() ?? [];
      final errorText = errors.isNotEmpty
          ? errors.join('\n')
          : subtype.replaceAll('_', ' ');
      _messages.add(_errorRow('agent_result', errorText));
    }
    // Mark any foreground tool calls that never got a result so spinners stop.
    // Background commands remain live only while their task is still tracked.
    if (!awaitingAbort) {
      settleIdleToolCards(
        _messages,
        activeBackgroundTaskIds: _activeBackgroundTaskIds(),
      );
      // Clear completed background tasks
      _backgroundTasks.removeWhere(
        (_, t) =>
            t['status'] == 'completed' ||
            t['status'] == 'failed' ||
            t['status'] == 'stopped',
      );
    }
    notifyListeners();
  }

  void _handleSubagentResult(Map<String, dynamic> msg) {
    final parentToolUseId = msg['parentToolUseId'] as String? ?? '';
    _closeLiveStreamsForParent(parentToolUseId);
    // Mark the subagent task as completed
    if (_subagentTasks.containsKey(parentToolUseId)) {
      _subagentTasks[parentToolUseId]!['status'] = subagentDisplayStatus(
        msg['subagentStatus'],
      );
      _subagentTasks[parentToolUseId]!['terminalStatus'] =
          msg['subagentStatus'] ?? 'completed';
      if (msg['durationMs'] != null) {
        _subagentTasks[parentToolUseId]!['durationMs'] = msg['durationMs'];
      }
      if (msg['numTurns'] != null) {
        _subagentTasks[parentToolUseId]!['numTurns'] = msg['numTurns'];
      }
    }
    notifyListeners();
  }

  /// Handle active_subagents message sent on session resume.
  /// Creates synthetic Task tool_call messages and subagent tracking entries
  /// for subagents that are currently running but whose start may not be in
  /// the loaded history page.
  void _handleActiveSubagents(Map<String, dynamic> msg) {
    final messageSessionId = msg['sessionId'] as String?;
    if (messageSessionId != null &&
        _activeSessionId != null &&
        messageSessionId != _activeSessionId) {
      return;
    }
    final tasks = msg['tasks'] as List<dynamic>? ?? [];
    final source = msg['backend'] as String?;
    final replace = msg['replace'] == true;
    final incomingIds = <String>{};
    for (final task in tasks) {
      final t = task as Map<String, dynamic>;
      final toolUseId = t['toolUseId'] as String? ?? '';
      final description = t['description'] as String? ?? 'Sub agent task';
      final subagentType = t['subagentType'] as String? ?? '';
      final rawStatus = t['status'] as String? ?? 'running';
      if (toolUseId.isEmpty) continue;
      incomingIds.add(toolUseId);

      final isActive = rawStatus == 'running' || rawStatus == 'pending';
      if (!isActive) {
        final status = subagentDisplayStatus(rawStatus);
        final existing = _subagentTasks[toolUseId];
        _subagentTasks[toolUseId] = mergeSubagentTaskState(existing, {
          'description': description,
          'prompt': t['prompt'] as String? ?? existing?['prompt'] ?? '',
          'subagentType': subagentType,
          'status': status,
          'terminalStatus': rawStatus,
          'toolUseId': toolUseId,
          'source': source ?? existing?['source'],
          'isBackgrounded': false,
          'model': ?t['model'],
          if (t['agentId'] != null) 'agentId': t['agentId'],
          if (t['agentId'] != null) 'taskId': t['agentId'],
          if (t['progressSummary'] != null)
            'progressSummary': t['progressSummary'],
          if (t['lastToolName'] != null) 'lastToolName': t['lastToolName'],
          if (t['usage'] is Map)
            'usage': Map<String, dynamic>.from(t['usage'] as Map),
        });
        for (final message in _messages) {
          if (message.type == MessageType.toolCall &&
              message.toolUseId == toolUseId) {
            message.toolStreaming = false;
            message.isBackgrounded = false;
            message.toolInput?['_task_status'] = status;
            message.toolInput?.addAll({
              'description': description,
              'prompt': t['prompt'] as String? ?? existing?['prompt'] ?? '',
              'subagent_type': subagentType,
              'model': ?t['model'],
            });
          }
        }
        continue;
      }
      final previous = _subagentTasks[toolUseId];
      _subagentTasks[toolUseId] = mergeSubagentTaskState(previous, {
        'description': description,
        'prompt': t['prompt'] as String? ?? previous?['prompt'] ?? '',
        'subagentType': subagentType,
        'status': 'running',
        'terminalStatus': null,
        if (previous != null && !isActiveSubagentStatus(previous['status']))
          'dismissed': false,
        'toolUseId': toolUseId,
        'source': source ?? previous?['source'],
        'taskId': t['agentId'] ?? previous?['taskId'],
        'isBackgrounded':
            t['isBackgrounded'] == true || previous?['isBackgrounded'] == true,
        if (t['progressSummary'] != null)
          'progressSummary': t['progressSummary'],
        if (t['lastToolName'] != null) 'lastToolName': t['lastToolName'],
        if (t['usage'] is Map)
          'usage': Map<String, dynamic>.from(t['usage'] as Map),
        if (t['agentId'] != null) 'agentId': t['agentId'],
        if (t['model'] != null) 'model': t['model'],
        if (t['reasoningEffort'] != null)
          'reasoningEffort': t['reasoningEffort'],
        if (t['agentPath'] != null) 'agentPath': t['agentPath'],
        if (t['parentToolUseId'] != null)
          'parentToolUseId': t['parentToolUseId'],
      });

      final toolCall = _messages
          .where(
            (m) => m.type == MessageType.toolCall && m.toolUseId == toolUseId,
          )
          .lastOrNull;
      if (toolCall != null) {
        toolCall.toolStreaming = true;
        toolCall.isBackgrounded = t['isBackgrounded'] == true;
        toolCall.backgroundTaskId = t['agentId']?.toString();
        toolCall.toolInput?['_task_status'] = 'running';
        toolCall.toolInput?.addAll({
          'description': description,
          'prompt': t['prompt'] as String? ?? previous?['prompt'] ?? '',
          'subagent_type': subagentType,
          if (t['agentId'] != null) 'agentId': t['agentId'],
          if (t['model'] != null) 'model': t['model'],
          if (t['reasoningEffort'] != null)
            'reasoningEffort': t['reasoningEffort'],
          if (t['progressSummary'] != null)
            '_progress_summary': t['progressSummary'],
          if (t['lastToolName'] != null) '_last_tool_name': t['lastToolName'],
          if (t['usage'] is Map)
            '_task_usage': Map<String, dynamic>.from(t['usage'] as Map),
        });
        if (t['parentToolUseId'] != null) {
          toolCall.parentToolUseId = t['parentToolUseId'] as String?;
        }
      }
    }
    if (replace && source != null) {
      // The snapshot is scoped to this session, whose rows all belong to one
      // backend. Rows rebuilt from history carry no source, so match those too.
      final settledIds = _subagentTasks.entries
          .where(
            (entry) =>
                (entry.value['source'] == source ||
                    entry.value['source'] == null) &&
                isActiveSubagentStatus(entry.value['status']) &&
                !incomingIds.contains(entry.key),
          )
          .map((entry) => entry.key)
          .toSet();
      for (final id in settledIds) {
        _subagentTasks[id]!['status'] = 'completed';
        _subagentTasks[id]!['terminalStatus'] ??= 'completed';
        _subagentTasks[id]!['isBackgrounded'] = false;
      }
      for (final message in _messages) {
        if (message.type == MessageType.toolCall &&
            settledIds.contains(message.toolUseId)) {
          message.toolStreaming = false;
          message.isBackgrounded = false;
        }
      }
    }
    notifyListeners();
  }

  Future<void> _handleReminder(
    Map<String, dynamic> msg,
    String? serverId,
  ) async {
    final title = msg['title'] as String? ?? 'Reminder';
    final body = msg['body'] as String? ?? '';
    final scheduledTimeStr = msg['scheduledTime'] as String? ?? '';
    final notificationId = msg['notificationId'] as int? ?? 0;

    final scheduledTime = DateTime.tryParse(scheduledTimeStr);
    if (scheduledTime == null) {
      debugPrint('[Reminder] Invalid scheduled time: $scheduledTimeStr');
      return;
    }

    await _notifications.scheduleReminder(
      id: notificationId,
      title: title,
      body: body,
      scheduledTime: scheduledTime,
      payload:
          PushNotificationService.payloadForData({
            ...msg,
            'serverId': ?serverId,
          }) ??
          'sessions',
    );
  }

  bool _isClaudeSubagentTask(String? taskType, String? subagentType) {
    if (subagentType != null && subagentType.isNotEmpty) return true;
    final normalized = (taskType ?? '').toLowerCase();
    return normalized.contains('agent') || normalized == 'subagent';
  }

  String? _subagentToolUseIdForTask(String taskId, [String? suggested]) {
    if (suggested != null && suggested.isNotEmpty) return suggested;
    for (final entry in _subagentTasks.entries) {
      if (entry.value['taskId']?.toString() == taskId ||
          entry.value['agentId']?.toString() == taskId) {
        return entry.key;
      }
    }
    return null;
  }

  ChatMessage? _toolCardFor(String toolUseId) {
    for (final message in _messages.reversed) {
      if (message.type == MessageType.toolCall &&
          message.toolUseId == toolUseId) {
        return message;
      }
    }
    return null;
  }

  MapEntry<String, Map<String, dynamic>>? _workflowForTask(
    String taskId, [
    String? toolUseId,
  ]) {
    if (taskId.isNotEmpty && _workflowTasks.containsKey(taskId)) {
      return MapEntry(taskId, _workflowTasks[taskId]!);
    }
    for (final entry in _workflowTasks.entries) {
      if ((toolUseId != null &&
              toolUseId.isNotEmpty &&
              entry.value['toolUseId']?.toString() == toolUseId) ||
          (taskId.isNotEmpty && entry.value['taskId']?.toString() == taskId)) {
        return entry;
      }
    }
    return null;
  }

  bool _isWorkflowTask(String? taskType) =>
      (taskType ?? '').toLowerCase() == 'local_workflow';

  void _applyWorkflowToCard(Map<String, dynamic> state) {
    final toolUseId = state['toolUseId']?.toString();
    if (toolUseId == null || toolUseId.isEmpty) return;
    var card = _toolCardFor(toolUseId);
    if (card == null && state['skipTranscript'] != true) {
      card = ChatMessage.toolCall(
        tool: 'Workflow',
        input: {
          'workflow_name': state['workflowName'] ?? 'Workflow',
          'summary': state['summary'] ?? '',
        },
        toolUseId: toolUseId,
      );
      _messages.add(card);
    }
    if (card == null) return;
    final status = state['status']?.toString() ?? 'running';
    final active =
        status == 'pending' || status == 'running' || status == 'paused';
    card.toolStreaming = active;
    card.isBackgrounded = active;
    card.backgroundTaskId = state['taskId']?.toString();
    card.toolInput?['_workflow_state'] = Map<String, dynamic>.from(state);
    card.toolInput?['_task_status'] = status;
    card.toolInput?['_task_id'] = state['taskId'];
    if (!active && state['resultPreview']?.toString().isNotEmpty == true) {
      card.toolOutput = state['resultPreview'].toString();
    }
  }

  void _handleWorkflowState(Map<String, dynamic> msg) {
    final taskId = msg['taskId']?.toString() ?? '';
    if (taskId.isEmpty) return;
    final previous = _workflowTasks[taskId];
    final incoming = Map<String, dynamic>.from(msg)
      ..remove('type')
      ..remove('sessionId');
    final state = <String, dynamic>{
      ...?previous,
      ...incoming,
      'taskId': taskId,
      'taskType': 'local_workflow',
      'source': 'claude',
    };
    _workflowTasks[taskId] = state;
    _backgroundTasks.remove(taskId);
    _applyWorkflowToCard(state);
    notifyListeners();
  }

  void _handleTaskStarted(Map<String, dynamic> msg) {
    final taskId = msg['taskId']?.toString() ?? '';
    final taskType = msg['taskType']?.toString();
    final subagentType = msg['subagentType']?.toString() ?? '';
    final description =
        msg['description']?.toString() ??
        (_isClaudeSubagentTask(taskType, subagentType)
            ? 'Sub agent task'
            : 'Background task');
    final toolUseId = _subagentToolUseIdForTask(
      taskId,
      msg['toolUseId']?.toString(),
    );
    final isMonitor = taskType == 'monitor';
    final isSubagent = _isClaudeSubagentTask(taskType, subagentType);
    final isWorkflow = _isWorkflowTask(taskType);

    if (isWorkflow && taskId.isNotEmpty) {
      final suggestedToolUseId = msg['toolUseId']?.toString();
      final previous = _workflowForTask(taskId, suggestedToolUseId)?.value;
      final state = <String, dynamic>{
        ...?previous,
        'taskId': taskId,
        if (suggestedToolUseId != null && suggestedToolUseId.isNotEmpty)
          'toolUseId': suggestedToolUseId,
        'workflowName': msg['workflowName']?.toString() ?? description,
        'summary': description,
        'status': 'running',
        'taskType': 'local_workflow',
        'source': 'claude',
      };
      _workflowTasks[taskId] = state;
      _backgroundTasks.remove(taskId);
      _applyWorkflowToCard(state);
    } else if (isSubagent && toolUseId != null) {
      final previous = _subagentTasks[toolUseId];
      _subagentTasks[toolUseId] = {
        ...?previous,
        'description': description,
        'prompt': msg['prompt']?.toString() ?? previous?['prompt'] ?? '',
        'subagentType': subagentType.isNotEmpty
            ? subagentType
            : previous?['subagentType'] ?? '',
        'status': 'running',
        'terminalStatus': null,
        'toolUseId': toolUseId,
        'taskId': taskId,
        'agentId': taskId,
        'taskType': taskType,
        'isBackgrounded': msg['isBackgrounded'] != false,
        if (msg['spawnDepth'] != null) 'spawnDepth': msg['spawnDepth'],
        'source': 'claude',
      };
      _backgroundTasks.remove(taskId);

      var card = _toolCardFor(toolUseId);
      final hideInline = msg['skipTranscript'] == true;
      if (card == null && !hideInline) {
        card = ChatMessage.toolCall(
          tool: 'Agent',
          input: {
            'description': description,
            'prompt': msg['prompt']?.toString() ?? '',
            'subagent_type': subagentType,
          },
          toolUseId: toolUseId,
        );
        card.parentToolUseId = msg['parentToolUseId']?.toString();
        _messages.add(card);
      }
      if (card != null) {
        card.toolStreaming = true;
        card.isBackgrounded = msg['isBackgrounded'] != false;
        card.backgroundTaskId = taskId;
        card.toolInput?['_task_id'] = taskId;
        card.toolInput?['_is_backgrounded'] = msg['isBackgrounded'] != false;
        if (msg['spawnDepth'] != null) {
          card.toolInput?['_spawn_depth'] = msg['spawnDepth'];
        }
        card.toolInput?['description'] = description;
        if (subagentType.isNotEmpty) {
          card.toolInput?['subagent_type'] = subagentType;
        }
        final prompt = msg['prompt']?.toString();
        if (prompt != null && prompt.isNotEmpty) {
          card.toolInput?['prompt'] = prompt;
        }
      }
    } else if (taskId.isNotEmpty && msg['isBackgrounded'] != false) {
      // A foreground command is registered too, with isBackgrounded false.
      // Its card already shows it; a pane row would outlive the turn and keep
      // the card spinning. It gets a row if a task_updated backgrounds it.
      _backgroundTasks[taskId] = {
        'status': 'running',
        'summary': description,
        'taskType': taskType,
        'source': isMonitor ? 'monitor' : 'claude_sdk',
        'isMonitor': isMonitor,
        if (msg['toolUseId'] != null)
          'originToolUseId': msg['toolUseId'].toString(),
      };
    }
    notifyListeners();
  }

  void _handleTaskProgress(Map<String, dynamic> msg) {
    final taskId = msg['taskId']?.toString() ?? '';
    final workflow = _workflowForTask(taskId, msg['toolUseId']?.toString());
    if (workflow != null) {
      final state = workflow.value;
      state['status'] = 'running';
      if (msg['summary'] != null) state['summary'] = msg['summary'].toString();
      if (msg['usage'] is Map) {
        state['usage'] = Map<String, dynamic>.from(msg['usage'] as Map);
      }
      _applyWorkflowToCard(state);
      notifyListeners();
      return;
    }
    final toolUseId = _subagentToolUseIdForTask(
      taskId,
      msg['toolUseId']?.toString(),
    );
    final subagentType = msg['subagentType']?.toString() ?? '';
    final isSubagent =
        toolUseId != null &&
        (_subagentTasks.containsKey(toolUseId) ||
            _isClaudeSubagentTask(null, subagentType));
    if (isSubagent) {
      final state = _subagentTasks.putIfAbsent(toolUseId, () {
        return {
          'description': msg['description']?.toString() ?? 'Sub agent task',
          'prompt': '',
          'subagentType': subagentType,
          'toolUseId': toolUseId,
          'source': 'claude',
        };
      });
      state['status'] = 'running';
      state['taskId'] = taskId;
      state['agentId'] = taskId;
      state['isBackgrounded'] =
          state['isBackgrounded'] == true ||
          _backgroundTasks.containsKey(taskId);
      if (msg['description'] != null) {
        state['description'] = msg['description'].toString();
      }
      if (subagentType.isNotEmpty) state['subagentType'] = subagentType;
      if (msg['summary'] != null) {
        state['progressSummary'] = msg['summary'].toString();
      }
      if (msg['lastToolName'] != null) {
        state['lastToolName'] = msg['lastToolName'].toString();
      }
      if (msg['usage'] is Map) {
        state['usage'] = Map<String, dynamic>.from(msg['usage'] as Map);
      }
      final card = _toolCardFor(toolUseId);
      if (card != null) {
        card.toolStreaming = true;
        card.toolInput?['_task_id'] = taskId;
        if (msg['summary'] != null) {
          card.toolInput?['_progress_summary'] = msg['summary'].toString();
        }
        if (msg['lastToolName'] != null) {
          card.toolInput?['_last_tool_name'] = msg['lastToolName'].toString();
        }
        if (msg['usage'] is Map) {
          card.toolInput?['_task_usage'] = Map<String, dynamic>.from(
            msg['usage'] as Map,
          );
        }
      }
    } else if (taskId.isNotEmpty) {
      final state = _backgroundTasks.putIfAbsent(taskId, () {
        return {
          'status': 'running',
          'summary': msg['description']?.toString() ?? 'Background task',
          'source': 'claude_sdk',
        };
      });
      state['status'] = 'running';
      if (msg['summary'] != null) state['summary'] = msg['summary'].toString();
      if (msg['usage'] is Map) {
        state['usage'] = Map<String, dynamic>.from(msg['usage'] as Map);
      }
    }
    notifyListeners();
  }

  void _handleTaskUpdated(Map<String, dynamic> msg) {
    final taskId = msg['taskId']?.toString() ?? '';
    final toolUseId = _subagentToolUseIdForTask(
      taskId,
      msg['toolUseId']?.toString(),
    );
    final patch = msg['patch'] is Map
        ? Map<String, dynamic>.from(msg['patch'] as Map)
        : <String, dynamic>{};
    var status = patch['status']?.toString();
    if (status == 'killed') status = 'stopped';
    final terminal =
        status == 'completed' || status == 'failed' || status == 'stopped';

    final workflow = _workflowForTask(taskId, msg['toolUseId']?.toString());
    if (workflow != null) {
      final state = workflow.value;
      if (status != null && status.isNotEmpty) state['status'] = status;
      if (patch['description'] != null) {
        state['summary'] = patch['description'].toString();
      }
      if (patch['error'] != null) state['error'] = patch['error'].toString();
      if (patch['endTime'] != null) state['endTime'] = patch['endTime'];
      _applyWorkflowToCard(state);
      notifyListeners();
      return;
    }

    if (toolUseId != null && _subagentTasks.containsKey(toolUseId)) {
      final state = _subagentTasks[toolUseId]!;
      if (status != null && status.isNotEmpty) state['status'] = status;
      state['terminalStatus'] = terminal ? status : null;
      if (patch['description'] != null) {
        state['description'] = patch['description'].toString();
      }
      if (patch['isBackgrounded'] is bool) {
        state['isBackgrounded'] = patch['isBackgrounded'];
      }
      if (patch['error'] != null) state['error'] = patch['error'].toString();
      if (patch['endTime'] != null) state['endTime'] = patch['endTime'];
      final card = _toolCardFor(toolUseId);
      if (card != null) {
        card.toolStreaming = !terminal;
        card.isBackgrounded = !terminal && state['isBackgrounded'] == true;
        card.backgroundTaskId = taskId;
        card.toolInput?['_task_status'] = status;
        if (patch['error'] != null) {
          card.toolInput?['_task_error'] = patch['error'].toString();
        }
      }
    }
    if (_backgroundTasks.containsKey(taskId)) {
      if (terminal) {
        _backgroundTasks.remove(taskId);
      } else {
        final state = _backgroundTasks[taskId]!;
        if (status != null && status.isNotEmpty) state['status'] = status;
        if (patch['description'] != null) {
          state['summary'] = patch['description'].toString();
        }
      }
    } else if (taskId.isNotEmpty &&
        !terminal &&
        patch['isBackgrounded'] == true &&
        !(toolUseId != null && _subagentTasks.containsKey(toolUseId))) {
      // A foreground command moved to the background (Ctrl+B, or the app's
      // "Run in background"). It had no row while in the foreground.
      final card = toolUseId != null ? _toolCardFor(toolUseId) : null;
      if (card != null) {
        card.isBackgrounded = true;
        card.backgroundTaskId = taskId;
        card.toolStreaming = true;
      }
      _backgroundTasks[taskId] = {
        'status': 'running',
        'summary':
            patch['description']?.toString() ??
            (card != null
                ? _bashSummaryFromCard(card)
                : 'Bash command (backgrounded)'),
        'source': 'claude_sdk',
        'originToolUseId': ?toolUseId,
      };
    }
    notifyListeners();
  }

  void _handleBackgroundTasksChanged(Map<String, dynamic> msg) {
    final rawTasks = msg['tasks'] as List? ?? const [];
    final liveTaskIds = <String>{};
    for (final raw in rawTasks) {
      if (raw is! Map) continue;
      final task = Map<String, dynamic>.from(raw);
      final taskId = task['taskId']?.toString() ?? '';
      if (taskId.isEmpty) continue;
      liveTaskIds.add(taskId);
      final taskType = task['taskType']?.toString();
      final description = task['description']?.toString() ?? 'Background task';
      final toolUseId = _subagentToolUseIdForTask(
        taskId,
        task['toolUseId']?.toString(),
      );
      if (_isWorkflowTask(taskType)) {
        final previous = _workflowForTask(taskId, toolUseId)?.value;
        final state = <String, dynamic>{
          ...?previous,
          'taskId': taskId,
          'toolUseId': ?toolUseId,
          'workflowName': previous?['workflowName'] ?? description,
          'summary': description,
          'status': 'running',
          'taskType': taskType,
          'source': 'claude',
        };
        _workflowTasks[taskId] = state;
        _backgroundTasks.remove(taskId);
        _applyWorkflowToCard(state);
      } else if (_isClaudeSubagentTask(taskType, null) && toolUseId != null) {
        final state = _subagentTasks.putIfAbsent(toolUseId, () {
          return {
            'description': description,
            'prompt': '',
            'subagentType': '',
            'toolUseId': toolUseId,
            'source': 'claude',
          };
        });
        state['status'] = 'running';
        state['taskId'] = taskId;
        state['agentId'] = taskId;
        state['taskType'] = taskType;
        state['isBackgrounded'] = true;
        state['description'] = description;
        _backgroundTasks.remove(taskId);
        final card = _toolCardFor(toolUseId);
        if (card != null) {
          card.toolStreaming = true;
          card.isBackgrounded = true;
          card.backgroundTaskId = taskId;
          card.toolInput?['_task_id'] = taskId;
          card.toolInput?['_is_backgrounded'] = true;
        }
      } else {
        _backgroundTasks[taskId] = {
          'status': 'running',
          'summary': description,
          'taskType': taskType,
          'source': 'claude_sdk',
          'originToolUseId': ?toolUseId,
        };
        // Codex reports a command left running in a background terminal only
        // through this snapshot, so its card is marked here. Claude marks its
        // cards through task_started and this repeats that state.
        final card = toolUseId == null ? null : _toolCardFor(toolUseId);
        if (card != null) {
          card.toolStreaming = true;
          card.isBackgrounded = true;
          card.backgroundTaskId = taskId;
        }
      }
    }

    _backgroundTasks.removeWhere(
      (taskId, state) =>
          state['source'] == 'claude_sdk' && !liveTaskIds.contains(taskId),
    );
    for (final entry in _subagentTasks.entries) {
      final state = entry.value;
      final taskId = state['taskId']?.toString();
      if (state['source'] != 'claude' ||
          state['isBackgrounded'] != true ||
          taskId == null ||
          taskId.isEmpty ||
          liveTaskIds.contains(taskId)) {
        continue;
      }
      state['isBackgrounded'] = false;
      final currentStatus = state['status']?.toString() ?? 'running';
      if (currentStatus == 'running' ||
          currentStatus == 'pending' ||
          currentStatus == 'paused') {
        state['status'] = 'completed';
        state['terminalStatus'] = 'completed';
      }
      final card = _toolCardFor(entry.key);
      if (card != null) {
        card.toolStreaming = false;
        card.isBackgrounded = false;
        card.toolInput?['_task_status'] = state['status'];
      }
    }
    for (final entry in _workflowTasks.entries) {
      final taskId = entry.key;
      final state = entry.value;
      if (state['source'] != 'claude' ||
          !_isWorkflowTask(state['taskType']?.toString()) ||
          liveTaskIds.contains(taskId)) {
        continue;
      }
      final currentStatus = state['status']?.toString() ?? 'running';
      if (currentStatus == 'running' ||
          currentStatus == 'pending' ||
          currentStatus == 'paused') {
        state['status'] = 'completed';
      }
      _applyWorkflowToCard(state);
    }
    notifyListeners();
  }

  /// The heartbeat lists every task the server still runs. A backgrounded
  /// subagent or workflow missing from it died with its server process (a
  /// restart, usually), since a normal end always arrives as its own event.
  /// Foreground subagents are not listed, so they are left alone.
  void _settleTasksMissingFromServer(Set<String> serverTaskIds) {
    for (final entry in _subagentTasks.entries) {
      final state = entry.value;
      final taskId = state['taskId']?.toString() ?? '';
      if (state['isBackgrounded'] != true ||
          !isActiveSubagentStatus(state['status']) ||
          serverTaskIds.contains(entry.key) ||
          (taskId.isNotEmpty && serverTaskIds.contains(taskId))) {
        continue;
      }
      state['status'] = 'stopped';
      state['terminalStatus'] = 'stopped';
      state['isBackgrounded'] = false;
      final card = _toolCardFor(entry.key);
      if (card != null) {
        card.toolStreaming = false;
        card.isBackgrounded = false;
        card.toolInput?['_task_status'] = 'stopped';
      }
    }
    for (final entry in _workflowTasks.entries) {
      final state = entry.value;
      if (!isActiveSubagentStatus(state['status']) ||
          serverTaskIds.contains(entry.key)) {
        continue;
      }
      state['status'] = 'stopped';
      _applyWorkflowToCard(state);
    }
  }

  void _handleTaskNotification(Map<String, dynamic> msg) {
    final taskId = msg['taskId'] as String? ?? '';
    final status = msg['status'] as String? ?? 'completed';
    final summary = msg['summary'] as String? ?? '';
    final outputFile = msg['outputFile'] as String?;
    final originToolUseId = msg['originToolUseId'] as String?;
    final subagentToolUseId = _subagentToolUseIdForTask(
      taskId,
      originToolUseId,
    );
    // "cancelled" means the backend dropped the tool call before it ran, so
    // the task it would have started is over, not running.
    final taskStatus = status == 'cancelled' ? 'stopped' : status;
    final terminal =
        taskStatus == 'completed' ||
        taskStatus == 'failed' ||
        taskStatus == 'stopped';
    final workflow = _workflowForTask(taskId, originToolUseId);
    if (workflow != null) {
      final state = workflow.value;
      state['status'] = terminal ? taskStatus : 'running';
      if (summary.isNotEmpty) state['summary'] = summary;
      if (msg['usage'] is Map) {
        state['usage'] = Map<String, dynamic>.from(msg['usage'] as Map);
      }
      _backgroundTasks.remove(taskId);
      if (originToolUseId != null) _backgroundTasks.remove(originToolUseId);
      _applyWorkflowToCard(state);
      notifyListeners();
      return;
    }
    if (subagentToolUseId != null &&
        _subagentTasks.containsKey(subagentToolUseId)) {
      final state = _subagentTasks[subagentToolUseId]!;
      state['status'] = terminal ? taskStatus : 'running';
      state['terminalStatus'] = terminal ? taskStatus : null;
      if (taskId.isNotEmpty) {
        state['taskId'] = taskId;
        state['agentId'] = taskId;
      }
      state['isBackgrounded'] = !terminal;
      if (summary.isNotEmpty) state['summary'] = summary;
      if (msg['subagentType'] != null) {
        state['subagentType'] = msg['subagentType'].toString();
      }
      if (msg['usage'] is Map) {
        state['usage'] = Map<String, dynamic>.from(msg['usage'] as Map);
      }
      final card = _toolCardFor(subagentToolUseId);
      if (card != null) {
        card.toolStreaming = !terminal;
        card.isBackgrounded = !terminal;
        if (taskId.isNotEmpty) card.backgroundTaskId = taskId;
        card.toolInput?['_task_status'] = taskStatus;
        if (summary.isNotEmpty) card.toolInput?['_task_summary'] = summary;
        if (msg['usage'] is Map) {
          card.toolInput?['_task_usage'] = Map<String, dynamic>.from(
            msg['usage'] as Map,
          );
        }
      }
    }

    if (taskId.isNotEmpty) {
      for (final message in _messages.reversed) {
        if (message.type != MessageType.toolCall ||
            message.toolName != 'Monitor') {
          continue;
        }
        final knownTaskId = message.toolInput?['_monitorTaskId']?.toString();
        if (knownTaskId == taskId ||
            (message.toolOutput?.contains(taskId) ?? false)) {
          message.toolInput?['_monitorTaskId'] = taskId;
          message.toolInput?['_monitorStatus'] = status;
          break;
        }
      }
    }

    // Update background tasks map
    if (terminal) {
      _backgroundTasks.remove(taskId);
      // Also remove by originToolUseId (started uses toolUseId, completed uses agentId)
      if (originToolUseId != null) {
        _backgroundTasks.remove(originToolUseId);
      }
      // Stop streaming on any backgrounded tool card associated with this task
      for (final m in _messages) {
        if (m.isBackgrounded &&
            (m.backgroundTaskId == taskId ||
                (originToolUseId != null && m.toolUseId == originToolUseId))) {
          m.toolStreaming = false;
        }
      }
    } else if (taskId.isNotEmpty) {
      // For "started" notifications, try to find the originating tool card for better info
      String enrichedSummary = summary;
      String? resolvedOriginToolUseId = originToolUseId;
      if (resolvedOriginToolUseId == null) {
        // The taskId might be the toolUseId of the Bash call
        for (final m in _messages.reversed) {
          if (m.type == MessageType.toolCall && m.toolUseId == taskId) {
            resolvedOriginToolUseId = taskId;
            final desc = m.toolInput?['description'] as String?;
            final cmd = m.toolInput?['command'] as String?;
            if (desc != null && desc.isNotEmpty) {
              enrichedSummary = desc;
            } else if (cmd != null && cmd.isNotEmpty) {
              enrichedSummary = cmd.split(RegExp(r'\s*&&\s*|\s*;\s*')).first;
            }
            break;
          }
        }
      }
      _backgroundTasks[taskId] = {
        'status': status,
        'summary': enrichedSummary,
        'outputFile': outputFile,
        'originToolUseId': ?resolvedOriginToolUseId,
      };
    }

    final completedBashCard = originatingBashCardForTerminalTaskNotification(
      _messages,
      status: status,
      originToolUseId: originToolUseId,
    );
    if (completedBashCard != null) {
      completedBashCard.toolStreaming = false;
      completedBashCard.isBackgrounded = false;
      completedBashCard.backgroundTaskId ??= taskId;
      completedBashCard.toolInput?['_task_status'] = status;
      notifyListeners();
      return;
    }

    // Add a notification card to chat log
    final notifId = 'task_notif_${DateTime.now().microsecondsSinceEpoch}';
    final notifMsg = ChatMessage(
      id: notifId,
      sender: MessageSender.system,
      type: MessageType.taskNotification,
      timestamp: DateTime.now(),
      textContent: summary,
      toolName: status,
      toolOutput: outputFile,
      toolUseId: taskId,
      originToolUseId: originToolUseId,
    );
    // Parent controls subagent nesting; origin links to the Bash card.
    notifMsg.parentToolUseId =
        msg['parentToolUseId'] as String? ?? originToolUseId;
    _messages.add(notifMsg);
    notifyListeners();
  }

  void _handleMonitorStarted(Map<String, dynamic> msg) {
    final taskId = msg['taskId'] as String? ?? '';
    final description = msg['description'] as String? ?? 'Monitored process';
    final monitoring = msg['monitoring'] as bool? ?? false;
    final command = msg['command'] as String?;

    for (final message in _messages.reversed) {
      if (message.type != MessageType.toolCall ||
          message.toolName != 'Monitor') {
        continue;
      }
      final knownTaskId = message.toolInput?['_monitorTaskId']?.toString();
      final matchesResult = message.toolOutput?.contains(taskId) ?? false;
      final matchesStart =
          monitoring &&
          knownTaskId == null &&
          (command == null || message.toolInput?['command'] == command);
      if (knownTaskId == taskId || matchesResult || matchesStart) {
        message.toolInput?['_monitorTaskId'] = taskId;
        message.toolInput?['_monitorStatus'] = monitoring
            ? 'running'
            : 'stopped';
        break;
      }
    }

    if (monitoring) {
      // Add or update in background tasks
      _backgroundTasks[taskId] = {
        ..._backgroundTasks[taskId] ?? {},
        'status': 'running',
        'summary': description,
        'isMonitor': true,
      };
    } else {
      // Monitoring stopped — remove from background tasks
      _backgroundTasks.remove(taskId);
    }
    notifyListeners();
  }

  void _handleMonitorOutput(Map<String, dynamic> msg) {
    final taskId = msg['taskId'] as String? ?? '';
    final legacyContent = msg['content'] as String? ?? '';
    final content = msg['snapshotContent'] as String? ?? legacyContent;
    if (content.isEmpty) return;

    // Revisioned servers send cumulative snapshots. Legacy servers sent
    // append-only chunks, which remain supported without duplicating retries.
    final desc =
        msg['description'] as String? ??
        _backgroundTasks[taskId]?['summary'] as String? ??
        'Monitored process';
    final incomingEntryId = msg['entryId'] as String?;
    final isSnapshot = msg['snapshot'] == true;
    ChatMessage? existing;
    for (int i = _messages.length - 1; i >= 0; i--) {
      final m = _messages[i];
      if (m.type == MessageType.monitorOutput &&
          ((incomingEntryId != null &&
                  incomingEntryId.isNotEmpty &&
                  m.entryId == incomingEntryId) ||
              m.toolUseId == taskId)) {
        existing = m;
        break;
      }
    }

    if (existing != null) {
      if (isSnapshot ||
          (incomingEntryId != null && incomingEntryId.isNotEmpty)) {
        existing.toolOutput = content;
      } else {
        final previous = existing.toolOutput ?? '';
        if (previous != content && !previous.endsWith('\n$content')) {
          existing.toolOutput = previous.isEmpty
              ? content
              : '$previous\n$content';
        }
      }
      existing.textContent = desc;
      applyTranscriptPosition(existing, msg);
    } else {
      final monitorMessage = ChatMessage(
        id: 'monitor_$taskId',
        sender: MessageSender.system,
        type: MessageType.monitorOutput,
        timestamp: DateTime.now(),
        textContent: desc,
        toolUseId: taskId,
        toolOutput: content,
      );
      applyTranscriptPosition(monitorMessage, msg);
      _messages.add(monitorMessage);
    }
    notifyListeners();
  }

  void _handleToolSummary(Map<String, dynamic> msg) {
    final parentToolUseId = msg['parentToolUseId'] as String?;
    _closeLiveStreamsForParent(parentToolUseId);
    final summary = msg['summary'] as String? ?? '';
    final precedingIds =
        (msg['precedingToolUseIds'] as List?)
            ?.map((e) => e.toString())
            .toList() ??
        [];
    final uuid = msg['uuid'] as String?;
    _messages.add(
      ChatMessage.toolSummary(
        summary: summary,
        precedingToolUseIds: precedingIds,
        parentToolUseId: parentToolUseId,
        uuid: uuid,
      ),
    );
    notifyListeners();
  }

  void _handleSessionInit(Map<String, dynamic> msg) {
    _sessionModel = msg['model'] as String?;
    // Track permission mode for UI theming (plan mode)
    final perm = msg['permissionMode'] as String?;
    if (perm != null) {
      _permissionMode = perm;
    }
    // Capture available tools list for the blocked tools picker
    final tools = msg['tools'] as List?;
    if (tools != null) {
      _availableTools =
          tools
              .map((t) {
                if (t is Map) return t['name']?.toString() ?? t.toString();
                return t.toString();
              })
              .where((n) => n.isNotEmpty)
              .toList()
            ..sort();
    }
    notifyListeners();
  }

  void _handleSupportedModels(Map<String, dynamic> msg) {
    final models = msg['models'] as List?;
    if (models != null) {
      _supportedModels = models.map((m) {
        final model = m is Map
            ? Map<String, dynamic>.from(m)
            : <String, dynamic>{'value': m.toString()};
        final value = (model['value'] ?? model['id'] ?? '').toString();
        if (value.isNotEmpty) {
          model['value'] = value;
          model.putIfAbsent('id', () => value);
        }
        return model;
      }).toList();
      final currentModel = msg['currentModel'] as String?;
      if (currentModel != null && currentModel.isNotEmpty) {
        _sessionModel = currentModel;
      } else if (_sessionModel == null || _sessionModel!.isEmpty) {
        for (final model in _supportedModels) {
          if (model['current'] == true) {
            final value = (model['value'] ?? model['id'] ?? '').toString();
            if (value.isNotEmpty) {
              _sessionModel = value;
              break;
            }
          }
        }
        if (_sessionModel == null || _sessionModel!.isEmpty) {
          final defaultModel = _supportedModels.where((model) {
            final value = (model['value'] ?? model['id'] ?? '').toString();
            return value == 'default' || model['isDefault'] == true;
          }).firstOrNull;
          final fallback = defaultModel ?? _supportedModels.firstOrNull;
          final value = (fallback?['value'] ?? fallback?['id'] ?? '')
              .toString();
          if (value.isNotEmpty) _sessionModel = value;
        }
      }
      _normalizeEffortForSelectedModel();
      notifyListeners();
    }
  }

  void _handleSessionSettings(Map<String, dynamic> msg, {String? serverId}) {
    final sessionId = msg['sessionId']?.toString() ?? '';
    if (sessionId.isEmpty || sessionId != _activeSessionId) return;
    final raw = msg['settings'];
    if (raw is! Map) return;
    final settings = Map<String, dynamic>.from(raw);
    final cacheServerId = serverId ?? _activeSessionServerId ?? '';
    if (cacheServerId.isNotEmpty) {
      _cacheSessionSettings(cacheServerId, sessionId, settings);
    }
    _applySessionSettings(sessionId, settings);
    notifyListeners();
  }

  /// Remembers the last settings a server reported for a session, so opening
  /// it while that computer is offline still shows its model and effort.
  void _cacheSessionSettings(
    String serverId,
    String sessionId,
    Map<String, Object?> settings,
  ) {
    final key = '$serverId\u0001$sessionId';
    _cachedSessionSettings
      ..remove(key)
      ..[key] = settings;
    while (_cachedSessionSettings.length > _maxCachedSessionSettings) {
      _cachedSessionSettings.remove(_cachedSessionSettings.keys.first);
    }
    unawaited(
      _sessionSettingsStore.save(_cachedSessionSettings).catchError((
        Object error,
      ) {
        debugPrint('[SessionSettings] Failed to save: $error');
      }),
    );
  }

  Future<void> _loadCachedSessionSettings() async {
    try {
      final data = await _sessionSettingsStore.load();
      if (data == null) return;
      for (final MapEntry(:key, :value) in data.entries) {
        if (value is Map<String, Object?>) {
          _cachedSessionSettings.putIfAbsent(key, () => value);
        }
      }
    } catch (error) {
      debugPrint('[SessionSettings] Failed to load: $error');
    }
  }

  /// Applies a session_settings payload to the active session's state.
  void _applySessionSettings(String sessionId, Map<String, dynamic> settings) {
    final model = settings['model']?.toString();
    if (model != null && model.isNotEmpty) _sessionModel = model;
    final effort = settings['effort']?.toString();
    if (effort != null && effort.isNotEmpty) _effort = effort;
    if (settings['thinking'] is Map) {
      _thinking = Map<String, dynamic>.from(settings['thinking'] as Map);
    }
    final fastMode = settings['codexFastMode'];
    if (fastMode is bool) {
      _codexFastMode = fastMode;
      _sessionCodexFastModes[sessionId] = fastMode;
    }
    final autoCompact = settings['claudeAutoCompact'];
    if (autoCompact is bool) {
      _claudeAutoCompactEnabled = autoCompact;
      _sessionClaudeAutoCompact[sessionId] = autoCompact;
    }
    final autoCompactWindow = settings['claudeAutoCompactWindow'];
    if (autoCompactWindow is num) {
      _claudeAutoCompactWindowOverride = autoCompactWindow.toInt();
      _sessionClaudeAutoCompactWindows[sessionId] =
          _claudeAutoCompactWindowOverride!;
    } else {
      _claudeAutoCompactWindowOverride = null;
      _sessionClaudeAutoCompactWindows.remove(sessionId);
    }
    final collaborationMode = settings['codexCollaborationMode']?.toString();
    if (collaborationMode != null && collaborationMode.isNotEmpty) {
      _codexCollaborationMode = collaborationMode;
    }
    final disallowedTools = settings['disallowedTools'];
    if (disallowedTools is List) {
      _sessionDisallowedTools[sessionId] = disallowedTools
          .map((value) => value.toString())
          .toList();
    }
    final additionalDirectories = settings['additionalDirectories'];
    if (additionalDirectories is List) {
      _sessionAdditionalDirectories[sessionId] = additionalDirectories
          .whereType<String>()
          .toList();
    }
    if (settings.containsKey('systemPrompt')) {
      _sessionSystemPrompts[sessionId] =
          settings['systemPrompt']?.toString() ?? '';
    } else {
      _sessionSystemPrompts.remove(sessionId);
    }
  }

  List<Map<String, dynamic>> get codexReasoningEfforts {
    final currentModel = _sessionModel ?? '';
    for (final model in _supportedModels) {
      final value = (model['value'] ?? model['id'] ?? '').toString();
      if (value != currentModel) continue;
      final rawEfforts = model['supportedReasoningEfforts'];
      if (rawEfforts is! List) break;
      final efforts = rawEfforts
          .map((entry) {
            if (entry is Map) return Map<String, dynamic>.from(entry);
            return <String, dynamic>{'reasoningEffort': entry.toString()};
          })
          .where((entry) {
            return (entry['reasoningEffort'] ?? entry['effort'] ?? '')
                .toString()
                .isNotEmpty;
          })
          .toList();
      if (efforts.isNotEmpty) return efforts;
      break;
    }
    return const [
      {'reasoningEffort': 'minimal'},
      {'reasoningEffort': 'low'},
      {'reasoningEffort': 'medium'},
      {'reasoningEffort': 'high'},
      {'reasoningEffort': 'xhigh'},
    ];
  }

  List<String> get selectedModelEffortLevels {
    if (_activeSessionBackend == 'codex') {
      return codexReasoningEfforts
          .map(
            (entry) =>
                (entry['reasoningEffort'] ?? entry['effort'] ?? '').toString(),
          )
          .where((value) => value.isNotEmpty)
          .toList();
    }

    final currentModel = _sessionModel ?? '';
    for (final model in _supportedModels) {
      final value = (model['value'] ?? model['id'] ?? '').toString();
      if (currentModel.isNotEmpty && value != currentModel) continue;
      final rawEfforts = model['supportedEffortLevels'];
      if (rawEfforts is List) {
        final efforts = rawEfforts
            .map((entry) => entry.toString())
            .where((value) => value.isNotEmpty)
            .toList();
        if (efforts.isNotEmpty) return efforts;
      }
      if (currentModel.isNotEmpty) break;
    }
    return const ['low', 'medium', 'high', 'xhigh', 'max'];
  }

  void _normalizeEffortForSelectedModel() {
    final supported = selectedModelEffortLevels;
    if (supported.isEmpty || supported.contains(_effort)) return;

    String? defaultEffort;
    final currentModel = _sessionModel ?? '';
    for (final model in _supportedModels) {
      final value = (model['value'] ?? model['id'] ?? '').toString();
      if (value == currentModel) {
        defaultEffort = model['defaultReasoningEffort']?.toString();
        break;
      }
    }
    setEffort(
      defaultEffort != null && supported.contains(defaultEffort)
          ? defaultEffort
          : supported.contains('high')
          ? 'high'
          : supported.first,
    );
  }

  void _handleMcpStatus(Map<String, dynamic> msg) {
    final servers = msg['servers'] as List?;
    if (servers != null) {
      _mcpServers = servers
          .map((s) => Map<String, dynamic>.from(s as Map))
          .toList();
      notifyListeners();
    }
  }

  void _handleMcpLoginStarted(Map<String, dynamic> msg) {
    final name = msg['serverName'] as String? ?? '';
    final url = msg['url'] as String? ?? '';
    final waiting = _mcpLoginUrls.remove(name);
    if (waiting == null || waiting.isCompleted) return;
    if (url.isEmpty) {
      waiting.completeError(StateError('The server sent no sign-in URL.'));
    } else {
      waiting.complete(url);
    }
  }

  void _handleMcpLoginResult(Map<String, dynamic> msg) {
    final name = msg['serverName'] as String? ?? '';
    if (name.isEmpty) return;
    final success = msg['success'] == true;
    final error = msg['error'] as String? ?? 'Sign-in failed.';
    _mcpLoginsPending.remove(name);
    final waiting = _mcpLoginUrls.remove(name);
    if (waiting != null && !waiting.isCompleted) {
      waiting.completeError(StateError(error));
    }
    if (success) {
      _mcpLoginErrors.remove(name);
    } else {
      _mcpLoginErrors[name] = error;
    }
    notifyListeners();
  }

  bool mcpLoginPending(String serverName) =>
      _mcpLoginsPending.contains(serverName);

  String? mcpLoginError(String serverName) => _mcpLoginErrors[serverName];

  /// Starts an OAuth sign-in for [serverName] and opens its authorization
  /// page in the server-side browser, where the OAuth callback on the
  /// server's 127.0.0.1 can land. Completes with the browser to show. The
  /// outcome arrives later as mcp_login_result.
  Future<ActiveBrowserSession> signInMcpServer(String serverName) async {
    final waiting = Completer<String>();
    _mcpLoginUrls[serverName] = waiting;
    _mcpLoginsPending.add(serverName);
    _mcpLoginErrors.remove(serverName);
    notifyListeners();
    try {
      _ws.sendMcpLogin(serverName);
      final url = await waiting.future.timeout(
        const Duration(seconds: 30),
        onTimeout: () => throw TimeoutException(
          'The server did not start the sign-in within 30 seconds.',
        ),
      );
      return await startBrowserSession(url: url);
    } catch (error) {
      _mcpLoginsPending.remove(serverName);
      _mcpLoginErrors[serverName] = switch (error) {
        TimeoutException(:final message?) => message,
        StateError(:final message) => message,
        _ => '$error',
      };
      notifyListeners();
      rethrow;
    } finally {
      if (identical(_mcpLoginUrls[serverName], waiting)) {
        _mcpLoginUrls.remove(serverName);
      }
    }
  }

  void _handleAuthStatus(Map<String, dynamic> msg) {
    final isAuthenticating = msg['isAuthenticating'] == true;
    final output = (msg['output'] as List?)?.cast<String>() ?? [];
    final error = msg['error'] as String?;

    // Extract URL from output lines
    String? url;
    for (final line in output) {
      final match = RegExp(r'https?://\S+').firstMatch(line);
      if (match != null) {
        url = match.group(0);
        break;
      }
    }

    if (url != null) {
      // Show the login URL as a tappable text message
      _messages.add(
        ChatMessage(
          id: 'auth_status_${DateTime.now().microsecondsSinceEpoch}',
          sender: MessageSender.assistant,
          type: MessageType.text,
          timestamp: DateTime.now(),
          textContent:
              'Claude login required. Open this link to authenticate:\n\n$url',
        ),
      );
    } else if (isAuthenticating) {
      _messages.add(
        ChatMessage(
          id: 'auth_status_${DateTime.now().microsecondsSinceEpoch}',
          sender: MessageSender.system,
          type: MessageType.taskNotification,
          timestamp: DateTime.now(),
          textContent: error ?? 'Authenticating with Claude...',
          toolName: error != null ? 'failed' : 'info',
          toolInput: actionResultNotice,
        ),
      );
    }
    notifyListeners();
  }

  void _handleRewindResult(Map<String, dynamic> msg) {
    final success = msg['success'] == true;
    final filesChanged = (msg['filesChanged'] as List?)?.length ?? 0;
    final error = msg['error'] as String?;
    final text = success
        ? 'Reverted $filesChanged file${filesChanged != 1 ? 's' : ''}'
        : 'Rewind failed: ${error ?? 'unknown error'}';
    _messages.add(
      ChatMessage(
        id: 'rewind_${DateTime.now().microsecondsSinceEpoch}',
        sender: MessageSender.system,
        type: MessageType.taskNotification,
        timestamp: DateTime.now(),
        textContent: text,
        toolName: success ? 'success' : 'failed',
        toolInput: actionResultNotice,
      ),
    );
    notifyListeners();
  }

  void setModel(String? model) {
    // Naming the session lets the server change it even when this connection
    // is attached elsewhere, and report an error instead of dropping it.
    _send({
      'type': 'set_model',
      'model': ?model,
      'sessionId': ?_activeSessionId,
    });
    if (model != null) _sessionModel = model;
    _normalizeEffortForSelectedModel();
    notifyListeners();
  }

  void setPermissionMode(String mode) {
    _send({'type': 'set_permission_mode', 'mode': mode});
    if (_permissionMode != mode) {
      _permissionMode = mode;
      _messages.add(_permissionModeMessage(mode));
    } else {
      _permissionMode = mode;
    }
    notifyListeners();
  }

  /// Card for a model change the server recorded, live or from history.
  /// [notice] marks a server warning: `refusal` when safeguards flagged a
  /// turn, `old_model` when a turn ran on an older model.
  ChatMessage _modelChangeMessage(String content, {String? notice}) {
    return ChatMessage(
      id: 'model_${DateTime.now().microsecondsSinceEpoch}',
      sender: MessageSender.system,
      type: MessageType.taskNotification,
      timestamp: DateTime.now(),
      textContent: content,
      toolName: switch (notice) {
        'refusal' => 'model_refusal',
        'old_model' => 'model_old',
        _ => 'model_change',
      },
    );
  }

  ChatMessage _permissionModeMessage(String mode) {
    return ChatMessage(
      id: 'permission_${DateTime.now().microsecondsSinceEpoch}',
      sender: MessageSender.system,
      type: MessageType.taskNotification,
      timestamp: DateTime.now(),
      textContent: 'Permission mode changed to ${_permissionModeLabel(mode)}',
      toolName: 'permission_mode',
    );
  }

  String _permissionModeLabel(String mode) {
    switch (mode) {
      case 'superYolo':
        return 'Super Yolo';
      case 'bypassPermissions':
        return 'Yolo';
      case 'default':
        return 'Ask';
      case 'auto':
        return 'Smart Auto';
      case 'acceptEdits':
        return 'Auto-Edit';
      case 'plan':
        if (_activeSessionBackend == 'codex') return 'Read Only';
        return 'Plan';
      default:
        return mode;
    }
  }

  void requestMcpStatus() {
    _ws.sendMcpStatus();
  }

  void reconnectMcpServer(String serverName) {
    _ws.sendMcpReconnect(serverName);
  }

  void toggleMcpServer(String serverName, bool enabled) {
    _ws.sendMcpToggle(serverName, enabled);
  }

  void rewindToMessage(String uuid) {
    _ws.sendRewind(uuid);
  }

  String get _activeRewindKey =>
      '${_activeSessionServerId ?? activeServerId}:$_activeSessionId';

  ConversationRewindStatus? get conversationRewindStatus =>
      _conversationRewinds[_activeRewindKey];

  void dismissConversationRewindNotice() {
    if (conversationRewindStatus?.pending == true) return;
    _conversationRewinds.remove(_activeRewindKey);
    notifyListeners();
  }

  void rewindConversation(String uuid, {bool rewindFiles = true}) {
    if (_activeSessionId == null || conversationRewindStatus?.pending == true) {
      return;
    }
    final key = _activeRewindKey;
    _conversationRewinds[key] = const ConversationRewindStatus(
      pending: true,
      message: 'Rewinding conversation…',
    );
    _conversationRewindTimers.remove(key)?.cancel();
    _conversationRewindTimers[key] = Timer(const Duration(minutes: 2), () {
      _conversationRewindTimers.remove(key);
      _conversationRewinds[key] = const ConversationRewindStatus(
        failed: true,
        message:
            'No rewind confirmation received. Reopen the session to check its history before retrying.',
      );
      notifyListeners();
    });
    unawaited(
      _sendDurableCommand(_activeSessionServerId ?? _activeServerId ?? '', {
        'type': 'rewind_conversation',
        'sessionId': _activeSessionId,
        'userMessageUuid': uuid,
        'rewindFiles': activeSessionBackend == 'codex' ? false : rewindFiles,
      }, 'Rewind conversation'),
    );
    notifyListeners();
  }

  void branchFromMessage(String uuid) {
    final sessionId = _activeSessionId;
    if (sessionId == null || sessionId.isEmpty) return;
    _ws.sendBranchFromMessage(sessionId, uuid);
  }

  void _handleRewindConversationResult(
    Map<String, dynamic> msg, {
    String? serverId,
  }) {
    final sessionId = msg['sessionId'] as String?;
    final ownerServerId = serverId ?? _activeSessionServerId;
    if (msg['dryRun'] != true && sessionId != null && ownerServerId != null) {
      final key = '$ownerServerId:$sessionId';
      _conversationRewindTimers.remove(key)?.cancel();
      if (msg['success'] == true) {
        _conversationRewinds.remove(key);
      } else {
        _conversationRewinds[key] = ConversationRewindStatus(
          failed: true,
          message: 'Rewind failed: ${msg['error'] ?? 'Unknown error'}',
        );
      }
    }
    if (msg['success'] == true &&
        msg['dryRun'] != true &&
        sessionId != null &&
        ownerServerId != null) {
      unawaited(_transcriptCache.invalidate(ownerServerId, sessionId));
    }
    if (sessionId != null && sessionId != _activeSessionId) return;
    if (serverId != null &&
        _activeSessionServerId != null &&
        serverId != _activeSessionServerId) {
      return;
    }
    final success = msg['success'] == true;
    final dryRun = msg['dryRun'] == true;
    if (dryRun) return; // dry-run previews are not shown as messages

    if (success) {
      if (msg['replayed'] == true) {
        // A recovered receipt describes an earlier rewind. Remove only that
        // deleted range; newer messages and active work must remain intact.
        _initialHistoryRequestId = null;
        _olderHistoryRequestId = null;
        _isLoadingMore = false;
        final retained = (msg['retainedThroughSeq'] as num?)?.toInt();
        final removed = (msg['removedThroughSeq'] as num?)?.toInt();
        if (retained != null && removed != null) {
          _messages.removeWhere(
            (message) =>
                message.sessionSeq != null &&
                message.sessionSeq! > retained &&
                message.sessionSeq! <= removed,
          );
        }
        notifyListeners();
        return;
      }
      if (msg['rewindIncludesTarget'] == true) {
        // The following authoritative history must not merge removed cards back.
        _subagentTasks.clear();
        _backgroundTasks.clear();
        _workflowTasks.clear();
        _todos = [];
        _contextUsage = null;
        _initialHistoryRequestId = null;
        _olderHistoryRequestId = null;
        _isLoadingMore = false;
      }
      // Truncate local messages at the rewind point
      final uuid = msg['userMessageUuid'] as String?;
      if (uuid != null) {
        final idx = _messages.indexWhere((m) => m.uuid == uuid);
        if (idx >= 0) {
          _messages.removeRange(
            msg['rewindIncludesTarget'] == true ? idx : idx + 1,
            _messages.length,
          );
        }
      }
      final retainedIds = _messages.map((message) => message.id).toSet();
      _pendingLocalUserMessageIds.retainAll(retainedIds);
      _pendingCacheUserPromptContent.removeWhere(
        (id, _) => !retainedIds.contains(id),
      );
      _markSessionIdle(
        sessionId,
        serverId: ownerServerId,
        notifyCompletion: false,
      );
      _sessionLiveState.setRunning(ownerServerId, sessionId, false);
      _isProcessing = false;
      _stopPromptRuntime();
      _clearLiveMessageStreams();
    }
    notifyListeners();
  }

  void _handleBranchResult(Map<String, dynamic> msg) {
    final success = msg['success'] == true;
    final newSessionId = msg['newSessionId'] as String?;
    final error = msg['error'] as String?;

    if (success && newSessionId != null && newSessionId.isNotEmpty) {
      _activeSessionId = newSessionId;
      _isProcessing = false;
      _stopPromptRuntime();
      _clearLiveMessageStreams();
      notifyListeners();
      requestSessionList();
    } else {
      _messages.add(
        ChatMessage(
          id: 'branch_${DateTime.now().microsecondsSinceEpoch}',
          sender: MessageSender.system,
          type: MessageType.taskNotification,
          timestamp: DateTime.now(),
          textContent: 'Branch failed: ${error ?? 'unknown error'}',
          toolName: 'failed',
          toolInput: actionResultNotice,
        ),
      );
      notifyListeners();
    }
  }

  void _handleUserMessageUuid(Map<String, dynamic> msg) {
    final uuid = msg['uuid'] as String?;
    if (uuid == null || uuid.isEmpty) return;
    final clientMessageId = msg['clientMessageId'] as String?;
    if (clientMessageId != null && clientMessageId.isNotEmpty) {
      // Saved in the transcript, so delivered, even when this conversation is
      // not the one on screen.
      if (_pendingPromptDispatches.containsKey(clientMessageId)) {
        _forgetOutgoing(clientMessageId);
      }
      final idx = _messages.indexWhere((m) => m.id == clientMessageId);
      if (idx >= 0) {
        _messages[idx].uuid = uuid;
        final content = msg['content'];
        if (content is String) {
          _messages[idx].attachments = _parseUserPrompt(content).attachments;
        }
        applyTranscriptPosition(_messages[idx], msg);
        _messages = orderByTranscriptPosition(_messages);
        // The UUID acknowledges that the server persisted this prompt, but an
        // older history request may still be in flight. Keep protecting the
        // optimistic bubble until an authoritative history response actually
        // contains the prompt; otherwise that stale response can erase it.
        if (_isPendingInjectedMessage(_messages[idx]) &&
            _pendingInjectedMessageCount > 0) {
          _pendingInjectedMessageCount--;
          _messages[idx].isPending = false;
          _messages[idx].injectionPriority = null;
        } else if (_messages[idx].injectionPriority == null &&
            _messages[idx].uploadProgress == null) {
          _messages[idx].isPending = false;
        }
        notifyListeners();
        return;
      }
    }
    // Several clients can watch one session at once, so the prompt text rides
    // along with the UUID. On the client that sent it the bubble is already
    // there and this only stamps it; anywhere else it is the whole message.
    final rawContent = msg['content'] as String? ?? '';
    final prompt = rawContent.isEmpty ? null : _parseUserPrompt(rawContent);
    bool livesAsCard(UserPromptNotice notice) =>
        notice.kind == UserPromptNoticeKind.scheduledTask ||
        notice.kind == UserPromptNoticeKind.scheduledReminder ||
        notice.kind == UserPromptNoticeKind.delegationQuestion ||
        notice.kind == UserPromptNoticeKind.sessionMessage;
    if (prompt != null &&
        prompt.notices.any(livesAsCard) &&
        !_messages.any(
          (message) =>
              message.uuid == uuid ||
              (msg['entryId'] != null && message.entryId == msg['entryId']),
        )) {
      final notice = prompt.notices.firstWhere(livesAsCard);
      final card = _userPromptNoticeCard(notice, 0, 0)..uuid = uuid;
      applyTranscriptPosition(card, msg);
      _messages = orderByTranscriptPosition([..._messages, card]);
      notifyListeners();
    }
    if (prompt != null &&
        (prompt.hidden ||
            (prompt.text.isEmpty && prompt.attachments.isEmpty))) {
      // A prompt with nothing to show has no bubble on any client, so there is
      // nothing here to stamp either.
      return;
    }
    final arrived = prompt == null
        ? null
        : _buildUserDisplayMessage(
            prompt.text,
            attachments: prompt.attachments,
          );

    // Find the most recent matching user text message without a UUID and
    // assign it. Matching on the text keeps a prompt sent from another client
    // from stamping a bubble this client is still waiting to have accepted.
    for (int i = _messages.length - 1; i >= 0; i--) {
      final m = _messages[i];
      if (m.sender == MessageSender.user &&
          (m.type == MessageType.text ||
              m.type == MessageType.skillInvocation) &&
          m.uuid == null &&
          (arrived == null ||
              (m.type == arrived.type &&
                  m.textContent == arrived.textContent &&
                  listEquals(
                    m.attachments.map((file) => file.path).toList(),
                    arrived.attachments.map((file) => file.path).toList(),
                  )))) {
        _forgetOutgoing(m.id);
        m.uuid = uuid;
        if (arrived != null) m.attachments = arrived.attachments;
        applyTranscriptPosition(m, msg);
        _messages = orderByTranscriptPosition(_messages);
        if (m.injectionPriority == null && m.uploadProgress == null) {
          m.isPending = false;
        }
        notifyListeners();
        return;
      }
    }

    if (arrived == null) return;
    arrived.uuid = uuid;
    applyTranscriptPosition(arrived, msg);
    _messages = orderByTranscriptPosition([..._messages, arrived]);
    notifyListeners();
  }

  void interruptQuery() {
    _ws.sendInterrupt();
  }

  /// Unwraps the markers the server bakes into a stored prompt. Used by both
  /// readers of a prompt: history on load, and a prompt another client sent.
  ParsedUserPrompt _parseUserPrompt(String content) => parseUserPrompt(
    content,
    decodeSecret: (json) {
      try {
        final metadata = Map<String, dynamic>.from(jsonDecode(json) as Map);
        return (
          label: metadata['label'] as String? ?? 'Secret',
          scope: metadata['scope'] as String? ?? 'session',
        );
      } catch (_) {
        return null;
      }
    },
  );

  ChatMessage _userPromptNoticeCard(
    UserPromptNotice notice,
    int offset,
    int index,
  ) {
    return promptNoticeMessage(
      notice,
      '${notice.toolName}_${DateTime.now().microsecondsSinceEpoch}'
      '_${offset}_$index',
    );
  }

  ChatMessage _buildUserDisplayMessage(
    String text, {
    List<MessageAttachment> attachments = const [],
  }) {
    if (attachments.isNotEmpty) {
      return ChatMessage.userText(text)..attachments = attachments;
    }
    final skillMessage = _buildSkillInvocationMessage(text);
    return skillMessage ?? ChatMessage.userText(text);
  }

  RegExpMatch? _parseCodexSlashInvocation(String text) {
    if (_activeSessionBackend != 'codex') return null;
    return RegExp(
      r'''^/(?:"([^"]+)"|'([^']+)'|([^\s]+))(?:\s+([\s\S]*))?$''',
    ).firstMatch(text.trim());
  }

  Map<String, dynamic>? _knownCodexSlashCommand(String text) {
    final match = _parseCodexSlashInvocation(text);
    if (match == null) return null;
    final rawName = match.group(1) ?? match.group(2) ?? match.group(3) ?? '';
    final name = _cleanSlashName(rawName);
    if (name.isEmpty) return null;
    return slashCommands.where((candidate) {
      return candidate['kind'] == 'command' &&
          _cleanSlashName((candidate['name'] ?? '').toString()).toLowerCase() ==
              name.toLowerCase();
    }).firstOrNull;
  }

  String _codexSlashInvocationName(RegExpMatch match) {
    return _cleanSlashName(
      match.group(1) ?? match.group(2) ?? match.group(3) ?? '',
    );
  }

  String _codexSlashInvocationArgs(RegExpMatch match) {
    return (match.group(4) ?? '').trim();
  }

  ChatMessage? _buildSkillInvocationMessage(String text) {
    final match = _parseCodexSlashInvocation(text);
    if (match == null) return null;

    final name = _codexSlashInvocationName(match);
    if (name.isEmpty) return null;
    final args = _codexSlashInvocationArgs(match);
    final command = slashCommands.where((candidate) {
      return candidate['kind'] == 'skill' &&
          _cleanSlashName((candidate['name'] ?? '').toString()).toLowerCase() ==
              name.toLowerCase();
    }).firstOrNull;
    if (command == null) return null;

    return ChatMessage.skillInvocation(
      name: name,
      args: args,
      description: (command['description'] ?? '').toString(),
      body: (command['body'] ?? '').toString(),
    );
  }

  bool _sendCodexSlashCommand(String text) {
    final match = _parseCodexSlashInvocation(text);
    if (match == null) return false;
    final name = _codexSlashInvocationName(match);
    if (name.isEmpty) return false;
    final args = _codexSlashInvocationArgs(match);

    _messages.add(ChatMessage.userText(text.trim()));
    _promptSuggestions = [];
    notifyListeners();

    if (name == 'fork') {
      if (_activeSessionId == null || _activeSessionId!.isEmpty) {
        _messages.add(_errorRow('codex_fork', 'No Codex session to fork'));
        notifyListeners();
        return true;
      }
      _send({'type': 'fork_session', 'sessionId': _activeSessionId});
      return true;
    }

    _send({
      'type': 'codex_slash_command',
      'name': name,
      'args': args,
      if (_activeSessionId != null) 'sessionId': _activeSessionId,
    });
    return true;
  }

  void _handleSessionCreated(Map<String, dynamic> msg, String? serverId) {
    final sessionId = msg['sessionId'] as String?;
    final replacesSessionId = msg['replacesSessionId'] as String?;
    String? previousTitle;
    final backend = normalizeHarnessBackend(msg['backend']?.toString());
    if (backend != null) _activeSessionBackend = backend;
    if (sessionId != null && sessionId.isNotEmpty) {
      final sessionServerId = serverId?.isNotEmpty == true
          ? serverId
          : _activeSessionServerId ?? _activeServerId;
      if (replacesSessionId != null && replacesSessionId.isNotEmpty) {
        previousTitle = _sessions
            .where(
              (session) =>
                  session.id == replacesSessionId &&
                  (sessionServerId == null ||
                      session.serverId == sessionServerId),
            )
            .firstOrNull
            ?.title;
        if (_activeSessionId == replacesSessionId) {
          previousTitle = replacementSessionTitle(
            previousTitle,
            _activeSessionTitle,
          );
        }
        _remapSessionIdentity(sessionServerId, replacesSessionId, sessionId);
      } else if (sessionId == _activeSessionId) {
        // Claude re-announces an open session on later turns, without a title.
        previousTitle = _activeSessionTitle;
      }
      if (_activeSessionId == null) _moveNewChatDrafts(sessionId);
      _activeSessionId = sessionId;
      if (serverId != null && serverId.isNotEmpty) {
        _activeSessionServerId = serverId;
      } else {
        _activeSessionServerId ??= _activeServerId;
      }
      if (_chatScreenVisible && _viewingSessionId == null) {
        _viewingSessionId = sessionId;
        _viewingServerId = _activeSessionServerId;
      }
      if (_activeSessionBackend == 'codex') {
        _sessionCodexFastModes[sessionId] = _codexFastMode;
      } else {
        _sessionClaudeAutoCompact.putIfAbsent(
          sessionId,
          () => _claudeAutoCompactEnabled,
        );
      }
      _loadPrepends();
    }
    _activeSessionCwd = msg['cwd'] as String?;
    _activeSessionTitle = replacementSessionTitle(
      previousTitle,
      msg['title'] as String?,
    );
    // Server echoes the backend on the second session_created (the one with
    // the real id). Capture it so the chat header label is right immediately.
    final permissionMode = msg['permissionMode'] as String?;
    if (permissionMode != null) _permissionMode = permissionMode;
    _requestActiveCodexMetadata();
    notifyListeners();
  }

  void _remapSessionIdentity(String? serverId, String oldId, String newId) {
    if (oldId.isEmpty || newId.isEmpty || oldId == newId) return;

    final pinChanged = moveSessionSetMember(_pinnedSessionIds, oldId, newId);
    final projectChanged = moveSessionMapEntry(_projects.members, oldId, newId);
    final muteChanged = moveSessionSetMember(_notifMutedSessions, oldId, newId);
    final draftChanged = moveSessionMapEntry(_sessionDrafts, oldId, newId);
    moveSessionMapEntry(_sessionDisallowedTools, oldId, newId);
    moveSessionMapEntry(_sessionAdditionalDirectories, oldId, newId);
    moveSessionMapEntry(_sessionSystemPrompts, oldId, newId);
    moveSessionMapEntry(_sessionCodexFastModes, oldId, newId);
    moveSessionMapEntry(_sessionClaudeAutoCompact, oldId, newId);
    moveSessionMapEntry(_sessionClaudeAutoCompactWindows, oldId, newId);
    _locallyClearedSessions.remove(oldId);

    if (serverId != null && serverId.isNotEmpty) {
      final oldKey = '$serverId::$oldId';
      final newKey = '$serverId::$newId';
      moveSessionMapEntry(_sessionMemories, oldKey, newKey);
      moveSessionMapEntry(_sessionMemoryErrors, oldKey, newKey);
      moveSessionSetMember(_loadingSessionMemories, oldKey, newKey);
      moveSessionMapEntry(_codexGoals, oldKey, newKey);
      moveSessionMapEntry(_codexGoalErrors, oldKey, newKey);
      moveSessionSetMember(_loadedCodexGoals, oldKey, newKey);
      moveSessionSetMember(_loadingCodexGoals, oldKey, newKey);
    }

    _sessionLiveState.remap(serverId, oldId, newId);
    if (_activeSessionId == oldId) _activeSessionId = newId;
    if (_viewingSessionId == oldId) {
      _viewingSessionId = newId;
      _viewingServerId = serverId;
    }

    if (pinChanged) {
      _persistPinnedSessions();
      account.recordRemoval(VaultList.pins, oldId);
    }
    if (projectChanged) {
      _persistProjects();
      account.recordRemoval(VaultList.members, oldId);
    }
    if (pinChanged || projectChanged) account.syncSoon();
    if (muteChanged) _persistMutedSessions();
    if (draftChanged) _persistDrafts();
  }

  void _handleSessionHistory(
    Map<String, dynamic> msg, {
    String? serverId,
    bool fromCache = false,
  }) {
    final historySessionId = msg['sessionId'] as String?;
    final decision = fromCache
        ? const SessionHistoryDecision(
            accept: true,
            kind: SessionHistoryKind.initial,
          )
        : gateSessionHistoryResponse(
            responseSessionId: historySessionId,
            activeSessionId: _activeSessionId,
            historyKind: msg['historyKind'] as String?,
            requestId: msg['requestId'] as String?,
            expectedInitialRequestId: _initialHistoryRequestId,
            expectedOlderRequestId: _olderHistoryRequestId,
            legacyAppend: msg['append'] == true,
            legacyLoadingMore: _isLoadingMore,
            hasVisibleMessages: _messages.isNotEmpty,
          );
    if (!decision.accept) return;

    final rawRunStats = msg['runStats'];
    if (historySessionId != null && rawRunStats is Map) {
      _applySessionRunStats(
        historySessionId,
        serverId,
        SessionRunStats.fromJson(Map<String, dynamic>.from(rawRunStats)),
      );
    }

    if ((decision.kind == SessionHistoryKind.initial ||
            decision.kind == SessionHistoryKind.delta) &&
        !fromCache) {
      _initialHistoryTimeout?.cancel();
      _initialHistoryTimeout = null;
      _initialHistoryRequestId = null;
      _initialHistoryRequestDispatched = false;
      _historyRefreshError = null;
      _initialHistoryAttempts = 0;
      _olderHistoryRequestId = null;
      _isLoadingMore = false;
    } else if (decision.kind == SessionHistoryKind.older) {
      _olderHistoryRequestId = null;
    }

    final liveBeforeSnapshot = [..._messages];
    final liveSubagentTasksBeforeSnapshot = _subagentTasks.map(
      (key, value) => MapEntry(key, Map<String, dynamic>.from(value)),
    );
    final rawMessages = normalizeSendFileHistoryEntries(
      msg['messages'] as List? ?? const [],
    ).where(hasCompleteTranscriptPosition).toList();
    final rawTaskStates = (msg['taskStates'] as List? ?? const [])
        .whereType<Map>()
        .map((entry) => Map<String, dynamic>.from(entry))
        .toList();
    final messageEntryIds = rawMessages
        .map((entry) => entry['entryId']?.toString() ?? '')
        .where((entryId) => entryId.isNotEmpty)
        .toSet();
    final historyEntries =
        <Map<String, dynamic>>[
          ...rawMessages,
          ...rawTaskStates.where(
            (entry) =>
                (entry['entryId']?.toString() ?? '').isEmpty ||
                !messageEntryIds.contains(entry['entryId'].toString()),
          ),
        ]..sort((left, right) {
          final leftSequence = (left['sessionSeq'] as num?)?.toInt();
          final rightSequence = (right['sessionSeq'] as num?)?.toInt();
          if (leftSequence == null || rightSequence == null) return 0;
          return leftSequence.compareTo(rightSequence);
        });
    final offset = (msg['offset'] as num?)?.toInt() ?? 0;
    final isRewind = msg['historyKind'] == 'rewind';
    final isDelta = decision.kind == SessionHistoryKind.delta;
    final isAppend = decision.kind == SessionHistoryKind.append || isDelta;
    final isPrepend = decision.kind == SessionHistoryKind.older;
    final isView = decision.kind == SessionHistoryKind.view;
    if (historySessionId != null &&
        _locallyClearedSessions.contains(historySessionId) &&
        rawMessages.isNotEmpty) {
      _isLoadingHistory = false;
      _isLoadingMore = false;
      notifyListeners();
      return;
    }
    final transcriptKey = _activeTranscriptKey(serverId);
    if (transcriptKey != null && historySessionId == _activeSessionId) {
      if (isAppend || isPrepend || isView) {
        _visibleTranscript.record(transcriptKey, rawMessages);
      } else {
        _visibleTranscript.replace(transcriptKey, rawMessages);
      }
    }

    // Silently restore todos from session_history (server includes current state)
    final rawTodos = msg['todos'] as List?;
    if (rawTodos != null) {
      _todos = rawTodos
          .map((t) => Map<String, dynamic>.from(t as Map))
          .toList();
      _reconcileTodoDismissals(_todos);
    }

    // Restore prompt suggestion tied to this session
    final suggestion = msg['promptSuggestion'] as String?;
    if (suggestion != null && suggestion.isNotEmpty) {
      _promptSuggestions = [suggestion];
    }

    var loaded = <ChatMessage>[];
    var historyPrevTodos = <Map<String, dynamic>>[];
    final historyBackgroundTasks = <String, Map<String, dynamic>>{};
    final historyWorkflowTasks = <String, Map<String, dynamic>>{};
    final skippedToolUseIds = <String>{};
    for (final entry in historyEntries) {
      final loadedStartIndex = loaded.length;
      final role = entry['role'] as String? ?? '';
      final content = entry['content'] as String? ?? '';

      switch (role) {
        case 'error':
          if (content.isNotEmpty) {
            final retrySessionId = historySessionId ?? _activeSessionId;
            loaded.add(
              ChatMessage.error(
                content,
                retrySessionId: entry['retryable'] == true
                    ? retrySessionId
                    : null,
              ),
            );
          }
          break;
        case 'user':
          final prompt = _parseUserPrompt(content);
          for (var i = 0; i < prompt.notices.length; i++) {
            loaded.add(_userPromptNoticeCard(prompt.notices[i], offset, i));
          }
          if (!prompt.hidden &&
              (prompt.text.isNotEmpty || prompt.attachments.isNotEmpty)) {
            final userMsg = _buildUserDisplayMessage(
              prompt.text,
              attachments: prompt.attachments,
            );
            // Restore uuid directly from history entry (for rewind support)
            userMsg.uuid = entry['uuid'] as String?;
            userMsg.clientMessageId = entry['clientMessageId'] as String?;
            loaded.add(userMsg);
          }
          break;
        case 'assistant':
          // A backend may withhold reasoning text. Preserve the completed
          // Thinking lifecycle from its duration/token metadata anyway.
          if (entry['thinking'] == true) {
            final m = ChatMessage.thinking();
            m.textContent = content;
            m.thinkingTokens = (entry['thinkingTokens'] as num?)?.toInt() ?? 0;
            m.thinkingDurationMs =
                (entry['thinkingDurationMs'] as num?)?.toInt() ?? 0;
            m.uuid = entry['uuid'] as String?;
            _applyTurnCorrelation(m, entry);
            m.parentToolUseId = entry['parentToolUseId'] as String?;
            loaded.add(m);
            break;
          }
          if (content.isNotEmpty) {
            // Detect tool summary from history
            if (entry['toolSummary'] == true) {
              final precedingIds =
                  (entry['precedingToolUseIds'] as List?)
                      ?.map((e) => e.toString())
                      .toList() ??
                  [];
              loaded.add(
                ChatMessage.toolSummary(
                  summary: content,
                  precedingToolUseIds: precedingIds,
                  parentToolUseId: entry['parentToolUseId'] as String?,
                  uuid: entry['uuid'] as String?,
                ),
              );
              break;
            }
            // Detect compact boundary markers from history
            final compactMatch = RegExp(
              r'^\[compact_boundary:(\d+):(\w+)\]$',
            ).firstMatch(content);
            if (compactMatch != null) {
              final preTokens = int.tryParse(compactMatch.group(1)!) ?? 0;
              final trigger = compactMatch.group(2) ?? 'auto';
              loaded.add(
                ChatMessage.compactBoundary(
                  trigger: trigger,
                  preTokens: preTokens,
                ),
              );
              break;
            }
            // Detect session lifecycle markers from history
            final lifecycleMatch = RegExp(
              r'^\[session_lifecycle:(start|end):([^\]]+)\]$',
            ).firstMatch(content);
            if (lifecycleMatch != null) {
              final lcEvent = lifecycleMatch.group(1)!;
              final lcDetail = lifecycleMatch.group(2)!;
              // Saved by older servers after each compaction.
              if (lcEvent == 'start' &&
                  lcDetail.split(':').first == 'compact') {
                break;
              }
              String lcText;
              if (lcEvent == 'start') {
                // Detail format: "source:model" or just "source"
                final parts = lcDetail.split(':');
                final model = parts.length > 1
                    ? parts.sublist(1).join(':')
                    : null;
                lcText =
                    'Session started${model != null && model.isNotEmpty ? ' ($model)' : ''}';
              } else {
                lcText =
                    'Session ended${lcDetail.isNotEmpty ? ' ($lcDetail)' : ''}';
              }
              loaded.add(
                ChatMessage(
                  id: 'lifecycle_hist_${DateTime.now().microsecondsSinceEpoch}_$offset',
                  sender: MessageSender.system,
                  type: MessageType.taskNotification,
                  timestamp: DateTime.now(),
                  textContent: lcText,
                  toolName: lcEvent == 'start'
                      ? 'session_start'
                      : 'session_end',
                ),
              );
              break;
            }
            // Detect CWD change markers from history — update session CWD silently
            final cwdMatch = RegExp(
              r'^\[cwd_changed:(.+)\]$',
            ).firstMatch(content);
            if (cwdMatch != null) {
              _activeSessionCwd = cwdMatch.group(1);
              break; // Don't render a chat message for CWD changes
            }
            // Detect task status notifications from history
            final taskMatch = RegExp(
              r'^\[Task (\w+)\] (.*)$',
            ).firstMatch(content);
            if (taskMatch != null) {
              final status = taskMatch.group(1) ?? 'completed';
              final summary = taskMatch.group(2) ?? '';
              loaded.add(
                ChatMessage(
                  id: 'task_hist_${DateTime.now().microsecondsSinceEpoch}_$offset',
                  sender: MessageSender.system,
                  type: MessageType.taskNotification,
                  timestamp: DateTime.now(),
                  textContent: summary,
                  toolName: status,
                ),
              );
              break;
            }
            // Detect IBS auth card from history — load as NOT answered;
            // a subsequent ibs_auth_result entry will mark it answered
            final ibsAuthMatch = RegExp(
              r'^\[ibs_auth:(.+)\]$',
            ).firstMatch(content);
            if (ibsAuthMatch != null) {
              final authRequestId = ibsAuthMatch.group(1) ?? '';
              final rawAuthRequest = entry['authRequest'];
              final authRequest = rawAuthRequest is Map
                  ? Map<String, dynamic>.from(rawAuthRequest)
                  : const <String, dynamic>{};
              final startUrl =
                  authRequest['kind'] == 'ibs' &&
                      authRequest['requestId'] == authRequestId
                  ? authRequest['startUrl'] as String?
                  : null;
              final rawOrigins = authRequest['captureOrigins'];
              final captureOrigins = rawOrigins is List
                  ? rawOrigins.whereType<String>().toList(growable: false)
                  : <String>[];
              loaded.add(
                ChatMessage.ibsAuth(
                  authRequestId: authRequestId,
                  startUrl: startUrl,
                  captureOrigins: captureOrigins,
                ),
              );
              if (startUrl != null && captureOrigins.isNotEmpty) {
                if (serverId != null && serverId.isNotEmpty) {
                  _authRequestServers[authRequestId] = serverId;
                }
                if (historySessionId != null && historySessionId.isNotEmpty) {
                  _authRequestSessions[authRequestId] = historySessionId;
                }
              }
              break;
            }
            // Detect IBS auth result from history — mark the matching card answered
            final ibsResultMatch = RegExp(
              r'^\[ibs_auth_result:(success|failure):(\d+):(.+)\]$',
            ).firstMatch(content);
            if (ibsResultMatch != null) {
              final success = ibsResultMatch.group(1) == 'success';
              final message = ibsResultMatch.group(3) ?? '';
              // Apply the durable validation result to the original card.
              var matchedCard = false;
              for (int i = loaded.length - 1; i >= 0; i--) {
                if (loaded[i].type == MessageType.ibsAuth &&
                    !loaded[i].answered) {
                  loaded[i].answered = true;
                  loaded[i].isPending = false;
                  loaded[i].answers = {
                    'status': success ? 'success' : 'failure',
                    'message': message,
                  };
                  matchedCard = true;
                  break;
                }
              }
              if (!matchedCard) {
                loaded.add(
                  ChatMessage(
                    id: 'ibs_result_${DateTime.now().microsecondsSinceEpoch}_$offset',
                    sender: MessageSender.system,
                    type: MessageType.taskNotification,
                    timestamp: DateTime.now(),
                    textContent: message,
                    toolName: success ? 'ibs_auth_success' : 'ibs_auth_failure',
                  ),
                );
              }
              break;
            }
            // Detect Claude auth card from history
            final claudeAuthMatch = RegExp(
              r'^\[claude_auth:(.+)\]$',
            ).firstMatch(content);
            if (claudeAuthMatch != null) {
              // Expire all previous auth cards — only the latest is valid
              for (final m in loaded) {
                if (m.type == MessageType.claudeAuth && !m.answered) {
                  m.expired = true;
                }
              }
              final url = claudeAuthMatch.group(1) ?? '';
              loaded.add(
                ChatMessage(
                  id: 'claude_auth_hist_${DateTime.now().microsecondsSinceEpoch}_$offset',
                  sender: MessageSender.system,
                  type: MessageType.claudeAuth,
                  timestamp: DateTime.now(),
                  textContent: url,
                ),
              );
              break;
            }
            // Detect Claude auth result from history
            final claudeAuthResultMatch = RegExp(
              r'^\[claude_auth_result:(success|failure)\]$',
            ).firstMatch(content);
            if (claudeAuthResultMatch != null) {
              final success = claudeAuthResultMatch.group(1) == 'success';
              // Mark previous claude_auth card as submitted
              for (int i = loaded.length - 1; i >= 0; i--) {
                if (loaded[i].type == MessageType.claudeAuth) {
                  loaded[i].answered = true;
                  break;
                }
              }
              loaded.add(
                ChatMessage(
                  id: 'claude_auth_result_hist_${DateTime.now().microsecondsSinceEpoch}_$offset',
                  sender: MessageSender.system,
                  type: MessageType.taskNotification,
                  timestamp: DateTime.now(),
                  textContent: success
                      ? 'Authentication successful. You can send your message again.'
                      : 'Authentication failed.',
                  toolName: success ? 'success' : 'failed',
                  toolInput: actionResultNotice,
                ),
              );
              break;
            }
            // Detect Outlook auth card from history
            final outlookAuthMatch = RegExp(
              r'^\[outlook_auth:(.+)\]$',
            ).firstMatch(content);
            if (outlookAuthMatch != null) {
              final authRequestId = outlookAuthMatch.group(1) ?? '';
              final rawAuthRequest = entry['authRequest'];
              final authRequest = rawAuthRequest is Map
                  ? Map<String, dynamic>.from(rawAuthRequest)
                  : const <String, dynamic>{};
              final startUrl =
                  authRequest['kind'] == 'outlook' &&
                      authRequest['requestId'] == authRequestId
                  ? authRequest['startUrl'] as String?
                  : null;
              final rawOrigins = authRequest['captureOrigins'];
              final captureOrigins = rawOrigins is List
                  ? rawOrigins.whereType<String>().toList(growable: false)
                  : <String>[];
              loaded.add(
                ChatMessage.outlookAuth(
                  authRequestId: authRequestId,
                  startUrl: startUrl,
                  captureOrigins: captureOrigins,
                ),
              );
              if (startUrl != null && captureOrigins.isNotEmpty) {
                if (serverId != null && serverId.isNotEmpty) {
                  _authRequestServers[authRequestId] = serverId;
                }
                if (historySessionId != null && historySessionId.isNotEmpty) {
                  _authRequestSessions[authRequestId] = historySessionId;
                }
              }
              break;
            }
            // Detect Outlook auth result from history
            final outlookResultMatch = RegExp(
              r'^\[outlook_auth_result:(success|failure):(.+)\]$',
            ).firstMatch(content);
            if (outlookResultMatch != null) {
              final success = outlookResultMatch.group(1) == 'success';
              final message = outlookResultMatch.group(2) ?? '';
              for (int i = loaded.length - 1; i >= 0; i--) {
                if (loaded[i].type == MessageType.outlookAuth &&
                    !loaded[i].answered) {
                  loaded[i].answered = true;
                  break;
                }
              }
              loaded.add(
                ChatMessage(
                  id: 'outlook_result_${DateTime.now().microsecondsSinceEpoch}_$offset',
                  sender: MessageSender.system,
                  type: MessageType.taskNotification,
                  timestamp: DateTime.now(),
                  textContent: message,
                  toolName: success
                      ? 'outlook_auth_success'
                      : 'outlook_auth_failure',
                ),
              );
              break;
            }
            // Detect server restart initiated from history
            final restartMatch = RegExp(
              r'^\[Server restart .*\]$',
            ).firstMatch(content);
            if (restartMatch != null) {
              loaded.add(
                ChatMessage(
                  id: 'restart_hist_${DateTime.now().microsecondsSinceEpoch}_$offset',
                  sender: MessageSender.system,
                  type: MessageType.taskNotification,
                  timestamp: DateTime.now(),
                  textContent: content.substring(1, content.length - 1),
                  toolName: 'restarted',
                ),
              );
              break;
            }
            // Strip system XML from history text
            var cleaned = content
                .replaceAll(systemNoiseRegex, '')
                .replaceAll(_taskNotifRegex, '')
                .trim();
            if (cleaned.isNotEmpty) {
              final m = ChatMessage.assistantText('');
              m.textContent = cleaned;
              m.uuid = entry['uuid'] as String?;
              _applyTurnCorrelation(m, entry);
              m.messagePhase = entry['messagePhase'] as String?;
              m.parentToolUseId = entry['parentToolUseId'] as String?;
              loaded.add(m);
            }
          }
          break;
        case 'notification':
          if (content.isNotEmpty) {
            final status = entry['status'] as String? ?? 'info';
            final originToolUseId = entry['originToolUseId'] as String?;
            final commandName = entry['commandName'] as String?;
            final commandPayload = entry['commandPayload'] is Map
                ? Map<String, dynamic>.from(entry['commandPayload'] as Map)
                : null;
            if (commandName != null && commandPayload != null) {
              loaded.add(
                ChatMessage.codexCommand(
                  command: commandName,
                  summary: content,
                  status: status,
                  payload: commandPayload,
                ),
              );
              break;
            }
            final completedBashCard =
                originatingBashCardForTerminalTaskNotification(
                  [..._messages, ...loaded],
                  status: status,
                  originToolUseId: originToolUseId,
                );
            if (completedBashCard != null) {
              completedBashCard.toolStreaming = false;
              completedBashCard.isBackgrounded = false;
              completedBashCard.toolInput?['_task_status'] = status;
              break;
            }
            final notifMsg = ChatMessage(
              id: 'notif_${DateTime.now().microsecondsSinceEpoch}_$offset',
              sender: MessageSender.system,
              type: MessageType.taskNotification,
              timestamp: DateTime.now(),
              textContent: content,
              toolName: status,
              toolInput: entry['toolInput'] is Map
                  ? Map<String, dynamic>.from(entry['toolInput'] as Map)
                  : null,
            );
            notifMsg.originToolUseId = originToolUseId;
            notifMsg.parentToolUseId =
                entry['parentToolUseId'] as String? ?? originToolUseId;
            loaded.add(notifMsg);
          }
          break;
        case 'task_state':
          final taskId = entry['taskId']?.toString() ?? '';
          final taskKind = entry['taskKind']?.toString() ?? 'background';
          final status = entry['status']?.toString() ?? 'running';
          final description =
              entry['taskDescription']?.toString() ??
              entry['taskSubject']?.toString() ??
              content;
          if (taskKind == 'claude_task' && taskId.isNotEmpty) {
            final existingIndex = historyPrevTodos.indexWhere(
              (todo) =>
                  todo['source'] == 'claude_tasks' &&
                  (todo['id']?.toString() == taskId ||
                      todo['taskId']?.toString() == taskId),
            );
            if (status == 'deleted') {
              if (existingIndex >= 0) historyPrevTodos.removeAt(existingIndex);
              break;
            }
            final subject =
                entry['taskSubject']?.toString().trim().isNotEmpty == true
                ? entry['taskSubject'].toString()
                : description.isNotEmpty
                ? description
                : 'Task #$taskId';
            final task = <String, dynamic>{
              if (existingIndex >= 0) ...historyPrevTodos[existingIndex],
              'id': taskId,
              'taskId': taskId,
              'content': subject,
              'activeForm': subject,
              'status': status,
              'source': 'claude_tasks',
              if (entry['taskDescription'] != null)
                'description': entry['taskDescription'],
              if (entry['teammateName'] != null)
                'teammateName': entry['teammateName'],
            };
            if (existingIndex >= 0) {
              historyPrevTodos[existingIndex] = task;
            } else {
              historyPrevTodos.add(task);
            }
            break;
          }

          final originToolUseId =
              entry['originToolUseId']?.toString() ??
              entry['toolUseId']?.toString() ??
              '';
          if (taskKind == 'workflow' && taskId.isNotEmpty) {
            final restored = entry['workflowState'] is Map
                ? Map<String, dynamic>.from(entry['workflowState'] as Map)
                : <String, dynamic>{};
            restored.addAll({
              'taskId': taskId,
              if (originToolUseId.isNotEmpty) 'toolUseId': originToolUseId,
              'workflowName':
                  restored['workflowName'] ??
                  entry['taskSubject'] ??
                  description,
              'summary': restored['summary'] ?? description,
              'status': restored['status'] ?? status,
              'taskType': 'local_workflow',
              'source': 'claude',
            });
            historyWorkflowTasks[taskId] = restored;

            if (originToolUseId.isNotEmpty) {
              final loadedIndex = loaded.lastIndexWhere(
                (message) =>
                    message.type == MessageType.toolCall &&
                    message.toolUseId == originToolUseId,
              );
              ChatMessage? card = loadedIndex >= 0 ? loaded[loadedIndex] : null;
              if (card == null && isAppend) {
                final existingIndex = _messages.lastIndexWhere(
                  (message) =>
                      message.type == MessageType.toolCall &&
                      message.toolUseId == originToolUseId,
                );
                if (existingIndex >= 0) card = _messages[existingIndex];
              }
              if (card == null && entry['skipTranscript'] != true) {
                card = ChatMessage.toolCall(
                  tool: 'Workflow',
                  input: {
                    'workflow_name': restored['workflowName'],
                    'summary': restored['summary'],
                  },
                  toolUseId: originToolUseId,
                );
                loaded.add(card);
              }
              if (card != null) {
                final restoredStatus = restored['status']?.toString() ?? status;
                final active =
                    restoredStatus == 'pending' ||
                    restoredStatus == 'running' ||
                    restoredStatus == 'paused';
                card.toolStreaming = active;
                card.isBackgrounded = active;
                card.backgroundTaskId = taskId;
                card.toolInput?['_workflow_state'] = restored;
                card.toolInput?['_task_status'] = restoredStatus;
                card.toolInput?['_task_id'] = taskId;
                if (!active &&
                    restored['resultPreview']?.toString().isNotEmpty == true) {
                  card.toolOutput = restored['resultPreview'].toString();
                }
              }
            }
            break;
          }
          if (taskKind == 'subagent' &&
              taskId.isNotEmpty &&
              originToolUseId.isNotEmpty) {
            final loadedIndex = loaded.lastIndexWhere(
              (message) =>
                  message.type == MessageType.toolCall &&
                  message.toolUseId == originToolUseId,
            );
            ChatMessage? card = loadedIndex >= 0 ? loaded[loadedIndex] : null;
            if (card == null && isAppend) {
              final existingIndex = _messages.lastIndexWhere(
                (message) =>
                    message.type == MessageType.toolCall &&
                    message.toolUseId == originToolUseId,
              );
              if (existingIndex >= 0) card = _messages[existingIndex];
            }
            if (card == null && entry['skipTranscript'] != true) {
              final synthetic = ChatMessage.toolCall(
                tool: 'Agent',
                input: {
                  'description': description.isNotEmpty
                      ? description
                      : 'Sub agent task',
                  'prompt':
                      (entry['toolInput'] as Map?)?['prompt']?.toString() ?? '',
                  'subagent_type': entry['subagentType']?.toString() ?? '',
                },
                toolUseId: originToolUseId,
              );
              synthetic.parentToolUseId = entry['parentToolUseId']?.toString();
              loaded.add(synthetic);
              card = synthetic;
            }
            if (card != null) {
              final active =
                  status == 'pending' ||
                  status == 'running' ||
                  status == 'paused';
              card.toolStreaming = active;
              card.isBackgrounded = active && entry['isBackgrounded'] == true;
              card.backgroundTaskId = taskId;
              card.toolInput?['_task_id'] = taskId;
              card.toolInput?['_task_status'] = status;
              card.toolInput?['_is_backgrounded'] =
                  entry['isBackgrounded'] == true;
              // The model that answered, which the call may only have named
              // loosely ("fable") or not at all.
              if (entry['toolInput'] case {'model': final String model}) {
                card.toolInput?['model'] = model;
              }
              if (description.isNotEmpty) {
                card.toolInput?['description'] = description;
              }
              if (entry['progressSummary'] != null) {
                card.toolInput?['_progress_summary'] = entry['progressSummary'];
              }
              if (entry['lastToolName'] != null) {
                card.toolInput?['_last_tool_name'] = entry['lastToolName'];
              }
              if (entry['taskUsage'] is Map) {
                card.toolInput?['_task_usage'] = Map<String, dynamic>.from(
                  entry['taskUsage'] as Map,
                );
              }
              if (!active && content.isNotEmpty) {
                card.toolOutput ??= content;
              }
            }
            break;
          }

          if (taskKind == 'background' && taskId.isNotEmpty) {
            final active =
                status == 'pending' ||
                status == 'running' ||
                status == 'paused';
            // A foreground command's card is enough; only backgrounded work
            // gets a pane row.
            if (active && entry['isBackgrounded'] != false) {
              historyBackgroundTasks[taskId] = {
                'status': status,
                'summary': description.isNotEmpty
                    ? description
                    : 'Background task',
                'taskType': entry['taskType'],
                'source': 'claude_sdk',
                if (originToolUseId.isNotEmpty)
                  'originToolUseId': originToolUseId,
                if (entry['progressSummary'] != null)
                  'progressSummary': entry['progressSummary'],
                if (entry['taskUsage'] is Map)
                  'usage': Map<String, dynamic>.from(entry['taskUsage'] as Map),
              };
            }
            if (originToolUseId.isEmpty) break;
            final loadedIndex = loaded.lastIndexWhere(
              (message) =>
                  message.type == MessageType.toolCall &&
                  message.toolUseId == originToolUseId,
            );
            ChatMessage? card = loadedIndex >= 0 ? loaded[loadedIndex] : null;
            if (card == null && isAppend) {
              final existingIndex = _messages.lastIndexWhere(
                (message) =>
                    message.type == MessageType.toolCall &&
                    message.toolUseId == originToolUseId,
              );
              if (existingIndex >= 0) card = _messages[existingIndex];
            }
            if (card != null) {
              card.toolStreaming = active;
              card.isBackgrounded = active && entry['isBackgrounded'] == true;
              card.backgroundTaskId = taskId;
              card.toolInput?['_task_id'] = taskId;
              card.toolInput?['_task_status'] = status;
              if (description.isNotEmpty) {
                card.toolInput?['description'] = description;
              }
              if (entry['progressSummary'] != null) {
                card.toolInput?['_progress_summary'] = entry['progressSummary'];
              }
              if (entry['lastToolName'] != null) {
                card.toolInput?['_last_tool_name'] = entry['lastToolName'];
              }
              if (!active && content.isNotEmpty) {
                card.toolOutput ??= content;
              }
            }
          }
          break;
        case 'model_change':
          if (content.isNotEmpty) {
            loaded.add(
              _modelChangeMessage(
                content,
                notice: entry['modelNotice'] as String?,
              ),
            );
          }
          break;
        case 'permission_mode':
          final mode = entry['permissionMode'] as String?;
          if (mode != null && mode.isNotEmpty) {
            _permissionMode = mode;
            loaded.add(_permissionModeMessage(mode));
          }
          break;
        case 'monitor':
          // Restore monitor output cards from history
          if (content.isNotEmpty) {
            final monitorTaskId = entry['taskId'] as String? ?? '';
            final monitorDesc = entry['description'] as String? ?? 'Monitor';
            final monitorEntryId = entry['entryId'] as String?;
            final monitorInput = Map<String, dynamic>.from(
              (entry['toolInput'] as Map?) ?? const {},
            );
            final isMonitorSnapshot = monitorInput['snapshot'] == true;
            // Accumulate into an existing monitor card for this taskId, or create new
            ChatMessage? existingMonitor;
            for (int i = loaded.length - 1; i >= 0; i--) {
              if (loaded[i].type == MessageType.monitorOutput &&
                  loaded[i].toolUseId == monitorTaskId) {
                existingMonitor = loaded[i];
                break;
              }
            }
            if (existingMonitor != null) {
              final sameRevisionedCard =
                  isMonitorSnapshot ||
                  (monitorEntryId != null &&
                      monitorEntryId.isNotEmpty &&
                      existingMonitor.entryId == monitorEntryId);
              if (sameRevisionedCard) {
                existingMonitor.toolOutput = content;
                existingMonitor.textContent = monitorDesc;
                applyTranscriptPosition(existingMonitor, entry);
              } else {
                final previous = existingMonitor.toolOutput ?? '';
                if (previous != content && !previous.endsWith('\n$content')) {
                  existingMonitor.toolOutput = previous.isEmpty
                      ? content
                      : '$previous\n$content';
                }
              }
            } else {
              loaded.add(
                ChatMessage(
                  id: 'monitor_${monitorTaskId}_${DateTime.now().microsecondsSinceEpoch}_$offset',
                  sender: MessageSender.system,
                  type: MessageType.monitorOutput,
                  timestamp: DateTime.now(),
                  textContent: monitorDesc,
                  toolUseId: monitorTaskId,
                  toolOutput: content,
                ),
              );
            }
          }
          break;
        case 'user_uuid':
          // Retroactively assign UUID to the most recent user message
          final userUuid = content;
          if (userUuid.isNotEmpty) {
            for (int i = loaded.length - 1; i >= 0; i--) {
              if (loaded[i].sender == MessageSender.user &&
                  loaded[i].type == MessageType.text &&
                  loaded[i].uuid == null) {
                loaded[i].uuid = userUuid;
                break;
              }
            }
          }
          break;
        case 'tool_call':
          final toolName = normalizeSocketAgentToolName(
            entry['toolName'] as String? ?? 'Tool',
          );
          final rawToolInput = entry['toolInput'];
          final toolInput = rawToolInput is Map
              ? Map<String, dynamic>.from(rawToolInput)
              : <String, dynamic>{};
          final toolUseId = entry['toolUseId'] as String? ?? '';
          if (toolName == 'Agent' &&
              _codexAgentControlTypes.contains(
                toolInput['subagent_type'] as String? ?? '',
              )) {
            if (toolUseId.isNotEmpty) skippedToolUseIds.add(toolUseId);
            break;
          }
          if (toolName == 'SendFile') {
            final filePath = toolInput['file_path'] as String? ?? '';
            if (filePath.isNotEmpty) {
              final historyFileId =
                  entry['fileId'] as String? ??
                  toolInput['_file_id'] as String? ??
                  _filePathToId[_filePathKey(filePath)] ??
                  _stableFileTransferId(_filePathKey(filePath));
              final historyFileName =
                  entry['fileName'] as String? ?? filePath.split('/').last;
              final historyFileSize = (entry['fileSize'] as num?)?.toInt();
              final historyFileVersion = entry['fileVersion']?.toString();
              final historyDownloadPath = resolveHistoricalSendFileDownloadPath(
                entry,
                _serverFiles[historyFileId] ?? filePath,
              );
              _serverFiles[historyFileId] = historyDownloadPath;
              _serverFileNames[historyFileId] = historyFileName;
              if (historyFileSize != null && historyFileSize > 0) {
                _serverFileSizes[historyFileId] = historyFileSize;
              }
              if (historyFileVersion != null && historyFileVersion.isNotEmpty) {
                _serverFileVersions[historyFileId] = historyFileVersion;
              }
              toolInput['_file_id'] = historyFileId;
              toolInput['_file_name'] = historyFileName;
              if (historyFileSize != null && historyFileSize > 0) {
                toolInput['_file_size'] = historyFileSize;
              }
              _filePathToId[_filePathKey(filePath)] = historyFileId;
              final activeServerId = _activeSessionServerId ?? _activeServerId;
              if (activeServerId != null && activeServerId.isNotEmpty) {
                _downloadServerIds[historyFileId] = activeServerId;
              }
              if (historySessionId != null && historySessionId.isNotEmpty) {
                _downloadSessionIds[historyFileId] = historySessionId;
              }
            }
          }
          if (toolName.endsWith('RequestSecureInput')) {
            if (toolUseId.isNotEmpty) skippedToolUseIds.add(toolUseId);
            break;
          }
          if (toolName == 'NotifyUser') {
            if (toolUseId.isNotEmpty) skippedToolUseIds.add(toolUseId);
            break;
          }
          if (toolName == 'HtmlPlan') {
            if (toolUseId.isNotEmpty) skippedToolUseIds.add(toolUseId);
            break;
          }
          final toolCallMsg = ChatMessage.toolCall(
            tool: toolName,
            input: toolInput,
            toolUseId: toolUseId,
          );
          toolCallMsg.uuid = entry['uuid'] as String?;
          toolCallMsg.parentToolUseId = entry['parentToolUseId'] as String?;
          final orphanResult = _toolEventReconciler.takeResult(toolUseId);
          if (orphanResult != null) {
            toolCallMsg.toolOutput = orphanResult.output;
            toolCallMsg.fullOutputBytes = orphanResult.fullOutputBytes;
            if (orphanResult.subagentStatus != null) {
              toolCallMsg.toolInput?['_task_status'] = subagentDisplayStatus(
                orphanResult.subagentStatus,
              );
            }
            toolCallMsg.toolStreaming = orphanResult.backgroundPending;
            toolCallMsg.isBackgrounded = orphanResult.backgroundPending;
            if (orphanResult.backgroundPending) {
              toolCallMsg.backgroundTaskId = toolUseId;
            }
          }
          loaded.add(toolCallMsg);
          break;
        case 'tool_result':
          final toolUseId = entry['toolUseId'] as String? ?? '';
          if (skippedToolUseIds.contains(toolUseId)) break;
          final output = entry['toolOutput'] as String? ?? '';
          final backgroundPending = entry['backgroundPending'] == true;
          final fullOutputBytes = (entry['fullOutputBytes'] as num?)?.toInt();
          // Skip TodoWrite boilerplate results
          if (output.startsWith('Todos have been modified successfully')) break;
          final idx = loaded.lastIndexWhere(
            (m) => m.type == MessageType.toolCall && m.toolUseId == toolUseId,
          );
          if (idx >= 0) {
            loaded[idx].toolOutput = output;
            loaded[idx].fullOutputBytes = fullOutputBytes;
            if (entry['subagentStatus'] != null) {
              loaded[idx].toolInput?['_task_status'] = subagentDisplayStatus(
                entry['subagentStatus'],
              );
            }
            loaded[idx].toolStreaming = backgroundPending;
            loaded[idx].isBackgrounded = backgroundPending;
            if (backgroundPending) {
              loaded[idx].backgroundTaskId ??= toolUseId;
            }
          } else if (output.trim().isNotEmpty) {
            final existingIdx = isAppend
                ? _messages.lastIndexWhere(
                    (m) =>
                        m.type == MessageType.toolCall &&
                        m.toolUseId == toolUseId,
                  )
                : -1;
            if (existingIdx >= 0) {
              _messages[existingIdx].toolOutput = output;
              _messages[existingIdx].fullOutputBytes = fullOutputBytes;
              if (entry['subagentStatus'] != null) {
                _messages[existingIdx].toolInput?['_task_status'] =
                    subagentDisplayStatus(entry['subagentStatus']);
              }
              _messages[existingIdx].toolStreaming = backgroundPending;
              _messages[existingIdx].isBackgrounded = backgroundPending;
              if (backgroundPending) {
                _messages[existingIdx].backgroundTaskId ??= toolUseId;
              }
            } else {
              _toolEventReconciler.bufferResult(
                toolUseId,
                output,
                subagentStatus: entry['subagentStatus'] as String?,
                parentToolUseId: entry['parentToolUseId'] as String?,
                backgroundPending: backgroundPending,
                fullOutputBytes: fullOutputBytes,
              );
            }
          }
          break;
        case 'tool_image':
          // Attach image to matching tool_call — request file from server
          final imgToolUseId = entry['toolUseId'] as String? ?? '';
          final imgFilePath = entry['filePath'] as String? ?? '';
          final imgMimeType = entry['mimeType'] as String? ?? 'image/png';
          if (imgFilePath.isNotEmpty && imgToolUseId.isNotEmpty) {
            final idx = loaded.lastIndexWhere(
              (m) =>
                  m.type == MessageType.toolCall && m.toolUseId == imgToolUseId,
            );
            if (idx >= 0) {
              loaded[idx].toolImageFilePath = imgFilePath;
              loaded[idx].toolImageMimeType = imgMimeType;
              // A reconnect sends the history again. Keep the picture the
              // open chat already has; fetch the rest once history is loaded.
              final shown = _messages
                  .where(
                    (m) =>
                        m.toolUseId == imgToolUseId &&
                        m.type == MessageType.toolCall &&
                        m.toolImageFilePath == imgFilePath &&
                        m.toolImageData?.isNotEmpty == true,
                  )
                  .lastOrNull;
              if (shown != null) {
                loaded[idx].toolImageData = shown.toolImageData;
              } else {
                _pendingImageLoads.add({
                  'toolUseId': imgToolUseId,
                  'filePath': imgFilePath,
                });
              }
            }
          }
          break;
        case 'codex_plan':
          final turnId = entry['toolUseId'] as String? ?? '';
          final input = (entry['toolInput'] as Map<String, dynamic>?) ?? {};
          final explanation =
              input['explanation'] as String? ??
              entry['content'] as String? ??
              '';
          final rawSteps = input['steps'] as List? ?? const [];
          final steps = rawSteps
              .whereType<Map>()
              .map((step) => Map<String, dynamic>.from(step))
              .toList();
          if (steps.isNotEmpty || explanation.trim().isNotEmpty) {
            final planMessage = ChatMessage.codexPlan(
              turnId: turnId,
              explanation: explanation,
              steps: steps,
            );
            final idx = loaded.lastIndexWhere(
              (m) => m.type == MessageType.codexPlan && m.toolUseId == turnId,
            );
            if (idx >= 0) {
              loaded[idx] = planMessage;
            } else {
              loaded.add(planMessage);
            }
          }
          break;
        case 'todos_update':
          // Legacy: old history entries had inline todos diffs — skip them.
          // Current state is restored via the 'todos' field on session_history.
          try {
            historyPrevTodos = (jsonDecode(content) as List)
                .map((t) => Map<String, dynamic>.from(t as Map))
                .toList();
          } catch (_) {}
          break;
        case 'question':
          final questionId = entry['questionId'] as String? ?? '';
          final rawQuestions = entry['questions'] as List? ?? [];
          final questions = rawQuestions
              .map((q) => QuestionItem.fromJson(q as Map<String, dynamic>))
              .toList();
          final answered = entry['answered'] as bool? ?? false;
          final answers = (entry['answers'] as Map?)?.map(
            (key, value) => MapEntry(key.toString(), value.toString()),
          );
          Map<String, String>? emailPreview;
          if (entry['emailPreview'] != null) {
            final ep = entry['emailPreview'] as Map<String, dynamic>;
            emailPreview = ep.map((k, v) => MapEntry(k, v.toString()));
          }
          final qMsg = ChatMessage.question(
            questionId: questionId,
            questions: questions,
            emailPreview: emailPreview,
            answers: answers,
            asyncQuestion: entry['asyncQuestion'] == true,
          );
          qMsg.answered = answered;
          final existingIdx = loaded.lastIndexWhere(
            (message) =>
                message.type == MessageType.question &&
                message.questionId == questionId,
          );
          if (existingIdx >= 0) {
            final existing = loaded[existingIdx];
            if (answered || !existing.answered) {
              loaded[existingIdx] = qMsg;
            }
          } else {
            loaded.add(qMsg);
          }
          break;
        case 'memory':
          final memory = MemoryCard.fromJson({
            ...entry,
            if (entry['sessionId'] is String) 'sessionId': entry['sessionId'],
          });
          if (memory == null) break;
          final memoryEntryId = entry['entryId'] as String?;
          final existingIdx = loaded.lastIndexWhere(
            (m) =>
                m.type == MessageType.memory &&
                memoryEntryId != null &&
                m.entryId == memoryEntryId,
          );
          if (existingIdx >= 0) {
            loaded[existingIdx].toolInput
              ?..clear()
              ..addAll(memory.toJson());
          } else {
            loaded.add(ChatMessage.memory(memory, entryId: memoryEntryId));
          }
          break;
        case 'computer_access':
          final request = ComputerAccessRequest.fromJson({
            if (entry['computerAccess'] is Map)
              ...entry['computerAccess'] as Map,
            if (entry['sessionId'] is String) 'sessionId': entry['sessionId'],
            if (entry['questionId'] is String) 'requestId': entry['questionId'],
          });
          if (request == null) break;
          final status =
              entry['status'] as String? ??
              entry['decision'] as String? ??
              request.status;
          final existingIdx = loaded.lastIndexWhere(
            (m) =>
                m.type == MessageType.computerAccess &&
                m.questionId == request.requestId,
          );
          if (existingIdx >= 0) {
            loaded[existingIdx].toolInput?['status'] = status;
            loaded[existingIdx].answered = status != 'pending';
          } else {
            loaded.add(ChatMessage.computerAccess(request.withStatus(status)));
          }
          break;
        case 'secure_input':
          final requestId = entry['questionId'] as String? ?? '';
          final input = Map<String, dynamic>.from(
            (entry['toolInput'] as Map?) ?? const {},
          );
          final status = secureInputHistoryStatus(
            entry['status'],
            input['status'],
          );
          final existingIdx = loaded.lastIndexWhere(
            (m) =>
                m.type == MessageType.secureInput && m.questionId == requestId,
          );
          if (existingIdx >= 0) {
            loaded[existingIdx].answered = status != 'pending';
            loaded[existingIdx].toolInput?['status'] = status;
          } else if (requestId.isNotEmpty) {
            final secureMessage = ChatMessage.secureInput(
              requestId: requestId,
              label: input['label'] as String? ?? 'Secret',
              reason: input['reason'] as String? ?? content,
              envHint: input['envHint'] as String? ?? '',
              scope: input['scope'] as String? ?? 'session',
              status: status,
            );
            secureMessage.answered = status != 'pending';
            loaded.add(secureMessage);
          }
          break;
        case 'browser_session':
          final card = browserSessionMessageFromPayload(entry);
          if (card != null) {
            final existingIndex = loaded.lastIndexWhere(
              (message) => sameBrowserSessionCard(message, card),
            );
            if (existingIndex >= 0) {
              loaded[existingIndex] = card;
            } else {
              loaded.add(card);
            }
          }
          break;
        case 'html_plan':
          final rawPlan = entry['toolInput'];
          if (rawPlan is Map) {
            final plan = Map<String, dynamic>.from(rawPlan);
            final planId = plan['planId']?.toString() ?? '';
            if (planId.isNotEmpty &&
                (plan['html']?.toString() ?? '').isNotEmpty) {
              final planMessage = ChatMessage.htmlPlan(plan);
              final existingIndex = loaded.indexWhere(
                (message) =>
                    message.type == MessageType.htmlPlan &&
                    message.toolUseId == planId,
              );
              if (existingIndex >= 0) {
                loaded[existingIndex] = planMessage;
              } else {
                loaded.add(planMessage);
              }
            }
          }
          break;
        case 'run_boundary':
          loaded.add(ChatMessage.runBoundary(entry));
          break;
        case 'elicitation_url':
          final elicitQId = entry['questionId'] as String? ?? '';
          final elicitServer =
              entry['mcpServerName'] as String? ?? 'MCP Server';
          final elicitMessage = entry['content'] as String? ?? '';
          final elicitUrl = entry['url'] as String? ?? '';
          final elicitAnswered = entry['answered'] as bool? ?? false;
          final elicitAnswers = (entry['answers'] as Map?)?.map(
            (key, value) => MapEntry(key.toString(), value.toString()),
          );
          if (elicitQId.isNotEmpty && elicitUrl.isNotEmpty) {
            final eMsg = ChatMessage.elicitationUrl(
              questionId: elicitQId,
              mcpServerName: elicitServer,
              message: elicitMessage,
              url: elicitUrl,
            );
            eMsg.answered = elicitAnswered;
            eMsg.answers = elicitAnswers;
            final existingIdx = loaded.lastIndexWhere(
              (message) =>
                  message.type == MessageType.elicitationUrl &&
                  message.questionId == elicitQId,
            );
            if (existingIdx >= 0) {
              if (elicitAnswered || !loaded[existingIdx].answered) {
                loaded[existingIdx] = eMsg;
              }
            } else {
              loaded.add(eMsg);
            }
          }
          break;
      }
      for (var index = loadedStartIndex; index < loaded.length; index++) {
        applyTranscriptPosition(loaded[index], entry);
      }
    }

    // Clear orphaned tool calls that never got a result (e.g. server was
    // killed mid-query). Without this they'd show as blank spinning cards.
    for (final m in loaded) {
      if (m.type == MessageType.toolCall && m.toolOutput == null) {
        m.toolOutput = '';
      }
    }
    loaded = _dedupeLoadedHistory(loaded);
    // Appends add newer events and must not move the boundary of the oldest
    // page already in memory. Moving it here makes the next pagination request
    // fetch a recent/duplicate slice instead of the preceding page.
    if (msg['receiptReplay'] == true) {
      _historyOffset = _historyOffset.clamp(0, offset).toInt();
      _isLoadingHistory = false;
    } else if (isView) {
      // Older pages the user loaded stay, so keep the oldest boundary.
      _historyOffset = _messages.isEmpty
          ? offset
          : _historyOffset.clamp(0, offset).toInt();
    } else if (isRewind) {
      _historyOffset = _messages.isEmpty
          ? offset
          : _historyOffset.clamp(0, offset).toInt();
    } else if (!isAppend) {
      _historyOffset = offset;
    } else if (isDelta && msg['offset'] is num) {
      // Preserve the oldest cached boundary. A delta begins after the cached
      // tail, so its own offset is not a pagination boundary.
      _historyOffset = _historyOffset
          .clamp(0, (msg['offset'] as num).toInt())
          .toInt();
    }

    if (isAppend) {
      // Append missed messages (e.g., from server downtime recovery)
      // Deduplicate text entries whose content already exists in recent
      // messages. Codex native sync can append the finalized assistant message
      // while its streamed bubble is already visible.
      final deduped = <ChatMessage>[];
      for (final msg in loaded) {
        if ((msg.sender == MessageSender.user ||
                msg.sender == MessageSender.assistant) &&
            msg.type == MessageType.text &&
            msg.entryId == null &&
            msg.uuid == null) {
          final normalizedText = _normalizeHistoryText(msg.textContent);
          final isDupe =
              _messages.reversed
                  .take(20)
                  .any(
                    (m) =>
                        m.sender == msg.sender &&
                        m.type == MessageType.text &&
                        m.parentToolUseId == msg.parentToolUseId &&
                        _normalizeHistoryText(m.textContent) == normalizedText,
                  ) ||
              (_currentStreamingMessage != null &&
                  _currentStreamingMessage!.sender == msg.sender &&
                  _currentStreamingMessage!.type == MessageType.text &&
                  _currentStreamingMessage!.parentToolUseId ==
                      msg.parentToolUseId &&
                  _normalizeHistoryText(
                        _currentStreamingMessage!.textContent,
                      ) ==
                      normalizedText);
          if (isDupe) continue;
        }
        deduped.add(msg);
      }
      _messages = [..._messages, ...deduped];
    } else if (isPrepend) {
      // Prepend older messages before existing ones
      _messages = [...loaded, ..._messages];
      _isLoadingMore = false;
    } else if (isView) {
      _messages = reconcileViewTranscript(
        loaded,
        liveBeforeSnapshot,
        fromSeq:
            (msg['fromSeq'] as num?)?.toInt() ??
            (rawMessages.firstOrNull?['sessionSeq'] as num?)?.toInt() ??
            1,
      );
      _isLoadingHistory = false;
    } else if (isRewind) {
      _messages = reconcileRewoundTranscript(
        loaded,
        liveBeforeSnapshot,
        firstSnapshotSeq: rawMessages.isEmpty
            ? null
            : (rawMessages.first['sessionSeq'] as num?)?.toInt(),
      );
      _backgroundTasks
        ..clear()
        ..addAll(historyBackgroundTasks);
      _subagentTasks.clear();
      _workflowTasks
        ..clear()
        ..addAll(historyWorkflowTasks);
      _isLoadingHistory = false;
    } else {
      // Initial load — replace
      // Reconcile the full visible live transcript. ChatMessage timestamps
      // can originate on the server, so comparing them with the local receipt
      // time loses completed tool/text events that raced this snapshot.
      loaded = reconcileLiveTranscriptWithSnapshot(
        loaded,
        liveBeforeSnapshot,
        protectedUserMessageIds: _pendingLocalUserMessageIds,
      );
      final localPendingUserPrompts = _messages
          .where(_isPendingLocalUserPrompt)
          .where((m) => !_hasEquivalentUserMessage(loaded, m))
          .toList();
      for (final m in _messages.where(_isPendingLocalUserPrompt)) {
        if (_hasEquivalentUserMessage(loaded, m)) {
          // Keep the message ID protected for the lifetime of this open
          // session. A later bounded reconnect snapshot may omit a prompt
          // that an earlier response contained; only the cached prompt body
          // has finished its acknowledgement lifecycle here.
          _pendingCacheUserPromptContent.remove(m.id);
        }
      }
      final localOnlyCards = _messages.where((m) {
        if (m.type != MessageType.toolCall || m.toolUseId == null) return false;
        final isLocalOnly =
            m.toolUseId!.startsWith('file_') ||
            m.toolUseId!.startsWith('speak_');
        if (!isLocalOnly) return false;
        return !loaded.any(
          (l) =>
              l.type == MessageType.toolCall &&
              l.toolName == m.toolName &&
              l.toolInput.toString() == m.toolInput.toString(),
        );
      }).toList();
      _messages = [...loaded, ...localPendingUserPrompts, ...localOnlyCards];
      // A cached transcript can already be painted when an authoritative
      // resume falls back from a large delta to a bounded tail. Replacing that
      // window changes every scroll extent; tell ChatView to discard the
      // offset that belonged to the previous window.
      _historyWindowRevision++;
      _backgroundTasks.clear();
      _backgroundTasks.addAll(historyBackgroundTasks);
      _subagentTasks
        ..clear()
        ..addAll(liveSubagentTasksBeforeSnapshot);
      _workflowTasks
        ..clear()
        ..addAll(historyWorkflowTasks);
      _isLoadingHistory = false;
    }
    if ((isAppend || isView) && msg.containsKey('taskStates')) {
      _backgroundTasks.removeWhere(
        (_, state) => state['source'] == 'claude_sdk',
      );
      _backgroundTasks.addAll(historyBackgroundTasks);
      _workflowTasks
        ..clear()
        ..addAll(historyWorkflowTasks);
    }
    _messages = dedupeNativeLiveAssistantTwins(
      preservePositionedTranscriptMembership(
        orderByTranscriptPosition(
          dedupeStableTranscriptMessages(adoptPromptRows(_messages)),
        ),
        // A view page is exact for its range, so a row it lacks is gone.
        isRewind || isView ? const [] : liveBeforeSnapshot,
      ),
    );
    _recountPendingInjectedMessages();
    // Fallback: if server didn't include 'todos' field (old server compat),
    // sync _todos from the last todos_update in history for dedup.
    if (rawTodos == null && historyPrevTodos.isNotEmpty) {
      _todos = historyPrevTodos;
      _reconcileTodoDismissals(_todos);
    }
    // Rebuild subagent tasks from loaded messages (for expandable Task cards)
    for (final m in _messages) {
      if (m.type == MessageType.toolCall &&
          (m.toolName == 'Task' || m.toolName == 'Agent') &&
          m.toolUseId != null &&
          !_codexAgentControlTypes.contains(
            m.toolInput?['subagent_type'] as String? ?? '',
          )) {
        final desc = m.toolInput?['description'] as String? ?? 'Sub agent task';
        final hasTerminalResult = m.toolOutput != null && !m.toolStreaming;
        final restoredStatus = m.toolInput?['_task_status']?.toString();
        final previous = _subagentTasks[m.toolUseId!];
        final historyStatus =
            restoredStatus ?? (hasTerminalResult ? 'completed' : 'running');
        // A native child can run several turns on the same card. Its current
        // runtime snapshot outranks a result loaded from an earlier turn.
        final nativeSnapshot = previous?['source'] == 'codex';
        final mergedStatus =
            nativeSnapshot ||
                (restoredStatus == null &&
                    isActiveSubagentStatus(previous?['status']))
            ? previous!['status']
            : historyStatus;
        if (nativeSnapshot) {
          m.toolStreaming = isActiveSubagentStatus(mergedStatus);
          m.toolInput?['_task_status'] = mergedStatus;
        }
        _subagentTasks[m.toolUseId!] = mergeSubagentTaskState(previous, {
          'description': desc,
          'prompt': m.toolInput?['prompt'] as String? ?? '',
          'subagentType': m.toolInput?['subagent_type'] as String? ?? '',
          'status': mergedStatus,
          if (nativeSnapshot)
            'terminalStatus': previous?['terminalStatus']
          else
            'terminalStatus': ?restoredStatus,
          'toolUseId': m.toolUseId!,
          if (previous?['source'] == null && _activeSessionBackend != null)
            'source': _activeSessionBackend,
          'isBackgrounded': m.isBackgrounded,
          if (m.backgroundTaskId != null) 'taskId': m.backgroundTaskId,
          if (m.toolInput?['agentId'] != null)
            'agentId': m.toolInput?['agentId'],
          if (m.toolInput?['agentPath'] != null)
            'agentPath': m.toolInput?['agentPath'],
          if (m.toolInput?['model'] != null) 'model': m.toolInput?['model'],
          if (m.toolInput?['reasoningEffort'] != null)
            'reasoningEffort': m.toolInput?['reasoningEffort'],
          if (m.parentToolUseId != null) 'parentToolUseId': m.parentToolUseId,
        });
      }
    }
    _loadDismissedSubagents();
    _loadDismissedWorkflows();
    if (fromCache) {
      _isLoadingHistory = false;
      _isRefreshingHistory = true;
    } else if (decision.kind == SessionHistoryKind.initial || isDelta) {
      _isRefreshingHistory = false;
      final ownerServerId = serverId ?? _activeSessionServerId ?? '';
      if (historySessionId != null && ownerServerId.isNotEmpty) {
        if (isDelta) {
          unawaited(
            _transcriptCache.mergeDelta(ownerServerId, historySessionId, msg),
          );
        } else {
          unawaited(
            _transcriptCache.save(ownerServerId, historySessionId, msg),
          );
        }
        // A delta starts at the cache cursor, which can be ahead of the chat.
        scheduleMicrotask(_verifyVisibleTranscript);
      }
    } else if (isPrepend) {
      final ownerServerId = serverId ?? _activeSessionServerId ?? '';
      if (historySessionId != null && ownerServerId.isNotEmpty) {
        unawaited(
          _transcriptCache.mergeOlderPage(ownerServerId, historySessionId, msg),
        );
      }
    }

    // A stored prompt row proves the server has it, like user_message_uuid
    // does, so a lost receipt cannot leave it queued for a resend.
    for (final message in _messages) {
      final id = message.clientMessageId;
      if (id != null && _pendingPromptDispatches.containsKey(id)) {
        _forgetOutgoing(id);
        _markReceived(id);
      }
    }
    _restoreOutgoingBubbles();
    _ensurePendingHardStopCard(
      historySessionId,
      serverId: serverId ?? _activeSessionServerId,
    );
    notifyListeners();

    final openTraceId = fromCache
        ? _initialHistoryRequestId
        : msg['openTraceId'] as String? ?? msg['requestId'] as String?;
    final traceStarted = openTraceId == null
        ? null
        : _historyOpenTraceStartedAt[openTraceId];
    if (openTraceId != null && traceStarted != null) {
      final phase = fromCache ? 'cache-painted' : 'network-reconciled';
      final elapsedMs = DateTime.now().difference(traceStarted).inMilliseconds;
      debugPrint(
        '[SessionOpen] $phase trace=$openTraceId elapsedMs=$elapsedMs '
        'raw=${rawMessages.length} visible=${_messages.length}',
      );
      if (!fromCache) _historyOpenTraceStartedAt.remove(openTraceId);
    }

    // Fetch pending image data from server for history tool_image entries.
    if (_pendingImageLoads.isNotEmpty) {
      _fetchPendingImages();
    }
  }

  String _normalizeHistoryText(String text) {
    return text.trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  List<ChatMessage> _dedupeLoadedHistory(List<ChatMessage> messages) {
    final deduped = <ChatMessage>[];
    final seenMessageKeys = <String>{};
    for (final msg in messages) {
      final uuid = msg.uuid;
      if (uuid != null && uuid.isNotEmpty) {
        final key =
            '${msg.sender.name}:${msg.type.name}:${msg.parentToolUseId ?? ''}:$uuid';
        if (!seenMessageKeys.add(key)) continue;
      }
      if ((msg.sender == MessageSender.user ||
              msg.sender == MessageSender.assistant) &&
          msg.type == MessageType.text &&
          msg.entryId == null &&
          msg.uuid == null) {
        final normalized = _normalizeHistoryText(msg.textContent);
        if (normalized.isNotEmpty && deduped.isNotEmpty) {
          final previous = deduped.last;
          if (previous.sender == msg.sender &&
              previous.type == MessageType.text &&
              previous.entryId == null &&
              previous.uuid == null &&
              previous.parentToolUseId == msg.parentToolUseId &&
              _normalizeHistoryText(previous.textContent) == normalized) {
            continue;
          }
        }
      }
      deduped.add(msg);
    }
    return deduped;
  }

  /// A text frame with a transcript position names its row. A bubble that
  /// already holds a different row is another reply, however similar its
  /// text: two status lines in a row often start with the same words, and
  /// the first frame of the second is a prefix of the first.
  bool _belongsToAnotherTranscriptRow(
    ChatMessage candidate,
    Map<String, dynamic>? incoming,
  ) {
    if (incoming == null || !hasCompleteTranscriptPosition(incoming)) {
      return false;
    }
    return transcriptMessageIdentity(candidate) != null &&
        !messageMatchesTranscriptPosition(candidate, incoming);
  }

  ChatMessage? _findReplayedAssistantMessage(
    String content, {
    String? parentToolUseId,
    Map<String, dynamic>? incoming,
  }) {
    final normalized = _normalizeHistoryText(content);
    if (normalized.isEmpty) return null;
    final lastUserIndex = _messages.lastIndexWhere(
      (m) =>
          m.sender == MessageSender.user &&
          (m.type == MessageType.text || m.type == MessageType.skillInvocation),
    );
    for (var i = _messages.length - 1; i > lastUserIndex; i--) {
      final candidate = _messages[i];
      if (candidate.sender != MessageSender.assistant ||
          candidate.type != MessageType.text ||
          candidate.parentToolUseId != parentToolUseId ||
          _belongsToAnotherTranscriptRow(candidate, incoming)) {
        continue;
      }
      final candidateText = _normalizeHistoryText(candidate.textContent);
      if (candidateText.isEmpty) continue;
      if (candidateText == normalized ||
          candidateText.startsWith(normalized) ||
          normalized.startsWith(candidateText)) {
        return candidate;
      }
    }
    return null;
  }

  ChatMessage? _findReplayedThinkingMessage(
    String content, {
    String? parentToolUseId,
    Map<String, dynamic>? incoming,
  }) {
    final normalized = _normalizeHistoryText(content);
    if (normalized.isEmpty) return null;
    final lastUserIndex = _messages.lastIndexWhere(
      (m) =>
          m.sender == MessageSender.user &&
          (m.type == MessageType.text || m.type == MessageType.skillInvocation),
    );
    for (var i = _messages.length - 1; i > lastUserIndex; i--) {
      final candidate = _messages[i];
      if (candidate.type != MessageType.thinking ||
          candidate.parentToolUseId != parentToolUseId ||
          _belongsToAnotherTranscriptRow(candidate, incoming)) {
        continue;
      }
      final candidateText = _normalizeHistoryText(candidate.textContent);
      if (candidateText.isEmpty) continue;
      if (candidateText == normalized ||
          candidateText.startsWith(normalized) ||
          normalized.startsWith(candidateText)) {
        return candidate;
      }
    }
    return null;
  }

  bool _isPendingLocalUserPrompt(ChatMessage message) {
    return _pendingLocalUserMessageIds.contains(message.id) &&
        message.sender == MessageSender.user &&
        (message.type == MessageType.text ||
            message.type == MessageType.skillInvocation);
  }

  bool _hasEquivalentUserMessage(
    List<ChatMessage> messages,
    ChatMessage target,
  ) {
    final normalized = _normalizeHistoryText(target.textContent);
    if (normalized.isEmpty) return false;
    return messages.any((m) {
      if (m.sender != MessageSender.user ||
          (m.type != MessageType.text &&
              m.type != MessageType.skillInvocation)) {
        return false;
      }
      final candidate = _normalizeHistoryText(m.textContent);
      return candidate == normalized ||
          candidate.endsWith(normalized) ||
          normalized.endsWith(candidate);
    });
  }

  /// Fetch image files from the server for tool_image history entries
  Future<void> _fetchPendingImages() async {
    final loads = List<Map<String, String>>.from(_pendingImageLoads);
    _pendingImageLoads.clear();
    // The files are on the chat's own computer, which can change to another
    // chat's while these load.
    final serverId = _activeSessionServerId;

    for (final load in loads) {
      final toolUseId = load['toolUseId'] ?? '';
      final filePath = load['filePath'] ?? '';
      if (toolUseId.isEmpty || filePath.isEmpty) continue;

      try {
        final base64Data = await fetchServerFileBase64(
          filePath,
          serverId: serverId,
        );
        if (base64Data == null || base64Data.isEmpty) continue;

        final idx = _messages.lastIndexWhere(
          (m) => m.type == MessageType.toolCall && m.toolUseId == toolUseId,
        );
        if (idx >= 0) {
          _messages[idx].toolImageData = base64Data;
          notifyListeners();
        }
      } catch (e) {
        // Image no longer available — leave toolImageData null, widget will show placeholder
        debugPrint('Failed to load image for $toolUseId: $e');
      }
    }
  }

  /// Subscribes a freshly connected server's socket to its session list and
  /// status views, and to the open session's transcript on views version 2.
  /// Older servers keep sending the old broadcasts instead.
  void _subscribeToViews(String serverId, Object? capability) {
    final version = capability is Map
        ? (capability['version'] as num?)?.toInt() ?? 0
        : 0;
    final existing = _viewSyncs[serverId];
    if (version < 1) {
      _viewSyncs.remove(serverId);
      _connMgr.sendToServer(serverId, {'type': 'list_sessions'});
      return;
    }
    final reuse = existing != null && existing.transcripts == (version >= 2);
    final sync = reuse
        ? existing
        : ViewSync(
            const ['sessions', 'status'],
            transcripts: version >= 2,
            rowViews: const {'sessions'},
          );
    _viewSyncs[serverId] = sync;
    sync.watchTranscript(_transcriptViewSessionFor(serverId));
    sync.watchSideTranscripts(_windowSessionIds(serverId));
    if (reuse) {
      _connMgr.sendToServer(serverId, sync.resetMessage('capabilities'));
      return;
    }
    unawaited(
      _seedSessionRows(serverId, sync).whenComplete(() {
        if (_outgoingDisposed || _viewSyncs[serverId] != sync) return;
        _connMgr.sendToServer(serverId, sync.resetMessage('capabilities'));
      }),
    );
  }

  /// Starts a new view client from the session rows saved in an earlier run.
  Future<void> _seedSessionRows(String serverId, ViewSync sync) async {
    try {
      final saved = await (_sessionRowsLoad ??= _sessionRowsStore.load());
      final entry = saved?[serverId];
      if (entry is! Map) return;
      final hash = entry['hash'];
      final rows = entry['rows'];
      if (hash is! String || rows is! List) return;
      sync.seedRows('sessions', hash, [
        for (final row in rows.whereType<Map>()) Map<String, dynamic>.from(row),
      ]);
      _savedSessionRowHashes[serverId] = hash;
    } catch (e) {
      debugPrint('[Sessions] Failed to load saved session rows: $e');
    }
  }

  void _saveSessionRowsSoon() {
    _sessionRowsSaveTimer ??= Timer(const Duration(seconds: 2), () {
      _sessionRowsSaveTimer = null;
      unawaited(_saveSessionRows());
    });
  }

  /// Saves each server's session rows when their hash moved since the last
  /// save. Servers no longer configured are dropped.
  Future<void> _saveSessionRows() async {
    try {
      final saved = await (_sessionRowsLoad ??= _sessionRowsStore.load());
      var changed = false;
      final payload = <String, dynamic>{};
      for (final config in _serverConfigs) {
        final held = _viewSyncs[config.id]?.heldRows('sessions');
        if (held == null) {
          if (saved?[config.id] case final Object kept) {
            payload[config.id] = kept;
          }
          continue;
        }
        payload[config.id] = {'hash': held.hash, 'rows': held.rows};
        if (_savedSessionRowHashes[config.id] != held.hash) changed = true;
        _savedSessionRowHashes[config.id] = held.hash;
      }
      if (!changed) return;
      _sessionRowsLoad = Future.value(payload);
      await _sessionRowsStore.save(payload);
    } catch (e) {
      debugPrint('[Sessions] Failed to save session rows: $e');
    }
  }

  /// The session whose transcript [serverId]'s view should follow.
  String? _transcriptViewSessionFor(String serverId) {
    final owner = _activeSessionServerId ?? _activeServerId;
    return owner == serverId ? _activeSessionId : null;
  }

  /// Moves each server's transcript view to the open session. Runs on every
  /// notify, where it costs one comparison per server when nothing moved.
  void _watchTranscriptViews() {
    for (final MapEntry(key: serverId, value: sync) in _viewSyncs.entries) {
      final set = sync.watchTranscript(_transcriptViewSessionFor(serverId));
      if (set != null) _connMgr.sendToServer(serverId, set);
    }
  }

  /// Shows the values a view transition carries through the handlers the
  /// old broadcasts use, so both routes produce the same state.
  Future<void> _applyViewTransition(
    Map<String, dynamic> msg,
    String serverId,
  ) async {
    final sync = _viewSyncs[serverId];
    if (sync == null) return;
    final changed = sync.apply(msg);
    if (changed == null) {
      _connMgr.sendToServer(serverId, sync.resetMessage(sync.breakReason));
      return;
    }
    if (changed.values['sessions'] case final sessions?) {
      await _handleSessionList(sessions, serverId);
      _saveSessionRowsSoon();
    }
    if (changed.values['status'] case final status?) {
      await _handleServerMessage({...status, 'type': 'status_sync'}, serverId);
    }
    if (changed.transcript case final page?) {
      _queueTranscriptView(page, serverId);
    }
    for (final page in changed.side.values) {
      if (_windowStates[_windowKey(serverId, page.sessionId)]
          case final window?) {
        _inState(window, () => _queueTranscriptView(page, serverId));
      }
    }
  }

  // ── Session windows ──
  // Chats open beside the open chat, each with a full SessionState of its
  // own. Their events are routed into that state, and code run through
  // [inSession] reads and acts on it.

  final Map<String, SessionState> _windowStates = {};

  String _windowKey(String serverId, String sessionId) =>
      '$serverId\u0001$sessionId';

  SessionState? _windowStateFor(String? serverId, String? sessionId) {
    if (serverId == null || sessionId == null || sessionId.isEmpty) {
      return null;
    }
    return _windowStates[_windowKey(serverId, sessionId)];
  }

  /// The session of the outbox request a reply answers, for replies such
  /// as `injection_ack` that name only the request.
  String? _outgoingSessionId(Map<String, dynamic> msg) {
    for (final key in const ['messageId', 'commandId', 'requestId']) {
      if (msg[key] case final String id) {
        if (_pendingPromptDispatches[id]?.payload['sessionId']
            case final String sessionId) {
          return sessionId;
        }
      }
    }
    return null;
  }

  /// Whether [serverId]'s computer can run chats in windows. Older servers
  /// apply some requests to whichever session the connection opened last.
  bool sessionWindowsSupported(String serverId) =>
      (_serverMultiSessionVersions[serverId] ?? 0) >= 1;

  /// Whether [serverId]'s computer has said what it supports since the app
  /// started. Until then [sessionWindowsSupported] is false for any server.
  bool serverCapabilitiesKnown(String serverId) =>
      _serverMultiSessionVersions.containsKey(serverId);

  /// The window chat for [sessionId], opened and loaded on first use. Its
  /// events go to it rather than the open chat. Close it with
  /// [closeSessionWindow].
  SessionState openSessionWindow(String serverId, String sessionId) {
    final key = _windowKey(serverId, sessionId);
    final existing = _windowStates[key];
    if (existing != null) return existing;
    final state = SessionState()
      ..serverId = serverId
      ..sessionId = sessionId;
    _windowStates[key] = state;
    _resubscribeWindowTranscripts(serverId);
    _inState(state, () => resumeSession(sessionId, serverId: serverId));
    return state;
  }

  void closeSessionWindow(SessionState state) {
    final serverId = state.serverId;
    final sessionId = state.sessionId;
    if (serverId == null || sessionId == null) return;
    final key = _windowKey(serverId, sessionId);
    if (!identical(_windowStates[key], state)) return;
    _windowStates.remove(key);
    state.cancelTimers();
    _resubscribeWindowTranscripts(serverId);
    notifyListeners();
  }

  /// The sessions open in windows on [serverId].
  Set<String> _windowSessionIds(String serverId) => {
    for (final window in _windowStates.values)
      if (window.serverId == serverId) ?window.sessionId,
  };

  /// Tells [serverId] which window chats' transcripts to follow.
  void _resubscribeWindowTranscripts(String serverId) {
    final set = _viewSyncs[serverId]?.watchSideTranscripts(
      _windowSessionIds(serverId),
    );
    if (set != null) _connMgr.sendToServer(serverId, set);
  }

  /// Rebuilding the chat from a page converts every row, so a burst of
  /// transitions during a busy turn shows at most one page per 150 ms.
  void _queueTranscriptView(TranscriptPage page, String serverId) {
    _pendingTranscriptView = (page: page, serverId: serverId);
    if (_transcriptViewTimer != null) return;
    final wait =
        const Duration(milliseconds: 150) -
        DateTime.now().difference(_lastTranscriptViewAt);
    _transcriptViewTimer = Timer(
      wait.isNegative ? Duration.zero : wait,
      _showTranscriptView,
    );
  }

  /// Shows the latest transcript page through the history handler, which
  /// converts its rows and reconciles them with the visible chat.
  void _showTranscriptView() {
    _transcriptViewTimer = null;
    final pending = _pendingTranscriptView;
    _pendingTranscriptView = null;
    if (pending == null || _outgoingDisposed) return;
    _lastTranscriptViewAt = DateTime.now();
    final (:page, :serverId) = pending;
    final meta = page.meta;
    // The suggestion is shown once when it changes, so a chip the user
    // dismissed does not come back with the next row.
    final suggestion = meta['promptSuggestion'] as String?;
    final newSuggestion = suggestion != _lastTranscriptViewSuggestion;
    _lastTranscriptViewSuggestion = suggestion;
    _handleSessionHistory({
      ...meta,
      'type': 'session_history',
      'sessionId': page.sessionId,
      'historyKind': 'view',
      'messages': page.rows,
      'todos': meta['todos'] ?? const <Object>[],
      'promptSuggestion': newSuggestion ? suggestion : null,
    }, serverId: serverId);
  }

  Future<void> _handleSessionList(
    Map<String, dynamic> msg, [
    String? serverId,
  ]) async {
    final rawSessions = msg['sessions'] as List? ?? [];
    // Find server config for tagging
    final serverConfig = serverId != null
        ? _serverConfigs.where((c) => c.id == serverId).firstOrNull
        : null;
    final previousRunStats = {
      for (final session in _sessions)
        if (serverId == null || session.serverId == serverId)
          session.id: session.runStats,
    };
    final connectionRevision = _sessionListConnectionRevisions[serverId];
    final loaded = await _sessionListMemos
        .putIfAbsent(serverId ?? '', SessionListMemo.new)
        .load(
          rawSessions,
          server: serverConfig,
          serverId: serverId,
          previousRunStats: previousRunStats,
        );
    if (_outgoingDisposed ||
        connectionRevision != _sessionListConnectionRevisions[serverId] ||
        (serverConfig != null &&
            !_serverConfigs.any((config) => config.id == serverId))) {
      return;
    }
    final sessions = loaded
        .where((session) => !_isSessionArchiveHidden(serverId, session.id))
        .toList();

    for (final session in sessions) {
      for (final replacedId in session.replacedSessionIds) {
        _remapSessionIdentity(session.serverId, replacedId, session.id);
      }
      if (_activeSessionId == session.id && session.title.isNotEmpty) {
        _activeSessionTitle = session.title;
      }
    }

    if (serverId != null) {
      // Store per-server and rebuild merged list
      _perServerSessions[serverId] = sessions;
      _rebuildSessionList();
      _replaceRunningSessionsForServer(
        serverId,
        sessions.where((session) => session.running).map((s) => s.id).toSet(),
        {
          for (final session in sessions.where((session) => session.running))
            session.id: _parseServerDateTime(session.activeStartedAt),
        },
      );
      _saveSessionCacheSoon();
    } else {
      // Legacy single-server path
      _sessions = sessions;
    }
    notifyListeners();
  }

  /// Sends the composer's text and attachments. Returns false when the
  /// message did not go out and its text belongs back in the composer; the
  /// attachments are already back there.
  Future<bool> sendPrompt(String text, {String? priority}) async {
    if (text.trim().isEmpty && !hasAttachment) return false;

    final knownSlashCommand = _knownCodexSlashCommand(text);
    if (knownSlashCommand != null && !hasAttachment && priority == null) {
      _sendCodexSlashCommand(text);
      return true;
    }

    final fileAttachments = [..._pendingFileAttachments];
    final secretAttachments = [..._pendingSecretAttachments];
    final sendSessionId = _activeSessionId;
    final promptServerId = _activeSessionServerId ?? _activeServerId ?? '';
    if (promptServerId.isEmpty) {
      showError(
        'no_computer',
        'Not sent: no computer is selected. Your message is still in the '
            'composer.',
      );
      return false;
    }
    // Capture routing and model choices before waiting for disk or uploads.
    final displayText = text.trim().isEmpty && fileAttachments.isEmpty
        ? 'Attached secrets'
        : text;
    final userMsg =
        _buildUserDisplayMessage(
            displayText,
            attachments: [
              for (final file in fileAttachments)
                MessageAttachment(
                  path: file.path,
                  name: file.name,
                  isLocal: true,
                ),
            ],
          )
          ..isPending = true
          ..delivery = MessageDelivery.queued;
    final useCodexFastMode = _activeSessionBackend == 'codex' && _codexFastMode;
    final promptPayload = <String, dynamic>{
      'type': 'prompt',
      'text': text,
      'commandId': userMsg.id,
      if (_activeSessionId == null)
        'clientConversationId': _draftConversationId ??= 'draft_${userMsg.id}',
      if (_activeSessionId != null) 'sessionId': _activeSessionId,
      'priority': ?priority,
      'messageId': userMsg.id,
      if (_activeSessionId == null && _activeSessionCwd != null)
        'cwd': _activeSessionCwd,
      if (_activeSessionId == null && _activeSessionBackend != null)
        'backend': _activeSessionBackend,
      if (useCodexFastMode) 'codexFastMode': true,
      if (_activeSessionId == null)
        'initialSettings': {
          if (_sessionModel != null && _sessionModel!.isNotEmpty)
            'model': _sessionModel,
          'effort': _effort,
          'permissionMode': _permissionMode ?? 'bypassPermissions',
          if (_activeSessionBackend == 'claude') ...{
            'thinking': _thinking,
            'claudeAutoCompact': _claudeAutoCompactEnabled,
            if (_claudeAutoCompactWindowOverride != null)
              'claudeAutoCompactWindow': _claudeAutoCompactWindowOverride,
          },
          if (_activeSessionBackend == 'codex') ...{
            'codexFastMode': _codexFastMode,
            'codexCollaborationMode': _codexCollaborationMode,
          },
        },
    };
    final sendKey = '$promptServerId:${promptPayload['sessionId']}';
    final sendEpoch = _outgoingCancelEpochs[sendKey] ?? 0;
    _pendingLocalUserMessageIds.add(userMsg.id);
    if (priority != null && _isProcessing) userMsg.injectionPriority = priority;
    _messages.add(userMsg);
    _promptSuggestions = [];
    _pendingFileAttachments.clear();
    _pendingSecretAttachments.clear();
    _composerAttachmentsChanged();
    _dropLegacyCancelPrepends();
    if (_pendingPrepends.isNotEmpty) {
      promptPayload['text'] =
          '${_pendingPrepends.join('\n')}\n${promptPayload['text']}';
      _clearPrepends();
    }
    notifyListeners();
    var staged = false;
    try {
      // Secrets queue with the message like files do. Their values go to the
      // OS secure store, never the outbox files, and the drain saves them on
      // the computer before the prompt goes out.
      final request = OutgoingRequest(
        id: userMsg.id,
        serverId: promptServerId,
        payload: promptPayload,
        displayText: displayText,
        createdAt: userMsg.timestamp,
        files: [
          for (final file in fileAttachments)
            {'path': file.path, 'name': file.name},
        ],
        secrets: [
          for (final attachment in secretAttachments)
            QueuedSecret(
              id: attachment.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_'),
              label: attachment.label,
              scope: attachment.scope,
              envHint: attachment.envHint,
              saved: attachment.metadata,
              value: attachment.metadata == null ? attachment.value : null,
            ),
        ],
      );
      await _outgoingReady;
      await _outgoingQueue.stage(request);
      staged = true;
      for (final attachment in secretAttachments) {
        attachment.clearValue();
      }
      userMsg.attachments = _outgoingAttachments(request);
      if ((_outgoingCancelEpochs[sendKey] ?? 0) != sendEpoch) {
        await _outgoingQueue.remove(request.id);
        userMsg.isPending = false;
        _pendingLocalUserMessageIds.remove(userMsg.id);
        return true;
      }
      _pendingPromptDispatches[userMsg.id] = request;
      await _drainOutgoingQueue();
    } catch (error) {
      if (staged) {
        // The outbox has it and retries on its own; only this attempt failed.
        _messages.add(
          _errorRow(
            'outbox_drain',
            'Sending hit an error and will retry: $error',
            serverId: promptServerId,
            sessionId: sendSessionId,
          ),
        );
        notifyListeners();
        return true;
      }
      userMsg.isPending = false;
      _pendingLocalUserMessageIds.remove(userMsg.id);
      // Nothing reached the outbox, so the message goes back to the composer
      // instead of being lost, secrets with their typed values.
      _messages.remove(userMsg);
      _handBackToComposer(sendSessionId, fileAttachments, secretAttachments);
      final failure = traceError(
        'outbox_stage',
        'Message not saved for sending: $error. It is back in the composer.',
        serverId: promptServerId,
        sessionId: sendSessionId,
      );
      if (sendSessionId == _activeSessionId) {
        _messages.add(ChatMessage.error(failure.message, trace: failure));
      } else {
        outgoingQueueError = failure;
      }
      if (sendSessionId != _activeSessionId &&
          sendSessionId != null &&
          text.trim().isNotEmpty) {
        final draft = getDraft(sendSessionId);
        saveDraft(draft.isEmpty ? text : '$text\n\n$draft', sendSessionId);
      }
      notifyListeners();
      return false;
    }
    notifyListeners();
    return true;
  }

  /// Answers Try again on a connection error card: tells the chat to pick
  /// up the turn that failed.
  Future<bool> retryAfterConnectionFailure(String sessionId) => sendToSession(
    sessionId,
    "Try again. The last turn failed because this computer couldn't reach "
    'the provider.',
  );

  /// Sends [text] as the user's message to [sessionId], which need not be
  /// the open chat. It goes through the outbox like a typed message, so it
  /// survives a restart and waits for an offline computer. False when the
  /// chat is unknown or the message could not be saved for sending.
  Future<bool> sendToSession(String sessionId, String text) async {
    final session = sessions.where((s) => s.id == sessionId).firstOrNull;
    if (session == null || text.trim().isEmpty) return false;
    final id = 'send_${DateTime.now().microsecondsSinceEpoch}';
    final request = OutgoingRequest(
      id: id,
      serverId: session.serverId,
      payload: {
        'type': 'prompt',
        'text': text,
        'sessionId': sessionId,
        'commandId': id,
        'messageId': id,
      },
      displayText: text,
      createdAt: DateTime.now(),
    );
    try {
      await _outgoingReady;
      await _outgoingQueue.stage(request);
    } catch (error) {
      outgoingQueueError = traceError(
        'outbox_stage',
        'Message not saved for sending: $error',
        serverId: session.serverId,
        sessionId: sessionId,
      );
      if (!_outgoingDisposed) notifyListeners();
      return false;
    }
    if (_outgoingDisposed) return true;
    _pendingPromptDispatches[id] = request;
    _restoreOutgoingBubbles();
    notifyListeners();
    unawaited(_drainOutgoingQueue());
    return true;
  }

  /// Returns unsent attachments to the session they were sent from, ahead of
  /// anything attached since.
  void _handBackToComposer(
    String? sessionId,
    List<PendingFileAttachment> files,
    List<PendingSecretAttachment> secrets,
  ) {
    if (sessionId == _activeSessionId) {
      _pendingFileAttachments.insertAll(0, files);
      _pendingSecretAttachments.insertAll(0, secrets);
      _composerAttachmentsChanged();
      return;
    }
    if (sessionId == null) return;
    if (secrets.isNotEmpty) {
      _sessionSecretDrafts[sessionId] = [
        ...secrets,
        ...?_sessionSecretDrafts[sessionId],
      ];
    }
    if (files.isNotEmpty) {
      _sessionFileDrafts[sessionId] = [
        ...files,
        ...?_sessionFileDrafts[sessionId],
      ];
      _saveFileDrafts();
    }
  }

  String? retractQueuedMessage(String messageId) {
    final idx = _messages.indexWhere(
      (m) =>
          m.id == messageId &&
          m.sender == MessageSender.user &&
          m.isPending &&
          m.injectionPriority != null,
    );
    if (idx < 0) return null;

    final text = _messages[idx].textContent;
    _messages.removeAt(idx);
    _forgetOutgoing(messageId);
    if (_pendingInjectedMessageCount > 0) {
      _pendingInjectedMessageCount--;
    }
    _pendingLocalUserMessageIds.remove(messageId);
    _pendingCacheUserPromptContent.remove(messageId);
    _sendToActiveSessionServer({
      'type': 'retract_queued_prompt',
      'messageId': messageId,
    });
    notifyListeners();
    return text;
  }

  Future<void> pickFiles({bool imagesOnly = false}) async {
    final List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(
        type: imagesOnly ? FileType.image : FileType.any,
      );
    } catch (error) {
      showError('file_picker', 'The file picker failed: $error');
      return;
    }
    final pathless = [
      for (final file in files)
        if (file.path == null) file.name,
    ];
    if (pathless.isNotEmpty) {
      showError(
        'attach_file',
        'Could not attach ${pathless.join(', ')}: the picker gave no file path.',
      );
    }
    attachFilePaths(
      files.map((file) => file.path).nonNulls,
      images: imagesOnly,
    );
  }

  /// Adds a traced error row to the open chat, for failures the user caused
  /// directly, such as an attachment that could not be added.
  void showError(String kind, String message) {
    _messages.add(_errorRow(kind, message));
    notifyListeners();
  }

  /// Adds local files to the composer. The picker, drag and drop, and
  /// clipboard paste all land here. A path that is already attached is
  /// skipped; one that is not a file, such as a folder, is reported.
  void attachFilePaths(Iterable<String> paths, {bool images = false}) {
    final existingPaths = _pendingFileAttachments
        .map((item) => item.path)
        .toSet();
    final before = _pendingFileAttachments.length;
    final notFiles = <String>[];
    for (final filePath in paths) {
      if (!existingPaths.add(filePath)) continue;
      final name = filePath.split(RegExp(r'[\\/]')).last;
      if (!FileSystemEntity.isFileSync(filePath)) {
        notFiles.add(name);
        continue;
      }
      _pendingFileAttachments.add(
        PendingFileAttachment(
          path: filePath,
          name: name,
          isImage: images || PendingFileAttachment.looksLikeImage(name),
        ),
      );
    }
    if (notFiles.isNotEmpty) {
      showError(
        'attach_file',
        'Could not attach ${notFiles.join(', ')}: only files can be attached, '
            'not folders.',
      );
    }
    if (_pendingFileAttachments.length == before) return;
    _composerAttachmentsChanged();
    notifyListeners();
  }

  Future<void> pickFile() => pickFiles();

  void removeFileAttachment(String id) {
    _pendingFileAttachments.removeWhere((item) => item.id == id);
    _composerAttachmentsChanged();
    notifyListeners();
  }

  void queueSecureAttachment({
    required String label,
    required String value,
    String scope = 'session',
    String? envHint,
  }) {
    if (label.trim().isEmpty || value.isEmpty) {
      showError(
        'secret_attach',
        'Secret not attached: it needs a label and a value.',
      );
      return;
    }
    _pendingSecretAttachments.add(
      PendingSecretAttachment.newValue(
        label: label.trim(),
        value: value,
        scope: scope,
        envHint: (envHint == null || envHint.trim().isEmpty)
            ? label.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '_')
            : envHint.trim(),
      ),
    );
    _composerAttachmentsChanged();
    notifyListeners();
  }

  void attachStoredSecret(SecretMetadata secret) {
    if (_pendingSecretAttachments.any(
      (item) => item.metadata?.secretId == secret.secretId,
    )) {
      return;
    }
    _pendingSecretAttachments.add(PendingSecretAttachment.stored(secret));
    _composerAttachmentsChanged();
    notifyListeners();
  }

  void removeSecretAttachment(String id) {
    final matches = _pendingSecretAttachments.where((item) => item.id == id);
    for (final item in matches) {
      item.clearValue();
    }
    _pendingSecretAttachments.removeWhere((item) => item.id == id);
    _composerAttachmentsChanged();
    notifyListeners();
  }

  void removeAttachment() {
    for (final secret in _pendingSecretAttachments) {
      secret.clearValue();
    }
    _pendingFileAttachments.clear();
    _pendingSecretAttachments.clear();
    _composerAttachmentsChanged();
    _uploadProgress = null;
    _pendingUploadId = null;
    notifyListeners();
  }

  Future<String> _uploadFromPath({
    required String path,
    required String name,
    required ChatMessage progressTarget,
    double progressBase = 0,
    double progressSpan = 1,
    String? targetServerId,
    String? targetSessionId,
    String? targetCwd,
  }) async {
    final file = File(path);
    final fileSize = await file.length();
    final ws = targetServerId == null
        ? _sessionWs
        : _connMgr.getConnection(targetServerId)!;
    final binary = ws.serverSupportsBinary;
    final chunkSize = binary ? 1024 * 1024 : 512 * 1024;
    final totalChunks = (fileSize / chunkSize)
        .ceil()
        .clamp(1, double.infinity)
        .toInt();
    final uploadId = DateTime.now().microsecondsSinceEpoch.toString();
    final completer = Completer<String>();
    completer.future.ignore();
    final input = await file.open();
    final ackGate = UploadAckGate(enabled: ws.serverSupportsUploadAcks);
    _uploadAckGates[uploadId] = ackGate;
    // Session navigation clears composer state. An upload owns its completion
    // independently, so navigating cannot disconnect this waiter from its reply.
    _outgoingUploadCompleters[uploadId] = completer;
    final state = _UploadState(
      target: progressTarget,
      progressBase: progressBase,
      progressSpan: progressSpan,
      onStall: () {
        if (!completer.isCompleted) {
          completer.completeError(TimeoutException('Upload interrupted'));
        }
      },
    );
    if (binary) {
      _uploadStates[uploadId] = state;
      state.start();
    }
    try {
      if (!ws.send({
        'type': 'upload_start',
        'uploadId': uploadId,
        'fileName': name,
        'fileSize': fileSize,
        'totalChunks': totalChunks,
        'chunkSize': chunkSize,
        'sessionId': ?targetSessionId,
        'cwd': ?targetCwd,
      })) {
        throw StateError('File upload transport is not connected');
      }
      for (var i = 0; i < totalChunks; i++) {
        final chunk = await input.read(chunkSize);
        final sent = binary
            ? ws.sendUploadChunkBinary(
                uploadId: uploadId,
                chunkIndex: i,
                bytes: chunk,
              )
            : ws.send({
                'type': 'upload_chunk',
                'uploadId': uploadId,
                'chunkIndex': i,
                'data': base64Encode(chunk),
              });
        if (!sent) throw StateError('File upload disconnected');
        if (!binary) {
          progressTarget.uploadProgress =
              progressBase + ((i + 1) / totalChunks) * progressSpan;
          if (!_outgoingDisposed) notifyListeners();
        }
        await ackGate.waitForWindow(i + 1);
      }
      return await completer.future.timeout(const Duration(seconds: 45));
    } finally {
      await input.close();
      state.dispose();
      _uploadStates.remove(uploadId);
      _uploadAckGates.remove(uploadId)?.dispose();
      _outgoingUploadCompleters.remove(uploadId);
    }
  }

  Future<void> abortQuery() async {
    // Stop always targets the session whose screen the user is looking at.
    // _activeSessionId can briefly lag behind navigation/reconciliation.
    final sessionId = selectHardStopSessionId(
      viewingSessionId: _viewingSessionId,
      activeSessionId: _activeSessionId,
    );
    if (sessionId == null) return;
    final serverId =
        _viewingServerId ?? _activeSessionServerId ?? _activeServerId ?? '';
    final sendKey = '$serverId:$sessionId';
    _outgoingCancelEpochs[sendKey] = (_outgoingCancelEpochs[sendKey] ?? 0) + 1;
    await _outgoingReady;
    for (final request in _pendingPromptDispatches.values.toList()) {
      if (request.serverId == serverId &&
          request.payload['sessionId'] == sessionId) {
        _forgetOutgoing(request.id);
      }
    }
    final key = _hardStopKey(serverId, sessionId);
    final existing = _pendingHardStops[key];
    if (existing != null) {
      _transmitPendingAbort(existing);
      return;
    }

    final now = DateTime.now().microsecondsSinceEpoch;
    final pending = _PendingHardStop(
      requestId: 'abort_${now}_$sessionId',
      sessionId: sessionId,
      serverId: serverId,
      cardId: 'stopping_$now',
    );
    _pendingHardStops[key] = pending;
    _messages.add(
      ChatMessage(
        id: pending.cardId,
        sender: MessageSender.system,
        type: MessageType.taskNotification,
        timestamp: DateTime.now(),
        textContent: 'Stopping — waiting for computer confirmation…',
        toolName: 'stopping',
      ),
    );
    // Keep the session in a stopping state until abort_ack proves that the
    // backend and its owned work have terminated.
    _isProcessing = true;
    _isCompacting = false;
    notifyListeners();
    // Persist the cancellation intent before its first network send. If the
    // app process dies now, startup restores and retransmits the same request.
    await _persistPendingHardStops();
    if (!_pendingHardStops.containsValue(pending)) return;
    _transmitPendingAbort(pending);
  }

  String _hardStopKey(String serverId, String sessionId) =>
      '$serverId\u0001$sessionId';

  void _restorePendingHardStops(SharedPreferences prefs) {
    for (final persisted in decodePersistedHardStops(
      prefs.getString(_pendingHardStopsPrefsKey),
    )) {
      final pending = _PendingHardStop.fromPersisted(persisted);
      _pendingHardStops[_hardStopKey(pending.serverId, pending.sessionId)] =
          pending;
    }
  }

  Future<void> _persistPendingHardStops() {
    final snapshot = encodePersistedHardStops(
      _pendingHardStops.values.map((pending) => pending.toPersisted()),
    );
    _pendingHardStopPersistence = _pendingHardStopPersistence.then((_) async {
      final prefs = _cachedPrefs ?? await SharedPreferences.getInstance();
      _cachedPrefs = prefs;
      if (snapshot == '[]') {
        await prefs.remove(_pendingHardStopsPrefsKey);
      } else {
        await prefs.setString(_pendingHardStopsPrefsKey, snapshot);
      }
    });
    return _pendingHardStopPersistence;
  }

  bool _hasPendingHardStop(String? sessionId, {String? serverId}) {
    if (sessionId == null || sessionId.isEmpty) return false;
    return _pendingHardStops.values.any(
      (pending) =>
          pending.sessionId == sessionId &&
          (serverId == null ||
              serverId.isEmpty ||
              pending.serverId.isEmpty ||
              pending.serverId == serverId),
    );
  }

  _PendingHardStop? _pendingHardStopFor(String? sessionId, {String? serverId}) {
    if (sessionId == null || sessionId.isEmpty) return null;
    return _pendingHardStops.values
        .where(
          (pending) =>
              pending.sessionId == sessionId &&
              (serverId == null ||
                  serverId.isEmpty ||
                  pending.serverId.isEmpty ||
                  pending.serverId == serverId),
        )
        .firstOrNull;
  }

  void _ensurePendingHardStopCard(String? sessionId, {String? serverId}) {
    final pending = _pendingHardStopFor(sessionId, serverId: serverId);
    if (pending == null) return;
    _isProcessing = true;
    if (_messages.any((message) => message.id == pending.cardId)) return;
    _messages.add(
      ChatMessage(
        id: pending.cardId,
        sender: MessageSender.system,
        type: MessageType.taskNotification,
        timestamp: DateTime.now(),
        textContent: 'Stopping — waiting for computer confirmation…',
        toolName: 'stopping',
      ),
    );
  }

  void _transmitPendingAbort(_PendingHardStop pending) {
    if (!_pendingHardStops.containsValue(pending)) return;
    final message = {
      'type': 'abort',
      'requestId': pending.requestId,
      'sessionId': pending.sessionId,
    };
    final sent = pending.serverId.isNotEmpty
        ? _connMgr.sendToServer(pending.serverId, message)
        : _send(message);
    pending.attempts++;
    if (!sent && pending.serverId.isNotEmpty) {
      _connMgr.connectServer(pending.serverId);
    }
    pending.retryTimer?.cancel();
    final delay = hardStopRetryDelay(pending.attempts);
    pending.retryTimer = Timer(delay, () => _transmitPendingAbort(pending));
  }

  void _retryPendingAbortForServer(String serverId) {
    for (final pending
        in _pendingHardStops.values
            .where((pending) => pending.serverId == serverId)
            .toList()) {
      _transmitPendingAbort(pending);
    }
  }

  void _handleAbortAck(Map<String, dynamic> msg, String? serverId) {
    final requestId = msg['requestId'] as String?;
    final sessionId = msg['sessionId'] as String?;
    if (requestId == null || sessionId == null) return;
    final pending = _pendingHardStops.values
        .where(
          (candidate) => hardStopAckMatches(
            pendingRequestId: candidate.requestId,
            pendingSessionId: candidate.sessionId,
            pendingServerId: candidate.serverId,
            responseRequestId: requestId,
            responseSessionId: sessionId,
            responseServerId: serverId,
          ),
        )
        .firstOrNull;
    if (pending == null) return;
    if (msg['stopped'] != true) {
      final card = _messages
          .where((message) => message.id == pending.cardId)
          .firstOrNull;
      if (card != null) {
        card.textContent = 'Stop has not been confirmed; retrying…';
      }
      notifyListeners();
      return;
    }

    pending.retryTimer?.cancel();
    _pendingHardStops.remove(_hardStopKey(pending.serverId, pending.sessionId));
    unawaited(_persistPendingHardStops());
    _markSessionIdle(pending.sessionId, serverId: pending.serverId);
    final isVisible =
        (pending.sessionId == _activeSessionId ||
            pending.sessionId == _viewingSessionId) &&
        (pending.serverId.isEmpty ||
            _activeSessionServerId == null ||
            pending.serverId == _activeSessionServerId);
    if (isVisible) {
      _messages.removeWhere((message) => message.id == pending.cardId);
      _clearLiveMessageStreams();
      _isProcessing = false;
      _stopPromptRuntime();
      _isCompacting = false;
      settleIdleToolCards(_messages);
      _messages.add(
        ChatMessage(
          id: 'cancel_${DateTime.now().microsecondsSinceEpoch}',
          sender: MessageSender.system,
          type: MessageType.taskNotification,
          timestamp: DateTime.now(),
          textContent: 'Action cancelled',
          toolName: 'cancelled',
          toolInput: actionResultNotice,
        ),
      );
      _dropLegacyCancelPrepends();
    }
    notifyListeners();
  }

  void submitAuthCode(String code, {String? serverId, String? authRequestId}) {
    final msg = {
      'type': 'auth_code',
      'code': code,
      // Sign-in can start from Settings with no chat open; the server rejects
      // a null sessionId.
      'sessionId': ?_activeSessionId,
      if (authRequestId != null && authRequestId.isNotEmpty)
        'authRequestId': authRequestId,
    };
    if (serverId != null && serverId.isNotEmpty) {
      _connMgr.sendToServer(serverId, msg);
    } else {
      _send(msg);
    }
    // The sign-in dialog marks its state as sent before calling this.
    notifyListeners();
  }

  Future<void> answerQuestion(
    String questionId,
    Map<String, String> answers,
  ) async {
    // Check if this is an outlook auth answer
    if (questionId.startsWith('outlook_auth_')) {
      submitOutlookAuth(questionId, answers);
      return;
    }
    // Check if this is an IBS auth answer
    if (questionId.startsWith('ibs_auth_')) {
      submitIBSAuth(questionId, answers);
      return;
    }
    final idx = _messages.indexWhere(
      (m) =>
          m.questionId == questionId &&
          (m.type == MessageType.question ||
              m.type == MessageType.elicitationUrl),
    );
    final message = idx >= 0 ? _messages[idx] : null;
    final queued = await _sendDurableCommand(
      _activeSessionServerId ?? _activeServerId ?? '',
      {
        'type': 'answer',
        'sessionId': _activeSessionId,
        'questionId': questionId,
        'answers': answers,
      },
      'Answer: ${answers.values.join(', ')}',
    );
    if (queued && message != null) {
      message.answered = true;
      message.answers = Map<String, String>.from(answers);
    }
    notifyListeners();
  }

  void submitSecureInput(String requestId, String value) {
    if (requestId.isEmpty || value.isEmpty) return;
    final idx = _messages.indexWhere(
      (m) => m.type == MessageType.secureInput && m.questionId == requestId,
    );
    if (idx >= 0) _messages[idx].answered = true;
    _sendToActiveSessionServer({
      'type': 'secure_input_response',
      'requestId': requestId,
      'value': value,
      if (_activeSessionId != null) 'sessionId': _activeSessionId,
    });
    notifyListeners();
  }

  void cancelSecureInput(String requestId) {
    if (requestId.isEmpty) return;
    final idx = _messages.indexWhere(
      (m) => m.type == MessageType.secureInput && m.questionId == requestId,
    );
    if (idx >= 0) {
      _messages[idx].answered = true;
    }
    _sendToActiveSessionServer({
      'type': 'secure_input_response',
      'requestId': requestId,
      'cancelled': true,
      if (_activeSessionId != null) 'sessionId': _activeSessionId,
    });
    notifyListeners();
  }

  void submitStoredSecureInput(String requestId, SecretMetadata secret) {
    if (requestId.isEmpty || secret.secretId.isEmpty) return;
    final idx = _messages.indexWhere(
      (message) =>
          message.type == MessageType.secureInput &&
          message.questionId == requestId,
    );
    if (idx >= 0) {
      _messages[idx].answered = true;
      _messages[idx].toolInput?['status'] = 'saved';
    }
    _sendToActiveSessionServer({
      'type': 'secure_input_response',
      'requestId': requestId,
      'secretId': secret.secretId,
      if (_activeSessionId != null) 'sessionId': _activeSessionId,
    });
    notifyListeners();
  }

  void _resolveMatchingSecureInput(SecretMetadata secret) {
    String normalize(String value) =>
        value.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '_');
    final secretLabel = normalize(secret.label);
    final secretEnv = normalize(secret.envHint);
    final pending = _messages.where((message) {
      if (message.type != MessageType.secureInput || message.answered) {
        return false;
      }
      final status = message.toolInput?['status'] as String? ?? 'pending';
      if (status != 'pending') return false;
      final label = normalize(message.toolInput?['label'] as String? ?? '');
      final envHint = normalize(message.toolInput?['envHint'] as String? ?? '');
      return (secretEnv.isNotEmpty && envHint == secretEnv) ||
          (secretLabel.isNotEmpty && label == secretLabel);
    }).firstOrNull;
    final requestId = pending?.questionId;
    if (requestId != null && requestId.isNotEmpty) {
      submitStoredSecureInput(requestId, secret);
    }
  }

  Future<SecretMetadata> storeSecureInput({
    required String label,
    required String value,
    String scope = 'session',
    String? envHint,
    String? targetServerId,
    String? targetSessionId,
    String? targetCwd,
    String? requestId,
  }) async {
    if (label.trim().isEmpty || value.isEmpty) {
      throw const SecretOperationError('Label and secret value are required');
    }
    requestId ??= 'secret_create_${DateTime.now().microsecondsSinceEpoch}';
    final completer = Completer<SecretMetadata>();
    _secretWriteCompleters[requestId] = completer;
    final payload = <String, dynamic>{
      'type': 'secure_input_store',
      'label': label.trim(),
      'value': value,
      'scope': scope,
      'clientRequestId': requestId,
      if (envHint != null && envHint.trim().isNotEmpty)
        'envHint': envHint.trim(),
      // Never send null: the server rejects the whole frame without a reply.
      'sessionId': ?(targetServerId != null
          ? targetSessionId
          : _activeSessionId),
      'cwd': ?(targetServerId != null ? targetCwd : _activeSessionCwd),
    };
    final sent = targetServerId != null
        ? _connMgr.sendToServer(targetServerId, payload)
        : _sendToActiveSessionServer(payload);
    if (!sent) {
      _secretWriteCompleters.remove(requestId);
      final serverId =
          targetServerId ?? _activeSessionServerId ?? _activeServerId;
      throw SecretOperationError(
        '${_computerName(serverId)} is offline',
        retryable: true,
      );
    }
    return completer.future.timeout(
      const Duration(seconds: 30),
      onTimeout: () {
        _secretWriteCompleters.remove(requestId);
        throw SecretOperationError(
          '${_computerName(targetServerId ?? _activeSessionServerId)} did not '
          'confirm the secret was saved',
          retryable: true,
        );
      },
    );
  }

  /// The computer's configured name, for messages about it.
  String _computerName(String? serverId) =>
      _serverConfigs
          .where((config) => config.id == serverId)
          .map((config) => config.name.trim())
          .where((name) => name.isNotEmpty)
          .firstOrNull ??
      'The selected computer';

  void refreshSecretInventory() {
    final serverId = _activeSessionServerId ?? _activeServerId;
    _secretInventoryRequestTracker.cancel();
    if (serverId == null || serverId.isEmpty) {
      _secretInventoryLoading = false;
      _secretInventoryError = 'No computer is selected for this session.';
      notifyListeners();
      return;
    }

    final serverLabel = _computerName(serverId);
    if (_connMgr.statusOf(serverId) != ConnectionStatus.connected) {
      _secretInventoryLoading = false;
      _secretInventoryError =
          '$serverLabel is offline. Reconnect it, then tap Refresh.';
      notifyListeners();
      return;
    }

    if (_serverSecretManagementVersions[serverId] == 0) {
      _secretInventoryLoading = false;
      _secretInventoryError =
          '$serverLabel is running an older SocketAgent version that does not '
          'support managed secrets. Update SocketAgent on that computer, then tap Refresh.';
      notifyListeners();
      return;
    }

    final requestId =
        'secret_inventory_${DateTime.now().microsecondsSinceEpoch}';
    _secretInventoryLoading = true;
    _secretInventoryError = null;
    _secretInventoryRequestTracker.begin(
      requestId: requestId,
      serverId: serverId,
      sessionId: _activeSessionId,
      onTimeout: (timeout) {
        _secretInventoryLoading = false;
        _secretInventoryError =
            '$serverLabel did not answer the managed-secrets request. Its '
            'connection may have dropped; reconnect it and tap Refresh.';
        notifyListeners();
      },
    );
    _connMgr.sendToServer(serverId, {
      'type': 'secret_inventory_request',
      'requestId': requestId,
      if (_activeSessionId != null) 'sessionId': _activeSessionId,
      if (_activeSessionCwd != null) 'cwd': _activeSessionCwd,
    });
    notifyListeners();
  }

  Future<SecretMetadata> replaceManagedSecret({
    required SecretMetadata secret,
    required String value,
    String? label,
    String? envHint,
  }) {
    if (value.isEmpty) throw ArgumentError('Replacement value is required');
    final requestId = 'secret_replace_${DateTime.now().microsecondsSinceEpoch}';
    final completer = Completer<SecretMetadata>();
    _secretWriteCompleters[requestId] = completer;
    _sendToActiveSessionServer({
      'type': 'secret_replace',
      'requestId': requestId,
      'secretId': secret.secretId,
      'value': value,
      if (label != null && label.trim().isNotEmpty) 'label': label.trim(),
      if (envHint != null && envHint.trim().isNotEmpty)
        'envHint': envHint.trim(),
      if (_activeSessionId != null) 'sessionId': _activeSessionId,
      if (_activeSessionCwd != null) 'cwd': _activeSessionCwd,
    });
    return completer.future.timeout(
      const Duration(seconds: 30),
      onTimeout: () {
        _secretWriteCompleters.remove(requestId);
        throw TimeoutException('Timed out replacing secret');
      },
    );
  }

  Future<void> deleteManagedSecret(SecretMetadata secret) {
    final requestId = 'secret_delete_${DateTime.now().microsecondsSinceEpoch}';
    final completer = Completer<void>();
    _secretDeleteCompleters[requestId] = completer;
    _sendToActiveSessionServer({
      'type': 'secret_delete',
      'requestId': requestId,
      'secretId': secret.secretId,
      if (_activeSessionId != null) 'sessionId': _activeSessionId,
      if (_activeSessionCwd != null) 'cwd': _activeSessionCwd,
    });
    return completer.future.timeout(
      const Duration(seconds: 30),
      onTimeout: () {
        _secretDeleteCompleters.remove(requestId);
        throw TimeoutException('Timed out deleting secret');
      },
    );
  }

  void refreshHtmlPlans() {
    final serverId = _activeSessionServerId ?? _activeServerId;
    final sessionId = _activeSessionId;
    _htmlPlanListTimeout?.cancel();
    if (serverId == null ||
        serverId.isEmpty ||
        sessionId == null ||
        sessionId.isEmpty) {
      _htmlPlansLoading = false;
      _htmlPlansError = 'Open a saved session to manage its HTML plans.';
      notifyListeners();
      return;
    }
    if (_connMgr.statusOf(serverId) != ConnectionStatus.connected) {
      _htmlPlansLoading = false;
      _htmlPlansError =
          'The selected computer is offline. Reconnect it and try again.';
      notifyListeners();
      return;
    }
    final requestId = 'html_plans_${DateTime.now().microsecondsSinceEpoch}';
    _htmlPlanListRequestId = requestId;
    _htmlPlansLoading = true;
    _htmlPlansError = null;
    _connMgr.sendToServer(serverId, {
      'type': 'html_plan_list',
      'requestId': requestId,
      'sessionId': sessionId,
    });
    _htmlPlanListTimeout = Timer(const Duration(seconds: 15), () {
      if (_htmlPlanListRequestId != requestId) return;
      _htmlPlanListRequestId = null;
      _htmlPlansLoading = false;
      _htmlPlansError =
          'The computer did not answer the HTML plan request. Reconnect it, or update SocketAgent if it is running an older version.';
      notifyListeners();
    });
    notifyListeners();
  }

  Future<HtmlPlan> renameHtmlPlan(HtmlPlan plan, String title) {
    final sessionId = _activeSessionId;
    if (sessionId == null || sessionId.isEmpty) {
      throw StateError('No active session');
    }
    final requestId =
        'html_plan_rename_${DateTime.now().microsecondsSinceEpoch}';
    final completer = Completer<HtmlPlan>();
    _htmlPlanRenameCompleters[requestId] = completer;
    _sendToActiveSessionServer({
      'type': 'html_plan_rename',
      'requestId': requestId,
      'sessionId': sessionId,
      'planId': plan.planId,
      'title': title.trim(),
    });
    return completer.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        _htmlPlanRenameCompleters.remove(requestId);
        throw TimeoutException('Timed out renaming HTML plan');
      },
    );
  }

  Future<void> deleteHtmlPlan(HtmlPlan plan) {
    final sessionId = _activeSessionId;
    if (sessionId == null || sessionId.isEmpty) {
      throw StateError('No active session');
    }
    final requestId =
        'html_plan_delete_${DateTime.now().microsecondsSinceEpoch}';
    final completer = Completer<void>();
    _htmlPlanDeleteCompleters[requestId] = completer;
    _sendToActiveSessionServer({
      'type': 'html_plan_delete',
      'requestId': requestId,
      'sessionId': sessionId,
      'planId': plan.planId,
    });
    return completer.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        _htmlPlanDeleteCompleters.remove(requestId);
        throw TimeoutException('Timed out deleting HTML plan');
      },
    );
  }

  Future<List<HtmlPlanRevisionSummary>> getHtmlPlanRevisions(HtmlPlan plan) {
    final sessionId = _activeSessionId;
    if (sessionId == null || sessionId.isEmpty) {
      throw StateError('No active session');
    }
    final requestId =
        'html_plan_revisions_${DateTime.now().microsecondsSinceEpoch}';
    final completer = Completer<List<HtmlPlanRevisionSummary>>();
    _htmlPlanRevisionListCompleters[requestId] = completer;
    _sendToActiveSessionServer({
      'type': 'html_plan_revision_list',
      'requestId': requestId,
      'sessionId': sessionId,
      'planId': plan.planId,
    });
    return completer.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        _htmlPlanRevisionListCompleters.remove(requestId);
        throw TimeoutException('Timed out loading HTML plan revisions');
      },
    );
  }

  Future<HtmlPlanRevisionDetail> getHtmlPlanRevision(
    HtmlPlan plan,
    int revision, {
    int? baseRevision,
  }) {
    final sessionId = _activeSessionId;
    if (sessionId == null || sessionId.isEmpty) {
      throw StateError('No active session');
    }
    final requestId =
        'html_plan_revision_${DateTime.now().microsecondsSinceEpoch}';
    final completer = Completer<HtmlPlanRevisionDetail>();
    _htmlPlanRevisionDetailCompleters[requestId] = completer;
    _sendToActiveSessionServer({
      'type': 'html_plan_revision_get',
      'requestId': requestId,
      'sessionId': sessionId,
      'planId': plan.planId,
      'revision': revision,
      'baseRevision': ?baseRevision,
    });
    return completer.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        _htmlPlanRevisionDetailCompleters.remove(requestId);
        throw TimeoutException('Timed out loading HTML plan revision');
      },
    );
  }

  Future<HtmlPlan> rollbackHtmlPlan(HtmlPlan plan, int revision) {
    final sessionId = _activeSessionId;
    if (sessionId == null || sessionId.isEmpty) {
      throw StateError('No active session');
    }
    final requestId =
        'html_plan_rollback_${DateTime.now().microsecondsSinceEpoch}';
    final completer = Completer<HtmlPlan>();
    _htmlPlanRollbackCompleters[requestId] = completer;
    _sendToActiveSessionServer({
      'type': 'html_plan_rollback',
      'requestId': requestId,
      'sessionId': sessionId,
      'planId': plan.planId,
      'revision': revision,
    });
    return completer.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        _htmlPlanRollbackCompleters.remove(requestId);
        throw TimeoutException('Timed out rolling back HTML plan');
      },
    );
  }

  /// Clear file attachment state (without notifyListeners)
  void _clearAttachment() {
    _secretInventoryRequestTracker.cancel();
    // Secrets kept for their session wait there; only orphans are wiped.
    final kept = _sessionSecretDrafts.values.expand((secrets) => secrets);
    for (final secret in _pendingSecretAttachments) {
      if (!kept.contains(secret)) secret.clearValue();
    }
    _pendingFileAttachments.clear();
    _pendingSecretAttachments.clear();
    _uploadProgress = null;
    _pendingUploadId = null;
    _uploadCompleter = null;
    _secretInventory = [];
    _secretInventoryLoading = false;
    _secretInventoryError = null;
    _htmlPlanListTimeout?.cancel();
    _htmlPlanListTimeout = null;
    _htmlPlanListRequestId = null;
    _htmlPlans = [];
    _htmlPlansLoading = false;
    _htmlPlansError = null;
  }

  /// Clear raw SDK debug state
  void _clearRawState() {
    _rawItems.clear();
    _currentMessageGroup = null;
    _currentContentBlock = null;
    _rawThrottle?.cancel();
    _rawThrottle = null;
  }

  void createNewSession({
    String? cwd,
    String? serverId,
    String? backend,
    bool fleeting = false,
  }) {
    _messages = [];
    _pendingInjectedMessageCount = 0;
    _pendingLocalUserMessageIds.clear();
    _pendingCacheUserPromptContent.clear();
    _todos = [];
    _dismissedTodoKeys.clear();
    _taskListDismissed = false;
    _dismissedTasksLoadGeneration++;
    _lastUsage = null;
    _activeSessionId = null;
    _activeSessionServerId = null;
    final effectiveBackend = backend ?? preferredBackendForServer(serverId);
    _activeSessionBackend = effectiveBackend;
    _codexFastMode = false;
    _claudeAutoCompactEnabled = true;
    _claudeAutoCompactWindowOverride = null;
    _effort = 'high';
    _thinking = {'type': 'adaptive'};
    _codexCollaborationMode = 'default';
    _clearLiveMessageStreams();
    _isProcessing = false;
    _processingSetAt = null;
    _stopPromptRuntime();
    _isCompacting = false;
    _permissionMode = 'bypassPermissions';
    _historyOffset = 0;
    _isLoadingMore = false;
    _sessionModel = null;
    _supportedModels = [];
    _mcpServers = [];
    _mcpLoginsPending.clear();
    _mcpLoginErrors.clear();
    _subagentTasks.clear();
    _backgroundTasks.clear();
    _workflowTasks.clear();
    _pendingPrepends = [];
    _promptSuggestions = [];
    _contextUsage = null;
    _requiresAction = false;
    _pendingImageLoads.clear();
    _toolEventReconciler.clear();
    _clearAttachment();
    _restoreComposerAttachments();
    _clearRawState();
    // Set active server to the target server
    if (serverId != null) {
      _connMgr.activeServerId = serverId;
    } else if (_activeServerId == null && _serverConfigs.isNotEmpty) {
      _connMgr.activeServerId = _serverConfigs.first.id;
    }
    _activeSessionServerId = serverId ?? _activeServerId;
    // Use per-server defaultCwd, falling back to global _defaultCwd for primary server.
    // If no default is configured, don't send cwd — server uses its own DEFAULT_CWD from .env.
    String? effectiveCwd = cwd;
    if (effectiveCwd == null) {
      final serverConfig =
          _serverConfigs.where((s) => s.id == serverId).firstOrNull ??
          _serverConfigs.firstOrNull;
      if (serverConfig != null && serverConfig.defaultCwd.isNotEmpty) {
        effectiveCwd = serverConfig.defaultCwd;
      } else if (_defaultCwd.isNotEmpty &&
          (serverId == null ||
              _serverConfigs.length <= 1 ||
              serverId == _serverConfigs.firstOrNull?.id)) {
        effectiveCwd = _defaultCwd; // Legacy global fallback for primary server
      }
    }
    if (effectiveCwd != null) {
      addRecentCwd(effectiveCwd, serverId: serverId);
    }
    _activeSessionCwd = effectiveCwd;
    _activeSessionTitle = 'Untitled';
    _draftConversationId = 'draft_${DateTime.now().microsecondsSinceEpoch}';
    final msg = <String, dynamic>{
      'type': 'new_session',
      'cwd': ?effectiveCwd,
      'backend': effectiveBackend,
      // Older servers ignore the field and start a permanent session.
      if (fleeting) 'lifetime': 'fleeting',
    };
    if (serverId != null) {
      _connMgr.sendToServer(serverId, msg);
    } else {
      _send(msg);
    }
    notifyListeners();
  }

  /// Backends the given server supports, ordered by UI preference. Defaults to ['claude'] when the
  /// capability message hasn't arrived yet (older servers won't send it at
  /// all, so legacy claude-only behavior is the safe default).
  List<String> backendsForServer(String? serverId) {
    final effectiveServerId =
        serverId ?? _activeServerId ?? _serverConfigs.firstOrNull?.id;
    if (effectiveServerId == null) return const ['claude'];
    final raw = _serverBackends[effectiveServerId] ?? const ['claude'];
    if (!raw.contains('codex')) return raw;
    return ['codex', ...raw.where((b) => b != 'codex')];
  }

  String _backendInstallKey(String serverId, String backend) =>
      '$serverId::$backend';

  BackendInstallState? backendInstallState(String serverId, String backend) {
    return _backendInstallStates[_backendInstallKey(serverId, backend)];
  }

  void _runBackendOperation(
    String serverId, {
    String backend = 'codex',
    required bool reinstall,
    required bool authenticate,
    required String operation,
    bool forceAuthenticate = false,
    String authMethod = 'device',
  }) {
    if (_connMgr.statusOf(serverId) != ConnectionStatus.connected) return;
    final key = _backendInstallKey(serverId, backend);
    final requestId =
        'backend_${operation}_${backend}_${DateTime.now().millisecondsSinceEpoch}';
    final backendName = agent_backend.isAgentBackend(backend)
        ? agent_backend.backendName(backend)
        : 'Backend';
    final operationName = operation == 'auth' ? 'sign-in' : 'repair';
    _backendInstallAckTimers.remove(key)?.cancel();
    _backendInstallStates[key] = BackendInstallState(
      backend: backend,
      requestId: requestId,
      operation: operation,
      phase: operation == 'auth' ? 'auth' : 'install',
      message: 'Starting $backendName $operationName...',
      authMethod: authMethod,
    );
    _connMgr.sendToServer(serverId, {
      'type': 'backend_install',
      'backend': backend,
      'reinstall': reinstall,
      'authenticate': authenticate,
      if (forceAuthenticate) 'forceAuthenticate': true,
      if (authenticate && backend == 'codex') 'authMethod': authMethod,
      'operation': operation,
      'requestId': requestId,
    });
    _backendInstallAckTimers[key] = Timer(const Duration(seconds: 15), () {
      _backendInstallAckTimers.remove(key);
      final state = _backendInstallStates[key];
      if (state == null || !state.running) return;
      _backendInstallStates[key] = BackendInstallState(
        backend: backend,
        requestId: requestId,
        operation: operation,
        phase: operation == 'auth' ? 'auth' : 'install',
        status: 'failed',
        running: false,
        message:
            'The computer did not acknowledge the $operationName request. It may be running an older SocketAgent build or its SocketAgent process may be stuck. Run Check for Updates / Update Now, then try again.',
      );
      notifyListeners();
    });
    notifyListeners();
  }

  void repairBackend(
    String serverId, {
    String backend = 'codex',
    bool reinstall = true,
  }) {
    _runBackendOperation(
      serverId,
      backend: backend,
      reinstall: reinstall,
      authenticate: false,
      operation: 'repair',
    );
  }

  void authenticateBackend(
    String serverId, {
    String backend = 'codex',
    bool force = false,
    String authMethod = 'device',
  }) {
    _runBackendOperation(
      serverId,
      backend: backend,
      reinstall: false,
      authenticate: true,
      operation: 'auth',
      forceAuthenticate: force,
      authMethod: authMethod,
    );
  }

  final _backendAuthCallbackReplies = <String, Completer<bool>>{};

  bool backendServerIsLocal(String serverId) {
    final config = _serverConfigs.where((s) => s.id == serverId).firstOrNull;
    return config != null &&
        !config.useRelay &&
        [
          'localhost',
          '127.0.0.1',
          '::1',
          '[::1]',
        ].contains(config.host.toLowerCase());
  }

  Future<void> completeCodexBrowserSignIn(
    String serverId,
    String requestId,
    String callbackUrl,
  ) async {
    final state = backendInstallState(serverId, 'codex');
    if (state?.requestId != requestId || state?.running != true) {
      throw StateError('This sign-in has ended.');
    }
    final key = '$serverId::$requestId';
    if (_backendAuthCallbackReplies.containsKey(key)) {
      throw StateError('Sign-in is already finishing.');
    }
    final reply = Completer<bool>();
    _backendAuthCallbackReplies[key] = reply;
    try {
      _connMgr.sendToServer(serverId, {
        'type': 'backend_auth_callback',
        'requestId': requestId,
        'callbackUrl': callbackUrl,
      });
      if (!await reply.future.timeout(const Duration(seconds: 20))) {
        throw StateError(
          'Could not finish sign-in. Try again or use a device code.',
        );
      }
    } finally {
      _backendAuthCallbackReplies.remove(key);
    }
  }

  void cancelBackendOperation(
    String serverId, {
    String backend = 'codex',
    bool force = false,
  }) {
    final key = _backendInstallKey(serverId, backend);
    final state = _backendInstallStates[key];
    if (state == null || (!state.running && !force)) return;
    _connMgr.sendToServer(serverId, {
      'type': 'backend_install_cancel',
      'backend': backend,
      if (!force) 'requestId': state.requestId,
    });
    state.message = 'Stopping backend operation...';
    state.status = 'running';
    state.running = true;
    notifyListeners();
  }

  void _handleBackendInstallProgress(
    Map<String, dynamic> msg,
    String? serverId,
  ) {
    if (serverId == null || serverId.isEmpty) return;
    final backend = msg['backend'] as String? ?? 'codex';
    final key = _backendInstallKey(serverId, backend);
    _backendInstallAckTimers.remove(key)?.cancel();
    final existing = _backendInstallStates[key];
    final requestId =
        msg['requestId'] as String? ??
        existing?.requestId ??
        'backend_${DateTime.now().millisecondsSinceEpoch}';
    final state = existing?.requestId == requestId
        ? existing!
        : BackendInstallState(
            backend: backend,
            requestId: requestId,
            operation: msg['operation'] as String? ?? 'repair',
          );
    state.apply(msg);
    _backendInstallStates[key] = state;

    if (!state.running) {
      _backendInstallAckTimers.remove(key)?.cancel();
      if (state.completedAuthentication) {
        _removeResolvedBackendAuthCards(serverId, backend);
        _backendAuthResolvedController.add({
          'serverId': serverId,
          'backend': backend,
        });
      }
      requestServerSettings(serverId: serverId);
      _connMgr.sendToServer(serverId, {'type': 'list_sessions'});
    }
    notifyListeners();
  }

  void _handleBackendAuthRequired(Map<String, dynamic> msg, String? serverId) {
    if (serverId == null || serverId.isEmpty) return;
    final backend = msg['backend'] as String? ?? 'codex';
    final backendName = agent_backend.isAgentBackend(backend)
        ? agent_backend.backendName(backend)
        : 'Backend';
    final authScope = msg['authScope']?.toString() ?? 'openai';
    final targetSessionId = msg['sessionId']?.toString();
    final mcpServerName = msg['mcpServerName']?.toString();
    final message =
        msg['message'] as String? ??
        '$backendName authentication is invalid or expired.';
    final detail = msg['detail'] as String?;

    final existingHealth = List<Map<String, dynamic>>.from(
      _serverBackendHealth[serverId] ?? const <Map<String, dynamic>>[],
    );
    final healthEntry = <String, dynamic>{
      'backend': backend,
      'enabled': true,
      'available': false,
      'severity': 'error',
      'kind': 'auth',
      'reason': '$backendName authentication is invalid or expired.',
      if (detail != null && detail.isNotEmpty) 'detail': detail,
    };
    final idx = existingHealth.indexWhere(
      (entry) => entry['backend']?.toString() == backend,
    );
    if (idx >= 0) {
      existingHealth[idx] = {...existingHealth[idx], ...healthEntry};
    } else {
      existingHealth.add(healthEntry);
    }
    _serverBackendHealth[serverId] = existingHealth;

    // The user chooses browser or device sign-in from the card. A provider
    // outage can also return an auth error, so do not start login automatically.

    final belongsToVisibleSession =
        (targetSessionId == null ||
            targetSessionId.isEmpty ||
            targetSessionId == _activeSessionId) &&
        (_activeSessionServerId == null || _activeSessionServerId == serverId);
    if (belongsToVisibleSession) {
      final card = ChatMessage.backendAuth(
        serverId: serverId,
        backend: backend,
        authScope: authScope,
        message: message,
        sessionId: targetSessionId,
        mcpServerName: mcpServerName,
      );
      if (!_messages.any((existing) => existing.id == card.id)) {
        _messages.add(card);
      }
    }
    if (belongsToVisibleSession) {
      _isProcessing = false;
      _stopPromptRuntime();
    }
    _backendAuthRequiredController.add({
      'serverId': serverId,
      'backend': backend,
      'authScope': authScope,
      if (mcpServerName != null && mcpServerName.isNotEmpty)
        'mcpServerName': mcpServerName,
      'message': message,
    });
    requestServerSettings(serverId: serverId);
    notifyListeners();
  }

  void _handleTerminalMessage(Map<String, dynamic> msg, String? serverId) {
    if (_terminalServerId != null &&
        serverId != null &&
        serverId != _terminalServerId) {
      return;
    }

    final enriched = <String, dynamic>{...msg, '_serverId': ?serverId};
    _terminalServerId ??= serverId;

    switch (msg['type']) {
      case 'terminal_status':
        _terminalStatus = enriched;
        break;
      case 'terminal_exited':
        _terminalStatus = {
          ...?_terminalStatus,
          'running': false,
          'exitCode': msg['exitCode'],
          if (msg['signal'] != null) 'signal': msg['signal'],
          '_serverId': ?serverId,
        };
        break;
      case 'terminal_error':
        _terminalStatus = {
          ...?_terminalStatus,
          'error': msg['message'],
          '_serverId': ?serverId,
        };
        break;
    }

    _terminalEvents.add(enriched);
    notifyListeners();
  }

  void _captureServerRuntimeInfo(Map<String, dynamic> msg, String serverId) {
    final existing = Map<String, dynamic>.from(
      _serverRuntimeInfo[serverId] ?? const <String, dynamic>{},
    );
    final previousVersion = existing['version']?.toString();
    final previousHash = existing['hash']?.toString();

    final running = msg['running'];
    if (running is Map) {
      existing.addAll(Map<String, dynamic>.from(running));
    }

    final releaseVersion = msg['serverReleaseVersion'];
    if (releaseVersion != null && releaseVersion.toString().isNotEmpty) {
      existing['version'] = releaseVersion.toString();
    }

    final commit = msg['serverCommit'] ?? msg['serverVersion'];
    if (commit != null && commit.toString().isNotEmpty) {
      existing['hash'] = commit.toString();
    }

    final startedAt = msg['serverStartedAt'];
    if (startedAt != null) existing['startedAt'] = startedAt.toString();

    final elevated = msg['windowsElevated'];
    if (elevated is bool) existing['windowsElevated'] = elevated;
    final elevation = msg['windowsSetupElevationVersion'];
    if (elevation is int) existing['windowsSetupElevationVersion'] = elevation;

    final pid = msg['serverPid'];
    if (pid != null) existing['pid'] = pid;

    if (existing.isNotEmpty) {
      _serverRuntimeInfo[serverId] = existing;
      if (existing['version']?.toString() != previousVersion ||
          existing['hash']?.toString() != previousHash) {
        unawaited(_persistServerBuildCache());
      }
    }
  }

  void _loadServerBuildCache(SharedPreferences prefs) {
    final raw = prefs.getString(_serverBuildCachePrefsKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final configuredIds = _serverConfigs.map((config) => config.id).toSet();
      for (final entry in decoded.entries) {
        final serverId = entry.key.toString();
        if (!configuredIds.contains(serverId) || entry.value is! Map) continue;
        final cached = Map<String, dynamic>.from(entry.value as Map);
        final version = cached['version']?.toString();
        final hash = cached['hash']?.toString();
        if ((version == null || version.isEmpty) &&
            (hash == null || hash.isEmpty)) {
          continue;
        }
        _serverRuntimeInfo[serverId] = {
          if (version != null && version.isNotEmpty) 'version': version,
          if (hash != null && hash.isNotEmpty) 'hash': hash,
        };
      }
    } catch (_) {}
  }

  Future<void> _persistServerBuildCache() async {
    final prefs = _cachedPrefs ?? await SharedPreferences.getInstance();
    _cachedPrefs = prefs;
    final configuredIds = _serverConfigs.map((config) => config.id).toSet();
    final payload = <String, Map<String, String>>{};
    for (final entry in _serverRuntimeInfo.entries) {
      if (!configuredIds.contains(entry.key)) continue;
      final version = entry.value['version']?.toString();
      final hash = entry.value['hash']?.toString();
      if ((version == null || version.isEmpty) &&
          (hash == null || hash.isEmpty)) {
        continue;
      }
      payload[entry.key] = {
        if (version != null && version.isNotEmpty) 'version': version,
        if (hash != null && hash.isNotEmpty) 'hash': hash,
      };
    }
    if (payload.isEmpty) {
      await prefs.remove(_serverBuildCachePrefsKey);
    } else {
      await prefs.setString(_serverBuildCachePrefsKey, jsonEncode(payload));
    }
  }

  Map<String, dynamic> _attachServerRuntimeInfo(
    Map<String, dynamic> info,
    String? serverId,
  ) {
    if (serverId == null) return info;
    final runtime = _serverRuntimeInfo[serverId];
    if (runtime == null || runtime.isEmpty) return info;

    final mergedRuntime = Map<String, dynamic>.from(runtime);
    final returnedRuntime = info['running'];
    if (returnedRuntime is Map) {
      mergedRuntime.addAll(Map<String, dynamic>.from(returnedRuntime));
    }

    return {...info, 'running': mergedRuntime};
  }

  String preferredBackendForServer(String? serverId) {
    final backends = backendsForServer(serverId);
    final effectiveServerId =
        serverId ?? _activeServerId ?? _serverConfigs.firstOrNull?.id;
    if (effectiveServerId == null) return backends.firstOrNull ?? 'claude';

    final health = _serverBackendHealth[effectiveServerId];
    if (health == null || health.isEmpty) {
      return backends.firstOrNull ?? 'claude';
    }

    bool isUsable(String backend) {
      final entry = health
          .where((item) => item['backend']?.toString() == backend)
          .firstOrNull;
      if (entry == null) return true;
      return entry['available'] == true &&
          entry['severity']?.toString() != 'error' &&
          entry['severity']?.toString() != 'disabled';
    }

    return backends.firstWhere(
      isUsable,
      orElse: () => backends.firstOrNull ?? 'claude',
    );
  }

  void _captureCodexDriverSettings(Map<String, dynamic> msg, String serverId) {
    final defaultCwd = msg['defaultCwd'] as String?;
    if (defaultCwd != null && defaultCwd.isNotEmpty) {
      final idx = _serverConfigs.indexWhere((config) => config.id == serverId);
      if (idx >= 0 && _serverConfigs[idx].defaultCwd != defaultCwd) {
        _serverConfigs[idx] = _serverConfigs[idx].copyWith(
          defaultCwd: defaultCwd,
        );
        unawaited(_saveServerConfigs());
      }
    }

    final systemPrompt = msg['systemPrompt'] as String?;
    if (systemPrompt != null) {
      final idx = _serverConfigs.indexWhere((config) => config.id == serverId);
      if (idx >= 0 && _serverConfigs[idx].systemPrompt != systemPrompt) {
        _serverConfigs[idx] = _serverConfigs[idx].copyWith(
          systemPrompt: systemPrompt,
        );
        unawaited(_saveServerConfigs());
      }
    }

    final autoCompactWindow = msg['claudeAutoCompactWindow'];
    if (autoCompactWindow is num) {
      _serverClaudeAutoCompactWindows[serverId] = autoCompactWindow.toInt();
    } else if (msg.containsKey('claudeAutoCompactWindow')) {
      _serverClaudeAutoCompactWindows.remove(serverId);
    }

    final sentFileRetention = msg['sentFileRetentionDays'];
    if (sentFileRetention is num) {
      _serverSentFileRetentionDays[serverId] = sentFileRetention.toInt();
    }

    final rawModes = msg['codexCollaborationModes'];
    if (rawModes is List) {
      _serverCodexCollaborationModes[serverId] = rawModes
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
    }

    final rawIssues = msg['issues'];
    if (rawIssues is List) {
      _serverIssues[serverId] = [
        for (final raw in rawIssues) ?ComputerIssue.fromPayload(raw),
      ];
    }

    final rawHealth = msg['backendHealth'];
    if (rawHealth is List) {
      final health = rawHealth
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
      _serverBackendHealth[serverId] = health;

      for (final entry in health) {
        final backend = entry['backend']?.toString();
        final severity = entry['severity']?.toString();
        if (backend == null || backend.isEmpty || severity != 'ok') continue;

        _removeResolvedBackendAuthCards(serverId, backend);

        final key = _backendInstallKey(serverId, backend);
        final state = _backendInstallStates[key];
        if (state == null) continue;
        if (state.operation == 'auth' && state.running) continue;

        _backendInstallAckTimers.remove(key)?.cancel();
        state.phase = 'probe';
        state.status = 'completed';
        state.running = false;
        state.message = agent_backend.isAgentBackend(backend)
            ? '${agent_backend.backendName(backend)} is available.'
            : 'Backend is available.';
        state.authUrl = null;
        state.authCode = null;
        _backendAuthResolvedController.add({
          'serverId': serverId,
          'backend': backend,
        });
      }
    }
  }

  void _removeResolvedBackendAuthCards(String serverId, String backend) {
    _messages.removeWhere((message) {
      if (message.type != MessageType.backendAuth) return false;
      final input = message.toolInput ?? const <String, dynamic>{};
      return input['_serverId']?.toString() == serverId &&
          input['backend']?.toString() == backend &&
          (input['authScope']?.toString() ?? 'openai') == 'openai';
    });
  }

  void requestServerSettings({String? serverId}) {
    if (serverId != null) {
      _connMgr.sendToServer(serverId, {'type': 'get_server_settings'});
    } else {
      _connMgr.sendToAll({'type': 'get_server_settings'});
    }
  }

  void requestActiveSkills() {
    final serverId = _activeServerId;
    if (serverId == null) return;
    if (_connMgr.statusOf(serverId) != ConnectionStatus.connected) return;
    _connMgr.sendToServer(serverId, {'type': 'skills_list'});
  }

  void _requestActiveCodexMetadata() {
    if (_activeSessionBackend != 'codex') return;
    requestActiveSkills();
    requestCodexCollaborationModes();
  }

  void _sendServerSettings(
    String serverId, {
    String? defaultCwd,
    String? systemPrompt,
    int? claudeAutoCompactWindow,
    bool includeClaudeAutoCompactWindow = false,
    int? sentFileRetentionDays,
  }) {
    final msg = <String, dynamic>{
      'type': 'set_server_settings',
      'defaultCwd': ?defaultCwd,
      'systemPrompt': ?systemPrompt,
      'sentFileRetentionDays': ?sentFileRetentionDays,
      if (includeClaudeAutoCompactWindow)
        'claudeAutoCompactWindow': claudeAutoCompactWindow,
    };
    if (_connMgr.statusOf(serverId) == ConnectionStatus.connected) {
      _connMgr.sendToServer(serverId, msg);
      return;
    }
    Future.delayed(const Duration(seconds: 2), () {
      if (_connMgr.statusOf(serverId) == ConnectionStatus.connected) {
        _connMgr.sendToServer(serverId, msg);
      }
    });
  }

  void requestCodexCollaborationModes({String? serverId}) {
    final targetServerId = serverId ?? _activeServerId;
    final msg = {'type': 'codex_collaboration_modes'};
    if (targetServerId != null) {
      _connMgr.sendToServer(targetServerId, msg);
    } else {
      _send(msg);
    }
  }

  void _handleCodexGoalState(Map<String, dynamic> msg, String? serverId) {
    final requestId = msg['requestId']?.toString();
    final sessionId = msg['sessionId']?.toString() ?? '';
    final resolvedServerId = serverId ?? activeSessionServerId;
    final completer = requestId == null
        ? null
        : _codexGoalCompleters.remove(requestId);
    if (sessionId.isEmpty ||
        resolvedServerId == null ||
        resolvedServerId.isEmpty) {
      completer?.completeError(
        StateError('Goal response was missing its session or computer'),
      );
      return;
    }

    final key = '$resolvedServerId::$sessionId';
    if (requestId != null) _loadingCodexGoals.remove(key);
    if (msg['ok'] != true) {
      final error = msg['error']?.toString() ?? 'Goal operation failed';
      _codexGoalErrors[key] = error;
      completer?.completeError(StateError(error));
      notifyListeners();
      return;
    }

    CodexGoal? goal;
    final rawGoal = msg['goal'];
    try {
      if (rawGoal is Map) {
        goal = CodexGoal.fromJson(Map<String, dynamic>.from(rawGoal));
      }
    } catch (error) {
      final message = 'Invalid goal state: $error';
      _codexGoalErrors[key] = message;
      completer?.completeError(StateError(message));
      notifyListeners();
      return;
    }
    _codexGoals[key] = goal;
    _loadedCodexGoals.add(key);
    _codexGoalErrors.remove(key);
    completer?.complete(goal);
    notifyListeners();
  }

  Future<CodexGoal?> _sendCodexGoalRequest(
    String type, {
    String? objective,
    CodexGoalStatus? status,
    int? tokenBudget,
    bool includeTokenBudget = false,
  }) {
    final sessionId = _activeSessionId;
    final serverId = activeSessionServerId;
    if (_activeSessionBackend != 'codex' ||
        sessionId == null ||
        sessionId.isEmpty ||
        serverId == null ||
        serverId.isEmpty) {
      return Future.error(
        StateError('Open a Codex session to manage its goal'),
      );
    }
    final advertisedVersion = _serverCodexGoalVersions[serverId];
    if (advertisedVersion != null && advertisedVersion < 1) {
      return Future.error(
        StateError('Update this computer to manage Codex goals'),
      );
    }

    final requestId =
        'codex_goal_${DateTime.now().microsecondsSinceEpoch}_${_codexGoalCompleters.length}';
    final key = '$serverId::$sessionId';
    final completer = Completer<CodexGoal?>();
    _codexGoalCompleters[requestId] = completer;
    _loadingCodexGoals.add(key);
    _codexGoalErrors.remove(key);
    final sent = _connMgr.sendToServer(serverId, {
      'type': type,
      'requestId': requestId,
      'sessionId': sessionId,
      'objective': ?objective,
      if (status != null) 'status': status.wireValue,
      if (includeTokenBudget) 'tokenBudget': tokenBudget,
    });
    if (!sent) {
      _codexGoalCompleters.remove(requestId);
      _loadingCodexGoals.remove(key);
      const message = 'This computer is not connected';
      _codexGoalErrors[key] = message;
      notifyListeners();
      return Future.error(StateError(message));
    }
    notifyListeners();
    return completer.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () {
        _codexGoalCompleters.remove(requestId);
        _loadingCodexGoals.remove(key);
        const message = 'Goal request timed out';
        _codexGoalErrors[key] = message;
        notifyListeners();
        throw TimeoutException(message);
      },
    );
  }

  Future<CodexGoal?> refreshCodexGoal() =>
      _sendCodexGoalRequest('codex_goal_get');

  Future<CodexGoal> updateCodexGoal({
    String? objective,
    CodexGoalStatus? status,
    int? tokenBudget,
    bool includeTokenBudget = false,
  }) async {
    final goal = await _sendCodexGoalRequest(
      'codex_goal_set',
      objective: objective,
      status: status,
      tokenBudget: tokenBudget,
      includeTokenBudget: includeTokenBudget,
    );
    if (goal == null) throw StateError('Codex did not return the updated goal');
    return goal;
  }

  Future<void> clearCodexGoal() async {
    await _sendCodexGoalRequest('codex_goal_clear');
  }

  Future<Map<String, dynamic>> consumeCodexReset(
    String attemptId, {
    required String? sessionId,
    required String? serverId,
  }) async {
    if (sessionId == null ||
        serverId == null ||
        _activeSessionId != sessionId ||
        _activeServerId != serverId ||
        _activeSessionBackend != 'codex') {
      throw StateError(
        'The selected account/session changed. Reopen account usage.',
      );
    }
    return _codexResetAttempts.run(
      serverId,
      attemptId,
      (savedAttempt) => _sendCodexReset(
        savedAttempt,
        sessionId: sessionId,
        serverId: serverId,
      ),
    );
  }

  Future<Map<String, dynamic>> _sendCodexReset(
    String attemptId, {
    required String sessionId,
    required String serverId,
  }) async {
    if (_activeSessionId != sessionId || _activeServerId != serverId) {
      throw StateError(
        'The selected account/session changed. Reopen account usage.',
      );
    }
    final requestId = 'reset_${DateTime.now().microsecondsSinceEpoch}';
    final completer = Completer<Map<String, dynamic>>();
    _pendingCodexResets[requestId] = completer;
    _codexResetServers[requestId] = serverId;
    try {
      final sent = _connMgr.sendToServer(serverId, {
        'type': 'consume_codex_reset',
        'sessionId': sessionId,
        'requestId': requestId,
        'idempotencyKey': attemptId,
        'confirmed': true,
      });
      if (!sent) {
        throw StateError(
          'Server disconnected. Reconnect and retry this reset.',
        );
      }
      final result = await completer.future.timeout(
        const Duration(seconds: 30),
        onTimeout: () => throw StateError(
          'Reset result was not received. Retry to check the same reset without spending another.',
        ),
      );
      if (result['error'] != null) throw StateError(result['error'].toString());
      if (_activeSessionId == sessionId &&
          _activeServerId == serverId &&
          result['payload'] is Map) {
        _codexStatus = Map<String, dynamic>.from(result['payload']);
        notifyListeners();
      }
      return result;
    } finally {
      _pendingCodexResets.remove(requestId);
      _codexResetServers.remove(requestId);
    }
  }

  /// The Claude plan's rate-limit windows, fetched on demand.
  ///
  /// Null when the session is not Claude, the server is older, or the account
  /// has no plan limits (API key, Bedrock, Vertex).
  ///
  /// Throws [TimeoutException] when the server doesn't answer within 6 s, so
  /// the caller can tell a lost reply from an account with no limits.
  Future<Map<String, dynamic>?> requestClaudeUsage() {
    _pendingClaudeUsage?.complete(null);
    final completer = Completer<Map<String, dynamic>?>();
    _pendingClaudeUsage = completer;
    _send({'type': 'get_claude_usage'});
    return completer.future.timeout(_accountReadTimeout).whenComplete(() {
      if (_pendingClaudeUsage == completer) _pendingClaudeUsage = null;
    });
  }

  static const _accountReadTimeout = Duration(seconds: 6);

  /// The Gemini / Antigravity account's quota windows, fetched on demand.
  /// Throws [TimeoutException] like [requestClaudeUsage].
  Future<Map<String, dynamic>?> requestGeminiUsage() {
    _pendingGeminiUsage?.complete(null);
    final completer = Completer<Map<String, dynamic>?>();
    _pendingGeminiUsage = completer;
    _send({'type': 'get_gemini_usage'});
    return completer.future.timeout(_accountReadTimeout).whenComplete(() {
      if (_pendingGeminiUsage == completer) _pendingGeminiUsage = null;
    });
  }

  /// The Codex account's status and rate limits. Throws [TimeoutException]
  /// like [requestClaudeUsage].
  Future<Map<String, dynamic>?> requestCodexStatus() {
    _pendingCodexStatus?.complete(null);
    final completer = Completer<Map<String, dynamic>?>();
    _pendingCodexStatus = completer;
    _send({'type': 'get_codex_status'});
    return completer.future.timeout(_accountReadTimeout).whenComplete(() {
      if (_pendingCodexStatus == completer) _pendingCodexStatus = null;
    });
  }

  void setCodexCollaborationMode(String mode) {
    _codexCollaborationMode = mode;
    final serverId = _activeServerId;
    if (serverId != null) {
      _connMgr.sendToServer(serverId, {
        'type': 'set_codex_collaboration_mode',
        'mode': mode,
      });
    } else {
      _send({'type': 'set_codex_collaboration_mode', 'mode': mode});
    }
    notifyListeners();
  }

  String? get activeSessionBackend => _activeSessionBackend;

  /// Claude, including sessions saved before backends were recorded. Claude
  /// has features the others lack: thinking off, compaction control, rewind.
  bool get activeSessionIsClaude =>
      _activeSessionBackend != 'codex' && _activeSessionBackend != 'gemini';
  String? get _activeCodexGoalKey {
    final sessionId = _activeSessionId;
    final serverId = activeSessionServerId;
    if (sessionId == null ||
        sessionId.isEmpty ||
        serverId == null ||
        serverId.isEmpty) {
      return null;
    }
    return '$serverId::$sessionId';
  }

  CodexGoal? get activeCodexGoal {
    final key = _activeCodexGoalKey;
    return key == null ? null : _codexGoals[key];
  }

  bool get activeCodexGoalLoaded {
    final key = _activeCodexGoalKey;
    return key != null && _loadedCodexGoals.contains(key);
  }

  bool get activeCodexGoalLoading {
    final key = _activeCodexGoalKey;
    return key != null && _loadingCodexGoals.contains(key);
  }

  String? get activeCodexGoalError {
    final key = _activeCodexGoalKey;
    return key == null ? null : _codexGoalErrors[key];
  }

  bool get activeServerSupportsCodexGoals {
    final serverId = activeSessionServerId;
    return serverId != null && (_serverCodexGoalVersions[serverId] ?? 0) >= 1;
  }

  bool get activeServerSupportsSessionMemory {
    final serverId = activeSessionServerId;
    return serverId != null &&
        (_serverSessionMemoryVersions[serverId] ?? 0) >= 1;
  }

  String? get _activeSessionMemoryKey {
    final sessionId = _activeSessionId;
    final serverId = activeSessionServerId;
    if (sessionId == null ||
        sessionId.isEmpty ||
        serverId == null ||
        serverId.isEmpty) {
      return null;
    }
    return '$serverId::$sessionId';
  }

  SessionMemoryState? get activeSessionMemory {
    final key = _activeSessionMemoryKey;
    return key == null ? null : _sessionMemories[key];
  }

  bool get activeSessionMemoryLoading {
    final key = _activeSessionMemoryKey;
    return key != null && _loadingSessionMemories.contains(key);
  }

  String? get activeSessionMemoryError {
    final key = _activeSessionMemoryKey;
    return key == null ? null : _sessionMemoryErrors[key];
  }

  void _handleSessionMemoryState(Map<String, dynamic> msg, String? serverId) {
    final requestId = msg['requestId']?.toString();
    final sessionId = msg['sessionId']?.toString() ?? '';
    final resolvedServerId = serverId ?? activeSessionServerId;
    final completer = requestId == null
        ? null
        : _sessionMemoryCompleters.remove(requestId);
    if (sessionId.isEmpty || resolvedServerId == null) {
      completer?.completeError(StateError('Memory response was incomplete'));
      return;
    }
    try {
      final state = SessionMemoryState.fromJson(
        Map<String, dynamic>.from(msg['state'] as Map? ?? const {}),
      );
      final key = '$resolvedServerId::$sessionId';
      _sessionMemories[key] = state;
      _loadingSessionMemories.remove(key);
      _sessionMemoryErrors.remove(key);
      completer?.complete(state);
      notifyListeners();
    } catch (error) {
      completer?.completeError(error);
    }
  }

  void _handleSessionMemoryError(Map<String, dynamic> msg, String? serverId) {
    final requestId = msg['requestId']?.toString();
    final sessionId = msg['sessionId']?.toString() ?? _activeSessionId ?? '';
    final resolvedServerId = serverId ?? activeSessionServerId;
    final message = msg['message']?.toString() ?? 'Session memory failed';
    final completer = requestId == null
        ? null
        : _sessionMemoryCompleters.remove(requestId);
    if (resolvedServerId != null && sessionId.isNotEmpty) {
      final key = '$resolvedServerId::$sessionId';
      _loadingSessionMemories.remove(key);
      _sessionMemoryErrors[key] = message;
    }
    completer?.completeError(StateError(message));
    notifyListeners();
  }

  Future<SessionMemoryState> _sendSessionMemoryRequest(
    String type, {
    Map<String, dynamic> values = const {},
    String? targetSessionId,
    String? targetServerId,
  }) {
    final sessionId = targetSessionId ?? _activeSessionId;
    final serverId = targetServerId ?? activeSessionServerId;
    if (sessionId == null ||
        sessionId.isEmpty ||
        serverId == null ||
        serverId.isEmpty) {
      return Future.error(StateError('Open a session to manage its memory'));
    }
    final requestId =
        'session_memory_${DateTime.now().microsecondsSinceEpoch}_${_sessionMemoryCompleters.length}';
    final key = '$serverId::$sessionId';
    final completer = Completer<SessionMemoryState>();
    _sessionMemoryCompleters[requestId] = completer;
    _loadingSessionMemories.add(key);
    _sessionMemoryErrors.remove(key);
    final sent = _connMgr.sendToServer(serverId, {
      'type': type,
      'requestId': requestId,
      'sessionId': sessionId,
      ...values,
    });
    if (!sent) {
      _sessionMemoryCompleters.remove(requestId);
      _loadingSessionMemories.remove(key);
      const message = 'This computer is not connected';
      _sessionMemoryErrors[key] = message;
      notifyListeners();
      return Future.error(StateError(message));
    }
    notifyListeners();
    return completer.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () {
        _sessionMemoryCompleters.remove(requestId);
        _loadingSessionMemories.remove(key);
        const message = 'Session memory request timed out';
        _sessionMemoryErrors[key] = message;
        notifyListeners();
        throw TimeoutException(message);
      },
    );
  }

  Future<SessionMemoryState> refreshSessionMemory() =>
      _sendSessionMemoryRequest('get_session_memory');

  Future<SessionMemoryState> upsertSessionMemory({
    String? entryId,
    required SessionMemoryKind kind,
    required String text,
    required bool pinned,
    String status = 'active',
    int? sourceSessionSeq,
    String? sourceEntryId,
  }) => _sendSessionMemoryRequest(
    'upsert_session_memory',
    values: {
      'entryId': ?entryId,
      'kind': kind.wireValue,
      'text': text,
      'pinned': pinned,
      'status': status,
      'sourceSessionSeq': ?sourceSessionSeq,
      'sourceEntryId': ?sourceEntryId,
    },
  );

  Future<SessionMemoryState> deleteSessionMemory(String entryId) =>
      _sendSessionMemoryRequest(
        'delete_session_memory',
        values: {'entryId': entryId},
      );

  Future<SessionMemoryState> updateSessionMemorySettings({
    bool? autoRollover,
    int? maxCompactions,
    int? maxPostCompactionTokens,
    int? recentRuns,
  }) => _sendSessionMemoryRequest(
    'set_session_memory_settings',
    values: {
      'autoRollover': ?autoRollover,
      'maxCompactions': ?maxCompactions,
      'maxPostCompactionTokens': ?maxPostCompactionTokens,
      'recentRuns': ?recentRuns,
    },
  );

  Future<SessionMemoryState> requestSessionMemoryRollover({
    String? sessionId,
    String? serverId,
  }) async {
    final targetSessionId = sessionId ?? _activeSessionId;
    final targetServerId = serverId ?? activeSessionServerId;
    if (targetSessionId != null && targetServerId != null) {
      _setFreshThreadPending(targetServerId, targetSessionId, true);
    }
    try {
      return await _sendSessionMemoryRequest(
        'rollover_session_memory',
        targetSessionId: sessionId,
        targetServerId: serverId,
      );
    } catch (_) {
      if (targetSessionId != null && targetServerId != null) {
        _setFreshThreadPending(targetServerId, targetSessionId, false);
      }
      rethrow;
    }
  }

  void _setFreshThreadPending(String serverId, String sessionId, bool pending) {
    final serverSessions = _perServerSessions[serverId];
    if (serverSessions != null) {
      _perServerSessions[serverId] = [
        for (final session in serverSessions)
          if (session.id == sessionId)
            session.copyWith(freshThreadPending: pending)
          else
            session,
      ];
      _rebuildSessionList();
    } else {
      _sessions = [
        for (final session in _sessions)
          if (session.id == sessionId)
            session.copyWith(freshThreadPending: pending)
          else
            session,
      ];
    }
    notifyListeners();
  }

  void resumeSession(String sessionId, {String? serverId}) {
    _codexStatus = null;
    _messages = [];
    _pendingInjectedMessageCount = 0;
    _pendingLocalUserMessageIds.clear();
    _pendingCacheUserPromptContent.clear();
    _todos = [];
    _dismissedTodoKeys.clear();
    _taskListDismissed = false;
    _lastUsage = null;
    _activeSessionId = sessionId;
    _activeSessionServerId = serverId;
    _effort = 'high';
    _thinking = {'type': 'adaptive'};
    _codexFastMode = false;
    _claudeAutoCompactEnabled = true;
    _claudeAutoCompactWindowOverride = null;
    _codexCollaborationMode = 'default';
    _loadPrepends();
    _clearLiveMessageStreams();
    _isProcessing = false;
    _processingSetAt = null;
    _stopPromptRuntime();
    _permissionMode = null;
    _isCompacting = false;
    _isLoadingHistory = true;
    _isRefreshingHistory = false;
    _historyOffset = 0;
    _isLoadingMore = false;
    final historyRequestId = _beginInitialHistoryRequest(sessionId);
    _sessionModel = null;
    _supportedModels = [];
    _mcpServers = [];
    _mcpLoginsPending.clear();
    _mcpLoginErrors.clear();
    _subagentTasks.clear();
    _backgroundTasks.clear();
    _workflowTasks.clear();
    _promptSuggestions = [];
    _contextUsage = null;
    _requiresAction = false;
    _pendingImageLoads.clear();
    _toolEventReconciler.clear();
    _clearAttachment();
    _restoreComposerAttachments();
    _clearRawState();
    // Look up which server owns this session and switch active server
    final session = _sessions
        .where(
          (s) =>
              s.id == sessionId &&
              (serverId == null || serverId.isEmpty || s.serverId == serverId),
        )
        .firstOrNull;
    if (session != null) {
      _activeSessionTitle = session.title;
      _activeSessionCwd = session.cwd;
      _activeSessionBackend = session.backend;
      _activeSessionServerId = session.serverId.isNotEmpty
          ? session.serverId
          : serverId ?? _activeServerId;
    } else {
      _activeSessionTitle = null;
      _activeSessionCwd = null;
      _activeSessionBackend = null; // legacy session without backend tag
      _activeSessionServerId = serverId ?? _activeServerId;
    }
    final targetServerId = session?.serverId.isNotEmpty == true
        ? session!.serverId
        : serverId;
    final resolvedServerId = targetServerId ?? _activeServerId ?? '';
    _loadDismissedTasks();
    final cachedSettings =
        _cachedSessionSettings['$resolvedServerId\u0001$sessionId'];
    if (cachedSettings != null) {
      _applySessionSettings(sessionId, cachedSettings);
    }
    final cachedSnapshot = resolvedServerId.isEmpty
        ? null
        : _transcriptCache.peek(resolvedServerId, sessionId);
    if (cachedSnapshot != null) {
      _handleSessionHistory(
        cachedSnapshot,
        serverId: resolvedServerId,
        fromCache: true,
      );
    }
    _ensurePendingHardStopCard(sessionId, serverId: resolvedServerId);
    final resumeMessage = <String, dynamic>{
      'type': 'resume_session',
      'sessionId': sessionId,
      if (session != null) 'cwd': session.cwd,
      if (session?.backend != null) 'backend': session!.backend,
      'historyRequestId': historyRequestId,
      'openTraceId': historyRequestId,
    };
    if (targetServerId != null && targetServerId.isNotEmpty) {
      _activeSessionServerId = targetServerId;
      if (_windowState == null) _connMgr.activeServerId = targetServerId;
    }
    if (resolvedServerId.isNotEmpty) {
      unawaited(
        _sendResumeWithCache(
          resolvedServerId,
          sessionId,
          historyRequestId,
          resumeMessage,
        ),
      );
      _connMgr.sendToServer(resolvedServerId, {'type': 'get_status_sync'});
    } else {
      if (_send(resumeMessage)) {
        _markInitialHistoryRequestDispatched(historyRequestId, sessionId);
      }
      _send({'type': 'get_status_sync'});
    }
    requestOtherHarnessModels();

    notifyListeners();
  }

  /// Ledger key for the open chat, matching the transcript cache's key.
  String? _activeTranscriptKey([String? serverId]) {
    final sessionId = _activeSessionId;
    final owner = serverId ?? _activeSessionServerId ?? _activeServerId;
    if (sessionId == null || owner == null || owner.isEmpty) return null;
    return '$owner\u0001$sessionId';
  }

  /// Redraw the open chat from the transcript cache when the cache holds
  /// durable entries the chat never applied. This happens when live events
  /// reach the cache but routing defers them, and when a server delta starts
  /// at a cache cursor that is ahead of the chat. Runs once the session is
  /// idle so it never replaces a streaming turn.
  void _verifyVisibleTranscript() {
    final sessionId = _activeSessionId;
    final serverId = _activeSessionServerId ?? _activeServerId;
    final key = _activeTranscriptKey();
    if (sessionId == null || serverId == null || key == null) return;
    if (_sessionLiveState.isRunning(serverId, sessionId) == true) return;
    final snapshot = _transcriptCache.peek(serverId, sessionId);
    final digest = _transcriptCache.historyDigest(snapshot);
    final entries = snapshot?['messages'];
    if (digest == null || entries is! List) return;
    if (!_visibleTranscript.needsRepair(key, entries, digest)) return;
    debugPrint(
      '[Transcript] Chat missed cached entries, redrawing session $sessionId',
    );
    final refreshing = _isRefreshingHistory;
    _handleSessionHistory(snapshot!, serverId: serverId, fromCache: true);
    _isRefreshingHistory = refreshing;
    notifyListeners();
  }

  void resumeSessionFromNotification(
    String sessionId, {
    String? serverId,
    String? targetEntryId,
    int? targetSessionSeq,
  }) {
    final previousServerId = _activeSessionServerId ?? _activeServerId;
    if (serverId != null && serverId.isNotEmpty) {
      _connMgr.activeServerId = serverId;
    }
    final entryId = targetEntryId?.trim() ?? '';
    if (entryId.isNotEmpty ||
        (targetSessionSeq != null && targetSessionSeq > 0)) {
      _notificationTranscriptFocus = NotificationTranscriptFocus(
        sessionId: sessionId,
        serverId: serverId,
        entryId: entryId.isEmpty ? null : entryId,
        sessionSeq: targetSessionSeq != null && targetSessionSeq > 0
            ? targetSessionSeq
            : null,
      );
    } else {
      _notificationTranscriptFocus = null;
    }
    final sameSession =
        _activeSessionId == sessionId &&
        (serverId == null || serverId.isEmpty || previousServerId == serverId);
    if (sameSession) {
      notifyListeners();
      return;
    }
    resumeSession(sessionId, serverId: serverId);
  }

  void clearNotificationTranscriptFocus(NotificationTranscriptFocus focus) {
    if (identical(_toolCardFocus, focus)) {
      _toolCardFocus = null;
    } else if (identical(_notificationTranscriptFocus, focus)) {
      _notificationTranscriptFocus = null;
    } else {
      return;
    }
    notifyListeners();
  }

  void loadMoreHistory() {
    if (_isLoadingMore || _historyOffset <= 0 || _activeSessionId == null) {
      return;
    }
    _isLoadingMore = true;
    final limit = 50;
    final newOffset = (_historyOffset - limit).clamp(0, _historyOffset);
    final sessionId = _activeSessionId!;
    final requestId = _newHistoryRequestId('older', sessionId);
    _olderHistoryRequestId = requestId;
    final message = <String, dynamic>{
      'type': 'load_more_history',
      'sessionId': sessionId,
      'offset': newOffset,
      'limit': _historyOffset - newOffset,
      'requestId': requestId,
    };
    final serverId = _activeSessionServerId ?? _activeServerId;
    if (serverId != null && serverId.isNotEmpty) {
      _connMgr.sendToServer(serverId, message);
    } else {
      _send(message);
    }
    notifyListeners();
  }

  String _newHistoryRequestId(String kind, String sessionId) {
    _historyRequestSequence++;
    return 'history_${kind}_${DateTime.now().microsecondsSinceEpoch}_${_historyRequestSequence}_$sessionId';
  }

  String _beginInitialHistoryRequest(String sessionId) {
    final previousRequestId = _initialHistoryRequestId;
    if (previousRequestId != null) {
      _historyOpenTraceStartedAt.remove(previousRequestId);
    }
    final requestId = _newHistoryRequestId('initial', sessionId);
    _historyOpenTraceStartedAt[requestId] = DateTime.now();
    _initialHistoryRequestId = requestId;
    _initialHistoryRequestDispatched = false;
    _initialHistoryAttempts = 0;
    _historyRefreshError = null;
    _olderHistoryRequestId = null;
    _initialHistoryTimeout?.cancel();
    _initialHistoryTimeout = null;
    return requestId;
  }

  void _markInitialHistoryRequestDispatched(
    String requestId,
    String sessionId,
  ) {
    if (_initialHistoryRequestId != requestId ||
        _activeSessionId != sessionId) {
      return;
    }
    _initialHistoryRequestDispatched = true;
    _initialHistoryAttempts++;
    _initialHistoryTimeout?.cancel();
    _initialHistoryTimeout = Timer(const Duration(seconds: 10), () {
      if (_initialHistoryRequestId != requestId ||
          _activeSessionId != sessionId) {
        return;
      }
      _initialHistoryRequestDispatched = false;
      if (_initialHistoryAttempts < 3) {
        _requestHistoryRefresh(requestId, sessionId);
        return;
      }
      // Keep correlation alive: a slow but valid response must still replace
      // the cache, even after the retry budget has been exhausted.
      _isLoadingHistory = false;
      _isRefreshingHistory = false;
      _historyRefreshError =
          'Latest messages could not be loaded. Your conversation is saved on the computer.';
      notifyListeners();
    });
  }

  void _requestHistoryRefresh(String requestId, String sessionId) {
    final serverId = _activeSessionServerId ?? _activeServerId;
    final snapshot = serverId == null
        ? null
        : _transcriptCache.peek(serverId, sessionId);
    final message = <String, dynamic>{
      'type': 'resume_session',
      'sessionId': sessionId,
      'historyRequestId': requestId,
      'openTraceId': requestId,
      ..._resumeCursorFields(snapshot),
    };
    // Reuse a validated cache cursor so retrying does not resend the whole
    // window. The server falls back to a bounded tail for incompatible caches.
    if (serverId != null) {
      _connMgr.sendToServer(serverId, message);
    } else {
      _send(message);
    }
    _markInitialHistoryRequestDispatched(requestId, sessionId);
  }

  void retryHistoryRefresh() {
    final sessionId = _activeSessionId;
    if (sessionId == null) return;
    final requestId = _beginInitialHistoryRequest(sessionId);
    _isLoadingHistory = _messages.isEmpty;
    _isRefreshingHistory = _messages.isNotEmpty;
    _requestHistoryRefresh(requestId, sessionId);
    notifyListeners();
  }

  /// Check if a path exists on the server. Returns true if it exists.
  Future<bool> checkCwd(String path, {String? serverId}) async {
    final completer = Completer<Map<String, dynamic>>();
    final requestId = 'cwd_${DateTime.now().microsecondsSinceEpoch}';
    _pendingCwdCheck = completer;
    _pendingCwdCheckRequestId = requestId;
    _pendingCwdCheckServerId = serverId;
    final msg = {'type': 'check_cwd', 'path': path, 'requestId': requestId};
    if (serverId != null) {
      _connMgr.sendToServer(serverId, msg);
    } else {
      _ws.send(msg);
    }
    final result = await completer.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        if (_pendingCwdCheck == completer) {
          _pendingCwdCheck = null;
          _pendingCwdCheckRequestId = null;
          _pendingCwdCheckServerId = null;
        }
        final timeout = <String, dynamic>{
          'type': 'cwd_check',
          'path': path,
          'exists': false,
          'isDirectory': false,
          'serverId': serverId,
          'error': 'Timed out waiting for computer',
        };
        _lastCwdCheck = timeout;
        return timeout;
      },
    );
    return result['exists'] == true && result['isDirectory'] != false;
  }

  /// Ask the server to create a directory. Returns true if successful.
  Future<bool> createCwd(String path, {String? serverId}) async {
    final completer = Completer<Map<String, dynamic>>();
    final requestId = 'cwd_${DateTime.now().microsecondsSinceEpoch}';
    _pendingCwdCheck = completer;
    _pendingCwdCheckRequestId = requestId;
    _pendingCwdCheckServerId = serverId;
    final msg = {'type': 'create_cwd', 'path': path, 'requestId': requestId};
    if (serverId != null) {
      _connMgr.sendToServer(serverId, msg);
    } else {
      _ws.send(msg);
    }
    final result = await completer.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        if (_pendingCwdCheck == completer) {
          _pendingCwdCheck = null;
          _pendingCwdCheckRequestId = null;
          _pendingCwdCheckServerId = null;
        }
        final timeout = <String, dynamic>{
          'type': 'cwd_check',
          'path': path,
          'exists': false,
          'isDirectory': false,
          'serverId': serverId,
          'error': 'Timed out waiting for computer',
        };
        _lastCwdCheck = timeout;
        return timeout;
      },
    );
    return result['exists'] == true && result['isDirectory'] != false;
  }

  /// List subdirectories of a path on a specific server.
  /// Returns {path: resolvedPath, directories: [name, ...], error?: string}.
  Future<Map<String, dynamic>> listDirectory(
    String dirPath, {
    String? serverId,
  }) async {
    final requestId =
        'dir_${DateTime.now().microsecondsSinceEpoch}_${++_directoryRequestSeq}';
    final completer = Completer<Map<String, dynamic>>();
    _directoryCompleters[requestId] = completer;
    final msg = {
      'type': 'list_directory',
      'path': dirPath,
      'requestId': requestId,
    };
    if (serverId != null) {
      _connMgr.sendToServer(serverId, msg);
    } else {
      _ws.send(msg);
    }
    try {
      return await completer.future.timeout(
        const Duration(seconds: 8),
        onTimeout: () => {
          'path': dirPath,
          'directories': <String>[],
          'error': 'Timeout',
        },
      );
    } finally {
      _directoryCompleters.remove(requestId);
    }
  }

  Future<FileManagerListing> listFileManagerDirectory(
    String dirPath, {
    String? serverId,
    bool includeHidden = false,
    int? offset,
    int? limit,
    String? anchorPath,
  }) {
    final requestId = DateTime.now().microsecondsSinceEpoch.toString();
    final completer = Completer<FileManagerListing>();
    _fileManagerListCompleters[requestId] = completer;
    final msg = {
      'type': 'file_manager_list',
      'requestId': requestId,
      'path': dirPath,
      'includeHidden': includeHidden,
      'offset': ?offset,
      'limit': ?limit,
      if (anchorPath != null && anchorPath.isNotEmpty) 'anchorPath': anchorPath,
    };
    if (serverId != null) {
      _connMgr.sendToServer(serverId, msg);
    } else {
      _ws.send(msg);
    }
    return completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _fileManagerListCompleters.remove(requestId);
        throw TimeoutException('Timed out listing files');
      },
    );
  }

  Future<FileManagerEntry> statFileManagerPath({
    required String path,
    String? serverId,
  }) {
    final requestId = DateTime.now().microsecondsSinceEpoch.toString();
    final completer = Completer<FileManagerEntry>();
    _fileManagerStatCompleters[requestId] = completer;
    final msg = {
      'type': 'file_manager_stat',
      'requestId': requestId,
      'path': path,
    };
    if (serverId != null) {
      _connMgr.sendToServer(serverId, msg);
    } else {
      _ws.send(msg);
    }
    return completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _fileManagerStatCompleters.remove(requestId);
        throw TimeoutException('Timed out inspecting file');
      },
    );
  }

  Future<Map<String, dynamic>> setFileManagerProtected({
    required String path,
    required bool protected,
    String? serverId,
    String? label,
    String pattern = 'exact',
  }) {
    final requestId = DateTime.now().microsecondsSinceEpoch.toString();
    final completer = Completer<Map<String, dynamic>>();
    _fileManagerProtectedCompleters[requestId] = completer;
    final msg = {
      'type': 'file_manager_set_protected',
      'requestId': requestId,
      'path': path,
      'protected': protected,
      'pattern': pattern,
      if (label != null && label.trim().isNotEmpty) 'label': label.trim(),
    };
    if (serverId != null) {
      _connMgr.sendToServer(serverId, msg);
    } else {
      _ws.send(msg);
    }
    return completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _fileManagerProtectedCompleters.remove(requestId);
        throw TimeoutException('Timed out updating protection');
      },
    );
  }

  Future<void> downloadFileManagerFile({
    required String path,
    required String fileName,
    String? serverId,
    bool showInChat = false,
  }) async {
    final owner = resolveDownloadServerId(serverId, _activeServerId);
    final fileId = _stableFileTransferId('$owner:$path');
    _serverFiles[fileId] = path;
    _serverFileNames[fileId] = fileName;
    if (owner != null) _downloadServerIds[fileId] = owner;
    if (showInChat && _activeSessionId != null) {
      _downloadSessionIds[fileId] = _activeSessionId!;
    }
    _filePathToId[_filePathKey(path, owner)] = fileId;
    if (showInChat) {
      final hasVisibleCard = _messages.any(
        (m) =>
            m.type == MessageType.toolCall &&
            m.toolName == 'SendFile' &&
            m.toolInput?['file_path'] == path,
      );
      if (!hasVisibleCard) {
        _messages.add(
          ChatMessage.toolCall(
            tool: 'SendFile',
            input: {'file_path': path},
            toolUseId: 'file_$fileId',
          ),
        );
      }
    }
    notifyListeners();

    requestFile(fileId);
  }

  String _previewDownloadId(String path, String? owner) =>
      '$_previewDownloadPrefix${_stableFileTransferId('$owner:$path')}';

  /// Records where preview [id] comes from, which names its file on disk.
  void _registerPreviewDownload(
    String id,
    String path,
    String fileName,
    String? serverId,
  ) {
    final owner = resolveDownloadServerId(serverId, _activeServerId);
    _serverFiles[id] = path;
    _serverFileNames[id] = fileName;
    if (owner != null) _downloadServerIds[id] = owner;
  }

  Future<String?> fetchFileManagerFileBase64({
    required String path,
    required String fileName,
    String? serverId,
    Duration timeout = const Duration(minutes: 3),
  }) async {
    final id = _previewDownloadId(
      path,
      resolveDownloadServerId(serverId, _activeServerId),
    );
    final existing = _fileBytesCompleters[id];
    if (existing != null) return existing.future;
    final completer = Completer<String?>();
    _fileBytesCompleters[id] = completer;
    _registerPreviewDownload(id, path, fileName, serverId);
    requestFile(id);
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        unawaited(_cleanupActiveDownload(id));
        _fileBytesCompleters.remove(id);
        throw TimeoutException(
          'Download paused. Saved progress will be resumed on retry.',
        );
      },
    );
  }

  Future<Map<String, dynamic>> readFileManagerText({
    required String path,
    String? serverId,
    int maxBytes = 512 * 1024,
  }) {
    final requestId = DateTime.now().microsecondsSinceEpoch.toString();
    final completer = Completer<Map<String, dynamic>>();
    _fileManagerTextCompleters[requestId] = completer;
    final msg = {
      'type': 'file_manager_read_text',
      'requestId': requestId,
      'path': path,
      'maxBytes': maxBytes,
    };
    if (serverId != null) {
      _connMgr.sendToServer(serverId, msg);
    } else {
      _ws.send(msg);
    }
    return completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _fileManagerTextCompleters.remove(requestId);
        throw TimeoutException('Timed out reading file text');
      },
    );
  }

  Future<void> writeFileManagerText({
    required String path,
    required String content,
    String? serverId,
  }) async {
    await _sendFileManagerOperation({
      'type': 'file_manager_write_text',
      'path': path,
      'content': content,
    }, serverId: serverId);
  }

  Future<Map<String, dynamic>> _sendFileManagerOperation(
    Map<String, dynamic> msg, {
    String? serverId,
    Duration timeout = const Duration(seconds: 10),
  }) {
    final requestId = DateTime.now().microsecondsSinceEpoch.toString();
    final completer = Completer<Map<String, dynamic>>();
    _fileManagerOperationCompleters[requestId] = completer;
    final withId = {'requestId': requestId, ...msg};
    if (serverId != null) {
      _connMgr.sendToServer(serverId, withId);
    } else {
      _ws.send(withId);
    }
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _fileManagerOperationCompleters.remove(requestId);
        throw TimeoutException('Timed out waiting for file operation');
      },
    );
  }

  Future<void> createFileManagerFolder({
    required String path,
    String? serverId,
  }) async {
    await _sendFileManagerOperation({
      'type': 'file_manager_mkdir',
      'path': path,
    }, serverId: serverId);
  }

  Future<void> renameFileManagerEntry({
    required String fromPath,
    required String toName,
    String? serverId,
  }) async {
    await _sendFileManagerOperation({
      'type': 'file_manager_rename',
      'fromPath': fromPath,
      'toName': toName,
    }, serverId: serverId);
  }

  Future<void> deleteFileManagerEntry({
    required String path,
    required bool recursive,
    String? serverId,
  }) async {
    await _sendFileManagerOperation({
      'type': 'file_manager_delete',
      'path': path,
      'recursive': recursive,
    }, serverId: serverId);
  }

  Future<Map<String, dynamic>> _requestSessionTransfer(
    String serverId,
    Map<String, dynamic> message, {
    Duration timeout = const Duration(minutes: 5),
  }) {
    final requestId =
        'transfer_${DateTime.now().microsecondsSinceEpoch}_${_sessionTransferCompleters.length}';
    final completer = Completer<Map<String, dynamic>>();
    _sessionTransferCompleters[requestId] = completer;
    _connMgr.sendToServer(serverId, {'requestId': requestId, ...message});
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _sessionTransferCompleters.remove(requestId);
        throw TimeoutException('Timed out waiting for session transfer');
      },
    );
  }

  Future<TransferHistory> sessionTeleportHistory() => loadTransferHistory(
    servers: _serverConfigs,
    isConnected: (id) => _connMgr.statusOf(id) == ConnectionStatus.connected,
    isSupported: (id) => (_serverSessionTransferVersions[id] ?? 0) >= 2,
    request: (id, message) => _requestSessionTransfer(
      id,
      message,
      timeout: const Duration(seconds: 15),
    ),
  );

  /// Uncompressed transcript sizes of [source], with every tool output and
  /// with large outputs cut to their stored preview. Teleport asks before
  /// truncating, so a clone stays lossless unless the user chooses otherwise.
  Future<({int fullBytes, int truncatedBytes})> estimateSessionTransfer(
    Session source,
  ) async {
    if ((_serverSessionTransferVersions[source.serverId] ?? 0) < 3) {
      throw StateError('Update SocketAgent on both computers to use teleport.');
    }
    final reply = await _requestSessionTransfer(source.serverId, {
      'type': 'session_transfer_estimate',
      'sessionId': source.id,
    }, timeout: const Duration(seconds: 60));
    if (reply['ok'] != true) {
      throw StateError(
        reply['error']?.toString() ?? 'Could not measure this session',
      );
    }
    return (
      fullBytes: (reply['fullBytes'] as num?)?.toInt() ?? 0,
      truncatedBytes: (reply['truncatedBytes'] as num?)?.toInt() ?? 0,
    );
  }

  /// The transfer secret both start messages of [jobId] carry, or null when
  /// either computer is too old for one and the job runs as it always has
  /// (wire spec 10.3). A job keeps the secret it started with, so a start
  /// sent again after a lost answer or an app restart matches the first.
  Future<String?> _transferSecret(
    String jobId,
    String sourceId,
    String destinationId,
  ) async {
    if ((_serverSessionTransferVersions[sourceId] ?? 0) < 4 ||
        (_serverSessionTransferVersions[destinationId] ?? 0) < 4) {
      return null;
    }
    final kept = await _secureStorage.getTransferSecret(jobId);
    if (kept != null && decodeKey32(kept) != null) return kept;
    final secret = newSharedSecret();
    await _secureStorage.setTransferSecret(jobId, secret);
    return secret;
  }

  Future<SessionTransferResult?> transferSession({
    required Session source,
    required String destinationServerId,
    required String destinationCwd,
    required String destinationBackend,
    required bool move,
    bool truncateTranscript = false,
    void Function(SessionTransferStage stage)? onStage,
    void Function(int done, int total)? onProgress,
    bool Function()? keepWatching,
    String? resumeJobId,
  }) async {
    for (final id in {source.serverId, destinationServerId}) {
      if ((_serverSessionTransferVersions[id] ?? 0) < 3) {
        throw StateError(
          'Update SocketAgent on both computers to use teleport.',
        );
      }
      if (_connMgr.statusOf(id) != ConnectionStatus.connected) {
        throw StateError(
          'Connect to both computers to start or resume teleport.',
        );
      }
    }
    final cwd = destinationCwd.trim();
    if (cwd.isEmpty) throw StateError('Choose a destination folder');
    final sourceConfig = _serverConfigs.firstWhere(
      (c) => c.id == source.serverId,
    );
    final destinationConfig = _serverConfigs.firstWhere(
      (c) => c.id == destinationServerId,
    );
    final local = source.serverId == destinationServerId;
    final targetBackend = destinationBackend == 'codex' ? 'codex' : 'claude';
    final options = <String, dynamic>{
      'sessionId': source.id,
      'targetCwd': cwd,
      'targetBackend': targetBackend,
      'mode': move ? 'move' : 'clone',
      'nativeMode':
          move &&
              !local &&
              (source.backend ?? 'claude') == 'claude' &&
              targetBackend == 'claude'
          ? 'exact'
          : 'handoff',
      // Absent means full, which keeps jobs started by older builds resumable.
      if (truncateTranscript) 'transcript': 'truncated',
    };
    // Keep the ID before the first request. Lost acknowledgements and app restarts
    // must retry the same operation, including a destination accepted on its own.
    final prefs = await SharedPreferences.getInstance();
    final identity = hashes.sha256
        .convert(
          utf8.encode(
            jsonEncode([source.serverId, destinationServerId, options]),
          ),
        )
        .toString();
    final preferenceKey = 'teleport_$identity';
    final jobId =
        resumeJobId ?? prefs.getString(preferenceKey) ?? newTeleportId();
    await prefs.setString(preferenceKey, jobId);
    final transfer = SessionTeleport(
      request: (server, message) => _requestSessionTransfer(
        server,
        message,
        timeout: const Duration(seconds: 15),
      ),
    );
    onStage?.call(SessionTransferStage.exporting);
    final existing = await transfer.status(source.serverId, jobId);
    Map<String, dynamic>? completed;
    if (existing?['phase'] == 'completed') {
      completed = existing;
    } else {
      if (source.running) {
        throw StateError('Wait for the session to finish before transferring.');
      }
      if (local) {
        await transfer.start(source.serverId, {
          ...options,
          'jobId': jobId,
          'role': 'local',
        });
      } else {
        if (!sourceConfig.isRelayPaired || !destinationConfig.isRelayPaired) {
          throw StateError(
            'Both computers need relay pairing before they can teleport sessions.',
          );
        }
        final relayUrl = sourceConfig.relayUrl;
        if (Uri.parse(relayUrl).host !=
                Uri.parse(destinationConfig.relayUrl).host ||
            Uri.parse(relayUrl).port !=
                Uri.parse(destinationConfig.relayUrl).port) {
          throw StateError(
            'Both computers must use the same relay to teleport sessions.',
          );
        }
        final httpUrl = _relayHttpUrlFromWs(relayUrl);
        if (httpUrl == null) throw StateError('Invalid relay address');
        final response = await http
            .post(
              Uri.parse('$httpUrl/api/session-transfer'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'jobId': jobId,
                'subscriberToken': _subscriberToken,
                'sourcePairingToken': sourceConfig.pairingToken,
                'destinationPairingToken': destinationConfig.pairingToken,
              }),
            )
            .timeout(const Duration(seconds: 20));
        if (response.statusCode == 404) {
          throw StateError(
            'The relay needs an update before it can teleport sessions.',
          );
        }
        final grant = jsonDecode(response.body) as Map<String, dynamic>;
        if (response.statusCode != 200) {
          throw StateError(
            grant['error']?.toString() ?? 'Could not authorize teleport.',
          );
        }
        final transferSecret = await _transferSecret(
          jobId,
          source.serverId,
          destinationServerId,
        );
        await transfer.start(destinationServerId, {
          ...options,
          'jobId': jobId,
          'role': 'destination',
          'relayUrl': relayUrl,
          'ticket': grant['destinationTicket'],
          'peerPublicKey': sourceConfig.serverPubkey,
          'transferSecret': ?transferSecret,
        });
        await transfer.start(source.serverId, {
          ...options,
          'jobId': jobId,
          'role': 'source',
          'relayUrl': relayUrl,
          'ticket': grant['sourceTicket'],
          'peerPublicKey': destinationConfig.serverPubkey,
          'transferSecret': ?transferSecret,
        });
      }
      completed = await transfer.watch(
        serverId: source.serverId,
        peerServerId: local ? null : destinationServerId,
        jobId: jobId,
        keepWatching: keepWatching,
        onProgress: (job) {
          onStage?.call(switch (job['phase']) {
            'preparing' => SessionTransferStage.exporting,
            'transferring' => SessionTransferStage.transferring,
            'importing' => SessionTransferStage.importing,
            'finalizing' => SessionTransferStage.finalizing,
            _ => SessionTransferStage.waiting,
          });
          final progress = teleportProgress(job);
          onProgress?.call(progress.done, progress.total);
        },
      );
    }
    if (completed == null) return null;
    final result = Map<String, dynamic>.from(completed['result'] as Map);
    final rawSession = Map<String, dynamic>.from(result['session'] as Map);
    rawSession['serverId'] = destinationServerId;
    rawSession['serverName'] = destinationConfig.name;
    rawSession['serverColor'] = destinationConfig.colorValue;
    final destination = Session.fromJson(rawSession);
    final list = _perServerSessions.putIfAbsent(destinationServerId, () => []);
    list.removeWhere((s) => s.id == destination.id);
    list.add(destination);
    _sessions.removeWhere(
      (s) => s.id == destination.id && s.serverId == destinationServerId,
    );
    _sessions.add(destination);
    _saveSessionCacheSoon();
    notifyListeners();
    await prefs.remove(preferenceKey);
    await _secureStorage.deleteTransferSecret(jobId);
    return SessionTransferResult(
      session: destination,
      exactNativeResume: result['exactNativeResume'] == true,
      warning: completed['warning'] as String?,
    );
  }

  Future<String> uploadFileManagerFile({
    required String localPath,
    required String name,
    required String targetDir,
    String? serverId,
    String conflictPolicy = 'rename',
  }) async {
    final file = File(localPath);
    final fileSize = await file.length();
    final ws = serverId == null ? _ws : _connMgr.getConnection(serverId) ?? _ws;
    final binary = ws.serverSupportsBinary;
    final chunkSize = binary ? 1 * 1024 * 1024 : 512 * 1024;
    final totalChunks = (fileSize / chunkSize)
        .ceil()
        .clamp(1, double.infinity)
        .toInt();
    final uploadId = DateTime.now().microsecondsSinceEpoch.toString();
    _pendingUploadId = uploadId;
    final uploadCompleter = Completer<String>();
    _uploadCompleter = uploadCompleter;

    final start = await _sendFileManagerOperation({
      'type': 'file_manager_upload_start',
      'uploadId': uploadId,
      'targetDir': targetDir,
      'fileName': name,
      'fileSize': fileSize,
      'totalChunks': totalChunks,
      'chunkSize': chunkSize,
      'conflictPolicy': conflictPolicy,
    }, serverId: serverId);

    final ackGate = UploadAckGate(enabled: ws.serverSupportsUploadAcks);
    _uploadAckGates[uploadId] = ackGate;
    final input = await file.open();
    try {
      for (var i = 0; i < totalChunks; i++) {
        final chunk = await input.read(chunkSize);
        final sent = binary
            ? ws.sendUploadChunkBinary(
                uploadId: uploadId,
                chunkIndex: i,
                bytes: chunk,
              )
            : serverId != null
            ? _connMgr.sendToServer(serverId, {
                'type': 'upload_chunk',
                'uploadId': uploadId,
                'chunkIndex': i,
                'data': base64Encode(chunk),
              })
            : _ws.send({
                'type': 'upload_chunk',
                'uploadId': uploadId,
                'chunkIndex': i,
                'data': base64Encode(chunk),
              });
        if (!sent) {
          throw StateError('File upload lane disconnected at chunk $i');
        }
        await ackGate.waitForWindow(i + 1);
      }
    } catch (_) {
      _uploadAckGates.remove(uploadId)?.dispose();
      rethrow;
    } finally {
      await input.close();
    }

    final serverPath = await uploadCompleter.future.timeout(
      const Duration(minutes: 5),
      onTimeout: () {
        throw TimeoutException('Timed out waiting for upload completion');
      },
    );
    _pendingUploadId = null;
    _uploadCompleter = null;
    return serverPath.isNotEmpty
        ? serverPath
        : (start['path'] as String? ?? '');
  }

  /// Request SDK sessions for a given CWD from the server.
  Future<SdkSessionPage> requestSdkSessions(
    String cwd, {
    String? serverId,
    int limit = 30,
    bool recursive = false,
    bool all = false,
    String query = '',
  }) async {
    final seq = ++_sdkSessionsRequestSeq;
    final requestId = 'sdk_${DateTime.now().microsecondsSinceEpoch}_$seq';
    final completer = Completer<SdkSessionPage>();
    _sdkSessionCompleters[requestId] = completer;
    _sdkSessionRequestServers[requestId] = serverId;
    _sdkSessionRequestCwds[requestId] = cwd;
    _sdkSessionRequestLimits[requestId] = limit;
    final msg = {
      'type': 'list_sdk_sessions',
      'cwd': cwd,
      'requestId': requestId,
      'limit': limit,
      if (recursive) 'recursive': true,
      if (all) 'all': true,
      if (query.trim().isNotEmpty) 'query': query.trim(),
    };
    if (serverId != null) {
      _connMgr.sendToServer(serverId, msg);
    } else {
      _ws.send(msg);
    }
    try {
      return await completer.future.timeout(
        all || recursive
            ? const Duration(seconds: 30)
            : const Duration(seconds: 8),
        onTimeout: () => const SdkSessionPage(
          sessions: [],
          total: 0,
          hasMore: false,
          timedOut: true,
        ),
      );
    } finally {
      _sdkSessionCompleters.remove(requestId);
      _sdkSessionRequestServers.remove(requestId);
      _sdkSessionRequestCwds.remove(requestId);
      _sdkSessionRequestLimits.remove(requestId);
    }
  }

  /// Check server version and available updates.
  Future<Map<String, dynamic>> requestVersionCheck({String? serverId}) async {
    final completer = Completer<Map<String, dynamic>>();
    _pendingVersionCheck = completer;
    _pendingVersionCheckServerId = serverId;
    final msg = {'type': 'version_check'};
    if (serverId != null) {
      _connMgr.sendToServer(serverId, msg);
    } else {
      _ws.send(msg);
    }
    final result = await completer.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => <String, dynamic>{
        'error': 'Timed out checking for updates',
      },
    );
    if (identical(_pendingVersionCheck, completer)) {
      _pendingVersionCheck = null;
      _pendingVersionCheckServerId = null;
    }
    return _attachServerRuntimeInfo(result, serverId);
  }

  /// Force server to pull updates, compile, and restart.
  Future<Map<String, dynamic>> requestForceUpdate({String? serverId}) async {
    _pendingForceUpdate = Completer<Map<String, dynamic>>();
    final msg = {'type': 'force_update', 'forceRestart': true};
    if (serverId != null) {
      _connMgr.sendToServer(serverId, msg);
    } else {
      _ws.send(msg);
    }
    return _pendingForceUpdate!.future.timeout(
      const Duration(seconds: 120),
      onTimeout: () => <String, dynamic>{
        'success': false,
        'error': 'Timed out waiting for update',
      },
    );
  }

  /// Resume an SDK-only session (not yet in SocketAgent store).
  void resumeSdkSession(
    String sessionId,
    String cwd, {
    String? serverId,
    String? backend,
  }) {
    _messages = [];
    _pendingInjectedMessageCount = 0;
    _pendingLocalUserMessageIds.clear();
    _pendingCacheUserPromptContent.clear();
    _todos = [];
    _dismissedTodoKeys.clear();
    _taskListDismissed = false;
    _lastUsage = null;
    _activeSessionId = sessionId;
    _activeSessionServerId = serverId ?? _activeServerId;
    _effort = 'high';
    _thinking = {'type': 'adaptive'};
    _codexFastMode = false;
    _claudeAutoCompactEnabled = true;
    _claudeAutoCompactWindowOverride = null;
    _codexCollaborationMode = 'default';
    _isLoadingHistory = true;
    _isProcessing = false;
    _stopPromptRuntime();
    _isCompacting = false;
    _clearLiveMessageStreams();
    _promptSuggestions = [];
    _contextUsage = null;
    _requiresAction = false;
    final historyRequestId = _beginInitialHistoryRequest(sessionId);
    // Track the backend immediately so chat-header [CODEX] flag is right
    // before session_created comes back; falls through to whatever the
    // server confirms on the SessionInfo write-through.
    _activeSessionBackend = backend;
    _loadDismissedTasks();
    final msg = {
      'type': 'resume_session',
      'sessionId': sessionId,
      'cwd': cwd,
      'backend': ?backend,
      'historyRequestId': historyRequestId,
    };
    if (serverId != null) {
      _connMgr.activeServerId = serverId;
      _activeSessionServerId = serverId;
      _connMgr.sendToServer(serverId, msg);
    } else {
      _send(msg);
    }
    notifyListeners();
  }

  void requestSessionList() {
    _connMgr.sendToAll({'type': 'list_sessions'});
    _connMgr.sendToAll({'type': 'get_recent_cwds'});
    _connMgr.sendToAll({'type': 'get_server_settings'});
  }

  void requestScheduledTasks() {
    for (final config in _serverConfigs) {
      _requestScheduledTasksFromServer(config.id, force: true);
    }
  }

  void _requestScheduledTasksFromServer(String serverId, {bool force = false}) {
    if (_connMgr.statusOf(serverId) != ConnectionStatus.connected) return;
    if (!force && _scheduledTaskRefreshRetries.containsKey(serverId)) return;

    _connMgr.sendToServer(serverId, {'type': 'list_scheduled_tasks'});
    _scheduledTaskRefreshRetries.remove(serverId)?.cancel();
    _scheduledTaskRefreshRetries[serverId] = Timer(
      const Duration(seconds: 2),
      () {
        _scheduledTaskRefreshRetries.remove(serverId);
        if (_connMgr.statusOf(serverId) == ConnectionStatus.connected) {
          _connMgr.sendToServer(serverId, {'type': 'list_scheduled_tasks'});
        }
      },
    );
  }

  String? _serverIdForScheduledTask(String taskId) {
    final task = _scheduledTasks.where((t) => t['id'] == taskId).firstOrNull;
    final serverId = task?['_serverId'] as String?;
    return serverId != null && serverId.isNotEmpty ? serverId : null;
  }

  /// Sends a scheduled-task message to [serverId], or the active computer
  /// when null, and reports whether a live connection took it. An offline
  /// computer drops the message, so callers must not report success on
  /// false. Remembers the time so a following `error` can be attributed.
  bool _sendScheduledTaskMessage(String? serverId, Map<String, dynamic> msg) {
    final target = serverId ?? _activeServerId;
    if (target != null) _lastScheduledTaskWriteAt[target] = DateTime.now();
    return serverId != null ? _connMgr.sendToServer(serverId, msg) : _send(msg);
  }

  static const _scheduledTaskErrorWindow = Duration(seconds: 10);
  static const _knownScheduledTaskErrors = [
    'The linked session no longer exists on this computer',
    'Scheduled task not found',
    'Scheduled task is already running',
    'Restore the scheduled task before executing it',
    'Only finished, failed, or cancelled one-off tasks can be archived',
  ];

  void _forwardScheduledTaskError(String message, String? serverId) {
    final lastWrite = _lastScheduledTaskWriteAt[serverId ?? ''];
    final recentWrite =
        lastWrite != null &&
        DateTime.now().difference(lastWrite) < _scheduledTaskErrorWindow;
    final known = _knownScheduledTaskErrors.any(message.contains);
    if (!recentWrite && !known) return;
    _scheduledTaskErrors.add((serverId: serverId, message: message));
  }

  /// Model lists per computer and harness, from `get_model_catalog`. A key is
  /// absent until the computer answers, and the list is empty when it has no
  /// cached catalog for that harness.
  final Map<String, List<ModelChoice>> _modelCatalogs = {};

  List<ModelChoice>? modelCatalog(String serverId, String backend) =>
      _modelCatalogs['$serverId|$backend'];

  /// The models of each other harness on the open chat's computer, for
  /// moving the chat to one. Empty when no chat is open or the computer
  /// cannot move a chat between harnesses. A harness maps to an empty list
  /// until its models arrive; [requestOtherHarnessModels] asks for them.
  Map<String, List<ModelChoice>> get otherHarnessModels {
    final serverId = activeSessionServerId;
    if (_activeSessionId == null ||
        serverId == null ||
        !_serversWithBackendSwitch.contains(serverId)) {
      return const {};
    }
    final current = _activeSessionBackend ?? 'claude';
    return {
      for (final backend in backendsForServer(serverId))
        if (backend != current)
          backend: _modelCatalogs['$serverId|$backend'] ?? const [],
    };
  }

  void requestOtherHarnessModels() {
    final serverId = activeSessionServerId;
    if (serverId == null) return;
    for (final backend in otherHarnessModels.keys) {
      requestModelCatalog(serverId, backend);
    }
  }

  /// Moves the open chat to [backend] on [model], or on that harness's
  /// default model when [model] is null. The computer refuses while the chat
  /// is working. Its reply reopens the chat or adds an error row.
  void switchBackend(String backend, {String? model}) {
    final sessionId = _activeSessionId;
    if (sessionId == null) return;
    _send({
      'type': 'switch_backend',
      'sessionId': sessionId,
      'backend': backend,
      'model': ?model,
    });
  }

  /// Asks [serverId] for [backend]'s models without opening a session.
  void requestModelCatalog(String serverId, String backend) {
    _connMgr.sendToServer(serverId, {
      'type': 'get_model_catalog',
      'backend': backend,
    });
  }

  /// Creates a task on [serverId]. Null [effort] and [permissionMode] leave
  /// the fields unset so the run uses the harness default. Returns whether a
  /// live connection took the message. With [requestId] the computer answers
  /// with `scheduled_task_save_result` (see [scheduledTaskSaveResults]).
  bool scheduleTask({
    String? name,
    String? linkedSessionId,
    required String prompt,
    required String cwd,
    required String scheduledTime,
    String? backend,
    String? model,
    String? effort,
    String? permissionMode,
    String? recurrenceType,
    int? customIntervalMs,
    List<int>? daysOfWeek,
    bool reuseSession = false,
    String notificationMode = 'completion',
    String? serverId,
    String? requestId,
  }) {
    final msg = <String, dynamic>{
      'type': 'schedule_task',
      'requestId': ?requestId,
      'linkedSessionId': ?linkedSessionId,
      if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      'prompt': prompt,
      'cwd': cwd,
      'backend': backend ?? preferredBackendForServer(serverId),
      if (model != null && model.isNotEmpty) 'model': model,
      if (effort != null && effort.isNotEmpty) 'effort': effort,
      if (permissionMode != null && permissionMode.isNotEmpty)
        'permissionMode': permissionMode,
      'scheduledTime': scheduledTime,
      'reuseSession': reuseSession,
      'notificationMode': notificationMode,
    };
    if (recurrenceType != null && recurrenceType != 'once') {
      msg['recurrence'] = <String, dynamic>{
        'type': recurrenceType,
        if (recurrenceType == 'custom' && customIntervalMs != null)
          'intervalMs': customIntervalMs,
        if (recurrenceType == 'weekly' && daysOfWeek != null)
          'daysOfWeek': daysOfWeek,
      };
    }
    return _sendScheduledTaskMessage(serverId, msg);
  }

  /// Sends the given fields; null means unchanged, `recurrenceType` 'once'
  /// clears the recurrence and an empty [model], [effort] or [permissionMode]
  /// goes back to the harness default. The local copy is updated at once.
  /// Returns whether a live connection took it. With [requestId] the computer
  /// answers with `scheduled_task_save_result`.
  bool updateScheduledTask({
    required String taskId,
    String? name,
    String? prompt,
    String? cwd,
    String? backend,
    String? model,
    String? effort,
    String? permissionMode,
    String? scheduledTime,
    String? recurrenceType,
    int? customIntervalMs,
    List<int>? daysOfWeek,
    bool? reuseSession,
    String? notificationMode,
    String? requestId,
  }) {
    final msg = <String, dynamic>{
      'type': 'update_scheduled_task',
      'taskId': taskId,
      'requestId': ?requestId,
    };
    if (name != null) msg['name'] = name.trim();
    if (prompt != null) msg['prompt'] = prompt;
    if (cwd != null) msg['cwd'] = cwd;
    if (backend != null) msg['backend'] = backend;
    if (model != null) msg['model'] = model;
    if (effort != null) msg['effort'] = effort.isEmpty ? null : effort;
    if (permissionMode != null) {
      msg['permissionMode'] = permissionMode.isEmpty ? null : permissionMode;
    }
    if (scheduledTime != null) msg['scheduledTime'] = scheduledTime;
    if (reuseSession != null) msg['reuseSession'] = reuseSession;
    if (notificationMode != null) msg['notificationMode'] = notificationMode;
    if (recurrenceType != null) {
      if (recurrenceType == 'once') {
        msg['recurrence'] = null;
      } else {
        msg['recurrence'] = <String, dynamic>{
          'type': recurrenceType,
          if (recurrenceType == 'custom' && customIntervalMs != null)
            'intervalMs': customIntervalMs,
          if (recurrenceType == 'weekly' && daysOfWeek != null)
            'daysOfWeek': daysOfWeek,
        };
      }
    }
    final serverId = _serverIdForScheduledTask(taskId);
    final taskIndex = _scheduledTasks.indexWhere(
      (task) => task['id'] == taskId,
    );
    if (taskIndex >= 0) {
      final updated = applyScheduledTaskUpdate(_scheduledTasks[taskIndex], msg);
      _scheduledTasks[taskIndex] = updated;

      if (serverId != null) {
        final serverTasks = _perServerScheduledTasks[serverId];
        final serverTaskIndex =
            serverTasks?.indexWhere((task) => task['id'] == taskId) ?? -1;
        if (serverTasks != null && serverTaskIndex >= 0) {
          serverTasks[serverTaskIndex] = updated;
        }
      }
      _saveScheduledTaskCacheSoon();
      notifyListeners();
    }

    return _sendScheduledTaskMessage(serverId, msg);
  }

  bool cancelScheduledTask(String taskId) {
    return _sendScheduledTaskMessage(_serverIdForScheduledTask(taskId), {
      'type': 'cancel_scheduled_task',
      'taskId': taskId,
    });
  }

  bool executeScheduledTask(String taskId) {
    return _sendScheduledTaskMessage(_serverIdForScheduledTask(taskId), {
      'type': 'execute_scheduled_task',
      'taskId': taskId,
    });
  }

  bool markScheduledTaskRead(
    String taskId, {
    bool read = true,
    String? serverId,
  }) {
    serverId ??= _serverIdForScheduledTask(taskId);
    final marker = DateTime.now().toUtc().toIso8601String();

    void updateTask(Map<String, dynamic> task) {
      if (read) {
        task['lastReadAt'] = marker;
      } else {
        task.remove('lastReadAt');
      }
    }

    for (final task in _scheduledTasks.where((task) => task['id'] == taskId)) {
      updateTask(task);
    }
    if (serverId != null) {
      for (final task in _perServerScheduledTasks[serverId] ?? const []) {
        if (task['id'] == taskId) updateTask(task);
      }
    }
    _saveScheduledTaskCacheSoon();
    notifyListeners();

    return _sendScheduledTaskMessage(serverId, {
      'type': 'mark_scheduled_task_read',
      'taskId': taskId,
      'read': read,
    });
  }

  void markScheduledTaskReadForSession(String sessionId, {String? serverId}) {
    for (final task in _scheduledTasks) {
      final taskServerId = task['_serverId']?.toString();
      if (serverId != null &&
          serverId.isNotEmpty &&
          taskServerId != null &&
          taskServerId.isNotEmpty &&
          taskServerId != serverId) {
        continue;
      }
      final isLatest = task['sessionId']?.toString() == sessionId;
      final containsRun = (task['runs'] as List? ?? const []).any(
        (run) => run is Map && run['sessionId']?.toString() == sessionId,
      );
      if (isLatest || containsRun) {
        markScheduledTaskRead(
          task['id'].toString(),
          serverId: taskServerId ?? serverId,
        );
        return;
      }
    }
  }

  bool archiveScheduledTask(String taskId) {
    return _setScheduledTaskArchived(taskId, true);
  }

  bool restoreScheduledTask(String taskId) {
    return _setScheduledTaskArchived(taskId, false);
  }

  bool _setScheduledTaskArchived(String taskId, bool archived) {
    final serverId = _serverIdForScheduledTask(taskId);
    final marker = DateTime.now().toUtc().toIso8601String();

    void updateTask(Map<String, dynamic> task) {
      if (archived) {
        task['archivedAt'] = marker;
        task['lastReadAt'] = marker;
      } else {
        task.remove('archivedAt');
      }
    }

    for (final task in _scheduledTasks.where((task) => task['id'] == taskId)) {
      updateTask(task);
    }
    if (serverId != null) {
      for (final task in _perServerScheduledTasks[serverId] ?? const []) {
        if (task['id'] == taskId) updateTask(task);
      }
    }
    _saveScheduledTaskCacheSoon();
    notifyListeners();

    return _sendScheduledTaskMessage(serverId, {
      'type': archived ? 'archive_scheduled_task' : 'restore_scheduled_task',
      'taskId': taskId,
    });
  }

  /// Removes the task and its run history locally and on its computer.
  bool deleteScheduledTask(String taskId) {
    final serverId = _serverIdForScheduledTask(taskId);
    _scheduledTasks.removeWhere((t) => t['id'] == taskId);
    for (final tasks in _perServerScheduledTasks.values) {
      tasks.removeWhere((t) => t['id'] == taskId);
    }
    _saveScheduledTaskCacheSoon();
    final sent = _sendScheduledTaskMessage(serverId, {
      'type': 'delete_scheduled_task',
      'taskId': taskId,
    });
    notifyListeners();
    return sent;
  }

  void deleteSession(String sessionId, {String? serverId}) {
    final session = _sessions
        .where(
          (s) =>
              s.id == sessionId &&
              (serverId == null || serverId.isEmpty || s.serverId == serverId),
        )
        .firstOrNull;
    _sessions.removeWhere(
      (s) =>
          s.id == sessionId &&
          (serverId == null || serverId.isEmpty || s.serverId == serverId),
    );
    // Also remove from per-server cache
    if (session != null && session.serverId.isNotEmpty) {
      _perServerSessions[session.serverId]?.removeWhere(
        (s) => s.id == sessionId,
      );
      _saveSessionCacheSoon();
      _connMgr.sendToServer(session.serverId, {
        'type': 'delete_session',
        'sessionId': sessionId,
      });
    } else if (serverId != null && serverId.isNotEmpty) {
      _perServerSessions[serverId]?.removeWhere((s) => s.id == sessionId);
      _saveSessionCacheSoon();
      _connMgr.sendToServer(serverId, {
        'type': 'delete_session',
        'sessionId': sessionId,
      });
    } else {
      _ws.sendDeleteSession(sessionId);
    }
    notifyListeners();
  }

  void archiveSession(String sessionId, {String? serverId}) {
    final session = _sessions
        .where(
          (s) =>
              s.id == sessionId &&
              (serverId == null || serverId.isEmpty || s.serverId == serverId),
        )
        .firstOrNull;
    final resolvedServerId = session?.serverId.isNotEmpty == true
        ? session!.serverId
        : null;
    _markArchivedSessionHidden(resolvedServerId, sessionId);
    if (session != null) {
      _pendingArchivedSessions[_archivePendingKey(
            resolvedServerId,
            sessionId,
          )] =
          session;
    }
    _removeSessionFromLists(resolvedServerId, sessionId);
    if (resolvedServerId != null) {
      _connMgr.sendToServer(resolvedServerId, {
        'type': 'archive_session',
        'sessionId': sessionId,
      });
    } else {
      _ws.sendArchiveSession(sessionId);
    }
    notifyListeners();
  }

  /// Keeps a fleeting session for good. One-way; the server has no reverse.
  void makeSessionPermanent(String sessionId, {String? serverId}) {
    final idx = _sessions.indexWhere(
      (s) =>
          s.id == sessionId &&
          (serverId == null || serverId.isEmpty || s.serverId == serverId),
    );
    final session = idx >= 0 ? _sessions[idx] : null;
    if (session != null) {
      final updated = session.copyWith(lifetime: 'permanent');
      _sessions[idx] = updated;
      final serverSessions = _perServerSessions[updated.serverId];
      final serverIdx =
          serverSessions?.indexWhere((s) => s.id == sessionId) ?? -1;
      if (serverSessions != null && serverIdx >= 0) {
        serverSessions[serverIdx] = updated;
      }
      _saveSessionCacheSoon();
    }
    final targetServerId = session?.serverId.isNotEmpty == true
        ? session!.serverId
        : serverId;
    final msg = {'type': 'make_session_permanent', 'sessionId': sessionId};
    if (targetServerId != null && targetServerId.isNotEmpty) {
      _connMgr.sendToServer(targetServerId, msg);
    } else {
      _ws.send(msg);
    }
    notifyListeners();
  }

  /// Moves a session out from under the agent that started it. The server
  /// makes it a normal, permanent chat and sends the list again.
  void detachSession(String sessionId, {String? serverId}) {
    final msg = {'type': 'detach_session', 'sessionId': sessionId};
    if (serverId != null && serverId.isNotEmpty) {
      _connMgr.sendToServer(serverId, msg);
    } else {
      _ws.send(msg);
    }
  }

  void renameSession(String sessionId, String title) {
    // Optimistically update local state
    final idx = _sessions.indexWhere((s) => s.id == sessionId);
    if (idx >= 0) {
      final s = _sessions[idx];
      final updated = s.copyWith(title: title);
      _sessions[idx] = updated;
      if (updated.serverId.isNotEmpty) {
        final serverSessions = _perServerSessions[updated.serverId];
        final serverIdx =
            serverSessions?.indexWhere((s) => s.id == sessionId) ?? -1;
        if (serverSessions != null && serverIdx >= 0) {
          serverSessions[serverIdx] = updated;
        }
      }
      _saveSessionCacheSoon();
    }
    // Update active session title if renaming the current session
    if (_activeSessionId == sessionId) {
      _activeSessionTitle = title;
    }
    // Send to server
    final session = idx >= 0 ? _sessions[idx] : null;
    if (session != null && session.serverId.isNotEmpty) {
      _connMgr.sendToServer(session.serverId, {
        'type': 'rename_session',
        'sessionId': sessionId,
        'title': title,
      });
    } else {
      _ws.send({
        'type': 'rename_session',
        'sessionId': sessionId,
        'title': title,
      });
    }
    notifyListeners();
  }

  void clearSessionContext(String sessionId) {
    final session = _sessions.where((s) => s.id == sessionId).firstOrNull;
    if (session != null && session.serverId.isNotEmpty) {
      _connMgr.sendToServer(session.serverId, {
        'type': 'clear_context',
        'sessionId': sessionId,
      });
    } else {
      _ws.sendClearContext(sessionId);
    }
  }

  void compactCodexThread(String sessionId) {
    final session = _sessions.where((s) => s.id == sessionId).firstOrNull;
    unawaited(
      _sendDurableCommand(
        session?.serverId ?? _activeSessionServerId ?? _activeServerId ?? '',
        {'type': 'compact_context', 'sessionId': sessionId},
        'Compact conversation',
      ),
    );
  }

  void rollbackCodexThread(String sessionId, {int numTurns = 1}) {
    final session = _sessions.where((s) => s.id == sessionId).firstOrNull;
    final msg = {
      'type': 'codex_rollback_thread',
      'sessionId': sessionId,
      'numTurns': numTurns,
    };
    if (session != null && session.serverId.isNotEmpty) {
      _connMgr.sendToServer(session.serverId, msg);
    } else {
      _ws.send(msg);
    }
  }

  Future<List<ArchiveEntry>> fetchArchives() {
    _archivesCompleter ??= Completer<List<ArchiveEntry>>();
    _connMgr.sendToAll({'type': 'list_archives'});
    return _archivesCompleter!.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _archivesCompleter = null;
        return _archives;
      },
    );
  }

  String? _serverIdForArchive(String sid, String ts) {
    final archive = _archives
        .where((a) => a.sid == sid && a.ts == ts)
        .firstOrNull;
    return archive != null && archive.serverId.isNotEmpty
        ? archive.serverId
        : null;
  }

  Future<List<dynamic>> fetchArchiveHistory(
    String sid,
    String ts, {
    String? serverId,
  }) {
    final ownerServerId = serverId ?? _serverIdForArchive(sid, ts);
    final key = '${ownerServerId ?? ''}_${sid}_$ts';
    final existing = _archiveHistoryCompleters[key];
    if (existing != null) return existing.future;
    final completer = Completer<List<dynamic>>();
    _archiveHistoryCompleters[key] = completer;
    final msg = {'type': 'get_archive_history', 'sid': sid, 'ts': ts};
    if (ownerServerId != null) {
      _connMgr.sendToServer(ownerServerId, msg);
    } else {
      _ws.sendGetArchiveHistory(sid, ts);
    }
    return completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _archiveHistoryCompleters.remove(key);
        return <dynamic>[];
      },
    );
  }

  void restoreArchive(String sid, String ts, {String? serverId}) {
    final ownerServerId = serverId ?? _serverIdForArchive(sid, ts);
    final msg = {'type': 'restore_archive', 'sid': sid, 'ts': ts};
    if (ownerServerId != null) {
      _connMgr.sendToServer(ownerServerId, msg);
    } else {
      _ws.sendRestoreArchive(sid, ts);
    }
  }

  void deleteArchive(String sid, String ts, {String? serverId}) {
    final ownerServerId = serverId ?? _serverIdForArchive(sid, ts);
    _archives.removeWhere((a) => a.sid == sid && a.ts == ts);
    for (final archives in _perServerArchives.values) {
      archives.removeWhere((a) => a.sid == sid && a.ts == ts);
    }
    notifyListeners();
    final msg = {'type': 'delete_archive', 'sid': sid, 'ts': ts};
    if (ownerServerId != null) {
      _connMgr.sendToServer(ownerServerId, msg);
    } else {
      _ws.sendDeleteArchive(sid, ts);
    }
  }

  void setTtsEnabled(bool enabled) {
    _ttsEnabled = enabled;
    _ws.send({'type': 'set_tts', 'enabled': enabled});
    if (!enabled) {
      _tts.stop();
      _kokoroServerEngine.stop();
      _kokoroDeviceEngine.stop();
      _elevenLabsEngine.stop();
    }
    notifyListeners();
    SharedPreferences.getInstance().then((prefs) {
      prefs.setBool('tts_enabled', enabled);
    });
  }

  void setEffort(String effort) {
    _effort = effort;
    _send({'type': 'set_effort', 'effort': effort});
    notifyListeners();
  }

  void setCodexFastMode(bool enabled) {
    _codexFastMode = enabled;
    if (_activeSessionId != null) {
      _sessionCodexFastModes[_activeSessionId!] = enabled;
    }
    _send({'type': 'set_codex_fast_mode', 'enabled': enabled});
    notifyListeners();
  }

  void setClaudeAutoCompactEnabled(bool enabled) {
    _claudeAutoCompactEnabled = enabled;
    final sessionId = _activeSessionId;
    if (sessionId != null) {
      _sessionClaudeAutoCompact[sessionId] = enabled;
    }
    _send({'type': 'set_claude_auto_compact', 'enabled': enabled});
    notifyListeners();
  }

  int? serverClaudeAutoCompactWindow(String? serverId) {
    if (serverId == null) return null;
    return _serverClaudeAutoCompactWindows[serverId];
  }

  void setClaudeAutoCompactWindowOverride(int? window) {
    _claudeAutoCompactWindowOverride = window;
    final sessionId = _activeSessionId;
    if (sessionId != null) {
      if (window == null) {
        _sessionClaudeAutoCompactWindows.remove(sessionId);
      } else {
        _sessionClaudeAutoCompactWindows[sessionId] = window;
      }
    }
    _send({
      'type': 'set_claude_auto_compact_window',
      if (window == null) 'clearOverride': true else 'window': window,
    });
    notifyListeners();
  }

  int? serverSentFileRetentionDays(String? serverId) {
    if (serverId == null) return null;
    return _serverSentFileRetentionDays[serverId];
  }

  void setServerSentFileRetentionDays(String serverId, int days) {
    _serverSentFileRetentionDays[serverId] = days;
    _sendServerSettings(serverId, sentFileRetentionDays: days);
    notifyListeners();
  }

  void setServerClaudeAutoCompactWindow(String serverId, int? window) {
    if (window == null) {
      _serverClaudeAutoCompactWindows.remove(serverId);
    } else {
      _serverClaudeAutoCompactWindows[serverId] = window;
    }
    _sendServerSettings(
      serverId,
      claudeAutoCompactWindow: window,
      includeClaudeAutoCompactWindow: true,
    );
    notifyListeners();
  }

  void setThinking(Map<String, dynamic> thinking) {
    _thinking = thinking;
    _send({'type': 'set_thinking', 'thinking': thinking});
    notifyListeners();
  }

  // Per-session disallowed tools
  List<String> getDisallowedTools(String sessionId) {
    return _sessionDisallowedTools[sessionId] ?? [];
  }

  Future<void> setDisallowedTools(String sessionId, List<String> tools) async {
    _sessionDisallowedTools[sessionId] = tools;
    _sendSessionSetting(sessionId, {
      'type': 'set_disallowed_tools',
      'tools': tools,
    });
    notifyListeners();
  }

  /// Whether [serverId] can give Claude sessions extra folders.
  bool supportsAdditionalDirectories(String serverId) =>
      _serversWithClaudeAdditionalDirectories.contains(serverId);

  /// A Claude session's extra folders, from its loaded settings or else the
  /// session list.
  List<String> getAdditionalDirectories(String sessionId) =>
      _sessionAdditionalDirectories[sessionId] ??
      _sessions
          .where((session) => session.id == sessionId)
          .firstOrNull
          ?.additionalDirectories ??
      const [];

  /// Replaces a Claude session's extra folders. The server applies them from
  /// the next prompt.
  void setAdditionalDirectories(String sessionId, List<String> directories) {
    _sessionAdditionalDirectories[sessionId] = directories;
    _sendSessionSetting(sessionId, {
      'type': 'set_additional_directories',
      'directories': directories,
    });
    notifyListeners();
  }

  // Per-session system prompt override
  String getSessionSystemPrompt(String sessionId) {
    return _sessionSystemPrompts[sessionId] ?? '';
  }

  String getEffectiveSystemPrompt(String sessionId) {
    final sessionOverride = _sessionSystemPrompts[sessionId];
    if (sessionOverride != null && sessionOverride.isNotEmpty) {
      return sessionOverride;
    }
    return _serverDefaultSystemPrompt(sessionId);
  }

  Future<void> setSessionSystemPrompt(String sessionId, String prompt) async {
    if (prompt.isEmpty) {
      _sessionSystemPrompts.remove(sessionId);
      _clearSessionSystemPromptOverride(sessionId);
    } else {
      _sessionSystemPrompts[sessionId] = prompt;
      _sendSessionSetting(sessionId, {
        'type': 'set_system_prompt',
        'prompt': prompt,
      });
    }
    notifyListeners();
  }

  String _serverDefaultSystemPrompt(String sessionId) {
    final session = _sessions.where((item) => item.id == sessionId).firstOrNull;
    final serverId = session?.serverId.isNotEmpty == true
        ? session!.serverId
        : _activeSessionServerId ?? _activeServerId;
    return _serverConfigs
            .where((config) => config.id == serverId)
            .firstOrNull
            ?.systemPrompt
            .trim() ??
        '';
  }

  void _clearSessionSystemPromptOverride(String sessionId) {
    final message = {
      'type': 'set_system_prompt',
      'prompt': '',
      'inherited': true,
      'clearOverride': true,
    };
    _sendSessionSetting(sessionId, message);
  }

  void _sendSessionSetting(String sessionId, Map<String, dynamic> message) {
    message['sessionId'] = sessionId;
    final session = _sessions.where((item) => item.id == sessionId).firstOrNull;
    final serverId = session?.serverId.isNotEmpty == true
        ? session!.serverId
        : _activeSessionId == sessionId
        ? _activeSessionServerId
        : null;
    if (serverId != null && serverId.isNotEmpty) {
      _connMgr.sendToServer(serverId, message);
    } else {
      _send(message);
    }
  }

  String? get _dismissedTasksPreferenceKey {
    final sessionId = _activeSessionId;
    if (sessionId == null || sessionId.isEmpty) return null;
    return dismissedTaskPreferenceKey(_activeSessionServerId ?? '', sessionId);
  }

  void _persistDismissedTasks() {
    final key = _dismissedTasksPreferenceKey;
    if (key == null) return;
    final values = _dismissedTodoKeys.toList()..sort();
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setStringList(key, values),
    );
  }

  void _loadDismissedTasks() {
    final key = _dismissedTasksPreferenceKey;
    final sessionId = _activeSessionId;
    final serverId = _activeSessionServerId;
    if (key == null || sessionId == null) return;
    final generation = ++_dismissedTasksLoadGeneration;
    SharedPreferences.getInstance().then((prefs) {
      if (generation != _dismissedTasksLoadGeneration ||
          _activeSessionId != sessionId ||
          _activeSessionServerId != serverId) {
        return;
      }
      final stored = prefs.getStringList(key) ?? const [];
      _dismissedTodoKeys
        ..clear()
        ..addAll(stored);
      if (_todos.isNotEmpty) {
        _reconcileTodoDismissals(_todos);
      }
      notifyListeners();
    });
  }

  void _reconcileTodoDismissals(List<Map<String, dynamic>> tasks) {
    final presentKeys = tasks.map(taskDisplayKey).toSet();
    final reopenedKeys = tasks
        .where((task) => !taskCanBeDismissed(task))
        .map(taskDisplayKey)
        .toSet();
    final previousCount = _dismissedTodoKeys.length;
    _dismissedTodoKeys.removeWhere(
      (key) => !presentKeys.contains(key) || reopenedKeys.contains(key),
    );
    final changed = previousCount != _dismissedTodoKeys.length;
    if (changed) _persistDismissedTasks();
  }

  /// Hides completed tasks by [taskDisplayKey]. Servers that support it hide
  /// them on every device; this device also remembers them locally.
  void dismissTasks(Iterable<String> keys) {
    final completed = {
      for (final todo in _todos)
        if (taskCanBeDismissed(todo)) taskDisplayKey(todo),
    };
    final added = [
      for (final key in keys)
        if (completed.contains(key) && _dismissedTodoKeys.add(key)) key,
    ];
    if (added.isEmpty) return;
    _persistDismissedTasks();
    final sessionId = _activeSessionId;
    final serverId = _activeSessionServerId;
    if (sessionId != null &&
        serverId != null &&
        _serversWithTaskDismissals.contains(serverId)) {
      _sendSessionSetting(sessionId, {'type': 'dismiss_tasks', 'keys': added});
    }
    notifyListeners();
  }

  void dismissTodos() {
    if (_todos.isEmpty || _taskListDismissed) return;
    _taskListDismissed = true;
    notifyListeners();
  }

  void _applyClaudeTaskHook(
    Map<String, dynamic> msg, {
    required String status,
  }) {
    final taskId = msg['taskId']?.toString() ?? '';
    if (taskId.isEmpty) return;
    final index = _todos.indexWhere(
      (todo) =>
          todo['source'] == 'claude_tasks' &&
          (todo['id']?.toString() == taskId ||
              todo['taskId']?.toString() == taskId),
    );
    final previous = index >= 0
        ? Map<String, dynamic>.from(_todos[index])
        : <String, dynamic>{};
    final subject = msg['subject']?.toString().trim().isNotEmpty == true
        ? msg['subject'].toString()
        : previous['content']?.toString() ?? 'Task #$taskId';
    final updated = <String, dynamic>{
      ...previous,
      'id': taskId,
      'taskId': taskId,
      'content': subject,
      'activeForm': subject,
      'status': status,
      'source': 'claude_tasks',
      if (msg['description'] != null)
        'description': msg['description'].toString(),
      if (msg['teammateName'] != null)
        'teammateName': msg['teammateName'].toString(),
    };
    if (index >= 0) {
      _todos[index] = updated;
    } else {
      _todos.add(updated);
    }
    _taskListDismissed = false;
    _reconcileTodoDismissals(_todos);
  }

  bool _todosEqual(List<Map<String, dynamic>> a, List<Map<String, dynamic>> b) {
    return taskSnapshotsEqual(a, b);
  }

  String _computeTodoDiff(
    List<Map<String, dynamic>> oldTodos,
    List<Map<String, dynamic>> newTodos,
  ) {
    if (oldTodos.isEmpty && newTodos.isEmpty) return '';
    if (newTodos.isEmpty) return 'Cleared task list';

    // Build lookup of old todos by content
    final oldByContent = <String, String>{};
    for (final t in oldTodos) {
      final content = t['content'] as String? ?? '';
      final status = t['status'] as String? ?? 'pending';
      oldByContent[content] = status;
    }

    final changes = <String>[];

    if (oldTodos.isEmpty) {
      // All new
      for (final t in newTodos) {
        final content = t['content'] as String? ?? '';
        final status = t['status'] as String? ?? 'pending';
        if (status == 'in_progress') {
          changes.add('▶ $content');
        } else if (status == 'completed') {
          changes.add('✓ $content');
        } else {
          changes.add('+ $content');
        }
      }
    } else {
      // Diff
      final newByContent = <String, String>{};
      for (final t in newTodos) {
        final content = t['content'] as String? ?? '';
        final status = t['status'] as String? ?? 'pending';
        newByContent[content] = status;
      }

      // Status changes and new items
      for (final t in newTodos) {
        final content = t['content'] as String? ?? '';
        final newStatus = t['status'] as String? ?? 'pending';
        final oldStatus = oldByContent[content];

        if (oldStatus == null) {
          // New task
          changes.add('+ $content');
        } else if (oldStatus != newStatus) {
          // Status changed
          if (newStatus == 'completed') {
            changes.add('✓ $content');
          } else if (newStatus == 'in_progress') {
            changes.add('▶ $content');
          } else {
            changes.add('○ $content');
          }
        }
      }

      // Removed items
      for (final t in oldTodos) {
        final content = t['content'] as String? ?? '';
        if (!newByContent.containsKey(content)) {
          changes.add('- $content');
        }
      }
    }

    return changes.join('\n');
  }

  bool _isLegacyCancelPrepend(String text) {
    return text.trim().startsWith(_legacyCancelPrepend);
  }

  void _dropLegacyCancelPrepends() {
    final before = _pendingPrepends.length;
    _pendingPrepends.removeWhere(_isLegacyCancelPrepend);
    if (_pendingPrepends.length != before) {
      _savePrepends();
    }
  }

  void _savePrepends() {
    if (_activeSessionId == null) return;
    SharedPreferences.getInstance().then((prefs) {
      prefs.setStringList('prepends_$_activeSessionId', _pendingPrepends);
    });
  }

  void _loadPrepends() {
    final sessionId = _activeSessionId;
    if (sessionId == null) {
      _pendingPrepends = [];
      return;
    }
    SharedPreferences.getInstance().then((prefs) {
      if (_activeSessionId != sessionId) return;
      final loaded = prefs.getStringList('prepends_$sessionId') ?? [];
      _pendingPrepends = loaded
          .where((p) => !_isLegacyCancelPrepend(p))
          .toList();
      if (_pendingPrepends.length != loaded.length) {
        if (_pendingPrepends.isEmpty) {
          prefs.remove('prepends_$sessionId');
        } else {
          prefs.setStringList('prepends_$sessionId', _pendingPrepends);
        }
      }
    });
  }

  void _clearPrepends() {
    _pendingPrepends.clear();
    if (_activeSessionId != null) {
      SharedPreferences.getInstance().then((prefs) {
        prefs.remove('prepends_$_activeSessionId');
      });
    }
  }

  /// What the menu on [message]'s running tool card can do: keep the call
  /// running in the background, or drop it when it cannot run there. Null
  /// when the agent is not waiting on this call or the server is too old.
  RunningToolActions? runningToolActions(ChatMessage message) {
    final serverId = activeSessionServerId;
    final tool = message.toolName;
    final toolUseId = message.toolUseId ?? '';
    if (serverId == null ||
        tool == null ||
        toolUseId.isEmpty ||
        message.parentToolUseId != null ||
        !_isProcessing) {
      return null;
    }
    final hasControls = _serversWithToolControls.contains(serverId);
    final canBackground = switch (tool) {
      _ when socketAgentToolNames.contains(tool) => hasControls,
      'Bash' when _activeSessionBackend == 'codex' => hasControls,
      'Bash' || 'Task' || 'Agent' when activeSessionIsClaude =>
        _serversWithClaudeBackgroundTasks.contains(serverId),
      _ => false,
    };
    if (canBackground) {
      return (
        onBackground: () => _sendToActiveSessionServer({
          'type': 'background_task',
          'toolUseId': toolUseId,
        }),
        onInterrupt: null,
      );
    }
    // A subagent's card outlives the call that started it on other backends.
    if (!hasControls || tool == 'Task' || tool == 'Agent') return null;
    return (
      onBackground: null,
      onInterrupt: () =>
          _sendToActiveSessionServer({'type': 'interrupt_tool', 'tool': tool}),
    );
  }

  void stopTask(String taskId) {
    // Remove from background tasks immediately to prevent duplicate taps
    final isMonitor = _backgroundTasks[taskId]?['isMonitor'] == true;
    _backgroundTasks.remove(taskId);
    notifyListeners();
    if (isMonitor) {
      _ws.sendStopMonitor(taskId);
    } else {
      _ws.sendStopTask(taskId);
    }
  }

  /// Asks [serverId] to fork [sessionId]. Its `session_forked` reply opens
  /// the new session. Throws when that computer isn't connected.
  void forkSession(String sessionId, {required String serverId}) {
    final target = serverId.isNotEmpty ? serverId : _activeServerId ?? '';
    final sent = _connMgr.sendToServer(target, {
      'type': 'fork_session',
      'sessionId': sessionId,
    });
    if (!sent) throw StateError('That computer is not connected');
  }

  Future<void> initTtsVoices() async {
    await _tts.initialize();
    await _kokoroServerEngine.initialize();
    await _elevenLabsEngine.initialize();
    if (_elevenLabsEngine.hasApiKey) {
      unawaited(() async {
        try {
          await refreshElevenLabsVoices();
        } catch (error) {
          debugPrint('[ElevenLabs] Voice refresh failed: $error');
        }
      }());
    }
    // Models load on first playback; opening settings must not start inference.
    // Restore saved voice
    final prefs = await SharedPreferences.getInstance();
    final savedVoice = prefs.getString('tts_voice');
    if (savedVoice != null) {
      await _tts.restoreVoice(savedVoice);
    }
    final savedKokoroVoice = prefs.getString('kokoro_voice');
    if (savedKokoroVoice != null) {
      await _kokoroServerEngine.restoreVoice(savedKokoroVoice);
      await _kokoroDeviceEngine.restoreVoice(savedKokoroVoice);
    }
    notifyListeners();
  }

  Future<void> setTtsVoice(TtsVoice voice) async {
    await _tts.setVoice(voice);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('tts_voice', voice.name);
  }

  Future<void> previewTtsVoice(TtsVoice voice) async {
    await _tts.setVoice(voice);
    await _tts.speak('Hello, this is a preview of my voice.');
  }

  Future<void> setTtsEngineMode(TtsEngineMode mode) async {
    if (mode == TtsEngineMode.elevenLabs &&
        (!_elevenLabsEnabled || !_elevenLabsEngine.hasApiKey)) {
      throw StateError('Add an ElevenLabs API key and enable it first.');
    }
    final change = ++_ttsSourceChange;
    final previous = _activeTtsEngine;
    // Unused players need no cleanup. A stalled native player must not prevent
    // choosing another source, and a newer choice always wins.
    Future<void> stopSpeech(Future<void> Function() stop) async {
      try {
        await stop().timeout(const Duration(seconds: 2));
      } catch (error) {
        debugPrint('[TTS] Source-change cleanup failed: $error');
      }
    }

    await Future.wait([
      if (previous.isSpeaking ||
          previous.playbackState.value.status != TtsPlaybackStatus.idle)
        stopSpeech(previous.stop),
      if (_elevenLabsPreviewLoadingVoiceId != null)
        stopSpeech(stopElevenLabsVoicePreview),
    ]);
    if (change != _ttsSourceChange) return;
    _ttsEngineMode = mode;
    switch (mode) {
      case TtsEngineMode.system:
        _activeTtsEngine = _systemEngine;
        break;
      case TtsEngineMode.kokoroServer:
        _activeTtsEngine = _kokoroServerEngine;
        break;
      case TtsEngineMode.kokoroDevice:
        _activeTtsEngine = _kokoroDeviceEngine;
        break;
      case TtsEngineMode.elevenLabs:
        _activeTtsEngine = _elevenLabsEngine;
        unawaited(_elevenLabsEngine.initialize());
        break;
    }
    // Sync to server
    final engineStr = mode == TtsEngineMode.kokoroServer
        ? 'kokoro_server'
        : mode == TtsEngineMode.kokoroDevice
        ? 'kokoro_device'
        : 'system';
    _ws.send({
      'type': 'set_tts_engine',
      'engine': engineStr,
      'voice': _kokoroServerEngine.selectedVoice?.id ?? 'af_heart',
    });
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('tts_engine_mode', mode.name);
  }

  Future<void> setElevenLabsApiKey(String value) async {
    final key = value.trim();
    if (key.isEmpty) {
      throw ArgumentError('API key cannot be empty.');
    }
    final previousKey = await _secureStorage.getElevenLabsApiKey() ?? '';
    _elevenLabsEngine.setApiKey(key);
    try {
      await refreshElevenLabsVoices();
    } catch (_) {
      _elevenLabsEngine.setApiKey(previousKey);
      rethrow;
    }
    await _secureStorage.setElevenLabsApiKey(key);
    notifyListeners();
  }

  Future<void> deleteElevenLabsApiKey() async {
    await _secureStorage.deleteElevenLabsApiKey();
    _elevenLabsEngine.setApiKey('');
    await setElevenLabsEnabled(false);
  }

  Future<void> setElevenLabsEnabled(bool enabled) async {
    if (enabled && !_elevenLabsEngine.hasApiKey) {
      throw StateError('Enter your ElevenLabs API key first.');
    }
    _elevenLabsEnabled = enabled;
    final switchSource = enabled
        ? setTtsEngineMode(TtsEngineMode.elevenLabs)
        : _ttsEngineMode == TtsEngineMode.elevenLabs
        ? setTtsEngineMode(TtsEngineMode.system)
        : Future<void>.value();
    notifyListeners();
    await switchSource;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('elevenlabs_enabled', _elevenLabsEnabled);
  }

  Future<void> setElevenLabsModel(ElevenLabsModel model) async {
    _elevenLabsModel = model;
    _elevenLabsEngine.setModel(model);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('elevenlabs_model', model.name);
    notifyListeners();
  }

  Future<void> setElevenLabsSpeechRate(double rate) async {
    await _elevenLabsEngine.setSpeechRate(rate);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(
      'elevenlabs_speech_rate',
      _elevenLabsEngine.speechRate,
    );
  }

  Future<void> refreshElevenLabsVoices() async {
    if (!_elevenLabsEngine.hasApiKey || _elevenLabsVoicesLoading) return;
    _elevenLabsVoicesLoading = true;
    _elevenLabsVoicesError = null;
    notifyListeners();
    try {
      await _elevenLabsEngine.loadVoices();
    } catch (error) {
      _elevenLabsVoicesError = error.toString().replaceFirst('Exception: ', '');
      rethrow;
    } finally {
      _elevenLabsVoicesLoading = false;
      notifyListeners();
    }
  }

  Future<void> setElevenLabsVoice(TtsEngineVoice voice) async {
    await _elevenLabsEngine.setVoice(voice);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('elevenlabs_voice', voice.id);
    notifyListeners();
  }

  Future<void> previewElevenLabsVoice(TtsEngineVoice voice) async {
    _elevenLabsPreviewLoadingVoiceId = voice.id;
    notifyListeners();
    try {
      await _elevenLabsEngine.previewVoice(voice);
    } finally {
      if (_elevenLabsPreviewLoadingVoiceId == voice.id) {
        _elevenLabsPreviewLoadingVoiceId = null;
        notifyListeners();
      }
    }
  }

  Future<void> stopElevenLabsVoicePreview() async {
    _elevenLabsPreviewLoadingVoiceId = null;
    notifyListeners();
    await _elevenLabsEngine.stopPreview();
  }

  Future<void> setKokoroVoice(TtsEngineVoice voice) async {
    await _kokoroServerEngine.setVoice(voice);
    await _kokoroDeviceEngine.setVoice(voice);
    // Sync voice to server
    final engineStr = _ttsEngineMode == TtsEngineMode.kokoroDevice
        ? 'kokoro_device'
        : 'kokoro_server';
    _ws.send({
      'type': 'set_tts_engine',
      'engine': engineStr,
      'voice': voice.id,
    });
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('kokoro_voice', voice.id);
  }

  /// Where a file may be fetched over plain HTTP, with the computer's token
  /// in the URL. Only ever this machine, whichever entry the download
  /// belongs to: sent to any other host, the token is readable on the way.
  ({String host, int port, String token})? _getDirectServerFor([
    String? serverId,
  ]) {
    if (serverId != null && serverId.isNotEmpty) {
      final config = _serverConfigs.where((c) => c.id == serverId).firstOrNull;
      if (config != null && !config.useRelay && isLoopbackHost(config.host)) {
        return (host: config.host, port: config.port, token: config.token);
      }
      return null;
    }

    final activeServerId = _activeServerId;
    if (activeServerId != null && activeServerId.isNotEmpty) {
      final config = _serverConfigs
          .where((c) => c.id == activeServerId)
          .firstOrNull;
      if (config != null && !config.useRelay && isLoopbackHost(config.host)) {
        return (host: config.host, port: config.port, token: config.token);
      }
    }

    if (isLoopbackHost(_serverHost)) {
      return (host: _serverHost, port: _serverPort, token: _authToken);
    }
    final direct = _serverConfigs
        .where(
          (c) =>
              !c.useRelay && isLoopbackHost(c.host) && c.serverPubkey.isEmpty,
        )
        .firstOrNull;
    if (direct != null) {
      return (host: direct.host, port: direct.port, token: direct.token);
    }
    return null;
  }

  bool _directServerUsesEncryptedSocket([String? serverId]) {
    if (serverId != null && serverId.isNotEmpty) {
      final config = _serverConfigs.where((c) => c.id == serverId).firstOrNull;
      return config != null &&
          !config.useRelay &&
          config.host.isNotEmpty &&
          config.serverPubkey.isNotEmpty;
    }

    final activeServerId = _activeServerId;
    if (activeServerId != null && activeServerId.isNotEmpty) {
      final config = _serverConfigs
          .where((c) => c.id == activeServerId)
          .firstOrNull;
      if (config != null && !config.useRelay && config.host.isNotEmpty) {
        return config.serverPubkey.isNotEmpty;
      }
    }

    final direct = _serverConfigs
        .where((c) => !c.useRelay && c.host.isNotEmpty)
        .firstOrNull;
    return direct?.serverPubkey.isNotEmpty ?? false;
  }

  Future<void> downloadKokoroModel([
    KokoroModel model = KokoroModel.v019,
  ]) async {
    await _kokoroModelManager.downloadModel(model: model);
    // After download, initialize/reinitialize the device engine
    await _kokoroDeviceEngine.reinitialize();
    notifyListeners();
  }

  /// Switch the active model version. If already downloaded, just swaps instantly.
  /// If not downloaded yet, downloads first.
  Future<void> setKokoroModel(KokoroModel model) async {
    final installed = await _kokoroModelManager.isModelVersionInstalled(model);
    if (installed) {
      await _kokoroModelManager.setActiveModel(model);
      await _kokoroDeviceEngine.reinitialize();
      notifyListeners();
    } else {
      await downloadKokoroModel(model);
    }
  }

  Future<void> deleteKokoroModel() async {
    await _kokoroDeviceEngine.unload();
    await _kokoroModelManager.deleteModel();
    if (_ttsEngineMode == TtsEngineMode.kokoroDevice) {
      await setTtsEngineMode(TtsEngineMode.system);
    }
    notifyListeners();
  }

  Future<void> deleteKokoroModelVersion(KokoroModel model) async {
    await _kokoroDeviceEngine.unload();
    await _kokoroModelManager.deleteModelVersion(model);
    if (await _kokoroModelManager.isModelInstalled()) {
      await _kokoroDeviceEngine.reinitialize();
    } else {
      if (_ttsEngineMode == TtsEngineMode.kokoroDevice) {
        await setTtsEngineMode(TtsEngineMode.system);
      }
    }
    notifyListeners();
  }

  Future<void> previewKokoroVoice(TtsEngineVoice voice) async {
    if (_ttsEngineMode == TtsEngineMode.kokoroDevice) {
      if (!_kokoroDeviceEngine.isModelLoaded) {
        await _kokoroDeviceEngine.initialize();
      }
      if (!_kokoroDeviceEngine.isModelLoaded) {
        throw Exception(
          'Kokoro on-device model is not loaded. Download it first.',
        );
      }
      await _kokoroDeviceEngine.setVoice(voice);
      await _kokoroDeviceEngine.speak('Hello, this is a preview of my voice.');
      final error = _kokoroDeviceEngine.playbackState.value.error;
      if (error != null) throw StateError(error);
    } else if (_ttsEngineMode == TtsEngineMode.kokoroServer) {
      await _kokoroServerEngine.setVoice(voice);
      _ws.send({
        'type': 'request_tts_audio',
        'text': 'Hello, this is a preview of my voice.',
        'voice': voice.id,
        'speed': 1.0,
      });
    } else {
      throw Exception('Voice preview is only available for Kokoro engines.');
    }
  }

  String? _replaySpeakingText;
  String? get replaySpeakingText =>
      ttsPlaybackState.visible ? ttsPlaybackState.text : _replaySpeakingText;

  Future<void> replaySpeak(String text) async {
    if (text.trim().isEmpty) return;
    _replaySpeakingText = text;
    notifyListeners();
    try {
      await _activeTtsEngine.speak(text);
    } catch (error, stackTrace) {
      debugPrint('[TTS] Read aloud failed: $error\n$stackTrace');
      _replaySpeakingText = null;
      notifyListeners();
    }
  }

  Future<void> pauseReplaySpeak() => _activeTtsEngine.pause();

  Future<void> resumeReplaySpeak() => _activeTtsEngine.resume();

  Future<void> restartReplaySpeak() => _activeTtsEngine.restart();

  Future<void> seekReplaySpeak(double fraction) =>
      _activeTtsEngine.seekToFraction(fraction);

  Future<void> closeReplaySpeak() async {
    await _activeTtsEngine.stop();
    _replaySpeakingText = null;
    notifyListeners();
  }

  Future<void> stopReplaySpeak() async {
    await closeReplaySpeak();
  }

  /// Get local path for a downloaded file, or null if not yet downloaded
  /// Get fileId for a server file path (latest)
  String _filePathKey(String path, [String? serverId]) => jsonEncode([
    serverId ?? _activeSessionServerId ?? _activeServerId ?? '',
    path,
  ]);

  String? getFileId(String serverPath, {String? serverId}) =>
      _filePathToId[_filePathKey(serverPath, serverId)];

  /// Get local path for a downloaded file by fileId
  String? getReceivedFilePath(String fileId) => _receivedFiles[fileId];

  /// Server version of the saved copy, or null when it wasn't recorded.
  String? getReceivedFileVersion(String fileId) =>
      _receivedFileVersions[fileId];

  /// Get server path for a file available for download by fileId
  String? getServerFilePath(String fileId) => _serverFiles[fileId];

  /// Get advertised server file size by fileId, when provided by the server.
  int? getServerFileSize(String fileId) => _serverFileSizes[fileId];

  /// Whether a file is currently being downloaded by fileId
  bool isDownloading(String fileId) => _downloadingFiles.contains(fileId);

  /// Get download progress for a file (0.0 to 1.0), or null if not downloading
  double? getDownloadProgress(String fileId) => _downloadProgress[fileId];

  /// Get latest download error for a file, or null if there is no error.
  String? getDownloadError(String fileId) => _downloadErrors[fileId];

  /// Handle file metadata from server (no data yet — just registers availability)
  void _handleFileMessage(Map<String, dynamic> msg, [String? serverId]) {
    final fileId = msg['fileId'] as String? ?? '';
    // Sanitize: strip path separators to prevent directory traversal
    var fileName = msg['fileName'] as String? ?? 'file';
    fileName = fileName.split('/').last.split('\\').last.replaceAll('..', '');
    if (fileName.isEmpty) fileName = 'file';
    final filePath = msg['filePath'] as String? ?? '';
    final downloadPath = resolveLiveSendFileDownloadPath(msg);
    final fileSize = (msg['fileSize'] as num?)?.toInt();
    final fileVersion = msg['fileVersion'] as String?;
    if (filePath.isNotEmpty && fileId.isNotEmpty) {
      _serverFiles[fileId] = downloadPath;
      _serverFileNames[fileId] = fileName;
      if (fileSize != null && fileSize > 0) {
        _serverFileSizes[fileId] = fileSize;
      }
      if (fileVersion != null && fileVersion.isNotEmpty) {
        _serverFileVersions[fileId] = fileVersion;
      }
      final currentServerId = serverId ?? _activeServerId;
      if (currentServerId != null && currentServerId.isNotEmpty) {
        _downloadServerIds[fileId] = currentServerId;
      }
      final messageSessionId = msg['sessionId'] as String? ?? '';
      if (messageSessionId.isNotEmpty) {
        _downloadSessionIds[fileId] = messageSessionId;
        if (currentServerId != null && currentServerId.isNotEmpty) {
          unawaited(
            _transcriptCache.mergeFileDelivery(
              currentServerId,
              messageSessionId,
              msg,
            ),
          );
        }
      }
      debugPrint(
        '[File] Available for download: $fileName (id=$fileId, path=$filePath)',
      );
      final belongsToActiveSession = fileEventBelongsToVisibleSession(
        messageSessionId: messageSessionId,
        activeSessionId: _activeSessionId,
        messageServerId: currentServerId,
        activeServerId: _activeSessionServerId ?? _activeServerId,
      );
      if (!belongsToActiveSession) {
        notifyListeners();
        return;
      }
      _filePathToId[_filePathKey(filePath, currentServerId)] = fileId;
      final targetCardIndex = findSendFileAvailabilityCard(
        _messages,
        filePath: filePath,
        fileId: fileId,
        toolUseId: msg['toolUseId']?.toString(),
      );
      if (targetCardIndex >= 0) {
        mergeSendFileTransportMetadata(_messages[targetCardIndex].toolInput!, {
          '_file_id': fileId,
          '_file_name': fileName,
          if (fileSize != null && fileSize > 0) '_file_size': fileSize,
        }, authoritative: true);
      } else {
        _messages.add(
          ChatMessage.toolCall(
            tool: 'SendFile',
            input: {
              'file_path': filePath,
              '_file_id': fileId,
              '_file_name': fileName,
              if (fileSize != null && fileSize > 0) '_file_size': fileSize,
            },
            toolUseId: 'file_$fileId',
          ),
        );
      }
      notifyListeners();
    }
  }

  /// Clear received state for a file so it can be re-downloaded
  void clearReceivedFile(String fileId) {
    _receivedFiles.remove(fileId);
    _receivedFileVersions.remove(fileId);
    _downloadErrors.remove(fileId);
    notifyListeners();
  }

  Future<void> cancelDownloadFromNotification(String fileId) async {
    _cancelledDownloads.add(fileId);
    await _cleanupActiveDownload(fileId);
    final part = _downloadParts[fileId];
    if (part != null) {
      part.metadata['state'] = 'cancelled';
      await part.save();
    }
    _downloadRetryCounts.remove(fileId);
    _downloadErrors[fileId] = 'Download stopped. Tap retry to resume.';
    await _notifications.cancel(_downloadNotificationId(fileId));
    notifyListeners();
  }

  void retryDownloadFromNotification(String fileId) {
    if (!_serverFiles.containsKey(fileId)) return;
    requestFile(fileId);
  }

  Future<void> dismissDownloadNotification(String fileId) async {
    await _notifications.cancel(_downloadNotificationId(fileId));
  }

  Future<void> openDownloadedFileFromNotification(
    String fileId, {
    String? localPath,
  }) async {
    final path = localPath?.isNotEmpty == true
        ? localPath!
        : _receivedFiles[fileId];
    if (path == null || path.isEmpty) return;
    final result = await FileOpenService.openPlatformFile(path);
    debugPrint(
      '[File] Open downloaded file result: ${result.type} (${result.message}) path=$path',
    );
  }

  Future<File> _moveHttpDownloadToUniqueTarget({
    required File tempFile,
    required Directory downloadsDir,
    required String safeName,
    Future<void> Function(String)? beforeMove,
  }) async {
    final cleanName = safeName.replaceAll(
      RegExp(r'[<>:"/\\|?*\x00-\x1f]'),
      '_',
    );
    final name = cleanName.isEmpty || cleanName == '.' || cleanName == '..'
        ? 'file'
        : cleanName;
    var targetFile = File(
      '${downloadsDir.path}${AppPlatform.pathSeparator}$name',
    );
    var counter = 1;
    while (targetFile.existsSync()) {
      final ext = name.contains('.') ? '.${name.split('.').last}' : '';
      final base = name.contains('.')
          ? name.substring(0, name.lastIndexOf('.'))
          : name;
      targetFile = File(
        '${downloadsDir.path}${AppPlatform.pathSeparator}$base ($counter)$ext',
      );
      counter++;
    }

    await beforeMove?.call(targetFile.path);
    try {
      return await tempFile.rename(targetFile.path);
    } catch (_) {
      final staged =
          '${targetFile.path}.${DateTime.now().microsecondsSinceEpoch}.partial';
      await tempFile.copy(staged);
      await File(staged).rename(targetFile.path);
      await tempFile.delete();
      return targetFile;
    }
  }

  void _setDownloadProgress(
    String fileId,
    String fileName,
    int received,
    int? total,
  ) {
    if (total != null && total > 0) {
      final progress = (received / total).clamp(0.0, 1.0).toDouble();
      final percent = NotificationService.progressPercent(progress);
      final lastProgress = _lastNotifiedProgress[fileId];
      final lastPercent = lastProgress == null
          ? -1
          : NotificationService.progressPercent(lastProgress);
      if (progress >= 1.0 || percent > lastPercent) {
        _downloadProgress[fileId] = progress;
        _lastNotifiedProgress[fileId] = progress;
        _downloadErrors.remove(fileId);
        _showDownloadProgressNotification(fileId, fileName, progress);
        notifyListeners();
      }
    } else {
      _showDownloadProgressNotification(fileId, fileName, null);
    }
  }

  String _stableFileTransferId(String path) {
    return 'fm_${hashes.sha256.convert(utf8.encode(path))}';
  }

  String _safeDownloadTempId(String fileId) {
    var hash = 0x811c9dc5;
    for (final unit in fileId.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  int _downloadNotificationId(String fileId) {
    return NotificationService.stableId('download:$fileId');
  }

  String _downloadNotificationPayload(String fileId) {
    final payload = <String, String>{
      'fileId': fileId,
      if (_receivedFiles[fileId]?.isNotEmpty == true)
        'localPath': _receivedFiles[fileId]!,
      if (_serverFiles[fileId]?.isNotEmpty == true)
        'serverPath': _serverFiles[fileId]!,
      if (_serverFileNames[fileId]?.isNotEmpty == true)
        'fileName': _serverFileNames[fileId]!,
      if (_downloadSessionIds[fileId]?.isNotEmpty == true)
        'sessionId': _downloadSessionIds[fileId]!,
      if (_downloadServerIds[fileId]?.isNotEmpty == true)
        'serverId': _downloadServerIds[fileId]!,
    };
    return 'download:${Uri.encodeComponent(jsonEncode(payload))}';
  }

  List<AndroidNotificationAction> _downloadProgressActions() {
    return const [
      AndroidNotificationAction(
        _downloadActionCancel,
        'Cancel',
        showsUserInterface: true,
        cancelNotification: true,
      ),
    ];
  }

  List<AndroidNotificationAction> _downloadFailedActions() {
    return const [
      AndroidNotificationAction(
        _downloadActionRetry,
        'Retry',
        showsUserInterface: true,
      ),
      AndroidNotificationAction(
        _downloadActionDismiss,
        'Dismiss',
        showsUserInterface: true,
        cancelNotification: true,
      ),
    ];
  }

  List<AndroidNotificationAction> _downloadFinishedActions(String fileId) {
    return [
      if (_downloadSessionIds[fileId]?.isNotEmpty == true)
        const AndroidNotificationAction(
          _downloadActionOpenSession,
          'Open session',
          showsUserInterface: true,
        ),
      const AndroidNotificationAction(
        _downloadActionOpenFile,
        'Open file',
        showsUserInterface: true,
      ),
    ];
  }

  /// Fetches that fill an image or file preview in the app. They never
  /// notify, resume or land in Downloads, even when their caller is gone.
  static const _previewDownloadPrefix = 'preview_';
  bool _isPreviewDownload(String fileId) =>
      fileId.startsWith(_previewDownloadPrefix) ||
      _fileBytesCompleters.containsKey(fileId);

  void _showDownloadProgressNotification(
    String fileId,
    String fileName,
    double? progress,
  ) {
    if (_isPreviewDownload(fileId)) return;
    _pendingDownloadNotifications[fileId] = _DownloadProgressNotification(
      fileId: fileId,
      fileName: fileName,
      progress: progress,
    );

    final now = DateTime.now();
    final lastShownAt = _downloadNotificationLastShownAt[fileId];
    final shouldFlushNow =
        lastShownAt == null ||
        (progress != null && progress >= 1.0) ||
        now.difference(lastShownAt) >= _downloadNotificationMinInterval;

    if (shouldFlushNow) {
      _flushDownloadProgressNotification(fileId);
      return;
    }

    if (_downloadNotificationTimers.containsKey(fileId)) return;
    final delay =
        _downloadNotificationMinInterval - now.difference(lastShownAt);
    _downloadNotificationTimers[fileId] = Timer(
      delay.isNegative ? Duration.zero : delay,
      () => _flushDownloadProgressNotification(fileId),
    );
  }

  void _flushDownloadProgressNotification(String fileId) {
    _downloadNotificationTimers.remove(fileId)?.cancel();
    final update = _pendingDownloadNotifications.remove(fileId);
    if (update == null) return;
    _downloadNotificationLastShownAt[fileId] = DateTime.now();
    final progress = update.progress;
    unawaited(
      _notifications.showOngoingProgress(
        id: _downloadNotificationId(update.fileId),
        title: 'Downloading ${update.fileName}',
        body: progress == null
            ? 'Download in progress'
            : '${NotificationService.progressPercent(progress)}% complete',
        progress: progress,
        indeterminate: progress == null,
        payload: _downloadNotificationPayload(update.fileId),
        actions: _downloadProgressActions(),
      ),
    );
  }

  void _clearDownloadProgressNotification(String fileId) {
    _downloadNotificationTimers.remove(fileId)?.cancel();
    _pendingDownloadNotifications.remove(fileId);
    _downloadNotificationLastShownAt.remove(fileId);
  }

  void _showDownloadFinishedNotification(String fileId, String fileName) {
    _clearDownloadProgressNotification(fileId);
    if (_isPreviewDownload(fileId)) return;
    unawaited(
      _notifications.showInstant(
        id: _downloadNotificationId(fileId),
        title: 'Download complete',
        body: fileName,
        payload: _downloadNotificationPayload(fileId),
        actions: _downloadFinishedActions(fileId),
      ),
    );
  }

  void _showDownloadFailedNotification(String fileId, String error) {
    _clearDownloadProgressNotification(fileId);
    if (_isPreviewDownload(fileId)) return;
    unawaited(
      _notifications.showInstant(
        id: _downloadNotificationId(fileId),
        title: 'Download failed',
        body: error,
        payload: _downloadNotificationPayload(fileId),
        actions: _downloadFailedActions(),
      ),
    );
  }

  Future<Directory> _downloadStateDirectory() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/downloads');
  }

  Future<DownloadPart> _downloadPart(String fileId) async {
    final existing = _downloadParts[fileId];
    if (existing != null) return existing;
    final owner = _downloadServerIds[fileId] ?? '';
    final source = _serverFiles[fileId] ?? '';
    final key = hashes.sha256
        .convert(utf8.encode(jsonEncode([owner, source, fileId])))
        .toString();
    final directory = await _downloadStateDirectory();
    final part = DownloadPart(
      File('${directory.path}/$key.part'),
      metadata: {
        'fileId': fileId,
        'serverId': owner,
        'source': source,
        'fileName': _serverFileNames[fileId] ?? 'file',
        'sessionId': _downloadSessionIds[fileId],
        'preview': _isPreviewDownload(fileId),
      },
    );
    await part.load();
    if (!await part.file.exists() &&
        (source.contains('/send-files/') ||
            source.startsWith('socketagent://image?id='))) {
      final oldDir = await downloadsDirectory();
      final safeId = _safeDownloadTempId(fileId);
      for (final suffix in ['tmp', 'http.tmp']) {
        final old = File('${oldDir.path}/.$safeId.$suffix');
        if (await old.exists() && _serverFileVersions[fileId] != null) {
          await part.file.parent.create(recursive: true);
          await old.copy(part.file.path);
          part.metadata['version'] = _serverFileVersions[fileId];
          part.metadata['total'] = _serverFileSizes[fileId];
          await part.save();
          break;
        }
      }
    }
    _downloadParts[fileId] = part;
    return part;
  }

  Future<void> _restoreDownloads() async {
    // Browsers save downloads themselves; nothing resumes here.
    if (AppPlatform.isWeb) return;
    try {
      final directory = await _downloadStateDirectory();
      if (!await directory.exists()) return;
      await for (final entry in directory.list()) {
        if (entry is! File || !entry.path.endsWith('.part.json')) continue;
        try {
          final part = DownloadPart(
            File(entry.path.substring(0, entry.path.length - 5)),
          );
          await part.load();
          final data = part.metadata;
          final id = data['fileId'] as String?;
          final owner = data['serverId'] as String?;
          if (id == null ||
              owner == null ||
              data['preview'] == true ||
              !_serverConfigs.any((server) => server.id == owner)) {
            continue;
          }
          _downloadParts[id] = part;
          _serverFiles[id] = data['source'] as String;
          _filePathToId[_filePathKey(data['source'] as String, owner)] = id;
          _serverFileNames[id] = data['fileName'] as String;
          _downloadServerIds[id] = owner;
          if (data['sessionId'] is String) {
            _downloadSessionIds[id] = data['sessionId'] as String;
          }
          if (part.total != null) _serverFileSizes[id] = part.total!;
          final target = data['target'] as String?;
          if (target != null &&
              await File(target).exists() &&
              (part.total == null ||
                  await File(target).length() == part.total)) {
            _receivedFiles[id] = target;
            // Parts completed before savedVersion existed kept the saved
            // copy's version in 'version' until the next download began.
            final saved =
                data['savedVersion'] as String? ??
                (data['state'] == 'complete'
                    ? data['version'] as String?
                    : null);
            if (saved != null) _receivedFileVersions[id] = saved;
          } else if (data['state'] == 'active' ||
              data['state'] == 'paused' ||
              data['state'] == 'finishing') {
            final bytes = await part.length;
            if (part.total != null && part.total! > 0) {
              _downloadProgress[id] = bytes / part.total!;
            }
            _downloadErrors[id] =
                'Download paused. Saved ${formatBytes(bytes)}.';
            _resumeDownloadIds.add(id);
          }
        } catch (error) {
          debugPrint('[File] Could not restore a download: $error');
        }
      }
    } catch (error) {
      debugPrint('[File] Download restoration unavailable: $error');
    }
  }

  /// Chunks for a socket download stop the moment its socket does, so pause
  /// it now rather than after the stall watchdog. Reconnecting resumes it
  /// from the saved bytes. HTTP downloads have their own connection.
  void _pauseSocketDownloadsForServer(String serverId) {
    for (final id in _downloadingFiles.toList()) {
      if (_downloadServerIds[id] != serverId ||
          _httpDownloads.containsKey(id)) {
        continue;
      }
      _failDownload(id, 'Reconnecting...', reconnect: true, notify: false);
    }
  }

  void _resumeDownloadsForServer(String serverId) {
    for (final id in _resumeDownloadIds.toList()) {
      if (_downloadServerIds[id] != serverId ||
          _downloadingFiles.contains(id)) {
        continue;
      }
      _resumeDownloadIds.remove(id);
      requestFile(id);
    }
  }

  void _enqueueDownloadEvent(Map<String, dynamic> msg, String? serverId) {
    final id = msg['fileId'] as String? ?? '';
    if (_downloadsDisposed ||
        id.isEmpty ||
        (_downloadServerIds[id] != null &&
            serverId != _downloadServerIds[id])) {
      return;
    }
    final previous = _downloadEventQueues[id] ?? Future<void>.value();
    late final Future<void> current;
    current = previous
        .then((_) async {
          if (_downloadsDisposed || !_downloadingFiles.contains(id)) return;
          final expected = _socketDownloadTokens[id];
          if (expected != null && msg['transferToken'] != expected) return;
          switch (msg['type']) {
            case 'file_start':
              await _handleFileStart(msg);
            case 'file_chunk':
              await _handleFileChunk(msg);
            case 'file_complete':
              await _handleFileComplete(msg);
            case 'file_error':
              _handleFileError(msg);
            case 'file_data':
              await _handleFileData(msg);
          }
        })
        .catchError((Object error) {
          if (_downloadingFiles.contains(id)) {
            if (error is FileSystemException) {
              _failDownload(id, 'Could not save download: $error');
            } else {
              _retrySocketFileDownload(id, 'Transfer interrupted.');
            }
          }
        })
        .whenComplete(() {
          if (identical(_downloadEventQueues[id], current)) {
            _downloadEventQueues.remove(id);
          }
        });
    _downloadEventQueues[id] = current;
  }

  void requestFile(String fileId) {
    if (_downloadJobs.containsKey(fileId)) return;
    late final Future<void> job;
    job = _requestFile(fileId).whenComplete(() {
      if (identical(_downloadJobs[fileId], job)) _downloadJobs.remove(fileId);
    });
    _downloadJobs[fileId] = job;
    unawaited(job);
  }

  Future<void> _requestFile(String fileId) async {
    if (_downloadsDisposed ||
        _downloadingFiles.contains(fileId) ||
        !_downloadStarting.add(fileId)) {
      return;
    }
    final serverPath = _serverFiles[fileId];
    if (serverPath == null) {
      _downloadStarting.remove(fileId);
      return;
    }
    final generation = (_downloadGenerations[fileId] ?? 0) + 1;
    _downloadGenerations[fileId] = generation;
    _downloadServerIds[fileId] ??= _activeServerId ?? '';
    _cancelledDownloads.remove(fileId);
    _resumeDownloadIds.remove(fileId);
    _downloadErrors.remove(fileId);
    _downloadRetryCounts[fileId] = 0;
    _lastNotifiedProgress.remove(fileId);
    _downloadingFiles.add(fileId);
    try {
      final part = await _downloadPart(fileId);
      if (_downloadGenerations[fileId] != generation) return;
      part.metadata.remove('target');
      part.metadata['state'] = 'active';
      await part.save();
      final received = await part.length;
      _downloadReceivedBytes[fileId] = received;
      _setDownloadProgress(
        fileId,
        _serverFileNames[fileId] ?? 'file',
        received,
        part.total ?? _serverFileSizes[fileId],
      );
      notifyListeners();
      if (!await _tryHttpFileDownload(
        fileId: fileId,
        serverPath: serverPath,
        fileName: _serverFileNames[fileId] ?? 'file',
        serverId: _downloadServerIds[fileId],
      )) {
        if (_downloadGenerations[fileId] == generation &&
            _downloadingFiles.contains(fileId)) {
          await _requestSocketFileDownload(
            fileId,
            serverPath,
            serverId: _downloadServerIds[fileId],
          );
        }
      }
    } catch (error) {
      if (_downloadGenerations[fileId] == generation) {
        _failDownload(fileId, 'Download paused: $error');
      }
    } finally {
      _downloadStarting.remove(fileId);
    }
  }

  Future<void> _requestSocketFileDownload(
    String fileId,
    String serverPath, {
    String? serverId,
  }) async {
    final generation = _downloadGenerations[fileId];
    final part = await _downloadPart(fileId);
    final offset = await part.length;
    if (!_downloadingFiles.contains(fileId) ||
        generation != _downloadGenerations[fileId]) {
      return;
    }
    final token =
        '${DateTime.now().microsecondsSinceEpoch}_${_downloadRetryCounts[fileId] ?? 0}';
    _socketDownloadTokens[fileId] = token;
    _socketDownloadStarted.remove(fileId);
    final identity = part.version;
    final request = {
      'type': 'request_file',
      'filePath': serverPath,
      'fileId': fileId,
      'transferToken': token,
      'downloadProtocolVersion': 2,
      if (offset > 0) 'offsetBytes': offset,
      if (identity != null) 'expectedFileVersion': identity.replaceAll('"', ''),
    };
    _armDownloadWatchdog(fileId);
    if (serverId != null && serverId.isNotEmpty) {
      _connMgr.sendToServer(serverId, request);
    } else {
      _ws.send(request);
    }
  }

  Future<bool> _tryHttpFileDownload({
    required String fileId,
    required String serverPath,
    required String fileName,
    String? serverId,
  }) async {
    if (_directServerUsesEncryptedSocket(serverId)) return false;
    final server = _getDirectServerFor(serverId);
    // The token rides in this URL, so it goes to this machine or nowhere.
    if (server == null || !isLoopbackHost(server.host)) return false;
    final part = await _downloadPart(fileId);
    final generation = _downloadGenerations[fileId];
    final download = ResumableHttpDownload();
    _httpDownloads[fileId] = download;
    _cancelDownloadWatchdog(fileId);
    try {
      await download.download(
        uri: Uri(
          scheme: 'http',
          host: server.host,
          port: server.port,
          path: '/download-file',
          queryParameters: {'token': server.token, 'path': serverPath},
        ),
        part: part,
        onProgress: (received, total) {
          if (_downloadGenerations[fileId] == generation) {
            if (received < (_downloadReceivedBytes[fileId] ?? 0)) {
              _lastNotifiedProgress.remove(fileId);
            }
            _downloadReceivedBytes[fileId] = received;
            _setDownloadProgress(fileId, fileName, received, total);
          }
        },
        onRetry: (attempt, received) {
          if (_downloadGenerations[fileId] == generation) {
            _downloadErrors[fileId] =
                'Connection interrupted. Retrying from ${formatBytes(received)}...';
            notifyListeners();
          }
        },
      );
      if (_downloadGenerations[fileId] == generation &&
          _downloadingFiles.contains(fileId)) {
        await _finishDownload(fileId, fileName, part.total);
      }
      return true;
    } on DownloadCancelled {
      return true;
    } catch (error) {
      if (_downloadGenerations[fileId] != generation) return true;
      // Share the saved prefix and identity with the encrypted socket path.
      // Auth/path failures are terminal; changing transports cannot fix them.
      if (error is DownloadHttpException &&
          error.status != 404 &&
          !error.retryable) {
        _failDownload(fileId, error.toString(), permanent: true);
        return true;
      }
      if (error is FileSystemException) {
        _failDownload(fileId, error.toString());
        return true;
      }
      return false;
    } finally {
      if (identical(_httpDownloads[fileId], download)) {
        _httpDownloads.remove(fileId);
      }
    }
  }

  Future<void> _handleFileStart(Map<String, dynamic> msg) async {
    final id = msg['fileId'] as String;
    final part = await _downloadPart(id);
    final offset = (msg['offsetBytes'] as num).toInt();
    final size = (msg['fileSize'] as num).toInt();
    final version = msg['fileVersion'] as String;
    // HTTP ETags quote the same server version used by socket transfers.
    if (part.version?.replaceAll('"', '') == version) {
      part.metadata['version'] = version;
    }
    await part.begin(offset: offset, size: size, identity: version);
    _lastNotifiedProgress.remove(id);
    _serverFileVersions[id] = version;
    _serverFileSizes[id] = size;
    _downloadReceivedBytes[id] = offset;
    _setDownloadProgress(id, _serverFileNames[id] ?? 'file', offset, size);
    _socketDownloadStarted.add(id);
    _armDownloadWatchdog(id);
    _sendFileDownloadAck(
      id,
      msg['transferToken'] as String?,
      offset,
      ready: true,
    );
  }

  Future<void> _handleFileChunk(Map<String, dynamic> msg) async {
    final id = msg['fileId'] as String;
    final part = await _downloadPart(id);
    final data = msg['binaryData'];
    final bytes = data is Uint8List
        ? data
        : base64Decode(msg['data'] as String? ?? '');
    final offset =
        (msg['offsetBytes'] as num?)?.toInt() ??
        (_downloadReceivedBytes[id] ?? 0);
    final size = (msg['fileSize'] as num?)?.toInt();
    if (!_socketDownloadStarted.contains(id)) {
      // Older servers lack file_start. JSON chunks carry their version;
      // binary chunks can use a version advertised by a SendFile card.
      final version = msg['fileVersion'] as String? ?? _serverFileVersions[id];
      await part.begin(offset: offset, size: size, identity: version);
      _socketDownloadStarted.add(id);
    }
    final received = await part.append(offset, bytes);
    final previous = _downloadReceivedBytes[id] ?? 0;
    _downloadReceivedBytes[id] = received;
    if (received > previous) _downloadRetryCounts[id] = 0;
    if (data is Uint8List) {
      _sendFileDownloadAck(id, msg['transferToken'] as String?, received);
    }
    _armDownloadWatchdog(id);
    _setDownloadProgress(id, _serverFileNames[id] ?? 'file', received, size);
  }

  void _sendFileDownloadAck(
    String fileId,
    String? token,
    int received, {
    bool ready = false,
  }) {
    final msg = {
      'type': 'file_download_ack',
      'fileId': fileId,
      'transferToken': ?token,
      'receivedBytes': received,
      if (ready) 'ready': true,
    };
    final owner = _downloadServerIds[fileId];
    if (owner != null && owner.isNotEmpty) {
      _connMgr.sendToServer(owner, msg);
    } else {
      _ws.send(msg);
    }
  }

  Future<void> _handleFileData(Map<String, dynamic> msg) async {
    final id = msg['fileId'] as String;
    final part = await _downloadPart(id);
    final bytes = base64Decode(msg['data'] as String? ?? '');
    await part.begin(
      offset: 0,
      size: bytes.length,
      identity: msg['fileVersion'] as String?,
    );
    await part.append(0, bytes);
    await _finishDownload(id, _serverFileNames[id] ?? 'file', bytes.length);
  }

  Future<void> _handleFileComplete(Map<String, dynamic> msg) async {
    final id = msg['fileId'] as String;
    final part = await _downloadPart(id);
    final size = (msg['fileSize'] as num?)?.toInt();
    if (!_socketDownloadStarted.contains(id) && size == 0) {
      await part.begin(
        offset: 0,
        size: 0,
        identity: msg['fileVersion'] as String?,
      );
    }
    await _finishDownload(id, _serverFileNames[id] ?? 'file', size);
  }

  Future<void> _finishDownload(String id, String name, int? expected) async {
    final generation = _downloadGenerations[id];
    final part = await _downloadPart(id);
    await part.verifyComplete(expected);
    if (_downloadsDisposed ||
        generation != _downloadGenerations[id] ||
        !_downloadingFiles.contains(id)) {
      return;
    }
    _cancelDownloadWatchdog(id);
    final preview = _fileBytesCompleters[id];
    if (preview != null) {
      final encoded = base64Encode(await part.file.readAsBytes());
      if (_downloadsDisposed || generation != _downloadGenerations[id]) return;
      _fileBytesCompleters.remove(id);
      if (!preview.isCompleted) preview.complete(encoded);
    } else if (_isPreviewDownload(id)) {
      // The preview's caller gave up; its bytes stay in the part cache.
    } else {
      final target = await _moveHttpDownloadToUniqueTarget(
        tempFile: part.file,
        downloadsDir: await downloadsDirectory(),
        safeName: name.split('/').last.split('\\').last,
        beforeMove: (target) async {
          if (generation != _downloadGenerations[id] || _downloadsDisposed) {
            throw DownloadCancelled();
          }
          part.metadata['target'] = target;
          part.metadata['state'] = 'finishing';
          await part.save();
        },
      );
      _receivedFiles[id] = target.path;
      part.metadata['target'] = target.path;
      final saved = part.version ?? _serverFileVersions[id];
      if (saved != null) {
        _receivedFileVersions[id] = saved;
        part.metadata['savedVersion'] = saved;
      } else {
        _receivedFileVersions.remove(id);
        part.metadata.remove('savedVersion');
      }
      _showDownloadFinishedNotification(id, name);
    }
    part.metadata['state'] = 'complete';
    await part.save();
    _downloadingFiles.remove(id);
    _resumeDownloadIds.remove(id);
    _downloadProgress.remove(id);
    _downloadErrors.remove(id);
    _downloadRetryCounts.remove(id);
    _socketDownloadTokens.remove(id);
    _socketDownloadStarted.remove(id);
    _lastNotifiedProgress.remove(id);
    notifyListeners();
  }

  void _handleFileError(Map<String, dynamic> msg) {
    final id = msg['fileId'] as String;
    final error = msg['message'] as String? ?? 'Download interrupted';
    if (RegExp(
      r'not found|not allowed|permission|not a file|denied',
      caseSensitive: false,
    ).hasMatch(error)) {
      _failDownload(id, error, permanent: true);
    } else {
      _retrySocketFileDownload(id, error);
    }
  }

  void _armDownloadWatchdog(String id) {
    _downloadWatchdogs.remove(id)?.cancel();
    _downloadWatchdogs[id] = Timer(const Duration(seconds: 30), () {
      if (_downloadingFiles.contains(id)) {
        _retrySocketFileDownload(id, 'Transfer stalled.');
      }
    });
  }

  void _cancelDownloadWatchdog(String id) {
    _downloadWatchdogs.remove(id)?.cancel();
  }

  Future<void> _cleanupActiveDownload(
    String id, {
    bool deleteTemp = false,
  }) async {
    _downloadGenerations[id] = (_downloadGenerations[id] ?? 0) + 1;
    _httpDownloads[id]?.cancel();
    _downloadRetryTimers.remove(id)?.cancel();
    _socketDownloadTokens[id] = 'cancelled';
    _cancelDownloadWatchdog(id);
    _downloadingFiles.remove(id);
    _resumeDownloadIds.remove(id);
    _downloadStarting.add(id);
    _socketDownloadStarted.remove(id);
    _clearDownloadProgressNotification(id);
    await _downloadJobs[id];
    await _downloadEventQueues[id];
    final part = _downloadParts[id];
    if (part != null) {
      part.metadata['state'] = 'paused';
      await part.save();
      if (deleteTemp) {
        await part.discard();
        _downloadParts.remove(id);
      }
    }
    _downloadStarting.remove(id);
  }

  void _retrySocketFileDownload(String id, String error) {
    if (!_downloadingFiles.contains(id) ||
        _downloadRetryTimers.containsKey(id)) {
      return;
    }
    _cancelDownloadWatchdog(id);
    _socketDownloadTokens[id] = 'retrying';
    final attempt = (_downloadRetryCounts[id] ?? 0) + 1;
    _downloadRetryCounts[id] = attempt;
    final owner = _downloadServerIds[id];
    if (owner != null &&
        _connMgr.statusOf(owner) != ConnectionStatus.connected) {
      _failDownload(
        id,
        'Waiting for connection. Download progress saved.',
        reconnect: true,
      );
      return;
    }
    if (attempt > DownloadRetry.maxAttempts) {
      _failDownload(id, 'Download paused. Tap retry to resume.');
      return;
    }
    _downloadErrors[id] = '$error Retrying...';
    notifyListeners();
    final generation = _downloadGenerations[id];
    _downloadRetryTimers[id] = Timer(DownloadRetry.delay(attempt), () async {
      _downloadRetryTimers.remove(id);
      await _downloadEventQueues[id];
      if (!_downloadingFiles.contains(id) ||
          generation != _downloadGenerations[id]) {
        return;
      }
      try {
        await _requestSocketFileDownload(
          id,
          _serverFiles[id]!,
          serverId: owner,
        );
      } catch (error) {
        _failDownload(id, 'Download paused: $error');
      }
    });
  }

  /// Stops a download and keeps its saved bytes. A [permanent] failure (the
  /// file is gone or not allowed) is saved as failed, so launching the app
  /// does not resume it and fail again; the user can still retry it.
  void _failDownload(
    String id,
    String error, {
    bool reconnect = false,
    bool notify = true,
    bool permanent = false,
  }) {
    if (_downloadsDisposed) return;
    _cancelDownloadWatchdog(id);
    _downloadRetryTimers.remove(id)?.cancel();
    _socketDownloadTokens[id] = 'paused';
    _downloadingFiles.remove(id);
    _downloadErrors[id] = error;
    final preview = _fileBytesCompleters.remove(id);
    // A preview's caller gets the error and can fetch again. Resuming it
    // here would finish without a caller, saving it as a user download.
    if (reconnect && !_isPreviewDownload(id)) _resumeDownloadIds.add(id);
    final part = _downloadParts[id];
    if (part != null) {
      part.metadata['state'] = permanent ? 'failed' : 'paused';
      unawaited(part.save().catchError((Object _) {}));
    }
    if (preview != null) {
      if (!preview.isCompleted) preview.completeError(Exception(error));
    } else if (notify) {
      _showDownloadFailedNotification(id, error);
    }
    notifyListeners();
  }

  Future<void> toggleListening({String existingText = ''}) async {
    if (_isListening) {
      await stopListening();
    } else {
      await startListening(existingText: existingText);
    }
  }

  Future<void> startListening({String existingText = ''}) async {
    if (_isListening) return;
    if (_listeningStartInFlight) return;

    _listeningStartInFlight = true;
    _stopListeningAfterStart = false;
    try {
      await _speech.startListening(
        existingText: existingText,
        pushToTalk: _pushToTalk,
      );
    } finally {
      _listeningStartInFlight = false;
    }

    if (_stopListeningAfterStart) {
      _stopListeningAfterStart = false;
      if (_isListening) {
        await _speech.stopListening();
      }
    }
  }

  Future<void> stopListening() async {
    if (_listeningStartInFlight && !_isListening) {
      _stopListeningAfterStart = true;
      return;
    }
    if (!_isListening) return;
    await _speech.stopListening();
  }

  @override
  void dispose() {
    if (_sessionCacheSaveTimer != null) unawaited(_saveSessionCache());
    if (_sessionRowsSaveTimer case final timer?) {
      timer.cancel();
      unawaited(_saveSessionRows());
    }
    _deviceAuthSub?.cancel();
    _pendingDeviceController.close();
    _appWideAccessController.close();
    account.dispose();
    _outgoingDisposed = true;
    _outgoingTimer?.cancel();
    _transcriptViewTimer?.cancel();
    for (final window in _windowStates.values) {
      window.cancelTimers();
    }
    for (final upload in _outgoingUploadCompleters.values) {
      if (!upload.isCompleted) upload.completeError(StateError('App closed'));
    }
    _outgoingUploadCompleters.clear();
    WidgetsBinding.instance.removeObserver(this);
    for (final reply in _backendAuthCallbackReplies.values) {
      if (!reply.isCompleted) reply.complete(false);
    }
    _backendAuthCallbackReplies.clear();
    for (final timer in _conversationRewindTimers.values) {
      timer.cancel();
    }
    _conversationRewindTimers.clear();
    PushNotificationService.onTokenRefresh = null;
    PushNotificationService.shouldDisplayForegroundNotification = null;
    unawaited(_runFinishedSound.dispose());
    _promptRuntimeTimer?.cancel();
    for (final pending in _pendingHardStops.values) {
      pending.retryTimer?.cancel();
    }
    _pendingHardStops.clear();
    _initialHistoryTimeout?.cancel();
    _foregroundResumeTimer?.cancel();
    _backgroundDisconnectTimer?.cancel();
    _rateLimitExpiryTimer?.cancel();
    _apiRetryTimer?.cancel();
    for (final timer in _pushRegistrationRetryTimers.values) {
      timer.cancel();
    }
    _pushRegistrationRetryTimers.clear();
    _pushRegistrationRetryAttempts.clear();
    _secretInventoryRequestTracker.cancel();
    _htmlPlanListTimeout?.cancel();
    _messageSub?.cancel();
    _statusSub?.cancel();
    _relaySubscriptionRequiredSub?.cancel();
    _pairingChangeSub?.cancel();
    _speechResultSub?.cancel();
    _speechStatusSub?.cancel();
    for (final state in _uploadStates.values) {
      state.dispose();
    }
    _uploadStates.clear();
    for (final gate in _uploadAckGates.values) {
      gate.dispose();
    }
    _uploadAckGates.clear();
    for (final timer in _downloadWatchdogs.values) {
      timer.cancel();
    }
    _downloadWatchdogs.clear();
    _downloadsDisposed = true;
    for (final id in _downloadGenerations.keys.toList()) {
      _downloadGenerations[id] = _downloadGenerations[id]! + 1;
    }
    for (final preview in _fileBytesCompleters.values) {
      if (!preview.isCompleted) {
        preview.completeError(
          StateError('App closed. Download progress saved.'),
        );
      }
    }
    _fileBytesCompleters.clear();
    for (final timer in _downloadRetryTimers.values) {
      timer.cancel();
    }
    _downloadRetryTimers.clear();
    for (final download in _httpDownloads.values) {
      download.cancel();
    }
    _downloadingFiles.clear();

    for (final timer in _backendInstallAckTimers.values) {
      timer.cancel();
    }
    _backendInstallAckTimers.clear();
    for (final timer in _scheduledTaskRefreshRetries.values) {
      timer.cancel();
    }
    _scheduledTaskRefreshRetries.clear();
    unawaited(_scheduledTaskErrors.close());
    unawaited(_scheduledTaskSaveResults.close());
    for (final completer in _codexGoalCompleters.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('SocketAgent app is closing.'));
      }
    }
    _codexGoalCompleters.clear();
    for (final completer in _sessionMemoryCompleters.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('SocketAgent app is closing.'));
      }
    }
    _sessionMemoryCompleters.clear();
    _connMgr.dispose();
    _aiResponseReports.dispose();
    _errorReports.dispose();
    _speech.dispose();
    _systemEngine.playbackState.removeListener(_onTtsPlaybackChanged);
    _kokoroServerEngine.playbackState.removeListener(_onTtsPlaybackChanged);
    _kokoroDeviceEngine.playbackState.removeListener(_onTtsPlaybackChanged);
    _elevenLabsEngine.playbackState.removeListener(_onTtsPlaybackChanged);
    _kokoroServerEngine.dispose();
    _kokoroDeviceEngine.dispose();
    _elevenLabsEngine.dispose();
    _tts.dispose();
    _subscriptionRequiredController.close();
    _backendAuthRequiredController.close();
    _backendAuthResolvedController.close();
    _browserFrameController.close();
    _terminalEvents.close();
    super.dispose();
  }
}

/// Per-upload UI state and progress-stall detector. Transport backpressure is
/// handled separately by [UploadAckGate] so progress throttling cannot stall
/// the send window.
class _UploadState {
  _UploadState({
    required this.target,
    required this.onStall,
    this.progressBase = 0,
    this.progressSpan = 1,
  });

  final ChatMessage target;
  final void Function() onStall;
  final double progressBase;
  final double progressSpan;

  int chunksAcked = 0;
  Completer<void>? _ackWaiter;
  Timer? _stallTimer;

  static const _stallTimeout = Duration(seconds: 30);

  bool _stalled = false;
  bool get stalled => _stalled;

  void start() => _resetStall();

  void noteAck(int receivedChunks) {
    chunksAcked = receivedChunks;
    _wakeWaiter();
    _resetStall();
  }

  Future<void> waitForAck() {
    if (_stalled) return Future.value();
    _ackWaiter ??= Completer<void>();
    return _ackWaiter!.future;
  }

  void _resetStall() {
    _stallTimer?.cancel();
    _stallTimer = Timer(_stallTimeout, _fireStall);
  }

  void _fireStall() {
    _stalled = true;
    onStall();
    // Critical: also wake any pending waitForAck so the upload loop unblocks
    // and observes the stalled completer instead of sitting forever.
    _wakeWaiter();
  }

  void _wakeWaiter() {
    final waiter = _ackWaiter;
    _ackWaiter = null;
    if (waiter != null && !waiter.isCompleted) waiter.complete();
  }

  void dispose() {
    _stallTimer?.cancel();
    _stallTimer = null;
    _wakeWaiter();
  }
}

/// A secret the computer did not save or delete. The message reads on its
/// own, with no exception type in front.
class SecretOperationError implements Exception {
  const SecretOperationError(this.message, {this.retryable = false});

  final String message;

  /// True when the computer never answered, so trying again may work. False
  /// when it answered no.
  final bool retryable;

  @override
  String toString() => message;
}

class _BrowserRequest {
  _BrowserRequest(this.serverId, this.profile);

  final String serverId;
  final String profile;
  final done = Completer<ActiveBrowserSession>();
}

/// One outstanding device or link request and the result it waits for.
class _DeviceRequestWaiter {
  _DeviceRequestWaiter(this.requestId);

  final String requestId;
  final Completer<Map<String, dynamic>> completer = Completer();
}

/// What [ChatProvider.turnOnBoard] did.
enum BoardTurnOn {
  /// The board is on, new or already on.
  on,

  /// A computer still held the board's key; its cards come back.
  restored,

  /// The board was turned off before and no connected computer holds its
  /// key. Nothing changed; starting over needs the user's yes.
  noKeyFound,
}
