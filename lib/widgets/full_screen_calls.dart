import 'dart:async';

import 'package:call_notification/call_notification.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Offers Android's setting that lets a call take over a locked screen.
///
/// Builds nothing while calls already can, which is always the case before
/// Android 14. Google Play installs start with the setting off, and a call then
/// arrives as a notification. Checks again when the user comes back to the app.
class FullScreenCallsOffer extends StatefulWidget {
  const FullScreenCallsOffer({super.key, required this.builder});

  /// `open` goes to the Android setting.
  final Widget Function(BuildContext context, VoidCallback open) builder;

  @override
  State<FullScreenCallsOffer> createState() => _FullScreenCallsOfferState();
}

class _FullScreenCallsOfferState extends State<FullScreenCallsOffer>
    with WidgetsBindingObserver {
  static const _notification = CallNotification();
  bool _offer = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<void> _check() async {
    try {
      final offer = !await _notification.canFillScreen();
      if (mounted && offer != _offer) setState(() => _offer = offer);
    } on MissingPluginException {
      // Only Android has the setting.
    }
  }

  Future<void> _open() async {
    try {
      await _notification.openFillScreenSettings();
    } on PlatformException catch (error) {
      debugPrint('[Call] Could not open the full-screen setting: $error');
    }
  }

  @override
  Widget build(BuildContext context) => _offer
      ? widget.builder(context, () => unawaited(_open()))
      : const SizedBox.shrink();
}
