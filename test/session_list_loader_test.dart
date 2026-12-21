import 'dart:async';
import 'package:app/models/message.dart';
import 'package:app/models/server_config.dart';
import 'package:app/services/session_list_loader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'large lists prepare off the calling isolate and retain server identity',
    () async {
      final entries = List.generate(
        5000,
        (i) => <String, dynamic>{
          'id': 'session-$i',
          'title': 'Thread $i',
          'createdAt': '2026-09-01T00:00:00Z',
          'lastActive': DateTime.utc(
            2026,
            9,
            1,
          ).add(Duration(seconds: i)).toIso8601String(),
          'running': true,
          'backend': 'codex',
        },
      );
      var eventLoopRan = false;
      Timer.run(() => eventLoopRan = true);
      final sessions = await loadSessionList(
        entries,
        server: ServerConfig(
          id: 'server',
          name: 'Computer',
          host: 'localhost',
          port: 8085,
          token: '',
          colorValue: 123,
        ),
        cached: true,
      );
      expect(eventLoopRan, isTrue);
      expect(sessions, hasLength(5000));
      expect(sessions.first.id, 'session-4999');
      expect(sessions.last.id, 'session-0');
      expect(
        sessions.every(
          (session) =>
              session.serverId == 'server' &&
              session.serverName == 'Computer' &&
              session.serverColor == 123 &&
              !session.running,
        ),
        isTrue,
      );
    },
  );

  test(
    'compact live statistics preserve previously loaded run history',
    () async {
      final previous = SessionRunStats.fromJson({
        'completedCount': 1,
        'recentRuns': [
          {'runId': 'run-one', 'durationMs': 1200},
        ],
      });
      final sessions = await loadSessionList(
        [
          {
            'id': 'thread',
            'running': true,
            'runStats': {'completedCount': 2},
          },
        ],
        previousRunStats: {'thread': previous},
      );
      expect(sessions.single.running, isTrue);
      expect(sessions.single.runStats?.completedCount, 2);
      expect(sessions.single.runStats?.recentRuns.single.durationMs, 1200);
    },
  );

  group('SessionListMemo', () {
    ServerConfig server({String name = 'Computer'}) => ServerConfig(
      id: 'server',
      name: name,
      host: 'localhost',
      port: 8085,
      token: '',
    );
    Map<String, dynamic> row(String id, int minute, {String title = 'Chat'}) =>
        {
          'id': id,
          'title': title,
          'lastActive': DateTime.utc(2026, 9, 1, 0, minute).toIso8601String(),
          'runStats': {'completedCount': 1},
        };
    Map<String, SessionRunStats?> statsOf(List<Session> sessions) => {
      for (final session in sessions) session.id: session.runStats,
    };

    test('an update keeps the Session of every row it did not touch', () async {
      final memo = SessionListMemo();
      final a = row('a', 1);
      final b = row('b', 2);
      final first = await memo.load([a, b], server: server());
      expect(first.map((s) => s.id), ['b', 'a']);

      final second = await memo.load(
        [row('a', 3, title: 'Renamed'), b],
        server: server(),
        previousRunStats: statsOf(first),
      );
      expect(second.map((s) => s.id), ['a', 'b']);
      expect(second.first.title, 'Renamed');
      expect(second.first, isNot(same(first.last)));
      expect(second.last, same(first.first));
    });

    test('renaming the computer parses every row again', () async {
      final memo = SessionListMemo();
      final rows = [row('a', 1)];
      final first = await memo.load(rows, server: server());
      final second = await memo.load(
        rows,
        server: server(name: 'Desk'),
        previousRunStats: statsOf(first),
      );
      expect(second.single, isNot(same(first.single)));
      expect(second.single.serverName, 'Desk');
    });

    test('a row parses again when the run history to carry changed', () async {
      final memo = SessionListMemo();
      final rows = [row('a', 1)];
      final first = await memo.load(rows, server: server());
      final opened = SessionRunStats.fromJson({
        'completedCount': 1,
        'recentRuns': [
          {'runId': 'run-one', 'durationMs': 1200},
        ],
      });
      final second = await memo.load(
        rows,
        server: server(),
        previousRunStats: {'a': opened},
      );
      expect(second.single, isNot(same(first.single)));
      expect(second.single.runStats?.recentRuns.single.durationMs, 1200);
    });
  });
}
