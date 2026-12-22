// 整月待匯款明細（ops 0224，老闆 2026-12-08）：員工薪資、月結廠商、租金、固定支出；
// 一筆一筆標「已匯款」、到期當天 10:00 提醒（0264）；只有老闆。公版和兩家店都有。
// 「某個月」＝損益的那個月的帳，下個月付（例：3 月的薪資、3 月的月結進貨，4 月匯）。
import '../config.dart';
import 'models.dart';
import 'saas_words.dart';
import 'vendor_rules.dart';

/// 四種（設定每月幾號付用這四種）
const payableKinds = ['salary', 'vendor', 'rent', 'fixed'];
const payableKindLabels = {
  'salary': '員工薪資',
  'vendor': '月結廠商',
  'rent': '租金',
  'fixed': '雜項（其他支出）', // ops 0262：帳務「其他支出」勾了列入雜項的
  'manual': '手動加的',
};

/// 畫面上面的分頁（老闆 2026-12-08「像公版的帳務那樣分類，分廠商跟薪資、租金、其他」）：
/// 其他＝固定支出＋手動加的（ops 0226）
const payableTabs = ['vendor', 'salary', 'rent', 'other'];
const payableTabLabels = {
  'vendor': '廠商',
  'salary': '薪資',
  'rent': '租金',
  'other': '其他',
};
String payableTabOf(String kind) => switch (kind) {
      'vendor' || 'salary' || 'rent' => kind,
      _ => 'other',
    };

/// 這個分頁的那幾筆（其他：固定支出在前、手動加的在後）
List<PayableItem> payablesInTab(List<PayableItem> items, String tab) {
  final list = [
    for (final i in items)
      if (payableTabOf(i.kind) == tab && i.kind != 'manual') i,
    if (tab == 'other')
      for (final i in items)
        if (i.kind == 'manual') i,
  ];
  // 薪資、廠商：金額從高到低（老闆 2026-12-09）；廠商畫面上再照類別分段（vendorPayableGroups）
  if (tab == 'salary' || tab == 'vendor') list.sort((a, b) => b.amount.compareTo(a.amount));
  return list;
}

class PayableItem {
  final String key;
  final String kind;
  final String name;
  final String detail;
  // 伺服器比對原文。公版畫面換詞不能改掉合併廠商名稱（NEW-17）。
  final String? _originalDetail;
  /// 0324 已啟用月結對帳的收款群組版本。金額沒變的換單、重新核對也要擋舊畫面。
  final String? checkVersion;
  final double amount;
  final DateTime dueDate;
  final String? payee;
  final String? bank;
  final String? account;
  final bool paid;

  /// 月結進貨全部核銷過＝已付款（不用另外標，也不能在這裡取消）
  final bool autoPaid;
  final DateTime? paidAt;

  /// 標已匯款時的金額；之後金額變了，畫面提醒
  final double? paidAmount;
  const PayableItem({
    required this.key,
    required this.kind,
    required this.name,
    this.detail = '',
    String? originalDetail,
    this.checkVersion,
    required this.amount,
    required this.dueDate,
    this.payee,
    this.bank,
    this.account,
    this.paid = false,
    this.autoPaid = false,
    this.paidAt,
    this.paidAmount,
  }) : _originalDetail = originalDetail;

  factory PayableItem.fromRow(Map<String, dynamic> r) => PayableItem(
        key: r['item_key'] as String,
        kind: r['kind'] as String,
        name: r['name'] as String? ?? '',
        detail: sw(r['detail'] as String? ?? ''),
        originalDetail: r['detail'] as String?,
        checkVersion: r['check_version'] as String?,
        amount: (r['amount'] as num?)?.toDouble() ?? 0,
        dueDate: DateTime.parse(r['due_date'] as String),
        payee: r['payee'] as String?,
        bank: r['bank'] as String?,
        account: r['account'] as String?,
        paid: r['paid'] == true,
        autoPaid: r['auto_paid'] == true,
        paidAt: r['paid_at'] == null
            ? null
            : DateTime.parse(r['paid_at'] as String).toLocal(),
        paidAmount: (r['paid_amount'] as num?)?.toDouble(),
      );

