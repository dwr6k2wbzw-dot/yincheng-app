/// 一個月的損益怎麼算（總覽「本月損益」、匯出損益表、年度報表都用這一套；第 6 批 C-25 從總覽搬出來）。
library;

import '../config.dart';
import '../widgets/format.dart' show ntd;
import 'breakeven_auto.dart';
import 'models.dart';
import 'pl_statement.dart';
import 'rent_base.dart';
import 'repository.dart';
import 'sales_tax.dart';
import 'store_features.dart';

class MonthBooks {
  MonthlySummary? summary;
  FixedCosts fixed = const FixedCosts();
  double? petty;
  List<ExpenseItem> items = const [];
  List<RecurringExpenseItem> recurring = const []; // 每月固定支出（0039）
  double cardFeeRate = 0.02; // 刷卡手續費率（0039）
  List<PlAccount> accounts = const []; // 損益表的會計科目（ops 0142）；空的＝資料庫還沒更新，匯出用舊格式
  /// 這家店的收款方式、營收分類（ops 0185，公版）；空的＝照原本的固定欄位
  RevenueLineSet lineSet = RevenueLineSet.empty;
  String? plTitle; // 損益表抬頭的店名（例「小城外(一店)」）
  SalesTaxMode? taxMode; // 營業稅怎麼課（ops 0195，公版；沒設定＝不顯示）
  double inputTax = 0; // 進項稅額（ops 0288，公版一般營業人：勾了「有進項發票」的進貨 × 5/105）
  /// 營業稅：銷項、進項、應納（應納＝銷項 − 進項，不小於 0；ops 0288）
  SalesTaxOfMonth salesTax(MonthlySummary s) => SalesTaxOfMonth.of(taxMode, s.revenue, inputTax: inputTax);
  /// 這個月記在支出裡的營業稅（ops 0361）：未稅、扣營業稅後的損益不再扣一次。沒設課稅方式、免稅＝0（照一般支出扣）
  double paidTax([String? category]) =>
      (taxMode?.rate ?? 0) > 0 ? paidSalesTax(items, recurring, month, category) : 0;
  /// 刷卡費率、課稅方式套用這個月自己的設定（ops 0288 pl_month_settings；讀不到＝照現在的設定）
  void applyMonthSettings(PlMonthSettings? m) {
    if (m == null) return;
    cardFeeRate = m.cardFeeRate;
    taxMode = m.taxMode;
    inputTax = m.inputTax;
  }
  PlAccount? accountOf(String? id) => id == null ? null : accounts.where((a) => a.id == id).firstOrNull;
  DateTime month = DateTime.now();
  List<DailyRevenue> days = const []; // 本月與上個月每日營收（含活動；累計線用全部、較上月同星期只看每日營收）
  /// 打平、目標營業額（ops 0206，只有老闆、店長讀得到）；null＝資料庫還沒更新或沒權限，不畫線也不給設定
  BreakevenLines? lines;
  /// 打平自動算（ops 0207，只有老闆）：店裡沒手填打平時才在讀總覽時算；null＝沒算、或資料不夠
  BreakevenAuto? autoBreakeven;
  /// 打平算不出來，是因為房租、薪水還沒填（第 5 批 C-18）：圖下面寫一句，不畫一條低到沒意義的線
  String? breakevenWhyNot;
  /// 前 3 個月的月彙總（[0]＝上個月；上個月／近 3 個月平均的來客與客單，老闆 2026-10-29）；讀不到的月份＝null
  List<MonthlySummary?> prev = const [];
  /// 薪資預估（ops 0129）：人事基底沒手動填時自動用（發布了＝實際應發）；讀不到＝null
  PayrollEstimate? payrollEst;

