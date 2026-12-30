import 'dart:async';

/// What this device's connection to one computer did lately: dials, closes,
/// route changes, trips to the background. Kept in memory and sent to that
/// computer alone, which prints it in its own log, so a slow connect can be
/// read from both ends. Entries name routes and timings, never addresses.
class ConnectionLog {
  ConnectionLog({required this.ready, required this.send}) {
    add('log started');
  }

  static const _maxEntries = 200;

  /// Whether the computer is connected and takes these entries.
  final bool Function() ready;

  /// Sends a batch, and says whether it went out.
  final bool Function(List<Map<String, Object>> entries) send;

  final List<Map<String, Object>> _entries = [];
  Timer? _timer;

  void add(String event) {
    _entries.add({'at': DateTime.now().millisecondsSinceEpoch, 'event': event});
    if (_entries.length > _maxEntries) _entries.removeAt(0);
    // Entries made while the computer is away wait for the next one made
    // while it is connected, which each connect brings.
    if (_timer == null && ready()) {
      _timer = Timer(const Duration(seconds: 3), _flush);
    }
  }

  void _flush() {
    _timer = null;
    if (_entries.isEmpty || !ready()) return;
    if (send(List.of(_entries))) _entries.clear();
  }

  void dispose() => _timer?.cancel();
}
