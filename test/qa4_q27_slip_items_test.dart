// 第四份報告 Q27（老闆 2026-12-07 選 B，只在公版）：照片讀到的品項存檔前看得到、改得到。
// 品項、廠商都是虛構。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/purchase_items_math.dart';
import 'package:yincheng_ops/screens/slip_items_review.dart';
import 'package:yincheng_ops/theme.dart';

List<PurchaseItem> _read() => [
      PurchaseItem(name: '琴酒 700ml', qty: 6, unit: '瓶', unitPrice: 650, source: 'ai'),
      PurchaseItem(name: '通寧水 200ml', qty: 2, unit: '箱', unitPrice: 720, source: 'ai'),
    ];

Future<List<PurchaseItem>> _pump(WidgetTester tester, List<PurchaseItem> start, TextEditingController amount,
    {void Function(List<PurchaseItem>)? onChanged, bool returning = false}) async {
  var items = start;
  late StateSetter outer;
  await tester.pumpWidget(MaterialApp(
    theme: buildTheme(StorePalette.gold),
    home: Scaffold(
      body: SingleChildScrollView(
        child: StatefulBuilder(builder: (c, set) {
          outer = set;
          return SlipItemsReview(
            items: items,
            amount: amount,
            returning: returning,
            onChanged: (v) {
              onChanged?.call(v);
              outer(() => items = v);
            },
          );
        }),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return items;
}

void main() {
  testWidgets('列出讀到的品項、合計；跟進貨金額不同時說會記成其他差額', (tester) async {
    final amount = TextEditingController(text: '5340');
    await _pump(tester, _read(), amount);
    expect(find.text('照片讀到的品項（2 項）'), findsOneWidget);
    expect(find.text('琴酒 700ml'), findsOneWidget);
    expect(find.text('6瓶 × \$650'), findsOneWidget);
    expect(find.text('品項合計 \$5,340'), findsOneWidget);

    amount.text = '5,500';
    await tester.pump();
    expect(find.textContaining('跟進貨金額差 \$160'), findsOneWidget);
    expect(find.textContaining(diffItemName), findsOneWidget);
  });

  testWidgets('點一行改單價、刪一行、加一行', (tester) async {
    final amount = TextEditingController(text: '5340');
    List<PurchaseItem>? last;
    await _pump(tester, _read(), amount, onChanged: (v) => last = v);

    // 改單價
    await tester.tap(find.byKey(const Key('slip-item-0')));
    await tester.pumpAndSettle();
    expect(find.text('改這一行'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('slip-item-price')), '600');
    await tester.tap(find.byKey(const Key('slip-item-save')));
    await tester.pumpAndSettle();
    expect(last!.first.unitPrice, 600);
    expect(last!.first.source, 'ai'); // 還是照片讀到的那一行
    expect(find.text('6瓶 × \$600'), findsOneWidget);

    // 品名清空不能按好
    await tester.tap(find.byKey(const Key('slip-item-1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('slip-item-name')), '');
    await tester.tap(find.byKey(const Key('slip-item-save')));
    await tester.pumpAndSettle();
    expect(find.text('請填品名'), findsOneWidget);
    // 改成刪掉這一行
    await tester.tap(find.byKey(const Key('slip-item-delete')));
    await tester.pumpAndSettle();
    expect(last!.length, 1);
    expect(find.text('通寧水 200ml'), findsNothing);
    expect(find.text('照片讀到的品項（1 項）'), findsOneWidget);

    // 加一行
    await tester.tap(find.byKey(const Key('slip-item-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('slip-item-name')), '檸檬');
    await tester.enterText(find.byKey(const Key('slip-item-qty')), '3');
    await tester.enterText(find.byKey(const Key('slip-item-unit')), '斤');
    await tester.enterText(find.byKey(const Key('slip-item-price')), '80');
    await tester.tap(find.byKey(const Key('slip-item-save')));
    await tester.pumpAndSettle();
    expect(last!.length, 2);
    expect(last!.last.name, '檸檬');
    expect(last!.last.source, 'manual');
    expect(find.text('品項合計 \$3,840'), findsNothing); // 金額欄 5,340 跟合計 3,840 不同
    expect(find.textContaining('品項合計 \$3,840，跟進貨金額差 \$1,500'), findsOneWidget);

    // 存檔照舊：差額補一行「其他差額」，明細合計＝進貨金額
    final rows = itemsForSave(last!, 5340);
    expect(rows.last.name, diffItemName);
    expect(itemsTotal(rows), 5340);
  });

  testWidgets('沒填的提醒，補好就不見（GPT 驗收 PQ27-12）', (tester) async {
    await _pump(tester, _read(), TextEditingController(text: '5340'));
    await tester.tap(find.byKey(const Key('slip-item-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('slip-item-qty')), '');
    await tester.tap(find.byKey(const Key('slip-item-save')));
    await tester.pumpAndSettle();
    expect([find.text('請填品名').evaluate().length, find.text('請填數量').evaluate().length], [1, 1]);
    await tester.enterText(find.byKey(const Key('slip-item-name')), '檸檬');
    await tester.pump();
    expect(find.text('請填品名'), findsNothing);
    await tester.enterText(find.byKey(const Key('slip-item-qty')), '3');
    await tester.pump();
    expect(find.text('請填數量'), findsNothing);
  });

  testWidgets('品名太長放不下：說放不進來，不會默默切掉（GPT 驗收 PQ27-09）', (tester) async {
    await _pump(tester, _read(), TextEditingController(text: '5340'));
    await tester.tap(find.byKey(const Key('slip-item-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('slip-item-name')), '長' * 119);
    await tester.pump();
    expect(find.textContaining('再長的放不進來'), findsNothing);
    await tester.enterText(find.byKey(const Key('slip-item-name')), '長' * 130);
    await tester.pump();
    expect(find.text('已經 120 字，再長的放不進來'), findsOneWidget);
  });

  testWidgets('退貨不會更新報價，不寫「會更新」（GPT 驗收 PQ27-13）', (tester) async {
    await _pump(tester, _read(), TextEditingController(text: '5340'));
    expect(find.textContaining('存檔後會更新'), findsOneWidget);
    await _pump(tester, _read(), TextEditingController(text: '5340'), returning: true);
    expect(find.textContaining('存檔後會更新'), findsNothing);
    expect(find.textContaining('退貨不會動'), findsOneWidget);
  });

  testWidgets('取消不改任何東西', (tester) async {
    final amount = TextEditingController(text: '5340');
    List<PurchaseItem>? last;
    await _pump(tester, _read(), amount, onChanged: (v) => last = v);
    await tester.tap(find.byKey(const Key('slip-item-0')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('slip-item-price')), '1');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(last, isNull);
    expect(find.text('6瓶 × \$650'), findsOneWidget);
  });
}
