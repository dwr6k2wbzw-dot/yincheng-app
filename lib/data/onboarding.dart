/// 開店精靈（公版，ops 0155）：新店一步一步把線上訂位設好。
/// 這裡只有不用連資料庫的部分（檢查、預設值、進度），畫面在 lib/screens/onboarding_screen.dart。
library;

import 'dart:math';

import 'reservation_models.dart' show sortSlots;

/// 開店設定做到哪（`onboarding_status`）
class OnboardingStatus {
  final bool booking; // 訂位設定建好了
  final String? slug; // 訂位網址代號
  final bool page; // 訂位頁的樣子（有 logo、封面照或介紹）
  final bool members; // 有其他成員或等待加入的邀請
  final bool staffing; // 設過排班人力
  const OnboardingStatus({
    this.booking = false,
    this.slug,
    this.page = false,
    this.members = false,
    this.staffing = false,
  });

  factory OnboardingStatus.fromJson(Map<String, dynamic> j) => OnboardingStatus(
    booking: j['booking'] == true,
    slug: j['slug'] as String?,
    page: j['page'] == true,
    members: j['members'] == true,
    staffing: j['staffing'] == true,
  );

  /// 建店時可能已有圖片或介紹，設好訂位網址與時段後，訂位頁才可使用。
  bool get pageReady => booking && page;

  /// 精靈要做的三件事（排班人力在班表頁設，只當參考、不算在「還沒完成」）
  int get done => taskDone.where((x) => x).length;
  static const total = 3;
  bool get complete => done == total;

  /// 三件事各自做完了沒（順序同 [onboardingTasks]）
  List<bool> get taskDone => [booking, pageReady, members];

  /// 老闆說「沒有 logo，先用店名就好」：訂位頁這一項算做完（修改清單 #28，記在這支手機）
  OnboardingStatus withPageDone() =>
      OnboardingStatus(booking: booking, slug: slug, page: true, members: members, staffing: staffing);
}

/// 「沒有 logo，先用店名」記在手機的 key
String onboardingPageOkKey(String storeId) => 'onboard_page_ok_$storeId';

/// 開店設定的三件事：精靈上面的「1／3」、完成頁的清單、總覽卡片的「x／3」都講這三件
/// （試用報告 2026-12-02：原本精靈 5 步、清單 4 項、總覽 x／3，三套數字對不起來）
const onboardingTasks = ['線上訂位', '訂位頁的樣子', '邀請同事'];

/// 精靈的第幾頁（0 起算：基本資料、訂位網址、訂位頁、邀請同事、完成）是第幾件事；完成頁＝3（不屬於任何一件）。
/// 第 1、2 頁都是「線上訂位」
int onboardingTaskOfStep(int step) => const [0, 0, 1, 2, 3][step.clamp(0, 4)];

/// 新店常見的訂位時段（晚上 18:00～21:00 每 30 分鐘），老闆可以增刪
const defaultOnboardingSlots = [
  '18:00',
  '18:30',
  '19:00',
  '19:30',
  '20:00',
  '20:30',
  '21:00',
];

/// 開店設定先帶入的訂位時段，照建店時選的店型（試用報告 2026-12-02：咖啡廳拿到晚上的時段）。
/// 只是起點，老闆可以增刪；不知道店型時用午餐＋晚餐各幾個整點。
List<String> onboardingSlotsFor(String? kind) => switch (kind) {
      'bar' => const ['19:00', '19:30', '20:00', '20:30', '21:00', '21:30', '22:00'],
      'cafe' => const ['10:00', '11:00', '12:00', '13:00', '14:00', '15:00', '16:00'],
      'restaurant' => const ['11:30', '12:00', '12:30', '13:00', '17:30', '18:00', '18:30', '19:00', '19:30', '20:00'],
      _ => const ['12:00', '13:00', '18:00', '19:00', '20:00'],
    };

/// 建店時選的店型存在這支手機（開店設定照它帶入時段；換手機就用預設）
String storeKindPrefKey(String storeId) => 'store_kind_$storeId';

/// 系統保留、不能當訂位網址代號的字（跟資料庫 app.booking_slug_reserved 同一份）
const reservedBookingSlugs = {
  'admin',
  'api',
  'app',
  'apps',
  'assets',
  'auth',
  'book',
  'booking',
  'bookings',
  'cancel',
  'demo',
  'dev',
  'help',
  'login',
  'logout',
  'mail',
  'new',
  'official',
  'preview',
  'previews',
  'reserve',
  'reservation',
  'reservations',
  'root',
  'signup',
  'static',
  'staging',
  'support',
  'system',
  'test',
  'www',
  'claude',
  'anthropic',
  'yincheng',
  'xcw',
};

/// 訂位網址代號的問題（沒問題回 null）。資料庫會再檢查一次，這裡只是讓老闆打字時就知道。
String? slugError(String raw) {
  final s = raw.trim().toLowerCase();
  if (s.isEmpty) return '請填訂位網址代號';
  if (s.length < 2 || s.length > 30) return '代號要 2～30 個字';
  if (!RegExp(r'^[a-z0-9-]+$').hasMatch(s)) return '只能用小寫英文、數字和減號（-）';
  if (s.startsWith('-') || s.endsWith('-')) return '開頭、結尾不能是減號';
  if (s.contains('--')) return '不能連續兩個減號';
  if (reservedBookingSlugs.contains(s)) return '這個代號是系統保留的，請換一個';
  return null;
}

