import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../config.dart';
import 'models.dart';

/// 掌櫃商圈（老闆 2026-12-18 選「分階段做」）。第 1 階段（ops 0306）：入口、加入、店家名片、授權店長；
/// 第 2 階段（ops 0310）：需求布告欄（貼文、留言、已解決）、店對店私訊（邀請制）、封鎖、檢舉、未讀。誰看得到入口完全由資料庫決定（平台總開關＋試辦名單＋老闆或授權的店長），
/// App 不自己判斷身分；平台沒開的時候 community_status 只回 available=false，選單不出現。
/// 只在公版那一份呼叫；兩家店的資料庫也有這些函式，但它們不是公版的店，永遠回 false。

/// 店的類型（跟資料庫 community_cards.kind 同一組）
const communityKinds = <String, String>{
  'bar': '酒吧',
  'cafe': '咖啡',
  'restaurant': '餐廳',
  'bakery': '烘焙',
  'other': '其他',
};

/// 對外的店家名片
class CommunityCard {
  const CommunityCard({required this.name, required this.area, required this.kind, this.intro, this.active = true, this.cid});
  final String name;
  final String area;
  final String kind;
  final String? intro;
  final bool active;

  /// 對外代號（第 2 階段）：別家店看到的、拿來私訊和檢舉的就是這個，不是店真正的代號
  final String? cid;

  String get kindLabel => communityKinds[kind] ?? '其他';

  /// 區域只顯示最後的「區」（台北市大同區 → 大同區），跟動態卡片上一樣
  String get shortArea {
    final m = RegExp(r'[^市縣]+[區鄉鎮市]$').firstMatch(area);
    return m?.group(0) ?? area;
  }

  static CommunityCard? fromJson(Object? j) => j is Map
      ? CommunityCard(
          name: '${j['name'] ?? ''}',
          area: '${j['area'] ?? ''}',
          kind: '${j['kind'] ?? 'other'}',
          intro: (j['intro'] as String?)?.trim().isEmpty ?? true ? null : j['intro'] as String,
          active: j['status'] != 'left',
          cid: j['cid'] as String?,
        )
      : null;
}

/// 老闆看的店長名單（誰被授權用商圈）
class CommunityManager {
  const CommunityManager({required this.userId, required this.name, required this.on});
  final String userId;
  final String name;
  final bool on;
  CommunityManager copyWith({bool? on}) => CommunityManager(userId: userId, name: name, on: on ?? this.on);
}

/// 這家店、這個人看到的商圈狀態
class CommunityStatus {
  const CommunityStatus({
    required this.available,
    this.role,
    this.joined = false,
    this.card,
    this.storeName = '',
    this.rulesVersion = '',
    this.managers = const [],
    this.unread = CommunityUnread.none,
    this.rulesOk = true,
    this.suspendedUntil,
    this.pushAvailable = false,
    this.pushOn = false,
  });
  static const hidden = CommunityStatus(available: false);

  /// 看得到入口
  final bool available;

  /// owner／delegate
  final String? role;
  final bool joined;
  final CommunityCard? card;
  final String storeName;
  final String rulesVersion;

  /// 只有老闆拿得到
  final List<CommunityManager> managers;

  /// 未讀：新邀請、對話裡的新訊息、本店貼文的新留言（⋯ 選單和分頁上的紅點）
  final CommunityUnread unread;

  /// 第 4 階段（ops 0320）：老闆同意過目前這一版規範沒有；沒同意前可以看、不能發
  final bool rulesOk;

  /// 平台暫停本店在商圈發言到什麼時候（沒暫停是 null）
  final DateTime? suspendedUntil;

  /// 這家店能收手機通知（平台設好推播、店在付費／試用中）；pushOn＝這個帳號打開了商圈通知
  final bool pushAvailable;
  final bool pushOn;

  bool get isOwner => role == 'owner';

  /// 現在能不能發文、留言、邀請、傳訊息
  bool get canWrite => rulesOk && suspendedUntil == null;

  factory CommunityStatus.fromJson(Object? j) {
    if (j is! Map || j['available'] != true) return hidden;
    return CommunityStatus(
      available: true,
      role: j['role'] as String?,
      joined: j['joined'] == true,
      card: CommunityCard.fromJson(j['card']),
      storeName: '${j['store_name'] ?? ''}',
      rulesVersion: '${j['rules_version'] ?? ''}',
      managers: [
        for (final x in (j['managers'] as List? ?? const []))
          if (x is Map) CommunityManager(userId: '${x['user_id']}', name: '${x['name'] ?? ''}', on: x['on'] == true),
      ],
      unread: CommunityUnread.fromJson(j['unread']),
      rulesOk: j['rules_ok'] != false,
      suspendedUntil: j['suspended_until'] is String ? DateTime.tryParse(j['suspended_until'] as String)?.toLocal() : null,
      pushAvailable: j['push'] is Map && (j['push'] as Map)['available'] == true,
      pushOn: j['push'] is Map && (j['push'] as Map)['on'] == true,
    );
  }
}

/// 未讀
class CommunityUnread {
  const CommunityUnread({this.invites = 0, this.messages = 0, this.comments = 0});
  static const none = CommunityUnread();
  final int invites;
  final int messages;
  final int comments;

  /// 訊息分頁的紅點：新邀請＋未讀訊息
  int get inbox => invites + messages;
  int get total => invites + messages + comments;

  static CommunityUnread fromJson(Object? j) =>
      j is Map ? CommunityUnread(invites: _int(j['invites']), messages: _int(j['messages']), comments: _int(j['comments'])) : none;
}

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
DateTime _time(Object? v) => DateTime.tryParse('${v ?? ''}')?.toLocal() ?? DateTime.now();

