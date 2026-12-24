// 點單的錢（ops 0368，老闆 2026-12-24 點選「點單（公版）」）：
//   分開付款——一張單分 2～6 筆付（現金 100、行動支付 65），每一筆各自記進營收；
//   只退其中幾樣——選品項和份數，剩下的照樣算數；
//   交班點錢——一班點一次抽屜，找零金自動扣掉，每一班差多少各自看；
//   誰打折、誰退款、誰取消。
// 算法跟資料庫同一套（app.pos_pays_clean、app.pos_refund_do、app.pos_refund_pays、app.pos_cash_rows），改要兩邊一起改。
library;

import '../widgets/format.dart';
import 'pos.dart';

// ---------------- 分開付款 ----------------
/// 分開付款的一筆：用什麼付、多少元
typedef PosPart = ({String method, int amount});

/// 一張單最多分幾筆
const posPartsMax = 6;

List<PosPart> posPartsFrom(Object? j) => [
      if (j is List)
        for (final x in j)
          if (x is Map && x['m'] is String && x['a'] is num) (method: x['m'] as String, amount: (x['a'] as num).toInt())
    ];

List<Map<String, dynamic>> posPartsJson(List<PosPart> parts) => [
      for (final p in parts) {'m': p.method, 'a': p.amount}
    ];

int posPartsSum(Iterable<PosPart> parts) => parts.fold(0, (s, p) => s + p.amount);

/// 同一種付款方式合起來，照第一次出現的順序
List<PosPart> posPartsByMethod(List<PosPart> parts) => [
      for (final m in {for (final p in parts) p.method}) (method: m, amount: posPartsSum(parts.where((p) => p.method == m)))
    ];

/// 「現金 $100、行動支付 $65」
String posPartsText(List<PosPart> parts) =>
    [for (final p in posPartsByMethod(parts)) '${posPayText(p.method)} ${ntd(p.amount)}'].join('、');

/// 平分成 [n] 筆：除不盡的零頭從前面一人多一元（165 分 2 人＝83、82）
List<int> posEvenSplit(int total, int n) => [for (var i = 0; i < n; i++) total ~/ n + (i < total % n ? 1 : 0)];

/// 送出前收一下：每一筆都是同一種＝就是一般收款（[parts] 回空的），不用記成分開付
({String method, List<PosPart> parts}) posPartsTidy(List<PosPart> parts) {
  final kinds = {for (final p in parts) p.method};
  return kinds.length == 1 ? (method: kinds.first, parts: const []) : (method: 'split', parts: parts);
}

/// 收了多少現金、要找多少：分開付的只看現金那幾筆
int posCashDue(String method, int total, List<PosPart> parts) =>
    method == 'cash' ? total : posPartsSum(parts.where((p) => p.method == 'cash'));

// ---------------- 只退其中幾樣 ----------------
typedef PosRefundItem = ({String id, int qty});

/// 退 [qty] 份要退多少：照折過的價錢；一樣好幾份除不盡的，零頭留到最後一份（全部退完剛好等於收的）
int posRefundOf(PosOrderLine l, int qty) => (l.net * (l.refundQty + qty)) ~/ l.qty - l.refundAmount;

/// 錢從哪裡退：第一個是平常的退法；[from] 送給資料庫（null＝照原本付的方式）。只有一種就不用選
List<({String? from, String label})> posRefundWays(PosOrder o, {required bool whole}) {
  if (o.pays.isEmpty) {
    return o.payMethod == 'cash' || o.payMethod == null
        ? const [(from: null, label: '從收銀機拿現金退')]
        : [(from: null, label: '退回${posPayText(o.payMethod)}'), const (from: 'cash', label: '改拿現金退')];
  }
  if (whole) return const [(from: null, label: '照原本付的退'), (from: 'cash', label: '全部拿現金退')];
  final kinds = [for (final p in posPartsByMethod(o.pays)) p.method]
    ..sort((a, b) => (a == 'cash' ? 0 : 1).compareTo(b == 'cash' ? 0 : 1));
  return [
    for (final m in kinds) (from: m, label: m == 'cash' ? '拿現金退' : '退回${posPayText(m)}'),
    if (!kinds.contains('cash')) const (from: 'cash', label: '改拿現金退'),
  ];
}

/// 退款的結果：退了多少、從哪裡出去；[already]＝剛剛已經有人整張退過了，這次沒做事
typedef PosRefundResult = ({int amount, List<PosPart> pays, bool already});

// ---------------- 交班點錢 ----------------
/// 一班點一次抽屜。[counted] 抽屜裡全部的現金（含找零金）；[diff] 到那時候為止整天差多少、[shiftDiff] 這一班差多少
class PosCashCount {
  final String id;
  final DateTime at;
  final String? who;
  final double counted;
  final double cashFloat;

  /// 點完收走多少（抽屜只留找零金）
  final double taken;
  final double expected;
  final double diff;
  final double shiftDiff;
  final String? note;

  /// 打錯了可以作廢：只有最後一次；老闆、店長，或點的人 10 分鐘內
  final bool canVoid;
  const PosCashCount({
    required this.id,
    required this.at,
    this.who,
    required this.counted,
    this.cashFloat = 0,
    this.taken = 0,
    this.expected = 0,
    this.diff = 0,
    this.shiftDiff = 0,
    this.note,
    this.canVoid = false,
  });