  /// 薪資沒有開放給這個人看（老闆開了「帳務」、沒開「薪資」）：讀不到是因為沒權限，不是還沒填。
  /// 損益少扣這一塊，要講清楚；也不讓他點進去填，填了會蓋掉老闆那邊自動算的（GPT 驗收 RP26-08 查到的）
  bool payrollHidden = false;
  /// 人事沒有扣到、而且是因為看不到薪資（老闆手動填了人事金額的，照樣扣得到）
  bool get payrollMissing => payrollBase == null && payrollHidden;
  static const payrollHiddenNote = '沒有扣薪水（薪資沒有開放給你看），實際賺的會比較少';
  /// 勞健保・勞退公司負擔（公版）：帳務權限能看合計，沒有薪資權限時不帶個人資料。
  EmployerInsMonth? employerIns;
  /// 算進人事、但不是老闆記的那幾筆（勞健保公司負擔）：本月損益、匯出、打平都當人事明細，不在其他支出清單裡、不能點
  List<ExpenseItem> get autoItems => [
        if (AppConfig.selfSignup)
          if (employerInsItem(employerIns, accountId: employerInsAccountId(accounts)) case final e?) e,
      ];
  /// 租金基底照酒吧營收自動算（ops 0173，老闆 2026-11-29：小城外世代營業提成＝酒吧營收 5%）：(比例, 起算月)；沒設＝null
  (double, DateTime)? rentBar;
  /// 這個月沒填租金，沿用最近填的那個月（老闆 2026-12-13：損益跟待匯款一樣，一直沿用到改為止；小城外不用）；null＝不是沿用的
  DateTime? rentCarriedFrom;
  /// 這個月沒填租金就沿用 [latest]（最近填的那個月的金額）
  void carryRent((double, DateTime)? latest) {
    if (fixed.rent != null || latest == null || !latest.$2.isBefore(DateTime(month.year, month.month))) return;
    fixed = FixedCosts(rent: latest.$1, payroll: fixed.payroll);
    rentCarriedFrom = latest.$2;
  }
  /// 這個月的租金基底是自動算的（設了比例、這個月在起算月以後）
  bool get rentAuto => summary != null && rentBaseIsAuto(rentBar, month);
  /// 酒吧營收＝酒水＋餐食＋專案（跟營收頁的「酒吧」同一個數字）
  double get barRevenue => summary == null ? 0 : summary!.drinksRevenue + summary!.foodRevenue + summary!.projectAmount;
  /// 租金基底：自動的照酒吧營收 × 比例（四捨五入到元）；其他照手填。起算月以後手填的留著不刪，只是不用
  double? get rentBase => summary == null
      ? fixed.rent
      : rentBaseOf(rate: rentBar, month: month, barRevenue: barRevenue, manual: fixed.rent);
  /// 人事基底：手動填的優先，沒填就用薪資預估（老闆 2026-11-18）。
  /// 公版：一個算得到薪水的人都沒有＝還沒填，不當成 0 元（測試報告 C-10：損益看起來多賺，也沒有提醒）
  double? get payrollBase => fixed.payroll ?? (nobodyPaid ? null : payrollEst?.autoBase);
  /// 沒手動填、薪資預估裡也沒有半個算得到的人（還沒建員工、或都還沒填薪水）
  bool get nobodyPaid => AppConfig.selfSignup && fixed.payroll == null && (payrollEst?.nobody ?? false);
  /// 人事基底是自動帶入的（沒手動填）
  bool get payrollAuto => fixed.payroll == null && payrollEst != null;
  /// 人事基底是自動帶入、但預估不完整時的提醒（Codex P2：缺薪資資料的人不能悄悄算 0）
  /// 開了帳務權限的店長看不到自己的薪水：合計少他那一份，損益會偏高，要說清楚（GPT CR-AC-20）
  String? get payrollAutoNote {
    if (!payrollAuto) return null;
    if (nobodyPaid) return payrollEst!.missingNames.isEmpty ? null : '${payrollEst!.missingNames.join('、')} 還沒填薪水';
    final parts = [
      if (payrollEst!.hasHidden) '不含你自己的薪資，損益會比實際高',
      if (!payrollEst!.published && payrollEst!.incompleteNote != null) payrollEst!.incompleteNote!,
    ];
    return parts.isEmpty ? null : parts.join('；');
  }
  String get payrollBaseLabel => !payrollAuto
      ? '人事薪資'
      : payrollEst!.published
          ? '人事薪資（已發布）'
          : '人事薪資（預估）';