/// 貼文分類（跟資料庫 community_posts.category 同一組；畫面上的順序就是這個順序）
const communityCategories = <String, String>{
  'help': '徵求',
  'collab': '合作',
  'news': '分享',
  'used': '二手器材',
};

/// 檢舉原因
const communityReportReasons = <String, String>{
  'spam': '廣告或洗版',
  'fraud': '詐騙或可疑',
  'harass': '騷擾或攻擊',
  'privacy': '洩漏別人的個資',
  'other': '其他',
};

/// 別家店（名片）：用對外代號 cid，不是店真正的代號。離開或被刪掉的店名字是「已離開的店家」
class CommunityStoreRef {
  const CommunityStoreRef({this.cid, required this.name, this.area = '', this.kind = 'other', this.intro, this.left = false});
  static const gone = CommunityStoreRef(name: '已離開的店家', left: true);
  final String? cid;
  final String name;
  final String area;
  final String kind;
  final String? intro;
  final bool left;

  String get kindLabel => communityKinds[kind] ?? '其他';
  String get shortArea => CommunityCard(name: name, area: area, kind: kind).shortArea;
  String get initial => left || name.isEmpty ? '·' : String.fromCharCode(name.runes.first);

  static CommunityStoreRef fromJson(Object? j) => j is Map
      ? CommunityStoreRef(
          cid: j['cid'] as String?,
          name: '${j['name'] ?? '已離開的店家'}',
          area: '${j['area'] ?? ''}',
          kind: '${j['kind'] ?? 'other'}',
          intro: j['intro'] as String?,
          left: j['left'] == true,
        )
      : gone;
}

class CommunityComment {
  const CommunityComment({required this.id, required this.body, required this.createdAt, required this.mine, required this.store});
  final String id;
  final String body;
  final DateTime createdAt;
  final bool mine;
  final CommunityStoreRef store;

  static CommunityComment fromJson(Map j) => CommunityComment(
        id: '${j['id']}',
        body: '${j['body'] ?? ''}',
        createdAt: _time(j['created_at']),
        mine: j['mine'] == true,
        store: CommunityStoreRef.fromJson(j['store']),
      );
}

class CommunityPost {
  const CommunityPost({
    required this.id,
    required this.category,
    required this.title,
    required this.body,
    required this.status,
    required this.createdAt,
    required this.mine,
    required this.store,
    this.hidden = false,
    this.comments = 0,
    this.newComments = 0,
    this.commentList = const [],
  });
  final String id;
  final String category;
  final String title;
  final String body;

  /// open（徵求中）／solved（已解決）；分享沒有狀態
  final String status;
  final DateTime createdAt;
  final bool mine;
  final CommunityStoreRef store;

  /// 被 3 家店檢舉、先隱藏了（只有發文的店自己看得到）
  final bool hidden;
  final int comments;
  final int newComments;
  final List<CommunityComment> commentList;

  String get categoryLabel => communityCategories[category] ?? '分享';
  bool get solved => status == 'solved';

  /// 分享（店家近況）不用標已解決
  bool get hasStatus => category != 'news';

  CommunityPost copyWith({String? status, int? comments, List<CommunityComment>? commentList}) => CommunityPost(
        id: id,
        category: category,
        title: title,
        body: body,
        status: status ?? this.status,
        createdAt: createdAt,
        mine: mine,
        store: store,
        hidden: hidden,
        comments: comments ?? this.comments,
        newComments: newComments,
        commentList: commentList ?? this.commentList,
      );

  static CommunityPost fromJson(Map j) => CommunityPost(
        id: '${j['id']}',
        category: '${j['category'] ?? 'news'}',
        title: '${j['title'] ?? ''}',
        body: '${j['body'] ?? ''}',
        status: '${j['status'] ?? 'open'}',
        createdAt: _time(j['created_at']),
        mine: j['mine'] == true,
        store: CommunityStoreRef.fromJson(j['store']),
        hidden: j['hidden'] == true,
        comments: _int(j['comments']),
        newComments: _int(j['new_comments']),
        commentList: [
          for (final c in (j['comment_list'] as List? ?? const []))
            if (c is Map) CommunityComment.fromJson(c)
        ],
      );
}

/// 一頁動態
class CommunityFeedPage {
  const CommunityFeedPage(this.posts, this.more);
  final List<CommunityPost> posts;
  final bool more;
}

/// 別家店的名片頁
class CommunityStoreCard {
  const CommunityStoreCard({required this.store, required this.blocked, this.threadId, this.threadState, this.posts = const []});
  final CommunityStoreRef store;
  final bool blocked;
  final String? threadId;
  final String? threadState;
  final List<CommunityPost> posts;

  static CommunityStoreCard fromJson(Map j) => CommunityStoreCard(
        store: CommunityStoreRef.fromJson(j['store']),
        blocked: j['blocked'] == true,
        threadId: (j['thread'] as Map?)?['id'] as String?,
        threadState: (j['thread'] as Map?)?['state'] as String?,
        posts: [
          for (final p in (j['posts'] as List? ?? const []))
            if (p is Map) CommunityPost.fromJson(p)
        ],
      );
}

/// 對話（從本店看）。state：invited_in 等我回、invited_out 等對方回、accepted、declined、expired、closed（對方離開或封鎖）
class CommunityThread {
  const CommunityThread({
    required this.id,
    required this.state,
    required this.partner,
    required this.lastMessageAt,
    this.unread = 0,
    this.lastBody,
    this.lastMine = false,
    this.postId,
    this.postTitle,
  });
  final String id;
  final String state;
  final CommunityStoreRef partner;
  final DateTime lastMessageAt;
  final int unread;
  final String? lastBody;
  final bool lastMine;
  final String? postId;
  final String? postTitle;

