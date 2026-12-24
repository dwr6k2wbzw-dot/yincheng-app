// 損益表（ops 0142，老闆 2026-11-23 第二版）：維持 營業收入／進貨／雜項／租金／人事 五大項＋本期淨利；
// 雜項裡照會計科目分組，科目那一行是合計，兩筆以上時下面逐筆列出明細；
// 占營收 % 只在各大項的合計和本期淨利；不放括號說明和說明欄。
// 只負責把數字排好（純 Dart，可測試）；Excel 排版在 services/pl_export.dart。

import 'models.dart';

class PlDetail {
  final String label;
  final double amount;
  const PlDetail(this.label, this.amount);
}

class PlAccountRow {
  final String name;
  final double amount;
  final String note; // 備註（這個科目底下每一筆的備註，用「；」接起來）
  final List<PlDetail> details; // 兩筆以上才有
  const PlAccountRow(this.name, this.amount, this.note, this.details);
}

class AccountStatement {
  final String title; // 例：小城外(一店)_10月份損益表
  final String sheetName;
  final String fileName;
  final List<PlDetail> revenue;
  final double revenueTotal;
  final List<PlDetail> purchase;
  final double purchaseTotal;
  final List<PlAccountRow> misc; // 雜項：照科目分組
  final double miscTotal;
  final List<PlDetail> rent;
  final double rentTotal;
  final List<PlDetail> payroll;
  final double payrollTotal;
  final List<String> warnings;
  /// 營業稅（ops 0288，公版有設課稅方式才有）：銷項、進項、應納；本期淨利下面多一列「扣營業稅後淨利」
  final List<PlDetail> salesTax;
  final double salesTaxDue;

  /// 這個月已經記在支出裡的營業稅（ops 0361）：上面扣過了，扣營業稅時不再扣一次
  final double salesTaxPaid;
  const AccountStatement({
    required this.title,
    required this.sheetName,
    required this.fileName,
    required this.revenue,
    required this.revenueTotal,
    required this.purchase,
    required this.purchaseTotal,
    required this.misc,
    required this.miscTotal,
    required this.rent,
    required this.rentTotal,
    required this.payroll,
    required this.payrollTotal,
    this.warnings = const [],
    this.salesTax = const [],
    this.salesTaxDue = 0,
    this.salesTaxPaid = 0,
  });
  double get profit => revenueTotal - purchaseTotal - miscTotal - rentTotal - payrollTotal;
  double get profitAfterTax => profit - salesTaxDue + salesTaxPaid;
  double share(double v) => revenueTotal == 0 ? 0 : v / revenueTotal;
}

/// 一筆支出（還沒歸到科目）
class PlEntry {
  final String? accountId;
  final String? autoKind; // 自動進來的：payroll_base、rent_base、card_fee、purchase_misc
  final String label;
  final double amount;
  final String? note;
  const PlEntry({this.accountId, this.autoKind, required this.label, required this.amount, this.note});
}

/// 把支出照科目排好（只列有金額的科目）。找不到科目的（沒選、自動項目沒有對應的科目）放在最後「未選科目」，不會不見；
/// 只有一筆時把名稱寫出來（「未選科目：網路費」，第 5 批 C-32：原本看不出是哪一筆）。
List<PlAccountRow> groupByAccount(List<PlAccount> accounts, List<PlEntry> entries) {
  final sorted = [...accounts]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
  final byId = {for (final a in sorted) a.id: a};
  final byAuto = {for (final a in sorted) if (a.autoKind != null) a.autoKind!: a};
  final buckets = <String, List<PlEntry>>{};
  final orphan = <PlEntry>[];
  final own = <String, List<PlEntry>>{}; // 自動算、沒有對應科目的（外送抽成、現金溢短收，ops 0237）：自己一列
  for (final e in entries) {
    final a = e.accountId != null ? byId[e.accountId] : (e.autoKind != null ? byAuto[e.autoKind] : null);
    if (a == null && e.accountId == null && const {'delivery_fee', 'cash_short'}.contains(e.autoKind)) {
      if (e.amount != 0) own.putIfAbsent(e.label, () => []).add(e);
    } else if (a == null) {
      if (e.amount != 0) orphan.add(e);
    } else {
      buckets.putIfAbsent(a.id, () => []).add(e);
    }
  }
  PlAccountRow row(String name, List<PlEntry> es) {
    final shown = es.where((e) => e.amount != 0).toList();
    return PlAccountRow(
      name,
      es.fold(0.0, (t, e) => t + e.amount),
      [for (final e in es) if ((e.note ?? '').trim().isNotEmpty) e.note!.trim()].join('；'),
      shown.length > 1 ? [for (final e in shown) PlDetail(e.label, e.amount)] : const [],
    );
  }

  return [
    // 只列這一區有金額的科目
    for (final a in sorted)
      if ((buckets[a.id] ?? const []).any((e) => e.amount != 0)) row(a.name, buckets[a.id]!),
    for (final e in own.entries) row(e.key, e.value),
    if (orphan.isNotEmpty) row(orphan.length == 1 ? '未選科目：${orphan.first.label}' : '未選科目', orphan),
  ];
}