  PayableItem copyWith({
    bool? paid,
    double? paidAmount,
    String? payee,
    String? bank,
    String? account,
  }) =>
      PayableItem(
        key: key,
        kind: kind,
        name: name,
        detail: detail,
        originalDetail: _originalDetail,
        checkVersion: checkVersion,
        amount: amount,
        dueDate: dueDate,
        payee: payee ?? this.payee,
        bank: bank ?? this.bank,
        account: account ?? this.account,
        paid: paid ?? this.paid,
        autoPaid: autoPaid,
        paidAt: paid == true ? DateTime.now() : (paid == false ? null : paidAt),
        paidAmount: paid == false ? null : (paidAmount ?? this.paidAmount),
      );

  /// 標了已匯款之後金額又變了（例如薪資重新發布、又多記了一筆進貨）
  bool get changed =>
      paid && !autoPaid && paidAmount != null && paidAmount != amount;

  /// 租金、固定支出的收款人、帳號在這裡填（薪資照員工資料、廠商照廠商資料；手動加的在那一筆裡改）。
  /// 照代號認，跟資料庫 payable_payee_set 收的一樣：手動加的（man:）、勞健保（ins）資料庫不收，
  /// 原本照樣放「填收款帳號」，按了存不進去（GPT CR-AC-31）
  bool get payeeEditable => RegExp(r'^(rent_base$|rec:|exp:)').hasMatch(key);

  /// 合併匯款時「含哪幾家」（說明最後的「含 A、B」；資料庫 payable_mark 用同一段比對）
  String? get mergedMembers => RegExp(r'含 (.*)$').firstMatch(_originalDetail ?? detail)?.group(1);

  /// 手動加的那一筆的 id（ops 0226，key 'man:<id>'）；不是手動加的回 null
  String? get manualId => key.startsWith('man:') ? key.substring(4) : null;

  /// 收款帳號那一行（沒有＝null）
  String? get accountText {
    final parts = [
      if ((payee ?? '').trim().isNotEmpty) payee!.trim(),
      if ((bank ?? '').trim().isNotEmpty)
        kind == 'salary' ? '銀行代碼 ${bank!.trim()}' : bank!.trim(),
      if ((account ?? '').trim().isNotEmpty) account!.trim(),
    ];
    return parts.isEmpty ? null : parts.join('・');
  }

  /// 到期了還沒付（[today] 是營業日的今天）
  bool overdue(DateTime today) =>
      !paid && dueDate.isBefore(DateTime(today.year, today.month, today.day));

  /// 3 天內到期、還沒付
  bool dueSoon(DateTime today) {
    final t = DateTime(today.year, today.month, today.day);
    return !paid && !dueDate.isBefore(t) && dueDate.difference(t).inDays <= 3;
  }
}

/// 一個月的合計
class PayablesTotal {
  final double total;
  final double unpaid;
  final int unpaidCount;
  const PayablesTotal(this.total, this.unpaid, this.unpaidCount);
  factory PayablesTotal.of(Iterable<PayableItem> items) {
    var t = 0.0, u = 0.0, n = 0;
    for (final i in items) {
      t += i.amount;
      if (!i.paid) {
        u += i.amount;
        n++;
      }
    }
    return PayablesTotal(t, u, n);
  }
}

/// 照種類分好（沒有的種類不列）
Map<String, List<PayableItem>> payablesByKind(List<PayableItem> items) => {
      for (final k in payableKinds)
        if (items.any((i) => i.kind == k))
          k: [
            for (final i in items)
              if (i.kind == k) i,
          ],
    };

/// 每月幾號付（那個月沒有那天＝月底）
class PayableSettings {
  final int salaryDay;
  final int rentDay;
  final int fixedDay;
  final int vendorDay;
  const PayableSettings({
    this.salaryDay = 5,
    this.rentDay = 5,
    this.fixedDay = 10,
    this.vendorDay = 10,
  });
  factory PayableSettings.fromRow(Map<String, dynamic> r) => PayableSettings(
        salaryDay: (r['salary_day'] as num?)?.toInt() ?? 5,
        rentDay: (r['rent_day'] as num?)?.toInt() ?? 5,
        fixedDay: (r['fixed_day'] as num?)?.toInt() ?? 10,
        vendorDay: (r['vendor_day'] as num?)?.toInt() ?? 10,
      );
}

