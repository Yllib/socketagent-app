import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../config/app_palette.dart';

/// The three-dot menu on a running tool or subagent card. Moving the task to
/// the background lets the agent carry on while it keeps running, like
/// Ctrl+B in Claude Code. Interrupt is for a tool that cannot do that: the
/// agent carries on, usually without the call's result. Stop ends just this
/// task, not the turn. Each entry shows only when its callback is given.
class RunningTaskMenu extends StatelessWidget {
  const RunningTaskMenu({
    super.key,
    this.onBackground,
    this.onInterrupt,
    this.onStop,
  });

  final VoidCallback? onBackground;
  final VoidCallback? onInterrupt;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<void>(
      tooltip: 'More',
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 180),
      icon: Icon(Icons.more_vert, size: 18, color: context.palette.textMuted),
      style: IconButton.styleFrom(
        minimumSize: const Size(28, 28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      itemBuilder: (_) => [
        if (onBackground case final onBackground?)
          PopupMenuItem<void>(
            onTap: onBackground,
            child: const ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.low_priority, size: 20),
              title: Text('Run in background'),
            ),
          ),
        if (onInterrupt case final onInterrupt?)
          PopupMenuItem<void>(
            onTap: onInterrupt,
            child: const ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.flash_on, size: 20),
              title: Text('Interrupt'),
              subtitle: Text(
                'The agent carries on. This call may be lost.',
                style: TextStyle(fontSize: 11),
              ),
            ),
          ),
        if (onStop case final onStop?)
          PopupMenuItem<void>(
            onTap: onStop,
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.stop_circle_outlined,
                size: 20,
                color: context.palette.shade(Colors.red, 300),
              ),
              title: const Text('Stop'),
            ),
          ),
      ],
    );
  }
}

/// Marks a tool card whose work moved to the background.
class BackgroundBadge extends StatelessWidget {
  const BackgroundBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: context.palette.yellow.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        'BG',
        style: GoogleFonts.jetBrainsMono(
          fontSize: 9,
          fontWeight: FontWeight.bold,
          color: context.palette.yellow,
        ),
      ),
    );
  }
}
