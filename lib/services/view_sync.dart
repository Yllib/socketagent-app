/// Client side of the server's subscribed views (server repo:
/// docs/sync-views.md). One instance per server.
///
/// The server sends a chain of `view_transition` messages. Each one applies
/// only when its `start` equals the `end` of the last one applied; a gap means
/// a message went missing, and the caller answers with [resetMessage], which
/// makes the server resend what changed. Values the app already holds cost
/// only a hash on reset, and the app replays its stored copy.
///
/// Set versions only grow, resets included. Every reset restarts the chain
/// at 0, so a transition answering an older reset (its `setVersion` is below
/// the last reset's) is stale and ignored. Without that, two resets in flight
/// make the second answer look like a gap, which sends another reset, forever.
///
/// Value views (session list, status) are fixed for the connection. The
/// transcript view follows the open session through [watchTranscript] and
/// arrives as row patches, which this class folds into a row store.
///
/// Side transcripts ([watchSideTranscripts]) are more sessions' transcripts
/// on the same connection, for the extra XR chat windows. They arrive the
/// same way and come back in [ViewSyncResult.side].
///
/// A view in [rowViews] asks for rows, so a change sends only the rows it
/// touched. It still shows as a value, `{view: [rows]}`. A server that
/// predates rows ignores the ask and sends the whole value as before.
class ViewSync {
  ViewSync(this.views, {this.transcripts = false, this.rowViews = const {}});

  /// Value view names. Their query IDs are their positions + 1.
  final List<String> views;

  /// Value views to ask for as rows.
  final Set<String> rowViews;

  /// Whether the server has the transcript view (views version 2).
  final bool transcripts;

  int _transition = 0;
  int _setVersion = 0;
  int _resetVersion = 0;
  final Map<String, String> _hashes = {};
  final Map<String, Map<String, dynamic>> _values = {};

  /// Rows of each [rowViews] view the server sent as rows, by entry ID.
  final Map<String, Map<String, Map<String, dynamic>>> _viewRows = {};

  String? _transcriptSessionId;
  int? _transcriptQueryId;
  int _nextTranscriptQueryId = 100;
  String? _transcriptHash;
  Map<String, dynamic> _transcriptMeta = const {};
  final Map<String, Map<String, dynamic>> _rows = {};

  /// Side transcripts by session ID.
  final Map<String, _RowPage> _side = {};

  /// Why the last [apply] returned null, for the next reset's `reason`.
  String? breakReason;

  /// Starts a fresh subscription set on a new socket, or after a broken chain.
  /// The transcript resumes from the rows this client holds. [reason] goes to
  /// the server log, so reset storms can be traced to their trigger.
  Map<String, dynamic> resetMessage([String? reason]) {
    _transition = 0;
    _resetVersion = ++_setVersion;
    return {
      'type': 'view_set',
      'version': _setVersion,
      'reset': true,
      'reason': ?reason,
      'add': [
        for (var i = 0; i < views.length; i++)
          {
            'queryId': i + 1,
            'view': views[i],
            'args': ?(rowViews.contains(views[i])
                ? const {'rows': true}
                : null),
            'knownHash': ?_hashes[views[i]],
          },
        if (_transcriptSessionId case final String sessionId)
          _transcriptQuery(sessionId),
        for (final page in _side.values) _sideQuery(page),
      ],
    };
  }

  /// Sets which sessions' transcripts to follow besides the open one.
  /// Returns the `view_set` to send, or null when nothing changed or before
  /// the first [resetMessage], which then includes them.
  Map<String, dynamic>? watchSideTranscripts(Set<String> sessionIds) {
    if (!transcripts) return null;
    final removed = [
      for (final MapEntry(key: id, value: page) in _side.entries)
        if (!sessionIds.contains(id)) page.queryId,
    ];
    _side.removeWhere((id, _) => !sessionIds.contains(id));
    final added = [
      for (final id in sessionIds)
        if (!_side.containsKey(id)) _side[id] = _RowPage(id),
    ];
    if (removed.isEmpty && added.isEmpty) return null;
    if (_setVersion == 0) return null;
    _setVersion++;
    return {
      'type': 'view_set',
      'version': _setVersion,
      'add': [for (final page in added) _sideQuery(page)],
      'remove': removed,
    };
  }

  Map<String, dynamic> _sideQuery(_RowPage page) {
    page.queryId = _nextTranscriptQueryId++;
    return {
      'queryId': page.queryId,
      'view': 'transcript',
      'args': {'sessionId': page.sessionId, 'fromSeq': ?page.meta['fromSeq']},
      'knownHash': ?page.hash,
      if (page.rows.isNotEmpty)
        'known': [
          for (final row in page.rows.values)
            '${row['entryId']}:${row['revision']}',
        ],
    };
  }

