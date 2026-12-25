// 三份試用報告統整後的第一批（2026-12-04）：示範版跟正式版對齊
// - 範例咖啡館的「正職」不能管員工資料、薪資（照這家店的身分，不看 Email）
// - 範例店的數字對得上：達成率＝營收÷目標、進貨成本率卡的金額＝損益扣的進貨
// - 訂位改日期、時間、人數會存；手動打的廠商名稱會留；薪資頁營業額照這家店的營收
// - 庫存類別、單位照店型（咖啡廳不出現「酒水」）
// 公版那一份（範例咖啡館有自己的進貨、品項）：加 --dart-define=SELF_SIGNUP=true 再跑一次。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/store_features.dart';
import 'package:yincheng_ops/data/stock_math.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<DemoRepository> owner() async {
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'x');
    return repo;
  }

  test('範例咖啡館的身分是正職：不能管員工資料、薪資，名冊只看得到自己', () async {
    final repo = await owner();
    final ms = await repo.myMemberships();
    expect(ms.singleWhere((m) => m.storeId == 'xc').role, Role.staff);
    expect((await repo.attendanceMe('xc'))!.canManage, isFalse);
    expect(await repo.payrollAccess('xc'), isFalse);
    expect((await repo.staffDirectory('xc')).map((e) => e.personId), ['f0']);
    // 範例酒吧是老闆：照舊
    expect((await repo.attendanceMe('yc'))!.canManage, isTrue);
    expect(await repo.payrollAccess('yc'), isTrue);
    expect((await repo.staffDirectory('yc')).length, greaterThan(1));
  });

  test('範例酒吧的數字對得上：達成率＝營收÷目標、進貨金額＝損益扣的進貨', () async {
    final repo = await owner();
    // 看上個月：這個月 1 號還沒有營收、進貨，那天就會失敗
    final s = await repo.monthlySummary('yc', DateTime(bizMonth().year, bizMonth().month - 1));
    expect(s.targetAmount, 600000);
    expect(s.targetRate, closeTo(s.revenue / s.targetAmount!, 0.0001));
    expect(s.drinkCost, greaterThan(0));
    expect(s.foodCost, greaterThan(0));
    expect(s.totalCost, s.drinkCost + s.foodCost);
    expect(s.purchaseCost, s.totalCost);
    expect(s.drinkCostRate, closeTo(s.drinkCost / s.drinksRevenue, 0.0001));
    expect(s.totalCostRate, closeTo(s.totalCost / s.revenue, 0.0001));
  });

  test('薪資頁的營業額照這家店那個月的營收（不是寫死 60 萬）', () async {
    final repo = await owner();
    final m = DateTime(DateTime.now().year, DateTime.now().month);
    await repo.preparePayroll('yc', m);
    final report = await repo.payrollReport('yc', m);
    expect(report.revenue, (await repo.monthlySummary('yc', m)).revenue);
  });

  test('訂位改日期、時間、人數、姓名、電話會存', () async {
    final repo = await owner();
    final d = DateTime.now().add(const Duration(days: 2));
    final day = DateTime(d.year, d.month, d.day);
    await repo.addReservation('yc', date: day, time: '19:00', party: 2, name: '王 先生', phone: '0912345678');
    final before = (await repo.reservations('yc', day, day)).singleWhere((r) => r.name == '王 先生');
    final next = day.add(const Duration(days: 1));
    await repo.updateReservation(before.id, {
      'slot_date': '${next.year}-${next.month.toString().padLeft(2, '0')}-${next.day.toString().padLeft(2, '0')}',
      'slot_time': '20:30',
      'party_size': 4,
      'guest_name': '王 小姐',
      'phone': null,
      'email': 'a@example.com',
    });
    final after = (await repo.reservations('yc', next, next)).singleWhere((r) => r.id == before.id);
    expect(after.time, '20:30');
    expect(after.party, 4);
    expect(after.name, '王 小姐');
    expect(after.phone, '');
    expect(after.email, 'a@example.com');
    expect((await repo.reservations('yc', day, day)).where((r) => r.id == before.id), isEmpty);
  });

  test('手動打的廠商名稱存完還在', () async {
    final repo = await owner();
    final today = DateTime.now();
    final id = await repo.savePurchaseWithItems(
      purchase: NewPurchase(
        storeId: 'yc',
        purchaseDate: DateTime(today.year, today.month, today.day),
        categoryCode: 'yc_food',
        vendorName: '巷口菜市場',
        amount: 350,
        paidBy: 'petty_cash',
        clientRequestId: 'req-vendor-1',
      ),
    );
    final list = await repo.monthPurchases('yc', DateTime(today.year, today.month));
    expect(list.singleWhere((p) => p.id == id).supplierName, '巷口菜市場');
  });

  test('庫存類別、單位照店型：咖啡廳沒有「酒水」，兩家店（沒有店型）照舊', () {
    StoreFeatures.remember('測試咖啡廳', '測試咖啡廳', const StoreFeatures(storeKind: 'cafe'));
    StoreFeatures.remember('測試酒吧', '測試酒吧', const StoreFeatures(storeKind: 'bar'));
    Membership m(String name) => Membership(storeId: name, storeName: name, role: Role.owner, displayName: 'x');
    final cafe = stockCategoriesOf(m('測試咖啡廳'));
    expect(cafe, isNot(contains('酒水')));
    expect(cafe, contains('乳品'));
    expect(stockUnitsOf(m('測試咖啡廳')).first, '包');
    expect(stockCategoriesOf(m('測試酒吧')), ['酒水', '餐食', '雜項']);
    expect(stockCategoriesOf(m('沒有開關的店')), ['酒水', '餐食', '雜項']);
    expect(stockUnitsOf(m('沒有開關的店')).first, '瓶');
  });

  test('公版的範例咖啡館：進貨、廠商、品項、報價都是咖啡館的，不會看到範例酒吧的', () async {
    final repo = await owner();
    final now = DateTime.now();
    final month = DateTime(now.year, now.month);
    final cafeProducts = await repo.products('xc');
    expect(cafeProducts.map((p) => p.name), contains('鮮奶'));
    expect(cafeProducts.map((p) => p.name), isNot(contains('Campari')));
    expect((await repo.products('yc')).map((p) => p.name), contains('Campari'));
    expect((await repo.suppliers('xc')).map((s) => s.name), isNot(contains('示範酒商A')));
    final quotes = await repo.purchaseQuoteLines('xc');
    expect(quotes.map((q) => q.name).join(), isNot(contains('Gin')));
    // 在範例咖啡館新增的進貨不會跑到範例酒吧
    final id = await repo.savePurchaseWithItems(
      purchase: NewPurchase(
        storeId: 'xc',
        purchaseDate: DateTime(now.year, now.month, now.day),
        categoryCode: 'demo-cafe-milk',
        vendorName: '示範乳品行',
        amount: 500,
        paidBy: 'vendor',
        clientRequestId: 'req-cafe-1',
      ),
    );
    expect((await repo.monthPurchases('xc', month)).map((p) => p.id), contains(id));
    expect((await repo.monthPurchases('yc', month)).map((p) => p.id), isNot(contains(id)));
    // 範例咖啡館的類別只給範例咖啡館
    final cats = await repo.costCategories();
    expect(categoriesOfStore(cats, 'xc', '示範咖啡館').map((c) => c.name), isNot(contains('酒水')));
    expect(categoriesOfStore(cats, 'yc', '示範酒吧').map((c) => c.name), contains('酒水'));
  }, skip: !AppConfig.selfSignup);
}
