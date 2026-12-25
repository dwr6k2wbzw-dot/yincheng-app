// 斷網時先記著的單（第 7 批之 2，測試報告 E-16）：早餐店尖峰斷網，原本一張都存不下來，購物車卡在「重試原單」。
// 只存在這台裝置（`pos_wait_<店>`），每一份跟購物車（`pos_cart_<店>`）同一種寫法，連訂單代號、怎麼收錢一起記。
// 網路好了照順序一張一張送；代號一樣，重送也只會有一張單、不會重複收錢（資料庫看代號，ops 0302）。
library;

import 'dart:convert';
import 'dart:math' as math;

import '../services/clock.dart';
import 'pos.dart';

/// 一台最多先記幾張
const posWaitMax = 100;

class PosWaiting {
  /// 離線幾號：還沒有取餐號，先用這個叫（每個營業日從 1 開始）
  final int no;
  final DateTime at;

  /// 點的那個營業日（yyyy-mm-dd）：換日之後才連上的不自動送，不然會算進隔天的營收
  final String day;
  final Map<String, dynamic> cart;

  /// 送出去被擋下來的原因；null＝還在等網路
  final String? error;

  /// 一次都還沒送過（一開始就知道沒網路）：資料庫一定沒有這張。送過的不管有沒有回應，都可能其實成立了
  final bool fresh;

  /// 店員按了「不要了」，可是那時候連不上、不知道剛剛有沒有送到：不會再送，網路好了先確認（Codex P1）
  final bool dropped;
  const PosWaiting(
      {required this.no, required this.at, required this.day, required this.cart, this.error, this.fresh = false, this.dropped = false});

  static PosWaiting? from(Object? j) {
    if (j is! Map || j['cart'] is! Map || j['no'] is! int) return null;
    final at = DateTime.tryParse('${j['at']}');
    if (at == null || (j['cart'] as Map)['key'] is! String) return null;
    final w = PosWaiting(
        no: j['no'] as int, at: at, day: '${j['day']}', cart: Map<String, dynamic>.from(j['cart'] as Map), error: j['error'] as String?,
        fresh: j['fresh'] == true, dropped: j['dropped'] == true);
    return w.lines.isEmpty ? null : w;
  }

  Map<String, dynamic> toJson() => {
        'no': no, 'at': at.toIso8601String(), 'day': day, 'cart': cart, if (error != null) 'error': error,
        if (fresh) 'fresh': true, if (dropped) 'dropped': true,
      };

  PosWaiting _with({String? error, bool? fresh, bool? dropped}) =>
      PosWaiting(no: no, at: at, day: day, cart: cart, error: error, fresh: fresh ?? this.fresh, dropped: dropped ?? this.dropped);

  /// 訂單代號
  String get key => cart['key'] as String;

  List<PosDraftLine> get lines => [
        for (final x in (cart['lines'] as List? ?? const []))
          if (PosDraftLine.fromSaved(x) case final l?) l
      ];
  PosDiscount? get discount => PosDiscount.fromJson(cart['discount']);
  int get total {
    final sum = draftTotal(lines);
    return math.max(0, sum - (discount?.amountOf(sum) ?? 0));
  }

  /// 怎麼收的：null＝還沒收（稍後收）
  String? get pay => cart['pay'] == 'later' ? null : cart['pay'] as String?;
  List<PosPart> get parts => posPartsFrom(cart['pays']);
  int? get given => (cart['received'] as num?)?.toInt();
  String get dine => cart['dine'] == 'in' ? 'in' : 'out';
  String get guest => (cart['guest'] as String? ?? '').trim();

  String get payText => pay == null ? '還沒收錢' : '已收 ${parts.isEmpty ? posPayText(pay) : posPartsText(parts)}';

  /// 「離線 3 號・王先生」
  String get title => ['離線 $no 號', if (guest.isNotEmpty) guest].join('・');

  /// 幾點來拿；等到網路好的時候已經過了就不帶（資料庫不收過了的時間）
  DateTime? pickupAt(DateTime now) {
    final at = DateTime.tryParse(cart['pickup'] as String? ?? '');
    return at == null || posPickupPast(now, at) ? null : at;
  }

  /// 送出去的備註：後面寫是斷網時點的、離線幾號，對得上剛剛叫的號碼（一共最多 100 字）
  String get note {
    final t = toTaipei(at), said = (cart['note'] as String? ?? '').trim();
    final tail = '離線 $no 號，${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')} 點的';
    final room = 100 - tail.length - 1;
    return said.isEmpty ? tail : '${said.length > room ? said.substring(0, room) : said}・$tail';
  }
}

