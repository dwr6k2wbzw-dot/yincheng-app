// 老闆 2026-11-25：營收頁加 ◀ ▶ 切換月份，每日清單和品項累計跟著換成那個月；星期平均維持以今天為準
// 數字都是測試用的假資料
// 營收頁要用 AppScope，而 AppState 會載入網頁專用的 load_timing（dart:js_interop），所以只能在瀏覽器跑：
//   flutter test --platform chrome test/revenue_month_test.dart
// 月份範圍（跨年、不能切到未來）的純計算另外在 test/month_switcher_test.dart，CI 一般 flutter test 會跑
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/store_features.dart';
import 'package:yincheng_ops/main.dart';
import 'package:yincheng_ops/screens/revenue_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/format.dart';
import 'package:yincheng_ops/widgets/month_switcher.dart';

final _today = bizToday();
final _init = RevenueMonths.initial(_today);
final _prev = DateTime(_init.year, _init.month - 1);
final _dec = DateTime(_init.year - 1, 12);

class _Repo extends DemoRepository {
  final ranges = <String>[]; // 每次查每日營收的期間
  final itemMonths = <String>[]; // 每次查品項累計的月份
  double event = 0; // 日報表另計的活動收入（每個月 1 號一筆）
  bool eventFails = false;
  // 來客 0：星期平均不顯示客單，金額大字在畫面上只出現在每日清單
  final entries = [
    RevenueEntry(id: 'a', bizDate: DateTime(_init.year, _init.month, 1), cash: 1111, guests: 0, source: 'import'),
    RevenueEntry(id: 'b', bizDate: DateTime(_prev.year, _prev.month, 15), cash: 2222, guests: 0, source: 'import'),
    RevenueEntry(id: 'c', bizDate: DateTime(_dec.year, 12, 20), cash: 3333, guests: 0, source: 'import'),
  ];

  static String _d(DateTime d) => '${d.year}-${d.month}-${d.day}';

  @override
  Future<List<RevenueEntry>> revenueEntriesBetween(String storeId, DateTime from, DateTime to) async {
    ranges.add('${_d(from)}~${_d(to)}');
    return [
      for (final e in entries)
        if (!e.bizDate.isBefore(from) && !e.bizDate.isAfter(to)) e
    ]..sort((a, b) => b.bizDate.compareTo(a.bizDate));
  }

  @override
  Future<List<DailyRevenue>> dailyRevenueBetween(String storeId, DateTime from, DateTime to, {bool withEvents = false}) async {
    if (withEvents && eventFails) throw Exception('連不上');
    return [
      for (final e in entries)
        if (!e.bizDate.isBefore(from) && !e.bizDate.isAfter(to)) DailyRevenue(e.bizDate, e.netReceived, e.guests),
      if (withEvents && event != 0) DailyRevenue(from, event, 0, event: true),
    ];
  }

  @override
  Future<DateTime?> firstRevenueDate(String storeId) async => DateTime(2025, 3, 1);

  @override
  Future<Set<DateTime>> ichefDays(String storeId, {int limit = 120, DateTime? from, DateTime? to}) async => {
        for (final e in entries)
          if ((from == null || !e.bizDate.isBefore(from)) && (to == null || !e.bizDate.isAfter(to))) e.bizDate
      };

  @override
  Future<List<ItemSale>> monthItemSales(String storeId, DateTime month) async {
    itemMonths.add('${month.year}-${month.month}');
    return [ItemSale(name: '品項${month.year}-${month.month}', qty: 1, amount: 100, listAmount: 100)];
  }

  List<ItemSale> dayItems = const [];
  @override
  Future<List<ItemSale>> itemSales(String storeId, DateTime bizDate) async => dayItems;
}

String _label(DateTime m) => '${m.year} 年 ${m.month} 月';
String _monthEnd(DateTime m) {
  final e = DateTime(m.year, m.month + 1, 0);
  return '${e.year}-${e.month}-${e.day}';
}

final _total = find.byKey(const Key('revenue-month-total'));

/// 每日清單裡有幾筆這個金額（最上面的月合計也會出現同一個數字，不算）
int _listed(int amount) =>
    find.text(ntd(amount)).evaluate().length - find.descendant(of: _total, matching: find.text(ntd(amount))).evaluate().length;

