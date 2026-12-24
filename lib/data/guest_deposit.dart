/// 客人先付的訂金、押金（ops 0370，公版；測試報告 C-26）。只是一份清單：誰先付了多少、用掉了沒有。
/// 不會自己算進營收：客人來的那天，登記營收時把已經收過的訂金填在「訂金」那一格
library;

class GuestDeposit {
  final String id;
  final DateTime receivedOn;

  /// 哪一天要來（選填）
  final DateTime? eventOn;
  final String customer;
  final double amount;

  /// held 還留著、applied 用掉了、refunded 退給客人、forfeited 沒收
  final String status;
  final DateTime? settledOn;

  /// cash 現金、transfer 匯款、card 刷卡、other 其他；沒填＝null
  final String? method;
  final String? note;

  /// 資料庫給的修改時間原字串：存檔時比對，別人剛改過就不蓋掉
  final String? updatedAtRaw;
  const GuestDeposit({
    this.id = '',
    required this.receivedOn,
    this.eventOn,
    this.customer = '',
    this.amount = 0,
    this.status = 'held',
    this.settledOn,
    this.method,
    this.note,
    this.updatedAtRaw,
  });

  factory GuestDeposit.fromRow(Map<String, dynamic> r) => GuestDeposit(
        id: r['id'] as String,
        receivedOn: DateTime.parse(r['received_date'] as String),
        eventOn: r['event_date'] == null ? null : DateTime.parse(r['event_date'] as String),
        customer: r['customer'] as String? ?? '',
        amount: (r['amount'] as num).toDouble(),
        status: r['status'] as String? ?? 'held',
        settledOn: r['settled_date'] == null ? null : DateTime.parse(r['settled_date'] as String),
        method: r['method'] as String?,
        note: r['note'] as String?,
        updatedAtRaw: r['updated_at'] as String?,
      );

  /// 兩份寫的一不一樣（編號、修改時間不算）：斷線重按時，看上次存進去的是不是現在填的這一份
  bool same(GuestDeposit o) {
    String? day(DateTime? d) => d == null ? null : '${d.year}-${d.month}-${d.day}';
    String text(String? s) => (s ?? '').trim();
    return day(receivedOn) == day(o.receivedOn) &&
        day(eventOn) == day(o.eventOn) &&
        day(settledOn) == day(o.settledOn) &&
        text(customer) == text(o.customer) &&
        text(note) == text(o.note) &&
        status == o.status &&
        method == o.method &&
        (amount - o.amount).abs() < 0.005;
  }

  bool get held => status == 'held';
  String get statusText => depositStatusText[status] ?? status;

  /// 還留著、客人該來的那天到了或過了：提醒問用掉了沒有
  bool due(DateTime today) => held && eventOn != null && !eventOn!.isAfter(today);

  GuestDeposit settled(String status, DateTime? on) => GuestDeposit(
      id: id,
      receivedOn: receivedOn,
      eventOn: eventOn,
      customer: customer,
      amount: amount,
      status: status,
      settledOn: on,
      method: method,
      note: note,
      updatedAtRaw: updatedAtRaw);
}

const depositStatusText = {'held': '還留著', 'applied': '用掉了', 'refunded': '退給客人了', 'forfeited': '沒收了'};
const depositMethods = {'cash': '現金', 'transfer': '匯款', 'card': '刷卡', 'other': '其他'};

/// 清單的順序：還留著的在前（先來的排前面，沒寫哪天來的放最後），用掉、退掉的照日期新到舊
List<GuestDeposit> sortDeposits(Iterable<GuestDeposit> all) => [...all]..sort((a, b) {
    if (a.held != b.held) return a.held ? -1 : 1;
    if (!a.held) return b.settledOn!.compareTo(a.settledOn!);
    if (a.eventOn == null || b.eventOn == null) {
      return a.eventOn == b.eventOn ? a.receivedOn.compareTo(b.receivedOn) : (a.eventOn == null ? 1 : -1);
    }
    return a.eventOn!.compareTo(b.eventOn!);
  });
