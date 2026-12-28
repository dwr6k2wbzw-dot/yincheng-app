// 整月待匯款明細（ops 0224，老闆 2026-12-08）：員工薪資、月結廠商、租金、固定支出；
// 一筆一筆標「已匯款」、到期當天 10:00 提醒（0264）；只有老闆。公版和兩家店都有。
// 「某個月」＝損益的那個月的帳，下個月付（例：3 月的薪資、3 月的月結進貨，4 月匯）。
import 'models.dart';
import 'saas_words.dart';
import 'vendor_rules.dart';
import 'package:yincheng_ops/zg_now.dart';

/// 四種（設定每月幾號付用這四種）
const payableKinds = ['salary', 'vendor', 'rent', 'fixed'];
const payableKindLabels = {
  'salary': '員工薪資',
  'vendor': '月結廠商',
  'rent': '租金',
  'fixed': '雜項（其他支出）', // ops 0262：帳務「其他支出」勾了列入雜項的（列入租金、列入薪資的在那兩頁）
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

/// 這個分頁的那幾筆（其他：固定支出在前、手動加的在後；薪資：員工在前、其他支出列進來的在後）
List<PayableItem> payablesInTab(List<PayableItem> items, String tab) {
  final list = [
    for (final i in items)
      if (payableTabOf(i.kind) == tab && i.kind != 'manual') i,
    if (tab == 'other')
      for (final i in items)
        if (i.kind == 'manual') i,
  ];
  // 薪資、廠商：金額從高到低（老闆 2026-12-09）；廠商畫面上再照類別分段（vendorPayableGroups）
  if (tab == 'salary' || tab == 'vendor') {
    list.sort((a, b) => a.fromExpense == b.fromExpense ? b.amount.compareTo(a.amount) : (a.fromExpense ? 1 : -1));
  }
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
        paidAt: paid == true ? zgNow() : (paid == false ? null : paidAt),
        paidAmount: paid == false ? null : (paidAmount ?? this.paidAmount),
      );

  /// 還要匯多少：還沒匯＝整筆；匯過之後金額變多（廠商又補一張單、薪資重新發布）＝差的那一點。
  /// 原本整筆當成匯過，上面的「還沒匯」少 3,000（測試報告 C-21）
  double get owed {
    if (!paid) return amount;
    if (autoPaid || paidAmount == null) return 0;
    return amount > paidAmount! ? amount - paidAmount! : 0;
  }

  /// 匯過之後金額變少（記了退貨、改少了）：多匯了多少
  double get overpaid =>
      paid && !autoPaid && paidAmount != null && paidAmount! > amount ? paidAmount! - amount : 0;

  /// 匯過了，也不用再補
  bool get settled => paid && owed == 0;

  /// 匯過之後進貨變了、帳務還沒重新核對：核對好才能再勾（資料庫 payable_mark_checked 也擋；ops 0361）
  bool get needsRecheck => paid && (_originalDetail ?? detail).contains('請到帳務重新核對');

  /// 帳務「其他支出明細」列進來的（每月固定 rec:、這個月記的 exp:；ops 0262）
  bool get fromExpense => key.startsWith('rec:') || key.startsWith('exp:');

  /// 員工薪資，照薪資單來的。其他支出「列入薪資」的（ops 0381）也在薪資那一頁，但它是一筆支出：
  /// 勾已匯款不用核對薪資、收款帳號在待匯款填、看不到薪資的人也看得到
  bool get isStaffPay => kind == 'salary' && !fromExpense;

  /// 這一筆是哪一種（分頁裡的小標、匯出）
  String get kindLabel => kind == 'salary' && fromExpense ? '薪資（其他支出）' : payableKindLabels[kind] ?? kind;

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
        isStaffPay ? '銀行代碼 ${bank!.trim()}' : bank!.trim(),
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
      if (!i.settled) {
        u += i.owed;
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

  /// 其他支出選了列入哪一種（[ExpenseItem.payableKindLabels]），沒有自己選日期就照那一種的付款日
  int dayOf(String kind) => switch (kind) { 'rent' => rentDay, 'salary' => salaryDay, _ => fixedDay };
}

/// 營業稅兩個月一期，單數月 15 號前繳（第 5 批 C-22）：單數月記的＝這個月 15 號，雙數月記的＝下個月 15 號
({int day, bool thisMonth}) salesTaxDue(DateTime month) => (day: 15, thisMonth: month.month.isOdd);

/// 待匯款那一筆幾月幾號付：[month] 記在哪個月、[day] 空白＝照待匯款設定的那天（[fallback]）；大於那個月天數＝月底
DateTime payableDateOf(DateTime month, {required bool thisMonth, int? day, required int fallback}) {
  final m = thisMonth ? month.month : month.month + 1;
  final last = DateTime(month.year, m + 1, 0).day;
  final d = day ?? fallback;
  return DateTime(month.year, m, d > last ? last : d);
}

/// 日期欄位的檢查：1～31 的整數，空白或其他回錯誤訊息
String? payableDayError(String raw) {
  final n = int.tryParse(raw.trim());
  return n == null || n < 1 || n > 31 ? '請填 1～31' : null;
}

/// 手動加的待匯款（ops 0226）：App 其他地方沒記的錢（勞健保費、營業稅、還借款、押金…）
/// [fromMonth]／[untilMonth]：從哪個月的帳到哪個月的帳（帳下個月付）；只有這個月＝兩個一樣；每個月都有＝[untilMonth] 空白。
/// 每個月都有的改了金額，只影響改的那個月起；以前各段原本的樣子在 [steps]（ops 0361），某個月的樣子用 [at] 拿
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

  /// 以前各段：（用到哪個月的帳, 那一段的樣子），舊的在前；最後一段就是這一筆自己的欄位
  final List<(DateTime, PayableManual)> steps;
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
    this.steps = const [],
  });

  /// [month] 的帳用的那一段，跟它用到哪個月（後面沒有另外改過＝null）
  ({PayableManual item, DateTime? until}) at(DateTime month) {
    final m = DateTime(month.year, month.month);
    for (final (until, v) in steps) {
      if (until.isBefore(m)) continue;
      return (
        item: PayableManual(
            id: id, requestId: requestId, updatedAtRaw: updatedAtRaw, name: v.name, amount: v.amount, payDay: v.payDay,
            recurring: recurring, fromMonth: fromMonth, untilMonth: untilMonth, payee: v.payee, bank: v.bank, account: v.account,
            note: v.note, category: v.category, steps: steps),
        until: until,
      );
    }
    return (item: this, until: null);
  }

  /// 從 [month] 起換成 [now] 的內容（跟資料庫 app.payable_manual_change 同一套；示範版用）：以前的月份照舊，
  /// 後面另外改過的也照舊；[stop]＝到這個月為止
  PayableManual changedFrom(DateTime month, PayableManual now, {bool stop = false}) {
    final m = DateTime(month.year, month.month);
    bool same(PayableManual a, PayableManual b) =>
        a.name == b.name && a.amount == b.amount && a.payDay == b.payDay && a.payee == b.payee && a.bank == b.bank &&
        a.account == b.account && a.note == b.note && a.category == b.category;
    var from = fromMonth!, last = now, hit = false;
    final out = <(DateTime, PayableManual)>[];
    for (final (DateTime? until, PayableManual v) in [...steps, (null, this)]) {
      if (hit || (until != null && until.isBefore(m))) {
        until == null ? last = v : out.add((until, v));
      } else {
        if (from.isBefore(m)) out.add((DateTime(m.year, m.month - 1), v));
        hit = true;
        if (stop || until == null) break; // 最後一段就是這次改的
        out.add((until, now));
      }
      if (until != null) from = DateTime(until.year, until.month + 1);
    }
    // 跟下一段一樣的不用分開記（改了又改回來）
    for (var i = out.length - 1; i >= 0; i--) {
      if (same(out[i].$2, i + 1 < out.length ? out[i + 1].$2 : last)) out.removeAt(i);
    }
    return PayableManual(
        id: id, requestId: requestId, updatedAtRaw: updatedAtRaw, name: last.name, amount: last.amount, payDay: last.payDay,
        recurring: !(stop && m == fromMonth), fromMonth: fromMonth, untilMonth: stop ? m : untilMonth,
        payee: last.payee, bank: last.bank, account: last.account, note: last.note, category: last.category, steps: out);
  }

  /// [month] 是不是最後一個月（關掉「每個月都有」以後停在那裡）
  bool endsAt(DateTime month) => recurring && untilMonth != null && !untilMonth!.isAfter(DateTime(month.year, month.month));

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
        steps: [
          for (final x in (r['steps'] is List ? r['steps'] as List : const []))
            if (x is Map && x['until'] != null)
              (DateTime.parse(x['until'] as String), PayableManual.fromRow({...x.cast<String, dynamic>(), 'steps': null})),
        ],
      );
}

