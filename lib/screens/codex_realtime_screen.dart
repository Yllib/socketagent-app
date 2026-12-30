import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_theme.dart';
import '../services/chat_provider.dart';
import '../services/codex_realtime_service.dart';
import '../widgets/call_button.dart';
import '../widgets/realtime_orb.dart';

const _voicePreferenceKey = 'codex_realtime_voice';

/// Full-screen voice call with Codex. Opens the call on arrival and ends it
/// when dismissed. Codex handoffs show as "working" while the backing model
/// runs a turn in the chat behind this screen.
/// The voice call screen stays dark in light mode: the orb and transcript are
/// drawn for a black background, so the route takes the dark Codex theme.
class CodexRealtimeScreen extends StatelessWidget {
  const CodexRealtimeScreen({super.key, this.sessionId});

  /// The Codex session to join. Null starts a new session.
  final String? sessionId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.brightness == Brightness.dark
          ? theme
          : appTheme(accent: AppPalette.dark.codex),
      child: _CodexRealtimeBody(sessionId: sessionId),
    );
  }
}

class _CodexRealtimeBody extends StatefulWidget {
  const _CodexRealtimeBody({this.sessionId});

  final String? sessionId;

  @override
  State<_CodexRealtimeBody> createState() => _CodexRealtimeScreenState();
}

class _CodexRealtimeScreenState extends State<_CodexRealtimeBody> {
  bool _closing = false;

  CodexRealtimeService get _service =>
      context.read<ChatProvider>().codexRealtime;

  @override
  void initState() {
    super.initState();
    unawaited(_begin());
  }

  Future<void> _begin() async {
    final service = _service;
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_voicePreferenceKey);
    if (!mounted) return;
    if (saved != null && saved.isNotEmpty) service.selectVoice(saved);
    service.requestVoices(sessionId: widget.sessionId);
    await service.start(sessionId: widget.sessionId);
  }

  Future<void> _end() async {
    if (_closing) return;
    _closing = true;
    await _service.stop();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _restart() async {
    final service = _service;
    await service.stop();
    if (!mounted) return;
    await service.start(sessionId: service.sessionId ?? widget.sessionId);
  }

  Future<void> _chooseVoice(String? voice) async {
    final service = _service;
    final prefs = await SharedPreferences.getInstance();
    if (voice == null) {
      await prefs.remove(_voicePreferenceKey);
    } else {
      await prefs.setString(_voicePreferenceKey, voice);
    }
    if (!mounted) return;
    service.selectVoice(voice);
    if (service.isLive) await _restart();
  }

  @override
  void dispose() {
    final service = _service;
    if (service.isLive) unawaited(service.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ChatProvider>();
    final service = provider.codexRealtime;
    return PopScope(
      canPop: !service.isLive,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_end());
      },
      child: RealtimeCallView(
        service: service,
        title: 'Codex voice',
        working: provider.isProcessing,
        trailing: _VoiceMenu(service: service, onChanged: _chooseVoice),
        onEnd: _end,
        endedActions: [
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
          const SizedBox(width: 12),
          FilledButton(
            onPressed: () => unawaited(
              service.start(sessionId: service.sessionId ?? widget.sessionId),
            ),
            child: const Text('Call again'),
          ),
        ],
      ),
    );
  }
}

/// A voice call on screen: the orb, who is talking, the transcript and the
/// controls. Shared by calls to Codex and calls from agents.
class RealtimeCallView extends StatefulWidget {
  const RealtimeCallView({
    super.key,
    required this.service,
    required this.title,
    required this.onEnd,
    required this.endedActions,
    this.endedOffer,
    this.working = false,
    this.pending = false,
    this.failure,
    this.trailing,
  });

  final CodexRealtimeService service;
  final String title;

  /// The far side is running a turn.
  final bool working;

  /// The service has not started this call yet. What it holds is from the call
  /// before, so none of that shows.
  final bool pending;

  /// Why the call never started.
  final String? failure;
  final Widget? trailing;
  final VoidCallback onEnd;

  /// Buttons once the call is over.
  final List<Widget> endedActions;

  /// Shown above [endedActions].
  final Widget? endedOffer;

  @override
  State<RealtimeCallView> createState() => _RealtimeCallViewState();
}

class _RealtimeCallViewState extends State<RealtimeCallView> {
  final _textController = TextEditingController();
  final _textFocus = FocusNode();
  bool _typing = false;

  /// Asks for focus itself. `autofocus` does nothing above the navigator, where
  /// an agent's call is shown.
  void _toggleTyping() {
    setState(() => _typing = !_typing);
    if (_typing) _textFocus.requestFocus();
  }

  void _sendTyped() {
    if (widget.service.sendText(_textController.text)) _textController.clear();
  }

