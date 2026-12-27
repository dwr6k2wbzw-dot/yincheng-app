// 程式審查 2026-11-15 第 4 項：薪資畫面切月時，舊月份的資料還在畫面上，但不能編輯、列印、發布（避免用新月份去存舊資料）。
// 行銷審閱 2026-11-15 的 8 項畫面修改：不合法時數不試算、不計薪範圍、缺薪率提示、加班費設定、已手動調整、發布彙總、已發布唯讀；
// 手機尺寸（360×780）跑過，版面溢出會讓測試失敗。
// 程式審查 2026-11-15（05c90fd）：數字欄位格式不對要停止試算、不能存（列印 2026-11-18 拿掉）。
// 程式審查 2026-11-15（32aab98）＋秘書：小數位數照資料庫欄位（天數 1 位、金額 2 位）；時數／天數留空＝用原始帶入值；「1,500」要更正為 1500 才能儲存。
// 人名、金額都是示範資料（虛構）。
// 畫面會載入網頁專用的程式（列印、載入速度），要用瀏覽器跑：
//   flutter test --platform chrome test/payroll_screen_test.dart
@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/screens/payables_screen.dart';
import 'package:yincheng_ops/screens/store_ledger_screen.dart';
import 'package:yincheng_ops/screens/payroll_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/format.dart';

/// 公版示範店沒有缺薪率員工。僅在相關案例加入這筆測試資料，兩店版沿用原示範名單。
/// 新同事先加進 App、這個月沒有班也還沒設薪資：預估不列他（資料庫 0172），「缺少薪資」的名單還在
class _NotStartedRepo extends _MissingRateRepo {
  @override
  Future<PayrollEstimate> payrollEstimate(String storeId, DateTime month) async =>
      PayrollEstimate([for (final r in (await super.payrollEstimate(storeId, month)).rows) if (r.basis != 'none') r]);
}

class _MissingRateRepo extends DemoRepository {
  static const _person = (id: 'demo-no-rate', name: '新來的（示範）', shifts: 3, hours: 24.0);
  bool _exempt = false;

  @override
  Future<void> setPayrollExempt(String storeId, String personId, bool exempt) async {
    await super.setPayrollExempt(storeId, personId, exempt);
    if (AppConfig.selfSignup && storeId == 'yc' && personId == _person.id) _exempt = exempt;
  }

  @override
  Future<List<PayrollRow>> payrollMonth(String storeId, DateTime month) async {
    final rows = await super.payrollMonth(storeId, month);
    if (!AppConfig.selfSignup || storeId != 'yc' || (await super.payrollReport(storeId, month)).status != 'draft') return rows;
    if (rows.any((r) => r.personId == _person.id)) throw StateError('測試人員已存在');
    return [
      ...rows,
      PayrollRow(personId: _person.id, name: _person.name, payType: 'hourly',
          scheduleBased: true, missingRate: !_exempt, exempt: _exempt),
    ];
  }

  @override
  Future<PayrollEstimate> payrollEstimate(String storeId, DateTime month) async {
    final data = await super.payrollEstimate(storeId, month);
    if (!AppConfig.selfSignup || storeId != 'yc' || (await super.payrollReport(storeId, month)).published) return data;
    if (data.rows.any((r) => r.personId == _person.id)) throw StateError('測試人員已存在');
    return PayrollEstimate([
      ...data.rows,
      PayrollEstimateRow(personId: _person.id, name: _person.name,
          basis: _exempt ? 'exempt' : 'none', schedDays: _person.shifts, schedHours: _person.hours),
    ]);
  }

  @override
  Future<PayrollReport> payrollReport(String storeId, DateTime month) async {
    final report = await super.payrollReport(storeId, month);
    if (!AppConfig.selfSignup || storeId != 'yc' || report.status != 'draft' || _exempt) return report;
    // 缺薪率時比照示範資料隱藏合計及成本率。
    return PayrollReport(status: report.status, people: report.people, revenue: report.revenue,
        complete: report.complete, visibleTotal: report.visibleTotal, missingRate: report.missingRate + 1,
        missingNames: [...report.missingNames, _person.name]);
  }
}

/// 指定月份的清單會卡住，直到測試放行
class _SlowRepo extends _MissingRateRepo {
  DateTime? slowMonth;
  final gate = Completer<void>();
  @override
  Future<List<PayrollRow>> payrollMonth(String storeId, DateTime month) async {
    if (month == slowMonth) await gate.future;
    return super.payrollMonth(storeId, month);
  }
}

/// 模擬升級前的草稿和新版回傳值。刻意讓舊草稿有缺薪率的人，重現打開頁面就重帶的風險。
class _ScheduleRepo extends DemoRepository {
  _ScheduleRepo({required this.created, this.untimed = 0});
  bool created;
  final int untimed;
  final calls = <(String, DateTime)>[];

  @override
  Future<PayrollSettings> payrollSettings(String storeId) async => const PayrollSettings(companyName: '範例公司');

  @override
  Future<PayrollReport> payrollReport(String storeId, DateTime month) async {
    if (!created) return const PayrollReport();
    if (calls.isEmpty) return const PayrollReport(status: 'draft', people: 1, missingRate: 1, missingNames: ['乙']);
    return const PayrollReport(status: 'draft', people: 1, total: 2100, complete: true);
  }

  @override
  Future<PayrollEstimate> payrollEstimate(String storeId, DateTime month) async => PayrollEstimate([
        PayrollEstimateRow(personId: 'qa-a', name: '甲', payType: 'hourly', rate: 250, hours: 8, schedHours: 8,
            estimate: 2000, untimed: untimed),
      ]);

  @override
  Future<List<PayrollRow>> payrollMonth(String storeId, DateTime month) async {
    if (!created) return [];
    final updated = calls.isNotEmpty;
    return [
      PayrollRow.fromRow({
        'person_id': 'qa-a', 'name': '甲', 'pay_type': 'hourly', 'base_amount': 250,
        'auto_hours': updated ? 8 : 0, 'hours': updated ? 8 : 0, 'bonus': 100,
        'gross': updated ? 2100 : 100, 'editable': true,
        if (updated) 'schedule_based': true,
      }),
      if (!updated) const PayrollRow(personId: 'qa-b', name: '乙', payType: 'daily', missingRate: true),
    ];
  }

  @override
  Future<int> preparePayroll(String storeId, DateTime month) async {
    calls.add((storeId, month));
    created = true;
    return 1;
  }
}

class _ReviewRepo extends _ScheduleRepo {
  _ReviewRepo() : super(created: true);

