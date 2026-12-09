// 點手機通知打開 App（修改清單 #56、ops 0212）：網址帶 ?open=schedule&sid=<店的 id> → 切到那家店的班表。
// 純函式，方便測試（不依賴網頁）。

final _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

/// 點通知要打開哪一頁：schedule＝班表（0212）、reminders＝提醒（0228 指定日期的提醒）
const pushOpenTargets = {'schedule', 'reminders'};

/// 通知要打開的店；不是點通知打開的回 null
String? pushOpenStore(Uri u) {
  if (!pushOpenTargets.contains(u.queryParameters['open'])) return null;
  final sid = u.queryParameters['sid'];
  return sid != null && _uuid.hasMatch(sid) ? sid.toLowerCase() : null;
}

/// 要切到哪一頁：班表回「班表」分頁、提醒回「提醒」（主畫面另外打開交接・提醒頁的提醒分頁）
String pushOpenTab(Uri u) => u.queryParameters['open'] == 'reminders' ? '提醒' : '班表';

/// 推播的狀態（瀏覽器回的）
enum PushState {
  /// 可以開
  ok,

  /// iPhone、已經加到主畫面：可以開
  iosOk,

  /// iPhone 還沒加到主畫面：要先加
  iosHome,

  /// 通知被擋掉了（瀏覽器設定）
  denied,

  /// iPhone 的通知被擋掉了（手機設定）
  iosDenied,

  /// 這個瀏覽器不支援
  unsupported,
}

PushState pushStateOf(String? s) => switch (s) {
      'ok' => PushState.ok,
      'ios-ok' => PushState.iosOk,
      'ios-home' => PushState.iosHome,
      'denied' => PushState.denied,
      'ios-denied' => PushState.iosDenied,
      _ => PushState.unsupported,
    };

/// 瀏覽器給的訂閱（PushSubscription.toJSON()）
class PushSub {
  const PushSub(
      {required this.endpoint, required this.p256dh, required this.auth});
  final String endpoint;
  final String p256dh;
  final String auth;

  static PushSub? fromJson(Object? j) {
    if (j is! Map) return null;
    final keys = j['keys'];
    if (j['endpoint'] is! String ||
        keys is! Map ||
        keys['p256dh'] is! String ||
        keys['auth'] is! String) return null;
    return PushSub(
        endpoint: j['endpoint'] as String,
        p256dh: keys['p256dh'] as String,
        auth: keys['auth'] as String);
  }
}

/// 跟瀏覽器要推播（測試換成假的）
abstract class PushBridge {
  PushState info();

  /// 這支手機現在的訂閱（沒有回 null）
  Future<PushSub?> current();

  /// 要在使用者點下去的當下叫：問權限、訂閱
  Future<PushSub> subscribe(String publicKey);

  /// 退掉這支手機的訂閱，回原本的網址（沒有回 null）
  Future<String?> unsubscribe();
}
