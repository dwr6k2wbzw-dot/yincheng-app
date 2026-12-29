import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../config.dart';
import '../services/load_timing.dart';
import '../data/breakeven_auto.dart';
import '../data/sales_tax.dart';
import '../data/month_compare.dart';
import '../data/member_perms.dart';
import '../data/mid_month.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/month_books.dart';
import '../data/month_lock.dart';
import '../data/pl_statement.dart';
import '../data/store_features.dart';
import '../data/repository.dart';
import '../data/weekday_compare.dart';
import '../later.dart' as later;
import '../theme.dart';
import '../widgets/follow_biz_day.dart';
import '../widgets/stale_dialog.dart';
import '../widgets/number_field.dart';
import '../widgets/read_only.dart';
import '../widgets/pos_month_stats.dart';
import '../widgets/retry_online.dart';
import '../widgets/breakeven_chart.dart';
import '../widgets/dot_leader.dart';
import '../widgets/from_month.dart';
import '../widgets/common.dart';
import '../widgets/content_width_limit.dart';
// 匯出損益表用的 Excel 工具很大：按「匯出」時才下載（老闆 2026-10-16：加快打開速度）
import '../services/pl_export.dart' as pl;
import '../widgets/revenue_mix.dart';
import 'support_start_card.dart';
import 'pos_screen.dart';
import 'reservations_screen.dart';
import '../widgets/unsaved_guard.dart';

/// 營運總覽（PRD 畫面 01）。老闆／店長看營收與成本；員工版只顯示零用金與快速操作（營收由資料庫權限隱藏）。
class DashboardScreen extends StatefulWidget {
  const DashboardScreen(
      {super.key, required this.membership, this.expensesMonth, this.showProfit, this.showReservations = true, this.showCosts = true});
  final Membership membership;
  /// 老闆調過開關的人（ops 0275）：「帳務」打開了就看得到本月損益、可以匯出（null＝照身分：老闆才有）
  final bool? showProfit;
  /// 老闆調過開關的人：「訂位」關掉了，總覽也不放訂位卡片（點了會進訂位頁）
  final bool showReservations;

  /// 看不看得到進貨：看不到的人讀回來是空的，原本寫「本月沒有算進成本的進貨」，其實有（A-12）
  final bool showCosts;
  /// 只顯示這個月的「其他支出明細」（兩家店的帳務分頁用，老闆 2026-12-08：總覽最下面的其他支出明細搬到帳務）。
  /// 編輯的視窗、資料都跟總覽同一套；改了會叫總覽重讀
  final DateTime? expensesMonth;
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

/// 一個月的數字：算法在 data/month_books.dart（年度報表用同一套，兩邊才不會不一樣）
typedef _DashboardData = MonthBooks;

extension on _DashboardData {
  /// 本月累計 vs 上月累計。累計線含活動收入（跟卡片上的本月營收、打平、營業額目標同一口徑，審查 P2）；
  /// 較上月同星期只看每日營收：本月 1～N 日 ÷ 上個月同樣星期組合的平均（N＝本月最後有每日營收的那天；
  /// 掌櫃功能測試 #7，原本照日期比，週五六數量不同會誤導；[sameWeekdayDelta]）
  _Trend trend() {
    final dim = DateTime(month.year, month.month + 1, 0).day;
    final prevMonth = DateTime(month.year, month.month - 1);
    final prevDim = DateTime(prevMonth.year, prevMonth.month + 1, 0).day;
    final cur = List<double>.filled(dim, 0), prev = List<double>.filled(prevDim, 0);
    final curDaily = List<double>.filled(dim, 0), prevDaily = List<double>.filled(prevDim, 0);
    var lastDay = 0, lastDaily = 0;
    for (final r in days) {
      if (r.date.year == month.year && r.date.month == month.month) {
        cur[r.date.day - 1] += r.revenue;
        if (r.revenue != 0 && r.date.day > lastDay) lastDay = r.date.day;
        if (!r.event) {
          curDaily[r.date.day - 1] += r.revenue;
          if (r.revenue != 0 && r.date.day > lastDaily) lastDaily = r.date.day;
        }
      } else if (r.date.year == prevMonth.year && r.date.month == prevMonth.month) {
        prev[r.date.day - 1] += r.revenue;
        if (!r.event) prevDaily[r.date.day - 1] += r.revenue;
      }
    }
    if (lastDay == 0) return _Trend(const [], const [], dim, null);
    List<double> cum(List<double> v, int n) {
      var t = 0.0;
      return [for (var i = 0; i < n; i++) t += v[i]];
    }
    final c = cum(cur, lastDay);
    final p = cum(prev, prevDim);
    final delta = sameWeekdayDelta(month: month, curDaily: curDaily, lastDay: lastDaily, prevDaily: prevDaily);
    return _Trend(c, p, dim, delta);
  }
}

class _DashboardScreenState extends State<DashboardScreen> with FollowBizDay {
  late Future<_DashboardData> _future;
  // 營業日的這個月（不用手機時區）：每月 1 號半夜還在上個月最後一天的班，換日以後才換月，
  // 跟營收、班表、訂位一樣（程式碼檢查 2026-12-25 第 4 件：原本半夜 12 點就跳到新的月份、營業額 0 元）
  DateTime _month = bizMonth();

  bool _started = false;
  bool _visible = true;
  bool _changed = false; // 不在畫面上的時候有人改了營收、進貨：回到總覽再重讀
  _DashboardData? _last; // 畫面上正在顯示的資料（重讀時先照舊顯示，不閃轉圈）

  bool get _expensesOnly => widget.expensesMonth != null;

  @override
  void initState() {
    super.initState();
    // 帳務分頁裡的支出明細也要聽：改了刷卡，手續費那一行跟著換（實測 2026-12-30 B05：總覽 8,135、帳務停在 8,108）
    overviewDataChanged.addListener(_onDataChanged);
    if (_expensesOnly) {
      _month = DateTime(widget.expensesMonth!.year, widget.expensesMonth!.month);
      ledgerExpensesRequest.addListener(_showHere);
      return;
    }
    overviewScrollTop.addListener(_scrollToTop);
  }