  double itemsOf(String category) => [...items, ...autoItems].where((e) => e.category == category).fold(0.0, (a, e) => a + e.amount);
  /// 帳務「其他支出」裡的租金（這個月記的＋每月固定）
  double get rentFromExpenses => itemsOf('rent') + recurringOf('rent');
  double recurringOf(String category) =>
      recurring.where((e) => e.category == category).fold(0.0, (a, e) => a + e.amountFor(month));
  /// 這個月有沒有自己記一筆手續費（0037 舊 UI 可能已輸入過；公版自己記「收款手續費」也算）
  bool get hasManualCardFee => _handEntered(manualCardFeeNames);
  /// 這個月自己記了這幾個名字的支出：這個月記的、每月固定的（這個月有金額）都算
  /// （原本只看這個月記的，每月固定的「外送抽成」會跟自動算的重複扣；GPT CR-AC-14）
  bool _handEntered(Set<String> names) =>
      items.any((e) => names.contains(e.name.trim())) ||
      recurring.any((e) => names.contains(e.name.trim()) && e.amountFor(month) != 0);
  /// 當月刷卡手續費＝刷卡金額 × 費率（歸雜項）。
  /// 若該月已有手動輸入的「刷卡手續費」明細，則自動費用不計（避免與舊資料重複計算）。
  /// 有填自己費率的那幾種（ops 0370）照每天存好的算，其他照共用的費率。
  /// 算到元：畫面寫 8,108、底下存 8,107.6 的話，一季、一年加起來會跟逐月相加差 1 元（實測 2026-12-30 B07）
  double cardFee(MonthlySummary s) => hasManualCardFee ? 0 : ((s.card - s.cardOwn) * cardFeeRate + s.cardFee).roundToDouble();
  /// 外送平台抽成（ops 0237，公版：每天照當時的抽成 % 算好的合計）。
  /// 這個月已經手動記了「外送抽成／外送平台抽成」的支出，就不再自動算（避免重複）
  bool get hasManualDeliveryFee => _handEntered(const {'外送抽成', '外送平台抽成'});
  /// 公版叫「收款手續費」：照費率扣的不只信用卡，行動支付這類算在同一格的也算（BIZ-1218 #14）；兩家店照舊
  String get cardFeeName => AppConfig.selfSignup ? '收款手續費' : '刷卡手續費';
  /// 「× 2%」那一段：有的收款方式填了自己的費率時，兩邊分開寫（ops 0370）
  String cardFeeHow(MonthlySummary s, String shared) {
    final base = cardFeeDetail(s) ?? '刷卡 ${ntd(s.card)}';
    return s.cardOwn == 0
        ? '$base × $shared%'
        : '$base；自己填費率的 ${ntd(s.cardOwn)} 收 ${ntd(s.cardFee)}，其他 ${ntd(s.card - s.cardOwn)} × $shared%';
  }

  /// 收款手續費是哪幾個收款方式各收多少：「信用卡 0、行動支付 $30,000」（公版、有自己的收款方式才有）
  String? cardFeeDetail(MonthlySummary s) {
    if (!AppConfig.selfSignup || !lineSet.inUse || s.lineAmounts == null) return null;
    final ls = [for (final l in lineSet.pay) if (l.bucket == 'card') '${l.name} ${ntd(s.lineAmounts![l.id] ?? 0)}'];
    return ls.isEmpty ? null : ls.join('、');
  }
  double deliveryFee(MonthlySummary s) => hasManualDeliveryFee ? 0 : s.deliveryFee.roundToDouble();
  /// 有外送收入、抽成卻沒扣到（公版；測試報告 C-09：損益偏高、完全沒提醒）：還沒填 % 的收了多少；
  /// 都填了、以前的日子還沒重算的（[rateSet]）。自己記了抽成、抽成填 0＝沒有問題
  ({double amount, bool rateSet})? deliveryNotDeducted(MonthlySummary s) {
    if (!AppConfig.selfSignup || !lineSet.inUse || s.lineAmounts == null || hasManualDeliveryFee) return null;
    double got(bool Function(double? rate) where) =>
        [for (final l in lineSet.pay) if (l.isDelivery && where(l.feeRate)) s.lineAmounts![l.id] ?? 0].fold(0.0, (a, b) => a + b);
    final blank = got((r) => r == null);
    if (blank > 0) return (amount: blank, rateSet: false);
    final old = s.deliveryFee == 0 ? got((r) => (r ?? 0) > 0) : 0.0;
    return old > 0 ? (amount: old, rateSet: true) : null;
  }
  /// 現金短收（正＝少了、要扣；負＝溢收）：只算有填實點現金的日子（ops 0237，公版）
  double cashShort(MonthlySummary s) => -s.cashDiff;
  /// 自動進雜項的：刷卡手續費＋外送抽成＋現金短收（溢收是負的）
  double autoMisc(MonthlySummary s) => cardFee(s) + deliveryFee(s) + cashShort(s);
  /// 老闆視角：加進雜項的手動金額＝一次性雜項＋每月固定雜項＋刷卡手續費＋外送抽成（現金溢短收不算雜項成本率）
  /// 標了「差額待核對」的營業日（ops 0197；公版總覽的提醒條，老闆 2026-12-10）
  List<DateTime> gapDays = const [];
  double ownerMiscAdd(MonthlySummary s) => itemsOf('misc') + recurringOf('misc') + cardFee(s) + deliveryFee(s);

