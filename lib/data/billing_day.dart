/// 廠商資料的「結帳日」和「幾號付款」（第 5 批 C-05）。資料庫只有一個文字欄 billing_day，
/// 原本整句第一個數字就被當成付款日：寫「每月25日結帳，次月10日付款」，待匯款提醒成 25 號到期。
/// 畫面拆成兩格，存回同一句「每月 25 號結帳，下個月 10 號付款」；讀的規則跟資料庫 app.payable_billing_day 同一套（ops 0364）。
library;

const billingClosingMax = 14; // 整句存進資料庫最多 30 字

String _half(String s) => s.replaceAllMapped(RegExp('[０-９]'), (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xFEE0));

int? _day(String? s) {
  final n = s == null ? null : int.tryParse(s);
  return n != null && n >= 1 && n <= 31 ? n : null;
}

// 付款、匯款旁邊的數字：「10日付款」「10 號前匯款」；「付款日 10 號」「匯款：10」；「月底付款」＝31
final _payAfter = RegExp(r'([0-9]{1,2})\s*[日號号]?\s*(?:以前|之前|前)?\s*(?:付|匯|轉帳)');
final _payBefore = RegExp(r'(?:付款|匯款|轉帳|付|匯)\s*[日:：在於]*\s*([0-9]{1,2})');
final _payEnd = RegExp(r'月底\s*(?:以前|之前|前)?\s*(?:付|匯|轉帳)');
// 「隔月15號」「次月 10 日」「下個月5號」
final _nextMonth = RegExp(r'(?:次月|隔月|下個月|下月)\s*(?:的)?\s*([0-9]{1,2})');
final _anyNumber = RegExp(r'([0-9]{1,2})');

/// 這句話說幾號付款；看不出來回 null（照待匯款設定的那一天）
int? billingPayDay(String text) {
  final t = _half(text);
  if (_payAfter.firstMatch(t) case final m?) return _day(m[1]);
  if (_payEnd.hasMatch(t)) return 31;
  if (_payBefore.firstMatch(t) case final m?) return _day(m[1]);
  if (_nextMonth.firstMatch(t) case final m?) return _day(m[1]);
  // 只寫一個數字、沒提到結帳：照原本當成付款日
  if (t.contains('結')) return null;
  return _day(_anyNumber.firstMatch(t)?[1]);
}

/// 「結帳日」那一格寫的是幾號（1～27）：之後的貨可以算下個月的帳（ops 0370）。
/// 月底、28 號以後、寫的是下個月付款日、看不出來的回 null
int? billingCloseDay(String text) {
  final t = _half(text);
  if (t.contains('月底') || _nextMonth.hasMatch(t)) return null;
  final n = _day(_anyNumber.firstMatch(t)?[1]);
  return n == null || n > 27 ? null : n;
}

/// 拆成畫面上的兩格
({String closing, int? payDay}) splitBillingDay(String text) {
  final t = _half(text).trim();
  final day = billingPayDay(t);
  if (t.isEmpty) return (closing: '', payDay: null);
  if (day == null) return (closing: t, payDay: null);
  // 拿掉講付款的那一段，剩下的是結帳日
  final closing = t
      .replaceFirst(
          RegExp(r'[，,、；;\s]*(?:每月|次月|隔月|下個月|下月)?\s*(?:的)?\s*(?:月底|[0-9]{1,2}\s*[日號号]?)\s*(?:以前|之前|前)?\s*(?:付款|匯款|轉帳|付|匯)[日]?'), '')
      .replaceFirst(RegExp(r'[，,、；;\s]*(?:付款|匯款|轉帳)[日:：在於\s]*[0-9]{1,2}\s*[日號号]?'), '')
      .replaceFirst(RegExp(r'[，,、；;\s]*(?:次月|隔月|下個月|下月)\s*(?:的)?\s*[0-9]{1,2}\s*[日號号]?'), '')
      .trim();
  // 只有「每月 25 日」這種：整句就是付款日
  if (!closing.contains('結') && RegExp(r'^(?:每個?月)?\s*(?:[0-9]{1,2})?\s*[日號号]?$').hasMatch(closing)) {
    return (closing: '', payDay: day);
  }
  return (closing: closing, payDay: day);
}

/// 存回去的那一句。結帳日有數字、沒寫「結」的補上「結帳」，才不會又被當成付款日
String joinBillingDay(String closing, int? payDay) {
  var c = _half(closing).trim();
  if (_anyNumber.hasMatch(c) && !c.contains('結')) c = '$c結帳';
  final pay = payDay == null ? '' : payDay >= 31 ? '月底付款' : '下個月 $payDay 號付款';
  return [if (c.isNotEmpty) c, if (pay.isNotEmpty) pay].join('，');
}
