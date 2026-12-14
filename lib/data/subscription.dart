/// 公版的試用與帳號狀態、條款（ops 0188，老闆 2026-12-03：每月 990 含稅、分店每家 690、先不開年繳、金流綠界）。
/// 兩家店沒有訂閱紀錄（managed=false），畫面上什麼都不顯示。
library;

/// 登入頁、開店註冊頁寫的試用和月費（正式版第二輪實測 12/10 #6）。
/// 改試用天數或價錢，資料庫 trial_days／price_first_store／price_extra_store 和條款要一起改
const signupOfferText = '免費試用 60 天，不用綁信用卡；之後每月 \$990，分店每家 \$690';

class SubscriptionStatus {
  const SubscriptionStatus({
    required this.managed,
    this.status,
    this.access = 'full',
    this.trialEndsAt,
    this.daysLeft,
    this.pastDueSince,
    this.storeCount = 1,
    this.priceFirst,
    this.priceExtra,
    this.monthlyTotal,
    this.closing = false,
    this.deleteAfter,
    this.bookingPauseAt,
    this.branchClosed = false,
    this.openStores,
  });

  /// 有沒有訂閱紀錄（兩家店、還沒更新的資料庫＝false）
  final bool managed;

  /// trial 試用中、active 正常、past_due 扣款失敗、suspended 停用、cancelled 已取消
  final String? status;

  /// full 照常、readonly 只能看、suspended 停用（也只能看）
  final String access;
  final DateTime? trialEndsAt;
  final int? daysLeft;
  final DateTime? pastDueSince;
  final int storeCount;

  /// 價格只有老闆拿得到（其他人是 null）
  final int? priceFirst, priceExtra, monthlyTotal;

  /// 老闆申請刪除店家了（ops 0190）：整個帳號底下的店只能看，deleteAfter 那天以後真的刪掉、不能恢復
  final bool closing;
  final DateTime? deleteAfter;

  /// 客人線上訂位頁哪一刻起暫停（ops 0192：試用到期 14 天後、扣款失敗 21 天後、停權馬上；null＝不會暫停）
  final DateTime? bookingPauseAt;

  /// 這家分店關閉了（ops 0240）：只能看、月費不算；老闆可以在「方案與付款」重新打開
  final bool branchClosed;

  /// 帳號底下還開著幾家（ops 0240；資料庫還沒更新是 null）
  final int? openStores;

  static const none = SubscriptionStatus(managed: false);

  bool get readOnly => managed && (access != 'full' || branchClosed);
  bool get trial => status == 'trial';

  factory SubscriptionStatus.fromJson(Map<String, dynamic> j) {
    DateTime? d(Object? v) => v == null ? null : DateTime.tryParse(v.toString())?.toLocal();
    int? i(Object? v) => v == null ? null : (v is num ? v.toInt() : int.tryParse(v.toString()));
    return SubscriptionStatus(
      managed: j['managed'] == true,
      status: j['status'] as String?,
      access: (j['access'] as String?) ?? 'full',
      trialEndsAt: d(j['trial_ends_at']),
      daysLeft: i(j['days_left']),
      pastDueSince: d(j['past_due_since']),
      storeCount: i(j['store_count']) ?? 1,
      priceFirst: i(j['price_first']),
      priceExtra: i(j['price_extra']),
      monthlyTotal: i(j['monthly_total']),
      closing: j['closing'] == true,
      deleteAfter: d(j['delete_after']),
      bookingPauseAt: d(j['booking_pause_at']),
      branchClosed: j['branch_closed'] == true,
      openStores: i(j['open_stores']),
    );
  }
}