  /// 從總覽點「其他支出明細」過來：這一段讀好、帳務在畫面上了，捲到這裡（不然停在最上面的薪資，要自己找）
  void _showHere() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final want = ledgerExpensesRequest.value;
        if (!mounted || want == null || _last == null || !_visible || !isMonthOf(_month, want)) return;
        ledgerExpensesRequest.value = null;
        Scrollable.ensureVisible(context, duration: AppMotion.fast, curve: AppMotion.curve);
      });

  @override
  void dispose() {
    overviewDataChanged.removeListener(_onDataChanged);
    overviewScrollTop.removeListener(_scrollToTop);
    ledgerExpensesRequest.removeListener(_showHere);
    _scroll.dispose();
    super.dispose();
  }

  // App 開著過了換日：停在這個月的換到新的月份，同一個月就安靜重讀；自己切到別的月份看的不動
  @override
  void onBizDayChanged(DateTime was, DateTime now) {
    if (_expensesOnly || !_started || !isMonthOf(_month, was)) return;
    final moved = !isMonthOf(_month, now);
    _month = DateTime(now.year, now.month);
    _reload(keep: !moved);
  }

  final _scroll = ScrollController();
  void _scrollToTop() {
    if (_scroll.hasClients && _scroll.offset > 0) {
      _scroll.animateTo(0, duration: AppMotion.fast, curve: AppMotion.curve);
    }
  }

  // 營收、進貨存好之後（lib/data/data_changes.dart）：總覽在畫面上就馬上重讀，不在就等切回來
  // （原本只有第一次打開、下拉、改月份才讀；試用報告 2026-12-02「自己登記的沒進總覽」）
  void _onDataChanged() {
    if (!mounted || !_started || _telling) return;
    if (_visible) {
      _reload(keep: true, tell: false);
    } else {
      _changed = true;
    }
  }

  /// 看得到全店營收、成本率（ops 0209：公版的正職要老闆打開；兩家店的正職照舊看得到）
  bool get _money => AppScope.of(context).canSeeMoney(widget.membership, area: 'revenue');
  bool? _moneyLoaded; // 這份資料是照哪一種讀的；開關問到之後不一樣就重讀

  // 老闆幫這個人打開／關掉帳務：損益要的那幾份（房租、薪資、支出）重讀，不然會當成 0（Codex 2026-12-16）
  @override
  void didUpdateWidget(covariant DashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_started && (oldWidget.showProfit != widget.showProfit || oldWidget.membership.role != widget.membership.role)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reload(keep: false);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started && _moneyLoaded != null && _moneyLoaded != _money) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reload(keep: false);
      });
    }
    final visible = TickerMode.valuesOf(context).enabled;
    if (_started && visible && !_visible && _changed) {
      _changed = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reload(keep: true, tell: false);
      });
    }
    _visible = visible;
    if (_expensesOnly && visible) _showHere();
    if (_started) return;
    _started = true;
    _initial = _peek();
    _future = _load();
  }

  /// 手機裡存的上次資料（打開先顯示，背景再更新；老闆 2026-10-16）。缺任何一塊就不用（避免損益算錯）。
  _DashboardData? _initial;
  _DashboardData? _peek() {
    if (_expensesOnly) return null;
    final repo = AppScope.of(context).repo;
    final id = widget.membership.storeId;
    final d = _DashboardData()..month = _month;
    if (widget.membership.isPartTime) return d;
    if (!_money) {
      final p = repo.peekPettyCashBalance(id);
      if (p == null) return null;
      d.petty = p.$1;
      return d;
    }
    final s = repo.peekMonthlySummary(id, _month);
    final lines = repo.peekRevenueLines(id);
    if (s == null || lines == null) return null;
    d.summary = s;
    d.lineSet = lines;
    d.days = repo.peekDailyRevenueBetween(id, DateTime(_month.year, _month.month - 1, 1), DateTime(_month.year, _month.month + 1, 0),
            withEvents: true) ??
        const <DailyRevenue>[];
    d.prev = [for (var i = 1; i <= 3; i++) repo.peekMonthlySummary(id, DateTime(_month.year, _month.month - i))];
    if (widget.membership.isManager) d.lines = repo.peekBreakevenLines(id);
    if (_isOwner) {
      final fixed = repo.peekFixedCosts(id, _month);
      final items = repo.peekExpenseItems(id, _month);
      final recurring = repo.peekRecurringExpenseItems(id);
      final rate = repo.peekCardFeeRate(id);
      final rentBar = repo.peekRentBarRate(id);
      if (fixed == null || items == null || recurring == null || rate == null || rentBar == null) return null;
      d.rentBar = rentBar.$1;
      d.fixed = fixed;
      // 這個月沒填租金、會沿用之前的：上次讀到的沿用金額也要有，不然先看到的損益會少扣房租（GPT CR-AC-36）
      if (_carryRent && fixed.rent == null) {
        final latest = repo.peekLatestRent(id, _month);
        if (latest == null) return null;
        d.carryRent(latest.$1);
      }
      d.items = items;
      d.recurring = recurring;
      d.cardFeeRate = rate;
      d.payrollEst = repo.peekPayrollEstimate(id, _month);
      d.payrollHidden = _payrollHidden;
      if (AppConfig.selfSignup) d.employerIns = repo.peekEmployerInsMonth(id, _month);
      // 公版：這個月自己的刷卡費率、課稅方式（ops 0288）沒記下來就不先畫，免得用現在的費率算錯舊月份（Codex P2）
      if (AppConfig.selfSignup) {
        final ms = repo.peekPlMonthSettings(id, _month);
        if (ms == null) return null;
        d.applyMonthSettings(ms);
      }
    }
    return d;
  }

  Future<_DashboardData> _load() async {
    _moneyLoaded = _money;
    final repo = AppScope.of(context).repo;
    final id = widget.membership.storeId;
    final d = _DashboardData()..month = _month;
    if (widget.membership.isPartTime) return d; // 兼職只看交接、提醒
    if (!_money) d.petty = await repo.pettyCashBalance(id);
    if (_money) {
      // 打平、目標線（ops 0206）：讀不到（資料庫還沒更新）就不畫
      final linesF = widget.membership.isManager
          ? repo.breakevenLines(id).then<BreakevenLines?>((v) => v, onError: (_) => null)
          : Future<BreakevenLines?>.value(null);
      // 差額待核對的日子（ops 0197，只有公版）：讀不到就不顯示提醒條
      final gapF = AppConfig.selfSignup
          ? repo.revenueGapPendingDays(id).then<List<DateTime>>((v) => v, onError: (_) => const <DateTime>[])
          : Future<List<DateTime>>.value(const []);
      // 這個月的刷卡費率、課稅方式、進項（ops 0288，公版老闆）：讀不到照現在的設定算
      final m0 = DateTime(_month.year, _month.month);
      final monthSetF = AppConfig.selfSignup && _isOwner
          ? repo.plMonthSettings(id, [m0]).then<Map<DateTime, PlMonthSettings>?>((v) => v, onError: (_) => null)
          : Future<Map<DateTime, PlMonthSettings>?>.value(null);
      // 勞健保・勞退公司負擔（公版）：讀不到就提醒損益可能不完整。
      final insF = _isOwner && AppConfig.selfSignup
          ? repo.employerInsMonth(id, _month).then<EmployerInsMonth?>((v) => v, onError: (_) => null)
          : Future<EmployerInsMonth?>.value(null);
      // 全部同時查（原本老闆要一個等一個查 5 次）
      var payrollHidden = false;
      final r = await Future.wait<dynamic>([
        // 本月＋前 3 個月（上個月／近 3 個月平均用）一次查：原本每個月各查兩次、一共 8 個請求，現在 2 個
        repo.monthlySummaries(id, [for (var i = 0; i <= 3; i++) DateTime(_month.year, _month.month - i)]),
        // 趨勢線用；讀不到不影響總覽
        repo
            .dailyRevenueBetween(id, DateTime(_month.year, _month.month - 1, 1), DateTime(_month.year, _month.month + 1, 0),
                withEvents: true)
            .then<List<DailyRevenue>>((v) => v, onError: (_) => const <DailyRevenue>[]),
        // 收款方式、營收分類（ops 0185，公版；隱城、小城外那一份是空的、不送請求）
        repo.revenueLines(id),
        if (_isOwner) ...[
          repo.fixedCosts(id, _month),
          repo.expenseItems(id, _month),
          repo.recurringExpenseItems(id),
          repo.cardFeeRate(id),
          // 薪資預估：讀不到（例如資料庫還沒更新）就當沒有，人事基底照舊
          repo.payrollEstimate(id, _month).then<PayrollEstimate?>((v) => v, onError: (Object e) {
            payrollHidden = isDenied(e);
            return null;
          }),
          // 會計科目、損益表抬頭（ops 0142）：讀不到就用舊格式
          repo.plAccounts(id).then<List<PlAccount>>((v) => v, onError: (_) => const <PlAccount>[]),
          repo.plTitle(id).then<String?>((v) => v, onError: (_) => null),
          // 租金基底照酒吧營收自動算（ops 0173）：讀不到（資料庫還沒更新）就照手填
          repo.rentBarRate(id).then<(double, DateTime)?>((v) => v, onError: (_) => null),
          // 營業稅預估（ops 0195，只在公版）
          if (AppConfig.selfSignup) repo.salesTaxMode(id).then<SalesTaxMode?>((v) => v, onError: (_) => null),
          // 最近填的租金（這個月沒填就沿用，一直沿用到改為止，跟待匯款一樣；老闆 2026-12-13）
          if (_carryRent)
            repo.latestRent(id, _month).then<(double, DateTime)?>((v) => v, onError: (_) => null),
        ],
      ]);
      final months = r[0] as List<MonthlySummary>;
      d.summary = months.first;
      d.days = r[1] as List<DailyRevenue>;
      d.lineSet = r[2] as RevenueLineSet;
      d.prev = months.sublist(1);
      d.lines = await linesF;
      d.gapDays = await gapF;
      d.employerIns = await insF;
      if (_isOwner) {
        d.fixed = r[3] as FixedCosts;
        d.items = r[4] as List<ExpenseItem>;
        d.recurring = r[5] as List<RecurringExpenseItem>;
        d.cardFeeRate = r[6] as double;
        d.payrollEst = r[7] as PayrollEstimate?;
        d.payrollHidden = _payrollHidden = payrollHidden;
        d.accounts = r[8] as List<PlAccount>;
        d.plTitle = r[9] as String?;
        d.rentBar = r[10] as (double, DateTime)?;
        if (AppConfig.selfSignup) d.taxMode = r[11] as SalesTaxMode?;
        d.applyMonthSettings((await monthSetF)?[m0]);
        d.carryRent(_carryRent ? r[AppConfig.selfSignup ? 12 : 11] as (double, DateTime)? : null);
      }
      // 打平沒手填＝自動算（ops 0207）；手填的時候不多查，打開設定視窗才算。
      // 前幾個月沒記到的租金、人事，先用這個月已經填的（掌櫃功能測試 #5）
      if (_isOwner) {
        _fbRent = d.rentAuto ? null : d.fixed.rent;
        _fbPayroll = d.fixed.payroll;
      }
      // 看不到薪資的人算不出打平，不要跟他說「還沒填薪水」
      if (_isOwner && !d.payrollHidden && d.lines != null && d.lines!.breakeven == null) {
        d.autoBreakeven = await _loadAutoBreakeven().then<BreakevenAuto?>((v) => v, onError: (Object e) {
          if (e is BreakevenAutoUnavailable && e.reason.startsWith('還沒填')) d.breakevenWhyNot = e.reason;
          return null;
        });
      }
    }
    markLoad('總覽資料');
    return d;
  }

  /// 打平自動算（ops 0207，老闆 2026-12-06）：營業日這個月之前 3 個完整月份，照總覽本月損益同一套數字。
  /// 只有老闆（支出、固定成本都只有老闆讀得到）。算不出來丟 [BreakevenAutoUnavailable]（設定視窗寫原因），總覽就不畫線
  /// 這個月已經填的租金、人事（讀總覽時記下來）：前幾個月沒記到的先用它算打平（掌櫃功能測試 #5）
  double? _fbRent, _fbPayroll;

  /// 上次讀的時候，薪資沒有開放給這個人看（先畫手機裡存的那一份也照這個寫，不會先閃一下「尚未輸入」）
  bool _payrollHidden = false;

  /// 損益的租金沿用最近填的（公版一直都有；隱城跟待匯款一起，小城外不用）
  bool get _carryRent => carriesRent(widget.membership.storeId);
  Future<BreakevenAuto> _loadAutoBreakeven() async {
    final repo = AppScope.of(context).repo;
    final id = widget.membership.storeId;
    final months = breakevenWindow(bizToday());
    try {
      final r = await Future.wait<dynamic>([
        repo.monthlySummaries(id, months),
        repo.recurringExpenseItems(id),
        repo.cardFeeRate(id),
        repo.rentBarRate(id).then<(double, DateTime)?>((v) => v, onError: (_) => null),
        // 第一個月之前那個月：兩個月繳一次、營業稅的另一半攤進來
        repo.expenseItems(id, DateTime(months.first.year, months.first.month - 1)),
        for (final m in months) ...[
          repo.fixedCosts(id, m),
          repo.expenseItems(id, m),
          repo.payrollEstimate(id, m).then<PayrollEstimate?>((v) => v, onError: (_) => null),
        ],
        // 勞健保・勞退公司負擔（ops 0287，公版）：算固定成本
        for (final m in months)
          AppConfig.selfSignup
              ? repo.employerInsMonth(id, m).then<EmployerInsMonth?>((v) => v, onError: (_) => null)
              : Future<EmployerInsMonth?>.value(null),
        // 每個月照那個月的刷卡費率（ops 0288，公版）；讀不到＝照現在的費率
        if (AppConfig.selfSignup)
          repo.plMonthSettings(id, months).then<Map<DateTime, PlMonthSettings>?>((v) => v, onError: (_) => null),
      ]);
      // 那個月沒填租金：沿用那個月以前最近填的（跟那個月的損益一樣），不是拿現在的租金去算（GPT CR-AC-44）
      final rents = await Future.wait([
        for (final m in months)
          _carryRent
              ? repo.latestRent(id, m).then<(double, DateTime)?>((v) => v, onError: (_) => null)
              : Future<(double, DateTime)?>.value(null),
      ]);
      final monthSet = AppConfig.selfSignup ? r[5 + months.length * 4] as Map<DateTime, PlMonthSettings>? : null;
      // 資料庫還沒有「打平怎麼算」（ops 0207）：標記存不進去，不自動算（審查 P2）
      if (!repo.breakevenKindReady) throw const BreakevenAutoUnavailable('資料庫還沒更新，暫時不能自動算');
      final sums = r[0] as List<MonthlySummary>;
      final window = <BreakevenMonth>[];
      for (var i = 0; i < months.length; i++) {
        // 每個月借用總覽的算法（租金基底、人事基底、刷卡手續費），跟本月損益同一套
        final m = _DashboardData()
          ..month = months[i]
          ..summary = sums[i]
          ..recurring = r[1] as List<RecurringExpenseItem>
          ..cardFeeRate = r[2] as double
          ..rentBar = r[3] as (double, DateTime)?
          ..fixed = r[5 + i * 3] as FixedCosts
          ..items = r[6 + i * 3] as List<ExpenseItem>
          ..payrollEst = r[7 + i * 3] as PayrollEstimate?
          ..employerIns = r[5 + months.length * 3 + i] as EmployerInsMonth?
          ..carryRent(rents[i]);
        final ms = monthSet?[DateTime(months[i].year, months[i].month)];
        if (ms != null) m.cardFeeRate = ms.cardFeeRate;
        final s = sums[i];
        // 舊版手填的「刷卡手續費」明細：跟自動的一樣算變動，只算一次（審查 P2）
        final est = m.payrollEst;
        window.add(BreakevenMonth(
          month: months[i],
          revenue: s.revenue,
          purchaseCost: s.purchaseCost,
          miscCost: s.miscCost,
          // 外送抽成跟刷卡手續費一樣跟著營收變（ops 0237）
          cardFee: (m.hasManualCardFee ? m.items.where(isManualCardFee).fold(0.0, (a, e) => a + e.amount) : m.cardFee(s)) + m.deliveryFee(s),
          autoRent: m.rentAuto ? (m.rentBase ?? 0) : 0,
          fixedRent: m.rentAuto ? null : m.rentBase,
          // 薪資預估裡一個算得到的人都沒有＝沒有人事資料，不當成 0 元（審查 P2）
          payroll: m.payrollAuto && !est!.published && est.counted.isEmpty ? null : m.payrollBase,
          payrollPartial: m.payrollAutoNote != null,
          recurring: m.recurring.fold(0.0, (a, e) => a + e.amountFor(months[i])),
          rentInItems: m.recurring.any((e) => isRentLike(e.category, e.name) && e.amountFor(months[i]) > 0) ||
              m.items.any((e) => isRentLike(e.category, e.name)),
          payrollInItems: m.recurring.any((e) => isPayrollLike(e.category, e.name) && e.amountFor(months[i]) > 0) ||
              m.items.any((e) => isPayrollLike(e.category, e.name)),
          items: [for (final e in [...m.items, ...m.autoItems]) if (!isManualCardFee(e)) e],
        ));
      }
      final a = breakevenAuto(window,
          priorItems: r[4] as List<ExpenseItem>, fallbackRent: _fbRent, fallbackPayroll: _fbPayroll);
      if (a == null) {
        throw BreakevenAutoUnavailable(breakevenAutoWhyNot(window, fallbackRent: _fbRent, fallbackPayroll: _fbPayroll));
      }
      return a;
    } on BreakevenAutoUnavailable {
      rethrow;
    } catch (_) {
      throw const BreakevenAutoUnavailable('現在讀不到近幾個月的資料，晚點再打開看看');
    }
  }

  int _gen = 0; // 每次重新整理加 1，讓訂位卡片跟著重讀
  /// [keep]：先照舊顯示畫面上的資料，讀好再換（切回總覽時用）
  /// [tell]＝帳務分頁裡改了支出明細：總覽的損益也要跟著重讀。是別人改了、自己只是跟著重讀的不用再發（會一直互相叫）
  void _reload({bool keep = false, bool tell = true}) {
    setState(() {
      _gen++;
      _initial = (keep ? _last : null) ?? _peek();
      _future = _load();
    });
    if (!_expensesOnly || !tell) return;
    _telling = true;
    markOverviewDataChanged();
    _telling = false;
  }

  bool _telling = false; // 這一次「資料改了」是自己發的

  /// 存完租金重讀：畫面先照舊、停在原本的位置（第四份報告 Q21：存了捲回最上面，看不到剛改的損益）
  void _reloadInPlace() {
    final off = _scroll.hasClients ? _scroll.offset : null;
    _reload(keep: true);
    if (off == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(off.clamp(0.0, _scroll.position.maxScrollExtent));
    });
  }

  bool get _isOwner => widget.showProfit ?? widget.membership.role == Role.owner;

  /// 這個月鎖起來了：先講，不讓人填完才被擋下來（第 6 批 C-15）。資料庫本來就會擋，讀不到就照舊打開
  Future<bool> _locked(DateTime month) async {
    if (_readOnly()) return true;
    final repo = AppScope.of(context).repo, sid = widget.membership.storeId;
    final locks = await repo.monthLocks(sid).then<Map<DateTime, MonthLock>?>((v) => v, onError: (_) => repo.peekMonthLocks(sid));
    if (locks == null || !locks.containsKey(DateTime(month.year, month.month))) return false;
    if (mounted) showMessage(context, monthLockedText(month), error: true);
    return true;
  }

  /// 公版只能看的時候（試用到期）：先講，不讓人填完按儲存才說不能存（測試報告 A-25）
  bool _readOnly() {
    if (!storeReadOnly(context)) return false;
    showReadOnlyNotice(context);
    return true;
  }

  Future<void> _editFixed(DateTime month, String category, String label, double? current) async {
    if (await _locked(month) || !mounted) return;
    final ctrl = TextEditingController(text: current == null ? '' : current.round().toString());
    // 沒填就按儲存：留在視窗裡說原因（試用報告 2026-12-04：按了像沒反應）
    String? err;
    final v = await showDialog<double>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text('${DateFormat('M 月', 'zh_TW').format(month)}$label'),
          content: NumberField.money(
            controller: ctrl,
            autofocus: true,
            grouping: false,
            onChanged: (_) => err == null ? null : set(() => err = null),
            decoration: InputDecoration(prefixText: '\$ ', labelText: '金額（元）', errorText: err),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(
                onPressed: () {
                  final n = double.tryParse(ctrl.text.trim());
                  if (n == null) return set(() => err = '請填金額（沒有就填 0）');
                  Navigator.pop(c, amountOf(ctrl.text, current));
                },
                child: const Text('儲存')),
          ],
        ),
      ),
    );
    if (v == null || !mounted) return;
    try {
      await AppScope.of(context).repo.saveFixedCost(widget.membership.storeId, month, category, v);
      if (mounted) showMessage(context, '已儲存$label');
      _reloadInPlace();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 營業額目標只給這家店的老闆、店長看，而且要這次打開已經向資料庫確認過身分；
  /// 先用手機裡的店家清單進來、還沒確認時不顯示（複審 2026-12-06 P2）
  bool _linesAllowed(AppState app) {
    final m = app.current;
    return app.rolesConfirmed && m != null && m.storeId == widget.membership.storeId && m.isManager;
  }

  /// 打平只給這家店的老闆（老闆 2026-12-06 20:08）：店長、員工看不到打平線、打平金額，設定視窗也沒有打平欄
  bool _breakevenAllowed(AppState app) => _linesAllowed(app) && app.current!.role == Role.owner;

  /// 照目前的角色把看不到的拿掉：員工全部拿掉，店長只留營業額目標。資料庫也不回打平給店長（ops 0206），
  /// 這裡再擋一次，同一台裝置先登老闆再換店長時，留著的舊資料也不會露出打平
  BreakevenLines? _visibleLines(AppState app, BreakevenLines? l) {
    if (l == null || !_linesAllowed(app)) return null;
    return _breakevenAllowed(app) ? l : (breakeven: null, target: l.target);
  }

  /// 打平、營業額目標（ops 0206）：老闆填兩個、店長只填營業額目標，每個月都用同一組；空白＝不畫那條線。
  /// [targetOnly]＝點圖上的營業額目標線進來（老闆 2026-12-06 20:16）：老闆、店長都只有目標欄。
  /// 只有目標欄時只存目標（ops 0206 breakeven_target_set），打平不碰；老闆的目標由資料庫照當下的打平擋，
  /// 不拿打開視窗時的舊打平擋、也不把舊打平送回去（審查 2026-12-06 P2）
  /// 打平留白＝自動算（ops 0207）：視窗裡寫出自動算的數字和算法，有手填時可以按「改用自動」清掉；[auto]＝總覽已經算好的
  Future<void> _editBreakeven(BreakevenLines cur, {bool targetOnly = false, BreakevenAuto? auto}) async {
    if (_readOnly()) return;
    // 打開前先向資料庫確認身分：這次確認不到（沒網路）或在別台裝置被降成員工，就不打開（複審 2026-12-06 P2）
    final app = AppScope.of(context);
    final ok = await app.refreshRoles();
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('現在確認不到你的身分，請連上網路後再試一次')));
      return;
    }
    if (!_linesAllowed(app)) return;
    // 打開時是不是老闆：老闆才有打平欄；視窗開著時從老闆降成店長也直接關掉
    final owner = _breakevenAllowed(app);
    final withBreakeven = owner && !targetOnly;
    // 手填的時候總覽沒算，打開視窗才算
    final autoF = withBreakeven ? (auto != null ? Future.value(auto) : _loadAutoBreakeven()) : null;
    autoF?.ignore(); // 算不出來的原因由下面的說明顯示，不要變成沒人接的錯誤
    String text(double? v) => v == null ? '' : money.format(v.round());
    const sign = AppConfig.selfSignup ? '\$ ' : 'NT\$ ';
    final be = TextEditingController(text: text(cur.breakeven)), tg = TextEditingController(text: text(cur.target));
    String? beErr, tgErr;
    // 打平沒手填時跟自動算的比：目標比打平低先問一句，再按一次才存（第 5 批 C-30；自動算的只是估計，不硬擋）
    BreakevenAuto? autoNow = owner ? auto : null;
    autoF?.then<void>((v) => autoNow = v, onError: (_) {}); // 要寫 void：不寫的話算不出來時會多丟一個錯誤
    double? lowAsked;
    // stored：只改目標已經存進資料庫（視窗不管怎麼關，總覽都要重新讀）
    var closing = false, saving = false, stored = false;
    Future<void>? pending; // 正在送出的「只改目標」
    final v = await showDialog<BreakevenLines>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          // 視窗開著時被降成員工、換了店家：直接關掉，不留舊金額（複審 2026-12-06 P2）
          if (!_linesAllowed(AppScope.of(c)) || (owner && !_breakevenAllowed(AppScope.of(c)))) {
            if (!closing) {
              closing = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (c.mounted) Navigator.pop(c);
              });
            }
            return const SizedBox.shrink();
          }
          // 真的留白才是清掉；有字但不是數字（例如只有逗號）＝NaN，下面當成輸入錯誤
          double? parse(TextEditingController t) {
            final raw = t.text.trim();
            return raw.isEmpty ? null : double.tryParse(raw.replaceAll(',', '')) ?? double.nan;
          }
          bool bad(double? v) => v != null && !(v >= 1 && v <= 99999999);
          Future<void> save() async {
            if (saving) return;
            final b = withBreakeven ? parse(be) : null, t = parse(tg);
            beErr = withBreakeven && bad(b) ? '要是 1 到 99,999,999' : null;
            tgErr = bad(t)
                ? '要是 1 到 99,999,999'
                : b != null && t != null && t <= b
                    ? '營業額目標要比打平高'
                    : null;
            if (beErr != null || tgErr != null) return set(() {});
            final autoBe = (withBreakeven ? b : cur.breakeven) == null ? autoNow?.value : null;
            if (t != null && autoBe != null && t <= autoBe && lowAsked != t) {
              lowAsked = t;
              return set(() => tgErr = '比自動算的打平 ${ntd(autoBe)} 還低，做到也是賠錢。還是要存就再按一次「儲存」');
            }
            if (withBreakeven) return Navigator.pop(c, (breakeven: b, target: t));
            // 只改目標：在視窗裡直接存；資料庫擋下來（老闆的目標不比打平高）就留在視窗、把原因寫在欄位下面
            if (!_linesAllowed(AppScope.of(c))) return;
            set(() => saving = true);
            try {
              await (pending = AppScope.of(c).repo.saveBreakevenTarget(widget.membership.storeId, t));
              stored = true;
              // 存的途中視窗被收掉（降權自動關）就不再 pop，免得關到別的畫面（複審 2026-12-06 P2）
              if (c.mounted && ModalRoute.of(c)?.isCurrent == true) Navigator.pop(c, (breakeven: null, target: t));
            } catch (e) {
              if (c.mounted) set(() {
                saving = false;
                tgErr = friendlyError(e);
              });
            }
          }

          // 存的途中不能取消、按返回或點外面關掉：不然目標已經寫進去，圖還停在舊的（複審 2026-12-06 P2）
          return PopScope(
            canPop: !saving,
            child: AlertDialog(
            title: Text(withBreakeven ? '打平・營業額目標' : '營業額目標'),
            // 電腦版內容最寬 400；手機本來就比這窄，不變
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              // 「營業額目標」不拆開；「留白就不畫線。」自己一行（美工、複審 2026-12-06）
              Text(
                  withBreakeven
                      ? '每月營業額做到多少打平、多少達到營\u2060業\u2060額\u2060目\u2060標，每個月共用。\n打平留白＝自動算；營業額目標留白就不畫線。'
                      : '每月營業額要做到多少，每個月共用。\n留白就不畫線。',
                  style: TextStyle(fontSize: AppType.small, color: AppColors.muted, height: 1.5)),
              const SizedBox(height: 12),
              // 打平欄只給老闆；只有目標欄時只存目標，打平不碰
              if (withBreakeven) ...[
                NumberField.money(
                  key: const Key('breakeven-field'),
                  controller: be,
                  onChanged: (_) => set(() => beErr = null), // 也要更新「改用自動」按鈕
                  decoration: InputDecoration(prefixText: sign, labelText: '打平營業額（元／月）', errorText: beErr),
                ),
                const SizedBox(height: 6),
                _autoBreakevenHint(autoF!, manual: be.text.trim().isNotEmpty, onUseAuto: () => set(() {
                      be.clear();
                      beErr = null;
                    })),
                const SizedBox(height: 12),
              ],
              NumberField.money(
                key: const Key('target-field'),
                controller: tg,
                autofocus: targetOnly,
                onChanged: (_) => tgErr == null ? null : set(() => tgErr = null),
                decoration: InputDecoration(prefixText: sign, labelText: '營業額目標（元／月）', errorText: tgErr, errorMaxLines: 3),
              ),
              ]),
            ),
            actions: [
              TextButton(onPressed: saving ? null : () => Navigator.pop(c), child: const Text('取消')),
              FilledButton(onPressed: saving ? null : save, child: const Text('儲存')),
            ],
          ),
          );
        },
      ),
    );
    // 存的途中視窗被自動關掉（身分變了）：等那次送出有結果，存進去了一樣重新讀
    if (pending != null) await pending!.then((_) {}, onError: (_) {});
    if (!mounted) return;
    if (stored) {
      // 只改目標的已經在視窗裡存好了（視窗被自動關掉也一樣重新讀）
      showMessage(context, '已儲存營業額目標', top: true);
      _reload(keep: true);
      return;
    }
    if (v == null || !withBreakeven) return;
    // 送出前再確認一次身分和店家
    if (!_breakevenAllowed(AppScope.of(context))) return;
    try {
      await AppScope.of(context).repo.saveBreakevenLines(widget.membership.storeId, v);
      if (mounted) showMessage(context, '已儲存打平・營業額目標', top: true);
      _reload(keep: true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 設定視窗打平欄下面：自動算出來多少、怎麼算的；有手填時多一個「改用自動」
  Widget _autoBreakevenHint(Future<BreakevenAuto> f, {required bool manual, required VoidCallback onUseAuto}) {
    final st = TextStyle(fontSize: AppType.small, color: AppColors.muted, height: 1.5);
    return FutureBuilder<BreakevenAuto>(
      future: f,
      builder: (c, snap) {
        final a = snap.data;
        final done = snap.connectionState == ConnectionState.done;
        final gaps = a == null ? null : autoBreakevenGaps(a);
        // 美工 2026-12-06：自動算的金額用白字突出，算法、說明灰字，缺資料跟損益「尚未輸入」同一種橘色
        final body = !done
            ? Text('自動算中…', style: st)
            : a == null
                ? Text('留白＝自動算；${snap.error is BreakevenAutoUnavailable ? snap.error : '現在算不出來'}（不畫打平線）', style: st)
                : Text.rich(TextSpan(style: st, children: [
                    TextSpan(
                        text: '自動算：${ntd(a.value)}',
                        style: TextStyle(color: AppColors.text, fontWeight: FontWeight.w600)),
                    if (manual) const TextSpan(text: '（現在用手填的）'),
                    TextSpan(text: '\n${autoBreakevenFormula(a, ntd)}'),
                    const TextSpan(text: '\n一次性支出不算；兩個月繳一次的，一個月算一半\n營業稅算在每賣 100 元花掉的裡面'),
                    if (gaps != null) TextSpan(text: '\n$gaps', style: TextStyle(color: AppColors.warn)),
                  ]));
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          KeyedSubtree(key: const Key('breakeven-auto-hint'), child: body),
          if (manual)
            // 左邊跟上面的說明對齊（美工）
            TextButton(
              key: const Key('breakeven-use-auto'),
              style: TextButton.styleFrom(padding: EdgeInsets.zero, alignment: Alignment.centerLeft),
              onPressed: onUseAuto,
              child: const Text('改用自動'),
            ),
        ]);
      },
    );
  }

  void _shiftMonth(int delta) {
    _month = DateTime(_month.year, _month.month + delta);
    _reload();
  }

  /// 卡片標題的月份：公版看別的月份時寫「11 月」，不再一律寫「本月」（驗收 2026-12-22）；兩家店照舊
  String _monthWord(DateTime m) {
    final now = bizMonth();
    if (!AppConfig.selfSignup || (m.year == now.year && m.month == now.month)) return '本月';
    return '${m.month} 月';
  }

  /// 圖下面改打平、營業額目標的按鈕。公版：金色＋鉛筆，看得出可以按（原本灰色小字像說明；驗收 2026-12-22）
  Widget _targetButton({required VoidCallback onPressed, required String label}) {
    const key = Key('breakeven-edit');
    final style = TextButton.styleFrom(
        foregroundColor: AppConfig.selfSignup ? AppColors.primary : AppColors.muted,
        textStyle: AppFont.base.copyWith(fontSize: AppConfig.selfSignup ? AppType.small : AppType.caption));
    if (!AppConfig.selfSignup) return TextButton(key: key, onPressed: onPressed, style: style, child: Text(label));
    return TextButton.icon(
        key: key, onPressed: onPressed, style: style, icon: const Icon(Icons.edit_outlined, size: 16), label: Text(label));
  }

  @override
  Widget build(BuildContext context) => _expensesOnly ? _expensesOnlyView() : FutureBuilder<_DashboardData>(
        key: ValueKey(_gen), // 換月份／重新整理：重新從上次資料開始
        future: _future,
        initialData: _initial,
        builder: (context, snap) {
          // 讀不到最新資料但有上次的：照樣顯示上次的，最上面提示
          final offline = snap.hasError && _initial != null;
          if (snap.hasError && !offline) return ErrorView(message: friendlyError(snap.error!), onRetry: _reload);
          if (!snap.hasData && !offline) return const Center(child: CircularProgressIndicator());
          final d = offline ? _initial! : snap.data!;
          _last = d;
          final updating = !offline && snap.connectionState != ConnectionState.done;
          return RetryOnline.on(offline ? friendlyError(snap.error!) : null, retry: _reloadInPlace, child: RefreshIndicator(
            onRefresh: () async {
              // 下拉重新整理也重新確認身分（被降成員工就不再顯示打平、目標；複審 2026-12-06 P2）
              unawaited(AppScope.of(context).refreshRoles());
              _reload();
            },
            child: ListView(controller: _scroll, padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
              // 先顯示上次的資料時，最上面一條細線表示正在更新
              if (offline)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('連不上${AppConfig.selfSignup ? '伺服器' : '資料庫'}，先顯示上次的資料（下拉可重試）', style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
                ),
              if (updating)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                    child: LinearProgressIndicator(minHeight: 2, color: AppColors.primary, backgroundColor: AppColors.line),
                  ),
                ),
              // 新手待辦（修改清單 #29）：只有公版、只有老闆；開始使用、開店設定、打卡開始使用合成一份
              if (AppConfig.selfSignup && widget.membership.role == Role.owner)
                later.startTodoCard(key: ValueKey('todo-${widget.membership.storeId}'), membership: widget.membership),
              // 新店前 7 天（收費前第 1 批）：「有問題問小掌櫃」，按「不用了」就收起來
              if (SupportStartCard.applies(widget.membership))
                SupportStartCard(key: ValueKey('support-${widget.membership.storeId}'), membership: widget.membership),
              if (widget.membership.isPartTime) ...[
                // 0065（老闆 2026-10-19）：訂位所有成員都看得到
                if (_showToday) ...[
                  _todayOrdersCard(),
                  const SizedBox(height: 12),
                ],
                Text(
                    AppConfig.selfSignup
                        ? '兼職帳號：可以${AppScope.of(context).isPosMode(widget.membership.storeId) ? '點單、收錢' : '看訂位'}、看班表、交接與提醒。點右上角的「交接」寫交接、打勾提醒。'
                        : '兼職帳號：可以看訂位、班表、交接與提醒。點右上角小鈴鐺左邊的「交接・提醒」圖示寫交接、打勾提醒。',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
              ] else if (_money)
                ..._managerView(d)
              else
                ..._staffView(d),
            ]),
          ));
        },
      );

  /// 今日訂位卡；早餐店、小吃店放點單的換成今日點單卡（ops 0278）
  /// 今日卡：點單模式的店一律有今日點單卡；訂位卡照身分看不看得到訂位（main：showReservations）
  bool get _showToday => AppScope.of(context).isPosMode(widget.membership.storeId) || widget.showReservations;

  Widget _todayOrdersCard({bool compact = false}) => AppScope.of(context).isPosMode(widget.membership.storeId)
      ? PosTodayCard(key: ValueKey('pt-${widget.membership.storeId}-$_gen'), membership: widget.membership)
      : ReservationSummaryCard(key: ValueKey('rs-${widget.membership.storeId}-$_gen'), membership: widget.membership, compact: compact);

  List<Widget> _staffView(_DashboardData d) => [
        if (_showToday) ...[
          _todayOrdersCard(),
          const SizedBox(height: 12),
        ],
        // 公版的正職、開關關著（ops 0209）：照樣能記日結和進貨，只看得到最近的
        if (AppConfig.selfSignup && widget.membership.role == Role.staff) ...[
          _staffShortcuts(),
          const SizedBox(height: 12),
          Text('全店營收、成本率只有老闆、店長看得到。日結看得到昨天和今天，進貨看得到最近 2 天的。',
              key: const Key('staff-money-note'),
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
        ] else
          SectionCard(
            child: Text('這個身分看不到營收與成本分析。\n可以在下方分頁記錄進貨與盤點。',
                key: const Key('staff-money-note'),
                style: TextStyle(color: AppColors.muted, height: 1.5)),
          ),
        const SizedBox(height: 12),
        if (!(AppConfig.selfSignup && widget.membership.role == Role.staff)) // 公版正職開關關著：零用金也看不到（0209）
          StatTile(label: '零用金結餘', value: d.petty == null ? '—' : ntd(d.petty!)),
      ];

  /// 公版正職的常用捷徑：原本這一頁只有一段「你看不到什麼」的說明，下面全空（操作驗收 2026-12-22）。
  /// 照這個人看得到的分頁列；登記營收、新增進貨點了直接打開表單
  Widget _staffShortcuts() {
    final m = widget.membership;
    final state = AppScope.of(context);
    void go(String tab, [String? open]) {
      state.actionRequest.value = open;
      state.tabRequest.value = tab;
    }

    final pos = posStoreOf(context);
    final items = <(String, IconData, String, String, VoidCallback)>[
      if (pos && m.sees('reservations'))
        ('pos', Icons.point_of_sale_outlined, '點單', '按餐點、收錢、看單出餐', () => go('點單')),
      if (m.sees('revenue'))
        pos
            ? ('revenue', Icons.payments_outlined, '打烊點現金', '填抽屜裡點到多少，馬上知道差多少', () => go('營收', 'revenue.new'))
            : ('revenue', Icons.point_of_sale_outlined, '登記營收', '打烊後記今天收了多少', () => go('營收', 'revenue.new')),
      if (m.sees('purchases'))
        ('purchases', Icons.receipt_long_outlined, '新增進貨', '拍送貨單，廠商和金額自動讀', () => go('進貨', 'purchases.new')),
      if (m.sees('stock')) ('stock', Icons.inventory_2_outlined, '盤點', '看缺什麼、開始盤點', () => go('庫存')),
      if (m.sees('handover'))
        ('handover', Icons.checklist_outlined, '寫交接', '留話給下一班、打勾提醒',
            () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => later.handoverScreen(membership: m)))),
      if (StoreFeatures.ofStore(m.storeId).schedule && m.sees('schedule'))
        ('schedule', Icons.calendar_month_outlined, '看班表', '自己的班、填想休的日子', () => go('班表')),
    ];
    return SectionCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(children: [
        for (final (i, (id, icon, title, sub, onTap)) in items.indexed) ...[
          if (i > 0) Divider(height: 1, indent: 52, endIndent: 16, color: AppColors.line),
          Material(
            type: MaterialType.transparency,
            child: ListTile(
              key: Key('staff-go-$id'),
              leading: Icon(icon, color: AppColors.primary),
              title: Text(title, style: const TextStyle(fontWeight: AppFont.label)),
              subtitle: Text(sub, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              trailing: Icon(Icons.chevron_right, color: AppColors.muted),
              onTap: onTap,
            ),
          ),
        ],
      ]),
    );
  }

  List<Widget> _managerView(_DashboardData d) {
    final s = d.summary!;
    final multi = isMultiLineStore(widget.membership.storeId);
    final lineAmounts = s.lineAmounts ?? const <String, double>{};
    final useLines = d.lineSet.inUse && s.lineAmounts != null;
    final parts0 = useLines
        ? lineParts(d.lineSet, lineAmounts)
        : revenueParts(widget.membership.storeId,
            drinks: s.drinksRevenue, food: s.foodRevenue, project: s.projectAmount,
            coffee: s.coffeeRevenue, ramen: s.ramenRevenue, deposit: s.deposit);
    // 公版：沒分到類的營收列成「未分類」，占比才對（GPT63U #05）；兩家店照舊
    // 分類金額是退款前的（ops 0288 退款只從營收總額扣）：未分類、占比都照退款前的營收算，退款另外列一行（Codex P2）
    final gross = s.revenue + s.refund;
    final parts = AppConfig.selfSignup && useLines ? withUncategorized(parts0, gross) : parts0;
    // 收款：用自己分類的店照自己的收款方式（這個月有金額的，最多一列三個）
    final payFigures = useLines
        ? [
            for (final l in d.lineSet.shown('pay', lineAmounts))
              if ((lineAmounts[l.id] ?? 0) != 0) (l.name, lineAmounts[l.id]!),
          ]
        : [('現金', s.cash), ('刷卡', s.card), if (!multi) ('訂金', s.deposit)];
    // 成本率兩組的名字照店型（試用報告 2026-12-02：咖啡廳看到「酒水」很怪）；隱城、小城外照舊叫酒水、餐食
    final groups = costGroupNames(StoreFeatures.ofStore(widget.membership.storeId).storeKind);
    // 小城外的客單＝調酒收入 ÷ 來客數（與小城外 Excel 相同）
    final cocktail = s.drinksRevenue + s.foodRevenue + s.projectAmount;
    final avgTicket = multi ? (s.guests > 0 ? cocktail / s.guests : null) : s.avgTicket;
    final gold = AppColors.p.style == DashboardStyle.gold;
    // 雜項：老闆＝進貨雜項＋手動雜項支出＋每月固定雜項＋刷卡手續費（老闆 2026-10-11）；員工看進貨口徑。
    // 公版只算進貨雜項（第四份報告 Q04，老闆 12/7）：電費、刷卡手續費這些費用只出現在本月損益
    final ownerAdd = _isOwner && !AppConfig.selfSignup;
    final miscAmt = s.miscCost + (ownerAdd ? d.ownerMiscAdd(s) : 0);
    final miscRate = s.revenue > 0 ? miscAmt / s.revenue : null;
    final noCost = !s.hasCostRecords && s.revenue > 0 && !(ownerAdd && d.ownerMiscAdd(s) != 0);
    final costNote = (multi
            ? '餐食含咖啡吧、拉麵食材（10 月起）；總進貨含咖啡吧與拉麵；雜項 ÷ 營業收入，不計入總進貨'
            : AppConfig.selfSignup
                ? '${groups.drink}＝${groups.drink}類進貨 ÷ 算在${groups.drink}的營收；${groups.food}也一樣；'
                    '雜項＝雜項類進貨 ÷ 營業收入，不計入總進貨'
                : '雜項＝雜項類進貨（含以前的零用金-其他雜支、酒水副材料-雜項）÷ 營業收入；不計入總進貨') +
        (ownerAdd ? '；老闆另含手動支出、每月固定與刷卡手續費' : (AppConfig.selfSignup ? '；電費、刷卡手續費等費用算在本月損益' : ''));
    final reservation =
        _todayOrdersCard(compact: !gold);
    final trend = d.trend();
    // 打平只給老闆、營業額目標給老闆和店長：照目前的角色決定（降權後，畫面上留著的舊資料也不顯示）
    final app = AppScope.of(context);
    final lines = _visibleLines(app, d.lines);
    final showBreakeven = _breakevenAllowed(app);
    // 打平：手填的優先；沒手填用自動算的（ops 0207，只有老闆）
    final autoBe = showBreakeven && lines != null && lines.breakeven == null ? d.autoBreakeven : null;
    final breakeven = lines?.breakeven ?? autoBe?.value;
    final hasLines = breakeven != null || lines?.target != null;
    // 金額下面：距營業額目標還差／超過（已經結束的月份看整個月；月底用台北時間判斷，手機在國外也一樣）
    // 公版：目標、達成、還差濃縮成一行（unslop 檢查，老闆 2026-12-10），底下不再放目標進度條；兩家店照舊（營收目標跟營業額目標是兩個）
    final gapText = AppConfig.selfSignup
        ? targetSummaryText(revenue: s.revenue, target: lines?.target, monthEnded: isMonthEnded(d.month, bizToday()))
        : targetGapText(
            revenue: s.revenue,
            target: lines?.target,
            monthEnded: isMonthEnded(d.month, bizToday()),
            sign: 'NT\$ ');
    final cmp = _compareSides(d, multi);
    // 公版金額一律用錢字號（客單價原本寫「元」，unslop 檢查 2026-12-10）；兩家店照舊
    final avgText = avgTicket == null ? '—' : (AppConfig.selfSignup ? ntd(avgTicket.round()) : money.format(avgTicket.round()));
    final avgUnit = avgTicket == null || AppConfig.selfSignup ? null : '元';
    final avgSub0 = multi
        ? '酒吧收入 ÷ 來客數'
        : s.dailyAvgTicket != null && s.dailyAvgTicket != s.avgTicket ? '不含活動 ${ntd(s.dailyAvgTicket!)}' : null;
    // 公版：只有幾天有填來客數時寫出來，客單才不會看成整個月平均（GPT63U #05）
    final guestNote = AppConfig.selfSignup && avgTicket != null
        ? guestDaysNote([for (final x in d.days) (date: x.date, revenue: x.revenue, guests: x.guests, event: x.event)], d.month)
        : null;
    final avgSub = avgSub0 == null ? guestNote : (guestNote == null ? avgSub0 : '$avgSub0・$guestNote');

    if (gold) {
      // ── A 沉穩黑金（小城外）──
      final monthRow = Row(children: [
          // 月份列跟進貨、班表同一種寫法（2026-11-10）
          IconButton(tooltip: '上個月', onPressed: () => _shiftMonth(-1), icon: const Icon(Icons.chevron_left)),
          Expanded(
            child: Text(DateFormat('yyyy 年 M 月', 'zh_TW').format(d.month),
                textAlign: TextAlign.center, style: const TextStyle(fontSize: AppType.title)),
          ),
          // 公版停在這個月（跟營收頁一樣）：未來的月份沒有營收，只會看到 $0、目標達成 0%（驗收 2026-12-22）；兩家店照舊
          IconButton(
              tooltip: '下個月',
              onPressed: AppConfig.selfSignup && !d.month.isBefore(bizMonth()) ? null : () => _shiftMonth(1),
              icon: const Icon(Icons.chevron_right)),
        ]);
      final revenueCard = SectionCard(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: _label('${_monthWord(d.month)}營收')),
              // 右上角固定是較上月同星期（原本叫較上月同期），有沒有設目標都一樣（老闆 2026-12-06 21:06「右上角那個保留」）
              if (trend.delta != null) _delta(trend.delta!, suffix: ' 較上月同星期'),
            ]),
            const SizedBox(height: 10),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                // 公版跟其他金額一樣只寫錢字號（試用報告 2026-12-02：NT$、$、沒有符號三種寫法並存）；兩家店照舊
                Text(AppConfig.selfSignup ? '\$ ' : 'NT\$ ', style: TextStyle(fontSize: AppType.title, color: AppColors.primary)),
                Text(money.format(s.revenue),
                    style: const TextStyle(fontSize: AppType.hero, fontWeight: AppFont.hero, letterSpacing: -1.5, fontFeatures: tabular)),
              ]),
            ),
            // 距營業額目標放在金額下面（老闆和店長才有；員工 lines＝null，所以 gapText 也是 null）
            // 往上貼近金額、跟下面圖表多留一點，看得出是屬於金額的那句（美工 2026-12-06：上方縮 6px；手機圖表上方加 8px，跟電腦對齊）
            if (gapText != null)
              Transform.translate(
                offset: const Offset(0, -4),
                child: Text(gapText, style: TextStyle(fontSize: AppType.small, color: AppColors.primary, fontFeatures: tabular)),
              ),
            if (trend.cumulative.isNotEmpty || hasLines) ...[
              SizedBox(
                  height: gapText != null
                      ? (MediaQuery.sizeOf(context).width < 600 ? 18 : 10)
                      : hasLines
                          ? 14
                          : 10),
              BreakevenChart(
                month: d.month,
                cumulative: trend.cumulative,
                prevCumulative: trend.prevCumulative,
                daysInMonth: trend.daysInMonth,
                breakeven: breakeven,
                breakevenAuto: autoBe != null,
                target: lines?.target,
                onTapTarget: lines == null ? null : () => _editBreakeven(lines, targetOnly: true, auto: autoBe),
              ),
            ],
            // 自動算的打平不滿 3 個月、或有月份缺租金／人事：寫在圖下面
            if (autoBe != null && (autoBe.months < 3 || autoBe.missing.isNotEmpty)) ...[
              // 跟上面日期那排多留一點，看得出不是日期的一部分（美工 2026-12-06）
              const SizedBox(height: 12),
              Text(autoBreakevenNote(autoBe)!,
                  key: const Key('breakeven-auto-note'),
                  style: TextStyle(fontSize: AppType.caption, color: AppColors.muted, height: 1.4)),
            ],
            // 房租、薪水還沒填：說缺什麼，不畫「打平 0」（第 5 批 C-18）
            if (autoBe == null && showBreakeven && lines != null && lines.breakeven == null && d.breakevenWhyNot != null) ...[
              const SizedBox(height: 10),
              Text('打平：${d.breakevenWhyNot}',
                  key: const Key('breakeven-why-not'),
                  style: TextStyle(fontSize: AppType.caption, color: AppColors.muted, height: 1.4)),
            ],
            // 有打平、營業額目標線時，線旁已經寫了名稱，不另外放圖例（美工）；沒線時照舊有本月／上月圖例
            if ((trend.cumulative.isNotEmpty && !hasLines) || lines != null) ...[
              const SizedBox(height: 4),
              Row(children: [
                if (trend.cumulative.isNotEmpty && !hasLines) ...[
                  Container(width: 10, height: 2, color: AppColors.primary),
                  const SizedBox(width: 4),
                  Text('本月累計', style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
                  const SizedBox(width: 12),
                  Container(width: 10, height: 2, color: AppColors.muted.withValues(alpha: 0.45)),
                  const SizedBox(width: 4),
                  Text('上月', style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
                ],
                const Spacer(),
                // 這個月還沒有營收也要能設定（審查 P2），所以不放在「有圖才顯示」裡面
                if (lines != null)
                  _targetButton(
                    onPressed: () => _editBreakeven(lines, auto: d.autoBreakeven),
                    label: showBreakeven
                        ? (hasLines ? '打平・營業額目標' : '設定打平・營業額目標')
                        : (hasLines ? '營業額目標' : '設定營業額目標'),
                  ),
              ]),
            ],
            const SizedBox(height: 14),
            Divider(height: 1, color: AppColors.line),
            const SizedBox(height: 14),
            for (final (i, row) in _chunks(payFigures, 3).indexed) ...[
              if (i > 0) const SizedBox(height: 12),
              Row(children: [
                for (final f in row) _figure(f.$1, f.$2),
                for (var k = row.length; k < 3; k++) const Spacer(),
              ]),
            ],
            if (payFigures.isEmpty) Text('這個月還沒有收款紀錄', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 14),
            if (useLines) ...[
              // 用自己分類的店：只列這個月有金額的營收分類，一列三個（分類可能有好幾個）
              for (final (i, row) in _chunks([for (final p in parts) if (p.amount != 0) p], 3).indexed) ...[
                if (i > 0) const SizedBox(height: 12),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final p in row) _amount(p.label, p.amount, p.color),
                  for (var k = row.length; k < 3; k++) const Spacer(),
                ]),
              ],
            ] else
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final p in parts)
                _amount(p.label, p.amount, p.color,
                    // 小城外調酒＝酒水＋餐食，另外列出餐食金額（老闆 2026-11-04）
                    sub: multi && p.label == '酒吧' && s.foodRevenue != 0 ? '含餐食 ${ntd(s.foodRevenue)}' : null),
            ]),
            const SizedBox(height: 10),
            MixBar(parts: parts, height: 4),
            // 退款／折讓（ops 0288，公版）：已經從營收扣掉
            if (AppConfig.selfSignup && s.refund > 0) ...[
              const SizedBox(height: 8),
              Text('已扣退款／折讓 ${ntdLess(s.refund.round())}',
                  key: const Key('rev-refund'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            ],
            if (!(AppConfig.selfSignup && gapText != null)) ...[
              const SizedBox(height: 16),
              _target(s, lines),
            ],
          ]),
        );
      // 公版店家選了不記來客數（ops 0285，收費前報告 操作便利性 1）：不放來客數、客單價
      final noGuests = StoreFeatures.guestsOff(widget.membership.storeId);
      final statRow = // 兩格一樣高（右邊多一行說明時，左邊跟著拉高）
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: StatTile(label: '來客數', value: money.format(s.guests), unit: '人', trailing: cmp.guests)),
            const SizedBox(width: 14),
            Expanded(child: StatTile(label: '客單價', value: avgText, unit: avgUnit, sub: avgSub, trailing: cmp.ticket)),
          ]),
        );
      // 早餐店、飲料店：換成這個月點單幾張、平均一張（老闆 2026-12-22）
      final posStats = noGuests && AppScope.of(context).isPosMode(widget.membership.storeId)
          ? PosMonthStats(key: ValueKey('pm-${widget.membership.storeId}-$_gen'), membership: widget.membership, month: d.month)
          : null;
      final costCard = SectionCard(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
              Expanded(child: _label('進貨成本率')),
              if (!noCost) Text(pct(s.totalCostRate), style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.figure, fontFeatures: tabular)),
            ]),
            if (!noCost) Text('${AppConfig.selfSignup ? '進貨（不含雜項）' : '總進貨'} ${ntd(s.totalCost.round())}', textAlign: TextAlign.right,
                style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
            const SizedBox(height: 12),
            if (noCost)
              Text('本月沒有算進成本的進貨', style: TextStyle(color: AppColors.warn))
            else ...[
              _rateBar(groups.drink, s.drinkCostRate, s.drinkCost, AppColors.primary),
              _rateBar(groups.food, s.foodCostRate, s.foodCost, ramenColor),
              // BIZ-1218 #22：公版這裡只有進貨裡記成雜項的，跟損益、匯出的「雜項合計」不一樣
              _rateBar(AppConfig.selfSignup ? '進貨裡的雜項' : '雜項', miscRate, miscAmt, coffeeColor),
            ],
            const SizedBox(height: 4),
            InfoLine(icon: null, padding: EdgeInsets.zero, text: '怎麼算的', detail: costNote),
          ]),
        );
      final gap = _gapBanner(d);
      // 公版電腦版面（修改清單 #55）：左邊營收與來客，右邊訂位、成本率、損益
      if (isDesktop(context)) {
        return [
          monthRow,
          const SizedBox(height: 6),
          if (gap != null) ...[gap, const SizedBox(height: 14)],
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              flex: 3,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                revenueCard,
                if (!noGuests) ...[const SizedBox(height: 14), statRow] else if (posStats != null) ...[const SizedBox(height: 14), posStats],
              ]),
            ),
            const SizedBox(width: 16),
            Expanded(
              flex: 2,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_showToday) ...[reservation, const SizedBox(height: 14)],
                if (widget.showCosts) costCard,
                if (_isOwner) ...[const SizedBox(height: 14), _profitCard(d, s)],
              ]),
            ),
          ]),
        ];
      }
      return [
        monthRow,
        const SizedBox(height: 6),
        if (gap != null) ...[gap, const SizedBox(height: 14)],
        if (_showToday) ...[reservation, const SizedBox(height: 14)],
        revenueCard,
        const SizedBox(height: 14),
        if (!noGuests) ...[statRow, const SizedBox(height: 14)] else if (posStats != null) posStats,
        if (widget.showCosts) ...[costCard, const SizedBox(height: 14)],
        if (_isOwner) _profitCard(d, s),
      ];
    }

    // ── C 品牌色系（隱城）──
    final profit = _isOwner ? _profitOf(d, s) : null;
    final pal = AppColors.p;
    return [
      const SizedBox(height: 4),
      Container(
        padding: const EdgeInsets.fromLTRB(20, 18, 16, 20),
        decoration: BoxDecoration(color: pal.hero, borderRadius: BorderRadius.circular(AppRadius.lg)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${d.month.year} 年 ${d.month.month} 月營收', style: TextStyle(fontSize: AppType.small, color: pal.heroMuted))),
            _roundArrow(Icons.chevron_left, '上個月', () => _shiftMonth(-1)),
            const SizedBox(width: 6),
            _roundArrow(Icons.chevron_right, '下個月', () => _shiftMonth(1)),
          ]),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(ntd(s.revenue),
                style: TextStyle(fontSize: AppType.hero, fontWeight: AppFont.hero, letterSpacing: -1.5, color: pal.text, fontFeatures: tabular)),
          ),
          if (trend.delta != null) _delta(trend.delta!, suffix: ' 較上月同星期', muted: pal.heroMuted),
          const SizedBox(height: 16),
          _target(s, lines, track: pal.heroTrack, muted: pal.heroMuted),
        ]),
      ),
      const SizedBox(height: 12),
      GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 1.45,
        children: [
          if (_showToday) reservation,
          if (profit != null)
            _tile('本月損益', _short(profit), color: profit >= 0 ? AppColors.good : AppColors.bad,
                // 未稅時分母也用未稅營收（跟下面的損益卡片一致；Codex P2）
                sub: s.revenue > 0 ? '占營收 ${pct(profit / _plRevenue(d, s))}' : null)
          else
            _tile('目標達成', _goal(s, lines).rate == null ? '—' : pct(_goal(s, lines).rate), sub: _goal(s, lines).amount == null ? '尚未設定目標' : null),
          _tile('來客數', money.format(s.guests), unit: '人', trailing: cmp.guests),
          _tile('客單價', avgText, unit: avgUnit, sub: avgSub, trailing: cmp.ticket),
        ],
      ),
      if (widget.showCosts) const SizedBox(height: 12),
      if (widget.showCosts)
      SectionCard(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            Expanded(child: _label('進貨成本率')),
            if (!noCost) ...[
              Text('總計 ', style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
              Text(pct(s.totalCostRate), style: const TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w600, fontFeatures: tabular)),
            ],
          ]),
          const SizedBox(height: 16),
          if (noCost)
            Text('本月沒有算進成本的進貨', style: TextStyle(color: AppColors.warn))
          else
            Row(children: [
              _ring(groups.drink, s.drinkCostRate, s.drinkCost, AppColors.primary),
              _ring(groups.food, s.foodCostRate, s.foodCost, AppColors.warn),
              _ring('雜項', miscRate, miscAmt, AppColors.muted),
            ]),
          const SizedBox(height: 12),
          InfoLine(icon: null, padding: EdgeInsets.zero, text: '怎麼算的', detail: costNote),
        ]),
      ),
      const SizedBox(height: 12),
      SectionCard(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _label('營收組成'),
          const SizedBox(height: 10),
          for (final p in parts) ...[
            _kv(p.label, p.amount, dot: p.color),
            // 小城外調酒＝酒水＋餐食，另外列出餐食金額（老闆 2026-11-04）
            if (multi && p.label == '酒吧' && s.foodRevenue != 0) _kv('　其中餐食', s.foodRevenue),
          ],
          const SizedBox(height: 8),
          MixBar(parts: parts, height: 6),
          const SizedBox(height: 12),
          Divider(height: 1, color: AppColors.line),
          const SizedBox(height: 10),
          _kv('刷卡', s.card),
          _kv('現金', s.cash),
          if (s.deposit != 0) _kv('訂金', s.deposit),
        ]),
      ),
      const SizedBox(height: 12),
      if (_isOwner) _profitCard(d, s),
    ];
  }

  /// 來客數／客單價框右邊的小字：上月、近 3 個月平均（老闆 2026-10-29）。跟著上方月份走；
  /// 近 3 月＝前 3 個完整月份（不含本月），來客取每月平均、客單依來客加權，沒資料的月份不算。
  ({Widget? guests, Widget? ticket}) _compareSides(_DashboardData d, bool multi) {
    if (d.prev.every((e) => e == null)) return (guests: null, ticket: null);
    final last = d.prev.first == null ? null : monthFigure(d.prev.first!, multi: multi);
    final avg = monthAverage([for (final p in d.prev) if (p != null) monthFigure(p, multi: multi)]);
    String n(num? v) => v == null || v == 0 ? '—' : money.format(v.round());
    Widget side(String a, String b, String unit, {String pre = ''}) {
      final st = TextStyle(fontSize: AppType.caption, color: AppColors.muted, fontFeatures: tabular, height: 1.5);
      return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('上月 ${a == '—' ? a : '$pre$a$unit'}', style: st),
        Text('${AppConfig.selfSignup ? '近 3 月平均' : '近3月'} ${b == '—' ? b : '$pre$b$unit'}', style: st),
      ]);
    }
    return (
      guests: side(n(last?.guests), n(avg.guests), '人'),
      ticket: AppConfig.selfSignup
          ? side(n(last?.avgTicket), n(avg.avgTicket), '', pre: '\$')
          : side(n(last?.avgTicket), n(avg.avgTicket), '元'),
    );
  }

  // ── 共用小元件 ──
  Widget _label(String t) => Text(t, style: TextStyle(fontSize: AppType.small, color: AppColors.muted, fontWeight: AppFont.label));

  Future<bool> _confirmDeleteExpense(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(key: const Key('expense-delete-back'), onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
            FilledButton(
                key: const Key('expense-delete-go'),
                style: FilledButton.styleFrom(backgroundColor: AppColors.bad),
                onPressed: () => Navigator.pop(c, true),
                child: const Text('刪除')),
          ],
        ),
      ) ??
      false;

  Widget _delta(double v, {String suffix = '', Color? muted}) {
    // 沒變化不顯示紅綠箭頭（2026-10-29）
    if (v.abs() < 0.0005) {
      return Text('持平$suffix', style: TextStyle(fontSize: AppType.small, color: muted ?? AppColors.muted));
    }
    final up = v >= 0;
    final c = up ? AppColors.good : AppColors.bad;
    return Text.rich(TextSpan(children: [
      TextSpan(text: '${up ? '▲' : '▼'} ${(v.abs() * 100).toStringAsFixed(1)}%',
          style: TextStyle(color: c, fontWeight: FontWeight.w600, fontFeatures: tabular)),
      TextSpan(text: suffix, style: TextStyle(color: muted ?? AppColors.muted)),
    ]), style: const TextStyle(fontSize: AppType.small));
  }

  Widget _figure(String label, double v) => Expanded(
        child: Padding(
          padding: _figureGap,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
            const SizedBox(height: 3),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(_cash(v), style: const TextStyle(fontSize: AppType.body, fontFeatures: tabular)),
            ),
          ]),
        ),
      );

  /// 一列三格的金額中間留一點空：月營收上百萬時每格都撐滿，手機上會黏成「$5,188,467$1,073,410」（驗收 2026-12-22）
  static const _figureGap = EdgeInsetsDirectional.only(end: 8);

  /// 租金那一格的名字：「基底」是兩家店的說法，公版寫白話（試用報告 2026-12-02）
  static const _rentBaseLabel = AppConfig.selfSignup ? '房租（每月金額）' : '房租（基底）';

  /// 總覽小格子裡的金額：公版一律帶錢字號（跟營收組成、損益同一種寫法）；兩家店照舊只寫數字
  String _cash(num v) => AppConfig.selfSignup ? ntd(v) : money.format(v);

  /// 公版只有一個目標（第四份報告 Q12，老闆 12/7）：進度條用「營業額目標」（ops 0206，跟圖上的金色線同一個）；
  /// 兩家店照舊用每月營收目標（revenue_targets），兩個都留（老闆 12/6）
  ({double? amount, double? rate}) _goal(MonthlySummary s, BreakevenLines? lines) {
    if (!AppConfig.selfSignup) return (amount: s.targetAmount, rate: s.targetRate);
    final t = lines?.target;
    return (amount: t, rate: t == null || t == 0 ? null : s.revenue / t);
  }

  Widget _target(MonthlySummary s, BreakevenLines? lines, {Color? track, Color? muted}) {
    final g = _goal(s, lines);
    if (g.amount == null) {
      return Text(AppConfig.selfSignup ? '尚未設定營業額目標' : '尚未設定本月營收目標',
          style: TextStyle(color: muted ?? AppColors.muted, fontSize: AppType.small));
    }
    return Column(children: [
      Row(children: [
        Expanded(
            child: Text('${AppConfig.selfSignup ? '營業額目標' : '營收目標'} ${_cash(g.amount!)}',
                style: TextStyle(fontSize: AppType.caption, color: muted ?? AppColors.muted))),
        Text('達成 ${pct(g.rate)}', style: TextStyle(fontSize: AppType.caption, color: AppColors.primary, fontFeatures: tabular)),
      ]),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.xs),
        child: LinearProgressIndicator(
          value: (g.rate ?? 0).clamp(0.0, 1.0),
          minHeight: 5,
          backgroundColor: track ?? AppColors.line,
          color: AppColors.primary,
        ),
      ),
    ]);
  }

  Widget _rateBar(String label, double? rate, double amount, Color color) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(children: [
          Row(children: [
            Text(label, style: const TextStyle(fontSize: AppType.small)),
            const SizedBox(width: 8),
            Expanded(child: Text(ntd(amount.round()), style: TextStyle(fontSize: AppType.caption, color: AppColors.muted, fontFeatures: tabular))),
            Text(pct(rate), style: const TextStyle(fontSize: AppType.body, fontFeatures: tabular)),
          ]),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.xs),
            child: LinearProgressIndicator(
              // 50% 畫滿
              value: ((rate ?? 0) / 0.5).clamp(0.0, 1.0),
              minHeight: 3,
              backgroundColor: AppColors.line,
              color: color,
            ),
          ),
        ]),
      );

  Widget _ring(String label, double? rate, double amount, Color color) => Expanded(
        child: Column(children: [
          SizedBox(
            width: 76,
            height: 76,
            child: Stack(alignment: Alignment.center, children: [
              SizedBox(
                width: 76,
                height: 76,
                child: CircularProgressIndicator(
                  value: (rate ?? 0).clamp(0.0, 1.0),
                  strokeWidth: 7,
                  strokeCap: StrokeCap.round,
                  backgroundColor: AppColors.line,
                  color: color,
                ),
              ),
              Text(rate == null ? '—' : (rate * 100).toStringAsFixed(1),
                  style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600, fontFeatures: tabular)),
            ]),
          ),
          const SizedBox(height: 8),
          Text(label, style: const TextStyle(fontSize: AppType.small)),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(ntd(amount.round()), style: TextStyle(fontSize: AppType.caption, color: AppColors.muted, fontFeatures: tabular)),
          ),
        ]),
      );

  Widget _tile(String label, String value, {Color? color, String? sub, Widget? trailing, String? unit}) => SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(label, style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
          const SizedBox(height: 6),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            (trailing == null ? (Widget c) => Expanded(child: c) : (Widget c) => Flexible(child: c))(
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: value),
                  if (unit != null)
                    TextSpan(text: ' $unit', style: TextStyle(fontSize: AppType.small, fontWeight: FontWeight.w400, color: AppColors.muted)),
                ]), style: TextStyle(fontSize: AppType.display, fontWeight: AppFont.figure, color: color, fontFeatures: tabular)),
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 6), Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: trailing))],
          ]),
          if (sub != null)
            Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
        ]),
      );

  Widget _kv(String k, double v, {Color? dot}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          if (dot != null) ...[Icon(Icons.circle, size: 8, color: dot), const SizedBox(width: 8)],
          Expanded(child: Text(k, style: const TextStyle(fontSize: AppType.body))),
          Text(_cash(v), style: const TextStyle(fontSize: AppType.body, fontFeatures: tabular)),
        ]),
      );

  Widget _roundArrow(IconData icon, String tip, VoidCallback onTap) => SizedBox(
        width: 36,
        height: 36,
        child: IconButton.filled(
          tooltip: tip,
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(backgroundColor: AppColors.p.heroTrack, foregroundColor: AppColors.p.heroMuted),
          onPressed: onTap,
          icon: Icon(icon, size: 18),
        ),
      );

  /// 金額縮寫：+92,140 → +9.2萬
  String _short(double v) {
    final sign = v < 0 ? '−' : '+';
    final a = v.abs();
    if (a >= 10000) return '$sign${(a / 10000).toStringAsFixed(a >= 1000000 ? 0 : 1)}萬';
    return '$sign${money.format(a.round())}';
  }

  /// 營業稅：損益看含稅還是未稅（ops 0195，公版；只是畫面上的切換，不存）
  bool _netOfTax = false;
  /// 這個月的預估營業稅（沒設定、免稅＝0）：一般營業人扣進項（ops 0288），應納不小於 0
  double _taxOf(_DashboardData d, MonthlySummary s) => d.salesTax(s).due;
  /// 損益用的營業收入：切到未稅就扣掉銷項稅額（營收裡含的稅）。進項是進貨那邊付的稅，不能算進營收——
  /// 原本只扣「應納」（銷項 − 進項），等於把進項加回營收，營收和每一行的占比都偏掉（GPT CR-AC-41）
  double _plRevenue(_DashboardData d, MonthlySummary s) => _netOfTax ? s.revenue - d.salesTax(s).output : s.revenue;
  /// 未稅時可以扣回來的進項稅額（最多扣到銷項；多的留抵不算），另外列一行；損益跟原本一樣
  double _inputBack(_DashboardData d, MonthlySummary s) =>
      _netOfTax ? d.salesTax(s).output - d.salesTax(s).due : 0;
  /// 未稅時從支出拿掉的「營業稅」（已經從營收扣掉了，再扣就是兩次；測試報告 2026-12-23 C-01）
  double _taxOut(_DashboardData d, [String? category]) => _netOfTax ? d.paidTax(category) : 0;

  /// 有幾天日結差額標了待核對（ops 0197，老闆 2026-12-10）：點了切到營收頁（列表上那幾天寫「差額待核對」）
  Widget? _gapBanner(_DashboardData d) {
    if (!AppConfig.selfSignup || d.gapDays.isEmpty) return null;
    final n = d.gapDays.length;
    final first = d.gapDays.last; // 最早那天
    return Material(
      key: const Key('gap-banner'),
      color: AppColors.card,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: () => AppScope.of(context).tabRequest.value = '營收',
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
          child: Row(children: [
            Icon(Icons.error_outline, size: 20, color: AppColors.warn),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                n == 1 ? '${dateText(first)}的日結差額待核對' : '有 $n 天日結差額待核對，最早是 ${dateText(first)}',
                style: const TextStyle(fontSize: AppType.small, height: 1.4),
              ),
            ),
            Text('去看', style: TextStyle(color: AppColors.primary, fontSize: AppType.small)),
            Icon(Icons.chevron_right, size: 18, color: AppColors.primary),
          ]),
        ),
      ),
    );
  }

  /// 每月固定支出（掌櫃收費前該做：操作便利性 2，只有公版、只有老闆）：房租、水電、網路、勞健保一頁設好
  Future<void> _openFixedCosts(DateTime month) async {
    await Navigator.push(context,
        MaterialPageRoute<void>(builder: (_) => later.plSettingsScreen(membership: widget.membership, fixedCosts: true, month: month)));
    if (mounted) _reload();
  }

  /// 人事那一行下面：勞健保・勞退公司負擔（ops 0287）、沒填投保級距的人、可能跟其他支出重複算
  List<Widget> _employerInsLines(_DashboardData d) {
    final ins = d.employerIns;
    final warn = TextStyle(color: AppColors.warn, fontSize: AppType.caption, height: 1.4);
    if (ins == null) return [Text('讀不到勞健保公司負擔，本月損益可能不完整。', style: warn)];
    final dup = ins.auto ? manualInsuranceNames(d.items, d.recurring, d.month) : const <String>[];
    final missing = ins.auto ? ins.missingNames : const <String>[];
    if (ins.cost <= 0 && dup.isEmpty && missing.isEmpty && !(ins.auto && ins.summaryMissing)) return const [];
    final caption = TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.4);
    return [
      InkWell(
        key: const Key('pl-employer-ins'),
        onTap: () => _openFixedCosts(d.month),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (ins.cost > 0) Text('含勞健保、勞退公司負擔約 ${ntd(ins.cost)}', style: caption),
            if (ins.auto && ins.summaryMissing) Text(employerInsIncomplete, style: warn),
            if (missing.isNotEmpty) Text('${missing.join('、')} 未填投保級距，公司負擔未計入 ›', style: warn),
            if (dup.isNotEmpty) Text('其他支出也記了「${dup.toSet().join('、')}」，勞健保可能算了兩次 ›', style: warn),
          ]),
        ),
      ),
    ];
  }

  /// 本月損益（與 _profitCard 同一算法）
  double _profitOf(_DashboardData d, MonthlySummary s) {
    final rent = (d.rentBase ?? 0) + d.itemsOf('rent') + d.recurringOf('rent');
    final payroll = (d.payrollBase ?? 0) + d.itemsOf('payroll') + d.recurringOf('payroll');
    final misc = s.miscCost + d.itemsOf('misc') + d.recurringOf('misc') + d.autoMisc(s);
    return _plRevenue(d, s) + _inputBack(d, s) + _taxOut(d) - s.purchaseCost - misc - rent - payroll;
  }

  /// 損益設定（ops 0169）：只有公版、只有老闆
  Future<void> _openPlSettings() async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => later.plSettingsScreen(membership: widget.membership)));
    if (mounted) _reload();
  }

  /// 本月損益（只有老闆：含人事成本）
  /// 損益＝營收 − 進貨 − 雜項 − 租金 − 人事（老闆 2026-10-09 確認：酒水副材料-雜項歸雜項，不重複扣）
  Widget _profitCard(_DashboardData d, MonthlySummary s) {
    // 手動支出明細（一次性＋每月固定）＋刷卡手續費：加在既有租金／人事之上；雜項＝進貨雜項＋手動雜項＋刷卡手續費
    final rentItems = d.itemsOf('rent') + d.recurringOf('rent');
    final payrollItems = d.itemsOf('payroll') + d.recurringOf('payroll');
    final miscItems = d.itemsOf('misc') + d.recurringOf('misc') + d.autoMisc(s);
    final rent = (d.rentBase ?? 0) + rentItems - _taxOut(d, 'rent');
    final payroll = (d.payrollBase ?? 0) + payrollItems - _taxOut(d, 'payroll');
    final misc = s.miscCost + miscItems - _taxOut(d, 'misc');
    final taxOut = _taxOut(d);
    final tax = _taxOf(d, s);
    final revenue = _plRevenue(d, s);
    final inputBack = _inputBack(d, s);
    final profit = revenue + inputBack - s.purchaseCost - misc - rent - payroll;
    // 帳務「其他支出」已經有租金（每月固定或這個月記的）就不算沒輸入（實測 12/10：扣了 $30,000 還寫尚未輸入租金）
    final missing = [
      if (d.rentBase == null && d.rentFromExpenses == 0) '租金',
      if (d.payrollBase == null && !d.payrollMissing) '人事',
    ];
    // 百分比＝占當月營業收入（老闆 2026-10-12）；營收 0 時顯示 —
    String ofRevenue(double v) => pct(revenue > 0 ? v / revenue : null);
    final lineStyle = TextStyle(color: AppColors.muted, fontSize: AppType.small);
    // [more]＝點了還有明細：箭頭放在名稱旁邊，右邊的金額、百分比才會跟其他列對齊
    Widget line(String k, double v, {bool minus = true, bool more = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          // 名稱和金額中間點點線，跟帳務頁同一套（unslop 檢查，老闆 2026-12-10；同一天老闆說點點線留著）
          child: LeaderRow(name: !more
              ? Text(k, style: lineStyle)
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(child: Text(k, style: lineStyle)),
                  Icon(Icons.chevron_right, size: 16, color: AppColors.muted),
                ]), trailing: [
            Text(minus ? ntdLess(v) : ntd(v), style: const TextStyle(fontSize: AppType.small, fontFeatures: [FontFeature.tabularFigures()])),
            // 收尾清單 #6：營收很少時百分比很長（2272.7%），原本固定 58 寬會疊到金額上；至少 58、長了就往左撐，中間固定空 6
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 52),
              child: Text(ofRevenue(v),
                  textAlign: TextAlign.right,
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontFeatures: [FontFeature.tabularFigures()])),
            ),
          ]),
        );
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // 320 寬的手機：兩個按鈕放不下時換到下一行靠右，標題不會被擠成一字一行（第四份報告 Q28）
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text('${_monthWord(d.month)}損益', softWrap: false, style: TextStyle(color: AppColors.muted)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Wrap(alignment: WrapAlignment.end, children: [
              // 損益設定（ops 0169）：只有公版、只有老闆（這張卡片本來就只有老闆看得到）
              // 只有圖示看不懂：加字（修改清單 #31）
              if (AppConfig.selfSignup)
                TextButton.icon(
                  onPressed: _openPlSettings,
                  icon: const Icon(Icons.tune, size: 18),
                  label: const Text('損益設定'),
                ),
              TextButton.icon(
                onPressed: () => _exportPl(d, s),
                icon: const Icon(Icons.ios_share, size: 18),
                label: const Text('匯出損益表'),
              ),
            ]),
          ),
        ]),
        Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(ntd(profit),
              style: TextStyle(fontSize: AppType.display, fontWeight: AppFont.figure, color: profit >= 0 ? AppColors.good : AppColors.bad, fontFeatures: tabular)),
          Text(ofRevenue(profit),
              style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.figure, color: profit >= 0 ? AppColors.good : AppColors.bad, fontFeatures: tabular)),
          if (midMonthLines(s.month, bizToday(), rentMissing: missing.contains('租金')) case final lines?)
            Tooltip(
              triggerMode: TooltipTriggerMode.tap,
              message: missing.contains('人事')
                  ? '${lines.first}，${missing.contains('租金') ? '租金、人事尚未填寫' : '租金按整月計，人事尚未填寫'}'
                  : lines.join('，'),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                child: Text('暫估', key: const Key('pl-midmonth'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ),
            ),
        ]),
        if (AppConfig.selfSignup && d.accounts.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: InkWell(
              onTap: _openPlSettings,
              child: Text('尚無會計科目，選店型帶入 ›',
                  style: TextStyle(color: AppColors.primary, fontSize: AppType.small)),
            ),
          ),
        if (missing.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: AppConfig.selfSignup
                ? InkWell(
                    key: const Key('pl-missing-fixed'),
                    onTap: () => _openFixedCosts(d.month),
                    child: Text('尚未輸入${missing.join('、')}，損益還不完整：去填每月固定支出 ›',
                        style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
                  )
                : Text('尚未輸入${missing.join('、')}，損益還不完整',
                    style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
          ),
        if (d.payrollMissing)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(MonthBooks.payrollHiddenNote,
                key: const Key('pl-payroll-hidden'), style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
          ),
        if (d.payrollAutoNote != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('人事預估不完整：${d.payrollAutoNote}',
                style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
          ),
        if (d.taxMode != null && d.taxMode!.rate > 0) ...[
          const SizedBox(height: 10),
          // 營業稅預估（ops 0195，三份報告 #86）：切換含稅／未稅
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('含稅')),
              ButtonSegment(value: true, label: Text('未稅')),
            ],
            selected: {_netOfTax},
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            onSelectionChanged: (v) => setState(() => _netOfTax = v.first),
          ),
        ],
        const SizedBox(height: 10),
        // 排序：租金、人事、進貨、雜項（老闆 2026-10-29）
        // 老闆 2026-12-10：每一列只寫名稱，括號裡的說明（含括號）都拿掉；刷卡手續費的「自動 N%」留著
        line('營業收入', revenue, minus: false),
        // 退款／折讓（ops 0288）：已經從營收扣掉
        if (s.refund > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text('已扣退款／折讓 ${ntd(s.refund)}',
                key: const Key('pl-refund'), style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
          ),
        if (tax > 0 || d.salesTax(s).input > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
                key: const Key('pl-tax'),
                // 一般營業人有進項（ops 0288）：寫出銷項 − 進項，進項比較多時說明留抵不算
                '${_netOfTax ? '已扣銷項稅額 ${ntd(d.salesTax(s).output)}；預估營業稅' : '其中預估營業稅'} ${ntd(tax)}'
                '${d.salesTax(s).input > 0 ? '（銷項 ${ntd(d.salesTax(s).output)} − 進項 ${ntd(d.salesTax(s).input)}）' : ''}'
                '${d.salesTax(s).inputExceeds ? '；進項比銷項多，多的留抵下期這裡不算' : ''}',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
          ),
        line('租金', rent),
        line('人事', payroll),
        // 勞健保・勞退公司負擔（ops 0287，公版）：接在人事下面
        if (AppConfig.selfSignup) ..._employerInsLines(d),
        line('進貨', s.purchaseCost),
        if (inputBack > 0) line('進項稅額扣抵', inputBack, minus: false),
        // 公版：刷卡手續費自己一行（修改清單 #27：放在雜項裡看不出來）；兩家店照舊算在雜項裡
        if (AppConfig.selfSignup && d.autoMisc(s) != 0) ...[
          // BIZ-1218 #22：這一行是進貨裡的雜項＋其他支出；手續費、抽成在下面各自一行
          line('雜項與其他支出', misc - d.autoMisc(s)),
          if (d.cardFee(s) != 0) line('${d.cardFeeName}（自動${s.cardOwn == 0 ? ' ${_ratePct(d.cardFeeRate)}%' : ''}）', d.cardFee(s)),
          // 外送抽成、現金溢短收（ops 0237，老闆 2026-12-10）
          if (d.deliveryFee(s) != 0) line('外送抽成', d.deliveryFee(s)),
          // 點了列出是哪幾天（第 5 批 C-19：原本只有整月合計，要一天一天點修改才看得到）
          if (d.cashShort(s) != 0)
            InkWell(
              key: const Key('pl-cash-diff'),
              onTap: () => _showCashDiffDays(d),
              child: d.cashShort(s) > 0
                  ? line('現金短收', d.cashShort(s), more: true)
                  : line('現金溢收', -d.cashShort(s), minus: false, more: true),
            ),
        ] else
          line('雜項', misc),
        // 有外送收入、抽成沒扣到（測試報告 C-09）：不說的話以為外送很賺
        if (d.deliveryNotDeducted(s) case final x?)
          InkWell(
            key: const Key('pl-delivery-gap'),
            onTap: x.rateSet ? () => AppScope.of(context).tabRequest.value = '營收' : _openRevenueLines,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                  '外送平台收了 ${ntd(x.amount)}，${x.rateSet ? '抽成設好了，以前的還沒重算：到營收按「重算抽成」' : '還沒填抽成 %，沒有扣：去填'} ›',
                  style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
            ),
          ),
        // 帳務記的「營業稅」：未稅時不算在支出裡（ops 0361），寫出來才知道錢去哪了
        if (taxOut != 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text('已繳營業稅 ${ntd(taxOut)}（未稅不算）',
                key: const Key('pl-tax-paid'), style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
          ),
        const Divider(height: 20),
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // 租金基底的名稱照科目（老闆 2026-11-23：小城外叫「世代營業提成」）
            // 公版一律叫「租金」（修改清單 #27：科目名稱、卡片、說明各叫各的）
            _fixedItem(d, 'rent', d.accounts.isEmpty || AppConfig.selfSignup ? _rentBaseLabel : baseLabel(d.accounts, 'rent_base', _rentBaseLabel),
                d.rentBase, s.revenue,
                fromExpenses: d.rentBase == null ? d.rentFromExpenses : 0,
                autoNote: d.rentAuto
                    ? '自動・酒吧營收 ${_ratePct(d.rentBar!.$1)}%'
                    : d.rentCarriedFrom != null
                        ? '沿用 ${d.rentCarriedFrom!.year == d.month.year ? '' : '${d.rentCarriedFrom!.year} 年 '}${d.rentCarriedFrom!.month} 月金額'
                        : null),
            const SizedBox(width: 12),
            _payrollBaseItem(d, s.revenue),
          ]),
        ),
        // 其他支出明細在「帳務」分頁：點了直接過去（老闆 2026-12-19：公版保留、兩家店也加）
        const SizedBox(height: 8),
        Divider(height: 1, color: AppColors.line),
        InkWell(
          key: const Key('pl-to-ledger'),
          // 停在同一個月、直接到那一段（原本切到上個月的最上面，實測 2026-12-30）
          onTap: () {
            ledgerExpensesRequest.value = _month;
            AppScope.of(context).tabRequest.value = 'push:ledger:${DateFormat('yyyy-MM-dd').format(_month)}';
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(children: [
              const Expanded(child: Text('其他支出明細', style: TextStyle(fontSize: AppType.small))),
              Text('帳務', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              Icon(Icons.chevron_right, size: 18, color: AppColors.muted),
            ]),
          ),
        ),
        Divider(height: 1, color: AppColors.line),
      ]),
    );
  }

  /// 帳務分頁用：只有這個月的其他支出明細（不捲動，放在帳務的清單裡）
  Widget _expensesOnlyView() => FutureBuilder<_DashboardData>(
        key: ValueKey(_gen),
        future: _future,
        initialData: _last,
        builder: (context, snap) {
          final d = snap.data;
          if (snap.hasError && d == null) {
            final error = friendlyError(snap.error!);
            return RetryOnline.on(error,
                retry: _reload, child: Text(error, style: TextStyle(color: AppColors.bad, fontSize: AppType.small)));
          }
          if (d == null || d.summary == null) {
            return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
          }
          _last = d;
          _showHere();
          return _expenseItemsSection(d, d.summary!);
        },
      );

  /// 一鍵匯出當月損益表（Excel），數字與上面卡片同一算法（老闆 2026-10-12）
  Future<void> _exportPl(_DashboardData d, MonthlySummary s) async {
    // 勞健保公司負擔這次沒讀到：再讀一次，還是讀不到就不匯出（卡片上有提醒，檔案裡看不出來少一筆；GPT CR-AC-35）
    if (AppConfig.selfSignup && d.employerIns == null) {
      final ins = await AppScope.of(context)
          .repo
          .employerInsMonth(widget.membership.storeId, d.month)
          .then<EmployerInsMonth?>((v) => v, onError: (_) => null);
      if (!mounted) return;
      if (ins == null) {
        showMessage(context, '讀不到勞健保公司負擔，損益表會少一筆，先不匯出。請等一下再按一次', error: true);
        return;
      }
      setState(() => d.employerIns = ins);
    }
    if (d.accounts.isNotEmpty) return _exportAccountPl(d, s);
    detail(String cat, double? base, String baseLabel) => [
          if (base != null) pl.PlLine(baseLabel, base),
          for (final it in d.recurring.where((e) => e.category == cat && !e.notStartedBy(d.month))) pl.PlLine(it.name, it.amountFor(d.month), '每月固定'),
          for (final it in d.items.where((e) => e.category == cat)) pl.PlLine(it.name, it.amount),
          for (final it in d.autoItems.where((e) => e.category == cat)) pl.PlLine(it.name, it.amount, it.note),
        ];
    final cardFee = d.cardFee(s);
    final rent = (d.rentBase ?? 0) + d.itemsOf('rent') + d.recurringOf('rent');
    final payroll = (d.payrollBase ?? 0) + d.itemsOf('payroll') + d.recurringOf('payroll');
    final misc = s.miscCost + d.itemsOf('misc') + d.recurringOf('misc') + d.autoMisc(s);
    final parts = d.lineSet.inUse && s.lineAmounts != null
        ? lineParts(d.lineSet, s.lineAmounts!)
        : revenueParts(widget.membership.storeId,
            drinks: s.drinksRevenue, food: s.foodRevenue, project: s.projectAmount,
            coffee: s.coffeeRevenue, ramen: s.ramenRevenue, deposit: s.deposit);
    final features = StoreFeatures.ofStore(widget.membership.storeId);
    final groups = costGroupNames(features.storeKind); // 進貨兩類照店型叫（兩家店照舊：酒水、餐食）
    final tax = d.taxLines(s);
    final p = pl.ProfitStatement(
      storeName: widget.membership.storeName,
      month: d.month,
      revenue: s.revenue,
      revenueParts: [
        for (final x in parts) pl.PlLine(x.label, x.amount),
        // 退款／折讓（ops 0288）：記在退款那天、從營收扣
        if (s.refund != 0) pl.PlLine('退款／折讓', -s.refund, '記在退款那天，從營收扣'),
      ],
      guests: s.guests,
      cash: s.cash,
      card: s.card,
      purchaseCost: s.purchaseCost,
      drinkCost: s.drinkCost,
      foodCost: s.foodCost,
      misc: misc,
      rent: rent,
      payroll: payroll,
      miscDetail: [
        pl.PlLine('進貨雜項', s.miscCost, '雜項類進貨'),
        if (cardFee != 0)
          pl.PlLine(d.cardFeeName, cardFee,
              d.cardFeeHow(s, _ratePct(d.cardFeeRate))),
        if (d.deliveryFee(s) != 0) pl.PlLine('外送抽成', d.deliveryFee(s), '外送平台金額 × 抽成 %'),
        if (d.cashShort(s) != 0)
          pl.PlLine(d.cashShort(s) > 0 ? '現金短收' : '現金溢收', d.cashShort(s), '實點現金 − 應有現金（${s.cashDays} 天）'),
        ...detail('misc', null, ''),
      ],
      rentDetail: detail('rent', d.rentBase, _rentBaseLabel),
      payrollDetail: detail('payroll', d.payrollBase, d.payrollBaseLabel),
      warnings: d.warnings,
      drinkLabel: groups.drink,
      foodLabel: groups.food,
      fromDailyReport: features.excelSynced,
      salesTax: [for (final x in tax) pl.PlLine(x.label, x.amount)],
      salesTaxDue: tax.isEmpty ? 0 : d.salesTax(s).due,
      salesTaxPaid: tax.isEmpty ? 0 : d.paidTax(),
    );
    try {
      final r = await pl.saveFile(await later.profitXlsx(p), p.fileName, pl.xlsxMime);
      if (!mounted) return;
      if (r == 'downloaded') showMessage(context, '已下載 ${p.fileName}');
    } catch (e) {
      if (mounted) showMessage(context, '匯出失敗：${friendlyError(e)}', error: true);
    }
  }

  /// 會計科目格式（ops 0142，老闆 2026-11-23）：照科目加總，數字與上面卡片同一算法
  Future<void> _exportAccountPl(_DashboardData d, MonthlySummary s) async {
    final st = d.statement(s, storeId: widget.membership.storeId, storeName: widget.membership.storeName);
    try {
      final r = await pl.saveFile(await later.accountPlXlsx(st), st.fileName, pl.xlsxMime);
      if (!mounted) return;
      if (r == 'downloaded') showMessage(context, '已下載 ${st.fileName}');
    } catch (e) {
      if (mounted) showMessage(context, '匯出失敗：${friendlyError(e)}', error: true);
    }
  }

  // 其他支出明細：刷卡手續費（自動）＋每月固定＋一次性；老闆新增，金額加進所選大類
  Widget _expenseItemsSection(_DashboardData d, MonthlySummary s) {
    final cardFee = d.cardFee(s);
    final noManual = d.items.isEmpty && d.recurring.isEmpty;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Text('其他支出明細', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(width: 8),
        // 從總覽過來直接停在這一段，最上面的月份看不到
        Text('${d.month.month} 月', key: const Key('expenses-month'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        const Spacer(),
        ReadOnlyGate(
            label: '新增其他支出',
            child: TextButton.icon(onPressed: () => _editItem(d, null), icon: const Icon(Icons.add, size: 18), label: const Text('新增'))),
      ]),
      if (noManual)
        Padding(
          padding: EdgeInsets.symmetric(vertical: 4),
          child: Text('可新增勞保、健保、電費、營業稅…，選租金／人事／雜項、可設每月固定；金額會加進該大項。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ),
      // 刷卡手續費（自動：當月刷卡金額 × 費率）——一律顯示，讓老闆隨時能改費率（即使本月刷卡 0 或費率設 0）
      _expItemRow('雜項', d.cardFeeName, cardFee,
          tag: d.hasManualCardFee
              ? '本月已有手動、未重複計'
              : s.cardOwn != 0
                  ? '自動・${d.cardFeeHow(s, _ratePct(d.cardFeeRate))}'
                  : '自動 ${_ratePct(d.cardFeeRate)}%${d.cardFeeDetail(s) == null ? '' : '・${d.cardFeeDetail(s)}'}',
          onTap: () => _editCardFeeRate(d)),
      // 外送抽成（自動，ops 0237）：原本只在損益表，這裡看不到，店家以為漏記又手動補一次（BIZ-1218 #12）
      if (s.deliveryFee != 0)
        _expItemRow('雜項', '外送抽成', s.deliveryFee,
            tag: d.hasManualDeliveryFee ? '本月已有手動記的，這筆不算' : '自動・已扣，不用再記',
            onTap: () => _explainDeliveryFee(s)),
      // 每月固定支出
      for (final it in d.recurring)
        _expItemRow(ExpenseItem.categoryLabels[it.category] ?? it.category, it.name, it.amountFor(d.month),
            // 還沒開始算的月份（第四份報告 #13）：寫從哪個月起
            tag: '${it.notStartedBy(d.month) ? '每月固定・${_startLabel(it)}起' : '每月固定'}${it.invoiceIn(d.month) ? '・有發票' : ''}${it.payableIn(d.month) == null ? '' : '・待匯款'}',
            account: _accountLabel(d, it.accountId), onTap: () => _editRecurring(d, it)),
      // 一次性支出
      for (final it in d.items)
        _expItemRow(ExpenseItem.categoryLabels[it.category] ?? it.category, it.name, it.amount,
            tag: _itemTag(it), account: _accountLabel(d, it.accountId), onTap: () => _editItem(d, it)),
    ]);
  }

  /// 支出明細右邊的小字：打平自動算不是照一般固定成本算的才寫（ops 0207）
  /// 公版寫這筆是什麼（一次性、兩個月繳一次、營業稅），不寫打平怎麼算（驗收 2026-12-22：「打平算變動」看不懂）
  static const _breakevenKindTags = AppConfig.selfSignup
      ? {'one_off': '一次性', 'bimonthly': '兩個月繳一次'}
      : {'one_off': '打平不算', 'bimonthly': '打平攤兩個月', 'sales_tax': '打平照營業額算'};

  /// 這個月記的支出右邊的小字：打平怎麼算＋有沒有列入待匯款（ops 0262）
  static String? _itemTag(ExpenseItem it) {
    final bk = _breakevenKindTags[it.breakevenKind];
    final parts = [if (bk != null) bk, if (it.inputInvoice) '有發票', if (it.payableKind != null) '待匯款'];
    return parts.isEmpty ? null : parts.join('・');
  }

  /// 「有進項發票」要不要放（ops 0366，第 6 批 C-23）：公版、課稅方式是一般營業人；人事、營業稅本身沒有發票可以扣
  /// [ready]＝資料庫有這一欄（打開表單前先問好：存好切到別的月份時，表單還在收起來，不能再用這一頁的 context）
  bool _invoiceShown(_DashboardData d, String category, String name, String? kind, {required bool ready}) =>
      AppConfig.selfSignup &&
      ready &&
      d.taxMode == SalesTaxMode.general &&
      category != 'payroll' &&
      !isSalesTaxExpense(name, kind);

  /// [from]＝每月固定的，從哪個月起算
  Widget _invoiceTile(bool value, DateTime? from, ValueChanged<bool> onChanged) => CheckboxListTile(
        key: const Key('expense-invoice'),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: value,
        onChanged: (v) => onChanged(v ?? false),
        title: const Text('有進項發票（可扣營業稅）', style: TextStyle(fontSize: AppType.body)),
        subtitle: Text('要有本店統編；招待客人、員工福利的不能扣。${from == null ? '' : '改了從 ${from.month} 月起算，之前的月份照舊。'}',
            style: const TextStyle(fontSize: AppType.small)),
      );

  /// 新增／修改支出的「列入待匯款」（ops 0262，三家都有、只有老闆看得到這頁）：不列入／列入租金／列入薪資（ops 0381）／列入雜項。
  /// 待匯款只提醒付款，不會多算一筆損益；改金額、刪掉支出，待匯款跟著變
  /// 每月固定這個月沒列、之後又有列時，「之後也不列」那個選項（存的時候送 null）
  static const _payableStopLater = 'stop-later';

  Widget _payableField(DateTime month, String? value,
      {required bool recurring, bool payThisMonth = false, String? was, DateTime? resumes, required ValueChanged<String?> onChanged}) {
    final m = month.month;
    final pay = DateTime(month.year, month.month + 1).month;
    final r = resumes == null ? '' : '${resumes.year != month.year ? '${resumes.year} 年 ' : ''}${resumes.month} 月';
    final help = value == _payableStopLater
        ? '從 $m 月的帳起都不列（$r起那段也拿掉），之前的月份照舊'
        : value == null
            ? (recurring && was != null
                ? '從 $m 月的帳起不列，之前的月份照舊'
                : resumes != null
                    ? '這個月沒列；$r起還有列'
                    : '待匯款只提醒付款，不會多算一筆損益')
        : recurring
            ? '從 $m 月的帳起每個月自動列（$pay 月起付）；改金額待匯款跟著變'
            : payThisMonth
                // 待匯款一頁是「某個月的帳，下個月付」：這個月就要付的排在上個月那一頁（ops 0364；GPT 驗收 2026-12-28）
                ? '$m 月就要付，排在待匯款「${DateTime(month.year, month.month - 1).month} 月的帳，$m 月付」那一頁；損益照舊算 $m 月'
                : '列進 $m 月的帳（$pay 月付）；改金額、刪除，待匯款跟著變';
    return DropdownButtonFormField<String?>(
      key: ValueKey('payable-$value'),
      value: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: '列入待匯款', helperText: help, helperMaxLines: 2),
      items: [
        const DropdownMenuItem<String?>(value: null, child: Text('不列入')),
        if (resumes != null) const DropdownMenuItem<String?>(value: _payableStopLater, child: Text('不列入（之後也不列）')),
        for (final e in ExpenseItem.payableKindLabels.entries)
          DropdownMenuItem<String?>(value: e.key, child: Text(e.value)),
      ],
      onChanged: onChanged,
    );
  }

  /// 匯款日（ops 0263，老闆 2026-12-13，掌櫃、隱城；小城外不用）：選了列入哪一種才問，
  /// 存了之後待匯款照這天提醒。沒選＝照待匯款設定那一種的付款日；31＝月底（小月也是月底）
  Widget _payableDayField(DateTime month, String kind, int? day, PayableSettings? st,
      {required bool recurring, required ValueChanged<int?> onChanged}) {
    final pay = DateTime(month.year, month.month + 1).month;
    final def = st?.dayOf(kind);
    String label(int v) => v >= 31 ? '月底' : '$v 號';
    return DropdownButtonFormField<int?>(
      key: ValueKey('payable-day-$kind-$day'),
      value: day,
      isExpanded: true,
      menuMaxHeight: 360,
      decoration: InputDecoration(
        labelText: recurring ? '每月幾號匯款' : '$pay 月幾號匯款',
        helperText: recurring ? '待匯款每個月照這天提醒' : '待匯款照這天提醒',
      ),
      items: [
        DropdownMenuItem<int?>(value: null, child: Text(def == null ? '照待匯款設定' : '照待匯款設定（${label(def)}）')),
        for (var v = 1; v <= 31; v++) DropdownMenuItem<int?>(value: v, child: Text(label(v))),
      ],
      onChanged: onChanged,
    );
  }

  /// 只有這個月的一筆：匯款日直接選日期，這個月、下個月都可以（ops 0364，第 5 批 C-22：
  /// 11 月 15 日要繳的營業稅，原本只能排在 12 月）。沒選＝照待匯款設定，下個月那一天
  Widget _payableDateField(DateTime month, String kind, {required int? day, required bool thisMonth, required bool tax,
      required PayableSettings? st, required bool canThisMonth, required void Function(int? day, bool thisMonth) onChanged}) {
    final def = st?.dayOf(kind) ?? 10;
    final at = payableDateOf(month, thisMonth: thisMonth, day: day, fallback: def);
    final first = DateTime(month.year, month.month + (canThisMonth ? 0 : 1));
    return InkWell(
      key: const Key('payable-date'),
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: () async {
        final d = await showDatePicker(
            context: context, initialDate: at, firstDate: first, lastDate: DateTime(month.year, month.month + 2, 0), helpText: '哪一天要付');
        if (d != null) onChanged(d.day, d.month == month.month);
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: '哪一天要付',
          helperText: day == null
              ? '照待匯款設定；點一下可以改'
              : tax
                  ? '營業稅單數月 15 號前繳，先幫你選好；待匯款照這天提醒'
                  : '待匯款照這天提醒',
          helperMaxLines: 2,
          suffixIcon: day == null
              ? const Icon(Icons.event_outlined)
              : IconButton(tooltip: '改回照待匯款設定', icon: const Icon(Icons.close), onPressed: () => onChanged(null, false)),
        ),
        child: Text(DateFormat('M/d（E）', 'zh_TW').format(at), style: const TextStyle(fontFeatures: tabular)),
      ),
    );
  }

  /// 匯款日那一欄要不要放（ops 0263，三家都有：老闆「選匯款日的功能小城外也要」）：資料庫有就放；
  /// 放的話順便讀待匯款設定的付款日（讀不到就不寫幾號）
  Future<(bool, PayableSettings?)> _payableDaySetup(Repository repo) async {
    final shown = repo.payableKindReady && repo.payableDayReady;
    if (!shown) return (false, null);
    final st = await repo
        .payableSettings(widget.membership.storeId)
        .then<PayableSettings?>((v) => v, onError: (_) => null);
    return (true, st);
  }

  /// 這個月哪幾天現金短收、溢收（第 5 批 C-19）
  Future<void> _showCashDiffDays(_DashboardData d) {
    final m = d.month;
    final f = AppScope.of(context)
        .repo
        .revenueDays(widget.membership.storeId, DateTime(m.year, m.month), DateTime(m.year, m.month + 1, 0));
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
      builder: (c) => SafeArea(
        child: FutureBuilder<List<RevenueEntry>>(
          future: f,
          builder: (c, snap) {
            if (snap.hasError) return Padding(padding: const EdgeInsets.all(20), child: Text(friendlyError(snap.error!)));
            if (!snap.hasData) return const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()));
            final days = [for (final e in snap.data!) if ((e.cashDiff ?? 0).abs() >= 1) e]..sort((a, b) => a.bizDate.compareTo(b.bizDate));
            return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
              Text('${m.month} 月現金短收、溢收', style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
              const SizedBox(height: 4),
              Text('打烊實點的現金，跟應該有的差多少', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              const SizedBox(height: 10),
              if (days.isEmpty) Text('這個月沒有對不上的日子', style: TextStyle(color: AppColors.muted)),
              for (final e in days)
                Padding(
                  key: Key('cash-day-${e.bizDate.month}-${e.bizDate.day}'),
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(children: [
                    Expanded(
                        child: Text(DateFormat('M/d（E）', 'zh_TW').format(e.bizDate), style: const TextStyle(fontFeatures: tabular))),
                    Text('${e.cashDiff! < 0 ? '短收' : '溢收'} ${ntd(e.cashDiff!.abs())}',
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontFeatures: tabular, color: e.cashDiff! < 0 ? AppColors.bad : null)),
                  ]),
                ),
              // 加起來就是總覽那一行，看得出來是同一個數字
              if (days.length > 1) ...[
                Divider(height: 16, color: AppColors.line),
                () {
                  final sum = days.fold<double>(0, (t, e) => t + e.cashDiff!);
                  return Row(children: [
                    const Expanded(child: Text('合計', style: TextStyle(fontWeight: FontWeight.w600))),
                    Text(sum.abs() < 1 ? '剛好對上' : '${sum < 0 ? '短收' : '溢收'} ${ntd(sum.abs())}',
                        key: const Key('cash-day-sum'), style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: tabular)),
                  ]);
                }(),
              ],
            ]);
          },
        ),
      ),
    );
  }

  /// 費率顯示：百分比最多兩位小數、去掉尾端的 0（2 → "2"、2.25 → "2.25"、2.5 → "2.5"）
  /// 每月固定支出從哪個月開始算（最早一次逐月金額）
