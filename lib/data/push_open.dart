// 點手機通知打開 App（修改清單 #56、ops 0212）：網址帶 ?open=schedule&sid=<店的 id> → 切到那家店的班表。
// 純函式，方便測試（不依賴網頁）。

final _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

/// 點通知要打開哪一頁：schedule＝班表（0212）、reminders＝提醒（0228 指定日期的提醒）；
/// ops 0292 多：payables 待匯款、docs 資料庫（文件快到期）、reservations 那一天的訂位（&day=）、plan 方案與付款、overview 總覽（每日摘要）
/// ops 0320 多：community 掌櫃商圈（有新私訊、本店貼文有新留言）；ops 0359 多 &view=help（同區有店家缺人）、local（週報）
/// ops 0342 多：ledger 帳務那個月（&day=；月結廠商的進貨變了，要重新核對）
/// ops 0367 多：payslip 我的薪資單、attendance 出勤管理（補登、加班等你核准）
/// ops 0372 多：owner 老闆與移交（有人回覆了；被邀請的店長＝打開 App 就會問）、openapi 開放平台（金鑰快到期）
const pushOpenTargets = {
  'schedule', 'reminders', 'payables', 'docs', 'reservations', 'plan', 'overview', 'community', 'ledger', 'payslip', 'attendance',
  'owner', 'openapi'
};

/// 通知要打開的店；不是點通知打開的回 null
String? pushOpenStore(Uri u) {
  if (!pushOpenTargets.contains(u.queryParameters['open'])) return null;
  final sid = u.queryParameters['sid'];
  return sid != null && _uuid.hasMatch(sid) ? sid.toLowerCase() : null;
}

final _day = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// 要切到哪裡：分頁名稱（「班表」「總覽」），或「提醒」、`push:payables`、`push:docs`、`push:plan`、
/// `push:reservations:YYYY-MM-DD`（主畫面另外打開那一頁）、`push:ledger:YYYY-MM-DD`（帳務切到那個月）
String pushOpenTab(Uri u) {
  String withDay(String to) {
    final d = u.queryParameters['day'];
    return d != null && _day.hasMatch(d) && DateTime.tryParse(d) != null ? '$to:$d' : to;
  }

  switch (u.queryParameters['open']) {
    case 'reminders':
      return '提醒';
    case 'overview':
      return '總覽';
    case 'payables':
      return 'push:payables';
    case 'docs':
      return 'push:docs';
    case 'plan':
      return 'push:plan';
    case 'payslip':
      return 'push:payslip';
    case 'attendance':
      return 'push:attendance';
    case 'owner':
      return 'push:owner';
    case 'openapi':
      return 'push:openapi';
    case 'community':
      final view = u.queryParameters['view'];
      return view == 'help' || view == 'local' ? 'push:community:$view' : 'push:community';
    case 'reservations':
      return withDay('push:reservations');
    case 'ledger':
      return withDay('push:ledger');
    default:
      return '班表';
  }
}

/// 手機通知的種類（ops 0292 public.push_prefs 回的 kind）：畫面上的名字、說明
class PushKindInfo {
  const PushKindInfo(this.title, this.desc);
  final String title;
  final String desc;
}

const pushKindInfo = <String, PushKindInfo>{
  'published': PushKindInfo('班表公布', '老闆、店長公布新的班表時。'),
  'changed': PushKindInfo('你的班被換了', '別人改了、或對調了你某一天的班（自己改的不會通知）。'),
  'reminder': PushKindInfo('今天要做', '指定日期的提醒，到那天下午 3 點（指定給你、你當天有班、或沒指定給誰的）。'),
  'payslip': PushKindInfo('薪資單', '老闆、店長發布薪資時（通知不寫金額）。'),
  'attendance': PushKindInfo('補登、加班等你核准', '有人送出補登打卡、加班申請時。'),
  'digest': PushKindInfo('每日營運摘要', '每天早上 10 點：昨天營收、來客、跟上週同一天比，今天幾組訂位、有什麼待辦。'),
  'booking': PushKindInfo('新訂位、取消', '客人線上訂位、取消、申請改人數、自己改時間時馬上通知；通知信沒寄出去、今天不開放卻還有訂位時也會。'),
  'noshow': PushKindInfo('訂位待確認', '昨天有訂位過了時間還沒按入座，早上 11 點提醒你確認來了沒。'),
  'payables': PushKindInfo('待匯款提醒', '薪資、廠商、租金等款項到期前 3 天，早上 9 點多提醒；核對過的廠商進貨金額變了，也會通知你重新核對。'),
  'document': PushKindInfo('文件快到期', '合約、保險等文件快到期（你看得到的那幾份）。'),
  'trial': PushKindInfo('試用快到期', '試用剩 7 天、3 天、1 天那天各提醒一次。'),
  'account': PushKindInfo('店的帳號', '加老闆、移交有人回覆，開放平台的金鑰快到期時。'),
  'community': PushKindInfo('掌燈商圈', '有人邀請你、接受邀請、傳訊息、留言或回覆你，還有同區的店三天內缺人（預設關；通知不寫店名和內容）。'),
};

/// 帳號底下都是用點單的店（[pos]：早餐店、飲料店，沒有訂位）：不列訂位那一種，摘要寫張數（ops 0346）；null＝不列
PushKindInfo? pushInfoFor(String kind, {bool pos = false}) => !pos
    ? pushKindInfo[kind]
    : switch (kind) {
        'noshow' || 'booking' => null,
        'digest' => const PushKindInfo('每日營運摘要', '每天早上 10 點：昨天營收、跟上週同一天比、賣了幾張單，還有什麼待辦。'),
        _ => pushKindInfo[kind],
      };

/// 這個帳號的一種通知開著沒（push_prefs 回的一筆）
class PushPref {
  const PushPref(this.kind, this.on);
  final String kind;
  final bool on;

  /// 不認得的種類（之後資料庫多的）略過，畫面只列認得的
  static List<PushPref> listFrom(Object? j) => [
        if (j is List)
          for (final x in j)
            if (x is Map && x['kind'] is String && pushKindInfo.containsKey(x['kind']))
              PushPref(x['kind'] as String, x['on'] != false),
      ];
}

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
