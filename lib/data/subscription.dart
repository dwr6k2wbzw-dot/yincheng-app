/// 公版的試用與帳號狀態、條款（ops 0188，老闆 2026-12-03：每月 990 含稅、分店每家 690、金流綠界；
/// 2026-12-28 加上一次付三個月、一年的價錢）。
/// 兩家店沒有訂閱紀錄（managed=false），畫面上什麼都不顯示。
library;

/// 第一家店一次付幾個月、多少錢（含稅；老闆 2026-12-28）。分店每家每月 [planExtraMonthly]，付幾個月就乘幾，不打折。
/// 改價錢要一起改：登入頁那一句、App 說明、條款、官網、平台後台（test/plan_price_test.dart 會一個一個對）、
/// 小燈說明書（ops knowledge.ts）、資料庫 price_first_store／price_extra_store（一個月的價錢，有回就照資料庫的）
const planFirst = {1: 990, 3: 2640, 12: 9900};
const planExtraMonthly = 690;

/// 登入頁、開店註冊頁寫的試用和價錢（正式版第二輪實測 12/10 #6）。改試用天數，資料庫 trial_days 和條款要一起改
const signupOfferText = '免費試用 60 天，不用綁信用卡\n之後一個月 \$990、三個月 \$2,640、一年 \$9,900\n分店每家每月 \$690';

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
    this.closing = false,
    this.deleteAfter,
    this.bookingPauseAt,
    this.branchClosed = false,
    this.openStores,
    this.paidThrough,
    this.canRestoreDb,
    this.canAddBranch = true,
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
  final int? priceFirst, priceExtra;

  /// 老闆申請刪除店家了（ops 0190）：整個帳號底下的店只能看，deleteAfter 那天以後真的刪掉、不能恢復
  final bool closing;
  final DateTime? deleteAfter;

  /// 客人線上訂位頁哪一刻起暫停（ops 0192：試用到期 14 天後、扣款失敗 21 天後、停權馬上；null＝不會暫停）
  final DateTime? bookingPauseAt;

  /// 這家分店關閉了（ops 0240）：只能看、月費不算；老闆可以在「方案與付款」重新打開
  final bool branchClosed;

  /// 帳號底下還開著幾家（ops 0240；資料庫還沒更新是 null）
  final int? openStores;

  /// 付到哪天（ops 0284：平台後台手動開通，匯款客戶；台北日期，只有年月日）。沒開通過、資料庫還沒更新是 null。
  /// 過了這天，資料庫就當成扣款失敗（status 回 past_due）
  final DateTime? paidThrough;

  /// 資料庫說能不能恢復（ops 0309 CR-AI-38：過了保留期限、有分店不是老闆都不行）；資料庫還沒更新是 null
  final bool? canRestoreDb;

  /// 方案頁要不要給「恢復，繼續使用」：資料庫沒有拒絕，而且現在仍在保留期限內
  bool canRestore([DateTime? now]) =>
      closing && canRestoreDb != false && (deleteAfter == null || (now ?? DateTime.now()).isBefore(deleteAfter!));

  /// 能不能新增分店（ops 0372）：月費算在開這個帳號的老闆的方案裡，只有他能加；資料庫還沒更新＝老闆都能
  final bool canAddBranch;

  static const none = SubscriptionStatus(managed: false);

  bool get readOnly => managed && (access != 'full' || branchClosed);
  bool get trial => status == 'trial';

  /// 「2027-01-17」→ 那一天（不換時區：資料庫給的就是台北的日期）
  static DateTime? _day(Object? v) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(v?.toString() ?? '');
    return m == null ? null : DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  }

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
      closing: j['closing'] == true,
      deleteAfter: d(j['delete_after']),
      bookingPauseAt: d(j['booking_pause_at']),
      branchClosed: j['branch_closed'] == true,
      openStores: i(j['open_stores']),
      paidThrough: _day(j['paid_through']),
      canRestoreDb: j['can_restore'] is bool ? j['can_restore'] as bool : null,
      canAddBranch: j['add_branch'] != false,
    );
  }
}

