import 'message.dart';
import 'file_event_routing.dart';

/// Stable identity for a fully-applied, acknowledgement-tracked event. The
/// transport delivery ID identifies one send attempt, while this key also
/// collapses an accidental second send of the same transcript event with a
/// different delivery ID.
String? acknowledgedSessionEventKey(Map<String, dynamic> message) {
  final sessionId = message['sessionId'] as String? ?? '';
  final type = message['type'] as String? ?? '';
  if (sessionId.isEmpty) return null;

  if (type == 'tool_call' || type == 'tool_result') {
    final toolUseId = message['toolUseId'] as String? ?? '';
    if (toolUseId.isEmpty) return null;
    if (type == 'tool_call') {
      return '$type:$sessionId:$toolUseId:${message['tool']}:${message['input']}';
    }
    final output = message['output'] as String? ?? '';
    final outcome = message['subagentStatus'];
    return '$type:$sessionId:$toolUseId:${output.length}:${output.hashCode}'
        '${outcome == null ? '' : ':$outcome'}';
  }

  if (type == 'user_message_uuid') {
    final entryId = message['entryId'] as String? ?? '';
    final uuid = message['uuid'] as String? ?? '';
    if (entryId.isEmpty && uuid.isEmpty) return null;
    return '$type:$sessionId:$entryId:$uuid';
  }

  if (type == 'html_plan') {
    final planId = message['planId'] as String? ?? '';
    final updatedAt = message['updatedAt'] as String? ?? '';
    if (planId.isEmpty) return null;
    return '$type:$sessionId:$planId:$updatedAt';
  }

  if (type == 'browser_session_open') {
    final entryId = message['entryId'] as String? ?? '';
    final profile = message['profile'] as String? ?? '';
    final revision = (message['revision'] as num?)?.toInt() ?? 0;
    final identity = entryId.isNotEmpty ? entryId : profile;
    if (identity.isEmpty) return null;
    return '$type:$sessionId:$identity:$revision';
  }

  if (type == 'monitor_output') {
    final taskId = message['taskId'] as String? ?? '';
    final revision = (message['revision'] as num?)?.toInt() ?? 0;
    final content = message['content'] as String? ?? '';
    if (taskId.isEmpty) return null;
    return '$type:$sessionId:$taskId:$revision:${content.length}:${content.hashCode}';
  }

  if ((type == 'text' || type == 'thinking') &&
      message['finalSnapshot'] == true) {
    final streamId = message['streamId'] as String? ?? '';
    final content = message['content'] as String? ?? '';
    if (streamId.isEmpty) return null;
    return '$type:$sessionId:$streamId:${content.length}:${content.hashCode}';
  }
  return null;
}

bool liveMessageMatchesParent(ChatMessage? message, String? parentToolUseId) {
  return message != null && message.parentToolUseId == parentToolUseId;
}

bool hasCompleteTranscriptPosition(Map<String, dynamic> source) {
  final entryId = source['entryId'];
  final sessionSeq = source['sessionSeq'];
  final revision = source['revision'];
  return entryId is String &&
      entryId.isNotEmpty &&
      sessionSeq is num &&
      sessionSeq.toInt() > 0 &&
      revision is num &&
      revision.toInt() > 0;
}

void applyTranscriptPosition(ChatMessage message, Map<String, dynamic> source) {
  final timestamp = source['timestamp'];
  if (timestamp is String && timestamp.isNotEmpty) {
    final parsed = DateTime.tryParse(timestamp);
    if (parsed != null) message.timestamp = parsed.toLocal();
  }
  if (hasCompleteTranscriptPosition(source)) {
    message.entryId = source['entryId'] as String;
    message.sessionSeq = (source['sessionSeq'] as num).toInt();
    message.revision = (source['revision'] as num).toInt();
  }
  final streamId = source['streamId'];
  if (streamId is String && streamId.isNotEmpty) {
    message.streamId = streamId;
  }
}

ChatMessage? browserSessionMessageFromPayload(Map<String, dynamic> payload) {
  final rawInput = payload['toolInput'];
  final input = rawInput is Map ? Map<String, dynamic>.from(rawInput) : payload;
  final profile = input['profile'] as String? ?? '';
  final url = input['url'] as String? ?? '';
  if (profile.isEmpty || url.isEmpty) return null;
  final message = ChatMessage.browserSession(
    profile: profile,
    label: input['label'] as String? ?? profile,
    url: url,
    width: (input['width'] as num?)?.toInt() ?? 430,
    height: (input['height'] as num?)?.toInt() ?? 860,
    runtimeRequired: input['runtimeRequired'] == true,
  );
  applyTranscriptPosition(message, payload);
  return message;
}