  /// Points the transcript view at [sessionId], or drops it when null. Returns
  /// the `view_set` to send, or null when nothing changed. Before the first
  /// [resetMessage] it only records the session for that reset.
  Map<String, dynamic>? watchTranscript(String? sessionId) {
    if (!transcripts || sessionId == _transcriptSessionId) return null;
    final previous = _transcriptQueryId;
    _transcriptSessionId = sessionId;
    _transcriptQueryId = null;
    _transcriptHash = null;
    _transcriptMeta = const {};
    _rows.clear();
    if (_setVersion == 0) return null;
    _setVersion++;
    return {
      'type': 'view_set',
      'version': _setVersion,
      'add': [if (sessionId != null) _transcriptQuery(sessionId)],
      'remove': [?previous],
    };
  }

  Map<String, dynamic> _transcriptQuery(String sessionId) {
    final queryId = _nextTranscriptQueryId++;
    _transcriptQueryId = queryId;
    return {
      'queryId': queryId,
      'view': 'transcript',
      'args': {'sessionId': sessionId, 'fromSeq': ?_transcriptMeta['fromSeq']},
      'knownHash': ?_transcriptHash,
      if (_rows.isNotEmpty)
        'known': [
          for (final row in _rows.values)
            '${row['entryId']}:${row['revision']}',
        ],
    };
  }

  /// Applies a `view_transition`. Returns what to show, or null when the chain
  /// broke and the caller must send [resetMessage].
  ViewSyncResult? apply(Map<String, dynamic> message) {
    final start = (message['start'] as num?)?.toInt();
    final end = (message['end'] as num?)?.toInt();
    final setVersion = (message['setVersion'] as num?)?.toInt() ?? 0;
    if (setVersion < _resetVersion) return const ViewSyncResult({}, null);
    // Already applied: a duplicate, not a gap.
    if (start != null && end != null && end <= _transition) {
      return const ViewSyncResult({}, null);
    }
    if (start != _transition || end == null) {
      breakReason =
          'gap: at $_transition, got $start-$end set $setVersion '
          '(reset $_resetVersion)';
      return null;
    }
    _transition = end;
    final values = <String, Map<String, dynamic>>{};
    TranscriptPage? transcript;
    final side = <String, TranscriptPage>{};
    final updates = message['updates'];
    if (updates is! List) return ViewSyncResult(values, null);
    for (final update in updates.whereType<Map>()) {
      final queryId = (update['queryId'] as num?)?.toInt() ?? 0;
      final sidePage = _side.values
          .where((page) => page.queryId == queryId)
          .firstOrNull;
      if (sidePage != null) {
        if (!sidePage.apply(update)) {
          breakReason = 'side transcript hash not held';
          return null;
        }
        side[sidePage.sessionId] = sidePage.page();
        continue;
      }
      if (queryId == _transcriptQueryId) {
        if (!_applyTranscript(update)) {
          breakReason = 'transcript hash not held';
          return null;
        }
        transcript = _transcriptPage();
        continue;
      }
      if (queryId < 1 || queryId > views.length) continue;
      final view = views[queryId - 1];
      final hash = update['hash'];
      final value = update['value'];
      if (update['meta'] is Map && rowViews.contains(view)) {
        values[view] = _applyViewRows(view, update);
      } else if (value is Map) {
        final copy = Map<String, dynamic>.from(value);
        _viewRows.remove(view);
        _values[view] = copy;
        if (hash is String) _hashes[view] = hash;
        values[view] = copy;
      } else if (hash is String && hash == _hashes[view]) {
        // Unchanged since the last connection. Show the stored copy again,
        // since other messages may have moved the app's state off it.
        final stored = _values[view];
        if (stored != null) values[view] = stored;
      } else {
        // The server confirmed a value this client does not hold. Forget the
        // hash so the reset asks for the full value.
        _hashes.remove(view);
        breakReason = '$view hash not held';
        return null;
      }
    }
    return ViewSyncResult(values, transcript, side);
  }

  /// Folds a row patch of a [rowViews] view into its rows and returns the
  /// value to show.
  Map<String, dynamic> _applyViewRows(
    String view,
    Map<dynamic, dynamic> update,
  ) {
    final rows = _viewRows.putIfAbsent(view, () => {});
    if (update['full'] == true) rows.clear();
    final removed = update['remove'];
    if (removed is List) {
      for (final entryId in removed) {
        rows.remove(entryId.toString());
      }
    }
    final upserts = update['upsert'];
    if (upserts is List) {
      for (final row in upserts.whereType<Map>()) {
        final entryId = row['entryId'];
        if (entryId is String) rows[entryId] = Map<String, dynamic>.from(row);
      }
    }
    final hash = update['hash'];
    if (hash is String) _hashes[view] = hash;
    final value = {view: rows.values.toList()};
    _values[view] = value;
    return value;
  }

