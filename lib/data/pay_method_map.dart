/// 匯入營收：POS 報表的付款方式對到店自己的收款方式（ops 0282，必修 #6，2026-12-17）。
///
/// 以前 iCHEF 關帳報表、Eats365／肚肚報表裡，信用卡、AE 以外的付款方式（LINE Pay、街口、Uber Eats、
/// foodpanda、禮券…）全部算進現金。用自己分類的店（[RevenueLineSet.inUse]，公版的店）改成：
///   1. 老闆之前選過的（存在資料庫 app.revenue_pay_map，每家店一份）
///   2. 跟這家店的收款方式同名（「LINE Pay」對「LINE Pay」）
///   3. 照類別猜（跟 ops 0278 app.pos_pay_line 同一套）：行動支付 → 名字有「行動」的，沒有就第一個刷卡類；
///      刷卡、AE → 名字有「刷卡」「信用」的，沒有就第一個刷卡類；外送平台 → 外送平台那一類，沒有就名字有「外送」的；
///      現金 → 叫「現金」的，沒有就第一個一般收款
///   4. 都對不到（禮券、沒看過的付款方式、店裡沒有外送平台卻有 Uber Eats…）→ 列出來請老闆選一次，選的記起來
/// 隱城、小城外（固定欄位 cash／credit_card／amex）完全不走這裡，照舊。
library;

import 'revenue_lines.dart';

/// 付款方式比對用的寫法：去掉空白、英文小寫（資料庫的 key 也是這樣存；改要兩邊一起改）
String payMethodKey(String name) => name.replaceAll(RegExp(r'\s+'), '').toLowerCase();

/// 報表沒有寫付款方式（沒有付款方式欄，或那一格空白）：照現金算
const payMethodBlank = '沒寫付款方式';

/// 付款方式大概是哪一類（猜收款方式用）
enum PayCategory { cash, card, mobile, delivery, other }

final _delivery = RegExp(r'(ubereats|uber|foodpanda|熊貓|外送|lalamove|grabfood|deliveroo|戶戶送)');
// 禮券、儲值、點數這些各家店記法不一樣：不猜，請老闆選
final _gift = RegExp(r'(禮券|餐券|禮物卡|禮品卡|gift|儲值|點數|紅利|折抵|兌換|voucher|coupon|券)');
final _mobile = RegExp(
    r'(linepay|街口|jko|applepay|googlepay|samsungpay|悠遊付|easywallet|全支付|pxpay|全盈|icashpay|台灣pay|twpay|taiwanpay|'
    r'拍錢包|pi錢包|支付寶|alipay|微信|wechat|行動支付|電子支付|掃碼|悠遊卡|easycard|一卡通|ipass|icash|有錢卡|happycash|電子票證)');
final _card = RegExp(
    r'(信用卡|刷卡|credit|visa|master|jcb|銀聯|unionpay|amex|americanexpress|美國運通|運通|^ae$|^ae[(（]|金融卡|debit|card)');
final _cash = RegExp(r'(現金|^cash|現鈔)');

PayCategory payCategory(String name) {
  final k = payMethodKey(name);
  if (k.isEmpty || k == payMethodKey(payMethodBlank)) return PayCategory.cash;
  if (_delivery.hasMatch(k)) return PayCategory.delivery;
  if (_gift.hasMatch(k)) return PayCategory.other;
  if (_mobile.hasMatch(k)) return PayCategory.mobile;
  if (_card.hasMatch(k)) return PayCategory.card;
  if (_cash.hasMatch(k)) return PayCategory.cash;
  return PayCategory.other;
}

/// 這個付款方式是怎麼對到收款方式的
enum PayMatch { remembered, sameName, guessed, none }

/// 報表裡的一種付款方式：叫什麼、合計多少、記在哪個收款方式
class PayMethodUse {
  /// 檔案裡的寫法（第一次看到的那一個）
  final String name;
  final double amount;

  /// 記在哪個收款方式（null＝對不到，要老闆選）
  final String? lineId;
  final PayMatch how;
  const PayMethodUse(this.name, this.amount, this.lineId, this.how);

  String get key => payMethodKey(name);
}

/// 這家店使用中的收款方式（照排序）
List<RevenueLine> _payLines(RevenueLineSet lines) => [
      for (final l in lines.pay)
        if (l.active) l
    ];

/// 照名字、類別猜（不看記住的）；猜不到回 null
RevenueLine? guessPayLine(String method, RevenueLineSet lines) {
  final pay = _payLines(lines);
  if (pay.isEmpty) return null;
  final k = payMethodKey(method);
  for (final l in pay) {
    if (payMethodKey(l.name) == k) return l;
  }
  RevenueLine? named(bool Function(String n) f) {
    for (final l in pay) {
      if (f(l.name)) return l;
    }
    return null;
  }

  RevenueLine? bucket(String b) {
    for (final l in pay) {
      if (l.bucket == b) return l;
    }
    return null;
  }

  return switch (payCategory(method)) {
    PayCategory.mobile => named((n) => n.contains('行動')) ?? bucket('card'),
    PayCategory.card => named((n) => n.contains('刷卡') || n.contains('信用')) ?? bucket('card'),
    PayCategory.delivery => bucket('delivery') ?? named((n) => n.contains('外送')),
    PayCategory.cash => named((n) => n == '現金') ?? bucket('cash'),
    PayCategory.other => null,
  };
}