bool sameBrowserSessionCard(ChatMessage left, ChatMessage right) {
  if (left.type != MessageType.browserSession ||
      right.type != MessageType.browserSession) {
    return false;
  }
  final leftEntryId = left.entryId;
  final rightEntryId = right.entryId;
  final leftTranscriptIdentity = transcriptMessageIdentity(left);
  final rightTranscriptIdentity = transcriptMessageIdentity(right);
  if (leftTranscriptIdentity != null && rightTranscriptIdentity != null) {
    return leftTranscriptIdentity == rightTranscriptIdentity;
  }
  if (leftEntryId != null &&
      leftEntryId.isNotEmpty &&
      rightEntryId != null &&
      rightEntryId.isNotEmpty) {
    return leftEntryId == rightEntryId;
  }
  final leftProfile = left.toolInput?['profile'] as String? ?? '';
  final rightProfile = right.toolInput?['profile'] as String? ?? '';
  return leftProfile.isNotEmpty && leftProfile == rightProfile;
}

bool isStaleTranscriptRevision(
  Iterable<ChatMessage> messages,
  Map<String, dynamic> incoming,
) {
  final entryId = incoming['entryId'];
  final revision = incoming['revision'];
  if (entryId is! String ||
      entryId.isEmpty ||
      revision is! num ||
      revision.toInt() <= 0) {
    return false;
  }
  for (final message in messages) {
    if (messageMatchesTranscriptPosition(message, incoming)) {
      return message.revision >= revision.toInt();
    }
  }
  return false;
}

/// The durable identity of one transcript row. An entry ID alone is not enough
/// while live and persisted events are being reconciled: a remapped event can
/// briefly reuse an entry ID while already carrying a different sequence.
String? transcriptMessageIdentity(ChatMessage message) {
  final entryId = message.entryId;
  final sessionSeq = message.sessionSeq;
  if (entryId == null || entryId.isEmpty || sessionSeq == null) return null;
  return '$entryId:$sessionSeq';
}

/// Rewind replaces only the discarded suffix. Keep older loaded pages and
/// reuse unchanged cards so their widget state and scroll anchors survive.
List<ChatMessage> reconcileRewoundTranscript(
  List<ChatMessage> snapshot,
  List<ChatMessage> visible, {
  required int? firstSnapshotSeq,
}) {
  if (firstSnapshotSeq == null) return snapshot;
  final existing = <String, ChatMessage>{
    for (final message in visible)
      if (_positionedMembershipKey(message) case final String key) key: message,
  };
  return [
    ...visible.where(
      (message) =>
          message.sessionSeq != null && message.sessionSeq! < firstSnapshotSeq,
    ),
    for (final message in snapshot)
      if (existing[_positionedMembershipKey(message)]
          case final ChatMessage prior)
        if (prior.revision == message.revision) prior else message
      else
        message,
  ];
}

bool messageMatchesTranscriptPosition(
  ChatMessage message,
  Map<String, dynamic> incoming,
) {
  final entryId = incoming['entryId'];
  final sessionSeq = incoming['sessionSeq'];
  if (entryId is! String ||
      entryId.isEmpty ||
      sessionSeq is! num ||
      sessionSeq.toInt() <= 0) {
    return false;
  }
  return message.entryId == entryId && message.sessionSeq == sessionSeq.toInt();
}

/// Whether [orderByTranscriptPosition] would leave [messages] as they are.
bool isInTranscriptOrder(Iterable<ChatMessage> messages) {
  int? previous;
  for (final message in messages) {
    final sequence = message.sessionSeq;
    if (sequence == null) continue;
    if (previous != null && sequence < previous) return false;
    previous = sequence;
  }
  return true;
}

/// Reorders only messages with authoritative server positions. Unpositioned
/// local UI cards retain their slots until the server confirms their position.
List<ChatMessage> orderByTranscriptPosition(Iterable<ChatMessage> messages) {
  final ordered = messages.toList();
  final slots = <int>[];
  final positioned = <({int originalIndex, ChatMessage message})>[];
  for (var index = 0; index < ordered.length; index++) {
    if (ordered[index].sessionSeq == null) continue;
    slots.add(index);
    positioned.add((originalIndex: index, message: ordered[index]));
  }
  positioned.sort((left, right) {
    final bySequence = left.message.sessionSeq!.compareTo(
      right.message.sessionSeq!,
    );
    return bySequence != 0
        ? bySequence
        : left.originalIndex.compareTo(right.originalIndex);
  });
  for (var index = 0; index < slots.length; index++) {
    ordered[slots[index]] = positioned[index].message;
  }
  return ordered;
}