/// 日期欄位的檢查：1～31 的整數，空白或其他回錯誤訊息
String? payableDayError(String raw) {
  final n = int.tryParse(raw.trim());
  return n == null || n < 1 || n > 31 ? '請填 1～31' : null;
}

/// 手動加的待匯款（ops 0226）：App 其他地方沒記的錢（勞健保費、營業稅、還借款、押金…）
/// [fromMonth]／[untilMonth]：從哪個月的帳到哪個月的帳（帳下個月付）；只有這個月＝兩個一樣；每個月都有＝[untilMonth] 空白
class PayableManual {
  final String? id;
  final String? requestId;
  final String? updatedAtRaw;
  final String name;
  final double amount;
  final int payDay;
  final bool recurring;
  final DateTime? fromMonth;
  final DateTime? untilMonth;
  final String? payee;
  final String? bank;
  final String? account;
  final String? note;
  /// 'rent'＝放「租金」分頁、'other'＝放「其他」（ops 0227：租金不再自動列，手動加的租金放租金分頁）
  final String category;
  const PayableManual({
    this.id,
    this.requestId,
    this.updatedAtRaw,
    required this.name,
    required this.amount,
    required this.payDay,
    this.recurring = false,
    this.fromMonth,
    this.untilMonth,
    this.payee,
    this.bank,
    this.account,
    this.note,
    this.category = 'other',
  });

  factory PayableManual.fromRow(Map<String, dynamic> r) => PayableManual(
        id: r['id'] as String?,
        requestId: r['request_id'] as String?,
        updatedAtRaw: r['updated_at'] as String?,
        name: r['name'] as String? ?? '',
        amount: (r['amount'] as num?)?.toDouble() ?? 0,
        payDay: (r['pay_day'] as num?)?.toInt() ?? 10,
        recurring: r['recurring'] == true,
        fromMonth: r['from_month'] == null ? null : DateTime.parse(r['from_month'] as String),
        untilMonth: r['until_month'] == null ? null : DateTime.parse(r['until_month'] as String),
        payee: r['payee'] as String?,
        bank: r['bank'] as String?,
        account: r['account'] as String?,
        note: r['note'] as String?,
        category: r['category'] == 'rent' ? 'rent' : 'other',
      );
}

/// 薪資、月結廠商「已校對完」（ops 0227）：打開之後那個月的才帶進待匯款。老闆、店長按
const payableConfirmKinds = ['salary', 'vendor'];

/// 0324 的月份不再由整月開關決定哪些廠商可付。與薪資校對互不影響。
bool usesVendorChecks(Set<String>? confirms, String kind) =>
    kind == 'vendor' && (confirms?.contains('vendor_checks') ?? false);

const vendorChecksNote = '本月逐家對帳，完成才列入待匯款。合併匯款要整組完成。已匯款的紀錄會保留。';
const payableConfirmLabels = {'salary': '薪資', 'vendor': '月結廠商'};

String salaryPeriodText(DateTime month) {
  final next = DateTime(month.year, month.month + 1);
  final year = next.year == month.year ? '' : '${next.year} 年 ';
  return '${month.month} 月薪資・預計 $year${next.month} 月付';
}

/// 公版寫白話（「整月按進貨合計列款」看不懂；驗收 2026-12-22）；兩家店照舊
String confirmSwitchTitle(String kind, int month) => kind == 'vendor'
    ? (AppConfig.selfSignup ? '每一家都照進貨金額付' : '整月按進貨合計列款')
    : '把 $month 月實發薪資列入待匯款';

/// 月結廠商整月開關下面那行說明
String vendorListingHint(bool on) => on
    ? '全部廠商照進貨金額列入，有變動會跟著更新'
    : AppConfig.selfSignup
        ? '不用一家一家對帳單，打開就全部列入待匯款'
        : '一次列入所有廠商，不採用暫存的帳單金額';

String salaryListingHint(bool on) => on
    ? '已列入待匯款，金額隨薪資更新。匯款後再勾選已匯款。'
    : '開啟後只列出待匯款項，不會自動匯款。';

