// flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/payroll_fix_browser.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/screens/attendance_manage_screen.dart';
import 'package:yincheng_ops/screens/payroll_screen.dart';
import 'package:yincheng_ops/theme.dart';

class FixRepo extends DemoRepository {
  PayRate? rate;
  int identityWrites = 0;
  int edits = 0;
  @override
  Future<void> saveStaffIdentity(String storeId, String personId,
      {String? nationalId, String? bankCode, String? bankAccount}) async {
    identityWrites++;
  }

  @override
  Future<void> updatePayRate(PayRate r) async {
    edits++;
  }

  int writes = 0;
  int directories = 0;
  bool published = false;
  bool hidden = false;
  double hours = 8;
  @override
  Future<List<StaffEntry>> staffDirectory(String storeId) async {
    directories++;
    return const [
      StaffEntry(personId: 'other', name: '安安', kind: 'part', active: true),
      StaffEntry(personId: 'new', name: '安安', kind: 'part', active: true, canSeePay: true),
    ];
  }

  @override
  Future<List<PayRate>> payRates(String personId) async => rate == null ? [] : [rate!];

  @override
  Future<Map<String, List<PayRate>>> storePayRates(String storeId) async => {};

  @override
  Future<void> addPayRate(String storeId, String personId, PayRate r) async {
    expect(personId, 'new');
    rate = r;
  }

  @override
  Future<PayrollSettings> payrollSettings(String storeId) async => const PayrollSettings(companyName: '示範店');

  @override
  Future<PayrollReport> payrollReport(String storeId, DateTime month) async => PayrollReport(
      status: published ? 'published' : 'draft',
      people: 1,
      missingRate: published || hidden ? 0 : 1,
      missingNames: published || hidden ? [] : ['安安']);

  @override
  Future<PayrollEstimate> payrollEstimate(String storeId, DateTime month) async => PayrollEstimate([
        PayrollEstimateRow(
            personId: 'old', name: '小文', payType: 'hourly', rate: 230, schedHours: hours, estimate: 2040),
        PayrollEstimateRow(
            personId: 'new',
            name: '安安',
            payType: 'hourly',
            hidden: hidden,
            basis: rate == null ? 'none' : 'schedule',
            rate: rate?.amount,
            schedHours: 5),
      ]);

  @override
  Future<List<PayrollRow>> payrollMonth(String storeId, DateTime month) async => [
        PayrollRow(
            personId: 'old',
            name: '小文',
            payType: 'hourly',
            baseAmount: 230,
            status: published ? 'published' : 'draft',
            editable: !published,
            kind: 'part',
            gross: 1810,
            autoHours: 8,
            hoursOverride: 7,
            hours: 7,
            bonus: 200,
            scheduleBased: true,
            updatedAtRaw: 'v1'),
        if (!published)
          PayrollRow(personId: 'new', name: '安安', payType: 'hourly', kind: 'part', missingRate: true, hidden: hidden),
      ];

  @override
  Future<int> preparePayroll(String storeId, DateTime month) async {
    writes++;
    return 2;
  }
}

void main() {
  if (!AppConfig.selfSignup) return;
  setUpAll(() => initializeDateFormatting('zh_TW'));
  final month = DateTime(2026, 8);
  Future<void> show(WidgetTester t, FixRepo repo, {bool staff = true, bool insurance = false}) async {
    SharedPreferences.setMockInitialValues({});
    final m = Membership(
        storeId: 'example',
        storeName: '示範店',
        displayName: '示範',
        role: staff ? Role.owner : Role.manager,
        perms: staff ? {} : {'staff': false});
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(AppScope(
        state: AppState(repo)
          ..memberships = [m]
          ..current = m,
        child: MaterialApp(
            theme: buildTheme(StorePalette.gold),
            home:
                PayrollScreen(membership: m, attendanceEnabled: true, initialMonth: month, insuranceCalc: insurance))));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String key) async {
    final target = find.byKey(ValueKey(key));
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  testWidgets('薪資捷徑儲存未變更的資料不重寫身分或銀行帳號', (t) async {
    final repo = FixRepo();
    await show(t, repo);
    await tap(t, 'pay-fix-補薪資-new');
    final save = find.widgetWithText(FilledButton, '儲存');
    await t.scrollUntilVisible(save, 240, scrollable: find.byType(Scrollable).first);
    await t.tap(save);
    await t.pumpAndSettle();
    expect(find.byType(StaffEditScreen), findsNothing);
    expect(repo.identityWrites, 0);
    expect(repo.writes, 0);
  });

  testWidgets('編輯期間其他人改過薪資，拒絕以舊金額覆蓋', (t) async {
    final repo = FixRepo();
    await show(t, repo);
    repo.rate = PayRate(id: 'v', effectiveFrom: month, payType: 'hourly', amount: 220);
    await tap(t, 'pay-fix-補薪資-new');
    await t.tap(find.textContaining('2026/8/1 起'));
    await t.pumpAndSettle();
    repo.rate = PayRate(id: 'v', effectiveFrom: month, payType: 'hourly', amount: 240);
    await t.enterText(find.widgetWithText(TextField, '金額'), '230');
    await tap(t, 'staff-rate-save');
    expect(find.textContaining('這筆薪資已變動'), findsOneWidget);
    expect(repo.edits, 0);
    expect(repo.writes, 0);
  });

  testWidgets('薪資警示依人員編號直達該月，補薪率後預覽整月差異，取消不重算', (t) async {
    final repo = FixRepo();
    await show(t, repo);
    await tap(t, 'pay-fix-補薪資-new');
    final edit = t.widget<StaffEditScreen>(find.byType(StaffEditScreen));
    expect(edit.entry.personId, 'new');
    expect(edit.payMonth, month);
    await tap(t, 'staff-rate-add');
    await t.enterText(find.widgetWithText(TextField, '金額'), '220');
    await tap(t, 'staff-rate-save');
    expect(repo.rate?.effectiveFrom, month);
    expect(repo.rate?.amount, 220);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.textContaining('安安　補入時薪'), findsOneWidget);
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(repo.writes, 0);
    expect(find.byKey(const Key('payroll-refresh-draft')), findsOneWidget);
    expect(find.byKey(const Key('pay-fix-補薪資-new')), findsNothing);
  });

  testWidgets('已補好薪資的草稿重開不自動更新，確認期間主班表變動會中止', (t) async {
    final repo = FixRepo()..rate = PayRate(id: 'r', effectiveFrom: month, payType: 'hourly', amount: 220);
    await show(t, repo);
    expect(repo.writes, 0);
    await tap(t, 'payroll-refresh-draft');
    repo.hours = 11;
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('照班表自動帶入薪資')));
    await t.pumpAndSettle();
    expect(repo.writes, 0);
    await tap(t, 'payroll-refresh-draft');
    expect(find.textContaining('保留手動調整的 7 小時'), findsOneWidget);
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('照班表自動帶入薪資')));
    await t.pumpAndSettle();
    expect(repo.writes, 1);
  });

  for (final mode in ['已發布', '隱藏', '無員工權限']) {
    testWidgets('$mode 不開啟薪率編輯', (t) async {
      final repo = FixRepo()
        ..published = mode == '已發布'
        ..hidden = mode == '隱藏';
      await show(t, repo, staff: mode != '無員工權限', insurance: true);
      expect(find.byKey(const Key('pay-fix-補薪資-new')), findsNothing);
      expect(repo.directories, 0);
      expect(repo.writes, 0);
    });
  }
}
