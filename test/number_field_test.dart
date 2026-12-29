import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/widgets/number_field.dart';

// 數字欄（公版試用報告 2026-12-02：-500 變 500、12.5 變 125、低消打 abc300 都沒有提示）
void main() {
  group('哪些修改不收、為什麼', () {
    test('負號、字母不收', () {
      expect(numberEditProblem('', '-500'), '不能打負號');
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

  // 第四批驗收 2026-12-03：打 600.5 變成 6005（客人看到錯的低消；營收、進貨金額也一樣）
  group('整數欄打了小數點，接著打的數字也不收', () {
    TextEditingValue at(String t, [int? caret]) =>
        TextEditingValue(text: t, selection: TextSelection.collapsed(offset: caret ?? t.length));
    late List<String> problems;
    late DateTime now;
    late NumberInputGuard g;
    setUp(() {
      problems = [];
      now = DateTime(2026, 12, 3, 12);
      g = NumberInputGuard(onProblem: problems.add, now: () => now);
    });
    TextEditingValue type(TextEditingValue cur, String chars) {
      for (final ch in chars.split('')) {
        final o = cur.selection.baseOffset;
        cur = g.formatEditUpdate(cur, at(cur.text.substring(0, o) + ch + cur.text.substring(o), o + 1));
      }
      return cur;
    }

    test('一個字一個字打 600.5 → 600，不會變 6005', () {
      expect(type(at(''), '600.5').text, '600');
      expect(problems, [numberIntegerOnly, numberFractionDropped]);
    });

    test('12.00 → 12，不會變 1200；全形數字也一樣', () {
      expect(type(at(''), '12.00').text, '12');
      expect(type(at(''), '３．５').text, '3');
    });

    test('刪掉一個字、或游標移到別的地方，就照常打', () {
      var cur = type(at(''), '60.');
      cur = g.formatEditUpdate(cur, at('6')); // 刪掉 0
      expect(type(cur, '5').text, '65');

      cur = type(at(''), '600.');
      cur = g.formatEditUpdate(cur, at('600', 0)); // 只移游標（打字時才會叫到這裡，這裡模擬移完的狀態）
      expect(type(at('600', 0), '1').text, '1600');
    });

    test('過了 4 秒就照常打（提示也已經收掉了）', () {
      var cur = type(at(''), '600.');
      now = now.add(const Duration(seconds: 5));
      expect(type(cur, '5').text, '6005');
    });

    // GPT63-01、07：營收打 -500 變成 500、盤點打 -3 變成 3
    test('一個字一個字打 -500 → 空白，不會變成 500', () {
      expect(type(at(''), '-500').text, '');
      expect(problems, ['不能打負號', '不能打負號，後面的數字沒有打進去', '不能打負號，後面的數字沒有打進去', '不能打負號，後面的數字沒有打進去']);
    });

    test('負號擋下後刪字或過 4 秒就照常打；小數欄（盤點）也擋', () {
      var cur = type(at(''), '-');
      now = now.add(const Duration(seconds: 5));
      expect(type(cur, '3').text, '3');
      final d = NumberInputGuard(onProblem: problems.add, decimals: true, negative: '庫存不能打負號', now: () => now);
      var c2 = at('');
      for (final ch in '-3.5'.split('')) {
        final o = c2.selection.baseOffset;
        c2 = d.formatEditUpdate(c2, at(c2.text.substring(0, o) + ch + c2.text.substring(o), o + 1));
      }
      expect(c2.text, ''); // 負號後面的 3.5 都不收，不會變成 .5
      expect(problems.last, '庫存不能打負號，後面的數字沒有打進去');
    });

    // GPT63B-01～04：先填 123、全選，再一個字一個字打 -500 → 存成 500
    test('全選原本的數字再打 -500 → 空白，不會變成 500；盤點、安全量（小數欄）也一樣', () {
      TextEditingValue typeSel(NumberInputGuard guard, TextEditingValue cur, String chars) {
        for (final ch in chars.split('')) {
          final s0 = cur.selection.start, e0 = cur.selection.end;
          cur = guard.formatEditUpdate(cur,
              TextEditingValue(text: cur.text.replaceRange(s0, e0, ch), selection: TextSelection.collapsed(offset: s0 + 1)));
        }
        return cur;
      }

      const all = TextEditingValue(text: '123', selection: TextSelection(baseOffset: 0, extentOffset: 3));
      expect(typeSel(g, all, '-500').text, '');
      expect(problems.first, '不能打負號');
      expect(problems.skip(1), everyElement('不能打負號，後面的數字沒有打進去'));
      final d = NumberInputGuard(onProblem: problems.add, decimals: true, negative: '庫存不能打負號', now: () => now);
      expect(typeSel(d, const TextEditingValue(text: '6', selection: TextSelection(baseOffset: 0, extentOffset: 1)), '-3.5').text, '');
      // 只選了一部分：選的那段拿掉，後面的數字也不收
      final p = NumberInputGuard(onProblem: problems.add, now: () => now);
      expect(typeSel(p, const TextEditingValue(text: '1234', selection: TextSelection(baseOffset: 1, extentOffset: 3)), '-9').text, '14');
      // 全選打正數照常蓋掉
      final q = NumberInputGuard(onProblem: problems.add, now: () => now);
      expect(typeSel(q, all, '45').text, '45');
    });

    test('可以有小數的欄位照常', () {
      final d = NumberInputGuard(onProblem: problems.add, decimals: true);
      var cur = at('');
      for (final ch in '0.5'.split('')) {
        cur = d.formatEditUpdate(cur, at(cur.text + ch));
      }
      expect(cur.text, '0.5');
    });
  });

  testWidgets('點進去先把原本的數字全選，打 12 就是 12，不會接成 112（第三份報告 操作 2）；金額欄照舊接著改', (tester) async {
    final qty = TextEditingController(text: '1'), money = TextEditingController(text: '1257');
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Column(children: [
      NumberField(controller: qty, decimals: true, decoration: const InputDecoration(labelText: '數量')),
      NumberField.money(controller: money, decoration: const InputDecoration(labelText: '金額')),
    ]))));
    await tester.tap(find.byType(TextField).first);
    await tester.pump(const Duration(milliseconds: 100));
    expect(qty.selection, const TextSelection(baseOffset: 0, extentOffset: 1));
    await tester.tap(find.byType(TextField).last);
    await tester.pump(const Duration(milliseconds: 100));
    expect(money.selection.isCollapsed, isTrue);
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
    expect(find.text('不能打負號'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '12.5');
    await tester.pump();
    expect(c.text, '500');
    expect(find.text('只能填整數'), findsOneWidget);

    // 接著整個換成對的，提示照樣留著
    await tester.enterText(find.byType(TextField), '１２００');
    await tester.pump();
    expect(c.text, '1200');
    expect(find.text('只能填整數'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    expect(find.text('只能填整數'), findsNothing);
  });
}
