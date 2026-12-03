import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/widgets/number_field.dart';

// 數字欄（公版試用報告 2026-12-02：-500 變 500、12.5 變 125、低消打 abc300 都沒有提示）
void main() {
  group('哪些修改不收、為什麼', () {
    test('負號、字母不收', () {
      expect(numberEditProblem('', '-500'), '不能填負數');
      expect(numberEditProblem('', '－500', negative: '退貨請打開開關'), '退貨請打開開關');
      expect(numberEditProblem('', 'abc300'), '只能填數字');
      expect(numberEditProblem('300', '300元'), '只能填數字');
    });

    test('新打小數點不收；原本就有小數的舊資料照樣可以改', () {
      expect(numberEditProblem('12', '12.5'), '只能填整數');
      expect(numberEditProblem('12.5', '12.'), isNull);
      expect(numberEditProblem('12.5', '12.55'), isNull);
      expect(numberEditProblem('1.5', '1.5.'), '小數點只能有一個');
      expect(numberEditProblem('', '0.5', decimals: true), isNull);
    });

    test('全形數字、全形小數點照樣收（換成半形）', () {
      expect(halfWidthNumber('１２３４'), '1234');
      expect(halfWidthNumber('１，２００'), '1,200');
      expect(numberEditProblem('', '１２００'), isNull);
      expect(numberEditProblem('', '１２．５'), '只能填整數');
    });

    test('逗號可以；位數上限不算逗號；不收逗號的欄位會說', () {
      expect(numberEditProblem('', '1,200'), isNull);
      expect(numberEditProblem('', '1,200', grouping: false), '只能填數字，不用逗號');
      expect(numberEditProblem('', '123456', maxDigits: 6), isNull);
      expect(numberEditProblem('', '1234567', maxDigits: 6), '最多 6 位數');
    });
  });

  testWidgets('打了不收的字：欄位不變、下面寫原因；提示留 4 秒', (tester) async {
    final c = TextEditingController(text: '500');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: NumberField(
              controller: c,
              decoration: const InputDecoration(labelText: '現金'))),
    ));
    await tester.enterText(find.byType(TextField), '-500');
    await tester.pump();
    expect(c.text, '500');
    expect(find.text('不能填負數'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '12.5');
    await tester.pump();
    expect(c.text, '500');
    expect(find.text('只能填整數'), findsOneWidget);

    // 接著打對了，提示照樣留著（打 12.5 時「5」照收，要讓人看得到為什麼變 125）
    await tester.enterText(find.byType(TextField), '１２００');
    await tester.pump();
    expect(c.text, '1200');
    expect(find.text('只能填整數'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    expect(find.text('只能填整數'), findsNothing);
  });
}
