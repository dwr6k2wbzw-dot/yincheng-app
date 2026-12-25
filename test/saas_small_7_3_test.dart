// 第 7 批之 3「公版其他的 16 件」的規則（測試報告 2026-12-23）。公版才跑：--dart-define=SELF_SIGNUP=true
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/breakeven_auto.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/month_books.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/repository.dart' show friendlyError;
import 'package:yincheng_ops/data/attendance_models.dart' show PayRate;
import 'package:yincheng_ops/data/insurance.dart' show pensionSelfMonth;
import 'package:yincheng_ops/data/push_open.dart';
import 'package:yincheng_ops/data/store_owner.dart';
import 'package:yincheng_ops/data/subscription.dart';

final _month = DateTime(2026, 11);
const _lines = RevenueLineSet([
  RevenueLine(id: 'cash', kind: 'pay', name: '現金', bucket: 'cash'),
  RevenueLine(id: 'card', kind: 'pay', name: '信用卡', bucket: 'card'),
  RevenueLine(id: 'uber', kind: 'pay', name: 'Uber Eats', bucket: 'delivery'),
  RevenueLine(id: 'panda', kind: 'pay', name: 'foodpanda', bucket: 'delivery', feeRate: 30),
]);

MonthBooks _books({List<ExpenseItem> items = const [], PayrollEstimate? est, FixedCosts fixed = const FixedCosts(rent: 30000), RevenueLineSet lines = _lines}) => MonthBooks()
  ..month = _month
  ..items = items
  ..payrollEst = est
  ..fixed = fixed
  ..lineSet = lines;
MonthlySummary _sum({double uber = 0, double panda = 0, double deliveryFee = 0}) => MonthlySummary(
    month: _month, revenue: 400000, guests: 0, drinksRevenue: 0, foodRevenue: 400000, card: 200000, deliveryFee: deliveryFee,
    lineAmounts: {'cash': 200000.0 - uber - panda, 'card': 200000, 'uber': uber, 'panda': panda});
ExpenseItem _item(String name, double amount) => ExpenseItem(id: name, name: name, category: 'misc', amount: amount);
PayrollEstimate _est(List<PayrollEstimateRow> rows) => PayrollEstimate(rows);