  bool get canSend => state == 'accepted';
  bool get isInvite => state == 'invited_in';

  /// 列表上灰色那一行（不是最後一則訊息的時候）
  String? get stateNote => switch (state) {
        'invited_out' => '等對方接受邀請',
        'declined' => '邀請沒有成立',
        'expired' => '邀請已過期',
        'closed' => partner.left ? '這家店已離開商圈' : '已經不能傳訊息',
        _ => null,
      };

  static CommunityThread fromJson(Map j) {
    final last = j['last'] as Map?;
    final post = j['post'] as Map?;
    return CommunityThread(
      id: '${j['id']}',
      state: '${j['state'] ?? 'closed'}',
      partner: CommunityStoreRef.fromJson(j['partner']),
      lastMessageAt: _time(j['last_message_at']),
      unread: _int(j['unread']),
      lastBody: last?['body'] as String?,
      lastMine: last?['mine'] == true,
      postId: post?['id'] as String?,
      postTitle: post?['title'] as String?,
    );
  }
}

class CommunityMessage {
  const CommunityMessage({required this.id, required this.body, required this.createdAt, required this.mine});
  final int id;
  final String body;
  final DateTime createdAt;
  final bool mine;
  static CommunityMessage fromJson(Map j) =>
      CommunityMessage(id: _int(j['id']), body: '${j['body'] ?? ''}', createdAt: _time(j['created_at']), mine: j['mine'] == true);
}

/// 打開的對話：對話本身＋訊息（舊的在上面）
class CommunityConversation {
  const CommunityConversation(this.thread, this.messages, this.more);
  final CommunityThread thread;
  final List<CommunityMessage> messages;
  final bool more;
}

/// 封鎖名單裡的一家
class CommunityBlocked {
  const CommunityBlocked(this.cid, this.name);
  final String cid;
  final String name;
}

/// 每次送出用的代號：網路重送同一個代號只算一次（ops 0310）
String communityClientId() => const Uuid().v4();

/// 只有網址、沒有別的字（跟資料庫 app.community_only_link 一樣）
bool communityOnlyLink(String s) => s.replaceAll(RegExp(r'(https?://\S+|www\.\S+|line\.me/\S*)', caseSensitive: false), '').trim().isEmpty;

/// 發文的檢查（跟資料庫同一套），回每一欄的問題
Map<String, String> communityPostProblems({String? category, required String title, required String body}) {
  final out = <String, String>{};
  final t = title.trim(), b = body.trim();
  if (category == null || !communityCategories.containsKey(category)) out['category'] = '請選分類';
  if (t.isEmpty || t.length > 40) out['title'] = '標題要 1 到 40 個字';
  if (b.isEmpty || b.length > 500) out['body'] = '內容要 1 到 500 個字';
  if (!out.containsKey('body') && !out.containsKey('title') && communityOnlyLink('$t $b')) out['body'] = '只有網址不能發，請說明一下是什麼';
  return out;
}

/// 送出成功後輸入框該剩什麼：沒改過就清空；等回應時接著多打的只留多打的；整個改掉的回 null（不動）
String? communityAfterSent(String now, String sent) {
  if (now.trim() == sent.trim()) return '';
  if (now.startsWith(sent)) return now.substring(sent.length).trimLeft();
  return null;
}

/// 「20 分鐘前」「昨天」「12/09」
String communityAgo(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final m = n.difference(t).inMinutes;
  if (m < 1) return '剛剛';
  if (m < 60) return '$m 分鐘前';
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(t.year, t.month, t.day);
  if (day == today) return '${m ~/ 60} 小時前';
  if (day == today.subtract(const Duration(days: 1))) return '昨天';
  if (t.year != n.year) return '${t.year}/${t.month}/${t.day}';
  return '${t.month}/${t.day.toString().padLeft(2, '0')}';
}

/// 對話裡的時間：今天只寫幾點，其他寫日期
String communityClock(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  if (t.year == n.year && t.month == n.month && t.day == n.day) return hm;
  return '${t.month}/${t.day.toString().padLeft(2, '0')} $hm';
}

/// 名片內容的檢查（跟資料庫同一套），回每一欄的問題；沒有問題回空的
Map<String, String> communityCardProblems({required String name, required String area, String? kind, String? intro}) {
  final out = <String, String>{};
  final n = name.trim(), a = area.trim(), i = (intro ?? '').trim();
  if (n.isEmpty || n.length > 20) out['name'] = '對外店名要 1 到 20 個字';
  if (a.length < 2 || a.length > 12 || RegExp(r'[0-9０-９]').hasMatch(a)) out['area'] = '只填到區，例如台北市大同區';
  if (kind == null || !communityKinds.containsKey(kind)) out['kind'] = '請選店的類型';
  if (i.length > 40) out['intro'] = '最多 40 個字';
  if (!out.containsKey('name') && communityHasContact(n)) out['name'] = '名片不能放網址或電話';
  if (!out.containsKey('area') && communityHasContact(a)) out['area'] = '名片不能放網址或電話';
  if (!out.containsKey('intro') && communityHasContact(i)) out['intro'] = '名片不能放網址或電話';
  return out;
}

/// 有網址或電話（數字合計 8 個以上，全形也算；跟資料庫 app.community_text_ok 一樣）
bool communityHasContact(String s) {
  if (RegExp(r'(https?://|www\.|line\.me|\.com\b|\.tw\b)', caseSensitive: false).hasMatch(s)) return true;
  const full = '０１２３４５６７８９';
  var digits = 0;
  for (final c in s.split('')) {
    if (RegExp(r'[0-9]').hasMatch(c) || full.contains(c)) digits++;
  }
  return digits >= 8;
}