Future<_Repo> _pump(WidgetTester tester, {double event = 0, bool eventFails = false, RevenueEntry? firstDay}) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = _Repo()
    ..event = event
    ..eventFails = eventFails;
  if (firstDay != null) repo.entries[0] = firstDay;
  final m = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '測試');
  await tester.pumpWidget(AppScope(
    state: AppState(repo),
    child: MaterialApp(theme: buildTheme(StorePalette.gold), home: RevenueScreen(membership: m)),
  ));
  await tester.pumpAndSettle();
  return repo;
}

IconButton _arrow(WidgetTester tester, IconData icon) => tester.widget<IconButton>(find.widgetWithIcon(IconButton, icon));

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  /// 小城外的營收頁，這個月 1 號那天是 [e]；iCHEF 從這個月起含咖啡（ops 0388）
  Future<void> pumpXc(WidgetTester tester, RevenueEntry e, List<ItemSale> items) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = _Repo()
      ..entries[0] = e
      ..dayItems = items;
    // 示範版一建立就會把開關設回預設，要放在它後面
    StoreFeatures.remember('xc', '小城外', StoreFeatures(multiLineRevenue: true, excelSynced: true, ichefCoffeeFrom: _init));
    addTearDown(() => StoreFeatures.remember('xc', '小城外', null));
    await tester.pumpWidget(const SizedBox());   // 同一個測試看好幾種日子：先關掉，不然還是上一次讀的
    await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: RevenueScreen(membership: Membership(storeId: 'xc', storeName: '小城外', role: Role.owner, displayName: '測試'))),
    ));
    await tester.pumpAndSettle();
  }

  // ops 0388（小城外 2027 年起）：iCHEF 的品項含咖啡，上面的「酒水」已經扣掉咖啡，小計要寫清楚是兩個加起來
  for (final coffee in [4200.0, 0.0]) {
    testWidgets('iCHEF 已經含咖啡、那天咖啡 ${coffee.toInt()}：品項小計對得上上面的數字', (tester) async {
      await pumpXc(
          tester,
          RevenueEntry(
              id: 'a', bizDate: _init, cash: 3000, creditCard: 12200, guests: 0, coffee: coffee, drinks: 12200 - coffee, food: 3000, source: 'import'),
          const [
            ItemSale(name: '調酒', qty: 20, amount: 8000, listAmount: 8000),
            ItemSale(name: '拿鐵', qty: 28, amount: 4200, listAmount: 4200),
            ItemSale(name: '拼盤', isDrink: false, qty: 6, amount: 3000, listAmount: 3000),
          ]);
      expect(find.text('小計 ${ntd(12200)}'), findsOneWidget);
      // 每日的那一區、當月累計各一個標題
      expect(find.text('酒水＋咖啡'), coffee > 0 ? findsNWidgets(2) : findsNothing);
      expect(find.text('酒水'), coffee > 0 ? findsNothing : findsNWidgets(2));
    });
  }

  // GPT 審查 2026-12-30：忘了把咖啡打進 iCHEF，照 iCHEF 會少算一份、收款跟明細又對得上，畫面上看不出來
  group('咖啡該打進 iCHEF 的日子，跟日報表比', () {
    const bar = [ItemSale(name: '調酒', qty: 20, amount: 8000, listAmount: 8000), ItemSale(name: '拼盤', isDrink: false, qty: 6, amount: 3000, listAmount: 3000)];
    const right = (cash: 3000.0, card: 12200.0, coffee: 4200.0);
    RevenueEntry day({double cash = 3000, double card = 12200, DayReport? report, double? ichefCoffee = 4200, bool outside = false, double ramen = 0}) =>
        RevenueEntry(
            id: 'a', bizDate: _init, cash: cash, creditCard: card, guests: 12, coffee: 4200, drinks: cash + card - ramen - 7200, food: 3000,
            ramen: ramen, source: 'import', report: report, ichefCoffee: ichefCoffee, coffeeOutside: outside);

    testWidgets('整份忘了打：資料庫照日報表加回去，那天寫一行；品項沒有咖啡，標題不寫咖啡', (tester) async {
      await pumpXc(tester, day(report: right, ichefCoffee: 0, outside: true), bar);
      expect(find.text('咖啡 ${ntd(4200)} 沒打進 iCHEF，照日報表加上去了'), findsOneWidget, reason: '寫出加了多少，加錯了看得出來');
      expect(find.textContaining(noBreak('日報表')), findsNothing, reason: '加回去就跟日報表一樣了');
      expect(find.textContaining('iCHEF 的咖啡只有'), findsNothing);
      expect(find.text('酒水＋咖啡'), findsNothing);
      expect(find.text('酒水'), findsNWidgets(2));
    });

    testWidgets('日報表跟 iCHEF 不一樣：多、少都寫多少（照 iCHEF，不會自己改）', (tester) async {
      await pumpXc(tester, day(report: (cash: 3350, card: 12200, coffee: 4200)), bar);
      expect(find.textContaining('・${noBreak('日報表多 ${ntd(350)}')}'), findsOneWidget);
      // 日報表的咖啡還沒填：比 iCHEF 少一份咖啡
      await pumpXc(tester, day(report: (cash: 2000, card: 9000, coffee: 0)), bar);
      expect(find.textContaining('・${noBreak('日報表少 ${ntd(4200)}')}'), findsOneWidget);
      expect(find.textContaining('沒打進 iCHEF'), findsNothing);
    });

    testWidgets('iCHEF 的咖啡比咖啡收入少，日報表還沒辦法確認：寫出來（GPT 複審 IC2-03）', (tester) async {
      for (final (got, report) in [
        (0.0, null), // 日報表還沒來
        (2100.0, null),
        (3900.0, null),
        (2100.0, (cash: 2000.0, card: 11100.0, coffee: 0.0)), // 日報表的咖啡空白，合計又剛好一樣：不寫的話完全看不出來
        (600.0, right), // 只打了一部分，日報表比較多
      ]) {
        await pumpXc(tester, day(cash: 2000, card: 9000 + got, report: report, ichefCoffee: got), bar);
        expect(find.textContaining('iCHEF 的咖啡只有 ${ntd(got)}'), findsOneWidget, reason: '$got $report');
      }
    });

    testWidgets('對得上、日報表還沒來、只有關帳信看不出來：都不寫', (tester) async {
      for (final e in [
        day(report: right), day(cash: 3600, report: right, ramen: 600), day(), // 拉麵沒有打進 iCHEF、另外加的，日報表的數字不含它
        day(ichefCoffee: 4190), // 服務費照比例分，會差一點點
        day(report: right, ichefCoffee: 3000), day(report: right, ichefCoffee: 0), // 甜點放在別的分類：日報表有咖啡、合計也一樣，不用寫
        day(report: right, ichefCoffee: null)
      ]) {
        await pumpXc(tester, e, bar);
        expect(find.textContaining(noBreak('日報表')), findsNothing);
        expect(find.textContaining('沒打進 iCHEF'), findsNothing);
        expect(find.textContaining('iCHEF 的咖啡只有'), findsNothing);
      }
    });
  });

  testWidgets('預設本月；只列這個月的每日營收；不能切到未來', (tester) async {
    final repo = await _pump(tester);
    expect(find.text(_label(_init)), findsOneWidget);
    expect([_listed(1111), _listed(2222)], [1, 0]);
    expect(repo.ranges, contains('${_init.year}-${_init.month}-1~${_monthEnd(_init)}'));
    expect(repo.itemMonths, ['${_init.year}-${_init.month}']);
    expect(find.text('${_init.month} 月銷售品項累計'), findsOneWidget);
    expect(_init, DateTime(_today.year, _today.month), reason: '1 號也是本月（老闆 2026-11-25）');
    expect(_arrow(tester, Icons.chevron_right).onPressed, isNull);
    expect(find.textContaining('每 2 小時從日報表同步'), findsOneWidget, reason: '0178 起不是每小時');
  });

  testWidgets('每日列表主金額、月合計與客單都用淨收，保留原收及退款', (tester) async {
    await _pump(tester,
        firstDay: RevenueEntry(
            id: 'a', bizDate: _init, cash: 1000, creditCard: 500, drinks: 1500, guests: 2, refund: 100, refundCash: 100));
    expect(find.descendant(of: _total, matching: find.text(ntd(1400))), findsOneWidget);
    expect(find.text('淨收 ${ntd(1400)}'), findsOneWidget);
    expect(find.text('原收 ${ntd(1500)}'), findsOneWidget);
    expect(find.text('退款 ${ntdLess(100)}'), findsOneWidget);
    expect(find.textContaining('客單 ${ntd(700)}'), findsOneWidget);
    expect(find.textContaining('明細不符'), findsNothing);
  });

  testWidgets('◀ 切到上個月：每日清單、品項累計換成那個月；星期平均仍查近 12 週', (tester) async {
    final repo = await _pump(tester);
    final weekQuery = repo.ranges.where((r) => r != '${_init.year}-${_init.month}-1~${_monthEnd(_init)}').single;
    repo.ranges.clear();
    await tester.tap(find.byTooltip('上個月'));
    await tester.pumpAndSettle();
    expect(find.text(_label(_prev)), findsOneWidget);
    expect([_listed(1111), _listed(2222)], [0, 1]);
    expect(find.text('${_prev.month} 月銷售品項累計'), findsOneWidget);
    expect(repo.itemMonths, ['${_init.year}-${_init.month}', '${_prev.year}-${_prev.month}']); // 每個月只查一次
    expect(repo.ranges, containsAll(['${_prev.year}-${_prev.month}-1~${_monthEnd(_prev)}', weekQuery]));
    expect(find.text('星期平均'), findsOneWidget);
  });

  testWidgets('跨年：一路 ◀ 到前一年 12 月，再 ▶ 回本月', (tester) async {
    await _pump(tester);
    for (var i = 0; i < _init.month; i++) {
      await tester.tap(find.byTooltip('上個月'));
      await tester.pumpAndSettle();
    }
    expect(find.text(_label(_dec)), findsOneWidget);
    expect(_listed(3333), 1);
    expect(find.text('12 月銷售品項累計'), findsOneWidget);
    for (var i = 0; i < _init.month; i++) {
      await tester.tap(find.byTooltip('下個月'));
      await tester.pumpAndSettle();
    }
    expect(find.text(_label(_init)), findsOneWidget);
    expect(_listed(1111), 1);
  });

  testWidgets('月合計：每天的加上另計的活動收入，跟總覽同一個數字；平均只算每天的（兩家店也有，老闆 2026-12-22）', (tester) async {
    final repo = await _pump(tester, event: 500);
    Finder on(String t) => find.descendant(of: _total, matching: find.text(t));
    expect(on('本月營收'), findsOneWidget);
    expect(on(ntd(1611)), findsOneWidget);
    expect(on('含活動收入 ${ntd(500)}'), findsOneWidget);
    expect(on('登記 1 天'), findsOneWidget);
    expect(on('平均每天 ${ntd(1111)}'), findsOneWidget);
    // 月份正下方就是合計，不用先滑過別的
    expect(tester.getTopLeft(_total).dy, lessThan(tester.getTopLeft(find.text('星期平均')).dy));
    await tester.tap(find.byTooltip('上個月'));
    await tester.pumpAndSettle();
    expect(on('${_prev.month} 月營收'), findsOneWidget);
    // 照假資料加總：1 月的「上個月」就是去年 12 月，兩筆假資料在同一個月（原本寫死 2722，整個 1 月都會失敗）
    final prev = repo.entries.where((e) => e.bizDate.year == _prev.year && e.bizDate.month == _prev.month).fold<double>(0, (a, e) => a + e.received);
    expect(on(ntd(prev + 500)), findsOneWidget);
  });

  testWidgets('平均每天：只有退款的那天不算一天，退的錢照樣扣（跟月合計同一筆帳，Codex P2）', (tester) async {
    final repo = await _pump(tester);
    repo.entries.add(RevenueEntry(id: 'r', bizDate: DateTime(_prev.year, _prev.month, 16), cash: 0, guests: 0, refund: 200, refundCash: 200));
    await tester.tap(find.byTooltip('上個月'));
    await tester.pumpAndSettle();
    final prev = [for (final e in repo.entries) if (e.bizDate.year == _prev.year && e.bizDate.month == _prev.month) e];
    final sum = prev.fold<double>(0, (a, e) => a + e.netReceived), days = prev.where((e) => e.received != 0).length;
    expect(find.descendant(of: _total, matching: find.text(ntd(sum))), findsOneWidget);
    expect(find.descendant(of: _total, matching: find.text('登記 $days 天')), findsOneWidget);
    expect(find.descendant(of: _total, matching: find.text('平均每天 ${ntd((sum / days).round())}')), findsOneWidget);
  });

  testWidgets('活動收入讀不到：說合計讀不到，不能少算了還當成對的；下拉重讀就好（Codex P2）', (tester) async {
    final repo = await _pump(tester, event: 500, eventFails: true);
    expect(find.descendant(of: _total, matching: find.text('合計讀不到，往下拉再試一次')), findsOneWidget);
    expect(find.descendant(of: _total, matching: find.text(ntd(1111))), findsNothing);
    expect(_listed(1111), 1, reason: '每天的照樣看得到');
    repo.eventFails = false;
    await tester.fling(find.byType(ListView).first, const Offset(0, 600), 1500);
    await tester.pumpAndSettle();
    expect(find.descendant(of: _total, matching: find.text(ntd(1611))), findsOneWidget);
  });

  testWidgets('沒有活動收入就不寫那一行', (tester) async {
    await _pump(tester);
    expect(find.descendant(of: _total, matching: find.text(ntd(1111))), findsOneWidget);
    expect(find.textContaining('活動收入'), findsNothing);
  });

  testWidgets('沒有營收的月份顯示「沒有營收紀錄」，月份列還在可以切回來', (tester) async {
    await _pump(tester);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('上個月'));
      await tester.pumpAndSettle();
    }
    final m = DateTime(_init.year, _init.month - 2);
    if (m != _dec) {
      expect(find.text('${m.year} 年 ${m.month} 月沒有營收紀錄'), findsOneWidget);
    }
    expect(find.byTooltip('下個月'), findsOneWidget);
  });

  testWidgets('下拉更新留在目前看的月份並重新查那個月', (tester) async {
    final repo = await _pump(tester);
    await tester.tap(find.byTooltip('上個月'));
    await tester.pumpAndSettle();
    repo.ranges.clear();
    repo.itemMonths.clear();
    // 瀏覽器測試的平台跟著電腦（macOS 是彈性捲動），模擬手指下拉不穩定，直接觸發下拉更新
    tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show();
    await tester.pumpAndSettle();
    expect(find.text(_label(_prev)), findsOneWidget);
    expect(repo.ranges, contains('${_prev.year}-${_prev.month}-1~${_monthEnd(_prev)}'));
    expect(repo.itemMonths, ['${_prev.year}-${_prev.month}']);
  });

  testWidgets('切換店家：月份停在原本看的月份，兩家店對照（老闆 2026-11-25）', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final repo = _Repo(); // 兩家店都回同一批假營收（示範資料的小城外沒有營收，畫面不會出現月份列）
    final state = AppState(repo);
    await tester.pumpWidget(YinchengApp(state: state));
    await tester.pump();
    await tester.runAsync(() => repo.signIn('owner@x', 'x'));
    await _settle(tester);
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('營收')));
    await _settle(tester);
    expect(find.text(_label(_init)), findsOneWidget);
    await tester.tap(find.byTooltip('上個月'));
    await _settle(tester);
    expect(find.text(_label(_prev)), findsOneWidget);

    Membership store(String id) => state.memberships.firstWhere((m) => m.storeId == id);
    await tester.runAsync(() => state.switchStore(store('xc')));
    await _settle(tester);
    expect(tester.widget<RevenueScreen>(find.byType(RevenueScreen)).membership.storeId, 'xc');
    expect(find.text(_label(_prev)), findsOneWidget);
    expect(find.text(_label(_init)), findsNothing);

    // 在小城外再往前切一個月，切回隱城也停在那個月
    final prev2 = DateTime(_prev.year, _prev.month - 1);
    await tester.tap(find.byTooltip('上個月'));
    await _settle(tester);
    await tester.runAsync(() => state.switchStore(store('yc')));
    await _settle(tester);
    expect(tester.widget<RevenueScreen>(find.byType(RevenueScreen)).membership.storeId, 'yc');
    expect(find.text(_label(prev2)), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    state.stopRoleWatch(); // 每 2 分鐘檢查身分的計時器，平常登出才停
  }, timeout: const Timeout(Duration(seconds: 90)));
}

/// 整個 App 有載入動畫，不能用 pumpAndSettle 等到全部停
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
