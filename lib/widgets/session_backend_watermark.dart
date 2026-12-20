import 'package:flutter/material.dart';

import '../config/app_theme.dart';
import '../models/agent_backend.dart';

/// Brand color for a session's backend, readable on [palette]'s background.
/// Anything other than Codex or Gemini is Claude.
Color backendColor(AppPalette palette, String? backend) => switch (backend) {
  'codex' => palette.codex,
  'gemini' => palette.gemini,
  _ => palette.claude,
};

/// The app theme around the backend's brand color, so a session's row and
/// chat window show its backend at a glance. Light mode uses the darker
/// brand variants from the palette so the accent stays readable on white.
///
/// A theme is built once for each backend color and brightness and kept:
/// every session row asks for one on every build.
ThemeData backendTheme(BuildContext context, String? backend) {
  final brightness = Theme.of(context).brightness;
  final accent = backendColor(AppPalette.of(brightness), backend);
  return _backendThemes[(brightness, accent)] ??= appTheme(
    brightness: brightness,
    accent: accent,
  );
}

final _backendThemes = <(Brightness, Color), ThemeData>{};

/// A bundled brand mark stays behind the row without changing its hit targets.
class SessionBackendWatermark extends StatelessWidget {
  const SessionBackendWatermark({
    super.key,
    required this.backend,
    required this.child,
    this.compact = false,
  });
  final String backend;
  final Widget child;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final size = compact ? 48.0 : 64.0;
    return Stack(
      children: [
        // Anchor to the session details, independent of notices below them.
        Positioned(
          top: 0,
          left: 12,
          width: size,
          height: size,
          child: IgnorePointer(
            // The tint carries the mark's faintness, so it needs no opacity
            // layer, and the 640 px file decodes at the size it is drawn.
            child: Image.asset(
              'assets/backend_logos/${isAgentBackend(backend) ? backend : 'claude'}.png',
              color: backendColor(
                context.palette,
                backend,
              ).withValues(alpha: .22),
              colorBlendMode: BlendMode.srcIn,
              cacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                  .ceil(),
              fit: BoxFit.contain,
              excludeFromSemantics: true,
            ),
          ),
        ),
        Semantics(label: '${backendName(backend)} session', child: child),
      ],
    );
  }
}