/// 商圈的資料庫函式（只在公版呼叫）
class CommunityApi {
  const CommunityApi();

  /// App 用哪一個：示範版（不連資料庫）用記在記憶體裡的假商圈，其他連資料庫
  static CommunityApi forApp(Membership m) => AppConfig.demo ? DemoCommunityApi(m) : const CommunityApi();
  SupabaseClient get _db => Supabase.instance.client;

  Future<CommunityStatus> status(String storeId) async =>
      CommunityStatus.fromJson(await _db.rpc('community_status', params: {'p_store': storeId}));

  Future<void> join(String storeId,
      {required String name, required String area, required String kind, String? intro, required String rulesVersion}) async {
    await _db.rpc('community_join', params: {
      'p_store': storeId,
      'p_name': name.trim(),
      'p_area': area.trim(),
      'p_kind': kind,
      'p_intro': (intro ?? '').trim().isEmpty ? null : intro!.trim(),
      'p_rules_version': rulesVersion,
    });
  }

  Future<void> saveCard(String storeId, {required String name, required String area, required String kind, String? intro}) async {
    await _db.rpc('community_card_save', params: {
      'p_store': storeId,
      'p_name': name.trim(),
      'p_area': area.trim(),
      'p_kind': kind,
      'p_intro': (intro ?? '').trim().isEmpty ? null : intro!.trim(),
    });
  }

  Future<void> leave(String storeId) async => _db.rpc('community_leave', params: {'p_store': storeId});

  Future<void> setDelegate(String storeId, String userId, bool on) async =>
      _db.rpc('community_delegate_set', params: {'p_store': storeId, 'p_user': userId, 'p_on': on});

  /// 老闆同意新版規範（ops 0320）
  Future<void> acceptRules(String storeId, String rulesVersion) async =>
      _db.rpc('community_rules_accept', params: {'p_store': storeId, 'p_rules_version': rulesVersion});

  /// 這個帳號的商圈手機通知（ops 0320；跟「手機通知」頁的同一個開關，預設關）
  Future<void> setPush(bool on) async => _db.rpc('push_pref_set', params: {'p_kind': 'community', 'p_on': on});

  // ---------------- 第 2 階段：需求布告欄 ----------------
  Future<CommunityFeedPage> feed(String storeId, {String? category, DateTime? before, bool mine = false}) async {
    final r = await _db.rpc('community_feed', params: {
      'p_store': storeId,
      'p_category': category,
      'p_before': before?.toUtc().toIso8601String(),
      'p_mine': mine,
    });
    final j = r as Map;
    return CommunityFeedPage([
      for (final p in (j['posts'] as List? ?? const []))
        if (p is Map) CommunityPost.fromJson(p)
    ], j['more'] == true);
  }

  Future<CommunityPost> post(String storeId, String postId) async =>
      CommunityPost.fromJson(await _db.rpc('community_post_get', params: {'p_store': storeId, 'p_post': postId}) as Map);

  Future<CommunityPost> createPost(String storeId,
          {required String category, required String title, required String body, required String clientId}) async =>
      CommunityPost.fromJson(await _db.rpc('community_post_create', params: {
        'p_store': storeId,
        'p_category': category,
        'p_title': title.trim(),
        'p_body': body.trim(),
        'p_client_id': clientId,
      }) as Map);

  Future<CommunityPost> solvePost(String storeId, String postId, bool solved) async => CommunityPost.fromJson(
      await _db.rpc('community_post_solve', params: {'p_store': storeId, 'p_post': postId, 'p_solved': solved}) as Map);

  Future<void> deletePost(String storeId, String postId) async =>
      _db.rpc('community_post_delete', params: {'p_store': storeId, 'p_post': postId});

  Future<CommunityComment> addComment(String storeId, String postId, String body, String clientId) async => CommunityComment.fromJson(
      await _db.rpc('community_comment_add', params: {'p_store': storeId, 'p_post': postId, 'p_body': body.trim(), 'p_client_id': clientId})
          as Map);

  Future<void> deleteComment(String storeId, String commentId) async =>
      _db.rpc('community_comment_delete', params: {'p_store': storeId, 'p_comment': commentId});

  Future<CommunityStoreCard> storeCard(String storeId, String cid) async =>
      CommunityStoreCard.fromJson(await _db.rpc('community_store_card', params: {'p_store': storeId, 'p_cid': cid}) as Map);

  // ---------------- 第 2 階段：私訊（邀請制） ----------------
  Future<CommunityThread> invite(String storeId, String cid, String body, String clientId, {String? postId}) async =>
      CommunityThread.fromJson(await _db.rpc('community_invite', params: {
        'p_store': storeId,
        'p_cid': cid,
        'p_body': body.trim(),
        'p_client_id': clientId,
        'p_post': postId,
      }) as Map);

  Future<CommunityThread> answerInvite(String storeId, String threadId, bool accept) async => CommunityThread.fromJson(
      await _db.rpc('community_invite_answer', params: {'p_store': storeId, 'p_thread': threadId, 'p_accept': accept}) as Map);

  Future<List<CommunityThread>> inbox(String storeId) async => [
        for (final t in (await _db.rpc('community_inbox', params: {'p_store': storeId}) as List? ?? const []))
          if (t is Map) CommunityThread.fromJson(t),
      ];

  Future<CommunityConversation> messages(String storeId, String threadId, {int? before}) async {
    final j = await _db.rpc('community_messages', params: {'p_store': storeId, 'p_thread': threadId, 'p_before': before}) as Map;
    return CommunityConversation(
        CommunityThread.fromJson(j),
        [
          for (final m in (j['messages'] as List? ?? const []))
            if (m is Map) CommunityMessage.fromJson(m)
        ],
        j['more'] == true);
  }

