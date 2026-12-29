// 點現金跟抽屜對得上（ops 0387，老闆 2026-12-30 傳來的實測 B01、B02）：分開付先收的算進抽屜；點完之後再收、再退，差額不跟著變。
// 公版才跑：--dart-define=SELF_SIGNUP=true。算法跟資料庫同一套（tests/387_drawer_count.sql），這裡用示範版自己開的早餐店走一遍。
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/cash_source.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/data/pos_bill.dart';
import 'package:yincheng_ops/data/repository.dart' show RevenueDays;
import 'package:yincheng_ops/data/revenue_stats.dart';
import 'package:yincheng_ops/widgets/pos_format.dart';

const _st = 'demo-new';

Future<DemoRepository> _open() async {
  final r = DemoRepository();
  await r.signIn('new@demo', 'demo');
  await r.signupCreateStore('巷口小吃', '阿闆', kind: 'other');
  for (final (n, p) in [('套餐', 100), ('豬肉堡', 45), ('奶茶', 30), ('紅茶', 20)]) {
    await r.savePosItem(_st, name: n, price: p);
  }
  return r;
}

Future<PosDraftLine> _d(DemoRepository r, String name, [int qty = 1]) async {
  final i = (await r.posMenu(_st)).items.firstWhere((x) => x.name == name);
  return PosDraftLine(itemId: i.id, name: name, unitPrice: i.price, qty: qty);
}

Future<PosOrder> _o(DemoRepository r, String id) async => (await r.posOrders(_st, bizToday())).firstWhere((o) => o.id == id);
Future<RevenueEntry> _rev(DemoRepository r) async => (await r.revenueEntryFor(_st, bizToday()))!;

/// 打烊點現金：照畫面送的那一份（[again]＝按「打烊點現金」存的，金額一樣也算重新點過）
Future<void> _tally(DemoRepository r, double counted, {bool again = true}) async {
  final e = await _rev(r), set = await r.revenueLines(_st);
  await r.saveRevenueEntry(
      _st,
      RevenueEntry.withLines(
          id: e.id, bizDate: e.bizDate, lines: e.lines!, set: set, cashCounted: counted, posOpenCash: e.posOpenCash, recount: again,
          posRefund: e.posRefund, posRefundCash: e.posRefundCash, updatedAt: e.updatedAt));
  await Future<void>.delayed(const Duration(milliseconds: 5)); // 接下來做的都在「點完之後」
}

(double?, double, double, double?) _cash(RevenueEntry e) => (e.cashExpected, e.posOpenCash, e.cashSince, e.cashDiff);