/// Keeps transcript rows that the server already assigned a durable identity.
///
/// Live events can revise or reorder those rows, but only an explicit history
/// retraction may remove them. This protects the visible chat from a delayed
/// snapshot or another reducer pass replacing a row that was already painted
/// and acknowledged.
List<ChatMessage> preservePositionedTranscriptMembership(
  Iterable<ChatMessage> current,
  Iterable<ChatMessage> previouslyVisible,
) {
  final preserved = current.toList();
  final currentMembership = preserved
      .map(_positionedMembershipKey)
      .whereType<String>()
      .toSet();

  for (final message in previouslyVisible) {
    final membershipKey = _positionedMembershipKey(message);
    if (membershipKey == null || currentMembership.contains(membershipKey)) {
      continue;
    }
    preserved.add(message);
    currentMembership.add(membershipKey);
  }

  return orderByTranscriptPosition(preserved);
}

/// Collapses the exact twin produced when a native Codex history import races
/// the authoritative app-server stream. The two rows have different durable
/// positions, but identical assistant text and only the live row has a stream
/// identity. The narrow sequence and timestamp checks preserve intentional
/// repeated replies.
List<ChatMessage> dedupeNativeLiveAssistantTwins(
  Iterable<ChatMessage> messages,
) {
  final deduped = <ChatMessage>[];
  for (final message in messages) {
    if (deduped.isEmpty || !_isNativeLiveAssistantTwin(deduped.last, message)) {
      deduped.add(message);
      continue;
    }

    final previous = deduped.last;
    final authoritative = previous.streamId?.isNotEmpty == true
        ? previous
        : message;
    final duplicate = identical(authoritative, previous) ? message : previous;
    _mergeSnapshotStateIntoLive(authoritative, duplicate);
    deduped[deduped.length - 1] = authoritative;
  }
  return deduped;
}

bool _isNativeLiveAssistantTwin(ChatMessage left, ChatMessage right) {
  if (left.sender != MessageSender.assistant ||
      right.sender != MessageSender.assistant ||
      left.type != MessageType.text ||
      right.type != MessageType.text ||
      left.parentToolUseId != right.parentToolUseId ||
      left.entryId == null ||
      right.entryId == null ||
      left.entryId == right.entryId) {
    return false;
  }
  final leftHasStream = left.streamId?.isNotEmpty == true;
  final rightHasStream = right.streamId?.isNotEmpty == true;
  if (leftHasStream == rightHasStream) return false;

  final leftSequence = left.sessionSeq;
  final rightSequence = right.sessionSeq;
  if (leftSequence == null ||
      rightSequence == null ||
      (leftSequence - rightSequence).abs() != 1) {
    return false;
  }
  if ((left.timestamp.difference(right.timestamp).inMilliseconds).abs() >
      10000) {
    return false;
  }
  final leftText = left.textContent.trim().replaceAll(RegExp(r'\s+'), ' ');
  final rightText = right.textContent.trim().replaceAll(RegExp(r'\s+'), ' ');
  return leftText.isNotEmpty && leftText == rightText;
}

String? _positionedMembershipKey(ChatMessage message) {
  final transcriptIdentity = transcriptMessageIdentity(message);
  if (transcriptIdentity == null) return null;
  final eventIdentity = message.streamId?.isNotEmpty == true
      ? 'stream:${message.streamId}'
      : message.toolUseId?.isNotEmpty == true
      ? 'tool:${message.toolUseId}'
      : message.questionId?.isNotEmpty == true
      ? 'question:${message.questionId}'
      : message.uuid?.isNotEmpty == true
      ? 'uuid:${message.uuid}'
      : 'entry';
  return '${message.sender.name}:${message.type.name}:$transcriptIdentity:$eventIdentity';
}

/// A replay frame is a complete cached snapshot of one in-flight stream, not
/// another delta. This matters when a late-joining client receives a new delta
/// just before the replay frame: appending would put the suffix before the
/// prefix or lose the prefix entirely.
String mergeLiveStreamContent({
  required String current,
  required String incoming,
  required bool isReplay,
  required bool hasStreamId,
}) {
  if (isReplay) return incoming;
  if (!hasStreamId) return current + incoming;
  if (incoming == current) return current;
  if (current.isNotEmpty && incoming.startsWith(current)) return incoming;
  return current + incoming;
}

bool isGenericToolCardName(String? name) {
  final normalized = (name ?? '').trim().toLowerCase();
  return normalized.isEmpty || normalized == 'tool' || normalized == 'unknown';
}