  Future<CommunityMessage> send(String storeId, String threadId, String body, String clientId) async => CommunityMessage.fromJson(await _db
      .rpc('community_send', params: {'p_store': storeId, 'p_thread': threadId, 'p_body': body.trim(), 'p_client_id': clientId}) as Map);

  // ---------------- 第 2 階段：封鎖、檢舉 ----------------
  Future<void> block(String storeId, String cid, bool on) async =>
      _db.rpc('community_block', params: {'p_store': storeId, 'p_cid': cid, 'p_on': on});

  Future<List<CommunityBlocked>> blocks(String storeId) async => [
        for (final b in (await _db.rpc('community_blocks', params: {'p_store': storeId}) as List? ?? const []))
          if (b is Map) CommunityBlocked('${b['cid']}', '${b['name'] ?? ''}'),
      ];

  /// kind：post／comment／message／store；id：那一筆的代號（店家用 cid）
  Future<void> report(String storeId, {required String kind, required String id, required String reason, String? note}) async =>
      _db.rpc('community_report', params: {
        'p_store': storeId,
        'p_kind': kind,
        'p_id': id,
        'p_reason': reason,
        'p_note': (note ?? '').trim().isEmpty ? null : note!.trim(),
      });
}

/// 示範版的商圈（不連資料庫、重新整理就重來）：每家示範店都算在試辦名單裡、平台開關打開，
/// 老闆看得到入口；店長要老闆在「本店」授權後才看得到（跟正式版同一套規則）
class DemoCommunityApi extends CommunityApi {
  DemoCommunityApi(this.m);
  final Membership m;

  static final _cards = <String, CommunityCard>{};
  static final _delegates = <String, Set<String>>{};
  static const rulesVersion = '2026-12-v1';
  static final _push = <String, bool>{};
  static const _demoManagers = [('demo-mgr-1', '店長小美'), ('demo-mgr-2', '店長阿明')];
  // 示範版登入成店長時，算成名單上的第一位店長
  static const _meAsManager = 'demo-mgr-1';

  String? get _role {
    if (m.role == Role.owner) return 'owner';
    if (m.role == Role.manager && (_delegates[m.storeId]?.contains(_meAsManager) ?? false)) return 'delegate';
    return null;
  }

  @override
  Future<CommunityStatus> status(String storeId) async {
    final role = _role;
    if (role == null) return CommunityStatus.hidden;
    final card = _cards[storeId];
    final on = _delegates[storeId] ?? const <String>{};
    return CommunityStatus(
      available: true,
      role: role,
      joined: card != null,
      card: card,
      storeName: m.storeName,
      rulesVersion: rulesVersion,
      managers: role == 'owner'
          ? [for (final (id, name) in _demoManagers) CommunityManager(userId: id, name: name, on: on.contains(id))]
          : const [],
      unread: card == null ? CommunityUnread.none : _unread(storeId),
      pushAvailable: true,
      pushOn: _push[m.storeId] ?? false,
      // 只給預覽：網址 ?cm=rules 看規範改版、?cm=stop 看被暫停
      rulesOk: card == null || _accepted || Uri.base.queryParameters['cm'] != 'rules',
      suspendedUntil: card != null && Uri.base.queryParameters['cm'] == 'stop' ? DateTime.now().add(const Duration(days: 7)) : null,
    );
  }

  @override
  Future<void> acceptRules(String storeId, String rulesVersion) async {
    if (_role != 'owner') throw Exception('message: 只有老闆可以同意商圈規範');
    _accepted = true;
  }

  static bool _accepted = false;

  @override
  Future<void> setPush(bool on) async => _push[m.storeId] = on;

  void _check(String name, String area, String kind, String? intro) {
    final p = communityCardProblems(name: name, area: area, kind: kind, intro: intro);
    if (p.isNotEmpty) throw Exception('message: ${p.values.first}');
  }

  @override
  Future<void> join(String storeId,
      {required String name, required String area, required String kind, String? intro, required String rulesVersion}) async {
    if (_role != 'owner') throw Exception('message: 沒有權限');
    if (_cards.containsKey(storeId)) throw Exception('message: 這家店已經加入商圈了');
    _check(name, area, kind, intro);
    final i = (intro ?? '').trim();
    _cards[storeId] = CommunityCard(name: name.trim(), area: area.trim(), kind: kind, intro: i.isEmpty ? null : i, cid: 'me-$storeId');
    _seed(storeId);
  }

  @override
  Future<void> saveCard(String storeId, {required String name, required String area, required String kind, String? intro}) async {
    if (_role == null) throw Exception('message: 沒有權限');
    if (!_cards.containsKey(storeId)) throw Exception('message: 這家店還沒加入商圈');
    _check(name, area, kind, intro);
    final i = (intro ?? '').trim();
    _cards[storeId] = CommunityCard(name: name.trim(), area: area.trim(), kind: kind, intro: i.isEmpty ? null : i, cid: 'me-$storeId');
  }

  @override
  Future<void> leave(String storeId) async {
    if (_role != 'owner') throw Exception('message: 沒有權限');
    _cards.remove(storeId);
  }

  @override
  Future<void> setDelegate(String storeId, String userId, bool on) async {
    if (_role != 'owner') throw Exception('message: 沒有權限');
    final set = _delegates.putIfAbsent(storeId, () => <String>{});
    on ? set.add(userId) : set.remove(userId);
  }

