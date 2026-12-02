import 'package:app/models/message.dart';
import 'package:app/widgets/computer_picker.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_computers.dart';

Session _session(String serverId, DateTime lastActive) => Session(
  id: '$serverId-${lastActive.millisecondsSinceEpoch}',
  title: '',
  cwd: '',
  createdAt: lastActive,
  lastActive: lastActive,
  messagePreview: '',
  serverId: serverId,
);

void main() {
  test(
    'computers sort by their latest session, and ones without sessions keep their saved order last',
    () {
      final configs = [
        fakeConfig('desk', 'Desktop'),
        fakeConfig('nas', 'NAS'),
        fakeConfig('surface', 'Surface'),
        fakeConfig('mac', 'Mac mini'),
      ];
      final lastUsed = lastSessionByComputer([
        _session('desk', DateTime(2026, 12, 1, 9)),
        _session('surface', DateTime(2026, 11, 20)),
        _session('surface', DateTime(2026, 12, 1, 13)),
        _session('gone', DateTime(2026, 12, 2)),
      ]);
      expect(lastUsed['surface'], DateTime(2026, 12, 1, 13));
      expect(computersByRecentUse(configs, lastUsed).map((c) => c.id), [
        'surface',
        'desk',
        'nas',
        'mac',
      ]);
    },
  );
}