/// 打開「薪資已校對完」之前要先問的話（第二輪實測 8：薪資還是草稿也照樣打得開）；不用問回 null
String? salaryConfirmWarning(String? payrollStatus, int month) => payrollStatus == 'published'
    ? null
    : payrollStatus == null
        ? '$month 月的薪資還沒建立。打開之後待匯款的薪資會是 0，確定已經校對完了？'
        : '$month 月的薪資還是草稿、還沒發布給員工，金額之後可能還會改。確定已經校對完了？';


/// 手動加一筆的檢查：回 {欄位: 錯誤}（空的＝可以存）
Map<String, String> payableManualErrors({required String name, required String amount, required String day}) {
  final e = <String, String>{};
  final n = name.trim();
  if (n.isEmpty) e['name'] = '請填名稱';
  if (n.length > 40) e['name'] = '名稱最多 40 個字';
  final a = double.tryParse(amount.replaceAll(',', '').trim());
  if (a == null || a.round() <= 0 || a > 99999999) e['amount'] = '請填 1～99,999,999';
  final d = payableDayError(day);
  if (d != null) e['day'] = d;
  return e;
}


/// 待匯款「看各類別明細」：某家月結廠商這個月照類別分（老闆 2026-12-09：待匯款同一家合併一行，點進去看各類別）
class VendorCategoryPart {
  VendorCategoryPart(this.category);
  final String category;
  final List<Purchase> items = [];
  double total = 0;
}

/// 跟帳務的月結廠商卡同一套：零用金、被取代、日報表已記的不算；類別照設定的順序、舊類別照 displayAs 合併；廠商用 [vendorGroupName]
List<VendorCategoryPart> vendorCategoryBreakdown(
    List<Purchase> purchases, List<CostCategory> cats, VendorRules rules, String vendor) {
  final names = {for (final c in cats) c.code: c.name};
  final displayAs = {for (final c in cats) if (c.displayAs != null) c.code: c.displayAs!};
  final by = <String, VendorCategoryPart>{};
  for (final p in purchases) {
    if (p.paidBy != 'vendor' || !p.counted) continue;
    if (vendorGroupName(p, rules) != vendor) continue;
    final code = displayAs[p.categoryCode] ?? p.categoryCode;
    by.putIfAbsent(code, () => VendorCategoryPart(names[code] ?? code))
      ..items.add(p)
      ..total += p.amount;
  }
  final codes = by.keys.toList()..sort(categoryOrder(cats));
  return [
    for (final c in codes) by[c]!..items.sort((a, b) => a.purchaseDate.compareTo(b.purchaseDate)),
  ];
}

/// 類別的先後（老闆 2026-12-09）：酒水 → 餐食 → 雜項（照類別的 costGroup：drink、coffee、food、ramen，其他最後），
/// 同一組照設定的順序。帳務的月結廠商卡、待匯款的廠商、看各類別明細都用這個
int Function(String, String) categoryOrder(List<CostCategory> cats) {
  const rank = {'drink': 0, 'coffee': 1, 'food': 2, 'ramen': 3};
  final idx = {for (final (i, c) in cats.indexed) c.code: i};
  final group = {for (final c in cats) c.code: c.costGroup};
  int r(String code) => rank[group[code]] ?? (group.containsKey(code) ? 4 : 5);
  return (a, b) {
    final c = r(a).compareTo(r(b));
    return c != 0 ? c : (idx[a] ?? 999).compareTo(idx[b] ?? 999);
  };
}

