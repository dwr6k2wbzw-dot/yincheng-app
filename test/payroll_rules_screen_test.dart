// 薪資頁的新欄位（ops 0360，老闆 2026-12-23）：在職天數、國定假日上班（加倍／不加發／調到別天）、勞退自提，
// 店家設定的視窗，重新帶入前一人一行列出變動；離職視窗列出不算薪資的班。人名、金額都是虛構的。
// 畫面會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/payroll_rules_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/repository.dart' show StaleWrite;
import 'package:yincheng_ops/screens/payroll_screen.dart';
import 'package:yincheng_ops/screens/payroll_settings_screen.dart';
import 'package:yincheng_ops/screens/staff_leave.dart';
import 'package:yincheng_ops/theme.dart';

final _dec = DateTime(2026, 12);

Map<String, dynamic> _auto(List<(int, double)> days, {double ot1 = 0, double hol = 0, int holDays = 0, List<Map<String, dynamic>> hols = const []}) => {
      'ot1': ot1, 'ot2': 0, 'rest1': 0, 'rest2': 0, 'rest3': 0, 'hol': hol, 'hol_days': holDays,
      'days': [for (final (d, h) in days) if (d == 25) {'d': '2026-12-25', 'h': h, 'k': 'hol'}],
      'hols': hols,
      'src': [for (final (d, h) in days) {'d': '2026-12-${'$d'.padLeft(2, '0')}', 'h': h, 'o': 0, 's': true}],
    };
const _xmas = {'d': '2026-12-25', 'n': '行憲紀念日', 'h': 10, 'c': 'double'};

/// 月薪 36,000、12/16 到職、自提 6%（36,300 級 2,178）、12/25 上班
final _monthly = PayrollRow.fromRow({
  'person_id': 'm', 'name': '小美', 'kind': 'full', 'pay_type': 'monthly', 'base_amount': 36000, 'ot_mode': 'lsa',
  'schedule_based': true, 'editable': true, 'status': 'draft', 'emp_days': 16, 'pension_month': 2178, 'gross': 19238,
  'lsa_hol_days': 1, 'lsa_auto': _auto(const [(24, 10), (25, 10), (28, 10)], holDays: 1, hols: const [_xmas]),
  'updated_at': '2026-12-23T00:00:00Z',
});

/// 時薪 200，12/24 和 12/25 各 10 小時
final _hourly = PayrollRow.fromRow({
  'person_id': 'h', 'name': '阿強', 'kind': 'part', 'pay_type': 'hourly', 'base_amount': 200, 'ot_mode': 'lsa',
  'schedule_based': true, 'editable': true, 'status': 'draft', 'auto_hours': 20, 'hours': 20, 'gross': 5872,
  'lsa_ot1': 4, 'lsa_hol': 8, 'lsa_hol_days': 1,
  'lsa_auto': _auto(const [(24, 10), (25, 10)], ot1: 4, hol: 8, holDays: 1, hols: const [_xmas]),
});

class _Repo extends DemoRepository {
  PayrollSettings settings = const PayrollSettings(otMode: 'lsa', companyName: '範例公司');
  List<PayrollRow> rows = [_monthly];
  List<PayrollEstimateRow> estimate = const [
    PayrollEstimateRow(personId: 'm', name: '小美', payType: 'monthly', rate: 36000, basis: 'monthly', days: 16, lsaExtra: 1200),
  ];
  Map<String, List<PayRate>> rates = {};
  final saved = <PayrollAdjust?>[];
  final savedLsa = <LsaHours?>[];
  final holidaySettings = <(String, String)>[];
  int prepared = 0;

  @override
  Future<int> preparePayroll(String storeId, DateTime month) async {
    prepared++;
    return rows.length;
  }


