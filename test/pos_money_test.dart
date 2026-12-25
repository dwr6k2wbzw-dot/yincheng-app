// 點單第 6 批（ops 0368；老闆 2026-12-24 選「點單（公版）」）：分開付款、只退其中幾樣、交班點錢、先放著、菜單沒有的、看以前的銷售、匯出。
// 算法跟資料庫同一套（tests/368_pos_pay_refund_shift.sql），這裡用示範資料走一遍。
import 'package:yincheng_ops/zg_now.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart' show bizToday;
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/data/pos_kitchen.dart';
import 'package:yincheng_ops/data/pos_park.dart';
import 'package:yincheng_ops/data/repository.dart' show StaleWrite;
import 'package:yincheng_ops/services/export_xlsx.dart';

const _st = 'pos-money-st';

Future<DemoRepository> _open() async {
  final r = DemoRepository();
  await r.signIn('owner@demo', 'demo');
  await r.posMenu(_st);
  return r;
}

PosDraftLine _d(String item, String name, int price, [int qty = 1]) => PosDraftLine(itemId: item, name: name, unitPrice: price, qty: qty);
PosOrderLine _l(String id, int price, int qty, {int discount = 0, int back = 0, int backAmount = 0, bool done = false, String? item}) => PosOrderLine(
    id: id, itemId: item ?? id, name: id, unitPrice: price, qty: qty, lineTotal: price * qty, discount: discount, refundQty: back, refundAmount: backAmount, done: done);
PosOrder _o(List<PosOrderLine> lines, {String? method = 'cash', List<PosPart> pays = const [], int refunded = 0, int refundedDay = 0, DateTime? refundDay, String pay = 'paid', String status = 'open', DateTime? day}) =>
    PosOrder(
        id: 'o1', bizDate: day ?? DateTime(2026, 12, 24), paidBizDate: day ?? DateTime(2026, 12, 24), number: 1, status: status, payStatus: pay, payMethod: method, pays: pays,
        total: lines.fold(0, (s, l) => s + l.net), lines: lines, refunded: refunded, refundedDay: refundedDay, refundBizDate: refundDay, createdAt: DateTime(2026, 12, 24, 12));

Future<PosOrder> _find(DemoRepository r, String id) async => (await r.posOrders(_st, bizToday())).firstWhere((o) => o.id == id);
Matcher _says(String t) => predicate((e) => '$e'.contains(t), t);

