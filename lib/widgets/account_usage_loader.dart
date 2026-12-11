import 'dart:async';

import 'package:flutter/material.dart';

/// Loads an account usage reading for the context dialog and keeps trying
/// while the dialog is open.
///
/// A request that gets no answer (a spotty connection, a server still
/// starting the CLI) retries on its own after 2, 4, 8 and then every 15
/// seconds, and the reading fills in when one lands. The row also offers
/// Retry for an immediate attempt. [load] returning null means the server
/// answered with nothing to show, such as an API-key account with no plan
/// limits, so the section stays empty without retrying. [initial] is an
/// older reading shown until a fresh one arrives.
class AccountUsageLoader extends StatefulWidget {
  const AccountUsageLoader({
    super.key,
    required this.load,
    required this.builder,
    this.initial,
  });

  final Future<Map<String, dynamic>?> Function() load;
  final Widget Function(Map<String, dynamic> usage) builder;
  final Map<String, dynamic>? initial;

  @override
  State<AccountUsageLoader> createState() => _AccountUsageLoaderState();
}

enum _LoadState { loading, answered, noAnswer }

class _AccountUsageLoaderState extends State<AccountUsageLoader> {
  Map<String, dynamic>? _usage;
  _LoadState _state = _LoadState.loading;
  int _misses = 0;
  Timer? _retry;

  @override
  void initState() {
    super.initState();
    _usage = widget.initial;
    _load();
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    _retry?.cancel();
    if (mounted) setState(() => _state = _LoadState.loading);
    try {
      final usage = await widget.load();
      if (!mounted) return;
      setState(() {
        if (usage != null) _usage = usage;
        _state = _LoadState.answered;
        _misses = 0;
      });
    } catch (_) {
      if (!mounted) return;
      _misses++;
      setState(() => _state = _LoadState.noAnswer);
      final seconds = _misses >= 3 ? 15 : 1 << _misses;
      _retry = Timer(Duration(seconds: seconds), _load);
    }
  }

  @override
  Widget build(BuildContext context) {
    final usage = _usage;
    if (usage != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [const Divider(height: 20), widget.builder(usage)],
      );
    }
    if (_state == _LoadState.answered) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final muted = TextStyle(
      fontSize: 12,
      color: theme.colorScheme.onSurface.withAlpha(128),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 20),
        Row(
          children: [
            Text('Usage limits', style: muted),
            const Spacer(),
            if (_state == _LoadState.loading)
              Text('Loading', style: muted)
            else ...[
              Text('No answer yet', style: muted),
              TextButton(
                onPressed: _load,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: const Text('Retry'),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