/// 從店名猜一個代號：只留英文數字（中文店名猜不出來就回空白，請老闆自己取）
String suggestSlug(String storeName) {
  final s = storeName
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'-+'), '-')
      .replaceAll(RegExp(r'^-|-$'), '');
  if (s.length < 2) return '';
  final cut = s.length > 30
      ? s.substring(0, 30).replaceAll(RegExp(r'-$'), '')
      : s;
  return slugError(cut) == null ? cut : '';
}

/// 開店精靈先自動填一個能用的代號（收費前第 1 批，上手 3）：店名推得出英文就用，推不出（中文店名）用 shop- 加 6 碼。
/// 老闆不用自己想英文；要換可以在「進階」改，建好之後還能在「店家資料」改一次。
String autoSlug(String storeName, {Random? random}) {
  final s = suggestSlug(storeName);
  if (s.isNotEmpty) return s;
  final r = random ?? Random.secure();
  const chars = 'abcdefghjkmnpqrstuvwxyz23456789'; // 不用 0 o 1 l i，唸給客人聽不會搞混
  return 'shop-${List.generate(6, (_) => chars[r.nextInt(chars.length)]).join()}';
}

/// 訂位網址改一次（ops 0286）：現在的代號、還能不能改、改過的舊代號
class BookingSlugInfo {
  final String? slug;
  final bool canChange;
  final String? oldSlug;
  const BookingSlugInfo({this.slug, this.canChange = false, this.oldSlug});
  factory BookingSlugInfo.fromJson(Map<String, dynamic> j) => BookingSlugInfo(
      slug: j['slug'] as String?, canChange: j['can_change'] == true, oldSlug: j['old_slug'] as String?);
}

/// 改訂位網址的錯誤：照資料庫的代號換成好懂的話
String bookingSlugChangeError(String raw) {
  if (raw.contains('SLUG_ONCE')) return '訂位網址只能改一次，這家店已經改過了';
  if (raw.contains('SLUG_SAME')) return '跟現在的網址一樣';
  if (raw.contains('ONBOARD_SLUG_TAKEN')) return '這個網址有人用了，請換一個';
  if (raw.contains('ONBOARD_SLUG_RESERVED')) return '這個代號是系統保留的，請換一個';
  if (raw.contains('ONBOARD_SLUG_FORMAT')) return '只能用小寫英文、數字和減號（-），2～30 個字';
  if (raw.contains('SLUG_OWNER')) return '只有老闆能改訂位網址';
  if (raw.contains('SLUG_NO_BOOKING')) return '這家店還沒設定線上訂位';
  if (raw.contains('READONLY')) return '現在只能看，不能修改';
  return '改不了，請稍後再試';
}

/// 時段整理：去空白、補兩位數、排序、去重（「9:5」→ 09:05）；看不懂的丟掉
List<String> normalizeSlots(Iterable<String> raw) {
  final out = <String>{};
  for (final r in raw) {
    final m = RegExp(r'^(\d{1,2}):(\d{1,2})$').firstMatch(r.trim());
    if (m == null) continue;
    final h = int.parse(m[1]!), mi = int.parse(m[2]!);
    if (h > 23 || mi > 59) continue;
    out.add('${h.toString().padLeft(2, '0')}:${mi.toString().padLeft(2, '0')}');
  }
  return sortSlots(out); // 半夜的時段排在晚上後面（第 5 批 B-01）
}

/// 當天訂位收到幾點，先放「最後一個時段前 1 小時」（2026-12-23 測試報告 A-08：原本一律下午 5 點，晚上才開的店收不到當晚的訂位）。
/// 換日時間（[bizCutoff] 分鐘）前的時段是隔天凌晨，算最後面；沒有時段回 null。跟資料庫 onboarding_booking_setup 同一套
String? suggestedSameDayCutoff(List<String> slots, {int bizCutoff = 360}) {
  int key(String t) {
    final p = t.split(':');
    final m = int.parse(p[0]) * 60 + int.parse(p[1]);
    return m < bizCutoff ? m + 1440 : m;
  }

  if (slots.isEmpty) return null;
  final m = (slots.map(key).reduce(max) - 60) % 1440;
  return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
}

/// 每天名額欄位：空白＝不限；回 (數字, 問題)
/// 開店設定「每個時段最多幾組」先放的建議值（一般小店一個時段 4 桌左右；店家看到可以改，空白＝不限）
const suggestedSlotGroups = 4;

(int?, String?) parseDayLimit(String raw, int max, String label) {
  final t = raw.trim();
  if (t.isEmpty) return (null, null);
  final n = int.tryParse(t);
  if (n == null || n < 1 || n > max) return (null, '$label請填 1～$max，空白＝不限');
  return (n, null);
}

/// 開店精靈的錯誤代號 → 是哪一欄的問題（slug／name／phone／address／slots／weekdays／limits／other）
String onboardingErrorField(String raw) {
  if (raw.contains('ONBOARD_SLUG')) return 'slug';
  if (raw.contains('ONBOARD_NAME')) return 'name';
  if (raw.contains('ONBOARD_PHONE')) return 'phone';
  if (raw.contains('ONBOARD_ADDRESS')) return 'address';
  if (raw.contains('ONBOARD_SLOTS')) return 'slots';
  if (raw.contains('ONBOARD_WEEKDAYS')) return 'weekdays';
  if (raw.contains('ONBOARD_LIMITS')) return 'limits';
  return 'other';
}
