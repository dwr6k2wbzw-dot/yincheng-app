// 營業時間與公休（ops 0215，修改清單 #37，老闆 2026-12-07；只在公版）：設一次，訂位和班表共用。
// 公休跟訂位設定的「每週公休」是同一個（資料庫兩邊同步）；自動排班遇到公休那天不排人。
import '../config.dart';
import 'repository.dart';
import 'shift_planner.dart';

const _weekdayNames = ['一', '二', '三', '四', '五', '六', '日'];

/// 1＝週一 … 7＝週日
String weekdayName(int d) => '週${_weekdayNames[(d - 1).clamp(0, 6)]}';

class StoreHours {
  /// 每週公休（1＝週一 … 7＝週日，排好序）
  final List<int> closed;

  /// 營業時間 HH:mm；打烊比開門早＝過半夜。沒設是 null
  final String? open;
  final String? close;

  /// 公版的店才能在這裡改（兩家店照舊在訂位設定、班表各自設）
  final bool saas;
  const StoreHours(
      {this.closed = const [], this.open, this.close, this.saas = false});

  factory StoreHours.fromJson(Map<String, dynamic> j) => StoreHours(
        closed: [
          for (final x in (j['closed'] as List? ?? const [])) (x as num).toInt()
        ]..sort(),
        open: j['open'] as String?,
        close: j['close'] as String?,
        saas: j['saas'] == true,
      );

  bool get hasHours => open != null && close != null;
  bool get overnight => hasHours && close!.compareTo(open!) < 0;

  /// 「每週一、週二公休」／「沒有固定公休」
  String get closedText => closed.isEmpty
      ? '沒有固定公休'
      : '每${[for (final d in closed) weekdayName(d)].join('、')}公休';

  /// 「18:00–02:00（隔天）」；沒設是 null。時間中間放不斷行的記號
  String? get hoursText =>
      hasHours ? '$open⁠–⁠$close${overnight ? '（隔天）' : ''}' : null;

  /// 一行摘要：「18:00–02:00（隔天）・每週一公休」
  String get summary =>
      [if (hoursText != null) hoursText!, closedText].join('・');
}

/// 自動排班用：公休的星期幾當作不用排人（只給這次排班算，不存回排班人力；取消公休就照原本的人數）。
/// 特別日子照特別日子的設定。
ShiftPlanSetup setupWithClosed(ShiftPlanSetup s, Iterable<int> closed) {
  final c = closed.toSet();
  if (c.isEmpty) return s;
  return ShiftPlanSetup(
    partWeekdayMarks: s.partWeekdayMarks,
    offPerDay: s.offPerDay,
    offMonthMax: s.offMonthMax,
    preferRun: s.preferRun,
    otherStoreDays: s.otherStoreDays,
    pairRules: s.pairRules,
    staffing: {
      for (var w = 1; w <= 7; w++)
        if (c.contains(w))
          w: const StaffingNeed(0, 0, {})
        else if (s.staffing[w] != null)
          w: s.staffing[w]!,
    },
    specialDays: s.specialDays,
    deadline: s.deadline,
    rules: s.rules,
    requests: s.requests,
  );
}

/// 排班要用的設定＋公休（公版）：自動排班、班表缺人的提醒都照這份算。公休讀不到就照原本的設定（不擋班表）。
/// 排班條件頁（改每天要幾人）不要用這個，不然會把公休那天的 0 人存回去。
Future<ShiftPlanSetup> shiftPlanSetupWithHours(Repository repo, String storeId, DateTime month) async {
  final s = await repo.shiftPlanSetup(storeId, month);
  if (!AppConfig.selfSignup) return s;
  try {
    final h = await repo.storeHours(storeId);
    return h == null ? s : setupWithClosed(s, h.closed);
  } catch (_) {
    return s;
  }
}