/// 標題列下面那一條：要不要顯示、寫什麼、是不是警告色。不用顯示回 null
({String text, bool warn})? subscriptionBanner(SubscriptionStatus s, {required bool owner}) {
  if (!s.managed) return null;
  // 申請刪除（ops 0190）：大家都看得到哪天刪；老闆可以在「方案與付款」恢復
  if (s.closing) {
    final when = s.deleteAfter == null ? '' : '，${closeDayText(s.deleteAfter!)}會刪除所有資料';
    return (
      text: owner ? '這家店已經申請刪除$when。要繼續用，到「方案與付款」恢復。' : '這家店已經申請刪除$when，現在只能看。',
      warn: true
    );
  }
  // 關閉的分店（ops 0240）
  if (s.branchClosed) {
    return (
      text: owner ? '這家分店已經關閉，現在只能看、匯出。要再用，到「方案與付款」重新打開。' : '這家分店已經關閉，現在只能看。',
      warn: true
    );
  }
  final b = bookingPauseText(s) ?? '';
  if (s.access == 'suspended') {
    return (text: owner ? '帳號已停用，資料只能看。$b$resumeText。' : '這家店的帳號已停用，資料只能看。$b', warn: true);
  }
  if (s.readOnly) {
    final why = switch (s.status) {
      'trial' => '試用已經結束',
      'past_due' => '扣款沒有成功',
      'cancelled' => '方案已取消',
      _ => '還沒付款',
    };
    return (
      text: owner ? '$why，現在只能看、不能新增或修改。$b$resumeText。' : '$why，現在只能看、不能新增或修改。$b請找老闆處理。',
      warn: true
    );
  }
  if (s.status == 'past_due') {
    return (text: owner ? selfPayOpen ? '這個月扣款沒有成功，請更新付款方式，以免變成只能看。' : '這個月扣款沒有成功，請聯絡我們處理，以免變成只能看。' : '這家店這個月扣款沒有成功，請提醒老闆。', warn: true);
  }
  // 試用最後 7 天才提醒；老闆才看得到（員工不用煩惱付款）
  if (s.trial && owner && (s.daysLeft ?? 99) <= 7) {
    final n = s.daysLeft ?? 0;
    return (text: n <= 0 ? '今天是試用最後一天。' : '試用還剩 $n 天。', warn: false);
  }
  return null;
}

/// 客人自己在 App 裡綁卡付款開放了沒有（綠界）。還沒開放時，到期的店要「聯絡開通」，
/// 畫面不能寫「付款後馬上恢復」這種按不到的承諾（ChatGPT 驗收 ZG-01，2026-12-11）。接好綠界改成 true。
const selfPayOpen = false;

/// 客服信箱（條款頁寫的同一個）：許願單 2026-12-15 拿掉以後，「聯絡開通」、說明頁都改寫信到這裡（老闆）
const supportEmail = 'yincheng2020@gmail.com';

/// 「聯絡開通」／說明頁「寫信給我們」：主旨先帶好店名
String supportMailto(String storeName, {String topic = '聯絡開通'}) =>
    'mailto:$supportEmail?subject=${Uri.encodeComponent('掌櫃 $topic：$storeName')}';

/// 到期、停用之後怎麼恢復的那一句
String get resumeText => selfPayOpen ? '付款後馬上恢復' : '聯絡我們開通後馬上恢復';

/// 只能看的時候，要繼續用的那顆按鈕
String get resumeAction => selfPayOpen ? '付款繼續使用' : '聯絡開通';

/// 標題列那條右邊的按鈕字（第五份報告 U22，老闆 2026-12-07）：只能看的時候寫要做什麼，不只寫「方案」
String subscriptionBannerAction(SubscriptionStatus s) {
  if (s.closing) return '恢復';
  if (s.branchClosed) return '重新打開';
  if (s.access == 'suspended' || s.readOnly) return resumeAction;
  if (s.status == 'past_due') return selfPayOpen ? '更新付款方式' : '聯絡我們';
  return '看方案';
}

/// 只能看的時候，點到變灰的寫入按鈕跳出的那一句（ZG-02）。開頭跟資料庫擋下來的一樣，提示條才會多一顆「方案與付款」
String readOnlyNotice(SubscriptionStatus s) {
  if (s.closing) return '這家店已經申請刪除，現在只能看、匯出。';
  if (s.branchClosed) return '這家分店已經關閉，現在只能看、匯出。';
  if (s.access == 'suspended') return '這家店的帳號已經停用，現在只能看、不能新增或修改。';
  return '試用已經結束或還沒付款，現在只能看、不能新增或修改。';
}

/// 資料庫「只能看」擋下來的訊息（ops 0188／0190／0222 的 READONLY：，friendlyError 拿掉代碼之後的字）。
/// 提示條看到這種就多一顆「方案與付款」（掌櫃全 10 情境重測 P0 #1）
bool isReadOnlyMessage(String msg) =>
    msg.startsWith('試用已經結束') || msg.startsWith('這家店的帳號已經停用') || msg.startsWith('這家店已經申請刪除') ||
    msg.startsWith('這家分店已經關閉');

