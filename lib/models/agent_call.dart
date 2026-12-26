import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../services/notification_service.dart';

/// Action IDs on the ringing notification. Both bring the app forward, where
/// the answer goes over the connection to the computer.
const callAnswerActionId = 'call_answer';
const callDeclineActionId = 'call_decline';

/// A call an agent placed with CallUser. The computer reports the open one as
/// `agentCall` in `status_sync`, and rings phones that aren't connected with an
/// `agent_call` push.
class AgentCall {
  const AgentCall({
    required this.serverId,
    required this.callId,
    required this.sessionId,
    required this.agent,
    this.project = '',
    this.backend = '',
    this.reason = '',
    this.urgent = false,
    this.live = false,
    this.expiresAt,
  });

  /// MainActivity looks for this prefix to show the call over the lock screen.
  static const payloadPrefix = 'agent_call:';

  final String serverId;
  final String callId;
  final String sessionId;

  /// The name of the session that is calling.
  final String agent;
  final String project;
  final String backend;
  final String reason;
  final bool urgent;

  /// Some device has answered.
  final bool live;
  final DateTime? expiresAt;

  bool get expired => expiresAt?.isBefore(DateTime.now()) ?? false;

  /// "Claude, socketagent": who is calling, below the session's name.
  String get source {
    final name = switch (backend) {
      'claude' => 'Claude',
      'codex' => 'Codex',
      'gemini' => 'Gemini',
      _ => '',
    };
    return [name, project].where((part) => part.isNotEmpty).join(', ');
  }

  int get notificationId =>
      NotificationService.stableId('agent_call:$serverId:$callId');

  static AgentCall? fromStatus(Object? value, String serverId) {
    if (value is! Map) return null;
    return _read(value, serverId, live: value['state'] == 'live');
  }

  static AgentCall? fromPushData(Map<String, dynamic> data) {
    if (data['kind'] != 'agent_call') return null;
    return _read({
      ...data,
      'reason': data['body'],
    }, data['serverId']?.toString() ?? '');
  }

  static AgentCall? _read(
    Map<Object?, Object?> value,
    String serverId, {
    bool live = false,
  }) {
    String text(String key) => value[key]?.toString().trim() ?? '';
    final callId = text('callId');
    if (serverId.isEmpty || callId.isEmpty) return null;
    return AgentCall(
      serverId: serverId,
      callId: callId,
      sessionId: text('sessionId'),
      agent: text('agent').isEmpty ? 'SocketAgent' : text('agent'),
      project: text('project'),
      backend: text('backend'),
      reason: text('reason'),
      urgent: text('urgent') == 'true',
      live: live,
      expiresAt: DateTime.tryParse(text('expiresAt')),
    );
  }

  static AgentCall? parse(String payload) {
    if (!payload.startsWith(payloadPrefix)) return null;
    try {
      final query = Uri.splitQueryString(
        payload.substring(payloadPrefix.length),
      );
      return _read(query, query['serverId'] ?? '');
    } on FormatException {
      return null;
    }
  }

  String encode() {
    final query = Uri(
      queryParameters: {
        'serverId': serverId,
        'callId': callId,
        'sessionId': sessionId,
        'agent': agent,
        'project': project,
        'backend': backend,
        'reason': reason,
        'urgent': '$urgent',
        'expiresAt': ?expiresAt?.toUtc().toIso8601String(),
      },
    ).query;
    return '$payloadPrefix$query';
  }
}

const agentCallActions = [
  AndroidNotificationAction(
    callAnswerActionId,
    'Answer',
    showsUserInterface: true,
    cancelNotification: true,
  ),
  AndroidNotificationAction(
    callDeclineActionId,
    'Decline',
    showsUserInterface: true,
    cancelNotification: true,
  ),
];
