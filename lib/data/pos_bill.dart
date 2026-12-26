// 點單的收錢和桌況（ops 0375，老闆 2026-12-25「動手」）：
//   同一桌一起收——A3 點了兩次是兩張單，收錢時合成一筆；
//   分開付——一個一個收，每個人勾自己點的，收一個記一個。記在單上，每台都看得到收到哪裡；收滿了才算已收、進營收；
//   桌況——每張桌子現在怎麼了，全部從單子算出來，不用另外記（只有「清桌」是店員按的）。
// 算法跟資料庫同一套（public.pos_orders_collect、app.pos_takes_sum、public.pos_table_clear），改要兩邊一起改。
library;

import 'models.dart' show bizToday;
import 'pos.dart';

// ---------------- 一份一份收 ----------------
/// 收過的一份：一個人付的錢（同一個人一次付好幾張單的，每一張上的 [key] 一樣）
class PosTake {
  final String key;
  final String method;
  final int amount;

  /// 客人給了多少現金（剛好給、不是現金的是 null）
  final int? received;

  /// 勾了哪幾樣：餐點那一行的代號 → 幾份（平分、打金額的是空的）
  final Map<String, int> items;
  final DateTime? at;
  const PosTake({required this.key, required this.method, required this.amount, this.received, this.items = const {}, this.at});

  static List<PosTake> listFrom(Object? j) => [
        if (j is List)
          for (final x in j)
            if (x is Map && x['k'] is String && x['m'] is String && x['a'] is num)
              PosTake(
                key: x['k'] as String,
                method: x['m'] as String,
                amount: (x['a'] as num).toInt(),
                received: (x['r'] as num?)?.toInt(),
                items: {
                  if (x['i'] case final Map i)
                    for (final e in i.entries)
                      if (e.value is num) '${e.key}': (e.value as num).toInt()
                },
                at: DateTime.tryParse('${x['at']}')?.toLocal(),
              )
      ];
}

/// 這一份要從哪張單收多少、勾了那張單的哪幾樣
typedef PosShare = ({PosOrder order, int amount, Map<String, int> items});

/// 收一份的結果：[change] 找多少；[again] 網路重送（上一次其實收到了）；[already] 別台剛剛都收好了
typedef PosCollected = ({int total, int change, bool again, bool already});

/// 已經收的一份（一次收好幾張的合成一份）：畫面上列給店員看、可以退回
typedef PosPayer = ({String key, String method, int amount, DateTime? at, List<String> orders, List<String> names});

/// 這一行已經收過幾份
int posTakenQty(PosOrder o, String lineId) => o.takes.fold(0, (s, t) => s + (t.items[lineId] ?? 0));

/// 這一行再收 [qty] 份要多少錢：照折過的價錢；除不盡的零頭留到最後一份（跟退款同一種算法）
int posLineDue(PosOrder o, PosOrderLine l, int qty) {
  final had = posTakenQty(o, l.id);
  return l.net * (had + qty) ~/ l.qty - l.net * had ~/ l.qty;
}

/// 要一起收的錢：同一桌還沒收的單，或一張單和它的追加單
class PosBill {
  final List<PosOrder> orders;
  const PosBill(this.orders);

  bool get many => orders.length > 1;
  String? get tableId => orders.first.dine == 'in' ? orders.first.tableId : null;

  /// 「A3」；外帶的是「第 5 號」、追加過的「第 5、8 號」
  String get title => tableId != null && orders.first.tableName != null
      ? orders.first.tableName!
      : '第 ${[for (final o in orders) o.number].join('、')} 號';

  /// 一共多少、還差多少、已經收了多少（收滿的那幾張也算在裡面）
  int get total => orders.fold(0, (s, o) => s + o.total);
  int get due => orders.fold(0, (s, o) => s + o.due);
  int get taken => total - due;

  /// 資料庫有 0375；沒有的照舊一張一張收
  bool get canCollect => orders.every((o) => o.canCollect);

  /// 一次收完：每一張收還差的（招待 0 元的也一起收好）
  List<PosShare> get rest => [for (final o in orders) if (o.isUnpaid) (order: o, amount: o.due, items: const {})];

  /// 收 [amount] 元（平分、打金額）：從第一張開始填滿
  List<PosShare> spread(int amount) {
    if (amount >= due) return rest;
    var left = amount;
    final out = <PosShare>[];
    for (final o in orders) {
      final a = left < o.due ? left : o.due;
      if (a <= 0) continue;
      out.add((order: o, amount: a, items: const {}));
      left -= a;
    }
    return out;
  }

