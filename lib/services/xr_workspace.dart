import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Offset, PlatformDispatcher, Rect, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/platform/app_platform.dart';

/// What an extra XR window shows.
enum XrWindowKind {
  /// Every session with what it is doing; a tap opens it in the app window.
  status('Sessions', Size(380, 640)),

  /// The active chat's project board.
  board('Board', Size(720, 640));

  const XrWindowKind(this.title, this.defaultSize);

  final String title;

  /// Size in logical pixels when the window opens for the first time.
  final Size defaultSize;
}

/// An open extra window. [size] is in logical pixels; [pose] is where the
/// user left it relative to the app window, as the native side reports it
/// (translation x, y, z in meters, then a quaternion x, y, z, w).
class XrWindow {
  XrWindow({required this.kind, required this.size, this.pose, this.projectId});

  final XrWindowKind kind;
  Size size;
  List<double>? pose;

  /// The board a [XrWindowKind.board] window shows.
  String? projectId;

  String get id => kind.name;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'width': size.width,
    'height': size.height,
    if (pose != null) 'pose': pose,
    if (projectId != null) 'projectId': projectId,
  };

  static XrWindow? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = XrWindowKind.values.asNameMap()[json['kind']];
    final width = json['width'];
    final height = json['height'];
    if (kind == null || width is! num || height is! num) return null;
    final pose = json['pose'];
    final projectId = json['projectId'];
    return XrWindow(
      kind: kind,
      size: Size(width.toDouble(), height.toDouble()),
      pose: pose is List && pose.length == 7 && pose.every((v) => v is num)
          ? [for (final v in pose) (v as num).toDouble()]
          : null,
      projectId: projectId is String ? projectId : null,
    );
  }
}

/// Where each window sits on the shared canvas, in logical pixels: the app
/// window at the top left, then the extra windows left to right.
({Size canvas, Map<String, Rect> rects}) xrCanvasLayout(
  Size main,
  List<XrWindow> windows,
) {
  final rects = <String, Rect>{};
  var left = main.width;
  var height = main.height;
  for (final window in windows) {
    rects[window.id] = Offset(left, 0) & window.size;
    left += window.size.width;
    if (window.size.height > height) height = window.size.height;
  }
  return (canvas: Size(left, height), rects: rects);
}

/// Logical size of the minimized status strip for [rows] sessions.
Size xrStripSize(int rows) => Size(
  360,
  XrController.stripHeader +
      rows.clamp(1, XrController.stripRows) * XrController.stripRowHeight,
);

/// Android XR support: minimizing the app to a status strip, and extra
/// windows that sit beside the app window in space. The native side is
/// `XrBridge.kt`. On every other device [available] stays false and nothing
/// here runs.
///
/// Flutter draws one view per engine, so while extra windows are open the
/// engine draws one wide canvas. The app window shows its top-left corner
/// and each XR panel shows its own rectangle ([xrCanvasLayout]). The host
/// widget (`lib/widgets/xr_host.dart`) draws to match.
class XrController extends ChangeNotifier {
  XrController._();

  static final XrController shared = XrController._();

  static const _channel = MethodChannel('com.socketagent.app/xr');
  static const _prefsKey = 'xr.layout.v2';
  static const double stripHeader = 34;
  static const double stripRowHeight = 44;
  static const int stripRows = 6;

  bool _available = false;
  bool _minimized = false;
  Size? _main;
  final List<XrWindow> _windows = [];

  /// Where each kind was last left, and which were open, kept across runs.
  final Map<XrWindowKind, XrWindow> _remembered = {};
  List<XrWindowKind> _lastOpen = [];

  bool get available => _available;
  bool get minimized => _minimized;

  /// The app window's logical size while extra windows are open, else null.
  Size? get mainSize => _main;
  bool get workspaceOpen => _main != null;
  List<XrWindow> get windows => List.unmodifiable(_windows);

  /// Whether a saved layout has windows that are not open now.
  bool get canRecall => _lastOpen.any((k) => !_windows.any((w) => w.kind == k));

  /// Asks the native side whether this is an Android XR device, and loads
  /// the saved layout when it is.
  Future<void> init() async {
    if (!AppPlatform.isAndroid) return;
    _channel.setMethodCallHandler(_onNativeCall);
    try {
      _available = await _channel.invokeMethod<bool>('available') ?? false;
    } on PlatformException {
      _available = false;
    } on MissingPluginException {
      _available = false;
    }
    if (!_available) return;
    await _load();
    notifyListeners();
  }

  double get _dpr => PlatformDispatcher.instance.views.first.devicePixelRatio;

