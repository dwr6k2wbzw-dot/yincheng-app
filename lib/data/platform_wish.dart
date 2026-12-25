/// 需求單（ops 0149、0267，公版）：店家跟小燈說想要的功能、壞掉的地方，按「送出」存起來；平台在後台
/// （tool/seo/zg-admin.html「需求單」）改狀態、回覆。以前自己寫的「許願單」也在同一張表。
/// 只有公版那一份（SELF_SIGNUP）有入口；隱城、小城外用的是「功能許願」（change_requests）。
library;

/// 一家店每個月最多送幾張（資料庫 support_ticket_create 也擋同一個數字）
const platformWishMonthlyLimit = 20;
const platformWishTitleMax = 60;
const platformWishBodyMax = 1000;

enum PlatformWishStatus { received, planned, declined, done }

PlatformWishStatus platformWishStatusOf(String? s) => switch (s) {
  'planned' => PlatformWishStatus.planned,
  'declined' => PlatformWishStatus.declined,
  'done' => PlatformWishStatus.done,
  _ => PlatformWishStatus.received,
};

String platformWishStatusLabel(PlatformWishStatus s) => switch (s) {
  PlatformWishStatus.received => '平台收到了',
  PlatformWishStatus.planned => '排進待辦',
  PlatformWishStatus.declined => '先不做',
  PlatformWishStatus.done => '做好了',
};

/// 需求單（掌櫃客服第 3 輪，老闆 2026-12-15）：客服幫店家寫好、店家按「送出」的，存在同一張表。
/// kind：feature＝功能、bug＝問題；via：app＝許願單自己寫的、assistant＝客服寫的需求單
const wishKindFeature = 'feature', wishKindBug = 'bug';
const wishViaApp = 'app', wishViaAssistant = 'assistant';

/// 需求單的種類名稱（功能／問題）；不認得的當功能
String wishKindLabel(String kind) => kind == wishKindBug ? '問題' : '功能';

class PlatformWish {
  final String id;
  final String title;
  final String body;
  final String authorName;
  final PlatformWishStatus status;
  final String? reply;
  final DateTime createdAt;
  final DateTime? repliedAt;

  /// feature／bug（資料庫還沒更新時一律 feature）
  final String kind;

  /// 客服寫需求單時在哪個分頁（總覽、營收…）；沒有＝null
  final String? screen;

  /// app／assistant（資料庫還沒更新時一律 app）
  final String via;

  /// 客服寫的需求單
  bool get isTicket => via == wishViaAssistant;
  const PlatformWish({
    required this.id,
    required this.title,
    required this.body,
    required this.authorName,
    required this.status,
    this.reply,
    required this.createdAt,
    this.repliedAt,
    this.kind = wishKindFeature,
    this.screen,
    this.via = wishViaApp,
  });

  factory PlatformWish.fromRow(Map<String, dynamic> r) => PlatformWish(
    id: r['id'] as String,
    title: r['title'] as String,
    body: r['body'] as String,
    authorName: (r['author_name'] as String?) ?? '',
    status: platformWishStatusOf(r['status'] as String?),
    reply: r['reply'] as String?,
    createdAt: DateTime.parse(r['created_at'] as String),
    repliedAt: r['replied_at'] == null
        ? null
        : DateTime.parse(r['replied_at'] as String),
    // 資料庫還沒有這三欄時照舊（許願單、功能）
    kind: r['kind'] == wishKindBug ? wishKindBug : wishKindFeature,
    screen: _nonEmpty(r['screen']),
    via: r['via'] == wishViaAssistant ? wishViaAssistant : wishViaApp,
  );
}

String? _nonEmpty(Object? v) {
  final t = v is String ? v.trim() : '';
  return t.isEmpty ? null : t;
}

/// 清單上的小標籤：客服寫的需求單寫「需求單・功能」「需求單・問題」，自己寫的許願單沒有
String? wishTicketTag(PlatformWish w) => w.isTicket ? '需求單・${wishKindLabel(w.kind)}' : null;

/// 這個月（台北時間，傳進來的 now 已經是台北時間）寫了幾則
int wishesThisMonth(List<PlatformWish> items, DateTime now) => items.where((w) {
  final t = w.createdAt.toUtc().add(const Duration(hours: 8));
  return t.year == now.year && t.month == now.month;
}).length;