  @override
  Future<PayrollSettings> payrollSettings(String storeId) async => settings;
  @override
  Future<PayrollReport> payrollReport(String storeId, DateTime month) async =>
      PayrollReport(status: 'draft', people: rows.length, total: rows.fold<double>(0, (a, r) => a + (r.gross ?? 0)), complete: true);
  @override
  Future<PayrollEstimate> payrollEstimate(String storeId, DateTime month) async => PayrollEstimate(estimate);
  @override
  Future<List<PayrollRow>> payrollMonth(String storeId, DateTime month) async => rows;
  @override
  Future<Map<String, List<PayRate>>> storePayRates(String storeId) async => rates;
  @override
  Future<void> setPayrollHoliday(String storeId, String monthly, String hourly, {PayrollSettings? seen}) async {
    if (seen != null && (seen.holMonthly, seen.holHourly) != (settings.holMonthly, settings.holHourly)) {
      throw const StaleWrite('你打開之後，國定假日的算法剛剛被改過。為了不蓋掉，這次沒有存');
    }
    holidaySettings.add((monthly, hourly));
    settings = PayrollSettings(otMode: 'lsa', companyName: '範例公司', holMonthly: monthly, holHourly: hourly);
  }

  @override
  Future<double?> savePayrollEntry(String storeId, String personId, DateTime month,
      {double? days, double? hours, double otHours = 0, double otHours2 = 0, double bonus = 0, double insurance = 0,
      double deduction = 0, PayExtras? extras, LsaHours? lsa, PayrollAdjust? adjust, String? note, String? reason,
      String? expectUpdatedAt}) async {
    saved.add(adjust);
    savedLsa.add(lsa);
    return 0;
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));
  final owner = Membership(storeId: 'qa', storeName: '示範店', role: Role.owner, displayName: '示範');

  Future<void> show(WidgetTester tester, _Repo repo, Widget home) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // 每次都是全新的畫面（同一個測試裡換一家店也不沿用上一個）
    await tester.pumpWidget(AppScope(
        key: UniqueKey(),
        state: AppState(repo),
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: Scaffold(body: home))));
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);
  String text(WidgetTester t, String label) => t.widget<TextField>(field(label)).controller!.text;
  bool on(WidgetTester t, String key) => t.widget<ChoiceChip>(find.byKey(Key(key))).selected;
  Future<void> openEdit(WidgetTester tester, _Repo repo, PayrollRow row) async {
    await show(tester, repo, PayrollEditScreen(membership: owner, month: _dec, row: row));
    await tester.tap(find.text('修改').first);
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, '儲存'));
    await tester.pumpAndSettle();
  }

  group('月薪：在職天數、國定假日、自提', () {
    testWidgets('照自動算的顯示；改天數，底薪和自提一起變；只存改過的', (tester) async {
      final repo = _Repo();
      await openEdit(tester, repo, _monthly);
      expect(text(tester, '在職天數'), '16');
      expect(find.text('到職日、最後工作日算出來 16 天'), findsOneWidget);
      expect(find.text('實際入帳金額 \$19,238'), findsOneWidget);
      expect(find.text('＋\$1,200'), findsOneWidget);
      await tester.enterText(field('在職天數'), '15');
      await tester.pump();
      // 18,000＋1,200−1,089
      expect(find.text('實際入帳金額 \$18,111'), findsOneWidget);
      await tester.enterText(field('在職天數'), '15.3');
      await tester.pump();
      expect(find.text('請填整天或半天，例如 16、16.5'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '儲存')).onPressed, isNull);
      await tester.enterText(field('在職天數'), '15');
      await tester.pump();
      await save(tester);
      expect(repo.saved.single!.toJson(), {'emp_days': 15});
    });

    testWidgets('不加發、改回加倍發；沒有改就不送', (tester) async {
      final repo = _Repo();
      await openEdit(tester, repo, _monthly);
      expect([on(tester, 'hol-12-25-double'), on(tester, 'hol-12-25-none'), on(tester, 'hol-12-25-move')], [true, false, false]);
      // 老闆 2026-12-23：國定假日不放任何提醒或說明
      expect(find.textContaining('勞基法'), findsNothing);
      await tester.tap(find.byKey(const Key('hol-12-25-none')));
      await tester.pump();
      expect(find.text('實際入帳金額 \$18,038'), findsOneWidget);
      await tester.tap(find.byKey(const Key('hol-12-25-double')));
      await tester.pump();
      expect(find.text('實際入帳金額 \$19,238'), findsOneWidget);
      await save(tester);
      expect(repo.saved.single, isNull);
    });

    testWidgets('調到別天：那天有排班就換那天加發，沒排班就不加', (tester) async {
      final repo = _Repo();
      await openEdit(tester, repo, _monthly);
      Future<void> move(String day) async {
        await tester.tap(find.byKey(const Key('hol-12-25-move')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(day).last);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
      }

      await move('28');
      expect(find.text('調到 12/28（一）'), findsOneWidget);
      expect(find.text('實際入帳金額 \$19,238'), findsOneWidget);
      await move('29');
      expect(find.text('調到 12/29（二）'), findsOneWidget);
      expect(find.text('實際入帳金額 \$18,038'), findsOneWidget);
      await save(tester);
      expect(repo.saved.single!.toJson(), {'holidays': [{'d': '2026-12-25', 'c': 'move', 'to': '2026-12-29'}]});
    });

    testWidgets('自提手動改、改回照自提率算的', (tester) async {
      final repo = _Repo();
      await openEdit(tester, repo, _monthly);
      await tester.scrollUntilVisible(field('勞退自提'), 200, scrollable: find.byType(Scrollable).first);
      expect(text(tester, '勞退自提'), '1162');
      expect(find.byKey(const Key('pension-reset')), findsNothing);
      await tester.enterText(field('勞退自提'), '500');
      await tester.pump();
      expect(find.text('實際入帳金額 \$19,900'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('pension-reset')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pension-reset')));
      await tester.pump();
      expect(find.text('實際入帳金額 \$19,238'), findsOneWidget);
      await tester.enterText(field('勞退自提'), '0');
      await tester.pump();
      await save(tester);
      expect(repo.saved.single!.toJson(), {'pension_self': 0});
    });
  });

  testWidgets('自己加一筆自提：自動的馬上不扣，不會扣兩次；拿掉就改回自動算', (tester) async {
    final repo = _Repo();
    await openEdit(tester, repo, _monthly);
    final add = find.widgetWithText(TextButton, '自己加一個支出項目');
    await tester.scrollUntilVisible(add, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '項目名稱'), '勞退自提');
    await tester.enterText(find.widgetWithText(TextField, '金額'), '1000');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '新增'));
    await tester.pumpAndSettle();
    expect(find.text('實際入帳金額 \$19,400'), findsOneWidget); // 20,400−1,000，不是再扣 1,162
    expect(field('勞退自提'), findsNothing);
    final remove = find.byTooltip('拿掉「勞退自提」');
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.text('實際入帳金額 \$19,238'), findsOneWidget);
    expect(text(tester, '勞退自提'), '1162');
  });

  testWidgets('時薪的自提照草稿存的天數；自己加的那一筆拿掉後，才照現在的在職天數', (tester) async {
    // 草稿照整個月存（自提 666），之後才把到職日改成 12/16、還沒重新帶入
    const sched = PayrollEstimateRow(personId: 'h', name: '阿強', payType: 'hourly', rate: 200, schedHours: 40, days: 16);
    PayrollRow row({double gross = 7334, double? month = 666, List<PayItem> items = const []}) => PayrollRow(personId: 'h',
        name: '阿強', payType: 'hourly', baseAmount: 200, scheduleBased: true, editable: true, autoHours: 40, hours: 40,
        pensionMonth: month, extras: PayExtras(items: items), gross: gross);
    Future<_Repo> open(PayrollRow r) async {
      final repo = _Repo();
      await show(tester, repo, PayrollEditScreen(membership: owner, month: _dec, row: r, sched: sched, pension: 666));
      await tester.tap(find.text('修改').first);
      await tester.pumpAndSettle();
      return repo;
    }

    final repo = await open(row());
    expect(find.text('實際入帳金額 \$7,334'), findsOneWidget); // 8,000−666，跟草稿一樣
    await tester.scrollUntilVisible(field('勞退自提'), 200, scrollable: find.byType(Scrollable).first);
    expect(text(tester, '勞退自提'), '666');
    await save(tester);
    expect(repo.saved.single, isNull);
    // 自己加的 500 拿掉：資料庫會照現在的 16 天重算，666×16÷30＝355
    await open(row(gross: 7500, month: null, items: const [PayItem(income: false, label: '勞退自提', amount: 500)]));
    expect(find.text('實際入帳金額 \$7,500'), findsOneWidget);
    final remove = find.byTooltip('拿掉「勞退自提」');
    await tester.scrollUntilVisible(remove, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.text('實際入帳金額 \$7,645'), findsOneWidget);
    expect(text(tester, '勞退自提'), '355');
  });

  group('時薪：選了國定假日怎麼算，加給的時數跟著換', () {
    testWidgets('不加發：少 8 小時的加倍，超過 8 小時照平日加班', (tester) async {
      final repo = _Repo();
      await openEdit(tester, repo, _hourly);
      expect(find.text('實際入帳金額 \$5,872'), findsOneWidget); // 4,000＋272＋1,600
      expect(find.text('＋\$1,600'), findsOneWidget);
      expect(field('在職天數'), findsNothing);
      await tester.tap(find.byKey(const Key('hol-12-25-none')));
      await tester.pump();
      expect(find.text('實際入帳金額 \$4,272'), findsOneWidget);
      await save(tester);
      expect(repo.saved.single!.toJson(), {'holidays': [{'d': '2026-12-25', 'c': 'none'}]});
      expect([repo.savedLsa.single!.hol, repo.savedLsa.single!.ot1], [0, 4]);
    });

    testWidgets('時數手動改過的不跟著換，也不寫加發多少', (tester) async {
      final repo = _Repo();
      final mine = PayrollRow.fromRow({
        'person_id': 'h', 'name': '阿強', 'kind': 'part', 'pay_type': 'hourly', 'base_amount': 200, 'ot_mode': 'lsa',
        'schedule_based': true, 'editable': true, 'status': 'draft', 'auto_hours': 20, 'hours': 20, 'gross': 5072,
        'lsa_ot1': 4, 'lsa_hol': 4, 'lsa_hol_days': 1, 'lsa_manual': true,
        'lsa_auto': _auto(const [(24, 10), (25, 10)], ot1: 4, hol: 8, holDays: 1, hols: const [_xmas]),
      });
      await openEdit(tester, repo, mine);
      expect(find.byKey(const Key('hol-add')), findsNothing);
      expect(find.text('實際入帳金額 \$5,072'), findsOneWidget);
      await tester.tap(find.byKey(const Key('hol-12-25-none')));
      await tester.pump();
      expect(find.text('實際入帳金額 \$5,072'), findsOneWidget);
    });
  });

  testWidgets('日薪、固定加班費的店：修改頁的實發含核准的加班，跟存起來的一樣', (tester) async {
    final repo = _Repo()..settings = const PayrollSettings(companyName: '範例公司');
    // 1,600×1＋200×3
    const row = PayrollRow(personId: 'd', name: '阿嬤', payType: 'daily', baseAmount: 1600, scheduleBased: true, editable: true,
        autoDays: 1, days: 1, autoOtHours: 3, otHours: 3, gross: 2200);
    await openEdit(tester, repo, row);
    expect(find.text('實際入帳金額 \$2,200'), findsOneWidget);
    expect(find.text('班表 1 天。核准的加班 3 小時另外照加班算。'), findsOneWidget);
    await tester.tap(find.text('薪資單').first);
    await tester.pumpAndSettle();
    expect(find.text('3 小時 × 200'), findsOneWidget);
    await tester.tap(find.text('修改').first);
    await tester.pumpAndSettle();
    await save(tester);
    expect(repo.saved.single, isNull);
  });

  group('店家的設定', () {
    Finder setting() => find.byKey(const Key('payroll-holiday'));
    testWidgets('月薪和時薪日薪分開選，存好顯示成一句', (tester) async {
      final repo = _Repo();
      await show(tester, repo, PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: _dec, insuranceCalc: false));
      await tester.scrollUntilVisible(setting(), 160, scrollable: find.byType(Scrollable).first);
      expect(find.text('國定假日上班：加倍發'), findsOneWidget);
      await tester.tap(setting());
      await tester.pumpAndSettle();
      // 老闆 2026-12-23：給店家自行決定，視窗裡只有選項，沒有說明和提醒
      expect({
        for (final t in tester.widgetList<Text>(find.descendant(of: find.byType(AlertDialog), matching: find.byType(Text)))) t.data
      }, {'國定假日上班', '月薪的人', '時薪、日薪的人', '加倍發', '不加發', '取消', '儲存'});
      await tester.tap(find.descendant(of: find.byKey(const Key('hol-monthly')), matching: find.text('不加發')));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, '儲存'));
      await tester.pumpAndSettle();
      expect(repo.holidaySettings, [('none', 'double')]);
      await tester.scrollUntilVisible(setting(), 160, scrollable: find.byType(Scrollable).first);
      expect(find.text('國定假日上班：月薪不加、時薪日薪加倍'), findsOneWidget);
    });

    testWidgets('打開之後別台先改過：不蓋掉，換成最新的，再改一次就存得進去', (tester) async {
      for (final (home, key) in [
        (PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: _dec, insuranceCalc: false), 'payroll-holiday'),
        (PayrollSettingsScreen(membership: owner), 'payset-holiday'),
      ]) {
        final repo = _Repo();
        await show(tester, repo, home);
        final open = find.byKey(Key(key));
        Future<void> pick() async {
          await tester.scrollUntilVisible(open, 160, scrollable: find.byType(Scrollable).first);
          await tester.tap(open);
          await tester.pumpAndSettle();
          await tester.tap(find.descendant(of: find.byKey(const Key('hol-hourly')), matching: find.text('不加發')));
          await tester.pump();
        }

        await pick();
        // 視窗開著的時候，另一台存了「月薪不加發」
        repo.settings = const PayrollSettings(otMode: 'lsa', companyName: '範例公司', holMonthly: 'none');
        await tester.tap(find.widgetWithText(FilledButton, '儲存'));
        await tester.pumpAndSettle();
        expect(find.textContaining('國定假日的算法剛剛被改過'), findsOneWidget, reason: key);
        expect(repo.holidaySettings, isEmpty, reason: key);
        await tester.pump(const Duration(seconds: 6)); // 等提示收掉
        await tester.pumpAndSettle();
        await pick();
        await tester.tap(find.widgetWithText(FilledButton, '儲存'));
        await tester.pumpAndSettle();
        expect(repo.holidaySettings, [('none', 'none')], reason: key);
      }
    });

    testWidgets('固定加班費的店沒有這個設定；店長看得到、不能改', (tester) async {
      final fixed = _Repo()..settings = const PayrollSettings(companyName: '範例公司');
      await show(tester, fixed, PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: _dec, insuranceCalc: false));
      await tester.scrollUntilVisible(find.textContaining('加班費：'), 160, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('國定假日上班：'), findsNothing);
      final manager = Membership(storeId: 'qa', storeName: '示範店', role: Role.manager, displayName: '店長');
      await show(tester, _Repo(), PayrollScreen(membership: manager, attendanceEnabled: true, initialMonth: _dec, insuranceCalc: false));
      await tester.scrollUntilVisible(find.textContaining('國定假日上班：'), 160, scrollable: find.byType(Scrollable).first);
      expect(setting(), findsNothing);
    });
  });

  // 舊算法存的草稿：整個月、沒加國定假日、沒扣自提；現在算是在職 16 天、加發一天、自提 6%
  _Repo oldDraft() => _Repo()
    ..rows = [
      const PayrollRow(personId: 'm', name: '小美', kind: 'full', payType: 'monthly', baseAmount: 36000, otMode: 'lsa',
          scheduleBased: true, editable: true, gross: 36000)
    ]
    ..rates = {
      'm': [PayRate(id: 'r', effectiveFrom: DateTime(2026), payType: 'monthly', amount: 36000, pensionSelfRate: 6)]
    };

  testWidgets('重新帶入前先列出誰會變、實發多少；取消就不動', (tester) async {
    final repo = oldDraft();
    await show(tester, repo, PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: _dec, insuranceCalc: false));
    final refill = find.widgetWithText(OutlinedButton, '照班表自動帶入薪資');
    await tester.scrollUntilVisible(refill, 160, scrollable: find.byType(Scrollable).first);
    await tester.tap(refill);
    await tester.pumpAndSettle();
    expect(find.textContaining('小美　在職 整個月 → 16 天，國定假日加發 \$0 → \$1,200，勞退自提 \$0 → \$1,162'), findsOneWidget);
    expect(find.textContaining('實發 \$36,000 → 預計 \$19,238'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(repo.prepared, 0);
  });

  testWidgets('補了薪資會自動帶入；同時有人的自提會變，就等老闆自己按', (tester) async {
    const missing = PayrollRow(personId: 'n', name: '新來的', payType: 'hourly', missingRate: true);
    const rated = PayrollEstimateRow(personId: 'n', name: '新來的', payType: 'hourly', rate: 200, schedHours: 8);
    for (final (self, times) in [(6.0, 0), (0.0, 1)]) {
      final repo = _Repo()
        ..rows = [
          const PayrollRow(personId: 'm', name: '小美', kind: 'full', payType: 'monthly', baseAmount: 36000, otMode: 'lsa',
              scheduleBased: true, editable: true, gross: 36000),
          missing,
        ]
        ..estimate = const [
          PayrollEstimateRow(personId: 'm', name: '小美', payType: 'monthly', rate: 36000, basis: 'monthly'),
          rated,
        ]
        ..rates = {
          'm': [PayRate(id: 'r', effectiveFrom: DateTime(2026), payType: 'monthly', amount: 36000, pensionSelfRate: self)]
        };
      await show(tester, repo, PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: _dec, insuranceCalc: false));
      expect(repo.prepared, times, reason: '自提 $self%');
    }
  });

  testWidgets('固定加班時薪改了：只有日薪的人有核准的加班，發布前也會先說', (tester) async {
    final repo = _Repo()
      ..settings = const PayrollSettings(otRate: 300, companyName: '範例公司')
      ..estimate = const [
        PayrollEstimateRow(personId: 'd', name: '阿嬤', payType: 'daily', rate: 1600, schedDays: 1, schedPaidDays: 1),
      ]
      ..rows = [
        const PayrollRow(personId: 'd', name: '阿嬤', payType: 'daily', baseAmount: 1600, scheduleBased: true, editable: true,
            autoDays: 1, days: 1, autoOtHours: 3, otHours: 3, gross: 2200)
      ];
    await show(tester, repo, PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: _dec, insuranceCalc: false));
    final publish = find.widgetWithText(FilledButton, '發布給員工');
    await tester.scrollUntilVisible(publish, 160, scrollable: find.byType(Scrollable).first);
    await tester.tap(publish);
    await tester.pumpAndSettle();
    expect(find.text('加班費設定已變更。重新帶入後，月薪、日薪的加班每小時 \$300，時薪的人照自己的時薪。'), findsOneWidget);
    expect(find.textContaining('更新後預計實發'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(repo.prepared, 0);
  });

  testWidgets('發布前：月薪的在職天數、國定假日和自提變了，列出新舊實發', (tester) async {
    final repo = oldDraft();
    await show(tester, repo, PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: _dec, insuranceCalc: true));
    final publish = find.widgetWithText(FilledButton, '發布給員工');
    await tester.scrollUntilVisible(publish, 160, scrollable: find.byType(Scrollable).first);
    await tester.tap(publish);
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看差異'));
    await tester.pumpAndSettle();
    expect(find.textContaining('小美　在職 整個月 → 16 天，國定假日加發 \$0 → \$1,200，勞退自提 \$0 → \$1,162'), findsOneWidget);
    expect(find.textContaining('實發 \$36,000 → 預計 \$19,238'), findsOneWidget);
  });

  testWidgets('設定離職：最後工作日選在過去，列出留在班表上、不算薪資的班', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    final today = bizToday();
    final last = DateTime(today.year, today.month, today.day - 3), between = DateTime(today.year, today.month, today.day - 1);
    late String store;
    late ShiftPerson p;
    await tester.runAsync(() async {
      await repo.signIn('owner@demo', 'demo');
      store = (await repo.myMemberships()).first.storeId;
      p = (await repo.shiftMonth(store, today)).people.firstWhere((x) => x.active && x.userId == null);
      await repo.setShift(store, p.id, between, 'A');
    });
    final r = (await tester.runAsync(() => laterShifts(repo, store, p.id, last, today, onlyFromToday: true)))!;
    expect(r.kept.map((x) => x.date), contains(between));
    expect(r.shifts.every((x) => !x.date.isBefore(today)), isTrue);
    expect(r.kept.every((x) => x.date.isAfter(last) && x.date.isBefore(today) && ShiftMonth.isOn(x.mark)), isTrue);
  });
}
