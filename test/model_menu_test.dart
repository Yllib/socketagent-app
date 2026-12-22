import 'package:app/models/model_catalog.dart';
import 'package:app/widgets/session_header_parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<List<ModelPick?>> picks(
    WidgetTester tester, {
    required bool canSwitch,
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
              otherHarnesses: const {
                'codex': [ModelChoice('gpt-x', 'GPT X')],
                'gemini': [],
              },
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

  testWidgets('another harness\'s model moves the chat there', (tester) async {
    final picked = await picks(tester, canSwitch: true);
    expect(find.text('Codex'), findsOneWidget);
    expect(find.text('Gemini'), findsOneWidget);

    await tester.tap(find.text('GPT X'));
    await tester.pumpAndSettle();
    expect(picked, [(backend: 'codex', model: 'gpt-x')]);

    // A harness whose models have not arrived offers its default.
    await tester.tap(find.byType(PopupMenuButton<ModelPick>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Default model'));
    await tester.pumpAndSettle();
    expect(picked.last, (backend: 'gemini', model: null));
  });

  testWidgets('other harnesses cannot be picked while the chat works', (
    tester,
  ) async {
    final picked = await picks(tester, canSwitch: false);
    await tester.tap(find.text('GPT X'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(picked, isEmpty);

    await tester.tap(find.text('Opus'));
    await tester.pumpAndSettle();
    expect(picked, [(backend: null, model: 'claude-opus')]);
  });
}
