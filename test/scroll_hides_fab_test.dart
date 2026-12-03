import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/widgets/scroll_hides_fab.dart';

// 往下捲收起按鈕；清單變短到不能捲時要放回來（第四批驗收 2026-12-03：刪掉唯一一天的營收後按鈕不見）
void main() {
  Widget page(int items) => MaterialApp(
        home: ScrollHidesFab(
          builder: (_, showFab) => Scaffold(
            floatingActionButton: showFab
                ? FloatingActionButton.extended(onPressed: () {}, label: const Text('登記營收'))
                : null,
            body: ListView(children: [
              for (var i = 0; i < items; i++) SizedBox(height: 80, child: Text('第 $i 天')),
            ]),
          ),
        ),
      );

  testWidgets('往下捲收起來，往上捲放回來', (tester) async {
    await tester.pumpWidget(page(40));
    expect(find.text('登記營收'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('登記營收'), findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, 200));
    await tester.pumpAndSettle();
    expect(find.text('登記營收'), findsOneWidget);
  });

  testWidgets('捲到一半清單變短（刪到剩一筆、變空）：按鈕放回來', (tester) async {
    await tester.pumpWidget(page(40));
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('登記營收'), findsNothing);

    await tester.pumpWidget(page(1));
    await tester.pumpAndSettle();
    expect(find.text('登記營收'), findsOneWidget);

    await tester.pumpWidget(page(0));
    await tester.pumpAndSettle();
    expect(find.text('登記營收'), findsOneWidget);
  });
}