  /// The rows of [view] and their hash, to keep across app restarts. Null
  /// when the server sent it as a whole value.
  ({String hash, List<Map<String, dynamic>> rows})? heldRows(String view) {
    final rows = _viewRows[view];
    final hash = _hashes[view];
    if (rows == null || hash == null) return null;
    return (hash: hash, rows: rows.values.toList());
  }

  /// Starts [view] from rows kept by [heldRows] in an earlier run. The next
  /// reset names them by hash, and the server sends only what changed since.
  void seedRows(String view, String hash, List<Map<String, dynamic>> rows) {
    if (!rowViews.contains(view) || _hashes.containsKey(view)) return;
    final held = {
      for (final row in rows)
        if (row['entryId'] case final String entryId) entryId: row,
    };
    _viewRows[view] = held;
    _hashes[view] = hash;
    _values[view] = {view: held.values.toList()};
  }

  /// Folds one row-view update into the store. False when the server
  /// confirmed a page this client does not hold.
  bool _applyTranscript(Map<dynamic, dynamic> update) {
    final hash = update['hash'];
    final meta = update['meta'];
    if (meta is! Map) {
      if (hash is String && hash == _transcriptHash) return true;
      _transcriptHash = null;
      _rows.clear();
      return false;
    }
    _transcriptMeta = Map<String, dynamic>.from(meta);
    if (hash is String) _transcriptHash = hash;
    final removed = update['remove'];
    if (removed is List) {
      for (final entryId in removed) {
        _rows.remove(entryId.toString());
      }
    }
    final upserts = update['upsert'];
    if (upserts is List) {
      for (final row in upserts.whereType<Map>()) {
        final entryId = row['entryId'];
        if (entryId is String) _rows[entryId] = Map<String, dynamic>.from(row);
      }
    }
    return true;
  }

  TranscriptPage _transcriptPage() {
    final rows = _rows.values.toList()
      ..sort(
        (left, right) => ((left['sessionSeq'] as num?) ?? 0).compareTo(
          (right['sessionSeq'] as num?) ?? 0,
        ),
      );
    return TranscriptPage(_transcriptSessionId ?? '', _transcriptMeta, rows);
  }
}

/// What one transition changed: value views by name, and the open session's
/// transcript page when it changed or was confirmed.
class ViewSyncResult {
  const ViewSyncResult(this.values, this.transcript, [this.side = const {}]);

  final Map<String, Map<String, dynamic>> values;
  final TranscriptPage? transcript;

  /// Side transcripts that changed or were confirmed, by session ID.
  final Map<String, TranscriptPage> side;
}

/// One side transcript's rows, folded from its patches.
class _RowPage {
  _RowPage(this.sessionId);

  final String sessionId;
  int queryId = 0;
  String? hash;
  Map<String, dynamic> meta = const {};
  final Map<String, Map<String, dynamic>> rows = {};

  /// Folds one update in. False when the server confirmed a page this
  /// client does not hold; the rows are dropped so the reset asks afresh.
  bool apply(Map<dynamic, dynamic> update) {
    final updateHash = update['hash'];
    final updateMeta = update['meta'];
    if (updateMeta is! Map) {
      if (updateHash is String && updateHash == hash) return true;
      hash = null;
      rows.clear();
      return false;
    }
    meta = Map<String, dynamic>.from(updateMeta);
    if (updateHash is String) hash = updateHash;
    if (update['full'] == true) rows.clear();
    final removed = update['remove'];
    if (removed is List) {
      for (final entryId in removed) {
        rows.remove(entryId.toString());
      }
    }
    final upserts = update['upsert'];
    if (upserts is List) {
      for (final row in upserts.whereType<Map>()) {
        final entryId = row['entryId'];
        if (entryId is String) rows[entryId] = Map<String, dynamic>.from(row);
      }
    }
    return true;
  }

  TranscriptPage page() => TranscriptPage(
    sessionId,
    meta,
    rows.values.toList()..sort(
      (left, right) => ((left['sessionSeq'] as num?) ?? 0).compareTo(
        (right['sessionSeq'] as num?) ?? 0,
      ),
    ),
  );
}

/// The open session's transcript rows in order, with the page meta (fromSeq,
/// offset, total, taskStates, runStats, todos, promptSuggestion).
class TranscriptPage {
  const TranscriptPage(this.sessionId, this.meta, this.rows);

  final String sessionId;
  final Map<String, dynamic> meta;
  final List<Map<String, dynamic>> rows;
}
