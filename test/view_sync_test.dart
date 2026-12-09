import 'package:flutter_test/flutter_test.dart';
import 'package:app/services/view_sync.dart';

Map<String, dynamic> transition(
  int start,
  List<Map<String, dynamic>> updates, {
  int setVersion = 1,
}) => {
  'type': 'view_transition',
  'start': start,
  'end': start + 1,
  'setVersion': setVersion,
  'updates': updates,
};

Map<String, dynamic> row(String entryId, int seq, int revision) => {
  'entryId': entryId,
  'sessionSeq': seq,
  'revision': revision,
  'role': 'assistant',
  'content': '$entryId r$revision',
};

void main() {
  test(
    'applies a chained value and replays it when a reset confirms the hash',
    () {
      final sync = ViewSync(const ['sessions', 'status']);
      expect(sync.resetMessage()['add'], [
        {'queryId': 1, 'view': 'sessions'},
        {'queryId': 2, 'view': 'status'},
      ]);

      final value = {'sessions': <Object>[]};
      expect(
        sync
            .apply(
              transition(0, [
                {'queryId': 1, 'hash': 'h1', 'value': value},
              ]),
            )
            ?.values,
        {'sessions': value},
      );

      final reset = sync.resetMessage();
      expect((reset['add'] as List).first, {
        'queryId': 1,
        'view': 'sessions',
        'knownHash': 'h1',
      });
      expect(
        sync
            .apply(
              transition(0, [
                {'queryId': 1, 'hash': 'h1'},
              ], setVersion: 2),
            )
            ?.values,
        {'sessions': value},
      );
    },
  );

  // The session list comes as one row per session, so a change sends only
  // the sessions it touched, and saved rows carry over an app restart.
  test('a row-backed value view folds patches and resumes from saved rows', () {
    Map<String, dynamic> session(String id, int revision) => {
      'id': id,
      'entryId': id,
      'revision': revision,
    };
    List<Object?> ids(Map<String, Map<String, dynamic>>? values) => [
      for (final row in values!['sessions']!['sessions'] as List)
        (row as Map)['id'],
    ];

    final sync = ViewSync(const ['sessions'], rowViews: const {'sessions'});
    expect((sync.resetMessage()['add'] as List).single, {
      'queryId': 1,
      'view': 'sessions',
      'args': {'rows': true},
    });
    final first = sync.apply(
      transition(0, [
        {
          'queryId': 1,
          'hash': 'h1',
          'meta': <String, dynamic>{},
          'upsert': [session('a', 1), session('b', 1)],
          'remove': <String>[],
          'full': true,
        },
      ]),
    );
    expect(ids(first?.values), ['a', 'b']);
    final patched = sync.apply({
      ...transition(1, [
        {
          'queryId': 1,
          'hash': 'h2',
          'meta': <String, dynamic>{},
          'upsert': [session('c', 1)],
          'remove': ['a'],
        },
      ]),
    });
    expect(ids(patched?.values), ['b', 'c']);

    final held = sync.heldRows('sessions')!;
    final restarted = ViewSync(const ['sessions'], rowViews: const {'sessions'})
      ..seedRows('sessions', held.hash, held.rows);
    expect((restarted.resetMessage()['add'] as List).single['knownHash'], 'h2');
    final confirmed = restarted.apply(
      transition(0, [
        {'queryId': 1, 'hash': 'h2'},
      ]),
    );
    expect(ids(confirmed?.values), ['b', 'c']);

    // A server that no longer knows that hash sends every row as full.
    final full = restarted.apply(
      transition(1, [
        {
          'queryId': 1,
          'hash': 'h3',
          'meta': <String, dynamic>{},
          'upsert': [session('d', 1)],
          'remove': <String>[],
          'full': true,
        },
      ]),
    );
    expect(ids(full?.values), ['d']);

    // An older server answers with the whole value.
    final value = {
      'sessions': [
        {'id': 'e'},
      ],
    };
    expect(
      restarted
          .apply(
            transition(2, [
              {'queryId': 1, 'hash': 'v1', 'value': value},
            ]),
          )
          ?.values,
      {'sessions': value},
    );
    expect(restarted.heldRows('sessions'), isNull);
  });

  test('a gap in the chain asks for a reset', () {
    final sync = ViewSync(const ['sessions']);
    sync.resetMessage();
    expect(sync.apply(transition(0, const []))?.values, isEmpty);
    expect(sync.apply(transition(5, const [])), isNull);
  });

  test('a confirmed hash the app never held forces a full resend', () {
    final sync = ViewSync(const ['status']);
    sync.resetMessage();
    expect(
      sync.apply(
        transition(0, [
          {'queryId': 1, 'hash': 'unknown'},
        ]),
      ),
      isNull,
    );
    expect((sync.resetMessage()['add'] as List).single, {
      'queryId': 1,
      'view': 'status',
    });
  });

  test('the transcript follows the open session and folds row patches', () {
    final sync = ViewSync(const ['sessions'], transcripts: true);
    expect(sync.watchTranscript('s1'), isNull, reason: 'not connected yet');
    final reset = sync.resetMessage();
    final query = (reset['add'] as List).last as Map;
    expect(query['view'], 'transcript');
    expect(query['args'], {'sessionId': 's1'});
    final queryId = query['queryId'];

    final first = sync.apply(
      transition(0, [
        {
          'queryId': queryId,
          'hash': 'p1',
          'meta': {'fromSeq': 3},
          'upsert': [row('b', 4, 1), row('a', 3, 1)],
          'remove': <String>[],
        },
      ]),
    );
    expect(first?.transcript?.sessionId, 's1');
    expect(first?.transcript?.rows.map((r) => r['entryId']), ['a', 'b']);

    final patched = sync.apply(
      transition(1, [
        {
          'queryId': queryId,
          'hash': 'p2',
          'meta': {'fromSeq': 3},
          'upsert': [row('b', 4, 2), row('c', 5, 1)],
          'remove': ['a'],
        },
      ]),
    );
    expect(
      patched?.transcript?.rows.map((r) => '${r['entryId']}:${r['revision']}'),
      ['b:2', 'c:1'],
    );

    // A reconnect resumes from the pinned start and the rows held.
    final resumed = (sync.resetMessage()['add'] as List).last as Map;
    expect(resumed['args'], {'sessionId': 's1', 'fromSeq': 3});
    expect(resumed['knownHash'], 'p2');
    expect(resumed['known'], ['b:2', 'c:1']);
    final confirmed = sync.apply(
      transition(0, [
        {'queryId': resumed['queryId'], 'hash': 'p2'},
      ], setVersion: 2),
    );
    expect(confirmed?.transcript?.rows.length, 2);

    // Switching sessions drops the old query and starts the new one empty.
    final switched = sync.watchTranscript('s2')!;
    expect(switched['version'], 3);
    expect(switched['remove'], [resumed['queryId']]);
    final added = (switched['add'] as List).single as Map;
    expect(added['args'], {'sessionId': 's2'});
    expect(added.containsKey('known'), isFalse);
    expect(sync.watchTranscript('s2'), isNull);

    // A late patch for the old query is ignored.
    final late = sync.apply(
      transition(1, [
        {
          'queryId': resumed['queryId'],
          'hash': 'x',
          'meta': {'fromSeq': 3},
          'upsert': [row('z', 9, 1)],
        },
      ], setVersion: 3),
    );
    expect(late?.transcript, isNull);
  });

  test('a transcript confirmation the app cannot match asks for a reset', () {
    final sync = ViewSync(const [], transcripts: true);
    sync.watchTranscript('s1');
    final queryId =
        ((sync.resetMessage()['add'] as List).single as Map)['queryId'];
    expect(
      sync.apply(
        transition(0, [
          {'queryId': queryId, 'hash': 'never-held'},
        ]),
      ),
      isNull,
    );
  });

  test('an answer to an older reset is ignored, not treated as a gap', () {
    final sync = ViewSync(const ['sessions']);
    expect(sync.resetMessage()['version'], 1);
    expect(sync.resetMessage()['version'], 2);
    final value = {'sessions': <Object>[]};
    // The first reset's answer arrives after the second reset went out.
    expect(
      sync
          .apply(
            transition(0, [
              {'queryId': 1, 'hash': 'h1', 'value': value},
            ], setVersion: 1),
          )
          ?.values,
      isEmpty,
    );
    expect(
      sync
          .apply(
            transition(0, [
              {'queryId': 1, 'hash': 'h1', 'value': value},
            ], setVersion: 2),
          )
          ?.values,
      {'sessions': value},
    );
    expect(sync.apply(transition(1, const [], setVersion: 2)), isNotNull);
  });

  test('a duplicate is ignored and a real gap says why', () {
    final sync = ViewSync(const ['sessions']);
    expect(sync.resetMessage('capabilities')['reason'], 'capabilities');
    expect(sync.apply(transition(0, const [])), isNotNull);
    expect(sync.apply(transition(0, const []))?.values, isEmpty);
    expect(sync.apply(transition(3, const [])), isNull);
    expect(sync.breakReason, 'gap: at 1, got 3-4 set 1 (reset 1)');
  });

  // Extra XR chat windows follow more sessions on the same connection.
  test('side transcripts subscribe, fold patches and resume on reset', () {
    final sync = ViewSync(const ['status'], transcripts: true);
    sync.watchTranscript('open');
    expect(sync.watchSideTranscripts({'a'}), isNull);
    final reset = sync.resetMessage();
    final queries = reset['add'] as List;
    final side = queries.last as Map;
    expect(side['args'], {'sessionId': 'a'});
    final queryId = side['queryId'] as int;

    final result = sync.apply(
      transition(0, [
        {
          'queryId': queryId,
          'hash': 'h1',
          'meta': {'fromSeq': 3},
          'upsert': [row('e2', 4, 1), row('e1', 3, 1)],
        },
      ]),
    )!;
    expect(result.transcript, isNull);
    expect(result.side['a']!.rows.map((r) => r['entryId']), ['e1', 'e2']);

    // Adding a second session sends only its query; dropping one removes it.
    final added = sync.watchSideTranscripts({'a', 'b'})!;
    expect((added['add'] as List).single['args'], {'sessionId': 'b'});
    expect(added['remove'], isEmpty);
    final removed = sync.watchSideTranscripts({'b'})!;
    expect(removed['remove'], [queryId]);
    expect(sync.watchSideTranscripts({'b'}), isNull);

    // A reset names the rows it holds for each side session.
    final again = sync.watchSideTranscripts({'b', 'a'})!;
    final aQuery = (again['add'] as List).single as Map;
    expect(aQuery['knownHash'], isNull);
    final next = sync.resetMessage()['add'] as List;
    expect(next.where((q) => (q as Map)['view'] == 'transcript').length, 3);
  });
}