/// 待匯款的廠商照類別分段（老闆 2026-12-09：酒水、餐食、雜項，各段金額從高到低）。
/// 同一家跨類別只列一次，放在這家金額最多的那個類別；找不到進貨的放最後「其他」。
/// [payee]：這個月的「同一個收款人」合併（[payeeMapFor]），併過去的那家的進貨算在收款廠商身上。
List<(String, List<PayableItem>)> vendorPayableGroups(
    List<PayableItem> vendors, List<Purchase> purchases, List<CostCategory> cats, VendorRules rules,
    {Map<String, String> payee = const {}}) {
  final names = {for (final c in cats) c.code: c.name};
  final displayAs = {for (final c in cats) if (c.displayAs != null) c.code: c.displayAs!};
  final sums = <String, Map<String, double>>{};
  for (final p in purchases) {
    if (p.paidBy != 'vendor' || !p.counted) continue;
    final code = displayAs[p.categoryCode] ?? p.categoryCode;
    final m = sums.putIfAbsent(payeeOf(vendorGroupName(p, rules), payee), () => {});
    m[code] = (m[code] ?? 0) + p.amount;
  }
  final order = categoryOrder(cats);
  final main = <String, String>{};
  for (final e in sums.entries) {
    final codes = e.value.keys.toList()
      ..sort((a, b) {
        final c = e.value[b]!.compareTo(e.value[a]!);
        return c != 0 ? c : order(a, b);
      });
    main[e.key] = codes.first;
  }
  final by = <String, List<PayableItem>>{};
  for (final v in vendors) {
    by.putIfAbsent(main[v.name] ?? '', () => []).add(v);
  }
  final codes = by.keys.where((c) => c.isNotEmpty).toList()..sort(order);
  return [
    for (final c in codes) (names[c] ?? c, by[c]!..sort((a, b) => b.amount.compareTo(a.amount))),
    if (by.containsKey('')) ('其他', by['']!..sort((a, b) => b.amount.compareTo(a.amount))),
  ];
}

/// 同一個收款人的不同廠商合併成一筆匯款（ops 0231，老闆 2026-12-09：小郭、小郭佣金匯給同一個人）。
/// [name]（待匯款上看到的廠商名稱）從 [fromMonth] 那個月的帳起併到 [target] 一起匯；只影響待匯款，帳務、進貨頁照舊分開。
class PayableVendorMerge {
  final String name;
  final String target;
  final DateTime fromMonth;
  const PayableVendorMerge({required this.name, required this.target, required this.fromMonth});
  factory PayableVendorMerge.fromRow(Map<String, dynamic> r) => PayableVendorMerge(
        name: r['name'] as String,
        target: r['target'] as String,
        fromMonth: DateTime.parse(r['from_month'] as String),
      );
}

/// 那個月有效的合併：原本的名稱（小寫）→ 收款廠商
Map<String, String> payeeMapFor(List<PayableVendorMerge> merges, DateTime month) {
  final m = DateTime(month.year, month.month);
  return {
    for (final x in merges)
      if (!x.fromMonth.isAfter(m)) x.name.toLowerCase(): x.target,
  };
}

/// 這家廠商的錢匯給誰（沒合併＝自己）
String payeeOf(String vendor, Map<String, String> payee) => payee[vendor.toLowerCase()] ?? vendor;

/// 那個月併到 [target] 的那幾家（照名稱排，跟資料庫的說明同一個順序）
List<String> mergedInto(String target, List<PayableVendorMerge> merges, DateTime month) {
  final m = DateTime(month.year, month.month);
  final t = target.toLowerCase();
  return [
    for (final x in merges)
      if (!x.fromMonth.isAfter(m) && x.target.toLowerCase() == t) x.name,
  ]..sort();
}

/// 合併那一筆的明細：收款廠商自己、併過來的每一家，各自照類別分（[vendorCategoryBreakdown]）；這個月沒進貨的那家不列
class PayeePart {
  PayeePart(this.vendor, this.parts);
  final String vendor;
  final List<VendorCategoryPart> parts;
  double get total => parts.fold(0.0, (t, p) => t + p.total);
}

List<PayeePart> payeeBreakdown(
    List<Purchase> purchases, List<CostCategory> cats, VendorRules rules, String target, List<String> members) {
  // 名稱的大小寫照進貨上的寫法（合併設定比對不分大小寫）
  final names = <String, String>{};
  for (final p in purchases) {
    if (p.paidBy != 'vendor' || !p.counted) continue;
    final n = vendorGroupName(p, rules);
    names.putIfAbsent(n.toLowerCase(), () => n);
  }
  final out = <PayeePart>[];
  for (final v in [target, ...members]) {
    final n = names[v.toLowerCase()];
    if (n == null) continue;
    final parts = vendorCategoryBreakdown(purchases, cats, rules, n);
    if (parts.isNotEmpty) out.add(PayeePart(n, parts));
  }
  return out;
}
