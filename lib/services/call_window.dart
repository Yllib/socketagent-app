import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:app/platform/app_platform.dart';

/// The Android side of an agent call: showing it over the lock screen and
/// keeping the microphone while the screen is off. MainActivity.kt holds the
/// lock screen part, CallService.kt the microphone.
class CallWindow {
  const CallWindow();

  static const _channel = MethodChannel('com.socketagent.app/intent');

  /// The call is drawn, so the black cover over the app can go.
  Future<void> shown() => _invoke('callShown');

  /// No call is on screen. A locked phone goes back to its lock screen.
  Future<void> ended() => _invoke('callEnded');

  /// Sends the app to the background, for a call declined from another app.
  Future<void> leaveApp() => _invoke('leaveApp');

  Future<void> holdMicrophone(String agent) =>
      _invoke('startCallService', {'agent': agent});

  Future<void> releaseMicrophone() => _invoke('stopCallService');

  Future<void> _invoke(String method, [Object? arguments]) async {
    if (AppPlatform.isWeb || !AppPlatform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException catch (error) {
      debugPrint('[Call] $method failed: ${error.message}');
    } on MissingPluginException {
      // Tests and secondary engines have no activity.
    }
  }
}
