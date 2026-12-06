// 公版的勞健保試算（修改清單 #59，老闆 2026-12-06：自動試算、可以改）。
// 還沒填過的人一打開就照投保級距帶入（還沒存）；填過的不動，不一樣時可以一鍵「改用試算」；眷屬人數、不扣就業保險；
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
        PayExtras extras = const PayExtras()}) =>
    PayrollRow(
      personId: 'p1',
      name: '王小明',
      payType: payType,
      baseAmount: base,
      days: payType == 'daily' ? 10 : null,
      hours: payType == 'hourly' ? 80 : null,
      extras: extras,
      gross: base,
      editable: true,
    );

Future<void> _open(WidgetTester tester, PayrollRow r,
    {bool calc = true, double? insured}) async {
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
              month: _month,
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

  testWidgets('還沒填過：照月薪推級距、直接帶入（還沒存），眷屬改 2 人後可以一鍵改用試算', (tester) async {
    await _open(tester, _row(base: 36000));
    expect(find.byKey(const Key('ins-calc')), findsOneWidget);
    expect(find.textContaining('照月薪 36000 推'), findsOneWidget);
    expect(_field(tester, '勞保費（自付）'), '908'); // 36,300 級
    expect(_field(tester, '健保費（自付）'), '563');
    expect(_field(tester, '眷屬健保費'), '');
    expect(find.textContaining('已經照試算帶入'), findsOneWidget);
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
    expect(find.textContaining('已經照試算帶入'), findsNothing);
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

  testWidgets('不扣就業保險：勞保只剩普通事故那一段', (tester) async {
    await _open(tester, _row(base: 29500), insured: 29500);
    expect(_field(tester, '勞保費（自付）'), '738');
    await tester.tap(find.byKey(const Key('ins-employment')));
    await tester.pumpAndSettle();
    expect(find.textContaining('勞保（29500 級）\$679'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ins-apply')));
    await tester.pumpAndSettle();
    expect(_field(tester, '勞保費（自付）'), '679');
  });

  testWidgets('時薪制沒填投保級距：不試算、不帶入', (tester) async {
    await _open(tester, _row(payType: 'hourly', base: 200));
    expect(find.byKey(const Key('ins-calc')), findsNothing);
    expect(_field(tester, '勞保費（自付）'), '');
  });

  testWidgets('兩家店（沒開試算）不出現、不帶入', (tester) async {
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