bool shouldReplaceToolCardMetadata({
  required String? existingName,
  required Map<String, dynamic>? existingInput,
  required String incomingName,
  required Map<String, dynamic> incomingInput,
}) {
  return (isGenericToolCardName(existingName) &&
          !isGenericToolCardName(incomingName)) ||
      ((existingInput == null || existingInput.isEmpty) &&
          incomingInput.isNotEmpty);
}

bool isSyntheticSpeakCard(ChatMessage message, String text) {
  return message.type == MessageType.toolCall &&
      message.toolName == 'Speak' &&
      message.toolUseId?.startsWith('speak_') == true &&
      message.toolInput?['text'] == text;
}

bool isActiveSubagentStatus(Object? status) {
  final value = status?.toString();
  return value == 'running' || value == 'pending' || value == 'paused';
}

String subagentDisplayStatus(Object? status) => switch (status?.toString()) {
  'errored' || 'failed' || 'systemError' => 'failed',
  'interrupted' || 'shutdown' || 'unavailable' || 'stopped' => 'stopped',
  'running' || 'active' || 'pending' || 'pendingInit' => 'running',
  _ => 'completed',
};

/// A reconnect replay is useful for reconstructing the active-task pane, but
/// it is not a new transcript event. If the original launch card is outside
/// the loaded history window, leave it there instead of fabricating a new card
/// at the bottom of chat.
bool shouldMaterializeSubagentReplayInTranscript({
  required bool isReplay,
  required bool hasExistingCard,
}) {
  return !isReplay || hasExistingCard;
}

/// Completed/idle replay is recovery metadata, not a new transcript event.
/// If its original card is outside the loaded window, history owns its
/// position; appending it would make an old tool jump to the bottom.
bool shouldMaterializeToolReplayInTranscript({
  required bool isReplay,
  required bool hasExistingCard,
  required bool sessionActive,
}) {
  return !isReplay || hasExistingCard || sessionActive;
}

/// Merge subagent state without allowing a sparse replay/history page to erase
/// richer metadata already supplied by the live active-subagent snapshot.
Map<String, dynamic> mergeSubagentTaskState(
  Map<String, dynamic>? previous,
  Map<String, dynamic> incoming,
) {
  final merged = <String, dynamic>{...?previous, ...incoming};
  for (final key in const [
    'description',
    'prompt',
    'subagentType',
    'agentPath',
    'model',
    'reasoningEffort',
  ]) {
    final incomingValue = incoming[key]?.toString().trim() ?? '';
    final previousValue = previous?[key]?.toString().trim() ?? '';
    if (incomingValue.isEmpty && previousValue.isNotEmpty) {
      merged[key] = previous![key];
    }
  }
  if (previous?['dismissed'] == true && !incoming.containsKey('dismissed')) {
    merged['dismissed'] = true;
  }
  return merged;
}

ChatMessage? originatingBashCardForTerminalTaskNotification(
  Iterable<ChatMessage> messages, {
  required String status,
  String? originToolUseId,
}) {
  const terminalStatuses = {'completed', 'failed', 'stopped', 'cancelled'};
  if (!terminalStatuses.contains(status) ||
      originToolUseId == null ||
      originToolUseId.isEmpty) {
    return null;
  }
  for (final message in messages.toList().reversed) {
    if (message.type == MessageType.toolCall &&
        message.toolName == 'Bash' &&
        message.toolUseId == originToolUseId) {
      return message;
    }
  }
  return null;
}

String secureInputHistoryStatus(Object? entryStatus, Object? inputStatus) {
  final persisted = entryStatus is String ? entryStatus.trim() : '';
  if (persisted.isNotEmpty) return persisted;
  final nested = inputStatus is String ? inputStatus.trim() : '';
  return nested.isNotEmpty ? nested : 'pending';
}

String? interactionKey(ChatMessage message) {
  if (message.type == MessageType.secureInput) {
    return 'secure:${message.questionId ?? message.id}';
  }
  if (message.type == MessageType.question) {
    return 'question:${message.questionId ?? message.id}';
  }
  return null;
}

Set<String> pendingInteractionKeys(Iterable<ChatMessage> messages) {
  final keys = <String>{};
  for (final message in messages) {
    if (message.answered) continue;
    final key = interactionKey(message);
    if (key != null) keys.add(key);
  }
  return keys;
}

/// Keeps live interaction cards when a history snapshot was generated before
/// the interaction reached persistence but arrives at the client afterward.
List<ChatMessage> pendingInteractionsMissingFromSnapshot(
  Iterable<ChatMessage> liveMessages,
  Iterable<ChatMessage> snapshotMessages,
) {
  final snapshotKeys = snapshotMessages
      .map(interactionKey)
      .whereType<String>()
      .toSet();
  return liveMessages.where((message) {
    final key = interactionKey(message);
    return key != null && !message.answered && !snapshotKeys.contains(key);
  }).toList();
}

