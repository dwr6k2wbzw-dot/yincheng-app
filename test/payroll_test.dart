// 2026-11-15 班表第二階段：自動算薪資、薪資單。
// 真實 10 月 12 人的金額、總計、成本率，以及店長看不到自己、員工只看自己的權限，都在私人 repo 的 tests/26_payroll.sql（資料庫端）驗；
// 這裡只用虛構的人名和金額，驗 App 端的試算公式（要和資料庫同一套）、薪資單內容、示範資料。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/repository.dart';

void main() {
  group('試算公式（和資料庫 app.payroll_total 一樣）', () {
    test('日薪：日薪 × 天數＋獎金，不扣勞健保', () {
      expect(payrollTotal(payType: 'daily', base: 1500, days: 12, bonus: 300, insurance: 999), 18300);
    });

    test('時薪：時數 × 時薪＋獎金−勞健保', () {
      expect(payrollTotal(payType: 'hourly', base: 190, hours: 80.5, bonus: 0, insurance: 250), 15045);
    });

    test('月薪＋固定加班時薪', () {
      expect(payrollTotal(payType: 'monthly', base: 40000, bonus: 2000, insurance: 1500, otHours: 6, otRate: 200), 41700);
    });

    test('月薪＋依勞基法加班（÷240，前 2 小時 ×1.34、之後 ×1.67）', () {
      // 36000/240=150；150×(1.34×4＋1.67×1)=150×7.03=1054.5 → 1055
      expect(payrollTotal(payType: 'monthly', base: 36000, otMode: 'lsa', otHours: 4, otHours2: 1), 37055);
    });

    test('沒有薪率＝算不出來', () {
      expect(payrollTotal(payType: 'hourly', base: null, hours: 10), isNull);
    });

    test('四捨五入到元：.5 進位（和 Postgres numeric 一樣，負數離 0 遠）', () {
      expect(roundYuan(100.5), 101);
      expect(roundYuan(100.49), 100);
      expect(roundYuan(-100.5), -101);
      expect(roundYuan(0.1 + 0.2 + 0.2), 1);
    });

    test('扣項（ops 0124）：三種計薪方式都從實發扣掉', () {
      expect(payrollTotal(payType: 'daily', base: 1500, days: 12, bonus: 300, deduction: 500), 17800);
      expect(payrollTotal(payType: 'hourly', base: 190, hours: 80.5, insurance: 250, deduction: 45), 15000);
      expect(payrollTotal(payType: 'monthly', base: 40000, bonus: 2000, insurance: 1500, otHours: 6, otRate: 200, deduction: 1700), 40000);
      // 沒填＝0，跟原本的結果一樣
      expect(payrollTotal(payType: 'monthly', base: 40000, bonus: 2000, insurance: 1500, otHours: 6, otRate: 200), 41700);
    });

    test('薪資單多一行「扣項」，每一行加起來等於實發', () {
      final s = PayrollSlip(
          month: DateTime(2031, 1), storeName: '虛構店', personName: '虛構', payType: 'hourly', baseAmount: 190, hours: 80.5,
          insurance: 250, deduction: 45, gross: 15000);
      final lines = s.lines();
      expect(lines.where((l) => l.label == '扣項').single.amount, -45);
      expect(lines.fold<double>(0, (a, l) => a + l.amount), 15000);
      // 沒有扣項就不多那一行
      expect(PayrollSlip(month: DateTime(2031, 1), storeName: '虛構店', personName: '虛構', payType: 'hourly', baseAmount: 190, hours: 1, gross: 190)
          .lines().any((l) => l.label == '扣項'), isFalse);
    });

    test('數字欄位：格式不對（1..5、abc、負數）跟空白分開；0 和正數才算對', () {
      String? e(String t) => payrollNumberError(t, decimals: 2);
      for (final t in ['1..5', 'abc', '-3', '-0.5', '.', '..', '4.5.', '1,500', 'NaN', 'Infinity', '1e999']) {
        expect(e(t), '格式不對：只能填 0 或正數（例如 4、4.5、1500）', reason: t);
      }
      for (final t in ['', '  ', '0', '4', '4.5', '.5', '5.', '1500', ' 73.5 ']) {
        expect(e(t), isNull, reason: t);
      }
    });

    test('數字欄位小數位數照資料庫：天數 1 位、金額 2 位（多的會被資料庫四捨五入）；上限照欄位檢查', () {
      // 天數 numeric(4,1)：1.25 天存進去會變 1.3 天，日薪 2,000 會從試算 2,500 變 2,600
      expect(payrollNumberError('1.25', decimals: 1, max: 31), '最多 1 位小數（例如 1.5）');
      for (final t in ['1.2', '1.20', '1.0', '12', '31', '31.0']) {
        expect(payrollNumberError(t, decimals: 1, max: 31), isNull, reason: t);
      }
      expect(payrollNumberError('32', decimals: 1, max: 31), '不能超過 31');
      expect(payrollNumberError('31.5', decimals: 1, max: 31), '不能超過 31');
      // 金額 numeric(10,2)
      for (final t in ['100.555', '0.001', '1500.125']) {
        expect(payrollNumberError(t, decimals: 2), '最多 2 位小數（例如 1500.25）', reason: t);
      }
      for (final t in ['100.55', '100.550', '100.5', '0.01']) {
        expect(payrollNumberError(t, decimals: 2), isNull, reason: t);
      }
    });

    test('時數只能 0.5 的倍數', () {
      for (final v in [0.0, 4.0, 4.5, 82.5, 160.0]) {
        expect(isHalfHour(v), isTrue, reason: '$v');
      }
      for (final v in [4.25, 16.3, 0.1, 82.75]) {
        expect(isHalfHour(v), isFalse, reason: '$v');
      }
    });
  });

  group('薪資單', () {
    final slip = PayrollSlip(
        month: DateTime(2026, 9, 1),
        storeName: '示範店',
        personName: '王<小明>',
        payType: 'monthly',
        baseAmount: 36000,
        otHours: 3,
        otRate: 200,
        bonus: 1000,
        insurance: 1100,
        note: '含 A&B 活動',
        gross: 36500);

    test('每一行：底薪、加班費、獎金、勞健保（扣）合起來＝實發', () {
      final lines = slip.lines();
      expect(lines.map((l) => l.label), ['底薪', '加班費', '獎金', '代扣勞健保費']);
      expect(lines.fold<double>(0, (a, l) => a + l.amount), slip.gross);
    });

    test('每一項先四捨五入到元；和實發對不上時多一行「進位調整」，加總一定＝實發', () {
      expect(slip.lines().any((l) => l.label == '進位調整'), isFalse); // 整數的不會多一行
      // 時薪 183 × 10.25＝1875.75 → 1876；獎金 100.5 → 101；合計 1976.25 → 實發 1976
      expect(payrollTotal(payType: 'hourly', base: 183, hours: 10.25, bonus: 100.5), 1976);
      final odd = PayrollSlip(
          month: DateTime(2026, 9, 1), storeName: 's', personName: 'p', payType: 'hourly', baseAmount: 183, hours: 10.25,
          bonus: 100.5, gross: 1976);
      final lines = odd.lines();
      expect(lines.map((l) => l.amount), [1876, 101, -1]);
      expect(lines.last.label, '進位調整');
      expect(lines.fold<double>(0, (a, l) => a + l.amount), odd.gross);
      for (final l in lines) {
        expect(l.amount, l.amount.roundToDouble(), reason: '${l.label} 要是整數元');
      }
    });

    test('時薪、日薪的說明寫出單價 × 數量', () {
      final h = PayrollSlip(month: DateTime(2026, 9, 1), storeName: 's', personName: 'p', payType: 'hourly', baseAmount: 200, hours: 82.5);
      expect(h.lines().first.detail, '200 × 82.5 小時');
      final d = PayrollSlip(month: DateTime(2026, 9, 1), storeName: 's', personName: 'p', payType: 'daily', baseAmount: 1800, days: 3);
      expect(d.lines().single.amount, 5400);
    });

    // ---------- ops 0126：薪資單改成收入／支出兩欄（老闆 2026-11-17）----------
    test('公式：其他項目（全勤、勞保、健保、眷屬健保、所得稅、自訂）— 跟資料庫測試同一組數字', () {
      const tim = PayExtras(attendanceBonus: 1000, laborIns: 300, healthIns: 200, dependentsIns: 100, incomeTax: 50, cashPaid: 2000, items: [
        PayItem(income: true, label: '交通津貼', amount: 500),
        PayItem(income: false, label: '制服', amount: 150),
      ]);
      expect(tim.income, 1500);
      expect(tim.deduction, 800);
      expect(payrollTotal(payType: 'hourly', base: 250, hours: 18, extras: tim), 5200); // 領現不影響實發
      expect(
          payrollTotal(
              payType: 'daily', base: 2000, days: 12,
              extras: const PayExtras(attendanceBonus: 1000, incomeTax: 500, items: [PayItem(income: false, label: '借支', amount: 300)])),
          24200);
      expect(
          payrollTotal(
              payType: 'monthly', base: 44000, otHours: 8.5, bonus: 3000, insurance: 3030,
              extras: const PayExtras(attendanceBonus: 2000, laborIns: 1100, healthIns: 700, dependentsIns: 700, incomeTax: 170)),
          45000);
      // 沒填＝跟原本一樣
      expect(payrollTotal(payType: 'monthly', base: 44000, otHours: 8.5, bonus: 3000, insurance: 3030), 45670);
    });

    test('存檔送給資料庫的 p_more：每一項都帶、自訂項目照格式', () {
      const e = PayExtras(attendanceBonus: 1000, cashPaid: 2000, items: [PayItem(income: true, label: '交通津貼', amount: 500)]);
      expect(e.toJson(), {
        'attendance_bonus': 1000.0, 'labor_ins': 0.0, 'health_ins': 0.0, 'dependents_ins': 0.0, 'income_tax': 0.0, 'cash_paid': 2000.0,
        'extra_items': [{'side': 'income', 'label': '交通津貼', 'amount': 500.0}],
      });
      final back = PayExtras.fromRow({...e.toJson(), 'extra_items': e.toJson()['extra_items']});
      expect(back.items.single.label, '交通津貼');
      expect(back.items.single.income, isTrue);
      // 資料庫還沒更新（沒有這些欄位）＝全部 0、沒有自訂項目
      expect(PayExtras.fromRow(const {}).income + PayExtras.fromRow(const {}).deduction, 0);
      expect(PayExtras.fromRow(const {}).items, isEmpty);
    });

    final rich = PayrollSlip(
        month: DateTime(2031, 3, 1), storeName: '虛構店', companyName: '虛構餐飲股份有限公司', personName: '王大明', payType: 'monthly',
        baseAmount: 44000, otHours: 8.5, otRate: 200, bonus: 3000,
        extras: const PayExtras(attendanceBonus: 2000, laborIns: 1100, healthIns: 700, dependentsIns: 700, incomeTax: 170, cashPaid: 5000, items: [
          PayItem(income: true, label: '交通津貼', amount: 600),
          PayItem(income: false, label: '制服', amount: 300),
        ]),
        note: '三月調薪', gross: 48330, publishedAt: DateTime(2031, 4, 5));

    test('薪資單：收入、支出各一欄，有金額才列；收入合計 − 支出合計 ＝ 實發；實際入帳 ＝ 實發 − 領現', () {
      expect(payrollTotal(payType: 'monthly', base: 44000, otHours: 8.5, bonus: 3000, extras: rich.extras), 48330);
      expect(rich.incomeLines().map((l) => l.label), ['底薪', '加班費', '全勤獎金', '獎金', '交通津貼']);
      expect(rich.deductionLines().map((l) => l.label), ['代扣勞保費', '代扣健保費', '代扣眷屬健保費', '所得稅', '制服']);
      expect(rich.deductionLines().every((l) => l.amount > 0), isTrue); // 支出那一欄金額是正的
      expect(rich.incomeTotal, 51300);
      expect(rich.deductionTotal, 2970);
      expect(rich.incomeTotal - rich.deductionTotal, rich.gross);
      expect(rich.cashPaid, 5000);
      expect(rich.transfer, 43330);
      expect(rich.lines().fold<double>(0, (a, l) => a + l.amount), rich.gross); // 排成一欄也對得起來
      // 沒有金額的不列：只有本薪的人，支出那一欄是空的
      final plain = PayrollSlip(month: DateTime(2031, 3, 1), storeName: 's', personName: 'p', payType: 'daily', baseAmount: 1800, days: 3, gross: 5400);
      expect(plain.incomeLines().map((l) => l.label), ['日薪']);
      expect(plain.deductionLines(), isEmpty);
      expect(plain.cashPaid, 0);
      expect(plain.transfer, 5400);
    });

    test('薪資單：進位差額放在收入那一欄，收入合計 − 支出合計 還是等於實發', () {
      // 時薪 183 × 10.25＝1875.75 → 1876；勞保 100.5 → 101；1875.75 − 100.5 ＝ 1775.25 → 實發 1775；各項進位後 1876 − 101 ＝ 1775（剛好）
      final a = PayrollSlip(
          month: DateTime(2031, 3, 1), storeName: 's', personName: 'p', payType: 'hourly', baseAmount: 183, hours: 10.25,
          extras: const PayExtras(laborIns: 100.5), gross: 1775);
      expect(a.incomeTotal - a.deductionTotal, 1775);
      // 獎金 100.5 → 101；合計 1976.25 → 實發 1976；各項進位後 1977，差 −1 放收入欄
      final b = PayrollSlip(
          month: DateTime(2031, 3, 1), storeName: 's', personName: 'p', payType: 'hourly', baseAmount: 183, hours: 10.25, bonus: 100.5, gross: 1976);
      expect(b.incomeLines().last.label, '進位調整');
      expect(b.incomeTotal, 1976);
      expect(b.deductionTotal, 0);
    });

    test('薪資單抬頭：公司登記全名；沒設（或空白）就用店名', () {
      expect(rich.title, '虛構餐飲股份有限公司');
      expect(PayrollSlip(month: DateTime(2031, 3, 1), storeName: '虛構店', personName: 'p', payType: 'daily').title, '虛構店');
      expect(PayrollSlip(month: DateTime(2031, 3, 1), storeName: '虛構店', companyName: '  ', personName: 'p', payType: 'daily').title, '虛構店');
    });

    test('老闆 2026-11-18：底薪下面不再寫「月薪」', () {
      final m = PayrollSlip(month: DateTime(2031, 3, 1), storeName: 's', personName: 'p', payType: 'monthly', baseAmount: 40000, gross: 40000);
      expect(m.incomeLines().first.label, '底薪');
      expect(m.incomeLines().first.detail, '');
    });

    test('管理頁的清單轉成薪資單：姓名用全名、帶公司名稱和其他項目', () {
      const row = PayrollRow(
          personId: 'p1', name: '王大明', slipName: '王大明', payType: 'hourly', baseAmount: 200, hours: 10,
          extras: PayExtras(laborIns: 277), gross: 1723);
      final s = PayrollSlip.fromPayrollRow(row, DateTime(2031, 3, 1), '虛構店', companyName: '虛構餐飲股份有限公司');
      expect(s.personName, '王大明');
      expect(s.title, '虛構餐飲股份有限公司');
      expect(s.deductionLines().single.label, '代扣勞保費');
      // 沒另外給 slipName 的（舊資料）照名字
      expect(const PayrollRow(personId: 'p2', name: '阿明', payType: 'hourly').slipName, '阿明');
    });

  });

  group('示範資料', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('老闆：建立 → 改一個人 → 缺人不能發布 → 設不計薪 → 發布後不能改 → 重新開啟', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@x', 'x');
      final m = DateTime(2026, 9, 1);
      expect((await repo.payrollReport('yc', m)).status, isNull);
      final n = await repo.preparePayroll('yc', m);
      expect(n, greaterThan(0));
      final rows = await repo.payrollMonth('yc', m);
      final hourly = rows.firstWhere((r) => r.payType == 'hourly' && r.gross != null);
      // 時數只能 0.5 的倍數
      await expectLater(repo.savePayrollEntry('yc', hourly.personId, m, hours: 10.25), throwsA(anything));
      final g = await repo.savePayrollEntry('yc', hourly.personId, m, hours: 10, bonus: 100, insurance: 50);
      expect(g, 200 * 10 + 100 - 50 - hourly.extras.deduction); // 示範資料的勞保、健保（ops 0126）不動
      // 應計薪名單缺一位沒有薪率的人：總計不算、畫面列出名字、不能發布
      var report = await repo.payrollReport('yc', m);
      expect(report.missingNames, hasLength(1));
      expect(report.total, isNull);
      final missing = (await repo.payrollMonth('yc', m)).singleWhere((r) => r.missingRate);
      expect(missing.name, report.missingNames.single);
      await expectLater(repo.publishPayroll('yc', m), throwsA(anything));
      // 老闆把他設成不計薪 → 名單補齊、可以發布
      await repo.setPayrollExempt('yc', missing.personId, true);
      report = await repo.payrollReport('yc', m);
      expect(report.missingNames, isEmpty);
      expect((await repo.payrollMonth('yc', m)).singleWhere((r) => r.personId == missing.personId).exempt, isTrue);
      expect(report.total,
          (await repo.payrollMonth('yc', m)).where((r) => !r.exempt).fold<double>(0, (a, r) => a + r.gross!));
      await repo.publishPayroll('yc', m);
      // 已發布的月份用發布當時的名單：之後名單有變（取消不計薪）也不會讓總計變空白
      final publishedTotal = (await repo.payrollReport('yc', m)).total;
      await repo.setPayrollExempt('yc', missing.personId, false);
      report = await repo.payrollReport('yc', m);
      expect(report.missingNames, isEmpty);
      expect(report.total, publishedTotal);
      expect((await repo.payrollMonth('yc', m)).any((r) => r.personId == missing.personId), isFalse);
      await expectLater(repo.savePayrollEntry('yc', hourly.personId, m, hours: 11), throwsA(anything));
      await repo.reopenPayroll('yc', m, '補獎金');
      expect((await repo.payrollReport('yc', m)).published, isFalse);
    });

    test('先設不計薪的人，帶入時不建立他的薪資列，總額不含他', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@x', 'x');
      final m = DateTime(2026, 8, 1);
      final people = (await repo.shiftMonth('yc', m)).people;
      final skip = people[1].id;
      await repo.setPayrollExempt('yc', skip, true);
      expect(await repo.preparePayroll('yc', m), people.length - 1);
      final rows = await repo.payrollMonth('yc', m);
      expect(rows.any((r) => r.personId == skip), isFalse);
      expect(rows.where((r) => r.personId != 'demo-no-rate').length, people.length - 1);
    });

    test('店長（示範）：看不到自己那一列、沒有總計與成本率；不能改自己、不能設不計薪', () async {
      final repo = DemoRepository();
      await repo.signIn('manager@x', 'x');
      expect((await repo.myMemberships()).first.role.name, 'manager');
      final m = DateTime(2026, 7, 1);
      await repo.preparePayroll('yc', m);
      final rows = await repo.payrollMonth('yc', m);
      // 示範店長＝班表上的阿凱（p1）；原本拿第一列（老闆阿明）當自己（掌櫃全 10 情境重測 P0 #2）
      final self = rows.singleWhere((r) => r.hidden);
      expect(self.personId, 'p1');
      expect(self.gross, isNull);
      final report = await repo.payrollReport('yc', m);
      expect(report.total, isNull);
      expect(report.costRate, isNull);
      expect(report.visibleTotal, rows.where((r) => !r.hidden && r.gross != null).fold<double>(0, (a, r) => a + r.gross!));
      await expectLater(repo.savePayrollEntry('yc', self.personId, m, bonus: 1), throwsA(anything));
      await expectLater(repo.setPayrollExempt('yc', 'demo-no-rate', true), throwsA(anything));
    });

    test('員工：不能看薪資清單；綁定沒確認就沒有薪資單', () async {
      final staff = DemoRepository(paidMonth: true);
      await staff.signIn('staff@x', 'x');
      await expectLater(staff.payrollMonth('yc', DateTime(2026, 9, 1)), throwsA(anything));
      await expectLater(staff.setPayrollExempt('yc', 'someone', true), throwsA(anything));
      expect(await staff.myPayslips('yc'), isNotEmpty);

      final pending = DemoRepository(paidMonth: true);
      await pending.signIn('unverified-staff@x', 'x');
      expect(await pending.myPayslips('yc'), isEmpty);
    });
  });

  group('畫面上「薪率」改叫「薪資」（2026-11-15 老闆）', () {
    test('資料庫守衛的訊息還寫「薪率」，顯示時換成「薪資」', () {
      expect(friendlyError(Exception('message: 薪率只能往後加：生效日要晚於已有的生效日（已生效的不能改）, code: P0001')),
          '薪資只能往後加：生效日要晚於已有的生效日（已生效的不能改）');
      expect(friendlyError(Exception('message: 已生效的薪率不能刪除, code: P0001')), '已生效的薪資不能刪除');
      expect(friendlyError(Exception('message: 還有人沒有薪率或還沒帶入，不能發布：示範甲, code: 22023')),
          '還有人沒有薪資或還沒帶入，不能發布：示範甲');
    });
  });

  group('薪資預估（ops 0129）', () {
    Map<String, dynamic> row(String id, String type, double est, {double? actual, bool pub = false, bool hidden = false, int untimed = 0}) => {
          'person_id': id, 'name': '示範$id', 'pay_type': type, 'rate': hidden ? null : 200, 'basis': type == 'monthly' ? 'monthly' : 'schedule',
          'days': type == 'daily' ? 3 : null, 'hours': type == 'hourly' ? 29.5 : null, 'sched_days': 3, 'sched_hours': 29.5,
          'untimed': untimed, 'extra': 0, 'estimate': hidden ? null : est, 'actual': actual, 'published': pub, 'hidden': hidden,
        };
    test('合計、分類、沒時間的班', () {
      final e = PayrollEstimate([
        PayrollEstimateRow.fromRow(row('a', 'monthly', 40000)),
        PayrollEstimateRow.fromRow(row('b', 'daily', 6000)),
        PayrollEstimateRow.fromRow(row('c', 'hourly', 5900, untimed: 1)),
      ]);
      expect(e.total, 51900);
      expect(e.autoBase, 51900);
      expect(e.totalOf('hourly'), 5900);
      expect(e.countOf('daily'), 1);
      expect(e.untimed, 1);
      expect(e.actualTotal, isNull);
      expect(e.hasHidden, isFalse);
    });
    test('發布了：總覽用實際應發', () {
      final e = PayrollEstimate([
        PayrollEstimateRow.fromRow(row('a', 'monthly', 40000, actual: 41000, pub: true)),
        PayrollEstimateRow.fromRow(row('b', 'hourly', 5000, actual: 4800, pub: true)),
      ]);
      expect(e.actualTotal, 45800);
      expect(e.autoBase, 45800);
    });
    test('店長自己那列：沒有金額、標出來', () {
      final e = PayrollEstimate([
        PayrollEstimateRow.fromRow(row('a', 'monthly', 40000)),
        PayrollEstimateRow.fromRow(row('me', 'monthly', 0, hidden: true)),
      ]);
      expect(e.total, 40000);
      expect(e.hasHidden, isTrue);
      expect(e.countOf('monthly'), 1);
    });
    test('沒有薪資資料的人：列出名字、提醒預估不完整（Codex P2）', () {
      final none = {...row('n', 'hourly', 0), 'rate': null, 'basis': 'none', 'estimate': null};
      final e = PayrollEstimate([
        PayrollEstimateRow.fromRow(row('a', 'monthly', 40000)),
        PayrollEstimateRow.fromRow(none),
        PayrollEstimateRow.fromRow(row('me', 'monthly', 0, hidden: true)),
      ]);
      expect(e.missingNames, ['示範n']);
      expect(e.incompleteNote, contains('示範n 沒有薪資資料'));
      expect(PayrollEstimate([PayrollEstimateRow.fromRow(row('a', 'monthly', 40000))]).incompleteNote, isNull);
      expect(PayrollEstimate([PayrollEstimateRow.fromRow(row('c', 'hourly', 100, untimed: 2))]).incompleteNote, '2 班沒設時間，沒算進時數');
    });
    test('標了不計薪但有排班：不算進合計、不列在每個人，另外提醒（ops 0172）', () {
      final ex = {...row('x', 'hourly', 0), 'pay_type': null, 'rate': null, 'basis': 'exempt', 'estimate': null, 'sched_days': 5};
      final e = PayrollEstimate([
        PayrollEstimateRow.fromRow(row('a', 'monthly', 40000)),
        PayrollEstimateRow.fromRow(ex),
        PayrollEstimateRow.fromRow({...ex, 'person_id': 'me', 'hidden': true}),
      ]);
      expect(e.total, 40000);
      expect(e.countOf('hourly'), 0);
      expect(e.counted.map((r) => r.personId), ['a']);
      expect(e.exemptScheduled.map((r) => r.name), ['示範x']);
      expect(e.exemptScheduled.single.schedDays, 5);
      expect(e.missingNames, isEmpty);
      expect(e.incompleteNote, '1 人標了不計薪但有排班，沒算進來');
      expect(PayrollEstimateRow.fromRow(ex).howLabel, '不計薪');
    });
    test('怎麼算的說明', () {
      expect(PayrollEstimateRow.fromRow(row('c', 'hourly', 5900)).howLabel, '時薪 200 × 29.5 小時（班表）');
      expect(PayrollEstimateRow.fromRow(row('b', 'daily', 600)).howLabel, '日薪 200 × 3 天（班表）');
      expect(PayrollEstimateRow.fromRow(row('a', 'monthly', 200)).howLabel, '月薪 200');
    });
    test('示範資料：店長看不到自己那列', () async {
      SharedPreferences.setMockInitialValues({});
      final owner = DemoRepository();
      await owner.signIn('owner@x', 'x');
      final all = await owner.payrollEstimate('yc', DateTime(2026, 11));
      expect(all.rows, isNotEmpty);
      expect(all.hasHidden, isFalse);
      expect(all.total, greaterThan(0));
      final mgr = DemoRepository();
      await mgr.signIn('manager@x', 'x');
      final mine = await mgr.payrollEstimate('yc', DateTime(2026, 11));
      expect(mine.hasHidden, isTrue);
      expect(mine.total, lessThan(all.total));
    });
  });
}
