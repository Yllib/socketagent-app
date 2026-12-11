import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Offset, PlatformDispatcher, Rect, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/platform/app_platform.dart';

/// What an extra XR window shows.
enum XrWindowKind {
  /// A project's board.
  board('Board', Size(720, 640)),

  /// One session's conversation.
  chat('Chat', Size(560, 720)),

  /// The app's open chat, for a new session that has no ID yet. It keeps
  /// that chat once the session starts.
  newChat('New chat', Size(560, 720));

  const XrWindowKind(this.title, this.defaultSize);

  final String title;

  /// Size in logical pixels when the window opens for the first time.
  final Size defaultSize;
}

/// An open extra window. [size] is in logical pixels: the size its
/// Android window had when the user last resized it.
///
/// On Android XR the app window shows the app's main screens (sessions,
/// tasks, computers, settings) and every chat and board opens in a window
/// of its own.
class XrWindow {
  XrWindow({
    required this.kind,
    required this.size,
    this.projectId,
    this.serverId,
    this.sessionId,
    this.title,
  });

  final XrWindowKind kind;
  Size size;

  /// The board a [XrWindowKind.board] window shows.
  String? projectId;

  /// The session a [XrWindowKind.chat] window shows, and its title.
  final String? serverId;
  final String? sessionId;
  final String? title;

  /// One window per kind, except chats: one per session.
  String get id => kind == XrWindowKind.chat ? 'chat-$sessionId' : kind.name;

  String get windowTitle => title ?? kind.title;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'width': size.width,
    'height': size.height,
    'projectId': ?projectId,
    'serverId': ?serverId,
    'sessionId': ?sessionId,
    'title': ?title,
  };

  static XrWindow? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = XrWindowKind.values.asNameMap()[json['kind']];
    final width = json['width'];
    final height = json['height'];
    if (kind == null || width is! num || height is! num) return null;
    String? text(String key) =>
        json[key] is String ? json[key] as String : null;
    final window = XrWindow(
      kind: kind,
      size: Size(width.toDouble(), height.toDouble()),
      projectId: text('projectId'),
      serverId: text('serverId'),
      sessionId: text('sessionId'),
      title: text('title'),
    );
    if (kind == XrWindowKind.chat &&
        (window.serverId == null || window.sessionId == null)) {
      return null;
    }
    return window;
  }
}

/// Where each window sits on the shared canvas, in logical pixels: the app
/// window at the top left, then the extra windows left to right in rows no
/// wider than [maxWidth]. The engine draws the whole canvas every frame, so
/// rows keep it near square instead of one long strip.
({Size canvas, Map<String, Rect> rects}) xrCanvasLayout(
  Size main,
  List<XrWindow> windows, {
  double maxWidth = double.infinity,
}) {
  final rects = <String, Rect>{};
  var left = main.width;
  var top = 0.0;
  var rowBottom = main.height;
  var width = main.width;
  for (final window in windows) {
    if (left > 0 && left + window.size.width > maxWidth) {
      left = 0;
      top = rowBottom;
    }
    rects[window.id] = Offset(left, top) & window.size;
    left += window.size.width;
    if (left > width) width = left;
    if (top + window.size.height > rowBottom) {
      rowBottom = top + window.size.height;
    }
  }
  return (canvas: Size(width, rowBottom), rects: rects);
}

/// Logical size of the minimized status strip for [rows] sessions.
Size xrStripSize(int rows) => Size(
  360,
  XrController.stripHeader +
      rows.clamp(1, XrController.stripRows) * XrController.stripRowHeight,
);

/// Android XR support: minimizing the app to a status strip, and extra
/// windows that are ordinary Android windows among the user's other apps.
/// The system places, moves, resizes and closes them. The native side is
/// `XrBridge.kt`. On every other device [available] stays false and nothing
/// here runs.
///
/// Flutter draws one view per engine, so while extra windows are open the
/// engine draws one wide canvas. The app window shows its top-left corner
/// and each extra window shows its own rectangle ([xrCanvasLayout]). The
/// host widget (`lib/widgets/xr_host.dart`) draws to match.
class XrController extends ChangeNotifier {
  XrController._();

  static final XrController shared = XrController._();

  static const _channel = MethodChannel('com.socketagent.app/xr');
  static const _prefsKey = 'xr.layout.v3';
  static const double stripHeader = 34;
  static const double stripRowHeight = 44;
  static const int stripRows = 6;

  /// Most chat windows open at once. Each one adds its area to the canvas
  /// the engine draws every frame.
  static const int maxChatWindows = 8;

  /// Widest the canvas gets, in physical pixels, before windows wrap to a
  /// new row. Well under the GPU's texture limit.
  static const double maxCanvasPixels = 6144;

  bool _available = false;
  bool _minimized = false;
  Size? _main;
  final List<XrWindow> _windows = [];

  /// Each kind's last size, and which windows were open, kept across runs.
  final Map<XrWindowKind, XrWindow> _remembered = {};
  List<XrWindow> _lastOpen = [];

  bool get available => _available;
  bool get minimized => _minimized;

  /// The app window's logical size while extra windows are open, else null.
  Size? get mainSize => _main;
  bool get workspaceOpen => _main != null;
  List<XrWindow> get windows => List.unmodifiable(_windows);