  // ---------------- 第 2 階段（示範版）：假的店家、貼文、對話，只放在記憶體 ----------------
  static const _others = <String, CommunityStoreRef>{
    'demo-mumian': CommunityStoreRef(cid: 'demo-mumian', name: '木棉小館', area: '台北市中山區', kind: 'restaurant', intro: '巷子裡的家常菜'),
    'demo-riverside': CommunityStoreRef(cid: 'demo-riverside', name: '河岸麵包坊', area: '台北市大同區', kind: 'bakery', intro: '每天早上七點出爐'),
    'demo-night': CommunityStoreRef(cid: 'demo-night', name: '晚安滷味', area: '台北市萬華區', kind: 'other', intro: '開到凌晨兩點'),
    'demo-tea': CommunityStoreRef(cid: 'demo-tea', name: '青田茶屋', area: '台北市大安區', kind: 'cafe'),
  };
  static final _posts = <String, List<_DemoPost>>{};
  static final _threads = <String, List<_DemoThread>>{};
  static final _blocked = <String, Set<String>>{};
  static final _noticeSeen = <String, DateTime>{};
  static final _clientIds = <String, Object>{};
  static int _seq = 0;
  static String _id() => 'demo-${++_seq}';

  void _seed(String storeId) {
    if (_posts.containsKey(storeId)) return;
    final now = DateTime.now();
    _noticeSeen[storeId] = now;
    _posts[storeId] = [
      _DemoPost(_id(), 'demo-mumian', 'help', '週六晚上缺一位內場，有人可以支援嗎', '12/20 晚上 6 點到 11 點，會切菜和備料就可以，時薪另談。我們在中山區，捷運站走路 3 分鐘。',
          now.subtract(const Duration(minutes: 20)),
          comments: [
            _DemoComment(_id(), 'demo-night', '我們有一位兼職週六沒排班，可以幫你問問看。', now.subtract(const Duration(minutes: 10))),
            _DemoComment(_id(), 'demo-riverside', '我們週六也很缺人，等你找到經驗分享一下。', now.subtract(const Duration(minutes: 5))),
          ]),
      _DemoPost(_id(), 'demo-riverside', 'collab', '想找附近的咖啡店一起做聖誕套餐', '我們出可頌和司康，想找能出飲料的店，一起在兩邊店裡賣。', now.subtract(const Duration(hours: 2)),
          comments: [_DemoComment(_id(), 'demo-tea', '我們有興趣，晚點私訊你。', now.subtract(const Duration(hours: 1)))]),
      _DemoPost(_id(), 'demo-night', 'used', '收一台二手製冰機', '一天大概要 60 公斤，有要換的店家可以留言。', now.subtract(const Duration(days: 1, hours: 2)),
          status: 'solved'),
      _DemoPost(_id(), 'demo-tea', 'news', '冬季限定的桂花烏龍上了', '這週末前來店裡的同業，報掌櫃商圈送一杯試喝。', now.subtract(const Duration(days: 2))),
    ];
    _threads[storeId] = [
      _DemoThread(_id(), 'demo-riverside', 'invited_in', now.subtract(const Duration(days: 1)),
          [_DemoMsg(1, '看到你們的貼文，我們想一起做聖誕套餐，方便聊聊嗎？', false, now.subtract(const Duration(days: 1)))]),
      _DemoThread(
          _id(),
          'demo-night',
          'accepted',
          now.subtract(const Duration(hours: 3)),
          [
            _DemoMsg(2, '你好，我們週六有一位外場可以調過去，想先了解工作內容。', true, now.subtract(const Duration(hours: 3))),
            _DemoMsg(3, '太好了！主要是備料和洗碗，會給一份簡單的流程。', false, now.subtract(const Duration(hours: 2, minutes: 45))),
            _DemoMsg(4, '沒問題，那幾點過去？', true, now.subtract(const Duration(hours: 2, minutes: 30))),
            _DemoMsg(5, '那就週六 5 點半過去報到，謝謝你們。', false, now.subtract(const Duration(minutes: 25))),
          ],
          unread: 1,
          postTitle: '週六晚上缺一位內場，有人可以支援嗎'),
      _DemoThread(_id(), 'demo-tea', 'expired', now.subtract(const Duration(days: 9)),
          [_DemoMsg(6, '想問你們的茶葉是跟哪家進的？', true, now.subtract(const Duration(days: 9)))]),
    ];
  }

  void _gate(String storeId) {
    if (_role == null) throw Exception('message: 只有老闆和授權的店長可以用商圈');
    if (!_cards.containsKey(storeId)) throw Exception('message: 這家店還沒加入商圈');
    _seed(storeId);
  }

  CommunityStoreRef _ref(String storeId, String key) => key == 'me' ? _myRef(storeId) : (_others[key] ?? CommunityStoreRef.gone);

  CommunityStoreRef _myRef(String storeId) {
    final c = _cards[storeId]!;
    return CommunityStoreRef(cid: c.cid, name: c.name, area: c.area, kind: c.kind, intro: c.intro);
  }

  bool _visible(String storeId, _DemoPost p) => !p.deleted && (p.by == 'me' || !(_blocked[storeId]?.contains(p.by) ?? false));

  CommunityPost _post(String storeId, _DemoPost p, {bool withComments = false}) {
    final seen = _noticeSeen[storeId] ?? DateTime(2000);
    final cs = [
      for (final c in p.comments)
        if (!c.deleted && !(_blocked[storeId]?.contains(c.by) ?? false)) c
    ];
    return CommunityPost(
      id: p.id,
      category: p.category,
      title: p.title,
      body: p.body,
      status: p.status,
      createdAt: p.at,
      mine: p.by == 'me',
      store: _ref(storeId, p.by),
      comments: cs.length,
      newComments: p.by == 'me' ? cs.where((c) => c.by != 'me' && c.at.isAfter(seen)).length : 0,
      commentList: withComments
          ? [for (final c in cs) CommunityComment(id: c.id, body: c.body, createdAt: c.at, mine: c.by == 'me', store: _ref(storeId, c.by))]
          : const [],
    );
  }