String? _stableLiveKey(ChatMessage message) {
  if (message.type == MessageType.runBoundary &&
      message.toolUseId != null &&
      message.toolUseId!.isNotEmpty) {
    return 'run:${message.toolUseId}';
  }
  final transcriptIdentity = transcriptMessageIdentity(message);
  if (transcriptIdentity != null) return 'entry:$transcriptIdentity';
  final interaction = interactionKey(message);
  if (interaction != null) return interaction;
  if (message.type == MessageType.toolCall &&
      message.toolUseId != null &&
      message.toolUseId!.isNotEmpty) {
    return 'tool:${message.toolUseId}';
  }
  return null;
}

/// Collapses only events with an authoritative transcript identity. This is
/// deliberately narrower than content deduplication: two identical assistant
/// replies remain two replies, while a retried run boundary or durable history
/// row can occupy only one transcript position.
List<ChatMessage> dedupeStableTranscriptMessages(
  Iterable<ChatMessage> messages,
) {
  final deduped = <ChatMessage>[];
  final indexByIdentity = <String, int>{};
  for (final message in messages) {
    final identity = _stableLiveKey(message);
    if (identity == null) {
      deduped.add(message);
      continue;
    }
    final existingIndex = indexByIdentity[identity];
    if (existingIndex == null) {
      indexByIdentity[identity] = deduped.length;
      deduped.add(message);
      continue;
    }
    final existing = deduped[existingIndex];
    if (message.revision >= existing.revision) {
      _mergeSnapshotStateIntoLive(message, existing);
      deduped[existingIndex] = message;
    } else {
      _mergeSnapshotStateIntoLive(existing, message);
    }
  }
  return deduped;
}

bool _isLiveTranscriptMessage(ChatMessage message) {
  if (message.sender == MessageSender.user) return false;
  return message.type == MessageType.toolCall ||
      message.type == MessageType.text ||
      message.type == MessageType.thinking ||
      message.type == MessageType.question ||
      message.type == MessageType.secureInput ||
      message.type == MessageType.browserSession;
}

bool _isExplicitlyActiveLiveMessage(ChatMessage message) {
  if (message.type == MessageType.question ||
      message.type == MessageType.secureInput) {
    return !message.answered;
  }
  if (message.type == MessageType.toolCall) return message.toolStreaming;
  if (message.type == MessageType.text ||
      message.type == MessageType.thinking) {
    return message.streamId != null && message.streamId!.isNotEmpty;
  }
  return false;
}

bool _messagesOverlap(ChatMessage live, ChatMessage snapshot) {
  final liveKey = _stableLiveKey(live);
  if (liveKey != null) return _stableLiveKey(snapshot) == liveKey;
  if (live.type == MessageType.text ||
      live.type == MessageType.thinking ||
      live.type == MessageType.skillInvocation) {
    return _textStreamsMatch(live, snapshot);
  }
  return false;
}

bool _textStreamsMatch(ChatMessage left, ChatMessage right) {
  if (left.sender != right.sender ||
      left.type != right.type ||
      left.parentToolUseId != right.parentToolUseId) {
    return false;
  }
  final leftUuid = left.uuid;
  final rightUuid = right.uuid;
  if (leftUuid != null &&
      leftUuid.isNotEmpty &&
      rightUuid != null &&
      rightUuid.isNotEmpty) {
    return leftUuid == rightUuid;
  }
  final leftText = left.textContent.trim();
  final rightText = right.textContent.trim();
  if (leftText.isEmpty || rightText.isEmpty) return false;
  return leftText == rightText ||
      leftText.startsWith(rightText) ||
      rightText.startsWith(leftText);
}