  @override
  void dispose() {
    _textController.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  /// The line under the title. It counts the time, as a phone does.
  Widget _status(ThemeData theme, CodexRealtimePhase phase, bool working) {
    final failure =
        widget.failure ??
        (phase == CodexRealtimePhase.failed
            ? widget.service.error ?? 'Call failed'
            : null);
    final style = TextStyle(
      fontSize: 16,
      color: failure != null
          ? theme.colorScheme.error
          : theme.colorScheme.onSurfaceVariant,
    );
    final liveSince = widget.service.liveSince;
    if (failure == null &&
        phase == CodexRealtimePhase.live &&
        !working &&
        liveSince != null) {
      return _CallTimer(since: liveSince, style: style);
    }
    return Text(
      failure ??
          switch (phase) {
            CodexRealtimePhase.ended => 'Call ended',
            CodexRealtimePhase.live => 'Working on it',
            _ => 'Connecting',
          },
      textAlign: TextAlign.center,
      style: style,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.service,
    builder: (context, _) => _buildCall(context),
  );

  Widget _buildCall(BuildContext context) {
    final service = widget.service;
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final phase = widget.pending
        ? CodexRealtimePhase.connecting
        : service.phase;
    final live = phase == CodexRealtimePhase.live;
    final working = live && widget.working;
    final over =
        widget.failure != null ||
        phase == CodexRealtimePhase.ended ||
        phase == CodexRealtimePhase.failed;
    final transcript = widget.pending
        ? const <CodexRealtimeLine>[]
        : service.lines.reversed.toList(growable: false);

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            // Keeps the title centered, with the voice menu in the corner.
            Stack(
              alignment: Alignment.topCenter,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(24, _typing ? 12 : 44, 24, 0),
                  child: Column(
                    children: [
                      Text(
                        widget.title,
                        maxLines: _typing ? 1 : 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: _typing ? 20 : 28,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      _status(theme, phase, working),
                    ],
                  ),
                ),
                if (widget.trailing case final trailing?)
                  Positioned(top: 4, right: 8, child: trailing),
              ],
            ),
            Expanded(
              flex: 5,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Shrinks when the keyboard takes the space.
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: RealtimeOrb(
                          outputLevel: service.outputLevel,
                          inputLevel: service.inputLevel,
                          color: accent,
                          dimmed: !live,
                          working: working,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              flex: 4,
              child: transcript.isEmpty
                  ? const SizedBox.shrink()
                  : ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 4,
                      ),
                      itemCount: transcript.length,
                      itemBuilder: (context, index) {
                        final line = transcript[index];
                        final mine = line.role == 'user';
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Text(
                            line.text,
                            textAlign: mine ? TextAlign.right : TextAlign.left,
                            style: TextStyle(
                              fontSize: 15,
                              height: 1.35,
                              color: mine
                                  ? theme.colorScheme.onSurfaceVariant
                                  : Colors.white,
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (_typing && live)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _textController,
                        focusNode: _textFocus,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _sendTyped(),
                        decoration: const InputDecoration(
                          hintText: 'Type a message',
                          isDense: true,
                          border: UnderlineInputBorder(),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Send',
                      icon: const Icon(Icons.arrow_upward),
                      onPressed: _sendTyped,
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: over
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ?widget.endedOffer,
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: widget.endedActions,
                        ),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            CallButton.toggle(
                              label: 'Keyboard',
                              icon: Icons.keyboard_alt_outlined,
                              on: _typing,
                              onPressed: live ? _toggleTyping : null,
                            ),
                            CallButton.toggle(
                              label: 'Mute',
                              icon: Icons.mic_off,
                              on: service.muted,
                              onPressed: live
                                  ? () => unawaited(
                                      service.setMuted(!service.muted),
                                    )
                                  : null,
                            ),
                            CallButton.toggle(
                              label: 'Speaker',
                              icon: Icons.volume_up,
                              on: service.speakerphone,
                              onPressed: live
                                  ? () => unawaited(
                                      service.setSpeakerphone(
                                        !service.speakerphone,
                                      ),
                                    )
                                  : null,
                            ),
                          ],
                        ),
                        SizedBox(height: _typing ? 8 : 20),
                        CallButton(
                          label: 'End',
                          icon: Icons.call_end,
                          color: callRed,
                          size: _typing ? 56 : 76,
                          onPressed: widget.onEnd,
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CallTimer extends StatefulWidget {
  const _CallTimer({required this.since, required this.style});

  final DateTime since;
  final TextStyle style;

  @override
  State<_CallTimer> createState() => _CallTimerState();
}

class _CallTimerState extends State<_CallTimer> {
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final time = DateTime.now().difference(widget.since);
    String two(int value) => value.toString().padLeft(2, '0');
    final minutes = two(time.inMinutes % 60);
    final seconds = two(time.inSeconds % 60);
    return Text(
      time.inHours > 0
          ? '${time.inHours}:$minutes:$seconds'
          : '$minutes:$seconds',
      style: widget.style.copyWith(
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

class _VoiceMenu extends StatelessWidget {
  const _VoiceMenu({required this.service, required this.onChanged});

  final CodexRealtimeService service;
  final Future<void> Function(String?) onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = service.selectedVoice ?? service.defaultVoice;
    if (service.voices.isEmpty) {
      return Text(
        current ?? '',
        style: TextStyle(
          fontSize: 13,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }
    return PopupMenuButton<String>(
      tooltip: 'Voice',
      initialValue: current,
      onSelected: (voice) =>
          unawaited(onChanged(voice == service.defaultVoice ? null : voice)),
      itemBuilder: (context) => [
        for (final voice in service.voices)
          PopupMenuItem<String>(
            value: voice,
            child: Text(
              voice == service.defaultVoice ? '$voice (default)' : voice,
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              current ?? 'Voice',
              style: TextStyle(
                fontSize: 13,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            Icon(
              Icons.arrow_drop_down,
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