  CommunityUnread _unread(String storeId) {
    _seed(storeId);
    final seen = _noticeSeen[storeId] ?? DateTime(2000);
    final ts = _threads[storeId] ?? const <_DemoThread>[];
    return CommunityUnread(
      invites: ts.where((t) => t.state == 'invited_in' && !_isBlocked(storeId, t.partner)).length,
      messages: ts.where((t) => t.state == 'accepted').fold(0, (a, t) => a + t.unread),
      comments: (_posts[storeId] ?? const <_DemoPost>[])
          .where((p) => p.by == 'me' && !p.deleted)
          .expand((p) => p.comments)
          .where((c) => c.by != 'me' && !c.deleted && c.at.isAfter(seen))
          .length,
    );
  }

  bool _isBlocked(String storeId, String cid) => _blocked[storeId]?.contains(cid) ?? false;

  /// 同一個送出代號重送：回上次的結果
  T _once<T>(String clientId, T Function() make) {
    final prev = _clientIds[clientId];
    if (prev is T) return prev;
    final v = make();
    _clientIds[clientId] = v as Object;
    return v;
  }

  @override
  Future<CommunityFeedPage> feed(String storeId, {String? category, DateTime? before, bool mine = false}) async {
    _gate(storeId);
    final list = [
      for (final p in _posts[storeId]!)
        if (_visible(storeId, p) && (category == null || p.category == category) && (!mine || p.by == 'me')) p,
    ]..sort((a, b) => b.at.compareTo(a.at));
    final out = [for (final p in list) _post(storeId, p)];
    if (mine) _noticeSeen[storeId] = DateTime.now();
    return CommunityFeedPage(out, false);
  }

  @override
  Future<CommunityPost> post(String storeId, String postId) async {
    _gate(storeId);
    final p = _posts[storeId]!.where((x) => x.id == postId && _visible(storeId, x)).firstOrNull;
    if (p == null) throw Exception('message: 這篇貼文已經看不到了');
    return _post(storeId, p, withComments: true);
  }

  @override
  Future<CommunityPost> createPost(String storeId,
      {required String category, required String title, required String body, required String clientId}) async {
    _gate(storeId);
    final problems = communityPostProblems(category: category, title: title, body: body);
    if (problems.isNotEmpty) throw Exception('message: ${problems.values.first}');
    return _once(clientId, () {
      final today = _posts[storeId]!.where((p) => p.by == 'me' && DateTime.now().difference(p.at).inHours < 24).length;
      if (today >= 5) throw Exception('message: 一家店一天最多發 5 篇，明天再發');
      final p = _DemoPost(_id(), 'me', category, title.trim(), body.trim(), DateTime.now());
      _posts[storeId]!.add(p);
      return _post(storeId, p);
    });
  }

  _DemoPost _mine(String storeId, String postId) {
    final p = _posts[storeId]!.where((x) => x.id == postId && x.by == 'me' && !x.deleted).firstOrNull;
    if (p == null) throw Exception('message: 找不到本店的這篇貼文');
    return p;
  }

  @override
  Future<CommunityPost> solvePost(String storeId, String postId, bool solved) async {
    _gate(storeId);
    final p = _mine(storeId, postId);
    if (p.category == 'news') throw Exception('message: 分享的貼文沒有已解決');
    p.status = solved ? 'solved' : 'open';
    return _post(storeId, p);
  }

  @override
  Future<void> deletePost(String storeId, String postId) async {
    _gate(storeId);
    _mine(storeId, postId).deleted = true;
  }

  @override
  Future<CommunityComment> addComment(String storeId, String postId, String body, String clientId) async {
    _gate(storeId);
    final b = body.trim();
    if (b.isEmpty || b.length > 300) throw Exception('message: 留言要 1 到 300 個字');
    final p = _posts[storeId]!.where((x) => x.id == postId && _visible(storeId, x)).firstOrNull;
    if (p == null) throw Exception('message: 這篇貼文已經看不到了');
    return _once(clientId, () {
      final c = _DemoComment(_id(), 'me', b, DateTime.now());
      p.comments.add(c);
      return CommunityComment(id: c.id, body: b, createdAt: c.at, mine: true, store: _myRef(storeId));
    });
  }

  @override
  Future<void> deleteComment(String storeId, String commentId) async {
    _gate(storeId);
    final c = _posts[storeId]!.expand((p) => p.comments).where((c) => c.id == commentId && c.by == 'me' && !c.deleted).firstOrNull;
    if (c == null) throw Exception('message: 找不到本店的這則留言');
    c.deleted = true;
  }

  @override
  Future<CommunityStoreCard> storeCard(String storeId, String cid) async {
    _gate(storeId);
    final s = _others[cid];
    if (s == null) throw Exception('message: 這家店已經不在商圈了');
    final t = _threads[storeId]!.where((t) => t.partner == cid).lastOrNull;
    return CommunityStoreCard(
      store: s,
      blocked: _isBlocked(storeId, cid),
      threadId: t?.id,
      threadState: t == null ? null : _state(storeId, t),
      posts: [
        for (final p in _posts[storeId]!)
          if (p.by == cid && !p.deleted) _post(storeId, p)
      ],
    );
  }

  String _state(String storeId, _DemoThread t) =>
      (t.state == 'accepted' || t.state.startsWith('invited')) && _isBlocked(storeId, t.partner) ? 'closed' : t.state;