  /// Whether a saved layout has windows that are not open now.
  bool get canRecall =>
      _lastOpen.any((saved) => !_windows.any((w) => w.id == saved.id));

  int get chatWindowCount =>
      _windows.where((w) => w.kind == XrWindowKind.chat).length;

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

  /// Opens [kind] in its own window at its last size, or brings its window
  /// to the front.
  Future<void> open(XrWindowKind kind, {String? projectId}) async {
    if (!_available) return;
    await restore();
    final existing = _windows.where((w) => w.kind == kind).firstOrNull;
    if (existing != null) {
      if (projectId != null && existing.projectId != projectId) {
        existing.projectId = projectId;
        notifyListeners();
      }
      return focus(existing);
    }
    if (!await _ensureWorkspace()) return;
    final saved = _remembered[kind];
    _windows.add(
      XrWindow(
        kind: kind,
        size: saved?.size ?? kind.defaultSize,
        projectId: projectId ?? saved?.projectId,
      ),
    );
    await _applyLayout();
  }

  /// Opens [sessionId] in a chat window of its own, or brings its window
  /// to the front. False when [maxChatWindows] are already open.
  Future<bool> openChat({
    required String serverId,
    required String sessionId,
    required String title,
  }) async {
    if (!_available) return false;
    await restore();
    final existing = _windows
        .where((w) => w.kind == XrWindowKind.chat && w.sessionId == sessionId)
        .firstOrNull;
    if (existing != null) {
      await focus(existing);
      return true;
    }
    if (chatWindowCount >= maxChatWindows) return false;
    if (!await _ensureWorkspace()) return false;
    _windows.add(
      XrWindow(
        kind: XrWindowKind.chat,
        size:
            _remembered[XrWindowKind.chat]?.size ??
            XrWindowKind.chat.defaultSize,
        serverId: serverId,
        sessionId: sessionId,
        title: title,
      ),
    );
    await _applyLayout();
    return true;
  }

  /// Whether [kind] has a window open.
  bool isOpen(XrWindowKind kind) => _windows.any((w) => w.kind == kind);

  Future<void> focus(XrWindow window) => _channel.invokeMethod<bool>('focus', {
    'id': window.id,
    'title': window.windowTitle,
  });

  /// Opens every window that was open last time.
  Future<void> recall() async {
    for (final saved in _lastOpen.toList()) {
      if (saved.kind == XrWindowKind.chat) {
        await openChat(
          serverId: saved.serverId!,
          sessionId: saved.sessionId!,
          title: saved.windowTitle,
        );
      } else {
        await open(saved.kind);
      }
    }
  }

  Future<void> close(XrWindow window) async {
    _windows.removeWhere((w) => w.id == window.id);
    if (_windows.isEmpty) return closeAll();
    _lastOpen = _snapshot();
    await _applyLayout();
  }

  // A new chat's window shows whatever the open chat is by then, so it is
  // not brought back with the saved layout.
  List<XrWindow> _snapshot() => [
    for (final w in _windows)
      if (w.kind != XrWindowKind.newChat)
        XrWindow(
          kind: w.kind,
          size: w.size,
          projectId: w.projectId,
          serverId: w.serverId,
          sessionId: w.sessionId,
          title: w.title,
        ),
  ];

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
    final layout = canvasLayout();
    notifyListeners();
    _remember();
    await _channel.invokeMethod<bool>('layout', {
      'canvasWidth': (layout.canvas.width * dpr).ceil(),
      'canvasHeight': (layout.canvas.height * dpr).ceil(),
      'windows': [
        for (final window in _windows)
          {
            'id': window.id,
            'title': window.windowTitle,
            'left': (layout.rects[window.id]!.left * dpr).round(),
            'top': (layout.rects[window.id]!.top * dpr).round(),
            'width': (window.size.width * dpr).round(),
            'height': (window.size.height * dpr).round(),
          },
      ],
    });
  }

  Future<Object?> _onNativeCall(MethodCall call) async {
    final args = call.arguments;
    if (args is! Map) return null;
    if (call.method == 'mainResized') {
      final width = args['width'];
      final height = args['height'];
      if (_main != null && width is num && height is num) {
        _main = Size(width / _dpr, height / _dpr);
        await _applyLayout();
      }
      return null;
    }
    final window = _windows.where((w) => w.id == args['id']).firstOrNull;
    if (window == null) return null;
    switch (call.method) {
      case 'windowClosed':
        await close(window);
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

  /// The current windows' places on the canvas.
  ({Size canvas, Map<String, Rect> rects}) canvasLayout() {
    final main = _main ?? Size.zero;
    return xrCanvasLayout(main, _windows, maxWidth: maxCanvasPixels / _dpr);
  }

  void _remember() {
    for (final window in _windows) {
      _remembered[window.kind] = XrWindow(
        kind: window.kind,
        size: window.size,
        projectId: window.projectId,
      );
    }
    if (_windows.isNotEmpty) _lastOpen = _snapshot();
    unawaited(_save());
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode({
        'windows': [for (final w in _remembered.values) w.toJson()],
        'open': [for (final w in _lastOpen) w.toJson()],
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
        for (final item in open)
          // Before chat windows, the list held kind names.
          if (item is String && byName[item] != null)
            XrWindow(kind: byName[item]!, size: byName[item]!.defaultSize)
          else if (XrWindow.fromJson(item) case final XrWindow window)
            window,
      ];
    }
  }
}
