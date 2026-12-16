// 公版的勞健保試算（修改清單 #59，老闆 2026-12-06：自動試算、可以改）。
// 打開不會自己改數字（分不出還沒填和刻意存 0，Codex P2）：還沒填的按「帶入試算」、不一樣的按「改用試算」；
// 舊的勞健保合計一起清掉（不然扣兩次，Codex P1）；眷屬人數、不扣就業保險；
// 兩家店（沒開試算）、日薪制不出現。人名、金額都是虛構。
//   flutter test --platform chrome test/insurance_calc_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/screens/payroll_screen.dart';
import 'package:yincheng_ops/theme.dart';

final _owner = Membership(
    storeId: 's1', storeName: '示範小館', role: Role.owner, displayName: '阿本');
final _month = DateTime(2026, 12, 1);

PayrollRow _row(
        {String payType = 'monthly',
        double base = 36000,
        PayExtras extras = const PayExtras(),
        double insurance = 0}) =>
    PayrollRow(
      personId: 'p1',
      name: '王小明',
      payType: payType,
      baseAmount: base,
      days: payType == 'daily' ? 10 : null,
      hours: payType == 'hourly' ? 80 : null,
      extras: extras,
      insurance: insurance,
      gross: base,
      editable: true,
    );

Future<void> _open(WidgetTester tester, PayrollRow r,
    {bool calc = true, double? insured, DateTime? month}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390 * 3, 2400 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(AppScope(
      state: AppState(DemoRepository()),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: PayrollEditScreen(
              membership: _owner,
              month: month ?? _month,
              row: r,
              insuranceCalc: calc,
              insured: insured))));
  await tester.pumpAndSettle();
  // 先看到薪資單；切到「修改」
  await tester.tap(find.widgetWithText(OutlinedButton, '修改'));
  await tester.pumpAndSettle();
}

String _field(WidgetTester tester, String label) => tester
    .widget<TextField>(find.widgetWithText(TextField, label))
    .controller!
    .text;

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('還沒填過：照月薪推級距；打開不自己改，按「帶入試算」才填；眷屬改 2 人後再改用試算', (tester) async {
    await _open(tester, _row(base: 36000));
    expect(find.byKey(const Key('ins-calc')), findsOneWidget);
    expect(find.textContaining('照月薪 36000 推'), findsOneWidget);
    expect(find.textContaining('勞保（36300 級）\$908・健保（36300 級）\$563'),
        findsOneWidget);
    expect(_field(tester, '勞保費（自付）'), '');
    expect(find.text('勞健保還沒填'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '帶入試算'));
    await tester.pumpAndSettle();
    expect(_field(tester, '勞保費（自付）'), '908');
    expect(_field(tester, '健保費（自付）'), '563');
    expect(_field(tester, '眷屬健保費'), '');
    expect(find.text('下面填的跟試算一樣'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ins-deps-2')));
    await tester.pumpAndSettle();
    expect(find.textContaining('眷屬健保 \$1,126'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ins-apply')));
    await tester.pumpAndSettle();
    expect(_field(tester, '眷屬健保費'), '1126');
    expect(find.text('下面填的跟試算一樣'), findsOneWidget);
  });

  testWidgets('員工資料有填投保級距就照它；填過的不動，不一樣時提示並可以改用試算', (tester) async {
    await _open(
        tester,
        _row(
            base: 36000,
            extras: const PayExtras(
                laborIns: 800, healthIns: 500, dependentsIns: 1000)),
        insured: 40100);
    expect(find.textContaining('投保級距 40100（員工資料）'), findsOneWidget);
    expect(_field(tester, '勞保費（自付）'), '800');
    expect(find.textContaining('下面填的跟試算不一樣'), findsOneWidget);
    // 1,000 ÷ 622 → 推回 2 人
    expect(
        tester.widget<ChoiceChip>(find.byKey(const Key('ins-deps-2'))).selected,
        isTrue);
    await tester.tap(find.byKey(const Key('ins-apply')));
    await tester.pumpAndSettle();
    expect(_field(tester, '勞保費（自付）'), '1002');
    expect(_field(tester, '健保費（自付）'), '622');
    expect(_field(tester, '眷屬健保費'), '1244');
  });

  testWidgets('刻意存 0（公司另有安排）：打開不會被改掉', (tester) async {
    await _open(tester, _row(base: 36000), insured: 36300);
    expect(_field(tester, '勞保費（自付）'), '');
    expect(_field(tester, '健保費（自付）'), '');
    await tester.enterText(find.widgetWithText(TextField, '獎金'), '500');
    await tester.pumpAndSettle();
    expect(_field(tester, '勞保費（自付）'), '');
    expect(_field(tester, '健保費（自付）'), '');
  });

  testWidgets('還有舊的勞健保合計：改用試算會把舊合計清掉（不會扣兩次）', (tester) async {
    await _open(tester, _row(base: 36000, insurance: 1500), insured: 36300);
    expect(_field(tester, '勞健保自付額（舊的合計欄位）'), '1500');
    expect(find.textContaining('改用試算會分開填、把舊的合計清掉'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ins-apply')));
    await tester.pumpAndSettle();
    expect(_field(tester, '勞健保自付額（舊的合計欄位）'), '');
    expect(_field(tester, '勞保費（自付）'), '908');
    expect(find.text('下面填的跟試算一樣'), findsOneWidget);
  });

  testWidgets('2027：正職還填 29,500 → 勞保照第 1 級 30,900 算，寫出來提醒改員工資料', (tester) async {
    await _open(tester, _row(base: 31000), insured: 29500, month: DateTime(2027, 1, 1));
    expect(find.textContaining('勞保（30900 級）\$804'), findsOneWidget);
    expect(find.byKey(const Key('ins-raised')), findsOneWidget);
    expect(find.textContaining('員工資料的投保級距記得一起改'), findsOneWidget);
  });

  testWidgets('不扣就業保險：勞保只剩普通事故那一段', (tester) async {
    await _open(tester, _row(base: 29500), insured: 29500);
    expect(find.textContaining('勞保（29500 級）\$738'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ins-employment')));
    await tester.pumpAndSettle();
    expect(find.textContaining('勞保（29500 級）\$679'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ins-apply')));
    await tester.pumpAndSettle();
    expect(_field(tester, '勞保費（自付）'), '679');
  });

  testWidgets('時薪制沒填投保級距：不試算', (tester) async {
    await _open(tester, _row(payType: 'hourly', base: 200));
    expect(find.byKey(const Key('ins-calc')), findsNothing);
    expect(_field(tester, '勞保費（自付）'), '');
  });

  testWidgets('兩家店（沒開試算）不出現', (tester) async {
    await _open(tester, _row(base: 36000), calc: false);
    expect(find.byKey(const Key('ins-calc')), findsNothing);
    expect(_field(tester, '勞保費（自付）'), '');
  });

  testWidgets('日薪制不扣勞健保：沒有試算', (tester) async {
    await _open(tester, _row(payType: 'daily', base: 1500), insured: 29500);
    expect(find.byKey(const Key('ins-calc')), findsNothing);
    expect(find.widgetWithText(TextField, '勞保費（自付）'), findsNothing);
  });
}