/// 營業收入：小城外（營收分四項的店）＝調酒／咖啡／拉麵（＋訂金）；其他店＝調酒／餐食。
/// 名稱照老闆的損益表（老闆 2026-11-23 附圖；App 畫面上小城外的「調酒」叫「酒吧」）。合計一律＝當月營收。
/// 用自己分類的店（ops 0185）照自己的營收分類（「飲品收入」「甜點收入」…）
List<PlDetail> revenueLines(MonthlySummary s, {required bool multiLine, RevenueLineSet lineSet = RevenueLineSet.empty}) {
  final amounts = s.lineAmounts;
  final lines = lineSet.inUse && amounts != null
      ? [for (final l in lineSet.shown('sale', amounts)) PlDetail('${l.name}收入', amounts[l.id] ?? 0)]
      : multiLine
      ? [
          PlDetail('調酒收入', s.drinksRevenue + s.foodRevenue + s.projectAmount),
          PlDetail('咖啡收入', s.coffeeRevenue),
          PlDetail('拉麵收入', s.ramenRevenue),
          if (s.deposit != 0) PlDetail('訂金收入', s.deposit),
        ]
      : [
          PlDetail('調酒收入', s.drinksRevenue),
          PlDetail('餐食收入', s.foodRevenue),
          if (s.projectAmount != 0) PlDetail('專案收入', s.projectAmount),
        ];
  // 退款／折讓（ops 0288）：記在退款那天、從營收扣，這裡列一行負的，合計才對得起來
  final refund = [if (s.refund != 0) PlDetail('退款／折讓', -s.refund)];
  final rest = s.revenue - [...lines, ...refund].fold(0.0, (t, l) => t + l.amount);
  // 沒分到類的：用自己分類的店叫「未分類」，跟總覽、營收頁同一個名字（第 5 批 C-32）
  return [...lines, if (rest.round() != 0) PlDetail(lineSet.inUse && amounts != null ? '未分類' : '其他收入', rest), ...refund];
}

/// 進貨成本：酒水、餐食（不含算進雜項的類別；雜項類進貨在「其他費用-雜項」）。
/// 兩組的名稱照店型（ops 0185：咖啡廳＝飲品、餐點…；沒有店型＝酒水、餐食）
List<PlDetail> purchaseLines(MonthlySummary s, {String? storeKind}) {
  final rest = s.purchaseCost - s.drinkCost - s.foodCost;
  final n = costGroupNames(storeKind);
  return [
    PlDetail(n.drink, s.drinkCost),
    PlDetail(n.food, s.foodCost),
    if (rest.round() != 0) PlDetail('其他進貨', rest),
  ];
}

String plTitle(String storeLabel, DateTime month) => '${storeLabel}_${month.month}月份損益表';

