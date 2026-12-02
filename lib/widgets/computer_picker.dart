import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../models/message.dart';
import '../models/server_config.dart';
import '../services/chat_provider.dart';
import '../services/websocket_service.dart' show ConnectionStatus;
import '../util/format.dart';
import 'adaptive_action_sheet.dart';

/// When each computer's most recently active session was last active.
Map<String, DateTime> lastSessionByComputer(Iterable<Session> sessions) {
  final lastUsed = <String, DateTime>{};
  for (final session in sessions) {
    final known = lastUsed[session.serverId];
    if (known == null || session.lastActive.isAfter(known)) {
      lastUsed[session.serverId] = session.lastActive;
    }
  }
  return lastUsed;
}

/// [configs] ordered by [lastUsed], newest first. Computers with no sessions
/// keep their saved order, after the rest.
List<ServerConfig> computersByRecentUse(
  List<ServerConfig> configs,
  Map<String, DateTime> lastUsed,
) {
  final order = {for (final (i, c) in configs.indexed) c.id: i};
  return [...configs]..sort((a, b) {
    final aUsed = lastUsed[a.id];
    final bUsed = lastUsed[b.id];
    if (aUsed != null && bUsed != null) return bUsed.compareTo(aUsed);
    if (aUsed != null) return -1;
    if (bUsed != null) return 1;
    return order[a.id]!.compareTo(order[b.id]!);
  });
}

/// Asks which computer a new or resumed session is on, listing every saved
/// computer by most recent use. Offline computers show but can't be picked.
/// Returns the chosen computer's ID, or null when cancelled.
Future<String?> pickComputer(
  BuildContext context,
  ChatProvider provider, {
  required String title,
}) {
  final lastUsed = lastSessionByComputer(provider.sessions);
  final palette = context.palette;
  return showAdaptiveActionSheet<String>(
    context: context,
    title: title,
    sections: [
      AdaptiveSheetSection([
        for (final config in computersByRecentUse(
          provider.serverConfigs,
          lastUsed,
        ))
          () {
            final online =
                provider.connMgr.statusOf(config.id) ==
                ConnectionStatus.connected;
            final used = lastUsed[config.id];
            return AdaptiveSheetAction<String>(
              value: config.id,
              label: config.name,
              subtitle: !online
                  ? 'Offline'
                  : used == null
                  ? 'No sessions yet'
                  : 'Last session ${formatTimeAgo(used)}',
              icon: Icons.computer,
              iconColor: online ? palette.success : Colors.grey,
              enabled: online,
            );
          }(),
      ]),
    ],
  );
}