/// 這台先記著的全部，和這個營業日編到幾號了（都送出去了也接著編：剛剛的「離線 1 號」客人可能還在等）
class PosWaitBox {
  final String day;
  final int last;
  final List<PosWaiting> list;
  const PosWaitBox({this.day = '', this.last = 0, this.list = const []});

  static String dayText(DateTime bizDay) => '${bizDay.year}-${'${bizDay.month}'.padLeft(2, '0')}-${'${bizDay.day}'.padLeft(2, '0')}';

  /// [fresh]＝這張一次都還沒送過
  PosWaitBox add(Map<String, dynamic> cart, {required DateTime now, required DateTime bizDay, bool fresh = false}) {
    // 同一張已經在裡面（連按兩下）：不重複記
    if (list.any((w) => w.key == cart['key'])) return this;
    final d = dayText(bizDay), no = d == day ? last + 1 : 1;
    return PosWaitBox(day: d, last: no, list: [...list, PosWaiting(no: no, at: now, day: d, cart: cart, fresh: fresh)]);
  }

  PosWaitBox _change(String key, PosWaiting Function(PosWaiting w) f) =>
      PosWaitBox(day: day, last: last, list: [for (final w in list) w.key == key ? f(w) : w]);

  PosWaitBox without(String key) => withoutAll({key});
  PosWaitBox withoutAll(Set<String> keys) => PosWaitBox(day: day, last: last, list: [for (final w in list) if (!keys.contains(w.key)) w]);

  PosWaitBox withError(String key, String? error) => _change(key, (w) => w._with(error: error));

  /// 要送了：從這一刻起，就算沒有回應也可能其實成立了
  PosWaitBox tried(String key) => _change(key, (w) => w._with(error: w.error, fresh: false));

  /// 客人不要了，還不知道剛剛有沒有送到
  PosWaitBox drop(String key) => _change(key, (w) => w._with(dropped: true));

  /// 網路好了自己送的那幾張：今天點的、沒有被擋下來的
  List<PosWaiting> due(DateTime bizDay) => [for (final w in list) if (!w.dropped && w.error == null && w.day == dayText(bizDay)) w];

  /// 不要了、等網路好了確認有沒有送到的
  List<PosWaiting> get unsure => [for (final w in list) if (w.dropped && w.error == null) w];

  /// 還要送的（不要了的不算）
  List<PosWaiting> get wanted => [for (final w in list) if (!w.dropped) w];

  /// 要店員處理的：被擋下來的、換日之前點的、不要了可是其實送到了的
  List<PosWaiting> stuck(DateTime bizDay) =>
      [for (final w in list) if (w.error != null || (!w.dropped && w.day != dayText(bizDay))) w];
}

PosWaitBox posWaitFrom(String? raw) {
  if (raw == null) return const PosWaitBox();
  try {
    final j = jsonDecode(raw) as Map;
    return PosWaitBox(day: '${j['day']}', last: (j['last'] as num?)?.toInt() ?? 0, list: [
      for (final x in j['list'] as List)
        if (PosWaiting.from(x) case final w?) w
    ]);
  } catch (_) {
    return const PosWaitBox();
  }
}

String posWaitJson(PosWaitBox b) => jsonEncode({'day': b.day, 'last': b.last, 'list': [for (final w in b.list) w.toJson()]});

/// 連不上：網路斷了、等太久沒回應
bool posNoNetwork(Object e) {
  final s = '$e';
  return ['ClientException', 'TimeoutException', 'Failed to fetch', 'Load failed', 'XMLHttpRequest', 'SocketException', 'NetworkError', 'AuthRetryableFetchException', 'connection abort']
      .any(s.contains);
}

/// 送出去真的被資料庫擋下來（不是連不上、不是忙一下）：要店員處理，不用一直重送
bool posWaitRejected(Object e) {
  final s = '$e';
  if (RegExp(r'code: (57014|40001|40P01|53[0-9A-Z]{3}|08[0-9A-Z]{3})[,)]').hasMatch(s)) return false;
  return RegExp(r'POS_[A-Z_]+：').hasMatch(s) || RegExp(r'code: (?!PGRST)[0-9A-Z]{5}[,)]').hasMatch(s);
}