/// 基底那一筆的名稱：照自動歸進來的科目，拿掉「租金支出-」（兩家店）或「房租支出-」和括號（例：租金支出-世代(營業提成) → 世代營業提成）
String baseLabel(List<PlAccount> accounts, String autoKind, String fallback) {
  final a = accounts.where((x) => x.autoKind == autoKind).firstOrNull;
  if (a == null) return fallback;
  final n = a.name.replaceFirst(RegExp(r'^(租金|房租)支出-'), '').replaceAll(RegExp(r'[()（）]'), '').trim();
  return n.isEmpty ? fallback : n;
}

/// 組出整張損益表（跟總覽「本月損益」卡片同一算法：營收 − 進貨（不含雜項類）− 雜項 − 租金 − 人事；
/// 每一筆照它選的大項放，雜項裡再照科目分組）
AccountStatement accountStatementOf({
  required List<PlAccount> accounts,
  required String storeLabel,
  required String storeName,
  required DateTime month,
  required MonthlySummary summary,
  required bool multiLineRevenue,
  required double? payrollBase,
  required double? rentBase,
  required double cardFee,
  double deliveryFee = 0,
  double cashShort = 0,
  required List<ExpenseItem> items,
  required List<RecurringExpenseItem> recurring,
  List<String> warnings = const [],
  RevenueLineSet lineSet = RevenueLineSet.empty,
  String? storeKind,
  List<PlDetail> salesTax = const [],
  double salesTaxDue = 0,
  double salesTaxPaid = 0,
}) {
  final misc = <PlEntry>[
    PlEntry(autoKind: 'purchase_misc', label: '進貨雜項', amount: summary.miscCost),
    if (cardFee != 0) PlEntry(autoKind: 'card_fee', label: '刷卡手續費', amount: cardFee),
    // 外送抽成（ops 0237）：有「外送平台抽成」科目就放那裡，沒有就自己一列；現金溢短收自己一列（溢收是負的）
    if (deliveryFee != 0)
      PlEntry(
          accountId: accounts.where((a) => a.name == '外送平台抽成').firstOrNull?.id,
          autoKind: 'delivery_fee',
          label: '外送抽成',
          amount: deliveryFee),
    if (cashShort != 0) PlEntry(autoKind: 'cash_short', label: cashShort > 0 ? '現金短收' : '現金溢收', amount: cashShort),
  ];
  final rent = <PlDetail>[
    if (rentBase != null) PlDetail(baseLabel(accounts, 'rent_base', '房租'), rentBase),
  ];
  final payroll = <PlDetail>[
    if (payrollBase != null) PlDetail(baseLabel(accounts, 'payroll_base', '薪資'), payrollBase),
  ];
  void add(String category, String? accountId, String label, double amount, String? note) {
    if (category == 'misc') {
      misc.add(PlEntry(accountId: accountId, label: label, amount: amount, note: note));
    } else if (amount != 0) {
      (category == 'rent' ? rent : payroll).add(PlDetail(label, amount));
    }
  }

  for (final it in recurring) {
    add(it.category, it.accountId, it.name, it.amountFor(month), it.note);
  }
  for (final it in items) {
    add(it.category, it.accountId, it.name, it.amount, it.note);
  }
  double sum(Iterable<double> v) => v.fold(0.0, (t, x) => t + x);
  final m = month.month.toString().padLeft(2, '0');
  return AccountStatement(
    title: plTitle(storeLabel, month),
    sheetName: '損益表',
    fileName: '${storeName}_損益表_${month.year}-$m.xlsx',
    revenue: revenueLines(summary, multiLine: multiLineRevenue, lineSet: lineSet),
    revenueTotal: summary.revenue,
    purchase: purchaseLines(summary, storeKind: storeKind),
    purchaseTotal: summary.purchaseCost,
    misc: groupByAccount(accounts, misc),
    miscTotal: sum(misc.map((e) => e.amount)),
    rent: rent,
    rentTotal: sum(rent.map((e) => e.amount)),
    payroll: payroll,
    payrollTotal: sum(payroll.map((e) => e.amount)),
    warnings: warnings,
    salesTax: salesTax,
    salesTaxDue: salesTaxDue,
    salesTaxPaid: salesTaxPaid,
  );
}
