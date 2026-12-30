import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/app_theme.dart';
import '../models/agent_call.dart';
import '../screens/codex_realtime_screen.dart';
import '../services/agent_call_controller.dart';
import '../services/call_window.dart';
import '../services/chat_provider.dart';
import 'call_button.dart';
import 'full_screen_calls.dart';

/// Shows an agent's call above the whole app.
///
/// It sits over the navigator and not in it, because Android can show the call
/// on a locked phone. Chats and approval dialogs then stay covered, and nothing
/// under the call can be reached without unlocking.
class AgentCallOverlay extends StatelessWidget {
  const AgentCallOverlay({super.key, required this.child});

  final Widget child;

  static final _backGuard = _BackGuard();

  /// Keeps the back button from acting on the screens under a call. Runs
  /// before the app is built, since the first observer to register wins.
  static void guardBackButton() =>
      WidgetsBinding.instance.addObserver(_backGuard);

  @override
  Widget build(BuildContext context) {
    final calls = context.read<ChatProvider>().agentCalls;
    return ListenableBuilder(
      listenable: calls,
      child: child,
      builder: (context, child) {
        final ringing = calls.ringing;
        final active = calls.active;
        _backGuard.covered = calls.onScreen;
        // A wide window keeps its work in view while the call rings.
        final banner =
            active == null && MediaQuery.sizeOf(context).width >= 700;
        return Stack(
          fit: StackFit.expand,
          children: [
            ExcludeFocus(
              excluding: calls.onScreen && !banner,
              child: ExcludeSemantics(
                excluding: calls.onScreen && !banner,
                child: child!,
              ),
            ),
            if (calls.onScreen)
              Theme(
                data: appTheme(),
                child: Overlay.wrap(
                  child: _CallSurface(
                    child: active != null
                        ? _ActiveCall(calls: calls, call: active)
                        : banner
                        ? _RingingBanner(calls: calls, call: ringing!)
                        : _RingingScreen(calls: calls, call: ringing!),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _BackGuard with WidgetsBindingObserver {
  bool covered = false;

  @override
  Future<bool> didPopRoute() async => covered;
}

/// Tells Android once the call is on screen, so it can lift its cover.
class _CallSurface extends StatefulWidget {
  const _CallSurface({required this.child});

  final Widget child;

  @override
  State<_CallSurface> createState() => _CallSurfaceState();
}

class _CallSurfaceState extends State<_CallSurface> {
  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) async {
      // The app's very first frame can take a second to reach the screen.
      await binding.waitUntilFirstFrameRasterized;
      await const CallWindow().shown();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _RingingScreen extends StatelessWidget {
  const _RingingScreen({required this.calls, required this.call});

  final AgentCallController calls;
  final AgentCall call;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 48, 24, 40),
          child: Column(
            children: [
              Text(
                call.urgent ? 'Urgent call' : 'Incoming call',
                style: TextStyle(
                  fontSize: 16,
                  color: call.urgent ? colors.error : colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                call.agent,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 34, color: Colors.white),
              ),
              const SizedBox(height: 8),
              Text(
                call.source,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 32),
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        ClipOval(
                          child: Image.asset(
                            'assets/app_icon.png',
                            width: 128,
                            height: 128,
                          ),
                        ),
                        const SizedBox(height: 28),
                        Text(
                          call.reason,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 18,
                            height: 1.4,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const SizedBox(width: 16),
                  CallButton(
                    label: 'Decline',
                    icon: Icons.call_end,
                    color: callRed,
                    size: 76,
                    onPressed: () => unawaited(calls.decline()),
                  ),
                  CallButton(
                    label: 'Answer',
                    icon: Icons.call,
                    color: callGreen,
                    size: 76,
                    onPressed: () => unawaited(calls.answer()),
                  ),
                  const SizedBox(width: 16),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RingingBanner extends StatelessWidget {
  const _RingingBanner({required this.calls, required this.call});

  final AgentCallController calls;
  final AgentCall call;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.topRight,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 56, 16, 16),
        child: Material(
          color: colors.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: colors.outlineVariant),
          ),
          child: SizedBox(
            width: 360,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${call.agent} is calling',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    call.urgent ? 'Urgent. ${call.source}' : call.source,
                    style: TextStyle(
                      fontSize: 13,
                      color: call.urgent
                          ? colors.error
                          : colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    call.reason,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => unawaited(calls.decline()),
                        child: const Text('Decline'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: () => unawaited(calls.answer()),
                        icon: const Icon(Icons.call, size: 18),
                        label: const Text('Answer'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActiveCall extends StatelessWidget {
  const _ActiveCall({required this.calls, required this.call});

  final AgentCallController calls;
  final AgentCall call;

  @override
  Widget build(BuildContext context) {
    final service = calls.realtime;
    // Until the call starts, the service still holds the one before it.
    final starting = calls.connecting || service.agentCall != call;
    return RealtimeCallView(
      service: service,
      title: call.agent,
      pending: starting,
      failure: calls.error,
      onEnd: () {
        // Hanging up shows how the call ended. Closing that leaves.
        if (!starting && service.isLive) {
          unawaited(service.stop());
        } else {
          unawaited(calls.close());
        }
      },
      endedActions: [
        OutlinedButton(
          onPressed: () => unawaited(calls.close()),
          child: const Text('Close'),
        ),
      ],
      endedOffer: FullScreenCallsOffer(
        builder: (context, open) => Column(
          children: [
            Text(
              'Android shows calls as a notification when the phone is locked.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            TextButton(
              onPressed: open,
              child: const Text('Allow full-screen calls'),
            ),
          ],
        ),
      ),
    );
  }
}
