import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app/models/message.dart';
import 'package:app/widgets/socketagent_tool_card.dart';
import 'package:app/widgets/tool_output_block.dart';

import 'multi_client_prompt_test.dart' show withSession;

ChatMessage _running(String tool, {bool backgrounded = false}) => ChatMessage(
  id: 'call-1',
  sender: MessageSender.assistant,
  type: MessageType.toolCall,
  timestamp: DateTime(2026),
  toolName: tool,
  toolInput: const {'action': 'run'},
  toolUseId: 'call-1',
  toolStreaming: true,
)..isBackgrounded = backgrounded;

Widget _app(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a running tool card runs in the background from its menu', (
    tester,
  ) async {
    var moved = 0;
    await tester.pumpWidget(
      _app(
        ToolOutputBlock(
          message: _running('Computers'),
          runningActions: (onBackground: () => moved++, onInterrupt: null),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Interrupt'), findsNothing);
    await tester.tap(find.text('Run in background'));
    expect(moved, 1);
  });

  testWidgets('a tool that cannot move offers Interrupt', (tester) async {
    var interrupted = 0;
    await tester.pumpWidget(
      _app(
        ToolOutputBlock(
          message: _running('mcp__gmail__search'),
          runningActions: (
            onBackground: null,
            onInterrupt: () => interrupted++,
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Run in background'), findsNothing);
    await tester.tap(find.text('Interrupt'));
    expect(interrupted, 1);
  });

  test('the menu depends on the tool and on what the server can do', () async {
    final sent = <Map<String, dynamic>>[];
    await withSession((provider, send) async {
      await send({'type': 'session_state_changed', 'state': 'running'});
      await send({
        'type': 'tool_call',
        'tool': 'mcp__app__Computers',
        'toolUseId': 'call-1',
        'input': {'action': 'run'},
      });
      await send({
        'type': 'tool_call',
        'tool': 'mcp__gmail__search',
        'toolUseId': 'call-2',
        'input': <String, dynamic>{},
      });
      ChatMessage card(String id) =>
          provider.messages.singleWhere((m) => m.toolUseId == id);

      // A server without tool controls keeps these cards without a menu.
      expect(provider.runningToolActions(card('call-1')), isNull);
      expect(provider.runningToolActions(card('call-2')), isNull);

      await send({
        'type': 'server_capabilities',
        'backends': ['claude'],
        'toolControls': {'version': 1},
      });
      provider.runningToolActions(card('call-1'))!.onBackground!();
      final other = provider.runningToolActions(card('call-2'))!;
      expect(other.onBackground, isNull);
      other.onInterrupt!();
      // The fake server reads them off a real socket.
      while (!sent.any((m) => m['type'] == 'interrupt_tool')) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(
        sent.where((m) => m['type'] == 'background_task').single['toolUseId'],
        'call-1',
      );
      expect(
        sent.where((m) => m['type'] == 'interrupt_tool').single['tool'],
        'mcp__gmail__search',
      );
    }, onClientMessage: sent.add);
  });

  testWidgets('a call in the background shows BG and no menu', (tester) async {
    await tester.pumpWidget(
      _app(
        SocketAgentToolCard(
          message: _running('AgentSession', backgrounded: true),
          runningActions: (onBackground: () {}, onInterrupt: null),
        ),
      ),
    );
    expect(find.text('BG'), findsOneWidget);
    expect(find.byIcon(Icons.more_vert), findsNothing);
  });
}
