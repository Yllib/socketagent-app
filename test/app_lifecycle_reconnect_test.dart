import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app/models/server_config.dart';
import 'package:app/services/chat_provider.dart';
import 'package:app/services/windows_local_server.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pinenacl/x25519.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Losing focus on the desktop, or pulling down the Android notification
/// shade, only makes the app inactive. Its sockets stay live, so coming back
/// must not reconnect. Only an app the OS paused can have lost them, and
/// after a long stretch out of focus the app only checks that its socket
/// still answers.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a window that only lost focus keeps its socket', () async {
    await withConnectionCount((provider, connections) async {
      final before = connections();
      provider.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      provider.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(connections(), before);
    });
  });

  for (final answers in [true, false]) {
    test('after a long stretch out of focus a socket that '
        '${answers ? 'answers is kept' : 'stays silent reconnects'}', () async {
      await withConnectionCount(answerStatus: answers, (
        provider,
        connections,
      ) async {
        provider.idleConnectionCheckAfter = const Duration(milliseconds: 200);
        final before = connections();
        provider.didChangeAppLifecycleState(AppLifecycleState.inactive);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        provider.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await Future<void>.delayed(const Duration(seconds: 6));
        expect(connections(), answers ? before : greaterThan(before));
      });
    });
  }

  test('an app the OS paused reconnects when it comes back', () async {
    await withConnectionCount((provider, connections) async {
      final before = connections();
      provider.didChangeAppLifecycleState(AppLifecycleState.inactive);
      provider.didChangeAppLifecycleState(AppLifecycleState.hidden);
      provider.didChangeAppLifecycleState(AppLifecycleState.paused);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      provider.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(connections(), greaterThan(before));
    });
  });

  test('a phone app in the background closes its connections and stays '
      'closed until it returns', () async {
    await withConnectionCount((provider, connections) async {
      provider.backgroundDisconnectAfter = const Duration(milliseconds: 200);
      final before = connections();
      _leave(provider);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(provider.connMgr.anyConnected, isFalse);
      // Longer than the 3 second retry a dropped socket gets.
      await Future<void>.delayed(const Duration(seconds: 4));
      expect(connections(), before);

      provider.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(provider.connMgr.anyConnected, isTrue);
      expect(connections(), before + 1);
    });
  });

  test('a phone app that returns before the wait keeps no timer', () async {
    await withConnectionCount((provider, connections) async {
      provider.backgroundDisconnectAfter = const Duration(milliseconds: 400);
      _leave(provider);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      provider.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(provider.connMgr.anyConnected, isTrue);
    });
  });

  test('a file still arriving keeps the connection open', () async {
    await withConnectionCount((provider, connections) async {
      provider.backgroundDisconnectAfter = const Duration(milliseconds: 200);
      // The fake computer never answers, so this stays in progress.
      unawaited(
        provider
            .fetchServerFileBase64('/tmp/a.png', serverId: 'lifecycle-server')
            .then((_) {}, onError: (Object _) {}),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      _leave(provider);
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(provider.connMgr.anyConnected, isTrue);
    });
  });

  for (final views in [true, false]) {
    test(
      'a connect asks for the session list '
      '${views ? 'through its views only' : 'when the computer has no views'}',
      () async {
        final received = <Map<String, dynamic>>[];
        await withConnectionCount(
          capabilities: {
            'connectionLog': {'version': 1},
            if (views) 'views': {'version': 2},
          },
          received: received,
          (provider, connections) async {
            provider.didChangeAppLifecycleState(AppLifecycleState.inactive);
            // The log goes out 3 seconds after an entry.
            await Future<void>.delayed(const Duration(milliseconds: 3500));
          },
        );
        int count(String type) =>
            received.where((message) => message['type'] == type).length;
        expect(count('list_sessions'), views ? 0 : 1);
        expect(count('view_set') > 0, views);

        final events = [
          for (final message in received)
            if (message['type'] == 'connection_log')
              for (final entry in message['entries'] as List)
                (entry as Map)['event'] as String,
        ];
        expect(events.first, 'log started');
        expect(events, contains(startsWith('dial direct, was disconnected')));
        expect(events, contains(startsWith('capabilities +')));
        expect(events, contains('app inactive'));
        expect(events.join('\n'), isNot(contains('127.0.0.1')));
      },
    );
  }
}

void _leave(ChatProvider provider) {
  provider.didChangeAppLifecycleState(AppLifecycleState.inactive);
  provider.didChangeAppLifecycleState(AppLifecycleState.hidden);
  provider.didChangeAppLifecycleState(AppLifecycleState.paused);
}

Future<void> withConnectionCount(
  Future<void> Function(ChatProvider provider, int Function() connections)
  body, {
  bool answerStatus = true,
  Map<String, dynamic>? capabilities,
  List<Map<String, dynamic>>? received,
}) async {
  final cache = await Directory.systemTemp.createTemp('lifecycle-test-');
  final local = await WindowsLocalServer().discover();
  SharedPreferences.setMockInitialValues({
    'windows_local_servers_seen': [
      for (final config in local) '${config.port}:${config.serverPubkey}',
    ],
  });
  final clientKey = PrivateKey.generate();
  final serverKey = PrivateKey.generate();
  FlutterSecureStorage.setMockInitialValues({
    'relay_secret_key': base64Encode(clientKey.asTypedList),
    'relay_public_key': base64Encode(clientKey.publicKey.asTypedList),
  });
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (_) async => cache.path,
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('flutter_tts'),
    (_) async => null,
  );

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final sockets = <WebSocket>[];
  final firstConnection = Completer<void>();
  final box = Box(myPrivateKey: serverKey, theirPublicKey: clientKey.publicKey);
  server.listen((request) async {
    final socket = await WebSocketTransformer.upgrade(request);
    sockets.add(socket);
    socket.add(jsonEncode({'type': 'key_exchange_ack'}));
    void reply(Map<String, dynamic> message) {
      final sealed = box.encrypt(
        Uint8List.fromList(utf8.encode(jsonEncode(message))),
      );
      socket.add(
        jsonEncode({
          'n': base64Encode(sealed.nonce),
          'c': base64Encode(sealed.cipherText),
        }),
      );
    }

    if (capabilities != null) {
      reply({'type': 'server_capabilities', ...capabilities});
    }
    socket.listen((raw) {
      if (!answerStatus || raw is! String) return;
      final envelope = jsonDecode(raw) as Map<String, dynamic>;
      if (envelope['n'] is! String) return;
      final message = jsonDecode(
        utf8.decode(
          box.decrypt(
            ByteList(base64Decode(envelope['c'] as String)),
            nonce: base64Decode(envelope['n'] as String),
          ),
        ),
      );
      if (message is! Map<String, dynamic>) return;
      received?.add(message);
      if (message['type'] == 'get_status_sync') reply({'type': 'status_sync'});
    });
    if (!firstConnection.isCompleted) firstConnection.complete();
  });

  final provider = ChatProvider();
  try {
    await provider.settingsReady;
    await provider.addServer(
      ServerConfig(
        id: 'lifecycle-server',
        name: 'Lifecycle',
        host: '127.0.0.1',
        port: server.port,
        token: 'test-token',
        serverPubkey: base64Encode(serverKey.publicKey.asTypedList),
      ),
    );
    await firstConnection.future.timeout(const Duration(seconds: 5));
    provider.resumeSession('lifecycle-session', serverId: 'lifecycle-server');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await body(provider, () => sockets.length);
  } finally {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    provider.dispose();
    for (final socket in sockets) {
      await socket.close();
    }
    await server.close(force: true);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await cache.delete(recursive: true);
  }
}
