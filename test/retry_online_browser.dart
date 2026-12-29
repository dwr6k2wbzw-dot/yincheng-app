// 真的畫面停在「連不上」，網路回來自己重讀（掛在 later_screen_test.dart 一起跑；問網路的規則在 retry_online_test.dart）
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/data_changes.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/main.dart';
import 'package:yincheng_ops/screens/dashboard_screen.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/screens/revenue_screen.dart';
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/screens/stock_counts_screen.dart';
import 'package:yincheng_ops/services/net_back.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/common.dart';

/// 只有總覽的那個查詢會斷線
class _Overview extends DemoRepository {
  bool offline = false;
  Future<T> _net<T>(Future<T> Function() read) async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (offline) throw http.ClientException('Failed to fetch', Uri.parse('https://x.supabase.co'));
    return read();
  }


  @override
  Future<List<MonthlySummary>> monthlySummaries(String storeId, List<DateTime> months) =>
      _net(() => super.monthlySummaries(storeId, months));
}

class _Repo extends _Overview {
  @override
  Future<List<RevenueEntry>> revenueEntriesBetween(String storeId, DateTime from, DateTime to) =>
      _net(() => super.revenueEntriesBetween(storeId, from, to));
  @override
  Future<List<Purchase>> monthPurchases(String storeId, DateTime month) => _net(() => super.monthPurchases(storeId, month));
  @override
  Future<List<CostCategory>> costCategories() => _net(super.costCategories);
  @override
  Future<ShiftMonth> shiftMonth(String storeId, DateTime month) => _net(() => super.shiftMonth(storeId, month));
  @override
  Future<DateTime> businessDate(String storeId) => _net(() => super.businessDate(storeId));
  @override
  Future<List<Product>> products(String storeId) => _net(() => super.products(storeId));
  @override
  Future<List<StockCount>> stockCounts(String storeId) => _net(() => super.stockCounts(storeId));
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  final owner = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '測試');
  late _Overview repo;

  Future<void> show(WidgetTester t, Widget page) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    // 測試字型比內建中文字型高一點，小格子會多 1～3px，跟這裡要看的無關
    final old = FlutterError.onError;
    FlutterError.onError = (d) => d.exceptionAsString().contains('overflowed') ? null : old?.call(d);
    addTearDown(() => FlutterError.onError = old);
    NetBack.reset(probe: () async => !repo.offline);
    await t.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: Scaffold(body: page))));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> sec(WidgetTester t, int n) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  }

  setUp(() => repo = _Repo()..offline = true);

  for (final (name, page) in [
    ('營收', () => RevenueScreen(membership: owner)),
    ('登記營收', () => RevenueFormScreen(membership: owner)),
    ('進貨', () => PurchasesScreen(membership: owner)),
    ('新增進貨', () => PurchaseFormScreen(membership: owner)),
    ('班表', () => ScheduleScreen(membership: owner)),
    ('品項管理', () => ProductsScreen(membership: owner)),
    ('盤點紀錄', () => StockHistoryScreen(membership: owner)),
    ('總覽（沒有上次的資料）', () => DashboardScreen(membership: owner)),
  ]) {
    testWidgets('$name：停在「連不上」，網路回來自己讀好', (t) async {
      await show(t, page());
      expect(find.text(noNetworkText), findsWidgets);
      await sec(t, 40);
      expect(find.text(noNetworkText), findsWidgets, reason: '還沒有網路');
      repo.offline = false;
      await sec(t, 18);
      expect(find.text(noNetworkText), findsNothing);
      expect(find.byType(ErrorView), findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('總覽先顯示上次的資料時，捲到下面也會自己更新，不會跳回最上面', (t) async {
    repo = _Overview();
    await show(t, SizedBox(height: 700, child: DashboardScreen(membership: owner)));
    await sec(t, 1);
    repo.offline = true;
    markOverviewDataChanged(); // 改過營收，總覽重讀：剛好斷線
    await t.pump();
    await sec(t, 2);
    expect(find.textContaining('先顯示上次的資料'), findsOneWidget);
    ScrollPosition at() => t.state<ScrollableState>(find.byType(Scrollable).first).position;
    at().jumpTo(600);
    await sec(t, 2);
    expect(find.textContaining('先顯示上次的資料'), findsNothing, reason: '那一行捲走了');
    repo.offline = false;
    await sec(t, 18);
    expect(at().pixels, greaterThan(400));
    at().jumpTo(0);
    await sec(t, 3);
    expect(find.textContaining('先顯示上次的資料'), findsNothing, reason: '已經換成最新的');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('別的錯誤（沒有權限）不會自己重讀', (t) async {
    var retries = 0;
    await show(t, ErrorView(message: '沒有權限執行這個動作。', onRetry: () => retries++));
    repo.offline = false;
    await sec(t, 30);
    expect(retries, 0);
  });
}