  CommunityThread _thread(String storeId, _DemoThread t) => CommunityThread(
        id: t.id,
        state: _state(storeId, t),
        partner: _others[t.partner] ?? CommunityStoreRef.gone,
        lastMessageAt: t.msgs.isEmpty ? t.at : t.msgs.last.at,
        unread: t.state == 'accepted' ? t.unread : 0,
        lastBody: t.msgs.isEmpty ? null : t.msgs.last.body,
        lastMine: t.msgs.isNotEmpty && t.msgs.last.mine,
        postTitle: t.postTitle,
      );

  @override
  Future<CommunityThread> invite(String storeId, String cid, String body, String clientId, {String? postId}) async {
    _gate(storeId);
    final b = body.trim();
    if (b.isEmpty || b.length > 200) throw Exception('message: 邀請的話要 1 到 200 個字');
    if (!_others.containsKey(cid)) throw Exception('message: 這家店已經不在商圈了');
    if (_isBlocked(storeId, cid)) throw Exception('message: 你封鎖了這家店，先到本店解除封鎖');
    return _once(clientId, () {
      final live =
          _threads[storeId]!.where((t) => t.partner == cid && (t.state == 'accepted' || t.state.startsWith('invited'))).firstOrNull;
      if (live != null) {
        throw Exception(live.state == 'accepted'
            ? 'message: 你們已經在對話了，到訊息找這家店'
            : live.state == 'invited_out'
                ? 'message: 已經邀請過了，等對方回覆'
                : 'message: 對方已經邀請你了，到訊息回覆');
      }
      final title = postId == null ? null : _posts[storeId]!.where((p) => p.id == postId).firstOrNull?.title;
      final t = _DemoThread(_id(), cid, 'invited_out', DateTime.now(), [_DemoMsg(++_seq, b, true, DateTime.now())], postTitle: title);
      _threads[storeId]!.add(t);
      return _thread(storeId, t);
    });
  }

  @override
  Future<CommunityThread> answerInvite(String storeId, String threadId, bool accept) async {
    _gate(storeId);
    final t = _threads[storeId]!.where((t) => t.id == threadId && t.state == 'invited_in').firstOrNull;
    if (t == null) throw Exception('message: 這個邀請已經不能回覆了');
    t.state = accept ? 'accepted' : 'declined';
    return _thread(storeId, t);
  }

  @override
  Future<List<CommunityThread>> inbox(String storeId) async {
    _gate(storeId);
    final ts = [for (final t in _threads[storeId]!) _thread(storeId, t)]..sort((a, b) => b.lastMessageAt.compareTo(a.lastMessageAt));
    return ts;
  }

  @override
  Future<CommunityConversation> messages(String storeId, String threadId, {int? before}) async {
    _gate(storeId);
    final t = _threads[storeId]!.where((t) => t.id == threadId).firstOrNull;
    if (t == null) throw Exception('message: 找不到這個對話');
    t.unread = 0;
    return CommunityConversation(
        _thread(storeId, t), [for (final m in t.msgs) CommunityMessage(id: m.id, body: m.body, createdAt: m.at, mine: m.mine)], false);
  }

  @override
  Future<CommunityMessage> send(String storeId, String threadId, String body, String clientId) async {
    _gate(storeId);
    final t = _threads[storeId]!.where((t) => t.id == threadId).firstOrNull;
    if (t == null) throw Exception('message: 找不到這個對話');
    final state = _state(storeId, t);
    if (state == 'invited_out') throw Exception('message: 對方接受邀請之後才能再傳');
    if (state == 'invited_in') throw Exception('message: 先接受邀請才能回覆');
    if (state != 'accepted') throw Exception('message: 這個對話已經不能傳訊息了');
    final b = body.trim();
    if (b.isEmpty || b.length > 1000) throw Exception('message: 訊息要 1 到 1000 個字');
    return _once(clientId, () {
      final m = _DemoMsg(++_seq, b, true, DateTime.now());
      t.msgs.add(m);
      return CommunityMessage(id: m.id, body: b, createdAt: m.at, mine: true);
    });
  }

  @override
  Future<void> block(String storeId, String cid, bool on) async {
    _gate(storeId);
    final set = _blocked.putIfAbsent(storeId, () => <String>{});
    on ? set.add(cid) : set.remove(cid);
  }

  @override
  Future<List<CommunityBlocked>> blocks(String storeId) async {
    _gate(storeId);
    return [for (final cid in _blocked[storeId] ?? const <String>{}) CommunityBlocked(cid, _others[cid]?.name ?? '已離開的店家')];
  }

  @override
  Future<void> report(String storeId, {required String kind, required String id, required String reason, String? note}) async {
    _gate(storeId);
    if (!communityReportReasons.containsKey(reason)) throw Exception('message: 請選檢舉原因');
  }
}

class _DemoPost {
  _DemoPost(this.id, this.by, this.category, this.title, this.body, this.at, {this.status = 'open', List<_DemoComment>? comments})
      : comments = comments ?? [];
  final String id;
  final String by; // 'me' 或別家店的 cid
  final String category;
  final String title;
  final String body;
  final DateTime at;
  String status;
  bool deleted = false;
  final List<_DemoComment> comments;
}

class _DemoComment {
  _DemoComment(this.id, this.by, this.body, this.at);
  final String id;
  final String by;
  final String body;
  final DateTime at;
  bool deleted = false;
}

class _DemoThread {
  _DemoThread(this.id, this.partner, this.state, this.at, this.msgs, {this.unread = 0, this.postTitle});
  final String id;
  final String partner;
  String state;
  final DateTime at;
  final List<_DemoMsg> msgs;
  int unread;
  final String? postTitle;
}

class _DemoMsg {
  _DemoMsg(this.id, this.body, this.mine, this.at);
  final int id;
  final String body;
  final bool mine;
  final DateTime at;
}