/// 點單有收刷卡、收款方式卻沒有「刷卡」（也沒有「信用卡」）：刷卡的錢會記進哪一格（ops 0361，測試報告 2026-12-23 E-07；
/// 跟資料庫 app.pos_pay_line 同一套：先看刷卡類的第一格，再看現金）。有刷卡這一格、或還沒用自己的分類＝null
RevenueLine? cardFallbackLine(RevenueLineSet lines) {
  final pay = _payLines(lines);
  if (pay.isEmpty || pay.any((l) => l.name.contains('刷卡') || l.name.contains('信用'))) return null;
  RevenueLine? first(bool Function(RevenueLine l) f) {
    for (final l in pay) {
      if (f(l)) return l;
    }
    return null;
  }

  return first((l) => l.bucket == 'card') ?? first((l) => l.name == '現金') ?? first((l) => l.bucket == 'cash');
}

/// 決定一種付款方式記在哪：記住的（還是這家店使用中的收款方式）→ 同名 → 猜的 → 對不到
(String?, PayMatch) resolvePayLine(String method, RevenueLineSet lines, Map<String, String> remembered) {
  final pay = _payLines(lines);
  final r = remembered[payMethodKey(method)];
  if (r != null && pay.any((l) => l.id == r)) return (r, PayMatch.remembered);
  final g = guessPayLine(method, lines);
  if (g == null) return (null, PayMatch.none);
  return (g.id, payMethodKey(g.name) == payMethodKey(method) ? PayMatch.sameName : PayMatch.guessed);
}

/// 把每天每種付款方式的金額換成收款方式。
/// [methodsByDay]：日期 → 付款方式（檔案裡的寫法）→ 金額。寫法只差大小寫、空白的算同一種。
/// [unreadable]：有寫東西、但看不懂是多少的付款方式（「待補」）：金額當 0，一樣要問記在哪，不然那一格會默默不見（Codex P2）。
/// 回：每天 {收款方式 id: 金額}（對不到的付款方式不算進去）、用到的付款方式（有任何一天不是 0 的，照合計大到小）
({Map<String, Map<String, double>> byDay, List<PayMethodUse> uses}) mapPayMethods(
    Map<String, Map<String, double>> methodsByDay, RevenueLineSet lines, Map<String, String> remembered,
    {Iterable<String> unreadable = const []}) {
  final names = <String, String>{}; // key → 第一次看到的寫法
  final totals = <String, double>{};
  final used = <String>{}; // 有任何一天不是 0（一天收、一天退加起來是 0 的也要問，不然那兩天會漏掉）
  for (final day in methodsByDay.values) {
    for (final e in day.entries) {
      final name = e.key.trim().isEmpty ? payMethodBlank : e.key.trim();
      final k = payMethodKey(name);
      names.putIfAbsent(k, () => name);
      totals[k] = (totals[k] ?? 0) + e.value;
      if (e.value.abs() >= 0.005) used.add(k);
    }
  }
  for (final name in unreadable) {
    final k = payMethodKey(name);
    names.putIfAbsent(k, () => name);
    totals.putIfAbsent(k, () => 0);
    used.add(k);
  }
  final resolved = <String, (String?, PayMatch)>{
    for (final k in names.keys) k: resolvePayLine(names[k]!, lines, remembered),
  };
  final byDay = <String, Map<String, double>>{};
  for (final d in methodsByDay.entries) {
    final out = <String, double>{};
    for (final e in d.value.entries) {
      final name = e.key.trim().isEmpty ? payMethodBlank : e.key.trim();
      final line = resolved[payMethodKey(name)]!.$1;
      if (line == null) continue;
      out[line] = (out[line] ?? 0) + e.value;
    }
    out.removeWhere((_, v) => v.abs() < 0.005); // 這天是 0 的不送（資料庫也不記 0）
    byDay[d.key] = out;
  }
  final uses = [
    for (final k in names.keys)
      if (used.contains(k)) PayMethodUse(names[k]!, totals[k]!, resolved[k]!.$1, resolved[k]!.$2),
  ]..sort((a, b) => b.amount.abs().compareTo(a.amount.abs()));
  return (byDay: byDay, uses: uses);
}

/// 還沒對到收款方式的付款方式（要老闆選）
List<PayMethodUse> unmatchedPay(List<PayMethodUse> uses) => [
      for (final u in uses)
        if (u.lineId == null) u
    ];

/// 一句話說還有哪些付款方式要選（讀檔的結果 problem 用）
String unmatchedPayText(List<PayMethodUse> uses) {
  final m = unmatchedPay(uses);
  return '報表裡有 ${m.length} 種付款方式不知道要記在哪個收款方式（${m.map((u) => u.name).join('、')}），選一次之後會記起來';
}
