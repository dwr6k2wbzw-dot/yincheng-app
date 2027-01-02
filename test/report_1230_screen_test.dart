// 全店實測 2026-12-30 兩份報告的畫面（B03、B05、第二份 二-1…），兩家店和掌燈都跑：
//   flutter test --platform chrome [--dart-define=SELF_SIGNUP=true] test/report_1230_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/data_changes.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payroll_snapshot.dart';
import 'package:yincheng_ops/data/schedule_month_memory.dart';
import 'package:yincheng_ops/data/shift_planner.dart' show StaffingNeed;
import 'package:yincheng_ops/data/shift_span.dart';
import 'package:yincheng_ops/screens/dashboard_screen.dart';
import 'package:yincheng_ops/screens/handover_screen.dart';
import 'package:yincheng_ops/screens/payables_screen.dart';
import 'package:yincheng_ops/screens/payroll_screen.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/screens/store_ledger_screen.dart';
import 'package:yincheng_ops/services/clock.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/common.dart' show SectionCard, SelectChip;

import 'report_1230_open.dart';

void main() {
  testWidgets('總覽 →「其他支出明細」：帳務停在同一個月、直接看到那一段（原本跳到上個月的最上面）', (tester) async {
    final (state, _) = await openApp(tester);
    final now = bizMonth();
    for (final m in [now, DateTime(now.year, now.month - 2)]) {
      state.tabRequest.value = '總覽';
      await settle(tester, 2);
      overviewScrollTop.value++; // 兩家店切回總覽停在原本的位置
      await settle(tester);
      // 帳務先停在別的月份
      ledgerMonthRequest.value = DateTime(now.year, now.month - 1);
      while (find.descendant(of: find.byType(DashboardScreen), matching: find.textContaining('${m.year} 年 ${m.month} 月')).evaluate().isEmpty) {
        await tester.tap(find.byTooltip('上個月').first);
        await settle(tester, 3);
      }
      await tester.scrollUntilVisible(find.byKey(const Key('pl-to-ledger')), 300,
          scrollable: find.descendant(of: find.byType(DashboardScreen), matching: find.byType(Scrollable)).first);
      await settle(tester, 2);
      await tester.tap(find.byKey(const Key('pl-to-ledger')));
      await settle(tester);
      expect(tester.widget<Text>(find.byKey(const Key('expenses-month'))).data, '${m.month} 月', reason: '帳務要停在同一個月');
      final inLedger = find.descendant(of: find.byType(StoreLedgerScreen), matching: find.byType(DashboardScreen));
      final list = tester.getRect(find.descendant(of: find.byType(StoreLedgerScreen), matching: find.byType(ListView)).first);
      final at = Scrollable.of(tester.element(inLedger)).position;
      expect(tester.getRect(inLedger).top, inInclusiveRange(list.top - 1, at.pixels >= at.maxScrollExtent - 1 ? list.bottom - 200 : list.top + 120),
          reason: '其他支出明細捲到最上面（下面不夠長的就捲到底）');
      // 1 號那天整頁就那麼長：捲到底就對（日期預演 2027/1/1）
      expect(at.pixels, at.maxScrollExtent <= 100 ? at.maxScrollExtent : greaterThan(100));
    }
  });

  testWidgets('帳務：改了刷卡，手續費那一行跟著換（B05）；只重讀一次，不會自己一直叫自己', (tester) async {
    final (_, repo) = await openApp(tester, home: (m) => StoreLedgerScreen(membership: m));
    final now = bizMonth(), last = DateTime(now.year, now.month - 1);
    ledgerMonthRequest.value = last;
    await settle(tester);
    final fee = find.textContaining('自動 ');
    expect(fee, findsWidgets);
    String text() => tester.widgetList<Text>(find.descendant(of: find.byType(DashboardScreen), matching: find.byType(Text))).map((t) => t.data ?? '').join('|');
    final was = text();
    final days = (await tester.runAsync(() => repo.revenueEntriesBetween('yc', last, DateTime(now.year, now.month, 0))))!;
    await tester.runAsync(() => repo.deleteRevenueEntry('yc', days.firstWhere((x) => x.creditCard + x.amex > 0).id!));
    final before = overviewDataChanged.value;
    markOverviewDataChanged();
    await settle(tester);
    expect(text(), isNot(was), reason: '少了一天的刷卡，手續費要變少');
    expect(overviewDataChanged.value, before + 1, reason: '跟著重讀的不再發一次');
  });

  testWidgets('帳務新增支出：最上面寫記在哪個月，可以換成這個月；存好帳務跟著切過去看得到那一筆（第三份報告 操作 1）', (tester) async {
    final (_, repo) = await openApp(tester, home: (m) => StoreLedgerScreen(membership: m));
    final now = bizMonth(), last = DateTime(now.year, now.month - 1);
    await tester.scrollUntilVisible(find.text('新增'), 300, scrollable: find.byType(Scrollable).first);
    await Scrollable.ensureVisible(tester.element(find.text('新增')), alignment: 0.5);
    await settle(tester, 2);
    await tester.tap(find.text('新增'));
    await settle(tester);
    expect(find.text('記在哪個月的帳？'), findsOneWidget);
    SelectChip chip(DateTime m) => tester.widget<SelectChip>(find.byKey(Key('expense-month-${m.year}-${m.month}')));
    expect((chip(last).selected, chip(now).selected), (true, false), reason: '帳務停在上個月，先照看的那個月');
    await tester.tap(find.byKey(Key('expense-month-${now.year}-${now.month}')));
    await settle(tester, 2);
    // 什麼都沒填就按儲存：常用項目在欄位下面
    await tester.ensureVisible(find.text('儲存').last);
    await tester.tap(find.text('儲存').last);
    await settle(tester, 2);
    expect(find.text('請填項目，或點下面的常用項目'), findsOneWidget);
    // 掌燈：會計科目、打平、待匯款先收起來，記一筆水電不用看；兩家店照舊全部放著
    expect(find.text('打平怎麼算'), AppConfig.selfSignup ? findsNothing : findsOneWidget);
    if (AppConfig.selfSignup) {
      await tester.ensureVisible(find.byKey(const Key('expense-more')));
      await tester.tap(find.byKey(const Key('expense-more')));
      await settle(tester, 2);
      expect(find.text('打平怎麼算'), findsOneWidget);
    }
    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText ?? '').startsWith('項目')), '測試水費');
    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '金額'), '2863');
    await tester.ensureVisible(find.text('儲存').last);
    await tester.tap(find.text('儲存').last);
    await settle(tester);
    expect([for (final x in (await tester.runAsync(() => repo.expenseItems('yc', now)))!) if (x.name == '測試水費') x.amount], [2863]);
    expect((await tester.runAsync(() => repo.expenseItems('yc', last)))!.where((x) => x.name == '測試水費'), isEmpty);
    expect(tester.widget<Text>(find.byKey(const Key('expenses-month'))).data, '${now.month} 月');
    expect(find.text('測試水費'), findsOneWidget);
  });

  testWidgets('刪交接：先看得到是誰寫的、寫什麼；刪完 5 秒內可以復原，過了才真的刪（C09）', (tester) async {
    final (_, repo) = await openApp(tester, home: (m) => HandoverScreen(membership: m), before: (repo) async {
      await repo.addHandover('yc', '', ['冰箱第二層的檸檬先用', '補酒杯'], null);
      await repo.addHandover('yc', '明天早上有人來修冷氣', const [], null);
    });
    Future<int> left() async => (await tester.runAsync(() => repo.handoverBoard('yc')))!.notes.length;
    final was = await left();
    Future<void> delete(String first) async {
      final card = find.ancestor(of: find.textContaining(first), matching: find.byType(SectionCard));
      await tester.tap(find.descendant(of: card, matching: find.byTooltip('修改／刪除')));
      await settle(tester, 2);
      await tester.tap(find.text('刪除'));
      await settle(tester, 2);
      final said = tester.widget<Text>(find.byKey(const Key('handover-delete-what'))).data!;
      expect(said, contains(first));
      expect(said, contains('示範'), reason: '誰寫的');
      await tester.tap(find.widgetWithText(FilledButton, '刪除'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining(first), findsNothing);
      expect(await left(), was, reason: '還沒真的刪');
    }

    await delete('冰箱第二層的檸檬先用');
    await tester.tap(find.text('復原'));
    await settle(tester, 2);
    expect(find.textContaining('冰箱第二層的檸檬先用'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    expect(await left(), was);
    // 不復原：5 秒後真的刪掉
    await delete('明天早上有人來修冷氣');
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    expect(await left(), was - 1);
    // 刪完馬上離開這一頁：也要刪掉，不能留著
    await delete('冰箱第二層的檸檬先用').catchError((_) {});
    await tester.pumpWidget(const SizedBox());
    await settle(tester, 2);
    expect(await left(), was - 2);
  });

  testWidgets('刪掉入過庫的進貨：先說庫存會扣回哪些，刪完庫存馬上重讀（B03）', (tester) async {
    late String id;
    final (state, repo) = await openApp(tester,
        home: (m) => PurchasesScreen(membership: m),
        before: (repo) async {
          await repo.saveProduct('yc', Product('', '海鹽琴酒', '酒水', '瓶'));
          final p = (await repo.products('yc')).firstWhere((p) => p.name == '海鹽琴酒').id;
          final cat = (await repo.costCategories()).firstWhere((c) => c.selectable && c.belongsTo('yc', shopName)).code;
          id = await repo.savePurchaseWithItems(
              purchase: NewPurchase(storeId: 'yc', purchaseDate: bizToday(), categoryCode: cat, vendorName: '示範酒商', amount: 1257, paidBy: 'petty_cash', clientRequestId: 'b03'),
              items: [PurchaseItem(name: '海鹽琴酒', qty: 3, unit: '瓶', unitPrice: 419, source: 'manual')]);
          await repo.receiveStock(id, [StockReceiveDecision('$id#0', p, 3)]);
        });
    final p = (await tester.runAsync(() => repo.monthPurchases('yc', bizMonth())))!.firstWhere((x) => x.id == id);
    final stock = state.stockRevision.value;
    final done = purchaseTapped(tester.element(find.byType(PurchasesScreen)), demoMember(), p, '酒水');
    await settle(tester);
    await tester.ensureVisible(find.text('刪除'));
    await tester.tap(find.text('刪除'));
    await settle(tester);
    final said = tester.widget<Text>(find.byKey(const Key('purchase-delete-text'))).data!;
    expect(said.contains('庫存會扣回：海鹽琴酒 3 瓶'), AppConfig.selfSignup, reason: said);
    await tester.tap(find.widgetWithText(FilledButton, '刪除'));
    await settle(tester);
    expect(await done, 'deleted');
    expect(state.stockRevision.value, stock + 1, reason: '庫存清單、點開看的那一項重讀');
  });

  testWidgets('修改有品項的進貨：金額少打一位，存之前就看得到差多少、先問一次，也可以照品項合計填回（A04，掌燈）', (tester) async {
    if (!AppConfig.selfSignup) return;
    late Purchase p;
    final (state, repo) = await openApp(tester, home: (_) => const SizedBox(), before: (repo) async {
      final cat = (await repo.costCategories()).firstWhere((c) => c.selectable && c.belongsTo('yc', shopName)).code;
      final id = await repo.savePurchaseWithItems(
          purchase: NewPurchase(storeId: 'yc', purchaseDate: bizToday(), categoryCode: cat, vendorName: '示範酒商', amount: 1257, paidBy: 'petty_cash', clientRequestId: 'a04'),
          items: [PurchaseItem(name: '海鹽琴酒', qty: 3, unit: '瓶', unitPrice: 419, source: 'manual')]);
      p = (await repo.monthPurchases('yc', bizMonth())).firstWhere((x) => x.id == id);
    });
    tester.view.physicalSize = const Size(390 * 3, 3000 * 3);
    await tester.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(StorePalette.gold), home: PurchaseFormScreen(membership: demoMember(), editing: p))));
    await settle(tester);
    final amount = find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText ?? '') == '金額（元）');
    Future<double> saved() async => (await tester.runAsync(() => repo.monthPurchases('yc', bizMonth())))!.firstWhere((x) => x.id == p.id).amount;
    await tester.enterText(amount, '125');
    await settle(tester, 2);
    expect(find.text('單據 \$125・品項 \$1,257'), findsOneWidget);
    await tester.tap(find.byKey(const Key('purchase-save')));
    await settle(tester);
    expect(find.text('金額是不是打錯了？'), findsOneWidget);
    await tester.tap(find.byKey(const Key('purchase-far-items')));
    await settle(tester);
    expect(tester.widget<TextField>(amount).controller!.text, '1257');
    expect(find.byKey(const Key('purchase-difference')), findsNothing);
    expect(await saved(), 1257, reason: '還沒存');
    // 真的就是差這麼多：再打一次、說就是這個金額，照樣存得進去
    await tester.enterText(amount, '12570');
    await settle(tester, 2);
    await tester.tap(find.byKey(const Key('purchase-save')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('purchase-far-ok')));
    await settle(tester);
    expect(await saved(), 12570);
  });

  testWidgets('薪資列進待匯款之後又改班表：每個分頁都看得到要再核對、差多少，直接過去（A01；原本寫「沒有薪資」就結束了）', (tester) async {
    final last = DateTime(bizMonth().year, bizMonth().month - 1);
    final (_, repo) = await openApp(tester, home: (m) => PayablesScreen(membership: m, initialMonth: last), before: (repo) async {
      await repo.preparePayroll('yc', last);
      await repo.setPayableConfirm('yc', last, 'salary', true);
    });
    expect(find.byKey(const Key('payable-salary-recheck')), findsNothing, reason: '剛帶入的，跟班表一樣');
    // 找一位時薪的，拿掉一天班
    final before = await tester.runAsync(() => readPayrollSnapshot(repo, 'yc', last));
    final who = before!.rows.firstWhere((r) => r.payType == 'hourly' && (r.hours ?? 0) > 8);
    await tester.runAsync(() async {
      final month = await repo.shiftMonth('yc', last);
      for (var d = 1; d <= 28; d++) {
        final mark = month.mark(who.personId, d);
        if (mark == null || mark.isEmpty) continue;
        await repo.setShift('yc', who.personId, DateTime(last.year, last.month, d), null);
        if ((await readPayrollSnapshot(repo, 'yc', last)).changes.isNotEmpty) break;
      }
    });
    await tester.fling(find.byType(ListView).first, const Offset(0, 400), 1200);
    await settle(tester);
    final note = tester.widget<Text>(find.descendant(of: find.byKey(const Key('payable-salary-recheck')), matching: find.byType(Text)).first).data!;
    expect(note, matches(RegExp(r'^班表或薪資改過，1 人的薪資要再核對，照現在的班表實發少 \$[\d,]+。$')));
    await tester.tap(find.byKey(const Key('payable-salary-recheck-go')));
    await settle(tester);
    expect(find.byType(PayrollScreen), findsOneWidget);
    expect(tester.widget<PayrollScreen>(find.byType(PayrollScreen)).initialMonth, last);
  });

  testWidgets('早班 8–16 點只排到 12 點：格子標「!」、下面寫幾點到幾點少人，公布前也說（A02，只有照班別設人數的店）', (tester) async {
    if (!AppConfig.selfSignup) return;
    // 下個月，不會碰到「已經過去的日子」。照日曆算，不照營業日：每月 1 號半夜營業日還在上個月，那樣算的「下個月」示範版已經排了班
    final now = taipeiNow(), next = DateTime(now.year, now.month + 1);
    late String who;
    const cafe = '示範咖啡館';
    final (state, repo) = await openApp(tester, home: (_) => const SizedBox(), before: (repo) async {
      final d = await repo.shiftMonth('xc', next);
      final code = d.options!.codes.firstWhere((c) => ShiftSpan.parse(c.span) != null && !ShiftSpan.parse(c.span)!.split);
      final span = ShiftSpan.parse(code.span)!;
      final half = '${ShiftSpan.hm(span.start)}-${ShiftSpan.hm(span.end - 120)}'; // 少兩小時
      who = d.people.firstWhere((p) => p.active && !p.isFull).id;
      for (final p in d.people) {
        for (final day in [8, 9]) {
          await repo.setShift('xc', p.id, DateTime(next.year, next.month, day), p.id == who ? (day == 8 ? half : code.mark) : null);
        }
      }
      await repo.saveShiftStaffing('xc', {for (var w = 1; w <= 7; w++) w: StaffingNeed.byMarks({code.mark: 1})});
    });
    rememberScheduleMonth('xc', next);
    tester.view.physicalSize = const Size(390 * 3, 4000 * 3); // 整頁一次看到
    final m = Membership(storeId: 'xc', storeName: cafe, role: Role.owner, displayName: '示範');
    await tester.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(StorePalette.gold), home: Scaffold(body: ScheduleScreen(membership: m)))));
    await settle(tester);
    final week = find.textContaining(RegExp('^${next.month}/\\d+–'));
    for (var i = 0; i < week.evaluate().length && find.byKey(const Key('schedule-partial')).evaluate().isEmpty; i++) {
      await tester.tap(week.at(i));
      await settle(tester, 2);
    }
    final note = tester.widget<Text>(find.descendant(of: find.byKey(const Key('schedule-partial')), matching: find.byType(Text))).data!;
    expect(note, matches(RegExp('^人數夠，但有一段時間少人：${next.month}/8（.）\\d\\d:\\d\\d–\\d\\d:\\d\\d 少 1 人\$')), reason: '只有 8 號，9 號排滿');
    await tester.tap(find.byKey(const Key('schedule-publish')));
    await settle(tester);
    expect(tester.widget<Text>(find.byKey(const Key('publish-partial'))).data, '有 1 天人數夠，但有一段時間少人：');
  });
}