  /// Shrinks the app window to a strip listing up to [stripRows] sessions.
  Future<void> minimize(int sessionCount) async {
    if (!_available || _minimized || workspaceOpen) return;
    final size = xrStripSize(sessionCount) * _dpr;
    final ok = await _channel.invokeMethod<bool>('minimize', {
      'width': size.width.round(),
      'height': size.height.round(),
    });
    if (ok != true) return;
    _minimized = true;
    notifyListeners();
  }

  Future<void> restore() async {
    if (!_minimized) return;
    _minimized = false;
    notifyListeners();
    await _channel.invokeMethod<bool>('restore');
  }

  /// Opens [kind] beside the app window, where it was last left.
  Future<void> open(XrWindowKind kind, {String? projectId}) async {
    if (!_available || _minimized) return;
    final existing = _windows.where((w) => w.kind == kind).firstOrNull;
    if (existing != null) {
      if (projectId == null || existing.projectId == projectId) return;
      existing.projectId = projectId;
      notifyListeners();
      return;
    }
    if (!await _ensureWorkspace()) return;
    final saved = _remembered[kind];
    _windows.add(
      XrWindow(
        kind: kind,
        size: saved?.size ?? kind.defaultSize,
        pose: saved?.pose,
        projectId: projectId ?? saved?.projectId,
      ),
    );
    await _applyLayout();
  }

  /// Opens every window that was open last time, at its saved place.
  Future<void> recall() async {
    for (final kind in _lastOpen.toList()) {
      await open(kind);
    }
  }

  Future<void> close(XrWindowKind kind) async {
    _windows.removeWhere((w) => w.kind == kind);
    if (_windows.isEmpty) return closeAll();
    _lastOpen = [for (final w in _windows) w.kind];
    await _applyLayout();
  }

  /// Closes every extra window and returns the app to its normal window.
  /// The layout stays saved for [recall].
  Future<void> closeAll() async {
    if (!workspaceOpen) return;
    _windows.clear();
    _main = null;
    notifyListeners();
    await _channel.invokeMethod<bool>('exitWorkspace');
  }

  Future<bool> _ensureWorkspace() async {
    if (_main != null) return true;
    final px = await _channel.invokeMapMethod<String, int>('enterWorkspace');
    final width = px?['width'];
    final height = px?['height'];
    if (width == null || height == null) return false;
    _main = Size(width / _dpr, height / _dpr);
    return true;
  }

  /// Sends the canvas and window rectangles in pixels, then redraws.
  Future<void> _applyLayout() async {
    final main = _main;
    if (main == null) return;
    final dpr = _dpr;
    final layout = xrCanvasLayout(main, _windows);
    notifyListeners();
    _remember();
    await _channel.invokeMethod<bool>('layout', {
      'canvasWidth': (layout.canvas.width * dpr).ceil(),
      'canvasHeight': (layout.canvas.height * dpr).ceil(),
      'windows': [
        for (final window in _windows)
          {
            'id': window.id,
            'title': window.kind.title,
            'left': (layout.rects[window.id]!.left * dpr).round(),
            'top': (layout.rects[window.id]!.top * dpr).round(),
            'width': (window.size.width * dpr).round(),
            'height': (window.size.height * dpr).round(),
            if (window.pose != null) 'pose': window.pose,
          },
      ],
    });
  }

  Future<Object?> _onNativeCall(MethodCall call) async {
    final args = call.arguments;
    if (args is! Map) return null;
    final window = _windows.where((w) => w.id == args['id']).firstOrNull;
    if (window == null) return null;
    switch (call.method) {
      case 'windowMoved':
        final pose = args['pose'];
        if (pose is List && pose.length == 7) {
          window.pose = [for (final v in pose) (v as num).toDouble()];
          _remember();
        }
      case 'windowResized':
        final width = args['width'];
        final height = args['height'];
        if (width is num && height is num) {
          window.size = Size(width / _dpr, height / _dpr);
          await _applyLayout();
        }
    }
    return null;
  }

  void _remember() {
    for (final window in _windows) {
      _remembered[window.kind] = XrWindow(
        kind: window.kind,
        size: window.size,
        pose: window.pose,
        projectId: window.projectId,
      );
    }
    if (_windows.isNotEmpty) _lastOpen = [for (final w in _windows) w.kind];
    unawaited(_save());
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode({
        'windows': [for (final w in _remembered.values) w.toJson()],
        'open': [for (final k in _lastOpen) k.name],
      }),
    );
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null) return;
    final Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (json is! Map) return;
    final windows = json['windows'];
    if (windows is List) {
      for (final item in windows) {
        final window = XrWindow.fromJson(item);
        if (window != null) _remembered[window.kind] = window;
      }
    }
    final open = json['open'];
    if (open is List) {
      final byName = XrWindowKind.values.asNameMap();
      _lastOpen = [
        for (final name in open)
          if (byName[name] != null) byName[name]!,
      ];
    }
  }
}
