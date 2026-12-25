// 第 7 批之 1 只在公版的部分（ops 0370）：各自的手續費率、每月結到幾號、客人先付的訂金。公版才跑：--dart-define=SELF_SIGNUP=true
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/month_books.dart';
import 'package:yincheng_ops/data/repository.dart' show GuestDeposit, StaleWrite;
import 'package:yincheng_ops/data/revenue_lines.dart';
import 'package:yincheng_ops/data/vendor_check.dart';
import 'package:yincheng_ops/data/vendor_check_service.dart';

void main() {
  if (!AppConfig.selfSignup) return;
  final today = bizToday(), month = bizMonth();

  group('A-19 刷卡、行動支付各自的手續費率', () {
    const set = RevenueLineSet([
      RevenueLine(id: 'cash', kind: 'pay', name: '現金', bucket: 'cash'),
      RevenueLine(id: 'card', kind: 'pay', name: '信用卡', bucket: 'card'),
      RevenueLine(id: 'line', kind: 'pay', name: 'LINE Pay', bucket: 'card', feeRate: 2.31),
      RevenueLine(id: 'uber', kind: 'pay', name: 'Uber Eats', bucket: 'delivery', feeRate: 30),
      RevenueLine(id: 'food', kind: 'sale', name: '餐食', bucket: 'food'),
    ]);
    const day = {'cash': 1000.0, 'card': 5000.0, 'line': 1234.0, 'uber': 1000.0, 'food': 8234.0};

    test('有填的照自己的算到小數兩位（跟資料庫一樣），沒填的不算在裡面', () {
      expect(set.cardOwn(day), (amount: 1234.0, fee: 28.51));
      expect(set.hasOwnCardRate, isTrue);
      expect(const RevenueLineSet([RevenueLine(id: 'c', kind: 'pay', name: '信用卡', bucket: 'card')]).cardOwn(day), (amount: 0.0, fee: 0.0));
    });

    test('整個月的手續費：自己費率的照每天存好的，其他照共用的', () {
      final s = MonthlySummary(month: month, revenue: 100000, guests: 0, drinksRevenue: 0, foodRevenue: 0, card: 60000, cardOwn: 20000, cardFee: 462);
      final b = (MonthBooks()..month = month)..cardFeeRate = 0.02;
      expect(b.cardFee(s), 40000 * 0.02 + 462);
      expect(b.cardFeeHow(s, '2'), contains('自己填費率的 \$20,000 收 \$462，其他 \$40,000 × 2%'));
      final plain = MonthlySummary(month: month, revenue: 100000, guests: 0, drinksRevenue: 0, foodRevenue: 0, card: 60000);
      expect(b.cardFee(plain), 1200);
    });

    test('改費率之前記的日子：列出來，照現在的 % 會差多少', () {
      final before = RevenueEntry(bizDate: today, lines: day, creditCard: 6234, deliveryFee: 300);
      final after = RevenueEntry.withLines(bizDate: today.subtract(const Duration(days: 1)), lines: day, set: set);
      expect((after.cardOwn, after.cardFee, after.deliveryFee), (1234.0, 28.51, 300.0));
      final m = deliveryFeeMismatches([before, after], set, sharedRate: 0.02);
      expect(m, hasLength(1), reason: '照現在的 % 存的那天不列');
      expect((m.single.$2, m.single.$3), (300 + 1234 * 0.02, 328.51));
      // 把自己的費率拿掉：以前照 2.31% 存的那天，現在要照共用的算
      final off = RevenueLineSet([for (final l in set.all) l.id == 'line' ? l.copyWith(feeRate: () => null) : l]);
      final back = deliveryFeeMismatches([after], off, sharedRate: 0.02).single;
      expect(deliveryFeeMismatches([after], off, sharedRate: null), isEmpty, reason: '讀不到那個月共用的費率（店長）：不猜');
      expect((back.$2, back.$3), (328.51, 300 + 1234 * 0.02));
    });

    test('示範版：填了費率之後記的那天照新的，以前的按重算才變', () async {
      final repo = DemoRepository();
      final lines = await repo.revenueLines('yc');
      final pay = lines.pay.firstWhere((l) => l.name == '行動支付');
      final sale = lines.sale.first;
      final d1 = DateTime(today.year + 1, 3, 2), d2 = DateTime(today.year + 1, 3, 3), m = DateTime(today.year + 1, 3);
      Future<void> save(DateTime d) async => repo.saveRevenueEntry('yc',
          RevenueEntry.withLines(bizDate: d, lines: {pay.id: 10000, sale.id: 10000}, set: await repo.revenueLines('yc')));
      await save(d1);
      await repo.saveRevenueLine('yc', id: pay.id, kind: 'pay', name: pay.name, bucket: 'card', feeRate: 3);
      await save(d2);
      var s = await repo.monthlySummary('yc', m);
      expect((s.card, s.cardOwn, s.cardFee), (20000.0, 10000.0, 300.0));
      final now = await repo.revenueLines('yc');
      final wrong = deliveryFeeMismatches(await repo.revenueEntriesBetween('yc', m, d2), now, sharedRate: 0.02);
      expect([for (final x in wrong) x.$1.bizDate], [d1]);
      await repo.revenueFeeRecalc('yc', [d1]);
      s = await repo.monthlySummary('yc', m);
      expect((s.cardOwn, s.cardFee), (20000.0, 600.0));
    });
  });

  group('C-20 廠商每月結到幾號', () {
    test('結帳日之後進的貨算下個月的帳；成本、進貨頁照原本的月份', () async {
      final repo = DemoRepository();
      final from = DateTime(month.year, month.month + 2), next = DateTime(month.year, month.month + 3);
      await repo.saveVendorContact('yc', VendorContact(kind: 'monthly', name: '結帳日測試酒商', closeDay: 25, closeFrom: from, closeSupported: true));
      Future<void> buy(int day, double amount) => repo.savePurchaseWithItems(
          purchase: NewPurchase(
              storeId: 'yc', purchaseDate: DateTime(from.year, from.month, day), categoryCode: 'yc_drink', vendorName: '結帳日測試酒商',
              amount: amount, paidBy: 'vendor', clientRequestId: 'r$day'),
          items: const []);
      await buy(25, 1000);
      await buy(26, 2000);
      Future<List<double>> bill(DateTime m) async => [for (final p in await repo.billPurchases('yc', m)) if (p.supplierName == '結帳日測試酒商') p.amount];
      expect(await bill(from), [1000]);
      expect(await bill(next), [2000]);
      final all = [for (final p in await repo.monthPurchases('yc', from)) if (p.supplierName == '結帳日測試酒商') p];
      expect({for (final p in all) p.amount: p.billMonth}, {1000.0: null, 2000.0: next});
      expect(all.every((p) => p.costMonth == from), isTrue);
    });
    test('月結對帳：那一期從 26 號到 25 號，匯入上個月 26 號的帳單收、25 號的不收（Codex P2）', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'demo');
      final from = DateTime(month.year, month.month - 2), next = DateTime(month.year, month.month - 1);
      await repo.saveVendorContact('yc', VendorContact(kind: 'monthly', name: '跨月酒商', closeDay: 25, closeFrom: DateTime(month.year, month.month - 1), closeSupported: true));
      Future<VendorCheck> open(DateTime m) =>
          VendorCheckService(membership: Membership(storeId: 'yc', storeName: '示範酒吧', role: Role.owner, displayName: '阿本'), month: m, repo: repo).load('跨月酒商');
      Future<void> buy(DateTime d, double amount) => repo.savePurchaseWithItems(
          purchase: NewPurchase(storeId: 'yc', purchaseDate: d, categoryCode: 'yc_drink', vendorName: '跨月酒商', amount: amount, paidBy: 'vendor', clientRequestId: 'k$amount'),
          items: const []);
      await buy(DateTime(next.year, next.month, 28), 700);
      final first = await open(next), second = await open(month);
      expect((first.from, first.to), (null, DateTime(next.year, next.month, 25)), reason: '開始那個月：1 號到 25 號');
      expect((second.from, second.to), (DateTime(next.year, next.month, 26), DateTime(month.year, month.month, 25)));
      expect([for (final r in second.rows) r.cents], [70000]);
      expect((await open(from)).from, isNull, reason: '還沒開始的月份照月份');
      final service = VendorCheckService(membership: Membership(storeId: 'yc', storeName: '示範酒吧', role: Role.owner, displayName: '阿本'), month: month, repo: repo);
      Future<VendorCheck> bill(int day, String fp) => service.save(second, 'import', {
            'filename': '帳單.csv', 'fingerprint': fp * 64,
            'lines': [{'row': 2, 'date': DateTime(next.year, next.month, day).toIso8601String().substring(0, 10), 'number': 'A1', 'cents': 70000}],
          }, requestId: 'bill$day');
      await expectLater(bill(25, 'a'), throwsA(anything));
      expect((await bill(28, 'b')).statement!.lines.single.cents, 70000);
    });
    test('兩支手機都打開同一家：一支改了結帳日，另一支只改備註不會把結帳日蓋回去（Codex P1）', () async {
      final repo = DemoRepository();
      VendorContact edit(VendorContact v, {int? day, String note = ''}) => VendorContact(
          id: v.id, updatedAt: v.updatedAt, kind: v.kind, name: v.name, note: note,
          closeDay: day, closeFrom: day == null ? null : DateTime(month.year, month.month), closeSupported: true);
      final opened = await repo.saveVendorContact('yc', const VendorContact(kind: 'monthly', name: '兩支手機酒商'));
      final now = await repo.saveVendorContact('yc', edit(opened, day: 20));
      await expectLater(repo.saveVendorContact('yc', edit(opened, day: 25, note: '改備註')), throwsA(isA<StaleWrite>()));
      await expectLater(repo.deleteVendorContact(opened), throwsA(isA<StaleWrite>()));
      Future<VendorContact?> read() async => (await repo.vendorContacts('yc')).where((v) => v.id == opened.id).firstOrNull;
      expect(((await read())!.closeDay, (await read())!.note), (20, ''));
      await repo.saveVendorContact('yc', edit((await read())!, day: 20, note: '改備註'));
      expect(((await read())!.closeDay, (await read())!.note), (20, '改備註'));
      expect(now.updatedAt, isNotNull);
      await repo.deleteVendorContact((await read())!);
      await expectLater(repo.saveVendorContact('yc', edit(now, day: 20)), throwsA(isA<StaleWrite>()), reason: '別支手機刪掉了');
    });
  });

  group('C-26 客人先付的訂金', () {
    test('範例店有幾筆看得懂在做什麼；用掉了、改金額、刪掉', () async {
      final repo = DemoRepository();
      final list = (await repo.guestDeposits('yc'))!;
      expect(list.where((d) => d.held), hasLength(2));
      expect(list.where((d) => d.due(today)), hasLength(1));
      final first = list.first;
      await repo.saveGuestDeposit('yc', first.settled('applied', today));
      final after = (await repo.guestDeposits('yc'))!.firstWhere((d) => d.id == first.id);
      expect((after.status, after.settledOn, after.statusText), ('applied', today, '用掉了'));
      await expectLater(repo.saveGuestDeposit('yc', first.settled('refunded', today)), throwsA(isA<StaleWrite>()), reason: '拿舊的存：不蓋掉');
      await repo.deleteGuestDeposit(after);
      expect((await repo.guestDeposits('yc'))!.where((d) => d.id == first.id), isEmpty);
    });
    test('斷線重按：內容一樣就算存好；改過金額再按不會默默留著舊的（Codex P2）', () async {
      final repo = DemoRepository();
      GuestDeposit d(double amount) => GuestDeposit(receivedOn: today, customer: '斷線的客人', amount: amount, method: 'cash');
      Future<List<double>> amounts() async => [for (final x in (await repo.guestDeposits('yc'))!) if (x.customer == '斷線的客人') x.amount];
      await repo.saveGuestDeposit('yc', d(3000), requestId: 'req');
      await repo.saveGuestDeposit('yc', d(3000), requestId: 'req');
      expect(await amounts(), [3000]);
      await expectLater(repo.saveGuestDeposit('yc', d(5000), requestId: 'req'),
          throwsA(isA<StaleWrite>().having((e) => e.message, '講得出存了什麼', contains(r'斷線的客人 $3,000'))));
      expect(await amounts(), [3000]);
      expect(d(3000).same(d(3000.001)), isTrue);
      expect(d(3000).same(GuestDeposit(receivedOn: today, customer: '斷線的客人', amount: 3000, method: 'cash', note: '訂蛋糕')), isFalse);
    });
    test('新記一筆排進去', () async {
      final repo = DemoRepository();
      await repo.saveGuestDeposit('yc', GuestDeposit(receivedOn: today, eventOn: today, customer: '王小姐', amount: 3000, method: 'cash'));
      final x = (await repo.guestDeposits('yc'))!.firstWhere((d) => d.customer == '王小姐');
      expect((x.id.isNotEmpty, x.due(today)), (true, true));
    });
  });
}
