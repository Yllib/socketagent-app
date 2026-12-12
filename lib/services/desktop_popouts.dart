import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'desktop_window_service.dart';
import 'desktop_workspace_controller.dart';

/// Where a window dragged over the main window can dock as a tab: the tab
/// strip, which registers itself here while it is on screen.
abstract interface class DesktopDockTarget {
  /// The tab index a window dropped at [point] would take, in the main
  /// view's logical pixels, or null when [point] is not over the strip.
  int? indexAt(Offset point);

  /// Opens [tab] as a tab at [index] and selects it.
  void dock(DesktopTab tab, int index);
}

/// Chats moved out of the desktop tab strip into their own Windows windows.
///
/// Each window is a second view of the app's one Flutter engine, opened by
/// `windows/runner/popout_windows.cpp`. [DesktopPopoutViews] draws a chat
/// into each view from the main widget tree, so a popped-out chat shares the
/// app's connection and state instead of running a second copy of the app.
class DesktopPopouts extends ChangeNotifier {
  static const _channel = MethodChannel('socketagent/popout');

  final Map<int, DesktopTab> _windows = {};
  bool _listening = false;

  /// The tab strip, while it is on screen.
  DesktopDockTarget? dockTarget;

  /// The tab index a window dragged right now would dock at, or null when
  /// it is not over the tab strip. The strip marks that spot.
  final dockHover = ValueNotifier<int?>(null);

  /// Open windows by engine view ID.
  Map<int, DesktopTab> get windows => Map.unmodifiable(_windows);

  int? viewOf(DesktopTab tab) {
    for (final MapEntry(:key, :value) in _windows.entries) {
      if (value == tab) return key;
    }
    return null;
  }

  bool contains(DesktopTab tab) => viewOf(tab) != null;

  /// Opens [tab] in a new window under the cursor, or brings its window to
  /// the front when it already has one. With [drag], the window follows the
  /// cursor until the mouse button is let go. Returns false when Windows or
  /// the engine refused, so the caller can keep the chat where it was.
  Future<bool> open(
    DesktopTab tab, {
    required String title,
    bool drag = false,
  }) async {
    if (!_listening) {
      _listening = true;
      _channel.setMethodCallHandler(_onCall);
    }
    final existing = viewOf(tab);
    if (existing != null) {
      await _channel.invokeMethod<void>('activate', {'viewId': existing});
      return true;
    }
    final engineId = PlatformDispatcher.instance.engineId;
    if (engineId == null) return false;
    try {
      final viewId = await _channel.invokeMethod<int>('open', {
        'engineId': engineId,
        'title': title,
        'width': 900,
        'height': 760,
        'drag': drag,
      });
      if (viewId == null) return false;
      _windows[viewId] = tab;
      notifyListeners();
      return true;
    } on PlatformException catch (error) {
      debugPrint('[Popout] open failed: $error');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Closes the window for [viewId]. Its chat leaves the widget tree first,
  /// then the engine drops the view and Windows destroys the window.
  Future<void> close(int viewId) async {
    if (_windows.remove(viewId) == null) return;
    notifyListeners();
    await WidgetsBinding.instance.endOfFrame;
    await _channel.invokeMethod<void>('close', {'viewId': viewId});
  }

  Future<void> setTitle(int viewId, String title) => _channel
      .invokeMethod<void>('setTitle', {'viewId': viewId, 'title': title});

  Future<void> _onCall(MethodCall call) async {
    final arguments = call.arguments;
    if (arguments is! Map) return;
    final viewId = arguments['viewId'];
    if (viewId is! int) return;
    final x = arguments['x'];
    final y = arguments['y'];
    final point = x is num && y is num
        ? Offset(x.toDouble(), y.toDouble())
        : null;
    switch (call.method) {
      case 'closeRequested':
        await close(viewId);
      case 'dragMove':
        dockHover.value = point == null ? null : dockTarget?.indexAt(point);
      case 'dragEnd':
        dockHover.value = null;
        await _dockIfOverStrip(viewId, point);
    }
  }

  /// Puts a window let go over the tab strip back as a tab there.
  Future<void> _dockIfOverStrip(int viewId, Offset? point) async {
    final target = dockTarget;
    final tab = _windows[viewId];
    if (point == null || target == null || tab == null) return;
    final index = target.indexAt(point);
    if (index == null) return;
    await close(viewId);
    target.dock(tab, index);
    await DesktopWindowService.instance.show();
  }

  @override
  void dispose() {
    dockHover.dispose();
    super.dispose();
  }
}

/// Puts one [View] per popped-out window beside [child], built by
/// [windowBuilder]. Wrap the app's MaterialApp with it, so each window gets
/// its own MaterialApp and Navigator: dialogs and menus opened in a window
/// then stay in that window.
class DesktopPopoutViews extends StatelessWidget {
  const DesktopPopoutViews({
    super.key,
    required this.popouts,
    required this.windowBuilder,
    required this.child,
  });

  final DesktopPopouts popouts;
  final Widget Function(BuildContext context, DesktopTab tab) windowBuilder;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: popouts,
    builder: (context, child) {
      final views = [
        for (final MapEntry(key: viewId, value: tab) in popouts.windows.entries)
          if (PlatformDispatcher.instance.view(id: viewId) case final view?)
            View(
              key: ValueKey(viewId),
              view: view,
              child: windowBuilder(context, tab),
            ),
      ];
      return ViewAnchor(
        view: views.isEmpty ? null : ViewCollection(views: views),
        child: child!,
      );
    },
    child: child,
  );
}
