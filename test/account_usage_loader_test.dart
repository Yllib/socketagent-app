import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app/widgets/account_usage_loader.dart';

void main() {
  Widget host(Future<Map<String, dynamic>?> Function() load) => MaterialApp(
    home: Scaffold(
      body: AccountUsageLoader(
        load: load,
        builder: (usage) => Text('limits ${usage['plan']}'),
      ),
    ),
  );

  testWidgets('a lost reply offers Retry and fills in when one lands', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      host(() async {
        calls++;
        if (calls == 1) throw TimeoutException('no reply');
        return {'plan': 'max'};
      }),
    );
    await tester.pump();
    expect(find.text('Retry'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(find.text('limits max'), findsOneWidget);
    expect(calls, 2);
  });

  testWidgets('keeps retrying on its own after a lost reply', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      host(() async {
        calls++;
        if (calls < 3) throw TimeoutException('no reply');
        return {'plan': 'pro'};
      }),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('limits pro'), findsOneWidget);
  });

  testWidgets('an answer with nothing to show stays empty', (tester) async {
    await tester.pumpWidget(host(() async => null));
    await tester.pump();
    expect(find.text('Retry'), findsNothing);
    expect(find.text('Usage limits'), findsNothing);
  });
}
