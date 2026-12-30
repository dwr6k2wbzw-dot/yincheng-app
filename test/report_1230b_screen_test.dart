// 全店實測 2026-12-30「看不懂、容易按錯」那幾項的畫面（A06～A10、C06～C08、C10、訂位卡），兩家店和掌燈都跑：
//   flutter test --platform chrome [--dart-define=SELF_SIGNUP=true] test/report_1230b_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/attendance_models.dart' show StaffEntry;
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payroll.dart' show LsaHours, PayExtras;
import 'package:yincheng_ops/data/schedule_month_memory.dart';
import 'package:yincheng_ops/data/subscription.dart';
import 'package:yincheng_ops/screens/attendance_manage_screen.dart' show editStaffPayRate;
import 'package:yincheng_ops/screens/more_screen.dart' show moreRowHeight;
import 'package:yincheng_ops/screens/payroll_screen.dart';
import 'package:yincheng_ops/screens/pl_settings_screen.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/screens/reservations_screen.dart';
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/screens/shift_plan_screen.dart';
import 'package:yincheng_ops/screens/staff_add_screen.dart';
import 'package:yincheng_ops/screens/stock_counts_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/payroll_review_dialog.dart' show payrollPrepareLabel;

import 'report_1230_open.dart';

/// 剪貼簿換成假的，回傳最後複製了什麼
String? Function() _clipboard(WidgetTester tester) {
  String? copied;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return () => copied;
}

String _all(WidgetTester tester, [Finder? inside]) => tester
    .widgetList<Text>(inside == null ? find.byType(Text) : find.descendant(of: inside, matching: find.byType(Text)))
    .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
    .join('|');