void main() {
  if (!AppConfig.selfSignup) return;

  group('C-02 自己記的收款手續費，不跟自動算的重複扣', () {
    test('照銀行帳單記「收款手續費」：自動的 2% 不再扣', () {
      expect(_books().cardFee(_sum()), 4000);
      for (final name in ['收款手續費', '刷卡手續費', '信用卡手續費', ' 收款手續費 ']) {
        final b = _books(items: [_item(name, 9000)]);
        expect((b.hasManualCardFee, b.cardFee(_sum()), b.itemsOf('misc')), (true, 0, 9000), reason: name);
      }
      expect(_books(items: [_item('手續費（轉帳）', 30)]).cardFee(_sum()), 4000, reason: '別的手續費不算');
    });
    test('每月固定記的也算；打平自動算也認得', () {
      final b = _books()..recurring = [RecurringExpenseItem(id: 'r', name: '收款手續費', category: 'misc', amount: 5000)];
      expect(b.cardFee(_sum()), 0);
      expect([for (final n in ['收款手續費', '信用卡手續費', '電費']) isManualCardFee(_item(n, 1))], [true, true, false]);
    });
  });

  group('C-10 一個算得到薪水的人都沒有：是還沒填，不是 0 元', () {
    final none = _est(const [PayrollEstimateRow(personId: 'a', name: '小美', basis: 'none')]);
    test('沒建員工、都還沒填薪水：當成沒填，損益和匯出都提醒', () {
      for (final e in [_est(const []), none, _est(const [PayrollEstimateRow(personId: 'b', name: '阿明', basis: 'exempt')])]) {
        final b = _books(est: e);
        expect((b.nobodyPaid, b.payrollBase), (true, null));
        expect(b.warnings, contains('尚未輸入人事'));
      }
      expect(_books(est: none).payrollAutoNote, '小美 還沒填薪水');
      expect(_books(est: _est(const [])).payrollAutoNote, isNull, reason: '沒建員工：上面那句就夠了');
    });
    test('一個人做的店填 0：就是 0 元，不再提醒', () {
      final b = _books(est: _est(const []), fixed: const FixedCosts(rent: 30000, payroll: 0));
      expect((b.nobodyPaid, b.payrollBase), (false, 0));
      expect(b.warnings, isEmpty);
    });
    test('有算得到的人、發布過、有看不到的列：照舊用預估', () {
      final some = _est(const [PayrollEstimateRow(personId: 'a', name: '小美', payType: 'monthly', estimate: 30000), PayrollEstimateRow(personId: 'b', name: '阿明', basis: 'none')]);
      expect((_books(est: some).payrollBase, _books(est: some).nobodyPaid), (30000, false));
      expect(_books(est: some).payrollAutoNote, contains('阿明 沒有薪資資料，算 0 元'));
      expect(_books(est: _est(const [PayrollEstimateRow(personId: 'a', name: '小美', basis: 'none', actual: 28000, published: true)])).payrollBase, 28000);
      expect(_books(est: _est(const [PayrollEstimateRow(personId: 'me', name: '你', hidden: true)])).nobodyPaid, isFalse, reason: '店長看不到自己那一列：不能說沒有人');
    });
  });

  group('C-09 有外送收入、抽成沒扣到要說', () {
    test('沒填 %：寫收了多少；填了、以前的還沒重算：另一句；都扣到了不說', () {
      expect(_books().deliveryNotDeducted(_sum(uber: 31790)), (amount: 31790.0, rateSet: false));
      expect(_books().deliveryNotDeducted(_sum(uber: 31790, panda: 1000, deliveryFee: 300)), (amount: 31790.0, rateSet: false), reason: '只算沒填的那一個');
      expect(_books().deliveryNotDeducted(_sum(panda: 10000)), (amount: 10000.0, rateSet: true));
      expect(_books().deliveryNotDeducted(_sum(panda: 10000, deliveryFee: 3000)), isNull);
      expect(_books().deliveryNotDeducted(_sum()), isNull);
    });
    test('自己記了外送抽成、抽成填 0：不用提醒', () {
      expect(_books(items: [_item('外送抽成', 9500)]).deliveryNotDeducted(_sum(uber: 31790)), isNull);
      final zero = RevenueLineSet([for (final l in _lines.all) l.id == 'uber' ? l.copyWith(feeRate: () => 0) : l]);
      expect(_books(lines: zero).deliveryNotDeducted(_sum(uber: 31790)), isNull);
    });
    test('匯出、年度報表最下面也寫', () {
      final b = _books(fixed: const FixedCosts(rent: 30000, payroll: 0))..summary = _sum(uber: 31790);
      expect(b.warnings, ['外送平台收了 \$31,790，抽成還沒填 %，沒有扣']);
      b.summary = _sum(panda: 10000);
      expect(b.warnings, ['外送平台收了 \$10,000，抽成還沒重算，沒有扣']);
    });
  });

  group('F-20 日薪的人也扣勞健保、勞退自提（跟資料庫 0372 同一套）', () {
    final sep = DateTime(2026, 9);
    test('實發：10 天 16,000，扣勞保 738、健保 458', () {
      expect(payrollTotal(payType: 'daily', base: 1600, days: 10, extras: const PayExtras(laborIns: 738, healthIns: 458)), 14804);
      expect(payrollTotal(payType: 'daily', base: 1600, days: 10, insurance: 1196), 14804);
      expect(payrollTotal(payType: 'daily', base: 1600, days: 10), 16000);
    });
    test('自提：填了投保級距才算，月中到職照在職天數', () {
      PayRate rate(double? insured) => PayRate(id: 'r', effectiveFrom: DateTime(2026), payType: 'daily', amount: 1600, insuredSalary: insured, pensionSelfRate: 6);
      expect(pensionSelfMonth(sep, rate(29500)), 1770);
      expect(pensionSelfMonth(sep, rate(null)), isNull);
      expect(payrollPensionDue('daily', month: 1770, empDays: 15), 885);
    });
  });

  group('A-17 改店型：按下去之前講清楚', () {
    StoreKindPlan plan(Map<String, dynamic> j) => StoreKindPlan.fromRpc({'to': 'other', 'from': 'bar', ...j});
    test('酒吧 → 早餐店：用過的、改過的照舊，沒用過的換', () {
      expect(plan({'mode': 'pos', 'swap': ['accounts', 'shifts'], 'cutoff': null, 'keep': [
        {'what': 'categories', 'why': 'used'}, {'what': 'lines', 'why': 'edited'}, {'what': 'cutoff', 'why': 'used'}]}).lines, [
        '「訂位」那一格換成「點單」。線上訂位會關掉；訂位的設定和紀錄都留著，改回來還在。',
        '會計科目、班別換成「早餐店、小吃店」的（還沒用過，直接換）。',
        '進貨類別、營業日換日時間照舊：已經有紀錄在用，要改到各自的設定頁改。',
        '收款方式與營收分類照舊：你改過了。',
        '營收、進貨、員工、班表都不會動。',
      ]);
    });
    test('全新的店：全部換、凌晨 3 點換日；同一類的只換名字', () {
      expect(plan({'mode': 'pos', 'swap': ['categories', 'lines', 'accounts', 'shifts'], 'cutoff': '03:00'}).lines, contains('營業日改成凌晨 3 點換日。'));
      expect(plan({'to': 'cafe'}).lines.first, '只換店型，其他都不變。');
      expect(plan({'to': 'bar', 'from': 'drink', 'mode': 'booking'}).lines.first, startsWith('「點單」那一格換成「訂位」'));
    });
    test('資料庫擋下來的話，代碼拿掉', () {
      expect(friendlyError(Exception('message: STORE_KIND_BLOCKED：還有 1 組之後的訂位，先處理完再改')), '還有 1 組之後的訂位，先處理完再改');
      expect(friendlyError(Exception('message: OWNER_PENDING：已經有一個在等對方回覆，先取消才能換人')), '已經有一個在等對方回覆，先取消才能換人');
    });
  });

  group('F-11 加老闆、移交', () {
    test('被邀請的人看到的：誰、哪家店、接受之後會怎樣', () {
      final i = OwnerInvite.listFrom([
        {'id': 'o1', 'store_id': 's', 'store': '巷口早餐', 'kind': 'transfer', 'from_name': '阿闆', 'expires_at': '2027-01-01T04:00:00+00:00'},
        {'id': 'o2', 'store_id': 's', 'store': '巷口早餐', 'kind': 'add', 'from_name': '阿闆', 'expires_at': null},
      ]);
      expect([for (final x in i) x.title], ['阿闆 想把「巷口早餐」交給你', '阿闆 想加你當「巷口早餐」的老闆']);
      expect(i.first.after.first, '你變成老闆，阿闆 改成店長。');
      expect(i.last.after.first, contains('薪資'));
      expect(OwnerInvite.listFrom(null), isEmpty);
    });
    test('狀態：等誰回覆、還接著什麼', () {
      final s = OwnerState.fromRpc({'holder': 'u1', 'me_holder': true, 'owners': 2, 'stores': 1, 'linked': ['cloud', 'openapi', '新的'],
        'offer': {'id': 'o', 'kind': 'add', 'to_user': 'u2', 'to_name': '阿長', 'from_name': '阿闆', 'expires_at': '2027-01-01T04:00:00+00:00'}});
      expect((s.meHolder, s.owners, s.offer?.toName, s.offer?.transfer), (true, 2, '阿長', false));
      expect(ownerLinkedLines(s.linked), hasLength(2), reason: '不認得的不列');
    });
    test('新增分店：不是開帳號的老闆不能加；資料庫還沒更新照舊', () {
      bool can(Map<String, dynamic> j) => SubscriptionStatus.fromJson({'managed': true, ...j}).canAddBranch;
      expect([can({'add_branch': true}), can({'add_branch': false}), can({})], [true, false, true]);
    });
    test('點通知：老闆與移交、開放平台', () {
      const sid = '00000000-0000-0000-0000-000000000001';
      expect([for (final t in ['owner', 'openapi']) pushOpenTab(Uri.parse('https://x/?open=$t&sid=$sid'))], ['push:owner', 'push:openapi']);
      expect(pushOpenStore(Uri.parse('https://x/?open=openapi&sid=$sid')), sid);
      expect(pushKindInfo['account']?.title, '店的帳號');
    });
  });

  test('示範版的小鈴鐺：老闆、店長有平台回覆的需求單，點了找得到那一張；員工沒有（2026-12-25）', () async {
    for (final (mail, n) in [('owner@demo', 1), ('manager@demo', 1), ('staff@demo', 0)]) {
      final repo = DemoRepository();
      await repo.signIn(mail, 'x');
      final bell = [for (final x in (await repo.notifications('yc')).items) if (x.kind == 'platform_wish') x.refId];
      expect(bell, hasLength(n), reason: mail);
      expect([for (final w in await repo.platformWishes('yc')) w.id], containsAll(bell));
    }
  });
}
