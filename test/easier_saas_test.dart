// 第 5 批「更好懂」（ops 0364）：公版示範版照資料庫的規則走。要用公版的建置參數跑（沒加就整組略過）：
//   flutter test --dart-define=SELF_SIGNUP=true test/easier_saas_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pos.dart';

const _store = 'demo-new';

Future<DemoRepository> _shop(String kind) async {
  SharedPreferences.setMockInitialValues({});
  final repo = DemoRepository();
  await repo.signIn('new@demo', 'demo');
  await repo.signupCreateStore('測試店', '示範', kind: kind);
  return repo;
}

void main() {
  group('公版示範版', () {
    test('收現按錯復原：單回到待收款，今天的現金也退掉（E-31）；收好錢就算完成的店，順便標的完成一起退', () async {
      final repo = await _shop('other');
      await repo.posMenuTemplate(_store, 'western');
      final id = await repo.savePosItem(_store, name: '測試蛋餅', price: 60);
      Future<String> sell(String key) async => (await repo.posCheckout(_store,
              clientKey: key, dine: 'out', lines: [PosDraftLine(itemId: id, name: '測試蛋餅', unitPrice: 60)]))
          .id;
      final set = await repo.revenueLines(_store);
      final cash = set.all.firstWhere((l) => l.name == '現金').id;
      final day = await repo.businessDate(_store);
      Future<double> cashToday() async => (await repo.revenueEntries(_store))
          .where((RevenueEntry r) => r.bizDate == day)
          .fold<double>(0, (a, r) => a + (r.lines?[cash] ?? 0));
      Future<PosOrder> order(String id) async => (await repo.posOrders(_store, day)).firstWhere((o) => o.id == id);

      final a = await sell('a'), before = await cashToday();
      await repo.posPayOrder(a, 'cash', received: 100);
      expect(await cashToday(), before + 60);
      await repo.posUndoPay(a);
      expect(await cashToday(), before);
      expect([(await order(a)).payStatus, (await order(a)).makeStatus], ['unpaid', 'todo']);

      await repo.setPosCounter(_store, {'auto_done': true});
      final b = await sell('b');
      await repo.posPayOrder(b, 'cash');
      expect([(await order(b)).status, (await order(b)).makeStatus], ['closed', 'served']);
      await repo.posUndoPay(b);
      expect([(await order(b)).status, (await order(b)).makeStatus, (await order(b)).payStatus], ['open', 'todo', 'unpaid']);
      expect(await cashToday(), before);
    });

    test('註冊時勾過的條款記在帳號上；資料庫回現在的版本給註冊頁（A-02）', () async {
      final repo = DemoRepository();
      final docs = await repo.termsCurrent();
      expect(docs.map((d) => d.doc), ['terms', 'privacy', 'dpa']);
      await repo.signUp('new@demo.tw', 'password1', terms: [for (final d in docs) d.tag]);
      expect(repo.signupTerms, {for (final d in docs) d.tag});
    });

    test('新手待辦：記過營收幾天，0 元的不算、數到 7 天就好（F-14）', () async {
      final repo = await _shop('bar');
      final set = await repo.revenueLines(_store);
      String line(String n) => set.all.firstWhere((l) => l.name == n).id;
      Future<int> days() async => (await repo.startTodoState(_store))!.revenueDays;
      expect(await days(), 0);
      for (var i = 1; i <= 9; i++) {
        await repo.saveRevenueEntry(_store,
            RevenueEntry.withLines(bizDate: DateTime(2026, 4, i), set: set, lines: i == 1 ? const {} : {line('現金'): 500, line('酒水'): 500}));
        if (i == 3) expect(await days(), 2);
      }
      expect(await days(), 7);
    });
  }, skip: AppConfig.selfSignup ? false : '要用公版的建置參數跑（--dart-define=SELF_SIGNUP=true）');
}