void _mergeSnapshotStateIntoLive(ChatMessage live, ChatMessage snapshot) {
  final snapshotIsNewer = snapshot.revision >= live.revision;
  live.entryId ??= snapshot.entryId;
  live.sessionSeq ??= snapshot.sessionSeq;
  if (snapshot.revision > live.revision) live.revision = snapshot.revision;
  if (live.type == MessageType.question ||
      live.type == MessageType.secureInput ||
      live.type == MessageType.elicitationUrl) {
    // Interaction completion is monotonic. A delayed pending frame must never
    // revive a card, and a newer history snapshot must carry its safe answer
    // metadata into the live object retained by reconciliation.
    if (snapshot.answered || snapshotIsNewer) {
      live.answered = live.answered || snapshot.answered;
      if (snapshot.answers != null &&
          (snapshotIsNewer || live.answers == null)) {
        live.answers = Map<String, String>.from(snapshot.answers!);
      }
      final snapshotStatus = snapshot.toolInput?['status'];
      const terminalStatuses = {'saved', 'cancelled', 'expired', 'interrupted'};
      if (snapshotStatus is String &&
          snapshotStatus.isNotEmpty &&
          (!live.answered || terminalStatuses.contains(snapshotStatus))) {
        live.toolInput?['status'] = snapshotStatus;
      }
    }
  }
  if (live.type == MessageType.toolCall) {
    if (live.toolName == 'SendFile' && live.toolInput != null) {
      final incoming = snapshot.toolInput;
      if (snapshotIsNewer &&
          incoming?['_file_id'] != null &&
          !(incoming!['_file_id'].toString().startsWith('fm_') &&
              live.toolInput!['_file_id']?.toString().startsWith('send_') ==
                  true)) {
        for (final key in const ['_file_id', '_file_name', '_file_size']) {
          if (incoming[key] != null) live.toolInput![key] = incoming[key];
        }
      } else {
        mergeSendFileTransportMetadata(live.toolInput!, incoming);
      }
    }
    final liveOutput = live.toolOutput ?? '';
    final snapshotOutput = snapshot.toolOutput ?? '';
    final snapshotHasNewerOutput =
        snapshotOutput.length > liveOutput.length &&
        (liveOutput.isEmpty || snapshotOutput.startsWith(liveOutput));
    if (snapshotHasNewerOutput) {
      live.toolOutput = snapshot.toolOutput;
    }
    live.toolStreaming = snapshotHasNewerOutput
        ? snapshot.toolStreaming
        : live.toolStreaming || snapshot.toolStreaming;
    live.parentToolUseId ??= snapshot.parentToolUseId;
    live.uuid ??= snapshot.uuid;
    live.triggerUserMessageUuid ??= snapshot.triggerUserMessageUuid;
    live.triggerUserMessageUuids ??= snapshot.triggerUserMessageUuids;
    return;
  }

  final liveText = live.textContent;
  final snapshotText = snapshot.textContent;
  if (snapshot.attachments.isNotEmpty) {
    live.attachments = snapshot.attachments;
  }
  if (snapshotText.length > liveText.length &&
      (liveText.isEmpty || snapshotText.startsWith(liveText))) {
    live.textContent = snapshotText;
  }
  if (live.type == MessageType.thinking) {
    if (snapshot.thinkingTokens > live.thinkingTokens) {
      live.thinkingTokens = snapshot.thinkingTokens;
    }
    if (snapshot.thinkingDurationMs > live.thinkingDurationMs) {
      live.thinkingDurationMs = snapshot.thinkingDurationMs;
    }
    if (snapshotIsNewer) live.toolStreaming = snapshot.toolStreaming;
  }
  live.parentToolUseId ??= snapshot.parentToolUseId;
  live.uuid ??= snapshot.uuid;
  live.streamId ??= snapshot.streamId;
  live.triggerUserMessageUuid ??= snapshot.triggerUserMessageUuid;
  live.triggerUserMessageUuids ??= snapshot.triggerUserMessageUuids;
}

