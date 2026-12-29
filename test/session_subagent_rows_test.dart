import 'package:app/models/message.dart';
import 'package:app/models/session_grouping.dart';
import 'package:app/services/session_list_loader.dart';
import 'package:app/widgets/active_tasks_pane.dart';
import 'package:app/widgets/session_header_parts.dart';
import 'package:app/widgets/session_subagent_rows.dart';
import 'package:app/widgets/subagent_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:app/services/chat_provider.dart';

import 'multi_client_prompt_test.dart' show withSession;

const _outer = SessionSubagent(
  toolUseId: 'outer',
  description: 'Projector',
  model: 'claude-fable-5-2',
);
const _inner = SessionSubagent(
  toolUseId: 'inner',
  description: 'Beat map',
  model: 'claude-opus-5-6',
  parentToolUseId: 'outer',
);
const _orphan = SessionSubagent(
  toolUseId: 'orphan',
  description: 'Colors',
  parentToolUseId: 'finished',
);

Map<String, dynamic> _row({bool running = true}) => {
  'id': 'chat',
  'title': 'Duo trial',
  'cwd': '/tmp',
  'createdAt': '2026-12-29T12:00:00Z',
  'lastActive': '2026-12-29T12:00:00Z',
  'messagePreview': '',
  'running': running,
  'notifyUser': true,
  'model': 'claude-opus-5-6',
  'subagents': [
    _outer.toJson(),
    _inner.toJson(),
    {'description': 'no id'},
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a listed chat keeps its subagents and its notification choice',
    () async {
      final live = (await loadSessionList([_row(running: false)])).single;
      expect(live.subagents.map((s) => s.toolUseId), ['outer', 'inner']);
      expect(live.notifyUser, isTrue);
      expect(live.model, 'claude-opus-5-6');

      // A chat list saved on the phone says nothing about what runs now.
      final cached = (await loadSessionList([_row()], cached: true)).single;
      expect(cached.subagents, isEmpty);
      expect(cached.model, 'claude-opus-5-6');
    },
  );

  test('a chat whose subagents work on stays in a collapsed group', () {
    final chat = Session.fromJson(_row(running: false));
    final kept = filterSessionForest([
      SessionTreeNode(chat),
    ], (session) => session.running || session.subagents.isNotEmpty);
    expect(kept.single.session, chat);
  });

  testWidgets('rows nest under the subagent that started them and open it', (
    tester,
  ) async {
    expect(
      SessionSubagentRows.nested([
        _inner,
        _orphan,
        _outer,
      ]).map((row) => (row.subagent.toolUseId, row.depth)),
      [('orphan', 0), ('outer', 0), ('inner', 1)],
    );

    SessionSubagent? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SessionSubagentRows(
            subagents: const [_outer, _inner],
            onOpen: (subagent) => opened = subagent,
          ),
        ),
      ),
    );
    expect(find.text('Fable 5.2'), findsOneWidget);
    expect(find.text('Opus 5.6'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Beat map')).dx,
      greaterThan(tester.getTopLeft(find.text('Projector')).dx),
    );
    await tester.tap(find.text('Beat map'));
    expect(opened, _inner);
  });

  testWidgets('the card and the activity panel name the model', (tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<ChatProvider>(
        create: (_) => ChatProvider(),
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                SubAgentCard(
                  message: ChatMessage.toolCall(
                    tool: 'Agent',
                    input: {
                      'description': 'Projector',
                      'model': 'claude-fable-5-2',
                    },
                    toolUseId: 'outer',
                  ),
                  childMessages: const [],
                  isRunning: true,
                ),
                const ActiveTasksPane(
                  backgroundTasks: {},
                  subagentTasks: {
                    'inner': {
                      'description': 'Beat map',
                      'status': 'running',
                      'model': 'gpt-6.3-astra',
                    },
                  },
                  workflowTasks: {},
                  messages: [],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Fable 5.2'), findsOneWidget);
    expect(find.text('GPT-6.3 Astra'), findsOneWidget);
  });

  test('short model names', () {
    expect(shortModelName('fable'), 'Fable');
    expect(shortModelName('claude-sonnet-4-5-20250929'), 'Sonnet 4.5');
    expect(shortModelName('gpt-6.3-astra'), 'GPT-6.3 Astra');
    expect(shortModelName('claude-opus-5-6'), 'Opus 5.6');
    expect(shortModelName('claude-opus-5'), 'Opus 5');
    expect(shortModelName('claude-fable-5-1[1m]'), 'Fable 5.1');
    expect(shortModelName('gemini-4-neon'), 'Gemini 4 Neon');
  });

  test('the scroll target waits for its own chat, and clears once', () async {
    await withSession((provider, send) async {
      final id = provider.activeSessionId!;
      final server = provider.activeSessionServerId ?? '';
      provider.focusToolCard('outer', sessionId: 'other', serverId: server);
      expect(provider.notificationTranscriptFocus, isNull);
      provider.focusToolCard('outer', sessionId: id, serverId: server);
      final focus = provider.notificationTranscriptFocus!;
      expect(focus.toolUseId, 'outer');
      provider.clearNotificationTranscriptFocus(focus);
      expect(provider.notificationTranscriptFocus, isNull);
    });
  });
}
