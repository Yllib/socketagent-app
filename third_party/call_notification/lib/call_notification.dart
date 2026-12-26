import 'package:flutter/services.dart';

/// Shows Android's incoming call notification. See README.md.
class CallNotification {
  const CallNotification();

  static const _channel = MethodChannel('com.socketagent.app/call_notification');

  /// Rings on [channelId], which must exist. False when Android won't show it,
  /// for example because notifications are off.
  Future<bool> show({
    required int id,
    required String channelId,
    required String caller,
    required String text,
    required String source,
    required String payload,
    required String answerActionId,
    required String declineActionId,
    required int timeoutMs,
  }) async =>
      await _channel.invokeMethod<bool>('show', {
        'id': id,
        'channelId': channelId,
        'caller': caller,
        'text': text,
        'source': source,
        'payload': payload,
        'answerActionId': answerActionId,
        'declineActionId': declineActionId,
        'timeoutMs': timeoutMs,
      }) ??
      false;
}
