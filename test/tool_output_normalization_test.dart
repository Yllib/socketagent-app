import 'dart:convert';

import 'package:app/widgets/tool_output_block.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('extracts readable text from Codex dynamic exec content items', () {
    final raw = jsonEncode([
      {
        'type': 'input_text',
        'text': 'Script completed\nWall time 0.4 seconds\nOutput:\n',
      },
      {
        'type': 'input_text',
        'text': jsonEncode({
          'chunk_id': '77b278',
          'wall_time_seconds': 0.4,
          'exit_code': 0,
          'output': '15 files changed, 291 insertions(+), 75 deletions(-)',
        }),
      },
    ]);

    expect(
      normalizeStructuredToolOutput(raw),
      'Script completed\nWall time 0.4 seconds\nOutput:\n'
      '15 files changed, 291 insertions(+), 75 deletions(-)',
    );
  });

  test('preserves ordinary JSON tool output', () {
    const raw = '{"status":"ok","output":"user data"}';
    expect(normalizeStructuredToolOutput(raw), raw);
  });

  test('extracts text from an MCP call result envelope', () {
    final raw = jsonEncode({
      'content': [
        {
          'type': 'text',
          'text':
              'Process started and monitoring enabled. Task ID: monitor-123.',
        },
      ],
      'structuredContent': null,
      '_meta': null,
    });

    expect(
      normalizeStructuredToolOutput(raw),
      'Process started and monitoring enabled. Task ID: monitor-123.',
    );
  });
  test('keeps the data an MCP result returns beside its text', () {
    final raw = jsonEncode({
      'content': [
        {'type': 'text', 'text': 'Found 1 email.'},
      ],
      'structuredContent': {
        'emails': [
          {'subject': 'Your renewal'},
        ],
      },
    });

    final normalized = normalizeStructuredToolOutput(raw);
    expect(normalized, startsWith('Found 1 email.'));
    expect(normalized, contains('Your renewal'));
    expect(parseMcpToolResult(raw)?.text, 'Found 1 email.');
  });

  test('shows MCP data once when the text is the same data as JSON', () {
    const data = {'count': 2};
    final raw = jsonEncode({
      'content': [
        {'type': 'text', 'text': jsonEncode(data)},
      ],
      'structuredContent': data,
    });

    expect(normalizeStructuredToolOutput(raw), '{"count":2}');
    expect(parseMcpToolResult(raw), isNull);
  });
}
