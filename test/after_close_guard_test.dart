// 連按兩下「儲存」：第二下不能落到後面那一頁（實測 2026-12-30 C05、第三份報告 操作 4）
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/widgets/after_close_guard.dart';

void main() {
  testWidgets('關頁後馬上又按同一個地方：不收；按別的地方、過了 0.4 秒都照常；對話框、底部面板也一樣', (tester) async {
    final seen = AfterCloseObserver();
    var tab = 0, top = 0;
    Widget bottom(String text, VoidCallback on) =>
        Align(alignment: Alignment.bottomCenter, child: SizedBox(width: 300, height: 60, child: ElevatedButton(onPressed: on, child: Text(text))));
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [seen],
      builder: (c, child) => AfterCloseGuard(observer: seen, child: child!),
      home: Builder(
        builder: (c) => Scaffold(
          body: Column(children: [
            ElevatedButton(onPressed: () => top++, child: const Text('上面')),
            ElevatedButton(
                onPressed: () => Navigator.push(c, MaterialPageRoute<void>(builder: (p) => Scaffold(body: bottom('儲存', () => Navigator.pop(p))))),
                child: const Text('開一頁')),
            ElevatedButton(
                onPressed: () => showModalBottomSheet<void>(context: c, builder: (p) => SizedBox(height: 200, child: bottom('存好', () => Navigator.pop(p)))),
                child: const Text('開面板')),
            Expanded(child: bottom('分頁', () => tab++)),
          ]),
        ),
      ),
    ));
    for (final (open, save) in [('開一頁', '儲存'), ('開面板', '存好')]) {
      final was = tab;
      await tester.tap(find.text(open));
      await tester.pumpAndSettle();
      final at = tester.getCenter(find.text(save));
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.tapAt(at + const Offset(6, 4)); // 手指第二下會差一點點
      await tester.pump(const Duration(milliseconds: 50));
      expect(tab, was, reason: '$open：第二下不能按到分頁');
      final t = top;
      await tester.tapAt(tester.getCenter(find.text('上面')));
      expect(top, t + 1, reason: '別的地方馬上就能按');
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tapAt(at);
      await tester.pump();
      expect(tab, was + 1, reason: '過一下就照常');
    }
  });
}