  double scheduled = 51;
  double hourlyRate = 200;
  String entryVersion = 'v1';
  PayrollSettings settings = const PayrollSettings();

  @override
  Future<PayrollSettings> payrollSettings(String storeId) async => settings;

  int published = 0;

  @override
  Future<PayrollReport> payrollReport(String storeId, DateTime month) async =>
      const PayrollReport(status: 'draft', people: 1, total: 11555, complete: true);

  @override
  Future<PayrollEstimate> payrollEstimate(String storeId, DateTime month) async => PayrollEstimate([
    PayrollEstimateRow(personId: 'qa-a', name: '甲', payType: 'hourly', rate: hourlyRate, schedHours: scheduled),
  ]);

  @override
  Future<List<PayrollRow>> payrollMonth(String storeId, DateTime month) async => [
    PayrollRow(personId: 'qa-a', name: '甲', payType: 'hourly', baseAmount: 200, updatedAtRaw: entryVersion,
        editable: true, hours: 51, autoHours: 51, scheduleBased: true, gross: 11555, bonus: 1355),
  ];

  @override
  Future<void> publishPayroll(String storeId, DateTime month, {PayrollReport? seen}) async {
    published++;
  }
}

/// 只記錄是否列入待匯，原有手動調整和扣項不能在核對時被寫回。
class _ListingRepo extends _ReviewRepo {
  double? manual;
  bool offline = false;
  bool publishedMonth = false;
  bool noDraft = false, emptyEstimate = false, newStaff = false, listed = false;
  double cashPaid = 0;
  final marks = <(String, bool, double?)>[];
  final writes = <(String, DateTime, String, bool)>[];
  double get gross => (manual ?? 52.5) * 200 - 449;

  @override
  Future<PayrollReport> payrollReport(String storeId, DateTime month) async =>
      noDraft ? const PayrollReport() : PayrollReport(status: publishedMonth ? 'published' : 'draft', people: 1, total: gross, complete: true);

  @override
  Future<List<PayrollRow>> payrollMonth(String storeId, DateTime month) async => [
    PayrollRow(personId: 'qa-a', name: '甲', payType: 'hourly', baseAmount: 200, updatedAtRaw: entryVersion,
        editable: true, autoHours: 52.5, hoursOverride: manual, hours: manual ?? 52.5,
        scheduleBased: true, gross: gross, deduction: 449, extras: PayExtras(cashPaid: cashPaid)),
  ];

  @override
  Future<PayrollEstimate> payrollEstimate(String storeId, DateTime month) async {
    if (offline) throw StateError('無法讀取主班表');
    if (emptyEstimate) return const PayrollEstimate([]);
    return PayrollEstimate([
      // 結束的月份 hours 可能沿用舊草稿，只能用 schedHours 比。
      PayrollEstimateRow(personId: 'qa-a', name: '甲', payType: 'hourly', rate: 200,
          basis: 'payroll', hours: 52.5, schedHours: scheduled),
      if (newStaff) const PayrollEstimateRow(personId: 'qa-b', name: '甲', payType: 'hourly', rate: 220, schedHours: 8),
    ]);
  }

  @override
  Future<List<Purchase>> billPurchases(String storeId, DateTime month) async => const [];

  @override
  Future<List<PayableItem>> payablesMonth(String storeId, DateTime month) async => [
    if (listed) PayableItem(key: 'pay:qa-a', kind: 'salary', name: '甲', amount: gross - cashPaid,
        dueDate: DateTime(month.year, month.month + 1, 5)),
  ];

  @override
  Future<void> payableMark(String storeId, DateTime month, String key, bool paid, {PayableItem? seen}) async {
    marks.add((key, paid, seen?.amount));
  }

  @override
  Future<Set<String>> payableConfirms(String storeId, DateTime month) async =>
      {if (listed || (writes.isNotEmpty && writes.last.$4)) 'salary'};

  @override
  Future<void> setPayableConfirm(String storeId, DateTime month, String kind, bool on) async {
    writes.add((storeId, month, kind, on));
  }
}