void main() {
  group('分開付（E-22）', () {
    test('平分除不盡：零頭從前面一人多一元，加起來剛好', () {
      expect(posEvenSplit(165, 2), [83, 82]);
      expect(posEvenSplit(100, 3), [34, 33, 33]);
      for (final (t, n) in [(1, 1), (7, 4), (999, 6)]) {
        expect(posEvenSplit(t, n).fold<int>(0, (s, x) => s + x), t);
      }
    });

    test('每一筆都是同一種＝一般收款；要找的錢只看現金那幾筆', () {
      const cash2 = [(method: 'cash', amount: 100), (method: 'cash', amount: 65)];
      expect(posPartsTidy(cash2), (method: 'cash', parts: const <PosPart>[]));
      const mix = [(method: 'cash', amount: 100), (method: 'mobile', amount: 40), (method: 'cash', amount: 25)];
      expect(posPartsTidy(mix).method, 'split');
      expect(posCashDue('split', 165, mix), 125);
      expect(posCashDue('cash', 165, const []), 165);
      expect(posCashDue('mobile', 165, const []), 0);
      expect(posPartsText(mix), '現金 \$125、行動支付 \$40', reason: '同一種合起來寫');
    });

    test('結帳分開付：訂單記得每一筆，現金、行動支付各自算', () async {
      final r = await _open();
      final before = await r.posDaySummary(_st, bizToday());
      const parts = [(method: 'cash', amount: 100), (method: 'mobile', amount: 20)];
      final c = await r.posCheckout(_st, clientKey: 'k1', dine: 'out', lines: [_d('pi-ham', '火腿蛋餅', 40, 3)], pay: 'split', pays: parts, received: 500, expectedTotal: 120);
      expect((c.total, c.paid), (120, true));
      final o = await _find(r, c.id);
      expect((o.payMethod, o.payText), ('split', '已收 現金 100＋行動支付 20'));
      expect(o.pays, parts);
      final after = await r.posDaySummary(_st, bizToday());
      expect((after.byMethod['cash'] ?? 0) - (before.byMethod['cash'] ?? 0), 100);
      expect((after.byMethod['mobile'] ?? 0) - (before.byMethod['mobile'] ?? 0), 20);
    });

    test('加起來不等於應收、只有一筆、有一筆 0 元：不收', () async {
      final r = await _open();
      Future<void> pay(List<PosPart> p) => r.posCheckout(_st, clientKey: 'k${p.length}${posPartsSum(p)}', dine: 'out', lines: [_d('pi-ham', '火腿蛋餅', 40, 3)], pay: 'split', pays: p);
      await expectLater(pay(const [(method: 'cash', amount: 100), (method: 'mobile', amount: 21)]), throwsA(anything));
      await expectLater(pay(const [(method: 'cash', amount: 120)]), throwsA(anything));
      await expectLater(pay(const [(method: 'cash', amount: 120), (method: 'mobile', amount: 0)]), throwsA(anything));
    });

    test('改付款方式：一種改成分開付、再改回來；分錯了可以重分', () async {
      final r = await _open();
      final c = await r.posCheckout(_st, clientKey: 'k2', dine: 'out', lines: [_d('pi-ham', '火腿蛋餅', 40, 3)], pay: 'cash');
      final s = (await r.posMenu(_st)).settings;
      expect(posPayFixChoices(await _find(r, c.id), s, manager: true, now: zgNow()), ['mobile', 'split']);
      const parts = [(method: 'cash', amount: 60), (method: 'mobile', amount: 60)];
      await r.posChangePay(c.id, 'split', expect: 'cash', pays: parts);
      expect((await _find(r, c.id)).pays, parts);
      expect(posPayFixChoices(await _find(r, c.id), s, manager: true, now: zgNow()), ['cash', 'mobile', 'split']);
      await expectLater(r.posChangePay(c.id, 'cash', expect: 'split', expectPays: const [(method: 'cash', amount: 1), (method: 'mobile', amount: 119)]), throwsA(anything),
          reason: '別台剛重分過：不蓋掉');
      await r.posChangePay(c.id, 'mobile', expect: 'split', expectPays: parts);
      expect((await _find(r, c.id)).pays, isEmpty);
    });

    test('送出沒回應：重開 App 還記得怎麼分的', () {
      final saved = {'sent': true, 'pay': 'split', 'received': 200, 'pays': posPartsJson(const [(method: 'cash', amount: 100), (method: 'mobile', amount: 65)])};
      expect(pendingPosPayment(saved), (method: 'split', given: 200));
      expect(posPartsSum(posPartsFrom(saved['pays'])), 165);
      expect(pendingPosPayment({...saved, 'pays': null})?.method, 'later', reason: '讀不出來就不猜');
    });
  });

  group('只退其中幾樣（E-23）', () {
    test('一樣好幾份、有折扣：一份一份退，加起來剛好是收的', () {
      var l = _l('a', 40, 3, discount: 20); // 收 100
      var sum = 0;
      final each = <int>[];
      for (var i = 0; i < 3; i++) {
        final back = posRefundOf(l, 1);
        each.add(back);
        sum += back;
        l = l.withRefund(1, back);
      }
      expect(each, [33, 33, 34]);
      expect((sum, l.leftQty), (100, 0));
      expect(posRefundOf(_l('a', 40, 3, discount: 20), 3), 100);
    });

    test('錢從哪裡退：現金收的只有一種；行動支付可以改拿現金；分開付只退幾樣要選從哪一種退', () {
      List<String?> from(PosOrder o, bool whole) => [for (final w in posRefundWays(o, whole: whole)) w.from];
      expect(from(_o([_l('a', 30, 1)]), true), [null]);
      expect(from(_o([_l('a', 30, 1)], method: 'mobile'), false), [null, 'cash']);
      final split = _o([_l('a', 100, 1), _l('b', 65, 1)], method: 'split', pays: const [(method: 'mobile', amount: 100), (method: 'cash', amount: 65)]);
      expect(from(split, true), [null, 'cash']);
      expect(from(split, false), ['cash', 'mobile'], reason: '不能猜：每一種都列出來，現金在前面');
    });

    test('退一樣：其他照算，今日金額、看單、銷售分析都扣掉；第二次按同一張不會多退', () async {
      final r = await _open();
      final c = await r.posCheckout(_st, clientKey: 'k3', dine: 'out', lines: [_d('pi-ham', '火腿蛋餅', 40, 2), _d('pi-toast', '火腿蛋吐司', 35)], pay: 'cash');
      final o = await _find(r, c.id), today = bizToday();
      final all = await r.posOrders(_st, today), paid = todayPaidTotal(all, today);
      final ham = o.lines.firstWhere((l) => l.name == '火腿蛋餅');
      final x = await r.posRefundOrder(o.id, items: [(id: ham.id, qty: 1)], reason: '做錯了', seenRefunded: 0, requestId: 'r1');
      expect((x.amount, x.already), (40, false));
      expect(x.pays, const [(method: 'cash', amount: 40)]);
      expect((await r.posRefundOrder(o.id, items: [(id: ham.id, qty: 1)], reason: '做錯了', seenRefunded: 0, requestId: 'r1')).amount, 40);
      final n = await _find(r, c.id);
      expect((n.refunded, n.kept, n.partRefunded, n.payStatus), (40, 75, true, 'paid'), reason: '同一次重送不會多退');
      await expectLater(r.posRefundOrder(o.id, items: [(id: ham.id, qty: 1)], reason: '做錯了', seenRefunded: 0, requestId: 'r2'), throwsA(_says('剛剛有人退過')),
          reason: '別台剛退過：畫面是舊的，不再退');
      expect(todayPaidTotal(await r.posOrders(_st, today), today), paid - 40);
      expect(posPayFixChoices(n, (await r.posMenu(_st)).settings, manager: true, now: zgNow()), isEmpty, reason: '退過的不能再改付款方式');
      final sale = posSalesReportFrom([n], n.bizDate, n.bizDate);
      expect((sale.amount, sale.qty, sale.items.firstWhere((i) => i.name == '火腿蛋餅').qty), (75, 2, 1));
      // 剩下的全部退完＝整張退款
      final rest = await r.posRefundOrder(o.id, reason: '客人不要了', seenRefunded: 40, requestId: 'r3');
      final done = await _find(r, c.id);
      expect((rest.amount, done.payStatus, done.status, done.kept), (75, 'refunded', 'cancelled', 0));
      expect((await r.posRefundOrder(o.id, reason: '客人不要了', seenRefunded: 40, requestId: 'r4')).already, isTrue);
    });

    test('昨天收的、今天退一樣：今天扣退的那幾樣，昨天的不動', () {
      final today = DateTime(2026, 12, 25);
      final o = _o([_l('a', 100, 1, back: 1, backAmount: 100), _l('b', 65, 1)], refunded: 100, refundedDay: 100, refundDay: today);
      expect(todayPaidTotal([o], today), -100);
      expect(todayPaidTotal([o], DateTime(2026, 12, 24)), 165);
    });

    test('退掉的不用做：合計、這台還有沒有事、杯貼都不算', () {
      final o = _o([_l('a', 30, 2, back: 1, backAmount: 30), _l('b', 20, 1, back: 1, backAmount: 20)], refunded: 50);
      const menu = PosMenu(categories: [], items: [], groups: []);
      final t = posTodoTotals([o], menu, now: DateTime(2026, 12, 24, 12, 5));
      expect([for (final i in t.items) (i.name, i.qty)], [('a', 1)]);
    });
  });

  group('交班點錢（E-25）', () {
    test('差不到一元當作剛好', () {
      expect(PosCashCount.diffText(0.4), '剛好');
      expect(PosCashCount.diffText(-20), '少 \$20');
      expect(PosCashCount.diffText(5), '多 \$5');
    });
  });

  test('誰打折、誰退款、誰取消（E-26）', () async {
    final r = await _open();
    final c = await r.posCheckout(_st, clientKey: 'k6', dine: 'out', lines: [_d('pi-ham', '火腿蛋餅', 40, 2)], pay: 'cash', discount: const PosDiscount.off(10));
    final o = await _find(r, c.id);
    await r.posRefundOrder(o.id, items: [(id: o.lines.first.id, qty: 1)], reason: '做錯了', seenRefunded: 0, requestId: 'e1');
    final d = await r.posDayEvents(_st, bizToday());
    expect(d.discounts.any((e) => e.orderId == c.id && e.amount == 10), isTrue);
    final back = d.refunds.firstWhere((e) => e.orderId == c.id);
    expect((back.itemText, back.amount, back.reason, back.whole), ('火腿蛋餅', 35, '做錯了', false));
    expect(back.who, isNotEmpty);
  });

  test('改時間、稱呼、桌號（E-13）：收過錢的也能改；別台改過就不蓋掉', () async {
    final r = await _open();
    final c = await r.posCheckout(_st, clientKey: 'k7', dine: 'out', lines: [_d('pi-ham', '火腿蛋餅', 40)], pay: 'cash');
    final o = await _find(r, c.id), at = posPickupAfter(zgNow(), 30);
    await r.posOrderInfo(o, dine: 'out', pickupAt: at, guestName: '王先生', phoneTail: '1234');
    final n = await _find(r, c.id);
    expect((n.number, n.guestName, n.phoneTail, n.pickupAt), (o.number, '王先生', '1234', at));
    await expectLater(r.posOrderInfo(o, dine: 'in', guestName: '李小姐'), throwsA(isA<StaleWrite>()));
  });

  group('菜單沒有的（E-29）', () {
    test('直接打名稱和多少錢：算進合計，改單、存在手機裡都還在', () async {
      final r = await _open();
      const fee = PosDraftLine.custom(name: '外送費', unitPrice: 30, qty: 2);
      final c = await r.posCheckout(_st, clientKey: 'k8', dine: 'out', lines: [_d('pi-ham', '火腿蛋餅', 40), fee], pay: 'cash');
      expect(c.total, 100);
      final l = (await _find(r, c.id)).lines.last;
      expect((l.custom, l.name, l.lineTotal), (true, '外送費', 60));
      expect(draftFromLine(l)!.isCustom, isTrue);
      expect(PosDraftLine.fromSaved(fee.toSaved())!.isCustom, isTrue);
      expect(repriceDraft([fee], await r.posMenu(_st)).single.total, 60, reason: '菜單改過價也不會不見');
      await expectLater(r.posCheckout(_st, clientKey: 'k9', dine: 'out', lines: const [PosDraftLine.custom(name: ' ', unitPrice: 30)], pay: 'cash'), throwsA(_says('請填名稱')));
    });

    test('名稱、價錢都一樣才合成一行', () {
      const a = PosDraftLine.custom(name: '外送費', unitPrice: 30), b = PosDraftLine.custom(name: '外送費', unitPrice: 40);
      expect(addDraftLine([a], a).single.qty, 2);
      expect(addDraftLine([a], b).length, 2);
    });
  });

  group('先放著（E-10）', () {
    Map<String, dynamic> cart(List<PosDraftLine> l, {String guest = '', PosDiscount? off}) =>
        {'key': 'x', 'lines': [for (final x in l) x.toSaved()], 'guest': guest, 'discount': off?.toJson()};

    test('存起來再拿回來一模一樣；壞掉的那份跳過，不會整個不見', () {
      final a = PosParked(id: 'p1', at: DateTime(2026, 12, 24, 9, 30), cart: cart([_d('i', '蛋餅', 30, 2), _d('j', '奶茶', 25)], off: const PosDiscount.off(5)));
      final b = PosParked(id: 'p2', at: DateTime(2026, 12, 24, 9, 40), cart: cart([_d('i', '蛋餅', 30)], guest: '王先生'));
      final back = posParkedFrom(posParkedJson([a, b]));
      expect([for (final p in back) (p.id, p.title, p.total)], [('p1', '蛋餅等 3 份', 80), ('p2', '王先生', 30)]);
      expect(back.first.at, a.at);
      expect(posParkedFrom('[{"id":"x","cart":{"lines":[]}},{"壞掉":1},${posParkedJson([b]).substring(1)}').map((p) => p.id), ['p2']);
      expect(posParkedFrom('不是 json'), isEmpty);
      expect(posParkedFrom(null), isEmpty);
    });
  });

  test('看以前的銷售（E-27）：往前一天、一週、一個月；不會超過今天', () {
    final t = DateTime(2026, 12, 24);
    expect(posSalesRange(PosSalesRange.month, t, anchor: DateTime(2026, 11, 8)), (DateTime(2026, 11, 1), DateTime(2026, 11, 30)));
    expect(posSalesRange(PosSalesRange.month, t, anchor: DateTime(2026, 12, 3)), (DateTime(2026, 12, 1), t));
    expect(posSalesRange(PosSalesRange.week, t, anchor: DateTime(2027, 1, 5)), (DateTime(2026, 12, 18), t));
    expect(posSalesRange(PosSalesRange.today, t, anchor: posSalesStep(PosSalesRange.today, t, -1)).$1, DateTime(2026, 12, 23));
    expect(posSalesRange(PosSalesRange.week, t, anchor: posSalesStep(PosSalesRange.week, t, -1)), (DateTime(2026, 12, 11), DateTime(2026, 12, 17)));
    final jan = posSalesRange(PosSalesRange.month, t, anchor: posSalesStep(PosSalesRange.month, DateTime(2026, 1, 31), -1));
    expect(jan, (DateTime(2025, 12, 1), DateTime(2025, 12, 31)), reason: '31 號往前一個月不會跳掉');
  });

  test('匯出點單：每張單、每一樣、哪樣賣多少，跟訂單對得上', () {
    final day = DateTime(2026, 12, 24);
    final orders = [
      _o([_l('蛋餅', 30, 2, back: 1, backAmount: 30), _l('奶茶', 25, 1)], refunded: 30, refundedDay: 30, refundDay: day),
      _o([_l('蛋餅', 30, 1)], method: 'split', pays: const [(method: 'cash', amount: 10), (method: 'mobile', amount: 20)]),
      _o([_l('奶茶', 25, 1)], pay: 'unpaid', method: null),
      _o([_l('蛋餅', 30, 1)], pay: 'refunded', status: 'cancelled', refundDay: day),
    ];
    final x = Excel.decodeBytes(buildPosXlsx(orders, day, day, category: (id) => id == '蛋餅' ? '餐點' : '飲料'));
    expect(x.tables.keys, ['每張單', '每一樣', '哪樣賣多少']);
    String cell(String sheet, int c, int r) => switch (x[sheet].cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r)).value) {
          null => '',
          TextCellValue(:final value) => value.text ?? '',
          IntCellValue(:final value) => '$value',
          final v => '$v',
        };
    final head = [for (var c = 0; c < 20; c++) cell('每張單', c, 0)];
    String at(String col, int r) => cell('每張單', head.indexOf(col), r);
    expect([at('應收', 1), at('退款', 1), at('實收', 1), at('狀態', 1)], ['85', '30', '55', '退了幾樣']);
    expect(at('付款方式', 2), '現金 \$10、行動支付 \$20');
    expect([at('實收', 3), at('狀態', 3), at('付款方式', 3)], ['', '還沒收', '']);
    expect([at('退款', 4), at('實收', 4), at('狀態', 4)], ['30', '', '整張退款']);
    expect(x['每一樣'].maxRows, 6, reason: '標題一列，四張單一共五樣');
    // 只算收到錢的：蛋餅 1＋1、奶茶 1；金額 85 − 30 ＋ 30
    expect([for (var r = 1; r <= 3; r++) (cell('哪樣賣多少', 1, r), cell('哪樣賣多少', 4, r), cell('哪樣賣多少', 5, r))], [('蛋餅', '2', '60'), ('奶茶', '1', '25'), ('收到錢的 2 張', '', '85')]);
  });
}
