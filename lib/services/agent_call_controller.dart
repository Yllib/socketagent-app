import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/agent_call.dart';
import 'call_window.dart';
import 'codex_realtime_service.dart';

/// Follows the calls agents place with CallUser: which one is ringing here,
/// and the one this device answered. The microphone opens in [answer] and
/// nowhere else.
class AgentCallController extends ChangeNotifier {
  AgentCallController({
    required this.realtime,
    required Future<bool> Function(String serverId) connect,
    required bool Function(String serverId, Map<String, Object?> message) send,
    required Future<bool> Function(AgentCall call, {required bool popup}) ring,
    required void Function(AgentCall call) stopRinging,
    CallWindow window = const CallWindow(),
  }) : _connect = connect,
       _send = send,
       _ring = ring,
       _stopRinging = stopRinging,
       _window = window {
    realtime.addListener(_onRealtime);
  }

  final CodexRealtimeService realtime;

  /// Connects to a computer if needed. False when it can't be reached.
  final Future<bool> Function(String serverId) _connect;
  final bool Function(String serverId, Map<String, Object?> message) _send;

  /// Shows or removes the ringing notification. With `popup` it stays a pop-up
  /// over other apps while it rings. Showing it returns whether it is one the
  /// user can answer, which makes a call screen here unneeded.
  final Future<bool> Function(AgentCall call, {required bool popup}) _ring;
  final void Function(AgentCall call) _stopRinging;
  final CallWindow _window;

  AgentCall? _ringing;
  AgentCall? _active;
  bool _inPopup = false;
  bool _connecting = false;
  String? _error;
  Timer? _expiry;

  /// Calls this device is finished with. A late push or status can still name one.
  final _done = <String>{};

  /// The call ringing on this device.
  AgentCall? get ringing => _ringing;

  /// The ringing call shows in Android's pop-up, as while the phone is in use.
  bool get inPopup => _ringing != null && _inPopup;

  /// The call this device answered. It stays until [close] so the user sees
  /// how it ended.
  AgentCall? get active => _active;

  /// Answered, and still reaching the computer.
  bool get connecting => _connecting;

  /// Why the call could not be answered.
  String? get error => _error;
  bool get visible => _ringing != null || _active != null;

  /// Whether a call is on the app's own screen.
  bool get onScreen => visible && !inPopup;

  /// The answered call has ended or failed, and only its screen is left.
  bool get _over =>
      _active != null &&
      (_error != null || (realtime.agentCall == _active && !realtime.isLive));

  /// Whether the socket has to stay open for a call.
  bool get needsConnection =>
      _ringing != null || _connecting || (_active != null && realtime.isLive);

  /// The computer's word on its open call. Null when it has none.
  void onStatus(String serverId, AgentCall? call) {
    final active = _active;
    if (active != null && active.serverId == serverId && !_over) {
      if (call?.callId != active.callId && !_connecting && realtime.isLive) {
        // The computer restarted or dropped the call without telling us.
        unawaited(realtime.stop());
      }
      return;
    }
    final ringing = _ringing;
    if (ringing != null &&
        ringing.serverId == serverId &&
        (call == null || call.callId != ringing.callId || call.live)) {
      _finishRinging();
    }
    if (call != null && !call.live) present(call);
  }

  /// Rings here, from the socket or a push. [opened] means the user tapped the
  /// pop-up, or Android opened the app because the phone was locked or off, and
  /// brings up the call screen.
  void present(AgentCall call, {bool opened = false}) {
    if (_done.contains(call.callId) || call.expired) {
      if (!visible) unawaited(_window.ended());
      return;
    }
    if (_over) {
      _active = null;
      _error = null;
    }
    // One call at a time: the first one here keeps the screen.
    if (visible && _ringing?.callId != call.callId) {
      unawaited(_window.shown());
      return;
    }
    final isNew = _ringing == null;
    _ringing = call;
    if (!isNew) {
      if (opened && _inPopup) {
        _inPopup = false;
        unawaited(_ring(call, popup: false));
        notifyListeners();
      } else if (!_inPopup) {
        unawaited(_window.shown());
      }
      return;
    }
    // Nothing shows here until it is known whether a pop-up does.
    _inPopup = !opened;
    unawaited(_ringOut(call));
    final expiresAt = call.expiresAt;
    if (expiresAt != null) {
      _expiry = Timer(expiresAt.difference(DateTime.now()), _finishRinging);
    }
    notifyListeners();
  }

  Future<void> _ringOut(AgentCall call) async {
    final popup = await _ring(call, popup: _inPopup);
    if (popup || !_inPopup || _ringing != call) return;
    _inPopup = false;
    notifyListeners();
  }

  Future<void> answer([AgentCall? tapped]) async {
    final call = tapped ?? _ringing;
    if (call == null || _active != null || _done.contains(call.callId)) return;
    _expiry?.cancel();
    _done.add(call.callId);
    _ringing = null;
    _active = call;
    _connecting = true;
    _error = null;
    _stopRinging(call);
    notifyListeners();
    final connected = await _connect(call.serverId);
    if (_active != call) return;
    _connecting = false;
    if (!connected) {
      _error = 'Could not reach the computer';
      notifyListeners();
      return;
    }
    notifyListeners();
    await realtime.stop();
    if (_active != call) return;
    await realtime.start(sessionId: call.sessionId, agentCall: call);
  }

  Future<void> decline([AgentCall? tapped]) async {
    final call = tapped ?? _ringing;
    if (call == null || !_done.add(call.callId)) return;
    if (_ringing?.callId == call.callId) {
      _finishRinging();
    } else {
      _stopRinging(call);
      if (!visible) unawaited(_window.ended());
    }
    if (await _connect(call.serverId)) {
      _send(call.serverId, {
        'type': 'agent_call_decline',
        'callId': call.callId,
      });
    }
  }

  /// Hangs up if the call is still running, and leaves the call screen.
  Future<void> close() async {
    if (_active == null) return;
    _active = null;
    _connecting = false;
    _error = null;
    notifyListeners();
    unawaited(_window.ended());
    await realtime.stop();
  }

  void _finishRinging() {
    final call = _ringing;
    if (call == null) return;
    _expiry?.cancel();
    _done.add(call.callId);
    _ringing = null;
    _stopRinging(call);
    unawaited(_window.ended());
    notifyListeners();
  }

  bool _holdingMicrophone = false;
  void _onRealtime() {
    final call = _active;
    // Android refuses the hold before the user has allowed the microphone.
    final hold =
        call != null && realtime.agentCall == call && realtime.microphoneOpen;
    if (hold == _holdingMicrophone) return;
    _holdingMicrophone = hold;
    unawaited(
      hold ? _window.holdMicrophone(call.agent) : _window.releaseMicrophone(),
    );
    notifyListeners();
  }

  @override
  void dispose() {
    _expiry?.cancel();
    _ringing = null;
    realtime.removeListener(_onRealtime);
    super.dispose();
  }
}
