bool sessionMessageBelongsToActiveChat({
  required String? messageSessionId,
  required String? messageServerId,
  required String? activeSessionId,
  required String? activeServerId,
}) {
  if (messageSessionId == null ||
      messageSessionId.isEmpty ||
      activeSessionId == null ||
      activeSessionId.isEmpty ||
      messageSessionId != activeSessionId) {
    return false;
  }
  return messageServerId == null ||
      messageServerId.isEmpty ||
      activeServerId == null ||
      activeServerId.isEmpty ||
      messageServerId == activeServerId;
}

/// Whether a `session_created` gives a chat that has no ID yet its ID.
///
/// Every session this connection has opened keeps sending to it, and a
/// session can announce itself again when it starts a later turn. A new chat
/// takes the server's empty-ID reply to `new_session`. Once its first message
/// has been submitted it also takes the ID of a session that replaces no
/// other. Any other announcement is another chat starting a turn, and
/// adopting it would move the user out of the chat they are writing in.
bool sessionCreatedBelongsToNewChat({
  required String? sessionId,
  required String? replacesSessionId,
  required bool firstMessageSubmitted,
}) {
  if (sessionId == null || sessionId.isEmpty) return true;
  if (replacesSessionId != null && replacesSessionId.isNotEmpty) return false;
  return firstMessageSubmitted;
}
