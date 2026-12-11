import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Kept outside message selection so dates never become copied message text.
class MessageTimestamp extends StatelessWidget {
  const MessageTimestamp({super.key, required this.timestamp});

  final DateTime timestamp;

  @override
  Widget build(BuildContext context) {
    final local = timestamp.toLocal();
    final localization = MaterialLocalizations.of(context);
    // Time only. The run boundary carries the date when the day changes.
    final time = localization.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return Text(
      time,
      style: TextStyle(
        fontSize: 10,
        height: 1.2,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// A card whose time stays hidden until the user taps the card. A tap on a
/// button, header or link inside the card does that job instead.
///
/// It watches raw pointer events rather than joining the gesture arena. A
/// tap recognizer here would contest every touch with the chat list, which
/// then could no longer take hold of a scroll the moment a finger lands.
/// The card remembers the choice in the page's [PageStorage], keyed by
/// [id], so the time stays shown after the card scrolls away and back.
class TimeReveal extends StatefulWidget {
  const TimeReveal({super.key, required this.id, required this.builder});

  /// Unique among the cards on the page, such as the message id.
  final String id;

  /// Builds the card, with its time when [shown].
  final Widget Function(BuildContext context, bool shown) builder;

  @override
  State<TimeReveal> createState() => _TimeRevealState();
}

class _TimeRevealState extends State<TimeReveal> {
  String get _storageId => 'time-reveal:${widget.id}';

  late bool _shown = _stored();

  /// The touch that may become a tap, until it moves, lasts too long, or
  /// lands on something that acts on taps itself.
  ({int pointer, Offset position, Duration time})? _down;

  bool _stored() =>
      PageStorage.maybeOf(context)?.readState(context, identifier: _storageId)
          as bool? ??
      false;

  @override
  void didUpdateWidget(TimeReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A list can hand this state to a different card.
    if (oldWidget.id != widget.id) _shown = _stored();
  }

  void _toggle() {
    setState(() => _shown = !_shown);
    PageStorage.maybeOf(
      context,
    )?.writeState(context, _shown, identifier: _storageId);
  }

  void _onDown(PointerDownEvent event) {
    _down = null;
    if (event.buttons != kPrimaryButton) return;
    // A tap that stops a fling is for the list, not the card.
    if (Scrollable.maybeOf(context)?.position.isScrollingNotifier.value ??
        false) {
      return;
    }
    if (!_isFreeSpot(event)) return;
    _down = (
      pointer: event.pointer,
      position: event.position,
      time: event.timeStamp,
    );
  }

  /// Whether nothing between the touched spot and this card acts on a tap:
  /// no button or header, no link, and no card nested inside this one.
  bool _isFreeSpot(PointerDownEvent event) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      result,
      event.position,
      View.of(context).viewId,
    );
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderMetaData && target.metaData is _TimeRevealState) {
        return identical(target.metaData, this);
      }
      if (target is TextSpan && target.recognizer != null) return false;
      // Gesture detectors and buttons (InkWell) both announce their taps.
      if (target is RenderSemanticsGestureHandler && target.onTap != null) {
        return false;
      }
      if (target is SemanticsAnnotationsMixin &&
          target.properties.onTap != null) {
        return false;
      }
    }
    return false;
  }

  void _onMove(PointerMoveEvent event) {
    final down = _down;
    if (down == null || down.pointer != event.pointer) return;
    if ((event.position - down.position).distance > kTouchSlop) _down = null;
  }

  void _onUp(PointerUpEvent event) {
    final down = _down;
    _down = null;
    // A touch keeps reaching this card after the list has replaced it.
    if (!mounted || down == null || down.pointer != event.pointer) return;
    if (event.timeStamp - down.time > kLongPressTimeout) return;
    _toggle();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _onDown,
    onPointerMove: _onMove,
    onPointerUp: _onUp,
    onPointerCancel: (_) => _down = null,
    child: MetaData(
      metaData: this,
      behavior: HitTestBehavior.opaque,
      child: widget.builder(context, _shown),
    ),
  );
}

/// A card with its time underneath, shown once the user taps the card.
class TimestampedChatCard extends StatelessWidget {
  const TimestampedChatCard({
    super.key,
    required this.id,
    required this.timestamp,
    required this.child,
  });

  /// Unique among the cards on the page; see [TimeReveal.id].
  final String id;
  final DateTime timestamp;
  final Widget child;

  @override
  Widget build(BuildContext context) => TimeReveal(
    id: id,
    builder: (context, shown) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        child,
        if (shown)
          Padding(
            padding: const EdgeInsets.only(left: 12, right: 12, bottom: 4),
            child: MessageTimestamp(timestamp: timestamp),
          ),
      ],
    ),
  );
}
