import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/widgets/unsaved_guard.dart';

/// 改了還沒存就按返回先問（掌櫃功能測試 #20）
void main() {
  Future<void> open(WidgetTester tester, bool Function() dirty) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => UnsavedGuard(
                dirty: dirty,
                child: Scaffold(
                    appBar: AppBar(title: const Text('表單')),
                    body: const Text('內容')),
              ),
            )),
            child: const Text('打開'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打開'));
    await tester.pumpAndSettle();
    expect(find.text('表單'), findsOneWidget);
  }

  testWidgets('沒改過：按返回直接離開', (tester) async {
    await open(tester, () => false);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('還沒儲存，要離開嗎？'), findsNothing);
    expect(find.text('表單'), findsNothing);
  });

  testWidgets('改過：先問，留下來就還在這頁，不存離開才離開', (tester) async {
    await open(tester, () => true);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('還沒儲存，要離開嗎？'), findsOneWidget);
    await tester.tap(find.byKey(const Key('unsaved-stay')));
    await tester.pumpAndSettle();
    expect(find.text('表單'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('unsaved-leave')));
    await tester.pumpAndSettle();
    expect(find.text('表單'), findsNothing);
    expect(find.text('打開'), findsOneWidget);
  });
}
