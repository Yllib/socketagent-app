import 'dart:async';

import '../models/composer_attachment.dart';
import '../models/html_plan.dart';
import '../models/message.dart';
import '../models/raw_event.dart';
import '../models/visible_transcript_ledger.dart';
import 'chat_provider.dart' show NotificationTranscriptFocus;
import 'tool_event_reconciler.dart';
import 'view_sync.dart' show TranscriptPage;

/// Everything ChatProvider tracks for one chat: identity, transcript,
/// streaming, run status, settings, tasks, composer and history paging.
///
/// ChatProvider holds one for the open chat and reads it through
/// forwarding getters, so its handlers still use the old field names.
class SessionState {
  List<ChatMessage> messages = [];
  List<Map<String, dynamic>> todos = [];
  final Set<String> dismissedTodoKeys = {};
  bool taskListDismissed = false;
  int dismissedTasksLoadGeneration = 0;
  Map<String, dynamic>? lastUsage;
  Map<String, dynamic>? codexStatus;
  String? sessionId;
  String? serverId;
  final VisibleTranscriptLedger visibleTranscript = VisibleTranscriptLedger();
  NotificationTranscriptFocus? notificationTranscriptFocus;
  String? cwd;
  String? title;

  /// Backend driving this chat, or null for a legacy session without one.
  String? backend;
  bool isProcessing = false;
  DateTime? processingSetAt; // when the app optimistically set isProcessing
  String? draftConversationId;
  DateTime? currentPromptStartedAt;
  Timer? promptRuntimeTimer;
  Timer? initialHistoryTimeout;
  bool isCompacting = false;
  bool requiresAction = false; // SDK says session needs user input
  /// 'plan', 'bypassPermissions', 'superYolo', 'default', etc.
  String? permissionMode;
  bool isRetrying = false;
  Timer? apiRetryTimer;
  String? activeHookName;
  List<String> promptSuggestions = [];
  List<dynamic>? supportedCommands;
  List<dynamic>? supportedAgents;
  List<String> pendingPrepends = [];
  int pendingInjectedMessageCount = 0;
  final Set<String> pendingLocalUserMessageIds = {};
  // The visible bubble separates attachment previews from text, while the
  // durable transcript stores the exact prompt sent to the server. Retain that
  // exact text until its positioned history event arrives so the live cache
  // never claims a complete cursor with a lossy user entry.
  final Map<String, String> pendingCacheUserPromptContent = {};
  final List<Map<String, String>> pendingImageLoads =
      []; // {toolUseId, filePath}
  bool isLoadingHistory = false;
  bool isRefreshingHistory = false;
  String? historyRefreshError;
  int initialHistoryAttempts = 0;
  bool isLoadingMore = false;
  int historyWindowRevision = 0;
  int historyOffset = 0; // index of oldest loaded entry (0 = all loaded)
  String? initialHistoryRequestId;
  bool initialHistoryRequestDispatched = false;
  String? olderHistoryRequestId;
  int historyRequestSequence = 0;
  final Map<String, DateTime> historyOpenTraceStartedAt = {};
  String effort = 'high';
  bool codexFastMode = false;
  bool claudeAutoCompactEnabled = true;
  int? claudeAutoCompactWindowOverride;
  String codexCollaborationMode = 'default';
  Map<String, dynamic> thinking = {'type': 'adaptive'};
  List<String> availableTools = [];
  // Background tasks: taskId → {status, summary, outputFile}
  final Map<String, Map<String, dynamic>> backgroundTasks = {};
  // Subagent tasks: toolUseId → {description, status}
  final Map<String, Map<String, dynamic>> subagentTasks = {};
  // Claude Workflow runs: taskId → durable workflow snapshot.
  final Map<String, Map<String, dynamic>> workflowTasks = {};
  ChatMessage? currentStreamingMessage;
  String? currentStreamingStreamId;
  ChatMessage? currentThinkingMessage;
  final Map<String, ChatMessage> streamingMessagesByKey = {};
  final Map<String, ChatMessage> thinkingMessagesByKey = {};
  final Map<String, ChatMessage> assistantMessagesByStreamKey = {};
  final Map<String, ChatMessage> thinkingMessagesByStreamKey = {};
  final Set<String> appliedSessionDeliveryIds = {};
  final List<String> appliedSessionDeliveryOrder = [];
  final Set<String> appliedSessionEventKeys = {};
  final List<String> appliedSessionEventKeyOrder = [];
  // Tool events can straddle a reconnect/history replacement. Keep results
  // keyed by toolUseId until their call card is present instead of rendering a
  // nameless standalone Tool card.
  final ToolEventReconciler toolEventReconciler = ToolEventReconciler();
  final Set<String> suppressedToolUseIds = {};
  Map<String, dynamic>? contextUsage; // detailed context breakdown from SDK
  // SDK session info
  String? sessionModel;
  List<Map<String, dynamic>> supportedModels = [];
  List<Map<String, dynamic>> mcpServers = [];

  /// Sign-in URLs awaited per MCP server, answered by mcp_login_started.
  final Map<String, Completer<String>> mcpLoginUrls = {};

  /// MCP servers with a sign-in running, from the tap until mcp_login_result.
  final Set<String> mcpLoginsPending = {};

  /// Why the last sign-in per MCP server failed.
  final Map<String, String> mcpLoginErrors = {};
  final List<SdkItem> rawItems = [];
  MessageGroup? currentMessageGroup;
  ContentBlock? currentContentBlock;
  Timer? rawThrottle;
  // File upload state
  final List<PendingFileAttachment> pendingFileAttachments = [];
  final List<PendingSecretAttachment> pendingSecretAttachments = [];
  List<HtmlPlan> htmlPlans = [];
  bool htmlPlansLoading = false;
  String? htmlPlansError;
  String? htmlPlanListRequestId;
  Timer? htmlPlanListTimeout;
  double? uploadProgress;
  String? pendingUploadId;
  Completer<String>? uploadCompleter;
  ({TranscriptPage page, String serverId})? pendingTranscriptView;
  Timer? transcriptViewTimer;
  DateTime lastTranscriptViewAt = DateTime.fromMillisecondsSinceEpoch(0);
  String? lastTranscriptViewSuggestion;

  /// Stops this chat's timers when its window closes.
  void cancelTimers() {
    promptRuntimeTimer?.cancel();
    initialHistoryTimeout?.cancel();
    apiRetryTimer?.cancel();
    rawThrottle?.cancel();
    htmlPlanListTimeout?.cancel();
    transcriptViewTimer?.cancel();
  }
}
