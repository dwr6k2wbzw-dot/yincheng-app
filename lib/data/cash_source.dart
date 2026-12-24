/// 現金付的進貨，錢從哪裡來（第 6 批 C-24，ops 0366，只有公版）：收銀機、零用金、員工先墊、其他。
/// 員工先墊的列在帳務頁「員工代墊」，還了打勾；零用金記放進去、花掉、數一數。
library;

import '../widgets/format.dart' show ntd;

enum CashFrom {
  drawer('drawer', '收銀機'),
  petty('petty', '零用金'),
  staff('staff', '員工先墊'),
  other('other', '其他');

  const CashFrom(this.key, this.label);
  final String key, label;
  static CashFrom of(Object? key) => values.firstWhere((x) => x.key == key, orElse: () => other);
}

/// 一筆現金進貨的來源；[repaidOn]＝員工先墊的，哪天還的
class CashSource {
  const CashSource(this.from, {this.personId, this.person, this.repaidOn});
  final CashFrom from;
  final String? personId, person;
  final DateTime? repaidOn;

  /// 進貨清單上那一筆後面寫的：「小美先墊，還沒還」「零用金」（收銀機、其他不寫）
  String? get tag => switch (from) {
        CashFrom.staff => repaidOn == null ? '$person先墊，還沒還' : '$person先墊，已還',
        CashFrom.petty => '零用金',
        _ => null,
      };

  @override
  bool operator ==(Object other) => other is CashSource && other.from == from && (from != CashFrom.staff || other.personId == personId);
  @override
  int get hashCode => Object.hash(from, from == CashFrom.staff ? personId : null);
}

/// 員工代墊的一筆
class StaffAdvance {
  const StaffAdvance(
      {required this.purchaseId,
      this.personId,
      required this.person,
      required this.date,
      required this.amount,
      this.title = '',
      this.category,
      this.repaidOn,
      this.repaidFrom,
      this.repaidBy,
      this.version = ''});
  final String purchaseId;
  final String? personId;
  final String person;
  final DateTime date;

  /// 退貨是負的（員工手上有店裡的錢）
  final double amount;
  final String title;
  final String? category;
  final DateTime? repaidOn;
  final CashFrom? repaidFrom;
  final String? repaidBy;

  /// 讀到的時候是什麼樣子（誰墊的、多少、還了沒；資料庫給的字串）：還、改回還沒還都帶著比，中間被改過就不記
  final String version;
  bool get open => repaidOn == null;
}

/// 一個人還沒還的
class AdvancePerson {
  const AdvancePerson(this.key, this.person, this.rows);
  final String key, person;
  final List<StaffAdvance> rows;
  double get total => rows.fold(0.0, (a, x) => a + x.amount);
}

/// 清單上寫的「零用金」「小美先墊」：這次查過的以新的為準（改成收銀機、其他的要拿掉），別的月份讀過的留著（Codex P2）
Map<String, CashSource> mergeCashTags(Map<String, CashSource> old, Set<String> asked, Map<String, CashSource> now) =>
    {for (final e in old.entries) if (!asked.contains(e.key)) e.key: e.value, ...now};

/// 還沒還的照人分開：欠最多的在前面，每個人舊的在前面
List<AdvancePerson> advancesOpen(List<StaffAdvance> rows) {
  final by = <String, List<StaffAdvance>>{};
  for (final x in rows.where((x) => x.open)) {
    by.putIfAbsent(x.personId ?? '名字:${x.person}', () => []).add(x);
  }
  return [
    for (final e in by.entries) AdvancePerson(e.key, e.value.first.person, [...e.value]..sort((a, b) => a.date.compareTo(b.date))),
  ]..sort((a, b) => b.total.compareTo(a.total));
}

/// 零用金的一筆：in 放進去（負的＝拿出來）、count 數一數（amount＝差額）、buy 買東西、repay 還員工代墊（後兩種 amount 是負的）
class PettyRow {
  const PettyRow(
      {required this.id,
      required this.kind,
      required this.day,
      required this.amount,
      this.counted,
      this.fromDrawer = false,
      this.note,
      this.title,
      this.person,
      this.by,
      this.canDelete = false});
  final String id, kind;
  final DateTime day;
  final double amount;
  final double? counted;
  final bool fromDrawer, canDelete;
  final String? note, title, person, by;

  factory PettyRow.fromJson(Map r) => PettyRow(
        id: '${r['id']}',
        kind: '${r['kind']}',
        day: DateTime.parse('${r['day']}'),
        amount: (r['amount'] as num).toDouble(),
        counted: (r['counted'] as num?)?.toDouble(),
        fromDrawer: r['from_drawer'] == true,
        note: r['note'] as String?,
        title: r['title'] as String?,
        person: r['person'] as String?,
        by: r['by'] as String?,
        canDelete: r['can_delete'] == true,
      );

  /// 那一行的標題
  String get what => switch (kind) {
        'in' => amount < 0 ? '拿出來' : '放進去',
        'count' => counted == null ? '數一數' : '數到 ${ntd(counted!)}',
        'repay' => '還$person代墊',
        _ => (title ?? '').isEmpty ? '買東西' : title!,
      };

  /// 下面那一行小字
  String get sub => [
        '${day.month}/${day.day}',
        if (kind == 'in' && fromDrawer) amount < 0 ? '放回收銀機' : '從收銀機拿',
        if (kind == 'count') amount == 0 ? '剛好' : amount > 0 ? '多 ${ntd(amount)}' : '少 ${ntd(-amount)}',
        if (kind == 'repay' && (title ?? '').isNotEmpty) title!,
        if ((note ?? '').isNotEmpty) note!,
        if ((by ?? '').isNotEmpty) by!,
      ].join('・');
}

class PettyCash {
  const PettyCash({this.balance = 0, this.used = false, this.rows = const [], this.from});

  /// 現在應該剩多少
  final double balance;

  /// 用過了沒：沒用過的店，帳務頁不放零用金那一塊
  final bool used;
  final List<PettyRow> rows; // 新的在前
  final DateTime? from; // 列到哪一天

  factory PettyCash.fromJson(Map j) => PettyCash(
        balance: (j['balance'] as num).toDouble(),
        used: j['used'] == true,
        rows: [for (final r in (j['rows'] as List? ?? const [])) PettyRow.fromJson(r as Map)],
        from: j['from'] == null ? null : DateTime.parse('${j['from']}'),
      );

  /// 補記「數一數」之前放的、拿的：數的時候已經在裡面了，應該剩的不會變——先講清楚，才不會以為沒存到
  String? lateNote(DateTime day) => switch (rows.where((r) => r.kind == 'count').firstOrNull?.day) {
        final c? when DateTime(day.year, day.month, day.day).isBefore(c) => '${c.month}/${c.day} 數過了，那時候已經算在裡面，「現在應該剩」不會變',
        _ => null,
      };
}

/// 那天從收銀機拿走的現金分幾種（ops 0366）：buy 買東西、repay 還員工代墊、petty 放進零用金（負的＝放回收銀機）
typedef DrawerPart = ({String what, double amount, int count});