  /// 勾了哪幾樣（餐點那一行 → 幾份）：每張單上的加起來。前面有人打金額先付過的，最多收到還差的
  List<PosShare> pick(Map<String, int> ticks) {
    final out = <PosShare>[];
    for (final o in orders) {
      final items = {for (final l in o.lines) if ((ticks[l.id] ?? 0) > 0) l.id: ticks[l.id]!};
      final sum = o.lines.fold<int>(0, (s, l) => s + (items[l.id] == null ? 0 : posLineDue(o, l, items[l.id]!)));
      final amount = sum < o.due ? sum : o.due;
      if (items.isEmpty || (amount == 0 && o.due > 0)) continue;
      out.add((order: o, amount: amount, items: items));
    }
    // 收完這一份就沒有了：招待 0 元的那張也一起收好
    if (out.isNotEmpty && posSharesSum(out) == due) {
      final have = {for (final s in out) s.order.id};
      out.addAll([for (final o in orders) if (o.isUnpaid && o.due == 0 && !have.contains(o.id)) (order: o, amount: 0, items: const {})]);
    }
    return out;
  }

  /// 已經收的每一份，照先後
  List<PosPayer> get payers {
    final out = <String, PosPayer>{};
    for (final o in orders) {
      for (final t in o.takes) {
        final had = out[t.key];
        final names = [for (final l in o.lines) if (t.items[l.id] case final n?) n > 1 ? '${l.name} ×$n' : l.name];
        out[t.key] = (
          key: t.key,
          method: t.method,
          amount: (had?.amount ?? 0) + t.amount,
          at: had?.at ?? t.at,
          orders: [...?had?.orders, o.id],
          names: [...?had?.names, ...names],
        );
      }
    }
    return out.values.toList()..sort((a, b) => (a.at ?? DateTime(0)).compareTo(b.at ?? DateTime(0)));
  }
}

/// 剛收好這一份：先換畫面，不等重讀（重讀回來的才是準的）。收滿的先當成收好了
PosBill posBillAfter(PosBill b, String key, String method, List<PosShare> shares, DateTime at) => PosBill([
      for (final o in b.orders)
        switch (shares.where((s) => s.order.id == o.id).firstOrNull) {
          null => o,
          final s => o.withTakes([...o.takes, PosTake(key: key, method: method, amount: s.amount, items: s.items, at: at)],
              paid: s.amount >= o.due),
        }
    ]);

/// 全螢幕的大字單子：一起收的這一張大概多高（[s] 字級倍數、[w] 寬），跟 [posTicketHeight] 同一種估法
double posBillHeight(PosBill b, double s, double w) {
  final inner = w - 32 * s - 4;
  int tall(String t, double font) {
    final units = t.runes.fold<double>(0, (a, r) => a + (r < 0x2E80 ? 0.56 : 1));
    return (units * font / (inner < font ? font : inner)).ceil().clamp(1, 20);
  }

  final small = 15 * s < 14 ? 14.0 : 15 * s;
  var h = 32 * s + 64 * s + 20 * s + (52 * s).clamp(52.0, 76.0) + 8;
  for (final o in b.orders) {
    h += 12 * s + small * 1.45 * tall('第 ${o.number} 號・${o.sourceText}・12 分鐘前　等你接單', small);
    for (final l in o.lines) {
      final extra = [if (l.options.isNotEmpty) l.optionText, if ((l.note ?? '').isNotEmpty) l.note!].join('・');
      h += 6 * s + 24 * s * 1.45 * tall('${l.qty} × ${l.name}　$extra', 22 * s);
    }
  }
  return h;
}

int posSharesSum(Iterable<PosShare> shares) => shares.fold(0, (s, x) => s + x.amount);

/// 預訂內用、客人還沒到的（時間還沒到、也還沒出好）：不跟現在坐在那一桌的一起付，也不擋清桌（同資料庫 pos_table_clear）
bool posNotHere(PosOrder o, DateTime now) => o.isOpen && o.makeStatus != 'served' && o.pickupAt != null && o.pickupAt!.isAfter(now);

/// 還早：半小時以後才來的，桌況先不寫；半小時內要來的，桌子空著就寫「12:30 來」
bool posNotYet(PosOrder o, DateTime now) => posNotHere(o, now) && o.pickupAt!.isAfter(now.add(const Duration(minutes: 30)));

/// 誰一起付：一樣的一起收。內用同一桌的一起，其他的跟追加單一起；昨天留下來的、預訂還沒到的各自分開
String posBillKey(PosOrder o, Map<String, PosOrder> byId, DateTime now) {
  final old = posIsOld(o, now) ? 'old|' : '';
  if (o.dine == 'in' && o.tableId != null && !posNotHere(o, now)) return '${old}t|${o.tableId}';
  var root = o;
  for (var i = 0; i < 10 && byId[root.parentId] != null; i++) {
    root = byId[root.parentId]!;
  }
  return '${old}o|${root.parentId ?? root.id}';
}

/// 還沒收錢的單照「誰一起付」分（[posBillKey]）
List<PosBill> posBills(List<PosOrder> all, {required DateTime now}) {
  final byId = {for (final o in all) o.id: o};
  final out = <String, List<PosOrder>>{};
  for (final o in boardOrders(all, PosBoardTab.unpaid, bizToday())) {
    (out[posBillKey(o, byId, now)] ??= []).add(o);
  }
  return [for (final list in out.values) PosBill(list)];
}