  /// 還缺什麼（匯出、年度報表最下面的提醒）
  List<String> get warnings => [
        if (rentBase == null && rentFromExpenses == 0) '尚未輸入租金',
        if (payrollBase == null) payrollMissing ? payrollHiddenNote : '尚未輸入人事',
        if (payrollAutoNote != null) '人事預估不完整：$payrollAutoNote',
        if (summary != null)
          if (deliveryNotDeducted(summary!) case final x?) '外送平台收了 ${ntd(x.amount)}，抽成${x.rateSet ? '還沒重算' : '還沒填 %'}，沒有扣',
      ];

  /// 匯出用的營業稅那幾列（ops 0288，公版有設課稅方式、稅率不是 0 才有）
  List<PlDetail> taxLines(MonthlySummary s) {
    final m = taxMode;
    if (!AppConfig.selfSignup || m == null || m.rate == 0) return const [];
    final t = salesTax(s);
    return [
      PlDetail('銷項稅額（${m.title}）', t.output),
      if (m == SalesTaxMode.general) PlDetail('進項稅額（有進項發票的進貨、支出）', -t.input),
      PlDetail(t.inputExceeds ? '應納營業稅（進項比較多，留抵不算）' : '應納營業稅', t.due),
      // 支出已經記了營業稅（ops 0361）：上面扣過，這裡減掉，不會扣兩次
      if (paidTax() != 0) PlDetail('已記在支出的營業稅（不重複扣）', -paidTax()),
    ];
  }

  /// 整張損益表（會計科目格式，ops 0142，老闆 2026-11-23），數字跟總覽「本月損益」同一算法
  AccountStatement statement(MonthlySummary s, {required String storeId, required String storeName}) {
    final features = StoreFeatures.ofStore(storeId), tax = taxLines(s);
    return accountStatementOf(
      accounts: accounts,
      storeLabel: plTitle ?? storeName,
      storeName: storeName,
      month: month,
      summary: s,
      multiLineRevenue: features.multiLineRevenue,
      payrollBase: payrollBase,
      rentBase: rentBase,
      cardFee: cardFee(s),
      deliveryFee: deliveryFee(s),
      cashShort: cashShort(s),
      items: [...items, ...autoItems],
      recurring: recurring,
      lineSet: lineSet,
      storeKind: features.storeKind,
      salesTax: tax,
      salesTaxDue: tax.isEmpty ? 0 : salesTax(s).due,
      salesTaxPaid: tax.isEmpty ? 0 : paidTax(),
      warnings: warnings,
    );
  }
}

/// 損益的租金沒填就沿用最近填的（公版一直都有；隱城跟待匯款一起，小城外不用）
bool carriesRent(String storeId) => AppConfig.selfSignup || StoreFeatures.ofStore(storeId).payableExtras;

/// 資料庫說沒有權限（不是斷線、也不是還沒有資料）
bool isDenied(Object e) => RegExp(r'code: 42501[,)]').hasMatch('$e');