/// 標題列下面那一條：要不要顯示、寫什麼、是不是警告色。不用顯示回 null
/// [pos]＝點單的店（早餐店、飲料店）：沒有訂位頁，不寫訂位頁哪天暫停
({String text, bool warn})? subscriptionBanner(SubscriptionStatus s, {required bool owner, DateTime? now, bool pos = false}) {
  if (!s.managed) return null;
  // 申請刪除（ops 0190）：大家都看得到哪天刪；老闆可以在「方案與付款」恢復
  if (s.closing) {
    final when = s.deleteAfter == null ? '' : '，${closeDayText(s.deleteAfter!)}會刪除所有資料';
    return (
      text: owner && s.canRestore(now) ? '這家店已經申請刪除$when。要繼續用，到「方案與付款」恢復。' : '這家店已經申請刪除$when，現在只能看。',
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
  // 每一頁都看得到這一條，寫短：原本手機上四行，占掉一大塊（操作驗收 2026-12-22）。
  // 怎麼恢復在右邊那顆「聯絡開通」，完整說明在方案頁
  final b = pos ? '' : _bookingPauseShort(s, now);
  if (s.access == 'suspended') {
    return (text: owner ? '帳號已停用，現在只能看。$b' : '這家店的帳號已停用，現在只能看。$b', warn: true);
  }
  if (s.readOnly) {
    final why = switch (s.status) {
      'trial' => '試用已經結束',
      'past_due' when s.paidThrough != null => '付款期限已過', // ops 0284：手動開通的店過了付到的那天
      'past_due' => '扣款沒有成功',
      'cancelled' => '方案已取消',
      _ => '還沒付款',
    };
    return (
      text: owner ? '$why，現在只能看。$b' : '$why，現在只能看。$b請找老闆處理。',
      warn: true
    );
  }
  if (s.status == 'past_due' && s.paidThrough != null) {
    final d = ymdSlash(s.paidThrough!);
    return (
      text: owner ? '付款期限已過（原本付到 $d），請聯絡我們開通，以免變成只能看。' : '這家店的付款期限已過，請提醒老闆。',
      warn: true
    );
  }
  // 手動開通的店：到期前 7 天提醒老闆（ops 0284）
  if (s.status == 'active' && owner) {
    final left = paidDaysLeft(s, now: now);
    if (left != null && left <= 7) {
      return (text: left <= 0 ? '今天是付款期限最後一天，請記得付款開通。' : '付款期限還剩 $left 天（${paidThroughText(s.paidThrough!)}），請記得付款開通。', warn: false);
    }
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

/// 「聯絡開通」／說明頁「寫信給我們」：主旨先帶好店名；[body] 先寫好的內容
String supportMailto(String storeName, {String topic = '聯絡開通', String? body}) =>
    'mailto:$supportEmail?subject=${Uri.encodeComponent('掌燈 $topic：$storeName')}'
    '${body == null ? '' : '&body=${Uri.encodeComponent(body)}'}';

/// 到期、停用之後怎麼恢復的那一句
String get resumeText => selfPayOpen ? '付款後馬上恢復' : '聯絡我們開通後馬上恢復';

/// 只能看的時候，要繼續用的那顆按鈕
String get resumeAction => selfPayOpen ? '付款繼續使用' : '聯絡開通';

/// 線上綁卡開放前，付款怎麼付（方案頁「付款方式」；操作驗收 2026-12-22：原本寫「信用卡每月自動扣款」，頁面上卻沒有綁卡的地方）
String payByContactText(SubscriptionStatus s) => switch (s.status) {
      // 申請刪除中：這一頁沒有「聯絡開通」那顆，先恢復才能續用（ZD25-07）
      _ when s.closing => s.canRestore() ? '這家店已經申請刪除，現在不用付款。想繼續用，先按下面的「恢復，繼續使用」。' : '這家店已經申請刪除，現在不用付款。',
      'trial' when !s.readOnly =>
        '試用期間不用付款。想繼續用，按「聯絡開通」寫信給我們，信裡選一個月、三個月或一年，我們會回信告訴你怎麼付；確認收到就開通，並開電子發票。',
      'active' => '要續付，按「聯絡開通」寫信給我們，信裡選一個月、三個月或一年，我們會回信告訴你怎麼付；確認收到就幫你延長，並開電子發票。',
      _ => '按「聯絡開通」寫信給我們，信裡選一個月、三個月或一年，我們會回信告訴你怎麼付款；確認收到就開通、馬上恢復，資料一筆都不會少。付款後開電子發票。',
    };

/// 線上綁卡開放前，方案頁「什麼時候付」
String payWhenText(SubscriptionStatus s, {DateTime? now}) => switch (s.status) {
      _ when s.closing => '申請刪除中，不用付',
      'trial' when s.readOnly => '試用已經結束，要繼續用現在付',
      'trial' when s.trialEndsAt != null => '試用到 ${closeDayText(s.trialEndsAt!, now: now)}，這之前不用付',
      'active' when s.paidThrough != null => '${paidThroughText(s.paidThrough!)}，到期前再續付',
      'active' => '使用中',
      _ => '要繼續用現在付',
    };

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
/// 不是試用中、或還不知道試用哪天結束回空的。[pos] 帳號底下有用點單的店，[booking] 有在收線上訂位的店（沒給＝不是點單的就是）
List<(String, String)> trialTimeline(SubscriptionStatus s, {DateTime? now, bool pos = false, bool? booking}) {
  final end = s.trialEndsAt;
  if (!s.managed || s.closing || end == null || (s.status != 'trial')) return const [];
  final pause = s.bookingPauseAt;
  return [
    ('到 ${closeDayText(end, now: now)}', '免費試用，所有功能都能用'),
    ('${closeDayText(end, now: now)}試用結束後',
        '沒付款就變成只能看：不能新增或修改${pos ? '，點單、掃碼點餐也先停' : ''}，資料都留著、照樣可以匯出'),
    if (pause != null && (booking ?? !pos)) ('${closeDayText(pause, now: now)}起', '客人的線上訂位頁暫停，客人會看到「請直接聯絡店家」'),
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

/// 標題列那一條用的短句；不會暫停回空字串
String _bookingPauseShort(SubscriptionStatus s, DateTime? now) {
  final at = s.bookingPauseAt;
  if (!s.managed || s.closing || at == null) return '';
  final t = now ?? DateTime.now();
  return t.isBefore(at) ? '線上訂位頁 ${closeDayText(at, now: t)}起暫停。' : '線上訂位頁已經暫停。';
}

/// 2027/01/17（年月日都寫，不管是不是今年）
String ymdSlash(DateTime d) =>
    '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';

/// 付到那天還剩幾天（今天就是付到那天＝0）；沒有付到哪天回 null
int? paidDaysLeft(SubscriptionStatus s, {DateTime? now}) {
  final d = s.paidThrough;
  if (d == null) return null;
  final t = now ?? DateTime.now();
  return DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(t.year, t.month, t.day)).inDays;
}

/// 方案頁的「已付到 2027/01/17」（ops 0284）
String paidThroughText(DateTime d) => '已付到 ${ymdSlash(d)}';

/// 方案頁狀態卡（ops 0284）：手動開通的店（有付到哪天）怎麼寫。沒有付到哪天、不是使用中或扣款失敗回 null（照原本的寫法）
({String title, String body})? paidStatusText(SubscriptionStatus s) {
  final d = s.paidThrough;
  if (!s.managed || s.closing || d == null || s.access == 'suspended') return null;
  final day = ymdSlash(d);
  if (s.status == 'active') {
    return (title: '使用中', body: '${paidThroughText(d)}，這天晚上 12 點以前都能正常用。快到期時再付款開通；沒續的話，過了這天會變成扣款失敗。');
  }
  if (s.status == 'past_due') {
    return s.readOnly
        ? (title: '付款期限已過', body: '原本付到 $day，已經過期超過 7 天，現在只能看、不能新增或修改。$resumeText。')
        : (title: '付款期限已過', body: '原本付到 $day，已經過期。過期 7 天內照常能用，之後會變成只能看；$resumeText。');
  }
  return null;
}

/// 刪除日期的寫法（跟 dateText 一樣：今年不寫年份；資料層不 import 畫面那邊的工具）
String closeDayText(DateTime d, {DateTime? now}) {
  final y = (now ?? DateTime.now()).year;
  return d.year == y ? '${d.month} 月 ${d.day} 日' : '${d.year} 年 ${d.month} 月 ${d.day} 日';
}

/// 一次付 [months] 個月：這個帳號的每一家店一共多少、比一個月一個月付省多少
typedef PlanChoice = ({int months, String label, int total, int save});

/// 可以選的三種付法，照這個帳號有幾家店算（關閉的分店不算，資料庫的 store_count 就沒算進去）
List<PlanChoice> planChoices(SubscriptionStatus s) {
  final month = s.priceFirst ?? planFirst[1]!, extra = s.priceExtra ?? planExtraMonthly;
  final branches = s.storeCount > 1 ? s.storeCount - 1 : 0;
  return [
    for (final MapEntry(key: n, value: price) in {...planFirst, 1: month}.entries)
      (
        months: n,
        label: switch (n) { 1 => '一個月', 3 => '三個月', _ => '一年' },
        total: price + extra * n * branches,
        save: month * n - price
      ),
  ];
}

/// 「聯絡開通」那封信先寫好的內容：三種付法、這個帳號要付多少，留下要的那一種就好。
/// 最後一句是付款前講清楚「提前不用不退」（條款第 6 條，老闆 2026-12-29），店家寄出來就是他看過了
String planMailBody(SubscriptionStatus s) => [
      '我要付（留下要的那一種，其他刪掉）：',
      for (final c in planChoices(s)) '${c.label} \$${_thousands(c.total)}',
      if (s.storeCount > 1) '（${s.storeCount} 家店一起）',
      '',
      '我看過 $legalVersion 版的服務條款：自己提前不用，已付的費用不退（例外寫在第 6 條）；三個月、一年是預付的優惠價。',
    ].join('\r\n');

String _thousands(int v) => v.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

/// 條款（服務條款、隱私權政策、資料處理約定）的一個版本
class TermsDoc {
  const TermsDoc({required this.doc, required this.version, required this.title, required this.url, this.first = false});
  final String doc, version, title, url;

  /// 這份他從來沒同意過（ops 0364）：不是「條款有更新」，是第一次看
  final bool first;

  factory TermsDoc.fromJson(Map<String, dynamic> j) => TermsDoc(
      doc: j['doc'] as String,
      version: j['version'] as String,
      title: j['title'] as String,
      url: j['url'] as String,
      first: j['first'] == true);

  Map<String, String> toAccept() => {'doc': doc, 'version': version};

  /// 「terms@2026-12-10」：註冊時記在帳號上，第一次登入照這個記同意
  String get tag => '$doc@$version';
}

/// App 旁邊 legal/ 那三份（服務條款、隱私權政策、資料處理約定）是哪一版。改條款要換版本：tool/legal 三份、
/// 這裡、下面的 [legalNews] 一起改，舊的全文留成 *_<日期>.html，上線後跑 saas-admin.yml 的 legal（test/legal_docs_test.dart 會對）
const legalVersion = '2026-12-30';

/// 這一版改了什麼：條款改版那一頁列給已經在用的人看。員工只要看隱私權政策
const legalNews = (
  owner: [
    '退費寫清楚：三個月、一年是預付的優惠價，自己提前不用不退；可以暫停一次，店頂讓時剩下的天數跟著店走。我們停止服務，剩下的會退。',
    '資料寫清楚：店裡的數字不會給別家店看，我們自己開的店也不會拿去用；客人和員工的個人資料，不會拿去做別的用途。',
    '責任寫清楚：我們要賠償時有金額上限；沒有授權就看別家店的資料、轉賣掌燈，要付違約金。',
    '以後有重要的修改，都會請你重新同意；不同意也可以照原本的條款，用到付費或試用到期那天。',
    '補上點單、中途加開分店怎麼算，和內建 AI 每月 600 次。',
  ],
  staff: ['你的資料存在哪些地方、保存多久。', '你要查、要改、要刪自己的資料，多久內會回覆你。'],
);

/// 這幾份要列哪些改了什麼；不是這一版的（App 還沒更新、資料庫已經換了）不列，免得講錯
List<String> legalNewsFor(List<TermsDoc> docs) => docs.any((d) => d.version != legalVersion)
    ? const []
    : docs.any((d) => d.doc == 'terms')
        ? legalNews.owner
        : legalNews.staff;

/// 條款改版可不可以「先照原本的用」（條款第 14 條）：從來沒同意過的那一份不行
bool termsCanWait(List<TermsDoc> docs) => docs.isNotEmpty && !docs.any((d) => d.first);

/// 「先照原本的用」記在這台裝置：哪幾份、哪一版、什麼時候按的。同一版 7 天內不再問，換了版本、過了 7 天再問一次
String termsWaitNote(List<TermsDoc> docs, DateTime now) => '${docs.map((d) => d.tag).join(',')}|${now.millisecondsSinceEpoch}';
bool termsWaiting(String? note, List<TermsDoc> docs, DateTime now) {
  final i = note?.lastIndexOf('|') ?? -1;
  final ms = i < 0 ? null : int.tryParse(note!.substring(i + 1));
  if (ms == null || !termsCanWait(docs) || note!.substring(0, i) != docs.map((d) => d.tag).join(',')) return false;
  final passed = now.difference(DateTime.fromMillisecondsSinceEpoch(ms));
  return !passed.isNegative && passed < const Duration(days: 7);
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

