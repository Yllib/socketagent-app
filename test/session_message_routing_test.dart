import 'package:flutter_test/flutter_test.dart';
import 'package:app/models/session_message_routing.dart';

void main() {
  test('routes a message only to its active session and server', () {
    expect(
      sessionMessageBelongsToActiveChat(
        messageSessionId: 'session-b',
        messageServerId: 'server-1',
        activeSessionId: 'session-b',
        activeServerId: 'server-1',
      ),
      isTrue,
    );
    expect(
      sessionMessageBelongsToActiveChat(
        messageSessionId: 'session-a',
        messageServerId: 'server-1',
        activeSessionId: 'session-b',
        activeServerId: 'server-1',
      ),
      isFalse,
    );
    expect(
      sessionMessageBelongsToActiveChat(
        messageSessionId: 'session-b',
        messageServerId: 'server-2',
        activeSessionId: 'session-b',
        activeServerId: 'server-1',
      ),
      isFalse,
    );
  });

  test('allows an untagged transport for the active session', () {
    expect(
      sessionMessageBelongsToActiveChat(
        messageSessionId: 'session-b',
        messageServerId: null,
        activeSessionId: 'session-b',
        activeServerId: 'server-1',
      ),
      isTrue,
    );
  });

  test('a new chat takes only its own session announcement', () {
    // The reply to new_session carries no ID.
    expect(
      sessionCreatedBelongsToNewChat(
        sessionId: '',
        replacesSessionId: null,
        firstMessageSubmitted: false,
      ),
      isTrue,
    );
    // Another chat starts a turn while the user is still typing.
    expect(
      sessionCreatedBelongsToNewChat(
        sessionId: 'other-chat',
        replacesSessionId: null,
        firstMessageSubmitted: false,
      ),
      isFalse,
    );
    // The first message went out and its session got an ID.
    expect(
      sessionCreatedBelongsToNewChat(
        sessionId: 'new-chat',
        replacesSessionId: null,
        firstMessageSubmitted: true,
      ),
      isTrue,
    );
    // Another chat changed its ID; a new chat replaces nothing.
    expect(
      sessionCreatedBelongsToNewChat(
        sessionId: 'other-chat-2',
        replacesSessionId: 'other-chat',
        firstMessageSubmitted: true,
      ),
      isFalse,
    );
  });
}
