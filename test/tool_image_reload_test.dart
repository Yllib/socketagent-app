import 'dart:convert';

import 'package:app/services/chat_provider.dart';
import 'package:flutter_test/flutter_test.dart';

import 'download_recovery_test.dart' show TestComputer;
import 'multi_client_prompt_test.dart' show withSession;

const _imagePath = '/home/me/.claude-assistant/tool-images/s1/toolu_1.png';
const _bytes = [1, 2, 3, 4, 5, 6];

/// The events that deliver [_bytes] for one request_file message.
List<Map<String, dynamic>> _fileEvents(Map<String, dynamic> request) {
  final base = {
    'fileId': request['fileId'],
    'transferToken': request['transferToken'],
    'fileSize': _bytes.length,
  };
  return [
    {
      ...base,
      'type': 'file_start',
      'fileName': 'toolu_1.png',
      'offsetBytes': 0,
      'fileVersion': 'v1-test',
    },
    {
      ...base,
      'type': 'file_chunk',
      'offsetBytes': 0,
      'data': base64Encode(_bytes),
    },
    {...base, 'type': 'file_complete'},
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('history sent again keeps the pictures the chat already has', () async {
    final requests = <Map<String, dynamic>>[];
    await withSession(
      onClientMessage: (msg) {
        if (msg['type'] == 'request_file') requests.add(msg);
      },
      (provider, send) async {
        final history = {
          'type': 'session_history',
          'messages': [
            {
              'role': 'tool_call',
              'toolName': 'Read',
              'toolInput': {'file_path': '/tmp/shot.png'},
              'toolUseId': 'toolu_1',
              'entryId': 'entry-1',
              'sessionSeq': 1,
              'revision': 1,
            },
            {
              'role': 'tool_image',
              'content': '',
              'toolUseId': 'toolu_1',
              'filePath': _imagePath,
              'mimeType': 'image/png',
              'entryId': 'entry-2',
              'sessionSeq': 2,
              'revision': 1,
            },
          ],
          'offset': 0,
          'total': 2,
        };
        await send(history);
        await _until(() => requests.isNotEmpty);
        for (final event in _fileEvents(requests.single)) {
          await send(event);
        }
        await _until(() => provider.messages.first.toolImageData != null);

        await send(history);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(base64Decode(provider.messages.first.toolImageData!), _bytes);
        expect(requests, hasLength(1));
      },
    );
  });

  test('a restarted app reads a saved tool image from disk', () async {
    final requests = <Map<String, dynamic>>[];
    final computer = await TestComputer.start((socket, msg, send) {
      if (msg['type'] != 'request_file') return;
      requests.add(msg);
      for (final event in _fileEvents(msg)) {
        send(socket, event);
      }
    });
    var provider = ChatProvider();
    try {
      await provider.settingsReady;
      await provider.addServer(computer.config);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final first = await provider.fetchServerFileBase64(
        _imagePath,
        serverId: 'download-test',
      );
      expect(base64Decode(first!), _bytes);
      expect(requests, hasLength(1));
      provider.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      provider = ChatProvider();
      await provider.settingsReady;
      final again = await provider.fetchServerFileBase64(
        _imagePath,
        serverId: 'download-test',
      );
      expect(base64Decode(again!), _bytes);
      expect(requests, hasLength(1));
    } finally {
      provider.dispose();
      await computer.close();
    }
  });
}

Future<void> _until(bool Function() ready) async {
  for (var i = 0; i < 100 && !ready(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(ready(), isTrue);
}
