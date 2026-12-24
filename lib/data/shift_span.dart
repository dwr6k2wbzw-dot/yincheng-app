/// 一個班的時間（第 6 批之 3，ops 0367）：起訖，加上中間不算工時的休息。
/// App 裡寫成一個字串到處傳，前面那段起訖跟以前一樣：
///   11:00-21:00            沒有休息
///   11:00-21:00|30         中間休息 30 分，幾點休看現場
///   11:00-21:00|180@14:00  兩頭班：11:00–14:00、17:00–21:00
library;

class ShiftSpan {
  const ShiftSpan(this.start, this.end, {this.rest = 0, this.restAt});

  /// 幾分鐘（0～1439）。[end]、[restAt] 過午夜的會大於 1440；下班比上班早或一樣＝隔天
  final int start, end;
  final int rest;
  final int? restAt;

  static final _re = RegExp(r'^\s*(\d{1,2}):(\d{2})\s*[-~～–]\s*(\d{1,2}):(\d{2})\s*(?:\|(\d{1,4})(?:@(\d{1,2}):(\d{2}))?)?$');

  static ShiftSpan? parse(String? s) {
    final m = s == null ? null : _re.firstMatch(s);
    if (m == null) return null;
    int? at(int h, int mi) {
      final x = int.parse(m[h]!), y = int.parse(m[mi]!);
      return x > 23 || y > 59 ? null : x * 60 + y;
    }

    final a = at(1, 2);
    var b = at(3, 4);
    if (a == null || b == null) return null;
    if (b <= a) b += 1440;
    final rest = m[5] == null ? 0 : int.parse(m[5]!);
    var r = rest == 0 || m[6] == null ? null : at(6, 7);
    if (r != null && r <= a) r += 1440;
    return rest >= b - a || (r != null && r + rest >= b) ? ShiftSpan(a, b) : ShiftSpan(a, b, rest: rest, restAt: r);
  }

  /// 兩段打的時間（11:00-14:00、17:00-21:00）合成一個班：中間空著的就是休息。對不起來回 null
  static ShiftSpan? joined(ShiftSpan first, ShiftSpan second) {
    var a = second.start, b = second.end;
    while (a < first.end) {
      a += 1440;
      b += 1440;
    }
    if (a == first.end || b - first.start > 1440) return null;
    return ShiftSpan(first.start, b, rest: a - first.end, restAt: first.end);
  }

  bool get split => restAt != null;
  int get minutes => end - start - rest;
  double get hours => minutes / 60;

  /// 兩頭班＝兩段；其他＝一段
  List<(int, int)> get parts => restAt == null ? [(start, end)] : [(start, restAt!), (restAt! + rest, end)];

  static String hm(int m) => '${(m ~/ 60 % 24).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

  /// 存進資料庫的起訖（time_range）、休息幾點開始（break_start）
  String get range => '${hm(start)}-${hm(end)}';
  String? get restStart => restAt == null ? null : hm(restAt!);

  /// 帶著休息的整個字串（見最上面）
  String get code => rest == 0 ? range : '$range|$rest${restAt == null ? '' : '@${hm(restAt!)}'}';

  /// 給人看的。[dash] 起訖中間用什麼；[nextDay] 過午夜的寫「隔日」
  String text({String dash = '–', bool nextDay = false}) {
    var said = !nextDay;
    String at(int m) {
      if (said || m < 1440) return hm(m);
      said = true;
      return '隔日 ${hm(m)}';
    }

    final t = [for (final (a, b) in parts) '${at(a)}$dash${at(b)}'].join('、');
    return rest == 0 || split ? t : '$t（休 $rest 分）';
  }
}

/// 班別的時間給人看；看不懂的照原樣
String shiftSpanText(String? s, {String dash = '–', bool nextDay = false}) =>
    ShiftSpan.parse(s)?.text(dash: dash, nextDay: nextDay) ?? s ?? '';

/// 起訖＋休息 → 一個字串（[ShiftSpan.code]）；沒有休息就是原本的起訖
String shiftSpanCode(String range, int minutes, String? from) => minutes <= 0 ? range : '$range|$minutes${from == null ? '' : '@$from'}';

/// 請假（ops 0367）：本來要上班、沒來。不算月休也不算特休，月薪的人算薪水時會扣
const absenceMarks = {'病假', '事假'};

/// 沒上班的記號，照班表選單的順序
const awayMarks = {'休', '指休', '特休', ...absenceMarks};