  factory PosCashCount.fromJson(Map j) {
    double n(String k) => (j[k] as num?)?.toDouble() ?? 0;
    return PosCashCount(
      id: j['id'] as String,
      at: DateTime.parse(j['at'] as String).toLocal(),
      who: j['who'] as String?,
      counted: n('counted'),
      cashFloat: n('cash_float'),
      taken: n('taken'),
      expected: n('expected'),
      diff: n('diff'),
      shiftDiff: n('shift_diff'),
      note: j['note'] as String?,
      canVoid: j['can_void'] == true,
    );
  }

  /// 「剛好」「多 $5」「少 $20」
  static String diffText(double d) => d.abs() < 0.5 ? '剛好' : d > 0 ? '多 ${ntd(d)}' : '少 ${ntd(-d)}';
}

/// 前面幾班一共收走多少：打烊點現金要加回來
double posTakenSum(List<PosCashCount> counts) => counts.fold(0, (s, c) => s + c.taken);

/// 打烊點現金要的：找零金（那天點過的照當時用的，沒點過照現在的設定）、那天交班一共收走多少。
/// 有這個的店，畫面上填的是抽屜裡全部的錢；存進每日營收的實點現金＝抽屜 − 找零金 ＋ 收走的
typedef PosDrawerSetup = ({double cashFloat, double taken});
double posNetCounted(double drawer, PosDrawerSetup s) => drawer - s.cashFloat + s.taken;
double posDrawerOf(double net, PosDrawerSetup s) => net + s.cashFloat - s.taken;

/// 剛點好的這一次：看不到營收的人（兼職）只知道點了多少，[shiftDiff] 是空的
typedef PosCashCounted = ({double counted, double taken, double? shiftDiff, double? expected});

// ---------------- 誰打折、誰退款、誰取消 ----------------
class PosDayEvent {
  final String orderId;
  final int number;
  final DateTime at;
  final String? who;
  final int amount;

  /// 折完收多少（打折的）
  final int? total;
  final PosDiscount? rule;
  final String? reason;

  /// 整張退完了（退款）；只退幾樣的列在 [items]
  final bool whole;
  final List<({String name, int qty})> items;
  final List<PosPart> pays;
  final bool sameWay;

  /// 建單那天（退的是前幾天的單才寫）
  final DateTime? bizDate;
  const PosDayEvent({
    required this.orderId,
    required this.number,
    required this.at,
    this.who,
    required this.amount,
    this.total,
    this.rule,
    this.reason,
    this.whole = true,
    this.items = const [],
    this.pays = const [],
    this.sameWay = true,
    this.bizDate,
  });

  factory PosDayEvent.fromJson(Map j) => PosDayEvent(
        orderId: j['order'] as String,
        number: (j['number'] as num).toInt(),
        at: DateTime.parse(j['at'] as String).toLocal(),
        who: j['who'] as String?,
        amount: (j['amount'] as num?)?.toInt() ?? 0,
        total: (j['total'] as num?)?.toInt(),
        rule: PosDiscount.fromJson(j['rule']),
        reason: j['reason'] as String?,
        whole: j['whole'] as bool? ?? true,
        items: [
          for (final i in (j['items'] as List? ?? const [])) (name: '${(i as Map)['name']}', qty: (i['qty'] as num?)?.toInt() ?? 1)
        ],
        pays: posPartsFrom(j['pays']),
        sameWay: j['same_way'] as bool? ?? true,
        bizDate: j['biz_date'] == null ? null : DateTime.parse(j['biz_date'] as String),
      );

  /// 退了哪幾樣：「蛋餅、奶茶 ×2」
  String get itemText => [for (final i in items) i.qty > 1 ? '${i.name} ×${i.qty}' : i.name].join('、');
}

class PosDayEvents {
  final List<PosDayEvent> discounts, refunds, cancels;
  const PosDayEvents({this.discounts = const [], this.refunds = const [], this.cancels = const []});
  factory PosDayEvents.fromJson(Map j) {
    List<PosDayEvent> of(String k) => [for (final x in (j[k] as List? ?? const [])) PosDayEvent.fromJson(x as Map)];
    return PosDayEvents(discounts: of('discounts'), refunds: of('refunds'), cancels: of('cancels'));
  }
  bool get isEmpty => discounts.isEmpty && refunds.isEmpty && cancels.isEmpty;
}

// ---------------- 菜單照另一家店的 ----------------
/// 會改什麼（[applied]＝已經改好了）：[adds] 這家沒有、加進來的；[changes] 價錢、大小或選項換成一樣的；
/// [same] 本來就一樣的；[extra] 這家自己多的（不動）
class PosMenuCopy {
  /// 兩家菜單現在的樣子（代號）：按「照這樣改」時帶回去比，看完之後有人改過就不改
  final String sig;
  final bool applied;
  final int same, extra;
  final List<({String name, int price})> adds;
  final List<({String name, int from, int to})> changes;
  const PosMenuCopy({this.sig = '', this.applied = false, this.same = 0, this.extra = 0, this.adds = const [], this.changes = const []});
  factory PosMenuCopy.fromJson(Map j) => PosMenuCopy(
        sig: '${j['sig'] ?? ''}',
        applied: j['applied'] == true,
        same: (j['same'] as num?)?.toInt() ?? 0,
        extra: (j['extra'] as num?)?.toInt() ?? 0,
        adds: [
          for (final x in (j['adds'] as List? ?? const [])) (name: '${(x as Map)['name']}', price: (x['price'] as num?)?.toInt() ?? 0)
        ],
        changes: [
          for (final x in (j['changes'] as List? ?? const []))
            (name: '${(x as Map)['name']}', from: (x['from'] as num?)?.toInt() ?? 0, to: (x['to'] as num?)?.toInt() ?? 0)
        ],
      );

  /// 都一樣、不用改
  bool get nothing => adds.isEmpty && changes.isEmpty;
}
