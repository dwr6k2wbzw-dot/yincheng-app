import 'package:yincheng_ops/zg_now.dart';
import 'models.dart';

/// 每家店最後看的月份（GPT63D-03：老闆、B 店老闆按「下個月」到 1 月，過一下班表又變回 12 月；
/// 分頁被重建時 State 重新開始，月份回到本月）。記在這次打開的 App 裡，30 分鐘內回來照舊停在那個月
final _lastMonth = <String, (DateTime, DateTime)>{};
const _lastMonthKeep = Duration(minutes: 30);

DateTime scheduleStartMonth(String store, {DateTime? now}) {
  final v = _lastMonth[store];
  if (v != null && (now ?? zgNow()).difference(v.$2) < _lastMonthKeep) return v.$1;
  return bizMonth();
}

void rememberScheduleMonth(String store, DateTime month, {DateTime? now}) =>
    _lastMonth[store] = (DateTime(month.year, month.month), now ?? zgNow());
