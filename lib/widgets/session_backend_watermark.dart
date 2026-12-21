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
ThemeData backendTheme(BuildContext context, String? backend) {
  final brightness = Theme.of(context).brightness;
  final accent = backendColor(AppPalette.of(brightness), backend);
  // Building a theme seeds a whole tonal palette, and every session row asks
  // for one on each rebuild. There are only a few backend and brightness
  // pairs, so keep each theme once built.
  return _backendThemes.putIfAbsent((
    brightness,
    accent,
  ), () => appTheme(brightness: brightness, accent: accent));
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
  Widget build(BuildContext context) => Stack(
    children: [
      // Anchor to the session details, independent of notices below them.
      Positioned(
        top: 0,
        left: 12,
        width: compact ? 48 : 64,
        height: compact ? 48 : 64,
        child: IgnorePointer(
          // The faintness is in the tint's alpha rather than an Opacity
          // widget, which would draw every row's mark into its own offscreen
          // layer. The 640 px source is decoded at the size it shows.
          child: Image.asset(
            'assets/backend_logos/${isAgentBackend(backend) ? backend : 'claude'}.png',
            color: _faint(backendColor(context.palette, backend)),
            colorBlendMode: BlendMode.srcIn,
            cacheWidth:
                ((compact ? 48 : 64) * MediaQuery.devicePixelRatioOf(context))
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

Color _faint(Color color) => color.withValues(alpha: color.a * .22);
