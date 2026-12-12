import 'package:app/services/desktop_popouts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Files dropped on a pop-out window reach the chat in that window only.
void main() {
  Future<void> fromRunner(String method, Map<String, Object> args) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            'socketagent/popout',
            const StandardMethodCodec().encodeMethodCall(
              MethodCall(method, args),
            ),
            (_) {},
          );

  testWidgets('a drop goes to the chat in the window it landed on', (
    tester,
  ) async {
    final popouts = DesktopPopouts();
    final dropped = <int, List<String>>{};
    Widget window(int viewId) => DesktopPopoutScope(
      viewId: viewId,
      popouts: popouts,
      child: Builder(
        builder: (context) => DesktopPopoutFileDrop(
          scope: DesktopPopoutScope.maybeOf(context)!,
          enabled: true,
          onDrop: (paths) => dropped[viewId] = paths,
          builder: (context, over) => Text(over ? 'over $viewId' : 'idle'),
        ),
      ),
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Column(children: [window(1), window(2)]),
      ),
    );

    await fromRunner('fileDrag', {'viewId': 2, 'over': true});
    await tester.pump();
    expect(find.text('over 2'), findsOneWidget);
    expect(find.text('over 1'), findsNothing);

    await fromRunner('fileDrag', {'viewId': 2, 'over': false});
    await fromRunner('fileDrop', {
      'viewId': 2,
      'paths': [r'C:\Users\me\notes.txt'],
    });
    await tester.pump();
    expect(dropped, {
      2: [r'C:\Users\me\notes.txt'],
    });
    expect(find.text('idle'), findsNWidgets(2));
  });
}
