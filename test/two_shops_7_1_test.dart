// 第 7 批之 1（ops 0369、0370）：兩家店會遇到的小毛病，不用畫面的部分。示範版的人名、金額都是虛構的
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/billing_day.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/repository.dart' show GuestDeposit, StaleWrite, sortDeposits;
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/reservation_sheet.dart';
import 'package:yincheng_ops/data/staff_import.dart';
import 'package:yincheng_ops/data/staff_leave_todo.dart';
import 'package:yincheng_ops/data/vendor_check.dart';

void main() {
  group('B-10 同一位客人的電話', () {
    test('+886、有沒有槓、有沒有空格都認得是同一支；分機不黏在號碼後面', () {
      for (final p in ['0912345678', '0912-345-678', '0912 345 678', '+886 912 345 678', '+886912345678', '886-912-345-678', '+886 0912 345 678']) {
        expect(phoneDigitsOf(p), '0912345678', reason: p);
        expect(phoneLabel(p), '0912-345-678', reason: p);
        expect(phoneTelUrl(p), 'tel:0912345678', reason: p);
        expect(phoneTail(p), endsWith('678'), reason: p);
      }
      expect(phoneParts('02-2912-3456 #12'), ('0229123456', '12'));
      expect(phoneLabel('(02)29123456 轉 105'), '02-2912-3456 #105');
      expect(phoneTelUrl('02-2912-3456 分機 8'), 'tel:0229123456,8');
      expect(sheetPhoneTail('02-2912-3456 #12'), '…456', reason: '印出來的末三碼不能是分機');
    });
    test('外國的電話照客人留的，不硬套台灣的格式', () {
      expect(phoneLabel('+81 90-1234-5678'), '+81 90-1234-5678');
      expect(phoneTelUrl('+81 90-1234-5678'), 'tel:+819012345678');
      expect(phoneDigitsOf('+1 (415) 555-0100'), '14155550100');
    });
    test('搜尋打到一半的 +886 也找得到', () {
      expect(reservationSearchDigits('+886 912'), '0912');
      expect(reservationSearchDigits('0912-3'), '09123');
      expect(reservationSearchDigits('王小姐'), isNull);
    });
  });

  test('B-05 跟吃有關的挑得出來，其他標籤不算', () {
    for (final t in [
      '過敏', '海鮮過敏', '不吃花生', '全素', '吃素', '蛋奶素', '鍋邊素', '素食', '不能吃牛', '忌口', '清真', //
      'Peanut allergy, window seat', 'Vegetarian please', 'gluten-free', '\u5375\u30A2\u30EC\u30EB\u30AE\u30FC\u304C\u3042\u308A\u307E\u3059',
    ]) {
      expect(isFoodAlert(t), isTrue, reason: t);
    }
    for (final t in ['VIP', '熟客', '吧台', '生日', '要素描', '元素', '沒有過敏', '無過敏', 'No allergies', '兒童椅兩張']) {
      expect(isFoodAlert(t), isFalse, reason: t);
    }
    expect(foodAlertsOf(const GuestProfile(phoneDigits: '1', tags: ['VIP', '過敏'], note: '不吃花生')), ['過敏', '不吃花生']);
    expect(foodAlertsOf(const GuestProfile(phoneDigits: '1', tags: ['VIP'], note: '喜歡靠窗')), isEmpty);
    expect(foodAlertsOf(null), isEmpty);
    // 客人這次在備註寫的也算，跟熟客資料一樣的不重複
    Reservation r(String? note) => Reservation(
        id: 'a', date: DateTime(2026, 12, 27), time: '19:00', party: 2, name: '王', phone: '0912345678', //
        note: note, status: 'confirmed', source: 'web', createdAt: DateTime(2026, 12, 20));
    expect(bookingFoodAlerts(r('對花生過敏'), null), ['對花生過敏']);
    expect(bookingFoodAlerts(r('靠窗'), const GuestProfile(phoneDigits: '1', tags: ['過敏'])), ['過敏']);
    expect(bookingFoodAlerts(r('過敏'), const GuestProfile(phoneDigits: '1', tags: ['過敏'])), ['過敏']);
    expect(bookingFoodAlerts(r(null), null), isEmpty);
  });

  group('B-15 兩支手機都開著訂位設定', () {
    final was = {'max_party': 6, 'days_ahead': 60, 'contact_note': null};
    test('各改各的：只送自己改的那一格', () {
      final r = mergeSettings(was, {...was, 'max_party': 8}, {...was, 'days_ahead': 30});
      expect(r.save, {'max_party': 8});
      expect(r.clash, isEmpty);
    });
    test('同一格改成不一樣的：停下來；改成一樣的不算撞到', () {
      expect(mergeSettings(was, {...was, 'max_party': 8}, {...was, 'max_party': 10}).clash, ['max_party']);
      expect(mergeSettings(was, {...was, 'max_party': 8}, {...was, 'max_party': 8}).clash, isEmpty);
    });
    test('每一格都有名字，撞到的時候說得出是哪一格；公休不在裡面', () async {
      final row = bookingSettingsRow((await DemoRepository().reservationSettings('yc'))!);
      expect(row.keys.toSet().difference(bookingSettingsNames.keys.toSet()), isEmpty);
      expect(row.containsKey('closed_weekdays'), isFalse);
    });
  });

  group('A-20 每週提醒選好幾天', () {
    WorkReminder r({int? weekday, List<int> days = const []}) =>
        WorkReminder(id: 'r', title: '叫貨', repeat: 'weekly', weekday: weekday, weekdays: days, startDate: DateTime(2026, 1, 1));
    final wed = DateTime(2026, 12, 23); // 週三
    test('最近一次、下一次照選的每一天算', () {
      final x = r(weekday: 1, days: [1, 3, 5]);
      expect(x.repeatLabel, '每週一、三、五');
      expect(x.lastOccurrence(wed), wed);
      expect(x.nextOccurrence(wed), DateTime(2026, 12, 25));
      expect(x.lastOccurrence(DateTime(2026, 12, 22)), DateTime(2026, 12, 21));
      expect(x.nextOccurrence(DateTime(2026, 12, 25)), DateTime(2026, 12, 28));
    });
    test('只選一天跟以前一樣；週日放最後面唸', () {
      expect(r(weekday: 1).repeatLabel, '每週一');
      expect(r(weekday: 1).lastOccurrence(wed), DateTime(2026, 12, 21));
      expect(r(weekday: 0, days: [0, 6]).repeatLabel, '每週六、日');
    });
    test('資料庫的列：舊的資料庫沒有這一欄', () {
      final row = {'id': 'r', 'title': '叫貨', 'repeat': 'weekly', 'weekday': 2, 'start_date': '2026-01-01'};
      expect(WorkReminder.fromRow(row).days, [2]);
      expect(WorkReminder.fromRow({...row, 'weekdays': [2, 4]}).days, [2, 4]);
    });
    test('示範版：好幾天改成一天，存得回去', () async {
      final repo = DemoRepository();
      await repo.saveReminder('yc', r(weekday: 1, days: [1, 4]), isNew: true);
      var x = (await repo.handoverBoard('yc')).reminders.firstWhere((e) => e.title == '叫貨');
      expect(x.days, [1, 4]);
      await repo.saveReminder('yc', WorkReminder(id: x.id, title: '叫貨', repeat: 'weekly', weekday: 1, weekdays: const [1], startDate: x.startDate));
      x = (await repo.handoverBoard('yc')).reminders.firstWhere((e) => e.title == '叫貨');
      expect(x.days, [1]);
    });
  });

  group('D-11 預支薪水', () {
    const advance = PayItem(income: false, advance: true, label: '預支', amount: 3000);
    const fine = PayItem(income: false, label: '制服', amount: 300);
    test('存進資料庫的樣子；看名稱先勾好', () {
      expect(advance.toJson(), {'side': 'advance', 'label': '預支', 'amount': 3000.0});
      expect(fine.toJson()['side'], 'deduction');
      final back = PayItem.fromJson(const {'side': 'advance', 'label': '預支', 'amount': 3000});
      expect((back.income, back.advance, back.amount), (false, true, 3000.0));
      for (final t in ['預支', '借支', '預支薪水', '先領 3,000']) {
        expect(PayItem.looksAdvance(t), isTrue, reason: t);
      }
      for (final t in ['制服費', '遲到', '餐費']) {
        expect(PayItem.looksAdvance(t), isFalse, reason: t);
      }
    });
    test('從實發扣掉，人事成本照算；其他支出照舊讓人事成本變少', () {
      PayrollRow row(List<PayItem> items) {
        final x = PayExtras(items: items);
        return PayrollRow(
            personId: 'p', name: '小美', payType: 'monthly', baseAmount: 36000, extras: x,
            gross: payrollTotal(payType: 'monthly', base: 36000, extras: x)?.toDouble());
      }

      expect((row(const []).gross, row(const []).laborCost), (36000, 36000));
      expect((row(const [advance]).gross, row(const [advance]).laborCost), (33000, 36000));
      expect((row(const [fine]).gross, row(const [fine]).laborCost), (35700, 35700));
      expect((row(const [advance, fine]).gross, row(const [advance, fine]).laborCost), (32700, 35700));
    });
    test('薪資單照樣列在支出，收入減支出等於實發', () {
      const x = PayExtras(items: [advance, fine]);
      final s = PayrollSlip(
          month: DateTime(2026, 12), storeName: '店', personName: '小美', payType: 'monthly', baseAmount: 36000, extras: x, gross: 32700);
      expect([for (final l in s.deductionLines()) '${l.label} ${l.amount.round()}'], ['預支 3000', '制服 300']);
      expect(s.incomeTotal - s.deductionTotal, s.gross);
    });
  });

  group('D-18 打錯的身分證、少一碼的手機：只提醒', () {
    test('檢查碼對的不說話', () {
      for (final t in ['', 'A123456789', 'a123456789', ' A123456789 ']) {
        expect(nationalIdHint(t), isNull, reason: t);
      }
    });
    test('少一碼、多一碼、打錯一個數字都提醒', () {
      expect(nationalIdHint('A12345678'), contains('1 個英文字加 9 個數字'));
      expect(nationalIdHint('A1234567890'), contains('1 個英文字加 9 個數字'));
      expect(nationalIdHint('1234567890'), contains('1 個英文字加 9 個數字'));
      for (final t in ['A123456788', 'A123465789', 'B123456789']) {
        expect(nationalIdHint(t), '好像打錯了，請再對一次', reason: t);
      }
    });
    test('手機；市話、國外的、一格寫兩支的不管', () {
      expect(staffPhoneHint('912345678'), '好像少了最前面的 0');
      expect(staffPhoneHint('0912-345-67'), '手機是 10 個數字，現在是 9 個');
      for (final t in ['', '0912345678', '+886 912 345 678', '02-2912-3456', '+81 90 1234 5678', '0912345678 / 0922345678']) {
        expect(staffPhoneHint(t), isNull, reason: t);
      }
    });
    test('從 Excel 匯入：手機最前面的 0 不見了自己補回來', () {
      final t = readStaffImportTable(const [
        ['暱稱', '電話', '緊急聯絡電話'],
        ['小美', '912345678', '0229123456'],
        ['阿凱', '0912-345-678', ''],
      ]);
      expect([for (final r in t.rows) (r.phone, r.emergencyPhone)], [('0912345678', '0229123456'), ('0912-345-678', '')]);
    });
  });

  group('D-16 離職要處理的事', () {
    final today = DateTime(2026, 12, 25);
    StaffLeaveTodo t({double? left = 2, StaffLeaveTick? ins, StaffLeaveTick? lv, StaffLeaveTick? pay, DateTime? gone}) => StaffLeaveTodo(
        personId: 'p', name: '阿豪', leaveDate: gone ?? DateTime(2026, 12, 20), specialLeft: left, payMonth: DateTime(2026, 12),
        insurance: ins, leave: lv, pay: pay);
    final done = StaffLeaveTick(DateTime(2026, 12, 21), '店長');
    test('還沒做的列出來；特休沒有剩就不用列', () {
      expect(t().open, ['退保', '沒休完的特休', '最後的薪水']);
      expect(t(left: 0).open, ['退保', '最後的薪水']);
      expect(t(ins: done, lv: done, pay: done).open, isEmpty);
      expect(t().withTick('insurance', done).open, ['沒休完的特休', '最後的薪水']);
      expect(t(ins: done).withTick('insurance', null).open, ['退保', '沒休完的特休', '最後的薪水']);
      expect(t(left: null).open, ['退保', '沒休完的特休', '最後的薪水'], reason: '沒設定過特休：不知道剩幾天，不能當作沒有');
      expect(t(left: null).withTick('leave', done).open, ['退保', '最後的薪水']);
    });
    test('名單上只提醒最近離職的，上線那天不會把以前離職的人全部跳出來', () {
      expect(t().remind(today), isTrue);
      expect(t(gone: DateTime(2027, 1, 5)).remind(today), isTrue, reason: '還沒到最後工作日也先提醒');
      expect(t(gone: DateTime(2026, 10, 1)).remind(today), isFalse);
      expect(t(ins: done, lv: done, pay: done).remind(today), isFalse);
    });
    test('資料庫的列', () {
      final x = StaffLeaveTodo.fromRow(const {
        'person_id': 'p', 'name': '阿豪', 'leave_date': '2026-12-20', 'special_left': 2.5, 'special_amount': 3000,
        'pay_month': '2026-12-01', 'pay_status': 'draft', 'insurance_at': '2026-12-21T04:00:00Z', 'insurance_by': '店長',
        'leave_at': null, 'leave_by': null, 'pay_at': null, 'pay_by': null,
      });
      expect((x.specialLeft, x.specialAmount, x.payStatus, x.insurance?.by, x.leave), (2.5, 3000.0, 'draft', '店長', null));
      final y = StaffLeaveTodo.fromRow(const {
        'person_id': 'p', 'name': '阿豪', 'leave_date': '2026-12-20', 'special_left': null, 'special_amount': null,
        'pay_month': '2026-12-01', 'pay_status': 'none',
      });
      expect((y.specialLeft, y.hasLeave), (null, true));
    });
    test('示範版：設了離職日才有，打勾記得住', () async {
      final repo = DemoRepository();
      final p = (await repo.staffDirectory('yc')).firstWhere((e) => e.kind == 'full' && e.active && e.leaveDate == null);
      expect((await repo.staffLeaveTodo('yc'))!.where((x) => x.personId == p.personId), isEmpty);
      await repo.saveStaffHr('yc', p.personId, leaveDate: bizToday(), only: const {'leave'});
      Future<StaffLeaveTodo> mine() async => (await repo.staffLeaveTodo('yc'))!.firstWhere((x) => x.personId == p.personId);
      expect((await mine()).open, contains('退保'));
      await repo.setStaffLeaveCheck(p.personId, 'insurance', true);
      expect((await mine()).open, isNot(contains('退保')));
      await repo.setStaffLeaveCheck(p.personId, 'insurance', false);
      expect((await mine()).open, contains('退保'));
    });
    test('示範版：兼職沒有特休紀錄＝不知道剩幾天，做不到半年的才是沒有', () async {
      final repo = DemoRepository();
      final part = (await repo.staffDirectory('yc')).firstWhere((e) => e.kind == 'part' && e.active && e.leaveDate == null);
      await repo.saveStaffHr('yc', part.personId, leaveDate: bizToday(), only: const {'leave'});
      final t = (await repo.staffLeaveTodo('yc'))!.firstWhere((x) => x.personId == part.personId);
      final soon = part.hireDate != null && DateTime(part.hireDate!.year, part.hireDate!.month + 6, part.hireDate!.day).isAfter(bizToday());
      expect(t.specialLeft, soon ? 0 : null);
    });
  });

  group('D-23 領時薪的人休特休', () {
    final month = DateTime(bizMonth().year, bizMonth().month + 2);
    Future<PayrollEstimateRow> est(DemoRepository r, String id) async =>
        (await r.payrollEstimate('yc', month)).rows.firstWhere((x) => x.personId == id);

    test('沒填一天幾小時：不算錢，薪資頁和發布前都說；填了就算進時數', () async {
      final repo = DemoRepository();
      final hourly = (await repo.payrollEstimate('yc', month)).rows.firstWhere((x) => x.payType == 'hourly' && !x.hidden);
      final id = hourly.personId;
      await repo.setShift('yc', id, DateTime(month.year, month.month, 6), '特休');
      var e = await est(repo, id);
      expect((e.leaveHours, e.leaveUnpaid), (0.0, true));
      final all = await repo.payrollEstimate('yc', month);
      expect(all.incompleteNote, contains('還沒填特休一天給幾小時'));
      expect(payrollPublishWarnings(month, DateTime(month.year, month.month + 1, 5), const [], all).join(), contains('還沒填特休一天給幾小時'));

      await repo.setLeaveDayHours('yc', id, 5, was: null);
      // 別支手機打開時還沒填：不能蓋掉剛剛填好的（Codex P1）；剛好填一樣的就不用說
      await expectLater(repo.setLeaveDayHours('yc', id, 8, was: null),
          throwsA(isA<StaleWrite>().having((s) => s.message, '說改成幾小時', contains('一天 5 小時'))));
      await repo.setLeaveDayHours('yc', id, 5, was: null);
      e = await est(repo, id);
      expect((e.leaveHours, e.leaveUnpaid), (5.0, false));
      expect(e.estimate! - hourly.estimate!, 5 * hourly.rate!);
      expect(e.howLabel, contains('（班表，含特休 5 小時）'));

      await repo.preparePayroll('yc', month);
      final row = (await repo.payrollMonth('yc', month)).firstWhere((x) => x.personId == id);
      expect((row.leaveHours, row.autoHours), (5.0, e.hours), reason: '草稿跟預估同一個時數');
      final slip = PayrollSlip.fromPayrollRow(row, month, '示範酒吧');
      expect(slip.incomeLines().first.detail, contains('（含特休 5 小時）'));
    });

    test('手動改過時數的分不出來，薪資單不寫；資料庫還沒更新的不會亂提醒', () {
      const r = PayrollRow(
          personId: 'p', name: '小兼', payType: 'hourly', baseAmount: 200, autoHours: 45, hoursOverride: 40, hours: 40, leaveHours: 5, gross: 8000);
      expect(PayrollSlip.fromPayrollRow(r, month, '店').incomeLines().first.detail, '200 × 40 小時');
      final old = PayrollEstimateRow.fromRow(const {
        'person_id': 'p', 'pay_type': 'hourly', 'basis': 'schedule', 'sched_days': 3, 'sched_paid_days': 4, 'hours': 20, 'estimate': 4000, 'rate': 200,
      });
      expect((old.leaveHours, old.leaveUnpaid), (null, false));
    });
  });

  group('C-20 每月結到幾號', () {
    test('「結帳日」那一格看得出是幾號才問', () {
      expect(billingCloseDay('每月 25 號結'), 25);
      expect(billingCloseDay('25'), 25);
      for (final t in ['月底', '每月月底結', '次月 10 號付', '30 號', '看情況']) {
        expect(billingCloseDay(t), isNull, reason: t);
      }
    });
    test('這一期從哪天到哪天；結帳日之後、還在同一個月的單子照樣收', () {
      final m = DateTime(2026, 12);
      expect(billPeriod(m, null), (from: DateTime(2026, 12), to: DateTime(2026, 12, 31)));
      expect(billPeriod(m, DateTime(2026, 11, 26), DateTime(2026, 12, 25)), (from: DateTime(2026, 11, 26), to: DateTime(2026, 12, 25)));
      expect(billPeriod(m, null, DateTime(2026, 12, 25)), (from: DateTime(2026, 12), to: DateTime(2026, 12, 25)), reason: '開始照結帳日算的那個月');
      expect(inBillPeriod(DateTime(2026, 11, 26), m, DateTime(2026, 11, 26)), isTrue);
      expect(inBillPeriod(DateTime(2026, 11, 25), m, DateTime(2026, 11, 26)), isFalse);
      expect(inBillPeriod(DateTime(2026, 12, 31), m, DateTime(2026, 11, 26)), isTrue);
      expect(inBillPeriod(DateTime(2027, 1, 1), m, null), isFalse);
    });
  });

  group('C-26 客人先付的訂金', () {
    GuestDeposit d(String id, {DateTime? on, String status = 'held', DateTime? settled}) => GuestDeposit(
        id: id, receivedOn: DateTime(2026, 12, 1), eventOn: on, customer: id, amount: 1000, status: status, settledOn: settled);
    test('先來的排前面，沒寫哪天的放最後；用掉的在最下面、新的在前', () {
      final list = sortDeposits([
        d('用掉舊', status: 'applied', settled: DateTime(2026, 12, 2)),
        d('沒寫'),
        d('下週', on: DateTime(2027, 1, 2)),
        d('用掉新', status: 'refunded', settled: DateTime(2026, 12, 9)),
        d('明天', on: DateTime(2026, 12, 26)),
      ]);
      expect([for (final x in list) x.id], ['明天', '下週', '沒寫', '用掉新', '用掉舊']);
    });
    test('該來的那天到了、過了才提醒', () {
      final today = DateTime(2026, 12, 25);
      expect(d('a', on: today).due(today), isTrue);
      expect(d('a', on: DateTime(2026, 12, 26)).due(today), isFalse);
      expect(d('a').due(today), isFalse);
      expect(d('a', on: DateTime(2026, 12, 20), status: 'applied', settled: today).due(today), isFalse);
    });
    test('兩家店這一份沒有這個功能', () async {
      if (AppConfig.selfSignup) return;
      expect(await DemoRepository().guestDeposits('yc'), isNull);
    });
    test('打開之後別人改過：後存的不蓋掉', () async {
      final repo = DemoRepository();
      await repo.saveGuestDeposit('yc', d(''));
      await expectLater(repo.saveGuestDeposit('yc', d('沒有這一筆')), throwsA(isA<StaleWrite>()));
    });
  });
}