void main() {
  final now = bizMonth();

  testWidgets('正職指休填滿了：點空白的日子看得到為什麼不能再填，還是能選「想上班」（A06）', (tester) async {
    final month = DateTime(now.year, now.month + 2);
    final (_, repo) = await openApp(tester, role: Role.staff, home: (m) => ShiftRequestScreen(membership: m, month: month));
    Future<Map<int, String>> mine() async => (await tester.runAsync(() => repo.shiftPlanSetup('yc', month)))!.requests['f2'] ?? const {};
    // 自己填滿指休（同一天已經有人休、公休的跳過）
    var tried = 0;
    while ((await mine()).values.where((k) => k == 'off').length < 5 && tried < 28) {
      tried++;
      if ((await mine())[tried] != null) continue;
      await tester.ensureVisible(find.text('$tried').first);
      await tester.tap(find.text('$tried').first);
      await settle(tester, 1);
      if (find.byKey(const Key('request-pick-on')).evaluate().isNotEmpty) {
        await tester.tapAt(const Offset(200, 40)); // 這天已經有人休：關掉選單，換一天
        await settle(tester, 1);
      }
    }
    expect((await mine()).values.where((k) => k == 'off').length, 5, reason: '先填滿 5 天');
    // 找一天空的（公休那天點了只會說不用填）
    var day = 0;
    for (var d = tried + 1; d <= 28 && day == 0; d++) {
      if ((await mine())[d] != null) continue;
      await tester.ensureVisible(find.text('$d').first);
      await tester.tap(find.text('$d').first);
      await settle(tester, 2);
      final off = find.byKey(const Key('request-pick-off'));
      if (off.evaluate().isEmpty) continue;
      if (_all(tester, off).contains('最多指休 5 天')) {
        day = d;
      } else {
        await tester.tapAt(const Offset(200, 40));
        await settle(tester, 1);
      }
    }
    expect(day, greaterThan(0), reason: '點了有選單、寫一個月最多幾天');
    expect(find.byKey(const Key('request-pick-on')), findsOneWidget, reason: '還能選想上班');
    await tester.tap(find.byKey(const Key('request-pick-off')));
    await settle(tester, 1);
    expect((await mine())[day], isNull, reason: '滿了就是不能再填指休');
    await tester.tap(find.byKey(const Key('request-pick-on')));
    await settle(tester, 2);
    expect((await mine())[day], 'on');
  });

  testWidgets('店長建了草稿、只缺自己的薪資：說清楚要老闆來帶入，可以複製提醒；不再叫他去改不了的員工資料（A07）', (tester) async {
    final last = DateTime(now.year, now.month - 1);
    final copied = _clipboard(tester);
    final (_, repo) = await openApp(tester,
        role: Role.manager,
        home: (m) => PayrollScreen(membership: m, attendanceEnabled: true, initialMonth: last, onOpenStaff: () async {}),
        before: (repo) => repo.preparePayroll('yc', last));
    final names = (await tester.runAsync(() => repo.payrollReport('yc', last)))!.missingNames;
    final self = (await tester.runAsync(() => repo.payrollMonth('yc', last)))!.firstWhere((r) => r.hidden).name;
    expect(names, contains(self));
    final note = find.byKey(const Key('payroll-missing-self'));
    await tester.scrollUntilVisible(note, 200, scrollable: find.byType(Scrollable).first);
    expect(_all(tester, note), contains('自己的薪資'));
    if (names.length == 1) expect(find.text('前往員工資料'), findsNothing);
    await tester.tap(find.byKey(const Key('payroll-ask-owner')));
    await settle(tester, 1);
    expect(copied(), allOf(contains('$self'), contains('${last.month} 月'), contains(payrollPrepareLabel)));
  });

  testWidgets('連續週跨到兩個月：看得到、也換得了薪資和月統計是哪個月（A08，掌燈）', (tester) async {
    if (!AppConfig.selfSignup) return;
    // 找一個月底不是週六的月份：那一週一定跨月
    var m = DateTime(now.year, now.month - 1);
    while (DateTime(m.year, m.month + 1, 0).weekday == DateTime.saturday) {
      m = DateTime(m.year, m.month - 1);
    }
    final next = DateTime(m.year, m.month + 1);
    rememberScheduleMonth('yc', m);
    SharedPreferences.setMockInitialValues({});
    await openApp(tester, home: (x) => ScheduleScreen(membership: x));
    tester.view.physicalSize = const Size(390 * 3, 4000 * 3);
    await settle(tester, 2);
    await tester.tap(find.text('連續週'));
    await settle(tester, 3);
    final pick = find.byKey(const Key('week-month'));
    // 走到月底跨到下個月的那一週（1 號不是週日的月份，一打開就停在跨到上個月的那一週；日期預演 2027/1）
    final after = find.descendant(of: pick, matching: find.text('${next.month} 月'));
    for (var i = 0; i < 6 && after.evaluate().isEmpty; i++) {
      await tester.ensureVisible(find.byKey(const Key('week-next')));
      await tester.tap(find.byKey(const Key('week-next')));
      await settle(tester, 2);
    }
    final range = tester.widget<Text>(find.byKey(const Key('week-range'))).data;
    expect(_all(tester, pick), allOf(contains('${m.month} 月'), contains('${next.month} 月')));
    expect(_all(tester), contains('${m.month} 月薪資'));
    await tester.ensureVisible(pick);
    await tester.tap(after);
    await settle(tester, 3);
    expect(tester.widget<Text>(find.byKey(const Key('week-range'))).data, range, reason: '還是同一週');
    expect(_all(tester), contains('${next.month} 月薪資'));
    expect(_all(tester), isNot(contains('${m.month} 月薪資')));
    await tester.ensureVisible(pick);
    await tester.tap(find.descendant(of: pick, matching: find.text('${m.month} 月')));
    await settle(tester, 3);
    expect(_all(tester), contains('${m.month} 月薪資'));
  });

  testWidgets('正職的打卡卡片：寫清楚上下班在哪裡打、這裡查什麼（A09）；時間寫「台北時間」', (tester) async {
    await openApp(tester, role: Role.staff, home: (m) => ScheduleScreen(membership: m));
    final how = find.byKey(const Key('punch-where'));
    await tester.scrollUntilVisible(how, 200, scrollable: find.byType(Scrollable).first);
    expect(_all(tester, find.ancestor(of: how, matching: find.byType(Column)).first), allOf(contains('店裡的平板'), contains('4 位數密碼')));
    expect(_all(tester), isNot(contains('伺服器時間')));
  });

  testWidgets('每月固定支出：房租、公司負擔已經算了，下面叫「其他固定支出」（A10，掌燈）', (tester) async {
    if (!AppConfig.selfSignup) return;
    await openApp(tester, home: (m) => PlSettingsScreen(membership: m, fixedCosts: true));
    tester.view.physicalSize = const Size(390 * 3, 3000 * 3);
    await settle(tester);
    expect(find.text('其他固定支出'), findsOneWidget);
    expect(_all(tester), isNot(contains('還沒有每月固定支出')));
  });

  testWidgets('只盤重點品項、暫存再回來：還是那幾項，不會變成全部；想補盤可以展開（C06）', (tester) async {
    final (_, repo) = await openApp(tester, role: Role.staff, home: (m) => StockCountsScreen(membership: m), before: (repo) async {
      await repo.signIn('owner@demo.tw', 'demo');
      await repo.saveProduct('yc', Product('', '重點甲', '酒水', '瓶', countCycle: 'daily'));
      await repo.saveProduct('yc', Product('', '重點乙', '酒水', '瓶', countCycle: 'daily'));
      await repo.signIn('staff@demo.tw', 'demo');
    });
    final all = (await tester.runAsync(() => repo.products('yc')))!.length;
    final button = tester.widgetList<Text>(find.textContaining('盤這 ')).single.data!;
    final due = int.parse(RegExp(r'\d+').firstMatch(button)!.group(0)!);
    expect(due, inInclusiveRange(2, all - 1));
    tester.view.physicalSize = const Size(390 * 3, 3000 * 3);
    await settle(tester, 1);
    await tester.tap(find.text(button));
    await settle(tester, 2);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('加 1').at(i));
      await settle(tester, 1);
    }
    expect(find.text('完成盤點（已盤 2 項）'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester, 1);
    await tester.tap(find.byKey(const Key('unsaved-leave')));
    await settle(tester, 3);
    expect(find.text('繼續盤點 2/$due'), findsOneWidget, reason: '原本寫 2/$all');
    await tester.pump(const Duration(seconds: 5)); // 等「已暫存」那條提示收起來
    await settle(tester, 2);
    await tester.tap(find.text('繼續盤點 2/$due'));
    await settle(tester, 2);
    expect(_all(tester), contains('全部 2/$due'));
    // 想順便補盤：展開全部
    await tester.tap(find.byKey(const Key('count-all')));
    await settle(tester, 1);
    expect(find.text('全部 2/$all'), findsOneWidget);
  });

  testWidgets('只能看的店：訂位點得開、看得到內容，改的按鈕是灰的、點了說原因，不會讓人改到最後才說不能存（C07，掌燈）', (tester) async {
    if (!AppConfig.selfSignup) return;
    final (state, repo) = await openApp(tester, home: (m) => ReservationsScreen(membership: m, embedded: true));
    state.sub = const SubscriptionStatus(managed: true, access: 'readonly');
    await settle(tester, 2);
    final r = (await tester.runAsync(() => repo.reservations('yc', bizToday(), bizToday())))!.firstWhere((r) => r.active);
    await tester.ensureVisible(find.textContaining(r.name).first);
    await tester.tap(find.textContaining(r.name).first);
    await settle(tester, 2);
    await tester.ensureVisible(find.text('修改訂位內容'));
    await tester.tap(find.text('修改訂位內容'), warnIfMissed: false);
    await settle(tester, 2);
    expect(find.text('姓名'), findsNothing, reason: '不打開表單');
    expect(find.byKey(const Key('res-read-only')), findsOneWidget, reason: '選單上就看得到為什麼不能改');
  });

  testWidgets('退貨改回進貨：存好馬上說庫存還沒加回去，可以現在確認（C08，掌燈）', (tester) async {
    if (!AppConfig.selfSignup) return;
    late Purchase p;
    final (state, _) = await openApp(tester, home: (_) => const SizedBox(), before: (repo) async {
      await repo.saveProduct('yc', Product('', '海鹽琴酒', '酒水', '瓶'));
      final pid = (await repo.products('yc')).firstWhere((p) => p.name == '海鹽琴酒').id;
      final cat = (await repo.costCategories()).firstWhere((c) => c.selectable && c.belongsTo('yc', shopName)).code;
      final id = await repo.savePurchaseWithItems(
          purchase: NewPurchase(storeId: 'yc', purchaseDate: bizToday(), categoryCode: cat, vendorName: '示範酒商', amount: 1257, paidBy: 'petty_cash', clientRequestId: 'c08'),
          items: [PurchaseItem(name: '海鹽琴酒', qty: 3, unit: '瓶', unitPrice: 419, source: 'manual')]);
      await repo.receiveStock(id, [StockReceiveDecision('$id#0', pid, 3)]);
      p = (await repo.monthPurchases('yc', bizMonth())).firstWhere((x) => x.id == id);
    });
    Future<void> edit(Purchase x) async {
      tester.view.physicalSize = const Size(390 * 3, 3000 * 3);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(StorePalette.gold), home: PurchaseFormScreen(membership: demoMember(), editing: x))));
      await settle(tester);
    }

    // 沒有改進貨／退貨：照舊只說已修改
    await edit(p);
    await tester.tap(find.byKey(const Key('purchase-save')));
    await settle(tester);
    expect(find.byKey(const Key('stock-receive-now')), findsNothing);
    p = (await tester.runAsync(() => state.repo.monthPurchases('yc', bizMonth())))!.firstWhere((x) => x.id == p.id);
    // 誤開退貨
    await edit(p);
    await tester.tap(find.widgetWithText(SwitchListTile, '這是退貨／退單'));
    await settle(tester, 1);
    await tester.tap(find.byKey(const Key('purchase-save')));
    await settle(tester);
    expect(_all(tester), allOf(contains('原本加進庫存的已經拿掉'), contains('海鹽琴酒 3 瓶')));
    await tester.tap(find.byKey(const Key('stock-receive-later')));
    await settle(tester);
    p = (await tester.runAsync(() => state.repo.monthPurchases('yc', bizMonth())))!.firstWhere((x) => x.id == p.id);
    expect(p.amount, -1257);
    // 再改回來
    await edit(p);
    await tester.tap(find.widgetWithText(SwitchListTile, '這是退貨／退單'));
    await settle(tester, 1);
    await tester.tap(find.byKey(const Key('purchase-save')));
    await settle(tester);
    expect(_all(tester), allOf(contains('海鹽琴酒 3 瓶'), contains('還沒加回庫存')));
    expect(find.byKey(const Key('stock-receive-now')), findsOneWidget);
  });

  testWidgets('改時間：沒留電話、沒留 Email 的，不叫人打電話（C10）', (tester) async {
    final day = bizToday().add(const Duration(days: 3));
    for (final (phone, want) in [('', '沒留電話和 Email'), ('0912-345-678', '打電話')]) {
      final (_, repo) = await openApp(tester, home: (m) => ReservationsScreen(membership: m, initialDay: day, embedded: true), before: (repo) async {
        await repo.addReservation('yc', date: day, time: '20:00', party: 3, name: '林老師', phone: phone, tableIds: const []);
      });
      SharedPreferences.setMockInitialValues({});
      await tester.ensureVisible(find.textContaining('林老師').first);
      await tester.tap(find.textContaining('林老師').first);
      await settle(tester, 2);
      await tester.ensureVisible(find.text('修改訂位內容'));
      await tester.tap(find.text('修改訂位內容'));
      await settle(tester, 2);
      tester.view.physicalSize = const Size(390 * 3, 2400 * 3);
      await settle(tester, 1);
      await tester.tap(find.byKey(const Key('party-4')).first);
      await settle(tester, 2);
      final said = _all(tester, find.byKey(const Key('edit-no-mail')));
      final text = tester.widget<Text>(find.byKey(const Key('edit-no-mail'))).data ?? said;
      expect(text, contains(want));
      if (phone.isEmpty) expect(text, isNot(contains('打電話')));
      expect((await tester.runAsync(() => repo.reservations('yc', day, day)))!.where((r) => r.name == '林老師'), isNotEmpty);
    }
  });

  testWidgets('總覽的今日訂位：訂位和現場客分開寫，跟訂位頁的數字一樣（第二份 三-1）', (tester) async {
    final (_, repo) = await openApp(tester, home: (m) => ReservationSummaryCard(membership: m));
    final list = (await tester.runAsync(() => repo.reservations('yc', bizToday(), bizToday())))!.where((r) => r.active).toList();
    final booked = list.where((r) => !r.walkIn).toList(), walk = list.length - booked.length;
    final said = _all(tester).replaceAll(' ', '');
    expect(said, contains('${booked.length}組·${booked.fold<int>(0, (a, r) => a + r.party)}位'));
    if (walk > 0) expect(said, contains('現場$walk組'));
  });

  testWidgets('手機打開右上角「⋯」：登出看得到；螢幕更矮放不下的，最後一列露半截，看得出下面還有（第三份 操作5）', (tester) async {
    if (!AppConfig.selfSignup) return;
    // 各種高度、各種段落（店開了哪些功能，列數不一樣）：不是全部放得下，就是最下面剛好切在一列的中間
    for (final groups in const [[4, 2, 2, 2], [5, 3, 2, 2], [6, 4, 2, 2], [5, 4, 2, 2], [6, 3, 2, 3], [3, 2]]) {
      for (var room = 380.0; room < 900; room += 4) {
        final h = moreRowHeight(room, groups), rows = groups.fold<int>(0, (a, b) => a + b);
        if (16 + rows * h + (groups.length - 1) * 12 <= room + 0.01) continue;
        double? seen;
        var y = 8.0;
        for (final (i, n) in groups.indexed) {
          if (i > 0) y += 12;
          for (var k = 0; k < n; k++, y += h) {
            if (y < room && y + h > room) seen = (room - y) / h;
          }
        }
        expect(seen, isNotNull, reason: '$groups 高 $room：停在分隔線上，看不出下面還有');
        expect(seen, inInclusiveRange(0.3, 0.7), reason: '$groups 高 $room');
        expect(h, inInclusiveRange(44, 56));
      }
    }
    for (final (w, h) in const [(390.0, 760.0), (390.0, 667.0), (390.0, 568.0), (320.0, 568.0)]) {
      await openApp(tester);
      tester.view.physicalSize = Size(w * 3, h * 3);
      await settle(tester, 2);
      await tester.tap(find.byKey(const Key('more-menu')));
      await settle(tester, 2);
      final rows = [
        for (final e in find.byWidgetPredicate((w) => w is PopupMenuItem<String>).evaluate()) tester.getRect(find.byWidget(e.widget)),
      ];
      final menu = tester.getRect(find.ancestor(of: find.byWidgetPredicate((w) => w is PopupMenuItem<String>).first, matching: find.byType(SingleChildScrollView)).first);
      expect(rows.length, greaterThan(10));
      expect(rows.first.height, inInclusiveRange(44, 56));
      if (rows.last.bottom <= menu.bottom + 1) continue; // 全部看得到
      expect(h, lessThan(700), reason: '一般手機要全部放得下');
      final cut = rows.firstWhere((r) => r.bottom > menu.bottom + 1);
      expect((menu.bottom - cut.top) / cut.height, inInclusiveRange(0.3, 0.7), reason: '$h：露半截');
    }
  });

  testWidgets('進貨頁：被報表蓋過的那一筆，寫清楚為什麼沒算進來（第三份 操作5）', (tester) async {
    await openApp(tester, home: (m) => PurchasesScreen(membership: m));
    tester.view.physicalSize = const Size(390 * 3, 4000 * 3);
    await settle(tester, 2);
    expect(_all(tester), contains('本月進貨合計'));
    // 示範的那一筆是前幾天的：每個月頭幾天要看上個月（日期預演 2027/1/1）
    if (AppConfig.selfSignup && !_all(tester).contains('筆沒算進來')) {
      await tester.tap(find.byTooltip('上個月').first);
      await settle(tester, 2);
    }
    final all = _all(tester);
    expect(all, isNot(contains('已從報表帶入')));
    if (AppConfig.selfSignup) expect(all, contains('筆沒算進來：報表裡已經有同一筆，才不會算兩次'));
  });

  testWidgets('薪資頁：實發是負的人標出來，說待匯款不會列、兩頁合計差多少、怎麼處理（第三份 數字3）', (tester) async {
    late String who;
    final (_, repo) = await openApp(tester, home: (m) => PayrollScreen(membership: m, attendanceEnabled: true, initialMonth: now), before: (repo) async {
      await repo.preparePayroll('yc', now);
      final r = (await repo.payrollMonth('yc', now)).firstWhere((r) => r.payType == 'hourly' && r.gross != null);
      who = r.personId;
      await repo.savePayrollEntry('yc', who, now, hours: 0, lsa: const LsaHours(), extras: const PayExtras(laborIns: 277, healthIns: 172));
    });
    final r = (await tester.runAsync(() => repo.payrollMonth('yc', now)))!.firstWhere((r) => r.personId == who);
    expect(r.gross, -449);
    final note = find.byKey(const Key('payroll-negative'));
    await tester.scrollUntilVisible(note, 200, scrollable: find.byType(Scrollable).first);
    expect(_all(tester, note), allOf(contains('${r.name} −\$449'), contains('待匯款不會列')));
  });

  testWidgets('薪資打得比最低工資低：存之前先問一次；還是要存照樣存得進去（第三份 三-4，掌燈）', (tester) async {
    if (!AppConfig.selfSignup) return;
    late StaffEntry who;
    final (state, repo) = await openApp(tester, home: (_) => const SizedBox(), before: (repo) async {
      final id = (await repo.staffCreate(fullName: '周大雄', kind: 'part', stores: ['yc'])).people['yc']!;
      who = (await repo.staffDirectory('yc')).firstWhere((e) => e.personId == id);
    });
    expect(state.current, isNotNull);
    final done = editStaffPayRate(tester.element(find.byType(SizedBox).first), membership: demoMember(), entry: who, others: const []);
    await settle(tester, 2);
    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '金額'), '150');
    await tester.tap(find.byKey(const Key('staff-rate-save')));
    await settle(tester, 2);
    expect(find.byKey(const Key('wage-low')), findsOneWidget);
    expect(_all(tester, find.byKey(const Key('wage-low'))), allOf(contains('時薪 150'), contains('最低工資')));
    await tester.tap(find.byKey(const Key('wage-low-back')));
    await settle(tester, 2);
    expect(await tester.runAsync(() => repo.payRates(who.personId)), isEmpty, reason: '回去改，還沒存');
    await tester.tap(find.byKey(const Key('staff-rate-save')));
    await settle(tester, 2);
    await tester.tap(find.byKey(const Key('wage-low-go')));
    await settle(tester, 3);
    expect(await done, isTrue);
    expect((await tester.runAsync(() => repo.payRates(who.personId)))!.single.amount, 150);
  });

  testWidgets('新增員工好了：順便填哪一天開始上班（可以不填），存到他的到職日（第三份 數字3）', (tester) async {
    final (_, repo) = await openApp(tester, home: (m) => StaffAddScreen(current: m));
    await tester.enterText(find.byKey(const Key('staff-add-name')), '周大雄');
    await tester.tap(find.byKey(const Key('staff-add-go')));
    await settle(tester, 3);
    tester.view.physicalSize = const Size(390 * 3, 3000 * 3);
    await settle(tester, 1);
    final row = find.byKey(const Key('staff-add-hire'));
    expect(_all(tester, row), contains('還沒填'));
    await tester.tap(row);
    await settle(tester, 2);
    await tester.tap(find.descendant(of: find.byType(DatePickerDialog), matching: find.byType(TextButton)).last);
    await settle(tester, 3);
    final e = (await tester.runAsync(() => repo.staffDirectory('yc')))!.firstWhere((e) => e.name == '周大雄');
    expect(e.hireDate, bizToday());
    expect(_all(tester, row), contains('${bizToday().month} 月 ${bizToday().day} 日'));

    // 這一頁還開著，別台從員工資料改成別天：再改一次不能蓋掉，換成現在存的那一天（Codex P1）
    final other = DateTime(bizToday().year, bizToday().month, bizToday().day == 15 ? 16 : 15);
    await tester.runAsync(() => repo.saveHireDate('yc', e.personId, other));
    await tester.tap(row);
    await settle(tester, 2);
    await tester.tap(find.descendant(of: find.byType(DatePickerDialog), matching: find.byType(TextButton)).last);
    await settle(tester, 3);
    Future<DateTime?> saved() async => (await tester.runAsync(() => repo.staffDirectory('yc')))!.firstWhere((x) => x.personId == e.personId).hireDate;
    expect(await saved(), other, reason: '別人剛改的留著');
    expect(find.textContaining('剛剛有人改成'), findsOneWidget);
    expect(_all(tester, row), contains('${other.month} 月 ${other.day} 日'));
    // 看過了再改，就存得進去
    await tester.tap(row);
    await settle(tester, 2);
    await tester.tap(find.descendant(of: find.byType(DatePickerDialog), matching: find.text('20')));
    await settle(tester, 1);
    await tester.tap(find.descendant(of: find.byType(DatePickerDialog), matching: find.byType(TextButton)).last);
    await settle(tester, 3);
    expect(await saved(), DateTime(other.year, other.month, 20));
  });
}