/// Reconciles events received live around an initial/reconnect history
/// snapshot. The live object wins so active stream maps keep pointing at the
/// card already on screen, while any newer persisted content is folded into it.
List<ChatMessage> reconcileLiveTranscriptWithSnapshot(
  Iterable<ChatMessage> snapshotMessages,
  Iterable<ChatMessage> liveCandidates, {
  Set<String> protectedUserMessageIds = const <String>{},
}) {
  final reconciled = snapshotMessages.toList();
  final liveList = liveCandidates.toList();
  final indexByKey = <String, int>{};
  for (var i = 0; i < reconciled.length; i++) {
    final key = _stableLiveKey(reconciled[i]);
    if (key != null) indexByKey[key] = i;
  }
  final positionedSnapshotMessages = reconciled.where(
    (message) => message.sessionSeq != null,
  );
  final newestSnapshotSequence = positionedSnapshotMessages.isEmpty
      ? null
      : positionedSnapshotMessages
            .map((message) => message.sessionSeq!)
            .reduce((left, right) => left > right ? left : right);
  var newestLiveOverlap = -1;
  for (var i = 0; i < liveList.length; i++) {
    final key = _stableLiveKey(liveList[i]);
    final overlaps = key != null
        ? indexByKey.containsKey(key)
        : reconciled.any((snapshot) => _messagesOverlap(liveList[i], snapshot));
    if (overlaps) {
      newestLiveOverlap = i;
    }
  }

  for (var i = 0; i < liveList.length; i++) {
    final live = liveList[i];
    // A reconnect snapshot can be generated just before the current prompt is
    // persisted. Preserve user messages in the live tail after the newest
    // snapshot overlap so the UI cannot roll back to the previous prompt. A
    // bounded snapshot may have no overlap with an old cached window at all;
    // the server-assigned sequence still proves a live prompt is newer.
    final isUserPrompt =
        live.sender == MessageSender.user &&
        (live.type == MessageType.text ||
            live.type == MessageType.skillInvocation);
    final isProtectedUserPrompt =
        isUserPrompt && protectedUserMessageIds.contains(live.id);
    // A bounded initial response is not the complete transcript. A durable
    // cached row is not deleted merely because it is outside that window.
    final isDurableKnown =
        live.entryId != null &&
        live.entryId!.isNotEmpty &&
        live.sessionSeq != null;
    final isPositionedAfterSnapshot =
        newestSnapshotSequence != null &&
        live.sessionSeq != null &&
        live.sessionSeq! > newestSnapshotSequence;
    final isLiveUserTail =
        (isUserPrompt && isPositionedAfterSnapshot) ||
        (newestLiveOverlap >= 0 && i > newestLiveOverlap && isUserPrompt);
    if (!_isLiveTranscriptMessage(live) &&
        !isLiveUserTail &&
        !isProtectedUserPrompt &&
        !isDurableKnown) {
      continue;
    }
    final stableKey = _stableLiveKey(live);
    var matchIndex = -1;
    if (stableKey != null) {
      matchIndex = indexByKey[stableKey] ?? -1;
    } else if (live.type == MessageType.text ||
        live.type == MessageType.thinking ||
        live.type == MessageType.skillInvocation) {
      matchIndex = reconciled.lastIndexWhere(
        (snapshot) => _textStreamsMatch(live, snapshot),
      );
    }

    if (matchIndex >= 0) {
      final previousKey = _stableLiveKey(reconciled[matchIndex]);
      _mergeSnapshotStateIntoLive(live, reconciled[matchIndex]);
      reconciled[matchIndex] = live;
      final mergedKey = _stableLiveKey(live);
      if (previousKey != mergedKey &&
          previousKey != null &&
          indexByKey[previousKey] == matchIndex) {
        indexByKey.remove(previousKey);
        // Legacy text matching can replace a keyed row with a different
        // identity. Only that rare case needs to search for an earlier copy.
        final earlier = reconciled.lastIndexWhere(
          (message) => _stableLiveKey(message) == previousKey,
        );
        if (earlier >= 0) indexByKey[previousKey] = earlier;
      }
      if (mergedKey != null && (indexByKey[mergedKey] ?? -1) <= matchIndex) {
        indexByKey[mergedKey] = matchIndex;
      }
      continue;
    }
    // A reconnect snapshot is a sliding tail page. Entries that were visible
    // before reconnect but fell off the front of the new page are older, not
    // live-missing; appending them here moves old tool cards to the bottom.
    // Only preserve the unmatched tail after the newest overlap. If the two
    // pages do not overlap at all, preserve only objects that are explicitly
    // still live (stream ID, active tool, or pending interaction).
    final belongsToUnmatchedLiveTail = newestLiveOverlap >= 0
        ? i > newestLiveOverlap
        : reconciled.isEmpty || _isExplicitlyActiveLiveMessage(live);
    if (!belongsToUnmatchedLiveTail &&
        !isPositionedAfterSnapshot &&
        !isLiveUserTail &&
        !isProtectedUserPrompt &&
        !isDurableKnown) {
      continue;
    }
    if ((live.type == MessageType.question ||
            live.type == MessageType.secureInput) &&
        live.answered) {
      continue;
    }
    reconciled.add(live);
    if (stableKey != null) indexByKey[stableKey] = reconciled.length - 1;
  }
  return reconciled;
}

