import 'dart:ui' show Color;

import 'package:webview_flutter/webview_flutter.dart';

import 'app_platform.dart';

WebViewController webViewWithBackground(Color color) {
  final controller = WebViewController();
  // WKWebView throws on setBackgroundColor on macOS.
  if (!AppPlatform.isMacOS) controller.setBackgroundColor(color);
  return controller;
}