void registerPayrollScheduleScreenTests() {
  group('薪資依班表帶入（手機）', () {
    const action = '照班表自動帶入薪資';
    final month = DateTime(2026, 8);
    final owner = Membership(storeId: 'qa-store', storeName: '示範店', role: Role.owner, displayName: '示範');

    Future<void> show(WidgetTester tester, _ScheduleRepo repo, Widget home) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(AppScope(
          state: AppState(repo), child: MaterialApp(theme: buildTheme(StorePalette.gold), home: home)));
      await tester.pumpAndSettle();
    }

    Future<void> reveal(WidgetTester tester, Finder target) async {
      await tester.scrollUntilVisible(target, 160, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
    }

    testWidgets('薪資預估預設收起算法，展開可查看，未計入時數仍會提醒', (tester) async {
      final repo = _ScheduleRepo(created: true, untimed: 1);
      await show(tester, repo, PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: month, insuranceCalc: false));
      const note = '月薪按在職天數，日薪、時薪按主班表。月底後優先採用薪資草稿。';
      expect(find.text('8 月薪資預估（扣款前應發）'), findsOneWidget);
      expect(find.textContaining('有 1 班沒有設時間，沒算進時數'), findsOneWidget);
      expect(find.textContaining('總覽的人事薪資沒手動填時'), findsNothing);
      expect(find.text(note), findsNothing);
      final toggle = find.text('每個人怎麼算（1 人）');
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text(note), findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text(note), findsNothing);
      expect(repo.calls, isEmpty);
    });

    const toggle = Key('payable-confirm-salary');
    final payables = PayablesScreen(membership: owner, openSalary: true, initialMonth: month);

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    for (final ledger in [false, true]) {
      testWidgets('${ledger ? "帳務" : "待匯款"}開關重讀主班表，取消不列入、不更新草稿', (tester) async {
        final repo = _ListingRepo()..scheduled = 52.5;
        await show(tester, repo, ledger ? Scaffold(body: StoreLedgerScreen(membership: owner)) : payables);
        repo.scheduled = 51.5;
        await tap(tester, find.byKey(ledger ? const Key('ledger-confirm-salary') : toggle));
        expect(find.textContaining('甲　班表帶入 52.5 → 主班表 51.5 小時'), findsOneWidget);
        expect(find.textContaining(r'實發 $10,051 → 預計 $9,851'), findsOneWidget);
        expect(find.text(r'實發預計減少 $200'), findsOneWidget);
        expect(find.byKey(const Key('salary-confirm-go')), findsNothing);
        await tap(tester, find.widgetWithText(TextButton, '取消'));
        expect(repo.writes, isEmpty);
        expect(repo.calls, isEmpty);
        expect(repo.published, 0);
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('明確保留手動工時，再次確認才列入指定店月，移出時不必重帶', (tester) async {
      final repo = _ListingRepo()..manual = 50;
      await show(tester, repo, payables);
      await tap(tester, find.byKey(toggle));
      expect(find.textContaining('保留手動調整的 50 小時'), findsOneWidget);
      expect(find.textContaining(r'實發 $9,551 → 預計 $9,551'), findsOneWidget);
      await tap(tester, find.text('保留目前草稿，繼續確認'));
      expect(find.textContaining('已選擇保留目前草稿'), findsOneWidget);
      expect(repo.writes, isEmpty);
      await tap(tester, find.byKey(const Key('salary-confirm-go')));
      expect(repo.writes, [(owner.storeId, month, 'salary', true)]);
      repo.offline = true;
      await tap(tester, find.byKey(toggle));
      expect(repo.writes.last, (owner.storeId, month, 'salary', false));
      expect(repo.calls, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('沒有薪資草稿不能預先開啟待匯，空預估也不能當作沒有變動', (tester) async {
      final repo = _ListingRepo()..noDraft = true;
      await show(tester, repo, payables);
      await tap(tester, find.byKey(toggle));
      expect(find.byKey(const Key('salary-confirm-go')), findsNothing);
      expect(find.textContaining('請先到「薪資」建立並核對草稿'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      repo..noDraft = false..emptyEstimate = true;
      await tap(tester, find.byKey(toggle));
      expect(find.textContaining('暫時無法核對主班表與薪資'), findsOneWidget);
      expect(repo.writes, isEmpty);
    });

    testWidgets('同名新員工有薪率且已排班，但草稿漏列也要提醒', (tester) async {
      final repo = _ListingRepo()..scheduled = 52.5..newStaff = true;
      await show(tester, repo, payables);
      await tap(tester, find.byKey(toggle));
      expect(find.textContaining(r'甲　尚未帶入薪資草稿，時薪 $220，主班表 8 小時'), findsOneWidget);
      expect(find.textContaining('更新後預計實發'), findsNothing);
      await tap(tester, find.widgetWithText(TextButton, '取消'));
      expect(repo.writes, isEmpty);
    });

    testWidgets('列入後又改班，勾已匯先核對，確認期間領現變了就停止', (tester) async {
      final repo = _ListingRepo()..listed = true..cashPaid = 100..scheduled = 51.5;
      await show(tester, repo, payables);
      final check = find.byKey(const Key('payable-check-pay:qa-a'));
      await tap(tester, check);
      expect(find.textContaining('甲　班表帶入 52.5 → 主班表 51.5 小時'), findsOneWidget);
      await tap(tester, find.widgetWithText(TextButton, '取消'));
      expect(tester.widget<Checkbox>(check).value, isFalse);
      await tap(tester, check);
      await tap(tester, find.text('保留目前草稿，繼續確認'));
      expect(find.textContaining(r'實際匯給甲 $9,951'), findsOneWidget);
      repo.cashPaid = 200;
      await tap(tester, find.text('確認已匯款'));
      expect(find.textContaining('薪資草稿已變動'), findsOneWidget);
      expect(repo.marks, isEmpty);
      expect(repo.calls, isEmpty);
      expect(tester.widget<Checkbox>(check).value, isFalse);
    });

    testWidgets('列入後改班，確實匯款時仍以看到的入帳金額核銷', (tester) async {
      final repo = _ListingRepo()..listed = true..cashPaid = 100..scheduled = 51.5;
      await show(tester, repo, payables);
      await tap(tester, find.byKey(const Key('payable-check-pay:qa-a')));
      await tap(tester, find.text('保留目前草稿，繼續確認'));
      await tap(tester, find.text('確認已匯款'));
      expect(repo.marks, [('pay:qa-a', true, 9951.0)]);
      expect(repo.calls, isEmpty);
    });

    testWidgets('待匯確認期間才改班，先攔下舊草稿', (tester) async {
      final repo = _ListingRepo()..scheduled = 52.5;
      await show(tester, repo, payables);
      await tap(tester, find.byKey(toggle));
      expect(find.text('薪資還沒定案'), findsOneWidget);
      repo.scheduled = 51.5;
      await tap(tester, find.byKey(const Key('salary-confirm-go')));
      expect(find.textContaining('班表或薪資剛有變動'), findsOneWidget);
      expect(repo.writes, isEmpty);
      expect(repo.calls, isEmpty);
    });

    testWidgets('讀不到主班表不能略過草稿檢查，已發布薪資仍可列入', (tester) async {
      final repo = _ListingRepo()..offline = true;
      await show(tester, repo, payables);
      await tap(tester, find.byKey(toggle));
      expect(find.textContaining('暫時無法核對主班表與薪資'), findsOneWidget);
      expect(repo.writes, isEmpty);
      repo.publishedMonth = true;
      await tap(tester, find.byKey(toggle));
      expect(repo.writes, [(owner.storeId, month, 'salary', true)]);
      expect(repo.calls, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('匯出草稿前重新檢查工時與扣款，確認期間薪資又變動就停止', (tester) async {
      final repo = _ListingRepo()..scheduled = 52.5;
      await show(tester, repo, PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: month, insuranceCalc: false));
      repo.scheduled = 51.5;
      final export = find.text('匯出薪資表');
      await reveal(tester, export);
      await tap(tester, export);
      expect(find.textContaining('甲　班表帶入 52.5 → 主班表 51.5 小時'), findsOneWidget);
      expect(find.textContaining(r'實發 $10,051 → 預計 $9,851'), findsOneWidget);
      repo.entryVersion = 'v2';
      await tap(tester, find.text('保留目前草稿並匯出'));
      expect(find.textContaining('薪資草稿已變動'), findsOneWidget);
      expect(repo.writes, isEmpty);
      expect(repo.calls, isEmpty);
      expect(repo.published, 0);
    });

    testWidgets('開薪資後又改班，發布重新讀取主班表，可查看差異並取消', (tester) async {
      final repo = _ReviewRepo();
      await show(tester, repo, PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: month, insuranceCalc: false));
      repo.scheduled = 57.5;
      final publish = find.widgetWithText(FilledButton, '發布給員工');
      await reveal(tester, publish);
      await tester.tap(publish);
      await tester.pumpAndSettle();
      expect(find.text('實發預計增加 \$1,300'), findsOneWidget);
      await tester.tap(find.text('查看差異'));
      await tester.pumpAndSettle();
      expect(find.textContaining('57.5 小時'), findsWidgets);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      expect(repo.published, 0);
      expect(repo.calls, isEmpty);
    });

    testWidgets('班表沒變但時薪調高，發布前顯示新舊金額，取消不寫入', (tester) async {
      final repo = _ReviewRepo();
      await show(tester, repo, PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: month, insuranceCalc: false));
      repo.hourlyRate = 220;
      final publish = find.widgetWithText(FilledButton, '發布給員工');
      await reveal(tester, publish);
      await tester.tap(publish);
      await tester.pumpAndSettle();
      expect(find.textContaining(r'時薪 $200 → 時薪 $220'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      expect(repo.published, 0);
      expect(repo.calls, isEmpty);
    });

    testWidgets('工時薪率相同但加班算法有變，發布前先提醒，取消保留草稿', (tester) async {
      final repo = _ReviewRepo();
      await show(tester, repo, PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: month, insuranceCalc: false));
      repo.settings = const PayrollSettings(otMode: 'lsa');
      final publish = find.widgetWithText(FilledButton, '發布給員工');
      await reveal(tester, publish);
      await tester.tap(publish);
      await tester.pumpAndSettle();
      expect(find.textContaining('加班費設定已變更'), findsOneWidget);
      expect(find.textContaining('更新後預計實發'), findsNothing);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      expect(repo.published, 0);
      expect(repo.calls, isEmpty);
    });

    testWidgets('發布前別人已改明細，即使總額未變也要請店長重新確認', (tester) async {
      final repo = _ReviewRepo();
      await show(tester, repo, PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: month, insuranceCalc: false));
      repo.entryVersion = 'v2';
      final publish = find.widgetWithText(FilledButton, '發布給員工');
      await reveal(tester, publish);
      await tester.tap(publish);
      await tester.pumpAndSettle();
      expect(find.textContaining('薪資草稿已變動'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(repo.published, 0);
      expect(repo.calls, isEmpty);
    });

    testWidgets('查看差異時又改班，不沿用剛才的試算更新草稿', (tester) async {
      final repo = _ReviewRepo();
      await show(tester, repo, PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: month, insuranceCalc: false));
      repo.scheduled = 57.5;
      final publish = find.widgetWithText(FilledButton, '發布給員工');
      await reveal(tester, publish);
      await tester.tap(publish);
      await tester.pumpAndSettle();
      expect(find.text('實發預計增加 \$1,300'), findsOneWidget);
      repo.scheduled = 61;
      await tester.tap(find.widgetWithText(FilledButton, action));
      await tester.pumpAndSettle();
      expect(find.textContaining('班表或薪資剛有變動'), findsOneWidget);
      expect(repo.published, 0);
      expect(repo.calls, isEmpty);
    });

    testWidgets('最後確認期間又改班，不發布過期數字', (tester) async {
      final repo = _ReviewRepo();
      await show(tester, repo, PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: month, insuranceCalc: false));
      final publish = find.widgetWithText(FilledButton, '發布給員工');
      await reveal(tester, publish);
      await tester.tap(publish);
      await tester.pumpAndSettle();
      repo.scheduled = 57.5;
      await tester.tap(find.widgetWithText(FilledButton, '發布'));
      await tester.pumpAndSettle();
      expect(repo.published, 0);
      expect(repo.calls, isEmpty);
      expect(find.textContaining('班表或薪資剛有變動'), findsOneWidget);
    });

    testWidgets('手機修改時，半小時限制貼近工時，儲存固定在可見範圍', (tester) async {
      const row = PayrollRow(personId: 'qa-a', name: '甲', payType: 'hourly', baseAmount: 200, editable: true,
          autoHours: 8, hours: 8, scheduleBased: true, gross: 1600, otMode: 'lsa');
      await show(tester, _ReviewRepo(), PayrollEditScreen(membership: owner, month: month, row: row));
      await tester.tap(find.text('修改').first);
      await tester.pumpAndSettle();
      final hours = find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '上班時數');
      final save = find.widgetWithText(FilledButton, '儲存');
      expect(save.hitTestable(), findsOneWidget);
      expect(find.text('平日加班：第 9–10 小時'), findsNothing);
      await tester.enterText(hours, '4.2');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(hours).decoration?.errorText, contains('4.5 小時'));
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.enterText(hours, '4.5');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      expect(save.hitTestable(), findsOneWidget);
    });

    testWidgets('舊草稿缺人也不自動改掉，取消不寫入，確認一次才更新選定店月', (tester) async {
      final repo = _ScheduleRepo(created: true);
      await show(tester, repo, PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: month, insuranceCalc: false));
      final button = find.widgetWithText(OutlinedButton, action);
      await reveal(tester, button);
      expect(repo.calls, isEmpty);
      expect(find.text('重新帶入'), findsNothing);
      expect(find.byKey(const Key('payroll-batch-fill')), findsNothing);
      expect(find.byKey(const Key('payroll-schedule-gaps')), findsNothing);
      expect(find.textContaining('草稿跟班表對不起來'), findsNothing);
      expect(find.textContaining('0 小時（班表有'), findsNothing);
      expect(find.textContaining('草稿照打卡算'), findsNothing);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, action), findsOneWidget);
      expect(find.textContaining('手動'), findsWidgets);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      expect(repo.calls, isEmpty);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, action));
      await tester.pumpAndSettle();
      expect(repo.calls, [(owner.storeId, month)]);
      await reveal(tester, find.widgetWithText(ListTile, '甲'));
      expect(find.textContaining('8 小時（班表'), findsOneWidget);
      expect(find.textContaining('8 小時（打卡'), findsNothing);
      expect(find.text(ntd(2100)), findsWidgets);
    });

    testWidgets('未開打卡也能從尚未建立的月份按班表建立薪資', (tester) async {
      final repo = _ScheduleRepo(created: false);
      await show(tester, repo, PayrollScreen(membership: owner, attendanceEnabled: false, initialMonth: month, insuranceCalc: false));
      final button = find.widgetWithText(FilledButton, '建立 8 月薪資');
      await reveal(tester, button);
      expect(repo.calls, isEmpty);
      expect(find.textContaining('建立後時數、天數要自己填'), findsNothing);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(repo.calls, [(owner.storeId, month)]);
      await reveal(tester, find.widgetWithText(OutlinedButton, action));
      expect(find.textContaining('照班表一次帶入'), findsNothing);
    });

    testWidgets('有班沒設時間時，建立前先提醒，取消不產生草稿', (tester) async {
      final repo = _ScheduleRepo(created: false, untimed: 1);
      await show(tester, repo, PayrollScreen(membership: owner, attendanceEnabled: true, initialMonth: month, insuranceCalc: false));
      final button = find.widgetWithText(FilledButton, '建立 8 月薪資');
      await reveal(tester, button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.textContaining('1 班沒設時間')), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      expect(repo.calls, isEmpty);
      expect(button, findsOneWidget);
    });

    testWidgets('手調後可改回班表時數，舊打卡值不混進新草稿', (tester) async {
      const row = PayrollRow(personId: 'qa-a', name: '甲', payType: 'hourly', baseAmount: 250, editable: true,
          autoHours: 8, hours: 6, hoursOverride: 6, scheduleBased: true, gross: 1500);
      await show(tester, _ScheduleRepo(created: true), PayrollEditScreen(membership: owner, month: month, row: row));
      await tester.tap(find.text('修改').first);
      await tester.pumpAndSettle();
      final hours = find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '上班時數');
      final input = tester.widget<TextField>(hours);
      expect(input.decoration?.helperText, contains('留空會使用班表帶入的 8 小時'));
      expect(input.controller!.text, '6');
      expect(find.textContaining('改回打卡帶入的'), findsNothing);
      final reset = find.widgetWithText(TextButton, '改回班表帶入的 8 小時');
      if (reset.hitTestable().evaluate().isEmpty) await tester.ensureVisible(reset);
      await tester.tap(reset);
      await tester.pumpAndSettle();
      // ensureVisible 有可能把按鈕上方的欄位捲出畫面。先核對真實輸入值，再回頂端驗證表單。
      expect(input.controller!.text, '8');
      await tester.drag(find.byType(ListView).first, const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(hours).controller!.text, '8');
      expect(reset, findsNothing);
    });
  });
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));
  registerPayrollScheduleScreenTests();

  testWidgets('切月載入中：顯示「載入中」、所有操作停用；載入完才換成新月份', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = _SlowRepo();
    final shown = DateTime(bizToday().year, bizToday().month - 1, 1); // 畫面預設上個月
    final prev = DateTime(shown.year, shown.month - 1, 1);
    await tester.runAsync(() async {
      await repo.signIn('owner@x', 'x');
      await repo.preparePayroll('yc', shown);
    });
    repo.slowMonth = prev;
    final m = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(
            theme: buildTheme(StorePalette.gold), home: Scaffold(body: PayrollScreen(membership: m, attendanceEnabled: true)))));
    await tester.pumpAndSettle();

    ButtonStyleButton btn(String label) =>
        tester.widget<ButtonStyleButton>(find.ancestor(of: find.text(label), matching: find.bySubtype<ButtonStyleButton>()).first);
    final rowTitle = find.widgetWithText(ListTile, (await tester.runAsync(() => repo.payrollMonth('yc', shown)))!.first.name);

    expect(find.textContaining('${shown.year} 年 ${shown.month} 月・'), findsOneWidget);
    expect(btn('照班表自動帶入薪資').onPressed, isNotNull);
    await tester.scrollUntilVisible(rowTitle, 200, scrollable: find.byType(Scrollable).first);
    expect(tester.widget<ListTile>(rowTitle).onTap, isNotNull);
    // 應計薪名單缺人：列出名字、不能發布
    expect(find.textContaining('新來的（示範）'), findsWidgets);
    expect(btn('發布給員工').onPressed, isNull);

    await tester.scrollUntilVisible(find.byTooltip('上個月'), -200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byTooltip('上個月'));
    await tester.pump();
    // 還在載入上個月：畫面留著原本月份的資料，但全部停用
    expect(find.textContaining('載入 ${prev.year} 年 ${prev.month} 月中'), findsOneWidget);
    expect(find.textContaining('${shown.year} 年 ${shown.month} 月・'), findsOneWidget);
    expect(btn('照班表自動帶入薪資').onPressed, isNull);
    expect(btn('發布給員工').onPressed, isNull);
    await tester.scrollUntilVisible(rowTitle, 200, scrollable: find.byType(Scrollable).first);
    expect(tester.widget<ListTile>(rowTitle).onTap, isNull);

    await tester.scrollUntilVisible(find.byTooltip('上個月'), -200, scrollable: find.byType(Scrollable).first);
    repo.gate.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('載入'), findsNothing);
    expect(find.text('${prev.month} 月薪資還沒建立'), findsOneWidget);
    expect(btn('建立 ${prev.month} 月薪資').onPressed, isNotNull);
  });

  // 程式審查 2026-11-29（ops 0172）：預估卡上的「取消某某的不計薪」改的是員工跨月設定，切月載入中也要停用
  testWidgets('切月載入中：預估提醒上的「取消不計薪」也停用', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = _SlowRepo();
    final shown = DateTime(bizToday().year, bizToday().month - 1, 1); // 畫面預設上個月（還沒建立薪資）
    await tester.runAsync(() async {
      await repo.signIn('owner@x', 'x');
      await repo.setPayrollExempt('yc', 'demo-no-rate', true);
    });
    repo.slowMonth = DateTime(shown.year, shown.month - 1, 1);
    final m = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(
            theme: buildTheme(StorePalette.gold), home: Scaffold(body: PayrollScreen(membership: m, attendanceEnabled: true)))));
    await tester.pumpAndSettle();
    final unexempt = find.widgetWithText(TextButton, '取消 新來的（示範） 的不計薪');
    expect(tester.widget<TextButton>(unexempt).onPressed, isNotNull);

    await tester.tap(find.byTooltip('上個月'));
    await tester.pump();
    expect(find.textContaining('載入'), findsWidgets);
    expect(tester.widget<TextButton>(unexempt).onPressed, isNull);

    repo.gate.complete();
    await tester.pumpAndSettle();
  });

  group('行銷審閱修改（手機尺寸 360×780）', () {
    late DemoRepository repo;
    final month = DateTime(bizToday().year, bizToday().month - 1, 1);
    final owner = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      repo = DemoRepository();
    });

    Future<void> phone(WidgetTester tester) async {
      tester.view.physicalSize = const Size(360 * 3, 780 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
    }

    Future<void> pump(WidgetTester tester, Widget home) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(AppScope(
          state: AppState(repo), child: MaterialApp(theme: buildTheme(StorePalette.gold), home: home)));
      await tester.pumpAndSettle();
      if (home is PayrollEditScreen && home.row.editable) {
        await tester.tap(find.text('修改').first);
        await tester.pumpAndSettle();
      }
    }

    Future<T> io<T>(WidgetTester tester, Future<T> Function() f) async => (await tester.runAsync(f)) as T;

    // 先回到最上面再往下找（清單是懶載入，捲過頭的項目會被拆掉）
    Future<void> scrollTo(WidgetTester tester, Finder f) async {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 5000));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
    }

    testWidgets('老闆：缺薪率提示＋前往員工資料、加班費模式與費率、已手動調整、不計薪說明、發布彙總含總額', (tester) async {
      repo = _MissingRateRepo();
      await phone(tester);
      var opened = 0;
      final hourly = await io(tester, () async {
        await repo.signIn('owner@x', 'x');
        await repo.setPayrollOvertime('yc', 'fixed', 225);
        await repo.preparePayroll('yc', month);
        final h = (await repo.payrollMonth('yc', month)).firstWhere((r) => r.payType == 'hourly' && r.gross != null);
        await repo.savePayrollEntry('yc', h.personId, month, hours: 10);
        return h;
      });
      await pump(tester, PayrollScreen(membership: owner, attendanceEnabled: true, onOpenStaff: () async => opened++));

      // 4. 缺薪率：總額寫「待補齊薪資資料」，另列人數與名字，可前往員工資料
      expect(find.text('待補齊薪資資料'), findsOneWidget);
      expect(find.text('算不出來'), findsNothing);
      expect(find.text('1 人缺少薪資，還不能發布'), findsOneWidget);
      await tester.tap(find.text('前往員工資料'));
      await tester.pumpAndSettle();
      expect(opened, 1);

      // 5. 顯示店內設定的加班費模式與費率，不再列出逐人比較。
      final overtime = find.text('加班費：固定時薪 225 元／小時');
      await scrollTo(tester, overtime);
      expect(overtime, findsOneWidget);
      expect(find.textContaining('加班費可能低於勞基法'), findsNothing);
      expect(find.textContaining('依法比較：'), findsNothing);

      // 6. 手動改過的時數：「已手動調整」標籤，原始帶入放下一行
      final row = find.widgetWithText(ListTile, hourly.name);
      await scrollTo(tester, row);
      expect(find.descendant(of: row, matching: find.text('已手動調整')), findsOneWidget);
      expect(find.descendant(of: row, matching: find.text('原始帶入 ${_h(hourly.autoHours!)} 小時')), findsOneWidget);
      expect(find.textContaining('手動改，'), findsNothing);

      // 2. 不計薪確認視窗：寫清楚是員工層級、影響之後每個月、怎麼恢復
      final noRate = find.widgetWithText(ListTile, '新來的（示範）');
      await scrollTo(tester, noRate);
      await tester.tap(noRate);
      await tester.pumpAndSettle();
      expect(find.textContaining('是這個員工的設定，不只這個月：之後每個還沒發布的月份都不會帶入他的薪資'), findsOneWidget);
      expect(find.textContaining('要恢復：回到薪資清單點他的名字，按「取消不計薪」'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '設為不計薪'));
      await tester.pumpAndSettle();

      // 7. 發布確認：店別、年月、計薪人數、不計薪人數；老闆看得到總額
      final report = await io(tester, () => repo.payrollReport('yc', month));
      await scrollTo(tester, find.text('發布給員工'));
      await tester.tap(find.text('發布給員工'));
      await tester.pumpAndSettle();
      expect(find.text('店別：隱城'), findsOneWidget);
      expect(find.text('年月：${month.year} 年 ${month.month} 月'), findsOneWidget);
      expect(find.text('計薪人數：${report.people} 人'), findsOneWidget);
      expect(find.text('不計薪人數：1 人'), findsOneWidget);
      expect(find.text('薪資總額：${ntd(report.total!)}'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    });

    testWidgets('先加進來、還沒開始上班的人：不會寫「薪資已補上」，教他填到職日（老闆 2026-12-27）', (tester) async {
      repo = _NotStartedRepo();
      await phone(tester);
      await io(tester, () async {
        await repo.signIn('owner@x', 'x');
        await repo.preparePayroll('yc', month);
      });
      await pump(tester, PayrollScreen(membership: owner, attendanceEnabled: true, onOpenStaff: () async {}));
      expect(find.text('1 人缺少薪資，還不能發布'), findsOneWidget);
      expect(find.byKey(const Key('payroll-refresh-draft')), findsNothing, reason: '根本沒有補過薪資，按了也不會變');
      expect(find.textContaining('還沒開始上班的，到他的員工資料填到職日，就不會算進這個月'), findsOneWidget);
    });

    testWidgets('個人薪資：時數不合法不試算、不能存；改回合法才顯示實發', (tester) async {
      await phone(tester);
      final h = await io(tester, () async {
        await repo.signIn('owner@x', 'x');
        await repo.preparePayroll('yc', month);
        return (await repo.payrollMonth('yc', month)).firstWhere((r) => r.payType == 'hourly' && r.gross != null);
      });
      await pump(tester, PayrollEditScreen(membership: owner, month: month, row: h));
      await tester.enterText(find.widgetWithText(TextField, '上班時數'), '73.52');
      await tester.pump();
      expect(find.text('實際入帳金額：時數格式待修正，暫不計算'), findsOneWidget);
      expect(find.textContaining('實際入帳金額 \$'), findsNothing);
      expect(find.textContaining('14,704'), findsNothing); // 200 × 73.52 不該出現
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '儲存')).onPressed, isNull);
      await tester.enterText(find.widgetWithText(TextField, '上班時數'), '73.5');
      await tester.pump();
      expect(find.text('實際入帳金額：時數格式待修正，暫不計算'), findsNothing);
      expect(find.textContaining('實際入帳金額 \$'), findsOneWidget);
    });

    testWidgets('數字欄位格式不對（1..5、空白分開）：停止試算、不能存；天數、加班、獎金、勞健保同一套', (tester) async {
      await phone(tester);
      final rows = await io(tester, () async {
        await repo.signIn('owner@x', 'x');
        await repo.setPayrollOvertime('yc', 'fixed', 200);
        await repo.preparePayroll('yc', month);
        return repo.payrollMonth('yc', month);
      });
      FilledButton save() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, '儲存'));
      Future<void> type(String label, String text) async {
        await tester.enterText(find.widgetWithText(TextField, label), text);
        await tester.pump();
      }

      Future<void> blocked(String label, String text, String kind) async {
        await type(label, text);
        expect(find.text('實際入帳金額：$kind格式待修正，暫不計算'), findsOneWidget, reason: '$label=$text');
        expect(find.textContaining('實際入帳金額 \$'), findsNothing, reason: '$label=$text');
        expect(find.textContaining('格式不對：只能填 0 或正數'), findsOneWidget, reason: '$label=$text');
        expect(save().onPressed, isNull, reason: '$label=$text');
      }

      Future<void> ok(String label, String text) async {
        await type(label, text);
        expect(find.textContaining('格式待修正'), findsNothing, reason: '$label=$text');
        expect(find.textContaining('實際入帳金額 \$'), findsOneWidget, reason: '$label=$text');
        expect(save().onPressed, isNotNull, reason: '$label=$text');
      }

      // 時薪：時數、獎金、勞健保
      final h = rows.firstWhere((r) => r.payType == 'hourly' && r.gross != null);
      await pump(tester, PayrollEditScreen(membership: owner, month: month, row: h));
      await blocked('上班時數', '1..5', '時數');
      expect(find.text('實際入帳金額 \$0'), findsNothing); // 以前會被當空白算成 $0
      await blocked('上班時數', '.', '時數');
      await ok('上班時數', '73.5');
      await blocked('獎金', '1..5', '金額');
      await ok('獎金', '');
      await blocked('勞保費（自付）', '..', '金額');
      await ok('勞保費（自付）', '300');
      // 錯誤輸入要保留原文，避免字母變空白、負數變正數後被誤存。
      for (final invalid in ['abc', '-500']) {
        await blocked('獎金', invalid, '金額');
        expect(tester.widget<TextField>(find.widgetWithText(TextField, '獎金')).controller!.text, invalid);
      }
      await ok('獎金', '500');

      // 日薪：天數
      final d = rows.firstWhere((r) => r.payType == 'daily' && r.gross != null);
      await pump(tester, PayrollEditScreen(membership: owner, month: month, row: d));
      await blocked('上班天數', '1..5', '天數');
      await ok('上班天數', '12');

      // 月薪：加班時數
      final m = rows.firstWhere((r) => r.payType == 'monthly' && r.gross != null && r.otMode == 'fixed');
      await pump(tester, PayrollEditScreen(membership: owner, month: month, row: m));
      await blocked('加班時數', '1..5', '時數');
      await ok('加班時數', '8.5');
    });

    testWidgets('小數位數照資料庫：1.25 天、100.555 元擋下；「1,500」要更正為 1500 才能儲存', (tester) async {
      await phone(tester);
      final rows = await io(tester, () async {
        await repo.signIn('owner@x', 'x');
        await repo.preparePayroll('yc', month);
        return repo.payrollMonth('yc', month);
      });
      FilledButton save() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, '儲存'));
      TextEditingController field(String label) => tester.widget<TextField>(find.widgetWithText(TextField, label)).controller!;
      Future<void> type(String label, String text) async {
        await tester.enterText(find.widgetWithText(TextField, label), text);
        await tester.pump();
      }

      int preview() {
        final t = tester.widgetList<Text>(find.textContaining('實際入帳金額 \$')).single.data!;
        return int.parse(t.replaceAll(RegExp(r'[^0-9]'), ''));
      }

      Future<void> blocked(String label, String text, String kind, String error) async {
        await type(label, text);
        expect(find.text(error), findsOneWidget, reason: '$label=$text');
        expect(find.text('實際入帳金額：$kind格式待修正，暫不計算'), findsOneWidget, reason: '$label=$text');
        expect(find.textContaining('實際入帳金額 \$'), findsNothing, reason: '$label=$text');
        expect(save().onPressed, isNull, reason: '$label=$text');
      }

      // 日薪：天數最多 1 位小數、不超過 31
      final d = rows.firstWhere((r) => r.payType == 'daily' && r.gross != null);
      await pump(tester, PayrollEditScreen(membership: owner, month: month, row: d));
      await blocked('上班天數', '1.25', '天數', '最多 1 位小數（例如 1.5）');
      expect(find.textContaining(ntd(roundYuan(d.baseAmount! * 1.25))), findsNothing); // 不顯示會和資料庫不一樣的試算
      await blocked('上班天數', '32', '天數', '不能超過 31');
      await type('上班天數', '1.2');
      // 月初時，示範資料裡核准的加班（兩天前）落在上個月，日薪會多一筆固定加班費，一起算
      expect(preview(), roundYuan(d.baseAmount! * 1.2 + d.otHours * d.otRate));
      expect(save().onPressed, isNotNull);

      // 時薪：獎金、勞健保最多 2 位小數；時數最多 1 位
      final h = rows.firstWhere((r) => r.payType == 'hourly' && r.gross != null);
      await pump(tester, PayrollEditScreen(membership: owner, month: month, row: h));
      await blocked('獎金', '100.555', '金額', '最多 2 位小數（例如 1500.25）');
      await type('獎金', '');
      await blocked('勞保費（自付）', '300.125', '金額', '最多 2 位小數（例如 1500.25）');
      await type('勞保費（自付）', '300');
      await blocked('上班時數', '73.25', '時數', '最多 1 位小數（例如 1.5）');
      await type('上班時數', '73.5');
      await type('獎金', '100.55');
      expect(save().onPressed, isNotNull);

      // 千分位逗號保留並提示，更正後才恢復試算及儲存。
      await type('獎金', '');
      final before = preview();
      await blocked('獎金', '1,500', '金額', '格式不對：只能填 0 或正數（例如 4、4.5、1500）');
      expect(field('獎金').text, '1,500');
      await type('獎金', '1500');
      expect(field('獎金').text, '1500');
      expect(find.textContaining('格式不對'), findsNothing);
      expect(preview(), before + 1500);
      expect(save().onPressed, isNotNull);
    });

    testWidgets('時數／天數留空＝取消手動修改、用班表帶入值；加班、獎金、勞健保留空存 0', (tester) async {
      await phone(tester);
      String n(double v) => v == v.roundToDouble() ? v.toInt().toString() : '$v';
      Future<PayrollRow> row(String id) async =>
          (await io(tester, () => repo.payrollMonth('yc', month))).firstWhere((r) => r.personId == id);
      // 從清單頁點進去再存（存完會返回上一頁）
      Future<void> edit(PayrollRow r, Map<String, String> input) async {
        await pump(
            tester,
            Builder(
                builder: (ctx) => TextButton(
                    onPressed: () => Navigator.push(ctx,
                        MaterialPageRoute<bool>(builder: (_) => PayrollEditScreen(membership: owner, month: month, row: r))),
                    child: const Text('開啟'))));
        await tester.tap(find.text('開啟'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('修改').first);
        await tester.pumpAndSettle();
        for (final MapEntry(:key, :value) in input.entries) {
          await tester.enterText(find.widgetWithText(TextField, key), value);
          await tester.pump();
        }
        await tester.ensureVisible(find.widgetWithText(FilledButton, '儲存'));
        await tester.tap(find.widgetWithText(FilledButton, '儲存'));
        await tester.pumpAndSettle();
        expect(find.text('開啟'), findsOneWidget); // 已存好並返回
      }

      final rows = await io(tester, () async {
        await repo.signIn('owner@x', 'x');
        await repo.setPayrollOvertime('yc', 'fixed', 200);
        await repo.preparePayroll('yc', month);
        return repo.payrollMonth('yc', month);
      });

      // 時薪：先手動改成 80，再留空 → 回到班表帶入值
      final h = rows.firstWhere((r) => r.payType == 'hourly' && r.autoHours != null);
      await edit(h, {'上班時數': '80', '獎金': '500', '勞保費（自付）': '300'});
      var saved = await row(h.personId);
      expect(saved.hoursOverride, 80);
      expect(saved.bonus, 500);

      await pump(tester, PayrollEditScreen(membership: owner, month: month, row: saved));
      await tester.enterText(find.widgetWithText(TextField, '上班時數'), '');
      await tester.pump();
      expect(find.textContaining('留空會使用班表帶入的 ${n(h.autoHours!)} 小時'), findsOneWidget);
      // ops 0126：勞健保拆成勞保、健保（示範資料的健保照帶入值）
      expect(
          find.text(
              '實際入帳金額 ${ntd(payrollTotal(payType: 'hourly', base: h.baseAmount, hours: h.autoHours, bonus: 500, extras: PayExtras(laborIns: 300, healthIns: h.extras.healthIns))!)}'),
          findsOneWidget); // 試算用帶入值，不是 0

      await edit(saved, {'上班時數': '', '獎金': '', '勞保費（自付）': ''});
      saved = await row(h.personId);
      expect(saved.hoursOverride, isNull); // 不是存 0 蓋掉
      expect(saved.hours, h.autoHours);
      expect(saved.bonus, 0);
      expect(saved.extras.laborIns, 0);

      // 日薪：天數留空同樣回到帶入值
      final d = rows.firstWhere((r) => r.payType == 'daily' && r.autoDays != null);
      await edit(d, {'上班天數': '3'});
      expect((await row(d.personId)).daysOverride, 3);
      await edit(await row(d.personId), {'上班天數': ''});
      saved = await row(d.personId);
      expect(saved.daysOverride, isNull);
      expect(saved.days, d.autoDays);

      // 月薪：加班時數留空存 0
      final m = rows.firstWhere((r) => r.payType == 'monthly' && r.otMode == 'fixed');
      await edit(m, {'加班時數': '8'});
      expect((await row(m.personId)).otHours, 8);
      await edit(await row(m.personId), {'加班時數': ''});
      expect((await row(m.personId)).otHours, 0);
    });

    testWidgets('已發布的個人明細：唯讀文字、沒有輸入框、保留「已發布，無法編輯」', (tester) async {
      await phone(tester);
      final h = await io(tester, () async {
        await repo.signIn('owner@x', 'x');
        await repo.preparePayroll('yc', month);
        await repo.setPayrollExempt('yc', 'demo-no-rate', true);
        await repo.publishPayroll('yc', month);
        return (await repo.payrollMonth('yc', month)).firstWhere((r) => r.payType == 'hourly' && r.gross != null);
      });
      expect(h.editable, isFalse);
      await pump(tester, PayrollEditScreen(membership: owner, month: month, row: h));
      expect(find.byType(TextField), findsNothing);
      expect(find.textContaining('已發布，無法編輯'), findsOneWidget);
      expect(find.text('上班時數'), findsOneWidget);
      expect(find.text(ntd(h.gross!)), findsOneWidget);
      expect(find.textContaining('列印'), findsNothing); // 老闆 2026-11-18 拿掉列印
    });

    // 2026-11-29 程式審查：還沒建立薪資的月份，下面沒有清單可以點，老闆要能直接在預估的提醒上取消不計薪
    testWidgets('老闆：預估提醒「標了不計薪但有排班」，月份還沒建立也能直接取消（ops 0172）', (tester) async {
      repo = _MissingRateRepo();
      await phone(tester);
      await io(tester, () async {
        await repo.signIn('owner@x', 'x');
        await repo.setPayrollExempt('yc', 'demo-no-rate', true);
      });
      await pump(tester, PayrollScreen(membership: owner, attendanceEnabled: true));
      expect(find.text('${month.month} 月薪資還沒建立'), findsOneWidget);
      expect(find.text('新來的（示範） 標了不計薪，但 ${month.month} 月有排 3 班，沒算進預估。'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '取消 新來的（示範） 的不計薪'));
      await tester.pumpAndSettle();
      expect(find.textContaining('取消後這個人回到應計薪名單'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '取消不計薪'));
      await tester.pumpAndSettle();
      expect(find.textContaining('標了不計薪'), findsNothing);
      expect(find.textContaining('新來的（示範） 沒有薪資資料，預估算 0 元'), findsOneWidget);
    });
    testWidgets('店長：看不到自己那一列與總額；發布彙總不顯示總額、不能設不計薪', (tester) async {
      repo = _MissingRateRepo();
      await phone(tester);
      final self = await io(tester, () async {
        await repo.signIn('owner@x', 'x');
        await repo.setPayrollExempt('yc', 'demo-no-rate', true);
        await repo.preparePayroll('yc', month);
        await repo.signIn('manager@x', 'x');
        await repo.preparePayroll('yc', month);
        return (await repo.payrollMonth('yc', month)).singleWhere((r) => r.hidden);
      });
      final mgr = Membership(storeId: 'yc', storeName: '隱城', role: Role.manager, displayName: '示範');
      await pump(tester, PayrollScreen(membership: mgr, attendanceEnabled: true));
      expect(find.textContaining('不含你自己那一列，看不到總計和成本率'), findsOneWidget);
      expect(find.text('待補齊薪資資料'), findsNothing);
      // 店長看得到不計薪提醒，但不能取消
      expect(find.text('新來的（示範） 標了不計薪，但 ${month.month} 月有排 3 班，沒算進預估。要算進來請老闆取消不計薪。'), findsOneWidget);
      expect(find.textContaining('的不計薪'), findsNothing);
      final selfRow = find.widgetWithText(ListTile, self.name);
      await scrollTo(tester, selfRow);
      expect(find.descendant(of: selfRow, matching: find.text('你自己的薪資由老闆處理，這裡看不到')), findsOneWidget);
      expect(tester.widget<ListTile>(selfRow).onTap, isNull);
      await scrollTo(tester, find.text('發布給員工'));
      await tester.tap(find.text('發布給員工'));
      await tester.pumpAndSettle();
      expect(find.text('店別：隱城'), findsOneWidget);
      expect(find.textContaining('薪資總額'), findsNothing);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    });
  });
}

String _h(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