/// 收錢的視窗開著時，這一筆現在的樣子：原本那幾張（剛收滿的也留著看）；[grow]＝同一桌又加點的一起放進來
/// （只收其中一張的不要：別張不能自己跑進來）。分組跟 [posBills] 同一條線，不能只看桌號（Codex P1）。
/// 一個人付的錢橫跨兩張、有一張剛好收滿的：那張也找回來，才看得到他一共付多少、退得回整份（Codex P2）
PosBill posBillNow(PosBill was, List<PosOrder> all, {required DateTime now, required bool grow}) {
  final ids = {for (final o in was.orders) o.id}, byId = {for (final o in all) o.id: o};
  final have = [for (final o in all) if (ids.contains(o.id) && o.status != 'cancelled') o];
  if (have.isEmpty) return was;
  final keys = {for (final o in have) posBillKey(o, byId, now)};
  final list = [
    ...have,
    if (grow)
      for (final o in all)
        if (o.isUnpaid && !ids.contains(o.id) && keys.contains(posBillKey(o, byId, now))) o,
  ];
  for (var i = 0; i < list.length; i++) {
    for (final t in list[i].takes) {
      list.addAll([
        for (final o in all)
          if ((o.isUnpaid || o.isPaid) && !list.contains(o) && o.takes.any((x) => x.key == t.key)) o
      ]);
    }
  }
  return PosBill(list
    ..sort((a, b) {
      final t = a.createdAt.compareTo(b.createdAt);
      return t != 0 ? t : a.number.compareTo(b.number);
    }));
}

/// 這張單要跟哪幾張一起收；已經收好的、取消的是 null
PosBill? posBillOf(PosOrder o, List<PosOrder> all, {required DateTime now}) =>
    posBills(all, now: now).where((b) => b.orders.any((x) => x.id == o.id)).firstOrNull;

// ---------------- 桌況 ----------------
/// 一張桌子現在怎麼了。有好幾張單的照最需要處理的：等接單 → 在做 → 好了還沒收 → 用餐中
enum PosTableState { empty, pending, making, toPay, eating }

extension PosTableStateText on PosTableState {
  String get label => switch (this) {
        PosTableState.empty => '空桌',
        PosTableState.pending => '等接單',
        PosTableState.making => '在做',
        PosTableState.toPay => '好了還沒收',
        PosTableState.eating => '用餐中',
      };
}

/// 收好錢、出好餐的桌子，沒有人按「清桌」多久之後自己變回空桌
const posTableEatFor = Duration(hours: 1);

class PosTableNow {
  final PosTable table;
  final PosTableState state;

  /// 這一輪的客人點的（還坐著的）、快到了的預訂：照先後
  final List<PosOrder> orders;

  /// 要收的那一筆：現在坐著的一起付（沒有人坐著就是預訂的那張）；null＝都收好了
  final PosBill? bill;
  const PosTableNow(this.table, this.state, this.orders, {this.bill});

  /// 第一張單什麼時候點的（預訂的是幾點來）：坐多久從這裡算
  DateTime? get since => orders.isEmpty ? null : orders.first.boardTime;
  int get due => bill?.due ?? 0;
}

/// 每張桌子現在的樣子，照桌子設定的順序
List<PosTableNow> posTableBoard(List<PosTable> tables, List<PosOrder> all, DateTime now) => [
      for (final t in tables)
        () {
          final here = [
            for (final o in all)
              if (o.dine == 'in' && o.tableId == t.id && o.leftAt == null && !posIsOld(o, now) && !posNotYet(o, now) &&
                  (o.isOpen || (o.status == 'closed' && now.difference(o.closedAt ?? o.paidAt ?? o.createdAt) < posTableEatFor)))
                o
          ]..sort((a, b) => a.boardTime.compareTo(b.boardTime));
          // 有人坐著就看坐著的；快到了的預訂只在桌子空著時才算
          final sit = [for (final o in here) if (!posNotHere(o, now)) o], look = sit.isEmpty ? here : sit;
          final state = look.isEmpty
              ? PosTableState.empty
              : look.any((o) => o.status == 'pending')
                  ? PosTableState.pending
                  : look.any((o) => o.isOpen && o.makeStatus != 'served')
                      ? PosTableState.making
                      : look.any((o) => o.isUnpaid)
                          ? PosTableState.toPay
                          : PosTableState.eating;
          return PosTableNow(t, state, here, bill: posBills(look, now: now).firstOrNull);
        }()
    ];

/// 「坐 25 分」「坐 1 小時 5 分」；預訂快到了的是「12:30 來」
String posSatText(DateTime since, DateTime now) {
  if (since.difference(now).inMinutes >= 1) return posComeText(since, now: now);
  final m = now.difference(since).inMinutes;
  if (m < 1) return '剛坐下';
  return m < 60 ? '坐 $m 分' : '坐 ${m ~/ 60} 小時${m % 60 == 0 ? '' : ' ${m % 60} 分'}';
}
