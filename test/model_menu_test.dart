import 'package:app/models/model_catalog.dart';
import 'package:app/widgets/session_header_parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<List<ModelPick?>> open(
    WidgetTester tester, {
    bool canSwitch = true,
    Map<String, List<ModelChoice>> others = const {
      'codex': [ModelChoice('gpt-x', 'GPT X')],
      'gemini': [],
    },
  }) async {
    final picked = <ModelPick?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PopupMenuButton<ModelPick>(
            onSelected: picked.add,
            itemBuilder: (context) => modelMenuItems(
              context,
              const [
                {'value': 'claude-opus', 'displayName': 'Opus'},
              ],
              'claude-opus',
              otherHarnesses: others,
              canSwitch: canSwitch,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(PopupMenuButton<ModelPick>));
    await tester.pumpAndSettle();
    return picked;
  }

  testWidgets('the chat\'s own section starts open and the others closed', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Anthropic'), findsOneWidget);
    expect(find.text('OpenAI'), findsOneWidget);
    expect(find.text('Google'), findsOneWidget);
    expect(find.text('Opus'), findsOneWidget);
    expect(find.text('GPT X'), findsNothing);

    // Opening one section closes the one that was open.
    await tester.tap(find.text('OpenAI'));
    await tester.pumpAndSettle();
    expect(find.text('GPT X'), findsOneWidget);
    expect(find.text('Opus'), findsNothing);
  });

  testWidgets('another harness\'s model moves the chat there', (tester) async {
    final picked = await open(tester);
    await tester.tap(find.text('OpenAI'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GPT X'));
    await tester.pumpAndSettle();
    expect(picked, [(backend: 'codex', model: 'gpt-x')]);

    // A harness whose models have not arrived offers its default.
    await tester.tap(find.byType(PopupMenuButton<ModelPick>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Google'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Default model'));
    await tester.pumpAndSettle();
    expect(picked.last, (backend: 'gemini', model: null));
  });

  testWidgets('other harnesses cannot be picked while the chat works', (
    tester,
  ) async {
    final picked = await open(tester, canSwitch: false);
    await tester.tap(find.text('OpenAI'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GPT X'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(picked, isEmpty);

    await tester.tap(find.text('Anthropic'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Opus'));
    await tester.pumpAndSettle();
    expect(picked, [(backend: null, model: 'claude-opus')]);
  });

  testWidgets('a computer with one harness gets a plain list', (tester) async {
    final picked = await open(tester, others: const {});
    expect(find.text('Anthropic'), findsNothing);
    await tester.tap(find.text('Opus'));
    await tester.pumpAndSettle();
    expect(picked, [(backend: null, model: 'claude-opus')]);
  });
}