/// Applies one transcript view page (server repo: docs/sync-views.md).
///
/// The page is exact from [fromSeq] to its newest row: a visible row in that
/// range that the page lacks was removed on the server. Rows before [fromSeq]
/// belong to older pages the user loaded and stay. Visible messages newer than
/// the page, or without a server position, are drafts (live stream cards,
/// pending prompts, local cards) and keep their place until a row covers them.
///
/// A row that matches a visible message reuses the visible object when it is
/// unchanged or still streaming, so widget state and stream maps survive.
List<ChatMessage> reconcileViewTranscript(
  List<ChatMessage> page,
  List<ChatMessage> visible, {
  required int fromSeq,
}) {
  final lastSeq = page
      .map((message) => message.sessionSeq ?? 0)
      .fold(fromSeq - 1, (left, right) => left > right ? left : right);
  // One history entry can become several cards (a prompt and its notices),
  // so an identity holds a list and a match also needs the same kind.
  final byIdentity = <String, List<ChatMessage>>{};
  for (final message in visible) {
    if (transcriptMessageIdentity(message) case final String key) {
      (byIdentity[key] ??= []).add(message);
    }
  }
  final unpositioned = visible.where((m) => m.sessionSeq == null).toList();
  // Visible message -> the message that now shows it.
  final shownAs = Map<ChatMessage, ChatMessage>.identity();

  final rows = <ChatMessage>[];
  for (final row in page) {
    final prior =
        byIdentity[transcriptMessageIdentity(row) ?? '']
            ?.where(
              (m) =>
                  !shownAs.containsKey(m) &&
                  m.type == row.type &&
                  m.sender == row.sender,
            )
            .firstOrNull ??
        unpositioned
            .where((m) => !shownAs.containsKey(m) && _isDraftOfRow(m, row))
            .firstOrNull;
    if (prior == null) {
      rows.add(row);
      continue;
    }
    final keepPrior =
        prior.sessionSeq == null ||
        prior.revision >= row.revision ||
        _isExplicitlyActiveLiveMessage(prior);
    if (keepPrior) {
      _mergeSnapshotStateIntoLive(prior, row);
      prior.entryId = row.entryId;
      prior.sessionSeq = row.sessionSeq;
      prior.clientMessageId ??= row.clientMessageId;
    }
    final shown = keepPrior ? prior : row;
    shownAs[prior] = shown;
    rows.add(shown);
  }

  final positioned = <ChatMessage>[
    for (final message in visible)
      if (message.sessionSeq != null &&
          !shownAs.containsKey(message) &&
          (message.sessionSeq! < fromSeq || message.sessionSeq! > lastSeq))
        message,
    ...rows,
  ];
  final ordered = orderByTranscriptPosition(positioned);
  final kept = Set<ChatMessage>.identity()..addAll(ordered);

  // Unpositioned drafts follow the visible message they followed before.
  final draftsAfter = Map<ChatMessage?, List<ChatMessage>>.identity();
  ChatMessage? anchor;
  for (final message in visible) {
    if (message.sessionSeq == null && !shownAs.containsKey(message)) {
      (draftsAfter[anchor] ??= []).add(message);
      continue;
    }
    final shown = shownAs[message] ?? message;
    if (kept.contains(shown)) anchor = shown;
  }
  final result = <ChatMessage>[];
  for (final message in ordered) {
    result.add(message);
    if (draftsAfter.remove(message) case final List<ChatMessage> drafts) {
      result.addAll(drafts);
    }
  }
  for (final drafts in draftsAfter.values) {
    result.addAll(drafts);
  }
  return result;
}

/// Whether an unpositioned live or local message is the draft of [row].
bool _isDraftOfRow(ChatMessage draft, ChatMessage row) {
  if (row.clientMessageId != null && row.clientMessageId == draft.id) {
    return true;
  }
  if (draft.type != row.type || draft.sender != row.sender) return false;
  if (draft.type == MessageType.runBoundary) {
    return draft.toolUseId != null && draft.toolUseId == row.toolUseId;
  }
  final interaction = interactionKey(draft);
  if (interaction != null) return interaction == interactionKey(row);
  if (draft.type == MessageType.toolCall) {
    return draft.toolUseId != null && draft.toolUseId == row.toolUseId;
  }
  if (draft.sender == MessageSender.user) return false;
  return _textStreamsMatch(draft, row);
}

/// Merges each stored prompt row into the local bubble it was sent from.
///
/// A user row carries the local message ID of its prompt as
/// `clientMessageId`. When that bubble is still in the list, it takes the
/// row's position and the row is dropped, so one prompt is never shown twice
/// when its row arrives before (or without) the live acknowledgement.
List<ChatMessage> adoptPromptRows(List<ChatMessage> messages) {
  final byId = <String, ChatMessage>{
    for (final message in messages)
      if (message.sender == MessageSender.user) message.id: message,
  };
  final rows = Set<ChatMessage>.identity();
  for (final row in messages) {
    final local = byId.remove(row.clientMessageId ?? '');
    if (local == null || identical(local, row)) continue;
    local.entryId = row.entryId;
    local.sessionSeq = row.sessionSeq;
    if (row.revision > local.revision) local.revision = row.revision;
    local.uuid ??= row.uuid;
    local.clientMessageId = row.clientMessageId;
    rows.add(row);
  }
  if (rows.isEmpty) return messages;
  return [
    for (final message in messages)
      if (!rows.contains(message)) message,
  ];
}