void main() {
  if (!AppConfig.selfSignup) return;

  test('分開付先收 45＋30：抽屜應該有 175，照實點就對得上；收滿之後上次點的還是對得上', () async {
    final r = await _open();
    await r.posCheckout(_st, clientKey: 'a', dine: 'out', lines: [await _d(r, '套餐')], pay: 'cash');
    final b = await r.posCheckout(_st, clientKey: 'b', dine: 'out', lines: [await _d(r, '豬肉堡', 2), await _d(r, '紅茶', 2), await _d(r, '奶茶')]);
    var bill = PosBill([await _o(r, b.id)]);
    expect(bill.due, 160);
    await r.posCollect('k1', 'cash', bill.spread(45));
    await r.posCollect('k2', 'cash', PosBill([await _o(r, b.id)]).spread(30));
    expect(_cash(await _rev(r)), (175, 75, 0, null));

    final s = await r.posDaySummary(_st, bizToday());
    expect((s.paid, s.unpaid), (100, 85), reason: '收滿了才算營收；還沒收的扣掉先收的');
    expect(s.partPaid, {'cash': 75});
    // 總覽的卡片跟點單「待收款」同一個數字（原本寫整張 160）
    expect(posUnpaidText([await _o(r, b.id)], money: true), r'1 張還沒收錢（$85，分開付已經先收 $75）');
    expect(posUnpaidText([await _o(r, b.id)], money: false), '1 張還沒收錢');

    await _tally(r, 175);
    expect(_cash(await _rev(r)), (175, 75, 0, 0));
    expect(cashDueText(await _rev(r)), r'應有現金 $175＝現金 $100 ＋ 分開付先收的 $75');
    expect((await r.monthlySummary(_st, bizMonth())).cashDiff, 0, reason: '損益不會多出 75');

    bill = PosBill([await _o(r, b.id)]);
    await r.posCollect('k3', 'cash', bill.rest);
    final e = await _rev(r);
    expect(_cash(e), (175, 0, 85, 0));
    expect(e.received, 260);
    expect(cashSinceText(e), r'點完之後又收了 $85 現金，要準的話再點一次。');
    expect(cashDueText(e), r'應有現金 $175＝現金 $260 − 點完之後才收的 $85');
    await _tally(r, 260);
    expect(_cash(await _rev(r)), (260, 0, 0, 0));
    expect(cashSinceText(await _rev(r)), isNull);
  });

  test('交班點錢也把先收的算進去；退回那一份就沒有', () async {
    final r = await _open();
    final b = await r.posCheckout(_st, clientKey: 'b', dine: 'out', lines: [await _d(r, '套餐')]);
    await r.posCollect('k1', 'cash', PosBill([await _o(r, b.id)]).spread(40));
    final fl = (await r.posMenu(_st)).settings.cashFloat ?? 0;
    expect((await r.posCashCountAdd(_st, requestId: 'c1', counted: fl + 40.0)).shiftDiff, 0);
    await r.posCollect('k2', 'mobile', PosBill([await _o(r, b.id)]).spread(25));
    expect(_cash(await _rev(r)), (40, 40, 0, null), reason: '行動支付不在抽屜裡');
    expect((await r.posDaySummary(_st, bizToday())).partPaid, {'cash': 40, 'mobile': 25});
    await r.posCollectUndo('k1', [b.id]);
    expect(_cash(await _rev(r)), (0, 0, 0, null));
  });

  test('點完現金再退款：不會變成溢收、損益不會多；用剩下的重新點對得上', () async {
    final r = await _open();
    await r.posCheckout(_st, clientKey: 'a', dine: 'out', lines: [await _d(r, '套餐')], pay: 'cash');
    final b = await r.posCheckout(_st, clientKey: 'b', dine: 'out', lines: [await _d(r, '豬肉堡'), await _d(r, '奶茶')], pay: 'cash');
    await _tally(r, 175);
    final line = (await _o(r, b.id)).lines.firstWhere((l) => l.name == '豬肉堡').id;
    await r.posRefundOrder(b.id, items: [(id: line, qty: 1)], reason: '做錯了', seenRefunded: 0, requestId: 'r1');
    var e = await _rev(r);
    expect(_cash(e), (175, 0, -45, 0));
    expect(e.netReceived, 130);
    expect(cashSinceText(e), r'點完之後又退了 $45 現金，要準的話再點一次。');
    expect(cashDueText(e), r'應有現金 $175＝現金 $130 ＋ 點完之後退掉的 $45');
    expect((await r.monthlySummary(_st, bizMonth())).cashDiff, 0);
    await _tally(r, 130);
    expect(_cash(await _rev(r)), (130, 0, 0, 0));

    // 再退 30，重新點還是打 130：抽屜真的多 30
    await r.posRefundOrder(b.id, items: [(id: (await _o(r, b.id)).lines.firstWhere((l) => l.name == '奶茶').id, qty: 1)], reason: '賣完了', seenRefunded: 45, requestId: 'r2');
    expect(_cash(await _rev(r)), (130, 0, -30, 0));
    await _tally(r, 130, again: false);
    expect(_cash(await _rev(r)), (130, 0, -30, 0), reason: '改別的欄位存檔不算重新點');
    await _tally(r, 130);
    expect(_cash(await _rev(r)), (100, 0, 0, 30));
  });

  test('點的時候短 20：之後再賣，短的還是 20；查出來是記錯付款方式，改對了就對得上', () async {
    final r = await _open();
    await r.posCheckout(_st, clientKey: 'a', dine: 'out', lines: [await _d(r, '套餐')], pay: 'cash');
    final b = await r.posCheckout(_st, clientKey: 'b', dine: 'out', lines: [await _d(r, '紅茶')], pay: 'cash');
    await _tally(r, 100);
    expect(_cash(await _rev(r)), (120, 0, 0, -20));
    await r.posCheckout(_st, clientKey: 'c', dine: 'out', lines: [await _d(r, '套餐', 2)], pay: 'cash');
    expect(_cash(await _rev(r)), (120, 0, 200, -20));
    await r.posChangePay(b.id, 'mobile', expect: 'cash');
    expect(_cash(await _rev(r)), (100, 0, 200, 0));
  });

  test('分開付收滿之後才改付款方式：先收的那一份照原本收的時間，不會當成點完之後才收的（Codex P2）', () async {
    final r = await _open();
    final a = await r.posCheckout(_st, clientKey: 'a', dine: 'out', lines: [await _d(r, '套餐')]);
    await r.posCollect('k1', 'cash', PosBill([await _o(r, a.id)]).spread(45));
    await _tally(r, 45);
    await r.posCollect('k2', 'mobile', PosBill([await _o(r, a.id)]).rest);
    expect(_cash(await _rev(r)), (45, 0, 0, 0));
    Future<void> fix(String method, [List<PosPart> pays = const []]) async {
      final o = await _o(r, a.id);
      await r.posChangePay(a.id, method, pays: pays, expect: o.payMethod, expectPays: o.pays);
    }

    await fix('split', [(method: 'cash', amount: 45), (method: 'card', amount: 55)]);
    expect(_cash(await _rev(r)), (45, 0, 0, 0), reason: '現金沒動');
    await fix('card');
    expect(_cash(await _rev(r)), (0, 0, 0, 45), reason: '這是更正，差額跟著變');
    await fix('split', [(method: 'cash', amount: 45), (method: 'card', amount: 55)]);
    expect(_cash(await _rev(r)), (45, 0, 0, 0), reason: '改了幾次還是認得那 45 是點之前收的');
    await fix('cash');
    expect(_cash(await _rev(r)), (45, 0, 55, 0), reason: '後來那 55 是點完之後收的');
  });

  test('從收銀機拿現金付貨款：每天那一列、日結明細、總覽合計同一個短溢（第三份報告 數字 1：短收 78／溢收 3,439）', () async {
    final r = DemoRepository();
    await r.signIn('owner@demo.tw', 'demo');
    final day = bizToday(), m = bizMonth(), end = DateTime(m.year, m.month + 1, 0);
    double all(List<RevenueEntry> l) => l.fold<double>(0, (t, e) => t + (e.cashDiff ?? 0));
    final before = (await r.monthlySummary('yc', m)).cashDiff;
    expect(all(await r.revenueDays('yc', m, end)), before);

    final set = await r.revenueLines('yc'), cash = set.drawerLine!, card = set.pay.firstWhere((l) => l.bucket == 'card');
    final old = await r.revenueEntryFor('yc', day);
    await r.saveRevenueEntry('yc',
        RevenueEntry.withLines(id: old?.id, bizDate: day, lines: {cash.id: 4578, card.id: 7779}, set: set, cashCounted: 4500, recount: true, updatedAt: old?.updatedAt));
    final cat = (await r.costCategories()).firstWhere((c) => c.selectable && c.belongsTo('yc', '示範酒吧')).code;
    await r.savePurchaseWithItems(
        purchase: NewPurchase(storeId: 'yc', purchaseDate: day, categoryCode: cat, vendorName: '菜市場', amount: 3517, paidBy: 'petty_cash', clientRequestId: 'n1'),
        items: const [], cash: const CashSource(CashFrom.drawer));
    final e = (await r.revenueDays('yc', m, end)).firstWhere((x) => x.bizDate == day);
    expect((e.cashDue, e.cashDiff), (1061, 3439));
    expect(cashDueText(e), r'應有現金 $1,061＝現金 $4,578 − 現金進貨 $3,517（1 筆）');
    expect(all(await r.revenueDays('yc', m, end)), (await r.monthlySummary('yc', m)).cashDiff);
  });
}
