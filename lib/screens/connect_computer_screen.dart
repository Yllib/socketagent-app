import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/server_config.dart';
import '../platform/app_platform.dart';
import '../platform/browser_session.dart';
import '../platform/web_install.dart';
import '../services/account_service.dart';
import '../services/google_auth.dart';
import 'settings/account_pin_dialogs.dart';
import '../services/chat_provider.dart';
import '../services/server_connection_probe.dart';
import 'pair_screen.dart';
import 'paywall_screen.dart';
import '../config/app_palette.dart';

enum _ConnectStage { ready, verifying, success, failure }

class ConnectComputerScreen extends StatefulWidget {
  const ConnectComputerScreen({
    super.key,
    this.firstRun = false,
    this.notice,
    @visibleForTesting this.isWebOverride,
    @visibleForTesting this.accountOverride,
  });

  final bool firstRun;

  /// Replaces the intro line, for example to explain lost computers.
  final String? notice;

  /// Overrides [AppPlatform.isWeb] in widget tests.
  final bool? isWebOverride;

  /// Supplies an [AccountService] directly in widget tests without a provider.
  final AccountService? accountOverride;

  @override
  State<ConnectComputerScreen> createState() => _ConnectComputerScreenState();
}

class _ConnectComputerScreenState extends State<ConnectComputerScreen> {
  _ConnectStage _stage = _ConnectStage.ready;
  ServerConfig? _candidate;
  // Reruns the last attempt for Try again.
  Future<void> Function()? _lastAttempt;
  // Bumped by each attempt, so a stale probe can't overwrite a newer one.
  int _attempt = 0;
  ServerProbeResult? _probe;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    // Web: back from Google's sign-in page, so the sign-in carries on.
    // Checked again in the callback: the shell around this screen may have
    // taken Google's answer first, and a second sign-in would leave for
    // Google again.
    if (BrowserGoogleAuth.returnedFromGoogle) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && BrowserGoogleAuth.returnedFromGoogle) _signIn();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: widget.firstRun
          ? null
          : AppBar(title: const Text('Connect a computer')),
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: switch (_stage) {
            _ConnectStage.ready => _buildReady(context),
            _ConnectStage.verifying => _buildVerifying(context),
            _ConnectStage.success => _buildSuccess(context),
            _ConnectStage.failure => _buildFailure(context),
          },
        ),
      ),
    );
  }

  bool get _isWeb => widget.isWebOverride ?? AppPlatform.isWeb;

  AccountService? _accountFor(BuildContext context) {
    if (widget.accountOverride case final override?) return override;
    try {
      return Provider.of<ChatProvider>(context, listen: false).account;
    } on ProviderNotFoundException {
      return null;
    }
  }

  Widget _buildReady(BuildContext context) {
    final account = _accountFor(context);
    if (account == null) return _buildReadyContent(context, null);
    return ListenableBuilder(
      listenable: account,
      builder: (context, _) => _buildReadyContent(context, account),
    );
  }

  Widget _buildReadyContent(BuildContext context, AccountService? account) {
    final theme = Theme.of(context);
    final webSignedIn = _isWeb && (account?.hasAccount ?? false);
    // A fresh install offers the account first: signing in brings back the
    // computers saved there, so most people never need a pairing code.
    final offerSignIn =
        !_isWeb && widget.firstRun && account != null && !account.hasAccount;
    final appSignedIn =
        !_isWeb && widget.firstRun && (account?.hasAccount ?? false);
    final email = account?.googleEmail;
    final syncError = account?.lastError;
    final accountNotice = account?.notice;
    final syncing = account?.syncing ?? false;
    return Center(
      key: const ValueKey('connect-ready'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Icon(
                  webSignedIn ? Icons.cloud_done_outlined : Icons.computer,
                  size: 40,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                webSignedIn
                    ? syncing
                          ? 'Syncing computers'
                          : syncError != null
                          ? 'Could not sync computers'
                          : 'No computers yet'
                    : 'Connect a computer',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                webSignedIn
                    ? '${email != null ? 'Signed in as $email.' : 'Signed in to your account.'} '
                          'Pair a computer in the mobile or desktop app while '
                          'signed in to the same Google account, then sync.'
                    : widget.notice ??
                          (_isWeb
                              ? 'Sign in with the Google account your phone uses. '
                                    'Your computers join this browser end-to-end '
                                    'encrypted.'
                              : appSignedIn
                              ? '${email != null ? 'Signed in as $email.' : 'Signed in to your account.'} '
                                    'This account has no computers yet. Scan a '
                                    'pairing code to add one.'
                              : offerSignIn
                              ? 'Already use SocketAgent? Sign in to bring back '
                                    'your computers. New here? Scan the pairing '
                                    'code your computer shows.'
                              : 'Use Claude, Codex or Gemini from this phone through an end-to-end '
                                    'encrypted connection.'),
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: widget.notice == null
                      ? theme.colorScheme.onSurfaceVariant
                      : theme.colorScheme.onSurface,
                ),
                textAlign: TextAlign.center,
              ),
              if (_isWeb && syncError != null) ...[
                const SizedBox(height: 12),
                Text(
                  syncError,
                  key: const ValueKey('web-sync-error'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: context.palette.danger,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
              if (_isWeb && accountNotice != null) ...[
                const SizedBox(height: 12),
                Text(
                  accountNotice,
                  key: const ValueKey('web-account-notice'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: context.palette.warning,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
              const SizedBox(height: 32),
              if (webSignedIn) ...[
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton.icon(
                    key: const ValueKey('web-sync-now'),
                    onPressed: syncing
                        ? null
                        : () => unawaited(account!.sync()),
                    icon: const Icon(Icons.sync),
                    label: Text(syncing ? 'Syncing...' : 'Sync now'),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: OutlinedButton.icon(
                    key: const ValueKey('web-install-help'),
                    onPressed: _openInstallHelp,
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Install SocketAgent'),
                  ),
                ),
              ] else if (_isWeb) ...[
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton.icon(
                    key: const ValueKey('web-sign-in'),
                    onPressed: _saving ? null : _signIn,
                    icon: const Icon(Icons.login),
                    label: const Text('Sign in with Google'),
                  ),
                ),
                CheckboxListTile(
                  key: const ValueKey('web-remember'),
                  value: BrowserSession.remember,
                  onChanged: _saving
                      ? null
                      : (value) => BrowserSession.setRemember(value ?? true),
                  title: const Text('Remember this browser'),
                  subtitle: const Text(
                    'Off: closing the browser signs it out. On: it signs '
                    'out after 30 days unused.',
                  ),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                ),
              ] else ...[
                if (offerSignIn) ...[
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: FilledButton.icon(
                      key: const ValueKey('sign-in'),
                      onPressed: _saving ? null : _signIn,
                      icon: const Icon(Icons.login),
                      label: const Text('Sign in with Google'),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: offerSignIn
                      ? FilledButton.tonalIcon(
                          key: const ValueKey('scan-pairing-code'),
                          onPressed: _scanPairingCode,
                          icon: const Icon(Icons.qr_code_scanner),
                          label: const Text('Scan pairing code'),
                        )
                      : FilledButton.icon(
                          key: const ValueKey('scan-pairing-code'),
                          onPressed: _scanPairingCode,
                          icon: const Icon(Icons.qr_code_scanner),
                          label: const Text('Scan pairing code'),
                        ),
                ),
                const SizedBox(height: 4),
                TextButton(
                  key: const ValueKey('use-direct-connection'),
                  onPressed: _openDirectConnection,
                  child: const Text('Use a direct connection instead'),
                ),
              ],
              // The browser build opens the install page from its Install tab.
              if (!_isWeb) ...[
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: _openInstallHelp,
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Install SocketAgent'),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              if (!_isWeb)
                Text.rich(
                  TextSpan(
                    text: 'Already installed? Run ',
                    children: [
                      TextSpan(
                        text: 'socketagent pair',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                      const TextSpan(text: ' on the computer.'),
                    ],
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVerifying(BuildContext context) {
    final relay = _candidate?.useRelay ?? true;
    return Center(
      key: const ValueKey('connect-verifying'),
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox.square(
                dimension: 52,
                child: CircularProgressIndicator(strokeWidth: 4),
              ),
              const SizedBox(height: 28),
              Text(
                'Checking the connection',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                relay
                    ? 'Waiting for the computer and verifying the encrypted relay connection…'
                    : 'Testing the address, authentication token, and encrypted direct connection…',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSuccess(BuildContext context) {
    final theme = Theme.of(context);
    final probe = _probe!;
    final candidate = _candidate!;
    final details = <String>[
      if (probe.serverVersion != null) 'SocketAgent v${probe.serverVersion}',
      if (probe.platform != null) _platformLabel(probe.platform!),
      candidate.useRelay ? 'Encrypted relay' : 'Encrypted direct connection',
    ];
    return Center(
      key: const ValueKey('connect-success'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            children: [
              Container(
                width: 78,
                height: 78,
                decoration: BoxDecoration(
                  color: Colors.green.withAlpha(28),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.check_circle,
                  size: 54,
                  color: context.palette.success,
                ),
              ),
              const SizedBox(height: 22),
              Text(
                '${candidate.name} is ready',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                details.join(' · '),
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              _VerifiedRow(
                icon: Icons.lock_outline,
                label: 'Encrypted connection verified',
              ),
              for (final backend in probe.backends)
                _VerifiedRow(
                  icon: backend.toLowerCase() == 'claude'
                      ? Icons.psychology_alt_outlined
                      : Icons.code,
                  label: '${_backendLabel(backend)} available',
                ),
              const SizedBox(height: 26),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton(
                  onPressed: _saving ? null : _saveVerifiedServer,
                  child: _saving
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(
                          widget.firstRun
                              ? 'Continue to sessions'
                              : 'Add computer',
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFailure(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      key: const ValueKey('connect-failure'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            children: [
              Icon(
                Icons.error_outline,
                size: 68,
                color: theme.colorScheme.error,
              ),
              const SizedBox(height: 18),
              Text(
                'Couldn’t connect yet',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                _error ?? 'Check the computer and try again.',
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 26),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _retry,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Try again'),
                ),
              ),
              TextButton(
                onPressed: () => setState(() {
                  _attempt++;
                  _stage = _ConnectStage.ready;
                  _candidate = null;
                  _lastAttempt = null;
                  _probe = null;
                  _error = null;
                }),
                child: const Text('Choose another connection method'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Signs in to the account, which brings back its computers. On the web
  /// it is the only way in, and it runs straight from the tap, or the
  /// browser blocks Google's popup.
  Future<void> _signIn() async {
    final account = _accountFor(context);
    if (account == null) return;
    setState(() => _saving = true);
    try {
      await signInToAccount(context, account);
    } on GoogleAuthCanceled {
      // Closed the popup; nothing to say.
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(accountErrorText(error))));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _scanPairingCode() async {
    final provider = context.read<ChatProvider>();
    final pairing = await Navigator.of(context).push<PairingResult>(
      MaterialPageRoute(
        builder: (_) => PairScreen(cryptoService: provider.crypto),
      ),
    );
    if (!mounted || pairing == null) return;
    await _connectPairing(pairing);
  }

  /// Connects directly when this phone shares the computer's network, and
  /// through the relay otherwise. The computer is saved with both sets of
  /// details and auto routing, so it keeps working wherever the phone goes.
  Future<void> _connectPairing(PairingResult pairing) async {
    _lastAttempt = () => _connectPairing(pairing);
    final attempt = ++_attempt;
    final provider = context.read<ChatProvider>();
    final sortOrder = provider.serverConfigs.length;
    final lan = lanCandidates(pairing, sortOrder);
    final relay = relayCandidate(pairing, sortOrder);
    if (_alreadyConnected(provider, [...lan, relay])) return;

    if (lan.isNotEmpty) {
      _startVerifying(lan.first);
      // A phone on another network gets no answer, so don't wait long.
      final (candidate, probe) = await _firstSuccessfulProbe(
        provider,
        lan,
        timeout: const Duration(seconds: 6),
      );
      if (!mounted || attempt != _attempt) return;
      if (probe.success) return _succeed(candidate, probe);
    }

    final relayReady = await _ensureRelayAccess(provider);
    if (!mounted || attempt != _attempt) return;
    if (!relayReady) {
      if (lan.isEmpty) {
        setState(() => _stage = _ConnectStage.ready);
      } else {
        _fail(
          lan.first,
          null,
          'Couldn’t reach the computer at ${lan.map((c) => c.host).join(' or ')}. '
          'Connect this phone to the same Wi-Fi as the computer, or use the relay to connect from anywhere.',
        );
      }
      return;
    }
    _startVerifying(relay);
    final probe = await provider.probeServerConnection(relay);
    if (!mounted || attempt != _attempt) return;
    if (probe.success) return _succeed(relay, probe);
    _fail(relay, probe, probe.message);
  }

  Future<bool> _ensureRelayAccess(ChatProvider provider) async {
    if (provider.hasCachedRelayAccess) {
      provider.refreshSubscriptionStatusIfStale();
      return true;
    }
    final signedIn = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const PaywallScreen()));
    return mounted && signedIn == true;
  }

  Future<void> _openDirectConnection() async {
    final candidate = await Navigator.of(context).push<ServerConfig>(
      MaterialPageRoute(builder: (_) => const DirectConnectionScreen()),
    );
    if (!mounted || candidate == null) return;
    final provider = context.read<ChatProvider>();
    await _verify(candidate.copyWith(sortOrder: provider.serverConfigs.length));
  }

  Future<void> _openInstallHelp() async {
    final readyToScan = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const ComputerInstallScreen()),
    );
    if (mounted && readyToScan == true) await _scanPairingCode();
  }

  Future<void> _verify(ServerConfig candidate) async {
    _lastAttempt = () => _verify(candidate);
    final attempt = ++_attempt;
    final provider = context.read<ChatProvider>();
    if (_alreadyConnected(provider, [candidate])) return;
    _startVerifying(candidate);
    final probe = await provider.probeServerConnection(candidate);
    if (!mounted || attempt != _attempt) return;
    if (probe.success) return _succeed(candidate, probe);
    _fail(candidate, probe, probe.message);
  }

  bool _alreadyConnected(ChatProvider provider, List<ServerConfig> candidates) {
    final existing = candidates.where(provider.hasServerConnection);
    if (existing.isEmpty) return false;
    _fail(
      existing.first,
      null,
      'That computer is already connected to SocketAgent.',
    );
    return true;
  }

  void _startVerifying(ServerConfig candidate) => setState(() {
    _candidate = candidate;
    _probe = null;
    _error = null;
    _stage = _ConnectStage.verifying;
  });

  void _fail(ServerConfig candidate, ServerProbeResult? probe, String? error) =>
      setState(() {
        _candidate = candidate;
        _probe = probe;
        _error = error;
        _stage = _ConnectStage.failure;
      });

  void _succeed(ServerConfig candidate, ServerProbeResult probe) {
    final suggestedName = _cleanComputerName(probe.suggestedServerName);
    setState(() {
      _probe = probe;
      _candidate = candidate.copyWith(
        name:
            suggestedName ?? (candidate.useRelay ? 'Computer' : candidate.host),
      );
      _stage = _ConnectStage.success;
    });
  }

  Future<void> _retry() async {
    final attempt = _lastAttempt;
    if (attempt == null) {
      setState(() => _stage = _ConnectStage.ready);
      return;
    }
    await attempt();
  }

  Future<void> _saveVerifiedServer() async {
    if (_saving || _candidate == null || _probe?.success != true) return;
    setState(() => _saving = true);
    final provider = context.read<ChatProvider>();
    await provider.addServer(_candidate!);
    provider.requestSessionList();
    if (!mounted) return;
    if (!widget.firstRun) Navigator.of(context).pop(_candidate);
  }
}

/// Probes [candidates] in parallel. Returns the first that connects, or else
/// the most useful failure: a computer that answered and refused says more
/// than an address that never answered.
Future<(ServerConfig, ServerProbeResult)> _firstSuccessfulProbe(
  ChatProvider provider,
  List<ServerConfig> candidates, {
  required Duration timeout,
}) {
  final done = Completer<(ServerConfig, ServerProbeResult)>();
  final failures = <(ServerConfig, ServerProbeResult)?>[
    for (final _ in candidates) null,
  ];
  for (final (index, candidate) in candidates.indexed) {
    unawaited(
      provider.probeServerConnection(candidate, timeout: timeout).then((probe) {
        if (done.isCompleted) return;
        if (probe.success) {
          done.complete((candidate, probe));
          return;
        }
        failures[index] = (candidate, probe);
        if (failures.any((failure) => failure == null)) return;
        final settled = failures.nonNulls.toList();
        done.complete(
          settled.firstWhere(
            (failure) =>
                failure.$2.failureKind != ServerProbeFailureKind.unreachable &&
                failure.$2.failureKind != ServerProbeFailureKind.timedOut,
            orElse: () => settled.first,
          ),
        );
      }),
    );
  }
  return done.future;
}

/// One direct candidate per LAN address in [pairing]. Each also carries the
/// relay details, so auto routing can move it to the relay away from home.
List<ServerConfig> lanCandidates(PairingResult pairing, int sortOrder) {
  final local = pairing.local;
  if (local == null) return const [];
  return [
    for (final host in local.hosts)
      relayCandidate(
        pairing,
        sortOrder,
      ).copyWith(name: host, host: host, useRelay: false),
  ];
}

/// The relay connection for [pairing], with the likeliest LAN address kept
/// so auto routing can switch to a direct connection later.
ServerConfig relayCandidate(PairingResult pairing, int sortOrder) {
  final local = pairing.local;
  return ServerConfig(
    id: ServerConfig.generateId(),
    name: 'Computer',
    host: local?.hosts.first ?? '',
    port: local?.port ?? 8085,
    token: local?.token ?? '',
    useRelay: true,
    autoRoute: true,
    sortOrder: sortOrder,
    relayUrl: pairing.relayUrl,
    pairingToken: pairing.pairingToken,
    serverPubkey: pairing.serverPubkey,
    pairingSecret: pairing.pairingSecret,
    transport: pairing.isV2 ? 2 : null,
  );
}

class DirectConnectionScreen extends StatefulWidget {
  const DirectConnectionScreen({super.key});

  @override
  State<DirectConnectionScreen> createState() => _DirectConnectionScreenState();
}

class _DirectConnectionScreenState extends State<DirectConnectionScreen> {
  final _host = TextEditingController();
  final _port = TextEditingController(text: '8085');
  final _token = TextEditingController();
  final _publicKey = TextEditingController();
  bool _tokenVisible = false;
  bool _keyVisible = false;
  String? _error;

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _token.dispose();
    _publicKey.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final command = TextStyle(
      fontFamily: 'monospace',
      fontWeight: FontWeight.w700,
      color: theme.colorScheme.onSurface,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Direct connection')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 30),
          children: [
            Text(
              'Scanning the pairing code already connects directly when this phone is on the computer\'s network. '
              'Use this form for another address, such as a VPN like Tailscale.',
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            Text.rich(
              TextSpan(
                text: 'Run ',
                children: [
                  TextSpan(text: 'socketagent direct', style: command),
                  const TextSpan(text: ' on the computer to see these values.'),
                ],
              ),
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _host,
              autocorrect: false,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Computer address',
                hintText: '192.168.1.20 or 100.64.0.5',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.dns_outlined),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _port,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Port',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.numbers),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _token,
              obscureText: !_tokenVisible,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Authentication token',
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.key),
                suffixIcon: IconButton(
                  onPressed: () =>
                      setState(() => _tokenVisible = !_tokenVisible),
                  icon: Icon(
                    _tokenVisible ? Icons.visibility_off : Icons.visibility,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _publicKey,
              obscureText: !_keyVisible,
              autocorrect: false,
              minLines: 1,
              maxLines: _keyVisible ? 3 : 1,
              decoration: InputDecoration(
                labelText: 'Computer public key or pairing code',
                helperText: 'Required to verify the encrypted connection',
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.verified_user_outlined),
                suffixIcon: IconButton(
                  onPressed: () => setState(() => _keyVisible = !_keyVisible),
                  icon: Icon(
                    _keyVisible ? Icons.visibility_off : Icons.visibility,
                  ),
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ],
            const SizedBox(height: 22),
            SizedBox(
              height: 50,
              child: FilledButton.icon(
                onPressed: _submit,
                icon: const Icon(Icons.network_check),
                label: const Text('Test connection'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _submit() {
    final host = _host.text.trim();
    final port = int.tryParse(_port.text.trim());
    final token = _token.text.trim();
    final publicKey = _publicKey.text.trim();
    if (host.isEmpty ||
        port == null ||
        port < 1 ||
        port > 65535 ||
        token.isEmpty ||
        publicKey.isEmpty) {
      setState(() {
        _error =
            'Enter a reachable address, valid port, authentication token, and computer public key.';
      });
      return;
    }
    Navigator.of(context).pop(
      ServerConfig(
        id: ServerConfig.generateId(),
        name: host,
        host: host,
        port: port,
        token: token,
        useRelay: false,
        serverPubkey: publicKey,
      ),
    );
  }
}

/// Stable installer downloads. publish-desktop-installer.sh in the server repo
/// repoints them at each new signed build.
const windowsServerInstallerUrl =
    'https://rubanoenterprises.com/socketagent_server_installer.exe';
const windowsDesktopAppUrl =
    'https://rubanoenterprises.com/socketagent_desktop_installer.exe';
const webAppUrl = 'https://socketagent.rbno.net';

/// Opens [url] in the browser. For an installer, that downloads it.
Future<void> openDownload(BuildContext context, String url) async {
  final opened = await launchUrl(
    Uri.parse(url),
    mode: LaunchMode.externalApplication,
  );
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('Could not open $url')));
  }
}

/// One-line Windows setup. Rerunning it over an install keeps the pairing.
const windowsInstallCommand =
    'powershell -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/Yllib/socketagent/master/install-windows.ps1 | iex"';

/// One-line macOS and Linux setup.
const unixInstallCommand =
    'curl -fsSL https://raw.githubusercontent.com/Yllib/socketagent/master/install.sh | bash';

/// Every way to install SocketAgent: the web app, the Windows desktop app,
/// and the server, by Windows installer or by command line on each OS.
/// Pops true when the user is ready to scan a new computer's pairing code.
class ComputerInstallScreen extends StatefulWidget {
  const ComputerInstallScreen({super.key});

  @override
  State<ComputerInstallScreen> createState() => _ComputerInstallScreenState();
}

class _ComputerInstallScreenState extends State<ComputerInstallScreen> {
  Future<void> _installWebApp() async {
    await WebInstall.prompt();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Install SocketAgent')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
          children: [
            Text('Web app', style: heading),
            const SizedBox(height: 8),
            _webAppAction(theme),
            if (!AppPlatform.isWindows) ...[
              const SizedBox(height: 28),
              Text('Windows desktop app', style: heading),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const ValueKey('download-desktop-app'),
                onPressed: () => openDownload(context, windowsDesktopAppUrl),
                icon: const Icon(Icons.download),
                label: const Text('Download for Windows'),
              ),
            ],
            const SizedBox(height: 28),
            Text('SocketAgent server', style: heading),
            const SizedBox(height: 4),
            const Text(
              'Runs your agents on a computer. The installer shows a pairing '
              'code when it finishes.',
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('download-server-installer'),
              onPressed: () => openDownload(context, windowsServerInstallerUrl),
              icon: const Icon(Icons.download),
              label: const Text('Windows installer'),
            ),
            const SizedBox(height: 16),
            const _InstallCommand(
              label: 'Windows, in PowerShell',
              command: windowsInstallCommand,
            ),
            const SizedBox(height: 16),
            const _InstallCommand(
              label: 'macOS and Linux, in Terminal',
              command: unixInstallCommand,
            ),
            // A browser can't scan the code; the phone app pairs instead.
            if (!AppPlatform.isWeb) ...[
              const SizedBox(height: 26),
              FilledButton.icon(
                onPressed: () => Navigator.of(context).pop(true),
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('I see the pairing code'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _webAppAction(ThemeData theme) {
    if (!AppPlatform.isWeb) {
      return OutlinedButton.icon(
        key: const ValueKey('open-web-app'),
        onPressed: () => openDownload(context, webAppUrl),
        icon: const Icon(Icons.open_in_new),
        label: const Text('socketagent.rbno.net'),
      );
    }
    if (WebInstall.installed) return const Text('Installed on this device.');
    if (WebInstall.canPrompt) {
      return OutlinedButton.icon(
        key: const ValueKey('install-web-app'),
        onPressed: _installWebApp,
        icon: const Icon(Icons.install_desktop),
        label: const Text('Install the web app'),
      );
    }
    return const Text(
      "Use your browser's menu: Install app, or Share then Add to Home "
      'Screen on iPhone.',
    );
  }
}

/// One install command with a copy button.
class _InstallCommand extends StatelessWidget {
  const _InstallCommand({required this.label, required this.command});

  final String label;
  final String command;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Expanded(
                child: SelectableText(
                  command,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                ),
              ),
              IconButton(
                tooltip: 'Copy',
                icon: const Icon(Icons.copy, size: 20),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: command));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Install command copied')),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _VerifiedRow extends StatelessWidget {
  const _VerifiedRow({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Icon(Icons.check_circle, color: context.palette.success, size: 21),
          const SizedBox(width: 10),
          Icon(icon, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(label)),
        ],
      ),
    );
  }
}

String? _cleanComputerName(String? value) {
  var name = value?.trim() ?? '';
  if (name.isEmpty) return null;
  if (name.toLowerCase().endsWith('.local')) {
    name = name.substring(0, name.length - '.local'.length);
  }
  return name.replaceAll(RegExp(r'[-_]+'), ' ').trim();
}

String _platformLabel(String value) => switch (value.toLowerCase()) {
  'win32' || 'windows' => 'Windows',
  'darwin' || 'macos' => 'macOS',
  'linux' => 'Linux',
  _ => value,
};

String _backendLabel(String value) => switch (value.toLowerCase()) {
  'claude' => 'Claude',
  'codex' => 'Codex',
  'gemini' => 'Gemini',
  _ => value,
};
