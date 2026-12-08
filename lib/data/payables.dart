// 整月待匯款明細（ops 0224，老闆 2026-12-08）：員工薪資、月結廠商、租金、固定支出；
// 一筆一筆標「已匯款」、到期前 3 天小鈴鐺提醒；只有老闆。公版和兩家店都有。
// 「某個月」＝損益的那個月的帳，下個月付（例：3 月的薪資、3 月的月結進貨，4 月匯）。
import 'saas_words.dart';

/// 四種，照這個順序顯示
const payableKinds = ['salary', 'vendor', 'rent', 'fixed'];
const payableKindLabels = {
  'salary': '員工薪資',
  'vendor': '月結廠商',
  'rent': '租金',
  'fixed': '固定支出',
};

class PayableItem {
  final String key;
  final String kind;
  final String name;
  final String detail;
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
    required this.amount,
    required this.dueDate,
    this.payee,
    this.bank,
    this.account,
    this.paid = false,
    this.autoPaid = false,
    this.paidAt,
    this.paidAmount,
  });

  factory PayableItem.fromRow(Map<String, dynamic> r) => PayableItem(
        key: r['item_key'] as String,
        kind: r['kind'] as String,
        name: r['name'] as String? ?? '',
        detail: sw(r['detail'] as String? ?? ''),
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

  /// 租金、固定支出的收款人、帳號在這裡填（薪資照員工資料、廠商照廠商資料）
  bool get payeeEditable => kind == 'rent' || kind == 'fixed';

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
