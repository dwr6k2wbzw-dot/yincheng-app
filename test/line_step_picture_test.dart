// LINE 官方帳號一步一步的圖解（老闆 2026-12-10）：每一張在手機最窄的寬度都排得下
//   flutter test test/line_step_picture_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/store_line.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/line_step_picture.dart';

void main() {
  test('圖解的步驟都在 storeLineSteps 裡、每張都有要點的那一格', () {
    for (final e in lineStepPictures.entries) {
      expect(e.key, lessThan(storeLineSteps.length));
      expect(e.value.rows.any((r) => r.hit), isTrue, reason: '第 ${e.key + 1} 步');
    }
    // 第 5 步是 App 自己的表單，不畫
    expect(lineStepPictures.containsKey(4), isFalse);
  });

  for (final w in [320.0, 390.0]) {
    testWidgets('$w 寬：每一張都不爆版', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(w, 2400);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(StorePalette.gold),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 54), // 卡片＋步驟編號佔掉的寬度
            child: Column(children: [for (final p in lineStepPictures.values) LineStepPicture(p)]),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
      expect(find.text('點這裡'), findsWidgets);
      expect(find.text('啟用 Messaging API'), findsOneWidget);
    });
  }
}
