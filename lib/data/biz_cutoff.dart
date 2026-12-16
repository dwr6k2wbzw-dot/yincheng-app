// 營業日幾點換日（ops 0273，老闆 2026-12-16「改成每家店自己設」）：照目前這家店的 stores.business_day_cutoff。
// 兩家店、還沒讀到＝凌晨 6 點（原本全 App 寫死的時間）；早餐店、小吃店開店是凌晨 3 點。
// App 一次只看一家店，所以用一個全域的值：切店時 AppState 換掉（`setBizCutoff`）。

/// 現在這家店幾點換日（從半夜 12 點算起的分鐘，0～360）
int bizCutoffMinutes = 360;

// 用店家 id 記（店名可以改；Codex P2）
final _byStore = <String, int>{};

/// 讀店家清單時記下每家店的換日時間（「06:00:00」）；看不懂就不記（照預設 6 點）
void rememberBizCutoff(String storeId, Object? raw) {
  final m = parseBizCutoff(raw);
  if (m == null) {
    _byStore.remove(storeId);
  } else {
    _byStore[storeId] = m;
  }
}

/// 這家店幾點換日（沒記到＝凌晨 6 點）
int bizCutoffOf(String? storeId) => _byStore[storeId] ?? 360;

/// 切店時換成那家店的換日時間
void setBizCutoff(int? minutes) =>
    bizCutoffMinutes = (minutes == null || minutes < 0 || minutes > 360) ? 360 : minutes;

/// 「03:00:00」「3:30」→ 分鐘；看不懂回 null
int? parseBizCutoff(Object? raw) {
  if (raw is! String) return null;
  final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(raw.trim());
  if (m == null) return null;
  final v = int.parse(m[1]!) * 60 + int.parse(m[2]!);
  return v >= 0 && v <= 360 ? v : null;
}

/// 給人看的：「凌晨 6 點」「凌晨 3 點半」「半夜 12 點」
String bizCutoffText([int? minutes]) {
  final v = minutes ?? bizCutoffMinutes;
  if (v == 0) return '半夜 12 點';
  final h = v ~/ 60, half = v % 60 == 30;
  if (h == 0) return '半夜 12 點半'; // 不寫「凌晨 0 點半」
  return '凌晨 $h 點${half ? '半' : ''}';
}

/// 一天裡的分鐘數（0～1439）在不在換日之前（＝算前一個營業日）
bool beforeBizCutoff(int minuteOfDay) => minuteOfDay < bizCutoffMinutes;