/// 只有「這個身分看不到」「資料庫還沒有這個功能」當作沒有；其他的（斷線、逾時、資料庫忙）照樣往上丟，不然報表少了一塊沒有人知道
T? _noneIfDenied<T>(Object e) =>
    RegExp(r'code: (?:42501|42883|42P01|42703|PGRST202|PGRST204|PGRST205)[,)]').hasMatch('$e') ? null : throw e;

/// 讀好幾個月的損益（年度報表）：一個月一個月讀，不一次送幾十個請求；[onProgress]＝讀好幾個月了。
/// 要給記帳士的，讀不到任何一塊就整個丟錯、請他再試一次，不拿別的數字代替（Codex P2：總覽可以先畫出來再補，這裡不行）
Future<List<MonthBooks>> loadMonthBooks(Repository repo, String storeId, List<DateTime> months, {void Function(int done)? onProgress}) async {
  final shared = await Future.wait<dynamic>([
    repo.monthlySummaries(storeId, months),
    repo.recurringExpenseItems(storeId),
    repo.cardFeeRate(storeId),
    repo.plAccounts(storeId).then<List<PlAccount>>((v) => v, onError: (Object e) => _noneIfDenied<List<PlAccount>>(e) ?? const <PlAccount>[]),
    repo.plTitle(storeId).then<String?>((v) => v, onError: (Object e) => _noneIfDenied<String>(e)),
    repo.rentBarRate(storeId).then<(double, DateTime)?>((v) => v, onError: (Object e) => _noneIfDenied<(double, DateTime)>(e)),
    repo.revenueLines(storeId),
    if (AppConfig.selfSignup) ...[
      repo.salesTaxMode(storeId),
      repo.plMonthSettings(storeId, months),
    ],
  ]);
  final settings = AppConfig.selfSignup ? shared[8] as Map<DateTime, PlMonthSettings>? : null;
  // 每個月的刷卡費率、課稅方式、進項稅額：讀不到就照現在的算，以前的月份會全部算錯
  if (AppConfig.selfSignup && settings == null) throw Exception('message: 讀不到每個月的刷卡費率和課稅方式，請再試一次,');
  final out = <MonthBooks>[];
  for (final (i, m) in months.indexed) {
    var payrollHidden = false;
    final r = await Future.wait<dynamic>([
      repo.fixedCosts(storeId, m),
      repo.expenseItems(storeId, m),
      repo.payrollEstimate(storeId, m).then<PayrollEstimate?>((v) => v, onError: (Object e) {
        payrollHidden = isDenied(e);
        return _noneIfDenied<PayrollEstimate>(e);
      }),
      if (carriesRent(storeId)) repo.latestRent(storeId, m) else Future<(double, DateTime)?>.value(null),
      if (AppConfig.selfSignup) repo.employerInsMonth(storeId, m),
    ]);
    // 同總覽的單月匯出（GPT CR-AC-35）：讀不到勞健保公司負擔，損益會少一筆，看不出來
    if (AppConfig.selfSignup && r[4] == null) throw Exception('message: 讀不到勞健保公司負擔，請再試一次,');
    out.add(MonthBooks()
      ..month = m
      ..summary = (shared[0] as List<MonthlySummary>)[i]
      ..recurring = shared[1] as List<RecurringExpenseItem>
      ..cardFeeRate = shared[2] as double
      ..accounts = shared[3] as List<PlAccount>
      ..plTitle = shared[4] as String?
      ..rentBar = shared[5] as (double, DateTime)?
      ..lineSet = shared[6] as RevenueLineSet
      ..taxMode = AppConfig.selfSignup ? shared[7] as SalesTaxMode? : null
      ..applyMonthSettings(settings?[DateTime(m.year, m.month)])
      ..fixed = r[0] as FixedCosts
      ..items = r[1] as List<ExpenseItem>
      ..payrollEst = r[2] as PayrollEstimate?
      ..payrollHidden = payrollHidden
      ..employerIns = AppConfig.selfSignup ? r[4] as EmployerInsMonth? : null
      ..carryRent(r[3] as (double, DateTime)?));
    onProgress?.call(i + 1);
  }
  return out;
}