/// 試用到期後會怎樣，照日子排一條（第五份報告 U23）：試用結束 → 只能看 → 14 天後訂位頁暫停 → 付款馬上恢復。
/// 不是試用中、或還不知道試用哪天結束回空的
List<(String, String)> trialTimeline(SubscriptionStatus s, {DateTime? now}) {
  final end = s.trialEndsAt;
  if (!s.managed || s.closing || end == null || (s.status != 'trial')) return const [];
  final pause = s.bookingPauseAt;
  return [
    ('到 ${closeDayText(end, now: now)}', '免費試用，所有功能都能用'),
    ('${closeDayText(end, now: now)}試用結束後', '沒付款就變成只能看：不能新增或修改，資料都留著、照樣可以匯出'),
    if (pause != null) ('${closeDayText(pause, now: now)}起', '客人的線上訂位頁暫停，客人會看到「請直接聯絡店家」'),
    (selfPayOpen ? '付款以後' : '聯絡我們開通以後', '馬上恢復，資料一筆都不會少'),
  ];
}

/// 客人線上訂位頁暫停的那一句（ops 0192，老闆 12/4：試用到期 14 天後暫停）。不會暫停、申請刪除中回 null
String? bookingPauseText(SubscriptionStatus s, {DateTime? now}) {
  final at = s.bookingPauseAt;
  if (!s.managed || s.closing || at == null) return null;
  final t = now ?? DateTime.now();
  if (!t.isBefore(at)) return '客人的線上訂位頁已經暫停（客人會看到「請直接聯絡店家」）。';
  if (!s.readOnly && s.trial) return '試用結束 14 天後（${closeDayText(at, now: t)}）客人的線上訂位頁會暫停，${selfPayOpen ? '付款' : '開通'}後恢復。';
  return '客人的線上訂位頁 ${closeDayText(at, now: t)}起暫停。';
}

/// 刪除日期的寫法（跟 dateText 一樣：今年不寫年份；資料層不 import 畫面那邊的工具）
String closeDayText(DateTime d, {DateTime? now}) {
  final y = (now ?? DateTime.now()).year;
  return d.year == y ? '${d.month} 月 ${d.day} 日' : '${d.year} 年 ${d.month} 月 ${d.day} 日';
}

/// 每月費用的算式（只有老闆看得到價格）：「990 ＋ 690 × 1 ＝ 1,680」
String? subscriptionFormula(SubscriptionStatus s) {
  final f = s.priceFirst, e = s.priceExtra, t = s.monthlyTotal;
  if (f == null || e == null || t == null) return null;
  final extra = s.storeCount - 1;
  String n(int v) => v.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
  return extra <= 0 ? '\$${n(f)}' : '\$${n(f)} ＋ \$${n(e)} × $extra ＝ \$${n(t)}';
}

/// 條款（服務條款、隱私權政策、資料處理約定）的一個版本
class TermsDoc {
  const TermsDoc({required this.doc, required this.version, required this.title, required this.url});
  final String doc, version, title, url;

  factory TermsDoc.fromJson(Map<String, dynamic> j) => TermsDoc(
      doc: j['doc'] as String, version: j['version'] as String, title: j['title'] as String, url: j['url'] as String);

  Map<String, String> toAccept() => {'doc': doc, 'version': version};
}

/// 公版條款頁（App 旁邊的 legal/，跟資料庫裡的網址同一份；資料庫還沒設定版本時用）
const termsLinks = [('服務條款', 'legal/terms.html'), ('隱私權政策', 'legal/privacy.html'), ('資料處理約定', 'legal/dpa.html')];

/// 相對網址換成這一份 App 底下的網址
String termsUrl(String path) => path.startsWith('http') ? path : Uri.base.resolve(path).toString();

/// 公版內建 AI 這個月用了幾次（ops 0194，三份報告 #89：每家店每月共用 600 次，接自己的 AI 不算）
class AiMonthUsage {
  const AiMonthUsage({required this.limit, required this.used, required this.resetsOn});
  final int limit, used;
  final DateTime resetsOn; // 哪一天重算（台北時間每月 1 號）

  int get left => (limit - used).clamp(0, limit);

  /// 資料庫回的；兩家店（沒有每月額度）回 null
  static AiMonthUsage? fromJson(Map<String, dynamic> j) {
    if (j['managed'] != true) return null;
    final limit = (j['limit'] as num?)?.toInt(), used = (j['used'] as num?)?.toInt();
    final resets = DateTime.tryParse('${j['resets_on']}');
    if (limit == null || used == null || resets == null) return null;
    return AiMonthUsage(limit: limit, used: used, resetsOn: resets);
  }
}

/// 公版內建 AI 的每月次數（資料庫還沒更新時用這個數字說明）
const aiMonthLimitDefault = 600;

