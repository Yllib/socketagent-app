import '../models/message.dart';
import '../models/server_config.dart';
import 'package:app/platform/off_main.dart';

/// Parses a server's session rows off the main isolate, newest first.
Future<List<Session>> loadSessionList(
  List<dynamic> entries, {
  ServerConfig? server,
  String? serverId,
  Map<String, SessionRunStats?> previousRunStats = const {},
  bool cached = false,
}) async {
  final sessions = await _parseSessionRows(
    entries.whereType<Map<dynamic, dynamic>>().toList(),
    server: server,
    serverId: serverId,
    previousRunStats: previousRunStats,
    cached: cached,
  );
  return sessions..sort((a, b) => b.lastActive.compareTo(a.lastActive));
}

/// One [Session] per row, in row order.
Future<List<Session>> _parseSessionRows(
  List<Map<dynamic, dynamic>> rows, {
  ServerConfig? server,
  String? serverId,
  Map<String, SessionRunStats?> previousRunStats = const {},
  bool cached = false,
}) => runOffMain(
  () => [
    for (final row in rows)
      () {
        final session =
            Session.fromJson(
              Map<String, dynamic>.from(row),
              previousRunStats: previousRunStats[row['id']],
            ).withServer(
              serverId: serverId ?? server?.id ?? '',
              serverName: server?.name ?? '',
              serverColor: server?.colorValue,
            );
        return cached
            ? session.copyWith(running: false, subagents: const [])
            : session;
      }(),
  ],
);

/// Loads one server's session list and keeps the [Session] of every row that
/// did not change, so an update gives new objects only for the chats it
/// touched. The session list rebuilds a row when its Session object changes,
/// which makes this the difference between rebuilding one row and all of
/// them.
///
/// A row counts as unchanged when it is the same map as last time. ViewSync
/// keeps an unchanged row's map across updates and replaces a changed one.
/// A server that sends the whole list each time gives all new maps, and every
/// row is parsed as before.
class SessionListMemo {
  final _parsed = <String, ({Map<dynamic, dynamic> row, Session session})>{};

  /// The same list [loadSessionList] returns for these arguments.
  Future<List<Session>> load(
    List<dynamic> entries, {
    ServerConfig? server,
    String? serverId,
    Map<String, SessionRunStats?> previousRunStats = const {},
  }) async {
    final rows = entries.whereType<Map<dynamic, dynamic>>().toList();
    final sessions = <Session?>[
      for (final row in rows) _kept(row, server, previousRunStats),
    ];
    final changed = [
      for (final (i, row) in rows.indexed)
        if (sessions[i] == null) row,
    ];
    if (changed.isNotEmpty) {
      final parsed = await _parseSessionRows(
        changed,
        server: server,
        serverId: serverId,
        previousRunStats: {
          for (final row in changed)
            if (row['id'] case final String id) id: previousRunStats[id],
        },
      );
      var next = 0;
      for (var i = 0; i < sessions.length; i++) {
        sessions[i] ??= parsed[next++];
      }
    }
    final loaded = sessions.nonNulls.toList();
    _parsed
      ..clear()
      ..addEntries([
        for (final (i, session) in loaded.indexed)
          MapEntry(session.id, (row: rows[i], session: session)),
      ]);
    return loaded..sort((a, b) => b.lastActive.compareTo(a.lastActive));
  }

  /// The Session parsed from [row] last time, when parsing it again would
  /// give an equal one: the row is the same map, the computer's label has not
  /// changed, and the run history a parse carries over from the current
  /// session is the history this Session already has.
  Session? _kept(
    Map<dynamic, dynamic> row,
    ServerConfig? server,
    Map<String, SessionRunStats?> previousRunStats,
  ) {
    final held = _parsed[row['id']];
    if (held == null || !identical(held.row, row)) return null;
    final session = held.session;
    if (session.serverName != (server?.name ?? '') ||
        session.serverColor != server?.colorValue ||
        !identical(previousRunStats[session.id], session.runStats)) {
      return null;
    }
    return session;
  }
}
