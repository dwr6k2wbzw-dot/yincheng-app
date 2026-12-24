// 第 2 批「錢的數字」（ops 0361）：公版示範版照資料庫的規則走。要用公版的建置參數跑（沒加就整組略過）：
//   flutter test --dart-define=SELF_SIGNUP=true test/money_0361_saas_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/revenue_import.dart';
import 'package:yincheng_ops/services/reservation_xlsx.dart';
import 'package:yincheng_ops/services/revenue_xlsx.dart';

const _store = 'demo-new';

/// 剛開好的店（[kind]：bar 酒吧、drink 飲料店）
Future<DemoRepository> _shop(String kind) async {
  SharedPreferences.setMockInitialValues({});
  final repo = DemoRepository();
  await repo.signIn('new@demo', 'demo');
  await repo.signupCreateStore('測試店', '示範', kind: kind);
  return repo;
}

String _id(RevenueLineSet s, String name) => s.all.firstWhere((l) => l.name == name).id;

void main() {
  group('公版示範版', () {
    test('從收銀機拿的貨款：勾了才從應有現金扣，損益的現金短收跟著不見；月結的不能勾', () async {
      final repo = await _shop('bar');
      final set = await repo.revenueLines(_store);
      final day = DateTime(2026, 4, 3);
      await repo.saveRevenueEntry(
          _store,
          RevenueEntry.withLines(
              bizDate: day, set: set, lines: {_id(set, '現金'): 5600, _id(set, '酒水'): 5600}, cashCounted: 4100));
      Future<double> short() async => (await repo.monthlySummary(_store, day)).cashDiff;
      expect(await short(), -1500);
      final cat = (await repo.costCategories()).firstWhere((c) => c.storeId == _store && c.selectable).code;
      Future<String> buy(String paidBy, {String? id, CashFrom? cash, String key = 'a'}) => repo.savePurchaseWithItems(
          purchaseId: id,
          purchase: NewPurchase(
              storeId: _store, purchaseDate: day, categoryCode: cat, vendorName: '測試菜行', amount: 1500, paidBy: paidBy,
              clientRequestId: 'drawer-$paidBy-$key', noReceipt: true),
          cash: cash == null ? null : CashSource(cash));
      Future<CashFrom> from(String id) async => (await repo.purchaseCashSource(id))!.from;
      final cash = await buy('petty_cash');
      expect(await from(cash), CashFrom.other);
      expect(await repo.drawerCashDays(_store, day, day), isEmpty);
      // 勾跟進貨一起存（Codex P1）
      expect(await buy('petty_cash', id: cash, cash: CashFrom.drawer), cash);
      expect(await from(cash), CashFrom.drawer);
      final days = await repo.drawerCashDays(_store, day, DateTime(2026, 4, 30));
      expect([for (final e in days.entries) (e.key, e.value.amount, e.value.count)], [(day, 1500.0, 1)]);
      expect(await short(), 0);
      await buy('petty_cash', id: cash); // 沒帶＝不動
      expect(await short(), 0);
      await buy('vendor', id: cash, cash: CashFrom.other); // 改成月結
      expect(await from(cash), CashFrom.other);
      expect(await short(), -1500);
      // 勾存不成，進貨也不會留下來
      final before = (await repo.monthPurchases(_store, day)).length;
      await expectLater(buy('vendor', cash: CashFrom.drawer, key: 'b'), throwsA(anything));
      expect((await repo.monthPurchases(_store, day)).length, before);
    });

    test('點單打開刷卡：收款方式自動多一格「刷卡」，排在行動支付後面；再開一次不會又多一格', () async {
      final repo = await _shop('drink');
      Future<List<String>> pay() async => [for (final l in (await repo.revenueLines(_store)).pay) if (l.active) l.name];
      expect(await pay(), isNot(contains('刷卡')));
      await repo.setPosCounter(_store, {'pay_methods': ['cash', 'mobile', 'card']});
      final after = await pay();
      expect(after.where((n) => n == '刷卡').length, 1);
      expect(after.indexOf('刷卡'), after.indexOf('行動支付') + 1);
      await repo.setPosCounter(_store, {'pay_methods': ['cash', 'mobile']});
      await repo.setPosCounter(_store, {'pay_methods': ['cash', 'mobile', 'card']});
      expect(await pay(), after);
    });

    test('自己匯出的檔案再匯入：分類、退款、備註、只有退款的那天都一樣', () async {
      final repo = await _shop('bar');
      final set = await repo.revenueLines(_store);
      String id(String n) => _id(set, n);
      RevenueEntry day(int d, Map<String, double> lines, {int guests = 0, double refund = 0, String? note}) =>
          RevenueEntry.withLines(id: 'x$d', bizDate: DateTime(2026, 3, d), set: set, lines: lines, guests: guests, refund: refund, note: note);
      final rows = [
        day(1, {id('現金'): 5000, id('信用卡'): 8000, id('酒水'): 9000, id('餐食'): 4000}, guests: 10, note: '包場'),
        day(2, {id('現金'): 3500, id('酒水'): 3500}, guests: 4, refund: 900),
        day(3, const {}, refund: 500, note: '只有退款'),
      ];
      final cells = readXlsxCells(buildRevenueXlsx(rows, multi: false, lines: set),
          accept: (c) => readRevenueTable(c, lines: set).problem == null);
      final t = readRevenueTable(cells.cells, lines: set);
      expect(t.problem, isNull);
      expect(t.info.categories, isTrue);
      final preview = await repo.previewRevenueImport(_store, t.rows);
      expect([preview.ready, preview.errors.length, preview.skipped.length], [3, 0, 0]);
      final done = await repo.importRevenue(_store, t.rows, 'a.xlsx', 'req-1');
      expect(done.inserted, 3);
      for (final want in rows) {
        final got = (await repo.revenueEntryFor(_store, want.bizDate))!;
        expect({for (final e in got.lines!.entries) if (e.value != 0) e.key: e.value}, want.lines, reason: '${want.bizDate}');
        expect([got.guests, got.refund, got.note], [want.guests, want.refund, want.note]);
      }
      final m = await repo.monthlySummary(_store, DateTime(2026, 3));
      expect([m.revenue, m.refund], [15100, 1400]);
    });
  }, skip: AppConfig.selfSignup ? false : '要加 --dart-define=SELF_SIGNUP=true');
}