/// 「每個月都有」下面那行：這樣存會影響哪幾個月（改的內容從正在看的那個月起算，以前的照舊；ops 0361，測試報告 C-04）。
/// [cur]＝正在改的那一筆（新增是 null）
String payableScopeText({required DateTime month, required bool recurring, PayableManual? cur}) {
  final m = DateTime(month.year, month.month);
  String mon(DateTime d) => d.year == m.year ? '${d.month} 月' : '${d.year} 年 ${d.month} 月';
  final pay = DateTime(m.year, m.month + 1).month;
  final had = cur != null && cur.recurring && cur.fromMonth != null && cur.fromMonth!.isBefore(m); // 以前的月份就有了
  if (!recurring) return had ? '到 ${m.month} 月的帳為止，以前的月份照舊' : '只有 ${m.month} 月的帳（$pay 月付）';
  if (cur == null || !cur.recurring) return '從 ${m.month} 月的帳起，每個月都會出現';
  final until = cur.at(m).until;
  if (until != null) {
    // 後面的月份另外改過：這次只改到那之前
    return until == m ? '只改 ${m.month} 月的帳，之後另外改過的照舊' : '改 ${m.month} 月到 ${mon(until)}的帳，之後另外改過的照舊';
  }
  final end = cur.untilMonth;
  final tail = end != null && end.isAfter(m) ? '，到 ${mon(end)}為止' : '';
  return had ? '從 ${m.month} 月的帳起照新的$tail，以前的月份照舊' : '從 ${m.month} 月的帳起，每個月都會出現$tail';
}

String salaryPeriodText(DateTime month) {
  final next = DateTime(month.year, month.month + 1);
  final year = next.year == month.year ? '' : '${next.year} 年 ';
  return '${month.month} 月薪資・預計 $year${next.month} 月付';
}

/// 薪資「已校對完」（ops 0227）：打開之後那個月的薪資才帶進待匯款，老闆、店長按。月結廠商改成逐家打勾（ops 0342）
String salaryConfirmTitle(int month) => '把 $month 月實發薪資列入待匯款';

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
