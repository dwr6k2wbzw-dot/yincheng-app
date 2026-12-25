import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/services/clock.dart';
import 'package:yincheng_ops/widgets/breakeven_chart.dart';

void main() {
  test('過打平那天：第一次累計到打平的那天；沒到、沒設＝null', () {
    expect(breakevenCrossDay([100, 250, 400, 520], 400), 3);
    expect(breakevenCrossDay([100, 250], 400), isNull);
    expect(breakevenCrossDay([100, 250, 400], null), isNull);
  });

  test('金額下面：還差／超過目標；結束的月份加「整月」；沒設目標不顯示', () {
    expect(targetGapText(revenue: 200000, target: 480000, monthEnded: false), '距營業額目標還差 NT\$ 280,000');
    expect(targetGapText(revenue: 520000, target: 480000, monthEnded: true), '整月超過營業額目標 NT\$ 40,000');
    expect(targetGapText(revenue: 480000, target: 480000, monthEnded: true), '整月剛好達到營業額目標');
    expect(targetGapText(revenue: 480000, target: 480000, monthEnded: false), '剛好達到營業額目標');
    expect(targetGapText(revenue: 1, target: null, monthEnded: false), isNull);
    expect(targetGapText(revenue: 0, target: 1000, monthEnded: false, sign: '\$ '), '距營業額目標還差 \$ 1,000');
  });

  test('公版金額下面一行：目標・達成・還差／超過；結束的月份寫整月；沒設目標不顯示（老闆 2026-12-10）', () {
    expect(targetSummaryText(revenue: 170030, target: 480000, monthEnded: false), '目標 \$480,000・達成 35.4%・還差 \$309,970');
    expect(targetSummaryText(revenue: 520000, target: 480000, monthEnded: true), '目標 \$480,000・整月達成 108.3%・超過 \$40,000');
    expect(targetSummaryText(revenue: 480000, target: 480000, monthEnded: false), '目標 \$480,000・達成 100.0%・剛好達到');
    expect(targetSummaryText(revenue: 1, target: null, monthEnded: false), isNull);
  });

  test('差不到半元也算到了：過線那天跟金額下面的差額文字同一個精度（整數元）', () {
    expect(breakevenCrossDay([100.0, 479999.6], 480000), 2);
    expect(targetGapText(revenue: 479999.6, target: 480000, monthEnded: false), '剛好達到營業額目標');
    expect(breakevenCrossDay([100.0, 479999.4], 480000), isNull);
  });

  test('剛好差半元：圖上不標達標，金額下面寫還差 1 元，兩邊一致（複審 2026-12-06 P3）', () {
    expect(breakevenCrossDay([100.0, 479999.5], 480000), isNull);
    expect(targetGapText(revenue: 479999.5, target: 480000, monthEnded: false), '距營業額目標還差 NT\$ 1');
    expect(breakevenCrossDay([100.0, 479999.5, 480000], 480000), 3);
  });

  test('達標金點太靠近過打平圈（月初第一天同時跨過兩條線）就挪開，不蓋住圈', () {
    expect(separateMarker(const Offset(0, 50), const Offset(0, 48), 300), const Offset(9, 48));
    expect(separateMarker(const Offset(300, 50), const Offset(300, 48), 300), const Offset(291, 48));
    expect(separateMarker(const Offset(0, 50), const Offset(40, 20), 300), const Offset(40, 20));
  });

  // 程式碼檢查 2026-12-25 第 4 件：原本半夜 12 點就換成新的月份，營業額 0 元，跟營收、班表看的月份不一樣
  test('總覽預設月份照營業日：台北 12/1 凌晨還是 11 月，換日以後才是 12 月（不管手機時區）', () {
    expect(bizMonth(toTaipei(DateTime.utc(2026, 11, 30, 16, 30))), DateTime(2026, 11)); // 12/1 00:30
    expect(bizMonth(toTaipei(DateTime.utc(2026, 11, 30, 21, 59))), DateTime(2026, 11)); // 12/1 05:59
    expect(bizMonth(toTaipei(DateTime.utc(2026, 11, 30, 22))), DateTime(2026, 12)); // 12/1 06:00
    expect(bizMonth(toTaipei(DateTime.utc(2026, 12, 31, 22))), DateTime(2027, 1)); // 1/1 06:00
  });

  test('月份過完了沒：用台北的日期判斷（11/30 晚上在台北還沒過完，12/1 就過完了）', () {
    // 台北 2026-12-01 00:30 ＝ UTC 11/30 16:30：手機在 UTC 時區的話，裝置時間還是 11/30
    final taipei = toTaipei(DateTime.utc(2026, 11, 30, 16, 30));
    expect(isMonthEnded(DateTime(2026, 11), taipei), isTrue);
    expect(isMonthEnded(DateTime(2026, 11), toTaipei(DateTime.utc(2026, 11, 30, 15, 59))), isFalse);
    expect(isMonthEnded(DateTime(2026, 12), taipei), isFalse);
    expect(isMonthEnded(DateTime(2025, 12), taipei), isTrue);
  });

  Widget chart({double? breakeven, double? target, int days = 20, bool auto = false, VoidCallback? onTapTarget}) => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: BreakevenChart(
              month: DateTime(2026, 12),
              cumulative: [for (var i = 1; i <= days; i++) i * 30000.0],
              prevCumulative: [for (var i = 1; i <= 30; i++) i * 20000.0],
              daysInMonth: 31,
              breakeven: breakeven,
              breakevenAuto: auto,
              target: target,
              onTapTarget: onTapTarget,
            ),
          ),
        ),
      );

  testWidgets('老闆能設定目標但尚未設定時，打平線照常顯示且不出現空目標按鈕', (t) async {
    await t.pumpWidget(chart(breakeven: 300000, onTapTarget: () {}));
    expect(t.takeException(), isNull);
    expect(find.text('打平（手動）300,000'), findsOneWidget);
    expect(find.byKey(const Key('target-line')), findsNothing);
    expect(find.byKey(const Key('target-label')), findsNothing);
  });

  testWidgets('有打平、目標：線旁寫名稱和金額，標出過打平的那天', (t) async {
    await t.pumpWidget(chart(breakeven: 300000, target: 480000));
    expect(find.text('打平（手動）300,000'), findsOneWidget);
    expect(find.text('營業額目標 480,000'), findsOneWidget);
    expect(find.text('12/10 過打平'), findsOneWidget); // 30,000 × 10 = 300,000
    expect(find.text('12/16 達營業額目標'), findsOneWidget); // 30,000 × 16 = 480,000
    expect(find.text('12/1'), findsOneWidget);
    expect(find.text('12/31'), findsOneWidget);
  });

  testWidgets('還沒到營業額目標：不標「達營業額目標」', (t) async {
    await t.pumpWidget(chart(breakeven: 300000, target: 480000, days: 12));
    expect(find.text('12/10 過打平'), findsOneWidget);
    expect(find.textContaining('達營業額目標'), findsNothing);
  });

  testWidgets('兩條線很近：打平的字改放右邊，不跟營業額目標疊在一起', (t) async {
    await t.pumpWidget(chart(breakeven: 470000, target: 480000));
    final be = t.getRect(find.text('打平（手動）470,000')), tg = t.getRect(find.text('營業額目標 480,000'));
    expect(be.overlaps(tg), isFalse);
    expect(be.right, closeTo(t.getRect(find.byType(BreakevenChart)).right, 0.5));
  });

  testWidgets('打平那條線很低、月初就過了：打平的字放右邊，累計線不會劃過數字（第 5 批）', (t) async {
    await t.pumpWidget(chart(breakeven: 160000, target: 900000));
    final box = t.getRect(find.byType(BreakevenChart)), be = t.getRect(find.text('打平（手動）160,000'));
    expect(be.right, closeTo(box.right, 0.5));
    expect(t.getRect(find.text('營業額目標 900,000')).left, closeTo(box.left, 0.5));
    // 月底才過的：左邊沒有金線，字照舊放左邊
    await t.pumpWidget(chart(breakeven: 560000, target: 900000));
    expect(t.getRect(find.text('打平（手動）560,000')).left, closeTo(box.left, 0.5));
  });

  testWidgets('兩條線只差一行字高：打平的字不會被營業額目標那條虛線劃過', (t) async {
    for (final be in [370000.0, 393000.0, 410000.0]) {
      await t.pumpWidget(chart(breakeven: be, target: 480000, onTapTarget: () {}));
      final line = t.getRect(find.byKey(const Key('target-line'))).center.dy; // 上下各 12，正中間就是線
      final text = t.getRect(find.textContaining('打平（手動）'));
      expect(line < text.top || line > text.bottom, isTrue, reason: '$be：線在 $line、字在 ${text.top}～${text.bottom}');
      expect(text.overlaps(t.getRect(find.text('營業額目標 480,000'))), isFalse);
    }
  });

  testWidgets('沒設打平、目標：只有累計線，不寫字', (t) async {
    await t.pumpWidget(chart());
    expect(find.textContaining('打平'), findsNothing);
    expect(find.textContaining('目標'), findsNothing);
  });

  testWidgets('打平是自動算的：線旁寫「打平（自動）」', (t) async {
    await t.pumpWidget(chart(breakeven: 300000, target: 480000, auto: true));
    expect(find.text('打平（自動）300,000'), findsOneWidget);
    expect(find.textContaining('打平（手動）'), findsNothing);
  });

  testWidgets('同一天過打平又達營業額目標、兩條線很近：四個字都不重疊', (t) async {
    // 第 10 天從 460,000 跳到 490,000，一次跨過 470,000 和 480,000
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 360,
          child: BreakevenChart(
            month: DateTime(2026, 12),
            cumulative: [for (var i = 1; i <= 9; i++) i * 51000.0, 490000],
            daysInMonth: 31,
            breakeven: 470000,
            target: 480000,
          ),
        ),
      ),
    ));
    final texts = ['打平（手動）470,000', '營業額目標 480,000', '12/10 過打平', '12/10 達營業額目標'];
    final rects = [for (final x in texts) t.getRect(find.text(x))];
    for (var i = 0; i < rects.length; i++) {
      for (var j = i + 1; j < rects.length; j++) {
        expect(rects[i].overlaps(rects[j]), isFalse, reason: '${texts[i]} 跟 ${texts[j]} 疊在一起');
      }
    }
  });
}
