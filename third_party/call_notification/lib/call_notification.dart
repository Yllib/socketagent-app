import 'package:flutter/services.dart';

/// Shows Android's incoming call notification. See README.md.
class CallNotification {
  const CallNotification();

  static const _channel = MethodChannel(
    'com.socketagent.app/call_notification',
  );

  /// Rings on [channelId], which must exist. False when Android won't show it,
  /// for example because notifications are off.
  ///
  /// [keepPopup] shows the pop-up again every two seconds while it rings, since
  /// Android drops it for good once the notification drawer opens.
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
    required bool keepPopup,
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
        'keepPopup': keepPopup,
      }) ??
      false;

  /// Whether a call can take over a locked or dark screen. From Android 14 the
  /// user can turn this off, and Google Play installs start with it off. The
  /// call then shows as a notification.
  Future<bool> canFillScreen() async =>
      await _channel.invokeMethod<bool>('canFillScreen') ?? true;

  /// Opens the Android setting behind [canFillScreen]. Android 14 and later.
  Future<void> openFillScreenSettings() =>
      _channel.invokeMethod('openFillScreenSettings');

  /// Removes the notification and stops bringing it back.
  Future<void> stop(int id) => _channel.invokeMethod('stop', {'id': id});
}
