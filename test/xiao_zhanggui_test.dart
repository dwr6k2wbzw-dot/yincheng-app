// 小掌櫃（老闆 2026-12-15「小小的掌櫃人 logo 人，坐在辦公椅上打電腦」）：公版 AI 客服開場的小動畫
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/xiao_zhanggui.dart';

Widget _wrap({bool reduce = false, int loops = 3}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduce),
        child: Scaffold(body: Center(child: XiaoZhanggui(loops: loops))),
      ),
    );

void main() {
  for (final light in [false, true]) {
    testWidgets('${light ? '淺色' : '深色'}：打幾輪就停在打完的那一格，不會一直動', (tester) async {
      AppColors.p = light ? StorePalette.light : StorePalette.gold;
      await tester.pumpWidget(_wrap());
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.hasRunningAnimations, isTrue);
      // 三輪約 15 秒
      await tester.pump(const Duration(seconds: 16));
      expect(tester.hasRunningAnimations, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('點一下再打一次', (tester) async {
    await tester.pumpWidget(_wrap(loops: 1));
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
    await tester.tap(find.byType(XiaoZhanggui));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
  });

  testWidgets('系統「減少動態效果」：不動，點了也不動', (tester) async {
    await tester.pumpWidget(_wrap(reduce: true));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.hasRunningAnimations, isFalse);
    await tester.tap(find.byType(XiaoZhanggui));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('讀螢幕的人不會讀到它（只是裝飾）', (tester) async {
    final h = tester.ensureSemantics();
    await tester.pumpWidget(_wrap(reduce: true));
    expect(find.descendant(of: find.byType(XiaoZhanggui), matching: find.byType(ExcludeSemantics)), findsOneWidget);
    h.dispose();
  });
}
