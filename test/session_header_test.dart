import 'package:app/services/session_chat.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a transcript header reads settings, mode and the context meter', () {
    final header = SessionHeader.fromJson({
      'backend': 'claude',
      'model': 'claude-opus-5-5',
      'effort': 'high',
      'thinking': {'type': 'disabled'},
      'permissionMode': 'plan',
      'lastUsage': {'inputTokens': 1000, 'cacheReadTokens': 99000},
      'lastContextUsage': {
        'maxTokens': 200000,
        'autoCompactThreshold': 167000,
        'isAutoCompactEnabled': true,
      },
    });
    expect(header.thinkingOff, isTrue);
    expect(header.permissionMode, 'plan');
    final meter = header.meter!;
    expect(meter.usedTokens, 100000);
    expect(meter.limit, 167000);

    // Auto-compact off: the window is the limit.
    final off = SessionHeader.fromJson({
      'backend': 'claude',
      'claudeAutoCompact': false,
      'lastUsage': {'inputTokens': 50000, 'contextWindow': 200000},
      'lastContextUsage': {
        'maxTokens': 200000,
        'autoCompactThreshold': 167000,
        'isAutoCompactEnabled': true,
      },
    });
    expect(off.meter!.limit, 200000);
    expect(const SessionHeader().meter, isNull);
  });
}