String _startLabel(RecurringExpenseItem it) {
  final k = it.amountsFrom.keys.reduce((a, b) => a.isBefore(b) ? a : b);
  return '${k.year} 年 ${k.month} 月';
}

String _ratePct(double rate) {
    var s = (rate * 100).toStringAsFixed(2);
    if (s.contains('.')) s = s.replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
    return s;
  }

  /// 新增／修改支出：會計科目下拉選單＋備註（ops 0142）。資料庫還沒有科目表就不顯示
  List<Widget> _accountFields(
      _DashboardData d, String? accountId, TextEditingController note, void Function(PlAccount?) onPick) {
    if (d.accounts.isEmpty) return const [];
    final options = [
      for (final a in d.accounts)
        if (a.active || a.id == accountId) a,
    ];
    return [
      const SizedBox(height: 12),
      DropdownButtonFormField<String?>(
        // 點常用項目會換科目：換了 key 才會照新的值重畫（value 只在一開始讀）
        key: ValueKey('acct-$accountId'),
        value: options.any((a) => a.id == accountId) ? accountId : null,
        isExpanded: true,
        decoration: const InputDecoration(labelText: '會計科目（匯出損益表照這個加總）'),
        items: [
          const DropdownMenuItem<String?>(value: null, child: Text('未選')),
          for (final a in options) DropdownMenuItem<String?>(value: a.id, child: Text(a.name, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (v) => onPick(d.accountOf(v)),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: note,
        maxLength: 100,
        decoration: const InputDecoration(labelText: '備註（損益表上看得到，可空白）'),
      ),
    ];
  }

  /// 支出明細下面那行小字：選了哪個會計科目（沒選的提醒）；資料庫還沒有科目表就不顯示
  (String, bool)? _accountLabel(_DashboardData d, String? accountId) {
    if (d.accounts.isEmpty) return null;
    final a = d.accountOf(accountId);
    // 公版：沒在用會計科目的店不提醒（每一列都橘字，看起來像出錯；驗收 2026-12-22）；
    // 這個月有任何一筆選了科目，才提醒還沒選的那幾筆
    if (a == null && AppConfig.selfSignup) {
      final used = d.items.any((x) => x.accountId != null) || d.recurring.any((x) => x.accountId != null);
      if (!used) return null;
    }
    return a == null ? ('未選會計科目', true) : (a.name, false);
  }

  /// 右邊的小字放在名稱下面：公版一律放下面；兩家店照舊放中間，太長才放下面
  /// （驗收 2026-12-22：「自動 2%・信用卡 $431,430、行動支付 $0」把名稱擠成一字一行、金額跑出卡片外）
  static bool _tagBelow(String? tag) => tag != null && (AppConfig.selfSignup || tag.length > 9);

  Widget _expItemRow(String catLabel, String name, double amount,
          {String? tag, (String, bool)? account, required VoidCallback onTap}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Material(
          color: AppColors.cardHigh,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(color: AppColors.primary.withValues(alpha: 0.25), borderRadius: BorderRadius.circular(AppRadius.sm)),
                  child: Text(catLabel, style: const TextStyle(fontSize: AppType.caption)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: account == null && !_tagBelow(tag)
                      ? Text(name, style: const TextStyle(fontSize: AppType.small))
                      : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(name, style: const TextStyle(fontSize: AppType.small)),
                          if (_tagBelow(tag))
                            Text(tag!, style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
                          if (account != null)
                            Text(account.$1,
                                style: TextStyle(fontSize: AppType.caption, color: account.$2 ? AppColors.warn : AppColors.muted)),
                        ]),
                ),
                const SizedBox(width: 8),
                if (tag != null && !_tagBelow(tag)) ...[
                  Text(tag, style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
                  const SizedBox(width: 8),
                ],
                Text(ntd(amount), style: const TextStyle(fontSize: AppType.small, fontWeight: FontWeight.w600)),
                Icon(Icons.chevron_right, size: 16, color: AppColors.muted),
              ]),
            ),
          ),
        ),
      );

  /// 「打平怎麼算」選單每一項的說明
  static String _breakevenKindHelp(String kind, String label) => switch (kind) {
        'one_off' => '$label（活動、設備，不算進打平）',
        'bimonthly' => '$label（攤一半到下個月）',
        'sales_tax' => '$label（照營業額算，攤一半到下個月）',
        _ => '$label（每個月固定要付的）',
      };

  /// 新增支出可以記到哪幾個月：正在看的那個月，和這個月、上個月（舊到新）
  static List<DateTime> _expenseMonths(DateTime viewing) {
    final now = bizMonth();
    return {DateTime(viewing.year, viewing.month), DateTime(now.year, now.month - 1), now}.toList()..sort();
  }

  Future<void> _editItem(_DashboardData d, ExpenseItem? item) async {
    if (await _locked(d.month) || !mounted) return;
    // 新增的先照正在看的月份，可以換：帳務一打開是上個月，想記這個月的水電會記到上個月（第三份報告 2026-12-30）
    var month = DateTime(d.month.year, d.month.month);
    // 匯款日（ops 0263）：先確認要不要放、待匯款設定幾號
    final (dayShown, paySt) = await _payableDaySetup(AppScope.of(context).repo);
    if (!mounted) return;
    final name = TextEditingController(text: item?.name ?? '');
    final amount = TextEditingController(text: item == null ? '' : item.amount.round().toString());
    var category = item?.category ?? 'misc';
    var recurring = false; // 每月固定（只在新增時可選）
    String? accountId = item?.accountId; // 會計科目（ops 0142）
    final note = TextEditingController(text: item?.note ?? '');
    // 打平怎麼算（ops 0207）：新增時沒自己選就照名稱（有「營業稅」選營業稅）
    String? pickedKind = item?.breakevenKind;
    String kindNow() => pickedKind ?? ExpenseItem.defaultBreakevenKind(name.text);
    // 打開表單時確認過資料庫有 0207 才放「打平怎麼算」，也只有放了才寫這一欄（審查 P2：不把補標過的蓋回一般）
    final kindShown = AppScope.of(context).repo.breakevenKindReady;
    // 列入待匯款（ops 0262）：資料庫有才放、也只有放了才寫。公版新增每月固定的租金預設列入租金（同 0241 原本的做法）
    final payableShown = AppScope.of(context).repo.payableKindReady;
    var payableTouched = false;
    String? pickedPayable = item?.payableKind;
    String? payableNow() => payableTouched || item != null
        ? pickedPayable
        : (AppConfig.selfSignup && recurring && category == 'rent' ? 'rent' : null);
    int? pickedDay = item?.payableDay;
    var pickedThis = item?.payableThisMonth ?? false; // 同一個月就要付（ops 0364）
    var dayTouched = false;
    final canThisMonth = AppScope.of(context).repo.payableMonthReady;
    // 新增營業稅：先選好單數月 15 號（自己選過就不動）
    bool taxDefault() => item == null && !dayTouched && !recurring && kindNow() == 'sales_tax';
    int? dayNow() => payableNow() == null ? null : taxDefault() ? salesTaxDue(month).day : pickedDay;
    bool thisNow() => canThisMonth && payableNow() != null && !(recurring && item == null) &&
        (taxDefault() ? salesTaxDue(month).thisMonth : pickedThis);
    // 有進項發票（ops 0366，第 6 批 C-23）
    var invoice = item?.inputInvoice ?? false;
    final invoiceReady = AppScope.of(context).repo.expenseInvoiceReady;
    bool invoiceShown() => _invoiceShown(d, category, name.text, kindNow(), ready: invoiceReady);
    // 沒填好按儲存：寫在欄位下面（三份報告 2026-12-04：金額 0、沒填名稱按了沒反應）
    String? nameErr, amountErr;
    String snap() =>
        '${name.text}|${amount.text}|$category|$recurring|$accountId|${note.text}|$pickedKind|${payableNow()}|${dayNow()}|${thisNow()}|$invoice';
    final init = snap();
    final moreShown = d.accounts.isNotEmpty || kindShown || payableShown;
    // 掌燈：記一筆水電只要項目、金額；科目、打平、待匯款收在「更多設定」，已經設過的寫在那一列上（第三份報告 操作 5）
    var more = !AppConfig.selfSignup;
    String moreText() {
      final kind = kindNow();
      final set = [
        if (d.accountOf(accountId) case final a?) a.name,
        if (payableNow() case final p?) '待匯款${ExpenseItem.payableKindLabels[p]}',
        if (kindShown && !recurring && kind != 'normal') ExpenseItem.breakevenKindLabels[kind]!,
        if (note.text.trim().isNotEmpty) '有備註',
      ];
      return set.isNotEmpty ? set.join('・') : ['會計科目', if (payableShown) '待匯款', if (kindShown) '打平怎麼算'].join('、');
    }

    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      // 打了字按取消、點外面、往下滑：先問要不要放棄（實測 1210 #15）
      builder: (c) => StatefulBuilder(
        builder: (c, setSheet) => UnsavedGuard(
          dirty: () => snap() != init,
          child: Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(c).viewInsets.bottom + 16),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(item == null ? '新增支出' : '修改支出', style: const TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w700)),
            if (item == null) ...[
              const SizedBox(height: 8),
              Text('記在哪個月的帳？', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final m in _expenseMonths(d.month))
                  SelectChip(
                    key: Key('expense-month-${m.year}-${m.month}'),
                    label: Text('${m.year == bizMonth().year ? '' : '${m.year} 年 '}${m.month} 月'),
                    selected: m == month,
                    onSelected: (_) => setSheet(() => month = m),
                  ),
              ]),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: name,
              maxLength: 40,
              onChanged: (_) => setSheet(() => nameErr = null), // 名稱有營業稅，打平怎麼算跟著換
              decoration: InputDecoration(labelText: '項目（例：勞保、電費、營業稅）', errorText: nameErr),
            ),
            Wrap(spacing: 8, children: [
              for (final n in ExpenseItem.commonNames)
                ActionChip(
                  label: Text(n),
                  onPressed: () => setSheet(() {
                    name.text = n;
                    nameErr = null;
                    // 常用項目一起帶入對得上的會計科目（找不到就不動）
                    final a = suggestPlAccount(n, d.accounts);
                    if (a != null) {
                      accountId = a.id;
                      category = a.category;
                    }
                  }),
                ),
            ]),
            const SizedBox(height: 12),
            NumberField.money(
              controller: amount,
              grouping: false,
              onChanged: (_) => amountErr == null ? null : setSheet(() => amountErr = null),
              decoration: InputDecoration(prefixText: '\$ ', labelText: '金額', errorText: amountErr),
            ),
            if (!AppConfig.selfSignup) ..._accountFields(d, accountId, note, (a) => setSheet(() {
                  accountId = a?.id;
                  if (a != null) category = a.category; // 選了科目就照科目的大項
                })),
            const SizedBox(height: 12),
            Text('算進哪個大項', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 6),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'rent', label: Text('租金')),
                ButtonSegment(value: 'payroll', label: Text('人事')),
                ButtonSegment(value: 'misc', label: Text('雜項')),
              ],
              selected: {category},
              onSelectionChanged: (v) => setSheet(() => category = v.first),
            ),
            if (item == null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('每月固定', style: TextStyle(fontSize: AppType.body)),
                subtitle: const Text('每月自動帶入', style: TextStyle(fontSize: AppType.small)),
                value: recurring,
                onChanged: (v) => setSheet(() => recurring = v),
              ),
            if (invoiceShown()) _invoiceTile(invoice, recurring && item == null ? month : null, (v) => setSheet(() => invoice = v)),
            if (AppConfig.selfSignup && moreShown)
              ListTile(
                key: const Key('expense-more'),
                contentPadding: EdgeInsets.zero,
                title: const Text('更多設定', style: TextStyle(fontSize: AppType.body)),
                subtitle: more ? null : Text(moreText(), style: const TextStyle(fontSize: AppType.small)),
                trailing: Icon(more ? Icons.expand_less : Icons.expand_more, color: AppColors.muted),
                onTap: () => setSheet(() => more = !more),
              ),
            if (AppConfig.selfSignup && more) ..._accountFields(d, accountId, note, (a) => setSheet(() {
                  accountId = a?.id;
                  if (a != null) category = a.category;
                })),
            // 每月固定的都算固定成本，不用選
            if (more && !recurring && kindShown) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey('breakeven-kind-${kindNow()}'),
                value: kindNow(),
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: '打平怎麼算', helperText: '只影響打平自動算，損益照舊', helperMaxLines: 2),
                items: [
                  for (final e in ExpenseItem.breakevenKindLabels.entries)
                    DropdownMenuItem(value: e.key, child: Text(_breakevenKindHelp(e.key, e.value), overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setSheet(() => pickedKind = v),
              ),
            ],
            if (more && payableShown) ...[
              const SizedBox(height: 12),
              _payableField(month, payableNow(),
                  recurring: recurring && item == null,
                  payThisMonth: thisNow(),
                  onChanged: (v) => setSheet(() {
                        payableTouched = true;
                        pickedPayable = v;
                      })),
              if (dayShown && payableNow() != null) ...[
                const SizedBox(height: 12),
                if (recurring && item == null)
                  _payableDayField(month, payableNow()!, dayNow(), paySt,
                      recurring: true, onChanged: (v) => setSheet(() => pickedDay = v))
                else
                  _payableDateField(month, payableNow()!,
                      day: dayNow(),
                      thisMonth: thisNow(),
                      tax: taxDefault(),
                      st: paySt,
                      canThisMonth: canThisMonth,
                      onChanged: (v, same) => setSheet(() {
                            dayTouched = true;
                            pickedDay = v;
                            pickedThis = same;
                          })),
              ],
            ],
            const SizedBox(height: 16),
            Row(children: [
              if (item != null)
                TextButton(onPressed: () => Navigator.pop(c, 'delete'), child: Text('刪除', style: TextStyle(color: AppColors.bad))),
              const Spacer(),
              TextButton(onPressed: () => Navigator.maybePop(c), child: const Text('取消')),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () {
                  final n = name.text.trim().isEmpty ? '請填項目，或點下面的常用項目' : null;
                  final a = (double.tryParse(amount.text) ?? 0) <= 0 ? '請填大於 0 的金額' : null;
                  if (n != null || a != null) return setSheet(() => (nameErr, amountErr) = (n, a));
                  Navigator.pop(c, 'save');
                },
                child: const Text('儲存'),
              ),
            ]),
          ]),
          ),
        ),
        ),
      ),
    );
    if (result == null || !mounted) return;
    if (month != DateTime(d.month.year, d.month.month) && (await _locked(month) || !mounted)) return;
    final repo = AppScope.of(context).repo;
    // 刪除前先確認（BIZ-1218 #11：一按就不見，損益跟著變）
    if (result == 'delete' && item != null &&
        !await _confirmDeleteExpense('刪除「${item.name}」？',
            '${d.month.month} 月的 ${ntd(item.amount)} 會從其他支出拿掉，本月損益跟著變。刪了不能復原。')) {
      return;
    }
    if (!mounted) return;
    try {
      if (result == 'delete' && item != null) {
        await repo.deleteExpenseItem(item.id);
      } else if (result == 'save') {
        if (recurring && item == null) {
          await repo.saveRecurringExpenseItem(
            widget.membership.storeId,
            RecurringExpenseItem(
                id: '', name: name.text.trim(), category: category, amount: double.parse(amount.text),
                accountId: accountId, note: note.text.trim(), payableKind: payableShown ? payableNow() : null,
                payableDay: dayShown ? dayNow() : null,
                invoiceMonths: invoiceShown() && invoice ? PayableMonths.none.addFrom(month) : null),
            isNew: true,
            fromMonth: month, // 從選的那個月起算，之前的月份不變（第四份報告 #13）
          );
        } else {
          await repo.saveExpenseItem(
            widget.membership.storeId, month,
            ExpenseItem(
                id: item?.id ?? '', name: name.text.trim(), category: category, amount: amountOf(amount.text, item?.amount),
                accountId: accountId, note: note.text.trim(), breakevenKind: kindNow(), payableKind: payableNow(),
                payableDay: dayNow(), payableThisMonth: thisNow(), inputInvoice: invoiceShown() && invoice, updatedAt: item?.updatedAt),
            isNew: item == null,
            // 有放這一格而且改了才寫（改成人事、營業稅就不能扣，一起拿掉）
            withInvoice: repo.expenseInvoiceReady && (invoiceShown() && invoice) != (item?.inputInvoice ?? false),
            // 改既有的：自己換過才寫，畫面可能還是舊的（還沒補標），只改金額不能把補標過的蓋回一般（審查 P2）
            withKind: kindShown && (item == null || kindNow() != item.breakevenKind),
            withPayable: payableShown && (item == null ? payableNow() != null : payableNow() != item.payableKind),
            // 匯款日（ops 0263）：有放這一欄而且改了才寫
            withPayableDay: dayShown && (dayNow() != item?.payableDay || thisNow() != (item?.payableThisMonth ?? false)),
          );
        }
      }
      if (mounted) {
        // 存好寫清楚記在哪（BIZ-1218 #15：存完回到清單，看不出有沒有記到）
        final what = '${month.month} 月・${const {'rent': '租金', 'payroll': '人事', 'misc': '雜項'}[category] ?? category}・'
            '${name.text.trim()} ${ntd(double.tryParse(amount.text) ?? 0)}';
        final fee = const {'外送抽成', '外送平台抽成'}.contains(name.text.trim()) ? '；這個月的外送抽成改用這筆，不再自動算' : '';
        showMessage(
            context,
            result == 'delete'
                ? '已刪除「${item?.name ?? ''}」'
                : '已存好：$what${recurring && item == null ? '（每個月）' : ''}$fee',
            top: true);
        // 記到別的月份：帳務跟著切過去，看得到剛記的那一筆
        if (result == 'save' && _expensesOnly && month != DateTime(d.month.year, d.month.month)) {
          ledgerExpensesRequest.value = month;
          ledgerMonthRequest.value = month;
        }
        _reload();
      }
    } on StaleWrite catch (st) {
      // 打開之後別人改過這筆（GPT CR-AC-04）：沒存；看最新的＝重讀明細
      if (mounted && await showStaleDialog(context, st)) _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  // 修改／刪除每月固定支出
  Future<void> _editRecurring(_DashboardData d, RecurringExpenseItem item) async {
    if (await _locked(d.month) || !mounted) return;
    // 匯款日（ops 0263）：先確認要不要放、待匯款設定幾號
    final (dayShown, paySt) = await _payableDaySetup(AppScope.of(context).repo);
    if (!mounted) return;
    final name = TextEditingController(text: item.name);
    final monthAmount = item.amountFor(d.month);
    final amount = TextEditingController(text: monthAmount.round().toString());
    var category = item.category;
    String? accountId = item.accountId; // 會計科目（ops 0142）
    final note = TextEditingController(text: item.note ?? '');
    // 列入待匯款（ops 0262）：這個月有沒有列；改了從這個月的帳起生效，之前的月份照舊
    final payableShown = AppScope.of(context).repo.payableKindReady;
    final payableWas = item.payableIn(d.month);
    final payableResumes = item.payableResumesAfter(d.month); // 中間停一段：這個月沒列、之後又有列
    var payable = payableWas;
    var day = item.payableDay;
    bool listed() => payable != null && payable != _payableStopLater;
    // 有進項發票（ops 0366）：從這個月起有沒有
    final invoiceWas = item.invoiceIn(d.month);
    var invoice = invoiceWas;
    final invoiceReady = AppScope.of(context).repo.expenseInvoiceReady;
    bool invoiceShown() => _invoiceShown(d, category, name.text, null, ready: invoiceReady);
    String? nameErr, amountErr;
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (c) => StatefulBuilder(
        builder: (c, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(c).viewInsets.bottom + 16),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('每月固定支出', style: TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('改金額從 ${d.month.month} 月起生效，之前的月份不變。從這個月起不用了，金額填 0。',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              const SizedBox(height: 12),
              TextField(
                controller: name,
                maxLength: 40,
                onChanged: (_) => nameErr == null ? null : setSheet(() => nameErr = null),
                decoration: InputDecoration(labelText: '項目', errorText: nameErr),
              ),
              const SizedBox(height: 12),
              NumberField.money(
                controller: amount,
                grouping: false,
                onChanged: (_) => amountErr == null ? null : setSheet(() => amountErr = null),
                decoration: InputDecoration(prefixText: '\$ ', labelText: '金額', errorText: amountErr),
              ),
              ..._accountFields(d, accountId, note, (a) => setSheet(() {
                    accountId = a?.id;
                    if (a != null) category = a.category;
                  })),
              const SizedBox(height: 12),
              Text('算進哪個大項', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'rent', label: Text('租金')),
                  ButtonSegment(value: 'payroll', label: Text('人事')),
                  ButtonSegment(value: 'misc', label: Text('雜項')),
                ],
                selected: {category},
                onSelectionChanged: (v) => setSheet(() => category = v.first),
              ),
              if (invoiceShown()) _invoiceTile(invoice, d.month, (v) => setSheet(() => invoice = v)),
              if (payableShown) ...[
                const SizedBox(height: 12),
                _payableField(d.month, payable,
                    recurring: true, was: payableWas, resumes: payableResumes, onChanged: (v) => setSheet(() => payable = v)),
                if (dayShown && listed()) ...[
                  const SizedBox(height: 12),
                  _payableDayField(d.month, payable!, day, paySt,
                      recurring: true, onChanged: (v) => setSheet(() => day = v)),
                ],
              ],
              const SizedBox(height: 16),
              Row(children: [
                TextButton(onPressed: () => Navigator.pop(c, 'delete'), child: Text('刪除', style: TextStyle(color: AppColors.bad))),
                const Spacer(),
                TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () {
                    final n = name.text.trim().isEmpty ? '請填項目' : null;
                    // 0＝從這個月起不算，之前的月份照舊（原本不給填 0，刪除又會連以前的一起拿掉；GPT CR-AC-15）
                    final a = double.tryParse(amount.text) == null ? '請填金額；從這個月起不用了就填 0' : null;
                    if (n != null || a != null) return setSheet(() => (nameErr, amountErr) = (n, a));
                    Navigator.pop(c, 'save');
                  },
                  child: const Text('儲存'),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
    if (result == null || !mounted) return;
    final repo = AppScope.of(context).repo;
    if (result == 'delete' &&
        !await _confirmDeleteExpense('刪除每月固定的「${item.name}」？',
            '每個月的這一筆都會拿掉（包括以前的月份），損益跟著變，刪了不能復原。'
            '只是從某個月起不用了，請把金額改成 0。')) {
      return;
    }
    if (!mounted) return;
    try {
      if (result == 'delete') {
        await repo.deleteRecurringExpenseItem(item.id);
      } else {
        // 金額先存：打開之後被別台改過就整筆不存，不會蓋掉（Codex P1）
        final v = amountOf(amount.text, monthAmount);
        if (v != monthAmount) await repo.setRecurringAmountFrom(item.id, d.month, v, was: monthAmount);
        // 項目名稱、大項改了套用到每個月；金額改了只從這個月起（0090，老闆 2026-11-04）
        if (name.text.trim() != item.name ||
            category != item.category ||
            accountId != item.accountId ||
            note.text.trim() != (item.note ?? '')) {
          await repo.saveRecurringExpenseItem(
            widget.membership.storeId,
            RecurringExpenseItem(
                id: item.id, name: name.text.trim(), category: category, amount: item.amount,
                accountId: accountId, note: note.text.trim()),
          );
        }
        if (payableShown && payable != payableWas) {
          await repo.setRecurringPayable(
              widget.membership.storeId, item.id, payable == _payableStopLater ? null : payable, d.month);
        }
        if (dayShown && listed() && day != item.payableDay) await repo.setRecurringPayableDay(item.id, day);
        if (repo.expenseInvoiceReady && (invoiceShown() && invoice) != invoiceWas) {
          await repo.setRecurringInvoice(widget.membership.storeId, item, invoiceShown() && invoice, d.month);
        }
      }
      if (mounted) { showMessage(context, '已儲存'); _reload(); }
    } on StaleWrite catch (st) {
      if (mounted && await showStaleDialog(context, st)) _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 外送抽成怎麼算（BIZ-1218 #12）：每天的外送金額 × 那天記的抽成 %；每天的在營收頁看
  /// 去填外送抽成 %（測試報告 C-09）；回來重讀
  Future<void> _openRevenueLines() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => later.revenueLinesScreen(membership: widget.membership)));
    if (mounted) _reload();
  }

  Future<void> _explainDeliveryFee(MonthlySummary s) => showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('${s.month.month} 月外送抽成 ${ntd(s.deliveryFee)}'),
          content: const Text('每天的外送平台金額 × 那天記的抽成 %，自動扣在本月損益，不用再到這裡記一筆。\n'
              '抽成 % 在「營收 → 收款方式」改；改了以後，以前的日子不會自己變，要照新的 % 算請到營收頁按「重算抽成」。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('知道了')),
            FilledButton(
                onPressed: () {
                  Navigator.pop(c);
                  AppScope.of(context).tabRequest.value = '營收';
                },
                child: const Text('到營收看每天的')),
          ],
        ),
      );

  // 修改刷卡手續費率
  Future<void> _editCardFeeRate(_DashboardData d) async {
    if (_readOnly()) return;
    final ctrl = TextEditingController(text: _ratePct(d.cardFeeRate));
    final v = await showDialog<double>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('${d.cardFeeName}率'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
              AppConfig.selfSignup
                  ? '收款手續費＝當月「信用卡」那一類收款（行動支付這類設在同一類的也算）× 此比率，每個月自動從本月損益扣掉，寫在「收款手續費」那一行。哪幾個算在這一類，在「營收 → 收款方式」看。'
                  : '刷卡手續費＝當月刷卡金額 × 此比率，自動算進雜項。',
              style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            // 最多兩位小數（資料庫存到 0.01%）
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d{0,3}(\.\d{0,2})?'))],
            decoration: const InputDecoration(suffixText: '%', labelText: '比率（最多兩位小數）'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, double.tryParse(ctrl.text)), child: const Text('儲存')),
        ],
      ),
    );
    if (v == null || !mounted) return;
    if (v < 0 || v > 100) {
      showMessage(context, '比率要在 0～100% 之間', error: true);
      return;
    }
    final rate = (v * 100).round() / 10000;
    // 公版（ops 0288）：問從哪個月開始用，之前的月份照原本的費率
    FromMonth? from;
    if (AppConfig.selfSignup) {
      if (rate == d.cardFeeRate) return;
      from = await askFromMonth(context, _month, what: '刷卡手續費率 ${_ratePct(rate)}% ');
      if (from == null || !mounted) return;
    }
    try {
      final repo = AppScope.of(context).repo;
      if (from != null) {
        await repo.setCardFeeRateFrom(widget.membership.storeId, rate, from.month);
      } else {
        await repo.saveCardFeeRate(widget.membership.storeId, rate);
      }
      if (mounted) { showMessage(context, '已儲存'); _reload(); }
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// [fromExpenses]：沒填租金、但帳務「其他支出」有租金時，顯示那個金額（不再寫尚未輸入）
  Widget _fixedItem(_DashboardData d, String category, String label, double? v0, double revenue,
          {String? autoNote, double fromExpenses = 0}) =>
      _fixedItemBody(d, category, label, v0 ?? (fromExpenses > 0 ? fromExpenses : null), revenue,
          autoNote: v0 == null && fromExpenses > 0 ? null : autoNote, expenseNote: v0 == null && fromExpenses > 0);

  Widget _fixedItemBody(_DashboardData d, String category, String label, double? v, double revenue,
          {String? autoNote, bool expenseNote = false}) => Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: expenseNote
              ? () => showDialog<void>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: Text(label),
                      content: Text('這個月的租金 ${ntd(v ?? 0)} 已經記在帳務的「其他支出」，損益已經扣了。\n\n要改金額，請到下方「帳務」→ 其他支出。'),
                      actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('知道了'))],
                    ),
                  )
              // 照酒吧營收自動算的才只能看說明；沿用之前月份的金額照樣點了就能改（Codex P2）
              : autoNote != null && category == 'rent' && d.rentAuto
                  ? () => _explainRentAuto(d, label)
                  : () => _editFixed(d.month, category, label, v),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: AppColors.cardHigh, borderRadius: BorderRadius.circular(AppRadius.md)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // 名字太長（320 寬的手機）就換行，不要把右邊的筆壓出去（第四份報告 Q28）
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Text(label, style: TextStyle(color: AppColors.muted, fontSize: AppType.small))),
                Icon(autoNote != null && category == 'rent' && d.rentAuto ? Icons.calculate_outlined : Icons.edit_outlined,
                    size: 14, color: AppColors.muted),
              ]),
              const SizedBox(height: 4),
              Text(v == null ? '尚未輸入' : ntd(v),
                  style: TextStyle(fontSize: v == null ? 14 : 18, fontWeight: FontWeight.w700,
                      color: v == null ? AppColors.warn : null)),
              const SizedBox(height: 2),
              Text(v == null ? '' : '占營收 ${revenue > 0 ? pct(v / revenue) : '—'}',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              if (autoNote != null) Text(autoNote, style: TextStyle(color: AppColors.primary, fontSize: AppType.caption)),
              if (expenseNote) Text('來自其他支出', style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
            ]),
          ),
        ),
      );

  /// 租金基底是照酒吧營收自動算的（ops 0173）：點了說明怎麼算，不能手填
  Future<void> _explainRentAuto(_DashboardData d, String label) => showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('${DateFormat('M 月', 'zh_TW').format(d.month)}$label'),
          content: Text('自動照酒吧營收算，不用手填：\n\n'
              '酒吧營收 ${ntd(d.barRevenue)} × ${_ratePct(d.rentBar!.$1)}% ＝ ${ntd(d.rentBase ?? 0)}\n\n'
              '營收更新後會自動帶入最新金額。'),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('知道了'))],
        ),
      );

  /// 人事薪資：手動填的優先；沒填自動用薪資預估（發布了用實際應發）。點了可以手動填、或改回自動（老闆 2026-11-18）
  Widget _payrollBaseItem(_DashboardData d, double revenue) {
    final v = d.payrollBase, est = d.payrollEst;
    final sub = v == null
        ? ''
        : d.payrollAuto
            ? (est!.published ? '已發布薪資' : '薪資預估')
            : est == null
                ? '手動輸入'
                : '預估 ${ntd(est.autoBase)}';
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: d.payrollMissing ? null : () => _editPayrollBase(d),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: AppColors.cardHigh, borderRadius: BorderRadius.circular(AppRadius.md)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text('人事薪資', style: TextStyle(color: AppColors.muted, fontSize: AppType.small))),
              if (!d.payrollMissing)
                Icon(d.payrollAuto && v != null ? Icons.calculate_outlined : Icons.edit_outlined, size: 14, color: AppColors.muted),
            ]),
            const SizedBox(height: 4),
            Text(d.payrollMissing ? '看不到薪資' : v == null ? '尚未輸入' : ntd(v),
                style: TextStyle(
                    fontSize: v == null ? 14 : 18,
                    fontWeight: FontWeight.w700,
                    color: d.payrollMissing ? AppColors.muted : v == null ? AppColors.warn : null)),
            const SizedBox(height: 2),
            Text(v == null ? '' : '占營收 ${revenue > 0 ? pct(v / revenue) : '—'}',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            if (sub.isNotEmpty)
              Text(sub, style: TextStyle(color: d.payrollAuto ? AppColors.primary : AppColors.muted, fontSize: AppType.caption)),
          ]),
        ),
      ),
    );
  }

  Future<void> _editPayrollBase(_DashboardData d) async {
    if (await _locked(d.month) || !mounted) return;
    final manual = d.fixed.payroll, nobody = d.nobodyPaid;
    final est = nobody ? null : d.payrollEst; // 一個算得到薪水的人都沒有：不拿 $0 當預估
    final ctrl = TextEditingController(text: manual == null ? '' : manual.round().toString());
    // 回傳：數字＝手動填；-1＝改用自動；null＝取消
    String? err; // 沒填就按儲存：留在視窗裡說（三份報告 2026-12-04：按了像沒反應）
    final v = await showDialog<double>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
        title: Text('${DateFormat('M 月', 'zh_TW').format(d.month)}人事薪資'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (est != null) ...[
            Text(est.published ? '已發布薪資（實際應發）' : '薪資預估（照薪資和班表）',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            Text(ntd(est.autoBase), style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.figure, fontFeatures: tabular)),
            const SizedBox(height: 4),
            Text(manual == null ? '目前自動用這個數字。要用別的金額，在下面手動填。' : '目前用你手動填的金額；按「改用自動」就會換成上面的數字。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 12),
          ],
          if (nobody) ...[
            Text('還沒有算得到薪水的人。有請人：到「員工」填薪水，這裡就會自動算；沒有請人：填 0。', style: TextStyle(color: AppColors.muted, height: 1.45)),
            const SizedBox(height: 12),
          ],
          NumberField.money(
            controller: ctrl,
            autofocus: est == null && !nobody,
            grouping: false,
            onChanged: (_) => err == null ? null : set(() => err = null),
            decoration: InputDecoration(prefixText: '\$ ', labelText: '手動填金額（元）', errorText: err),
          ),
        ]),
        actions: [
          if (manual != null && est != null)
            TextButton(onPressed: () => Navigator.pop(c, -1.0), child: const Text('改用自動')),
          if (nobody) TextButton(key: const Key('payroll-none'), onPressed: () => Navigator.pop(c, 0.0), child: const Text('沒有請人，填 0')),
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(
              onPressed: () {
                final n = double.tryParse(ctrl.text.trim());
                if (n == null) return set(() => err = est == null ? '請填金額（沒有就填 0）' : '請填金額；要用上面的數字就按取消');
                Navigator.pop(c, n);
              },
              child: const Text('儲存')),
        ],
      ),
      ),
    );
    if (v == null || !mounted) return;
    final repo = AppScope.of(context).repo;
    try {
      if (v < 0) {
        await repo.clearFixedCost(widget.membership.storeId, d.month, 'payroll');
        if (mounted) showMessage(context, '已改用自動（薪資預估）');
      } else {
        await repo.saveFixedCost(widget.membership.storeId, d.month, 'payroll', v);
        if (mounted) showMessage(context, '已儲存人事薪資');
      }
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 每 [n] 個一組（總覽的收款、營收組成一列放幾個）
  static List<List<T>> _chunks<T>(List<T> list, int n) => [
        for (var i = 0; i < list.length; i += n) list.sublist(i, i + n > list.length ? list.length : i + n),
      ];

  Widget _amount(String label, double v, Color dot, {String? sub}) => Expanded(
        child: Padding(
          padding: _figureGap,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.circle, size: 8, color: dot),
              const SizedBox(width: 6),
              // 名稱太長（公版的營收分類最多 12 個字）時截掉，不要撐破那一欄
              Flexible(
                child: Text(label,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ),
            ]),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(ntd(v), style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.figure, fontFeatures: tabular)),
            ),
            if (sub != null)
              Text(sub, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontFeatures: tabular)),
          ]),
        ),
      );

}

class _Trend {
  _Trend(this.cumulative, this.prevCumulative, this.daysInMonth, this.delta);
  final List<double> cumulative; // 本月 1 日到最後有資料那天的累計
  final List<double> prevCumulative; // 上個月整月累計
  final int daysInMonth;
  final double? delta; // 較上月同星期（[sameWeekdayDelta]）
}
