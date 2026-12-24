import 'dart:convert';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../config.dart';
import 'models.dart';

/// 掌櫃商圈（老闆 2026-12-18 選「分階段做」）。第 1 階段（ops 0306）：入口、加入、店家名片、授權店長；
/// 第 2 階段（ops 0310）：需求布告欄（貼文、留言、已解決）、店對店私訊（邀請制）、封鎖、檢舉、未讀。誰看得到入口完全由資料庫決定（平台總開關＋試辦名單＋老闆或授權的店長），
/// App 不自己判斷身分；平台沒開的時候 community_status 只回 available=false，選單不出現。
/// 只在公版那一份呼叫；兩家店的資料庫也有這些函式，但它們不是公版的店，永遠回 false。
/// B 批（ops 0334，老闆 2026-12-20「功能改善接著做」）：徵求的日期／時段／人數／薪資、回覆某則留言、
/// 名片營業時間和 IG、店家名錄、動態「同區」和搜尋。

/// ops 0359（老闆 2026-12-23「修好＋小改動」）：對方接受邀請、有人回覆我的留言有紅點和通知；三天內缺人馬上通知同區；
/// 貼文可以改；按鈕照「我跟這家店聊到哪」寫；搜得到店名；多「早餐小吃」「飲料店」。

/// 店的類型（跟資料庫 community_cards.kind 同一組）
const communityKinds = <String, String>{
  'bar': '酒吧',
  'cafe': '咖啡',
  'restaurant': '餐廳',
  'breakfast': '早餐小吃',
  'drink': '飲料店',
  'bakery': '烘焙',
  'other': '其他',
};

/// 開店時選的店型 → 名片先選好的類型（店型代號 other 是「早餐店、小吃店」）；沒有店型就空著，讓老闆自己選
String communityKindOf(String? storeKind) => switch (storeKind) {
      'bar' || 'cafe' || 'restaurant' || 'drink' => storeKind!,
      'other' => 'breakfast',
      _ => '',
    };

/// App 裡這份規範是哪一版（重點在 community_screen.dart 的 communityRulesPoints，全文在 tool/legal/community.html，要一起改）。
/// 加入、同意新版都送這個，不送資料庫說的版本：畫面還是舊的那份時會被擋下來，不會沒看到新版就算同意
const communityRulesVersion = '2026-12-v2';

/// 對外的店家名片
class CommunityCard {
  const CommunityCard(
      {required this.name, required this.area, required this.kind, this.intro, this.active = true, this.cid, this.hours, this.ig});
  final String name;
  final String area;
  final String kind;
  final String? intro;
  final bool active;

  /// 營業時間、IG 帳號（ops 0334，可以不填）
  final String? hours;
  final String? ig;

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
          hours: _text(j['hours']),
          ig: _text(j['ig']),
        )
      : null;

  CommunityCard copyWith({String? hours, String? ig}) =>
      CommunityCard(name: name, area: area, kind: kind, intro: intro, active: active, cid: cid, hours: hours, ig: ig);
}

String? _text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;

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
    this.areas = const {},
    this.address,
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

  /// 還沒加入時才有（ops 0359）：各區有幾家店（只有數字）、自己店的地址（用來先選好縣市和區）
  final Map<String, int> areas;
  final String? address;

  /// 商圈裡總共幾家（不含本店）
  int get storeCount => areas.values.fold(0, (a, n) => a + n);

  /// 跟這個區同區的有幾家
  int storesNear(String area) => areas.entries.where((e) => communitySameArea(e.key, area)).fold(0, (a, e) => a + e.value);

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
      areas: {
        if (j['areas'] is Map)
          for (final e in (j['areas'] as Map).entries) '${e.key}': _int(e.value),
      },
      address: _text(j['address']),
    );
  }
}

/// 未讀
class CommunityUnread {
  const CommunityUnread({this.invites = 0, this.messages = 0, this.comments = 0, this.replies = 0});
  static const none = CommunityUnread();
  final int invites;

  /// 未讀訊息；對方剛接受我的邀請也算一則
  final int messages;

  /// 本店貼文下的新留言
  final int comments;

  /// 有人回覆本店在別家貼文下的留言（ops 0359）
  final int replies;

  /// ⋯ 選單的紅點、「訊息」分頁的數字：等你看的都在「訊息」裡
  int get total => invites + messages + comments + replies;

  static CommunityUnread fromJson(Object? j) => j is Map
      ? CommunityUnread(
          invites: _int(j['invites']), messages: _int(j['messages']), comments: _int(j['comments']), replies: _int(j['replies']))
      : none;
}

/// 一篇貼文下還沒看過的留言（ops 0359 community_notices）：「訊息」最上面那幾列，點進去看過就消
class CommunityUnseen {
  const CommunityUnseen({
    required this.postId,
    required this.postTitle,
    required this.reply,
    required this.count,
    required this.at,
    required this.store,
    required this.body,
  });
  final String postId;
  final String postTitle;

  /// true＝別人回覆我的留言；false＝我的貼文有新留言
  final bool reply;
  final int count;
  final DateTime at;

  /// 最後一則是誰留的、留了什麼
  final CommunityStoreRef store;
  final String body;

  static CommunityUnseen fromJson(Map j) {
    final p = j['post'] is Map ? j['post'] as Map : const {};
    return CommunityUnseen(
      postId: '${p['id'] ?? ''}',
      postTitle: '${p['title'] ?? ''}',
      reply: j['kind'] == 'reply',
      count: _int(j['count']),
      at: _time(j['at']),
      store: CommunityStoreRef.fromJson(j['store']),
      body: '${j['body'] ?? ''}',
    );
  }
}

/// 我跟這家店聊到哪（ops 0359）：貼文頁、名片頁的按鈕照這個寫
class CommunityPair {
  const CommunityPair({required this.threadId, required this.state, this.againAt});
  final String threadId;

  /// 跟 [CommunityThread.state] 同一組
  final String state;

  /// 對方婉拒過我：這個時間之後才能再邀
  final DateTime? againAt;

  static CommunityPair? fromJson(Object? j) => j is Map && j['id'] is String
      ? CommunityPair(
          threadId: j['id'] as String,
          state: '${j['state'] ?? ''}',
          againAt: j['again_at'] is String ? DateTime.tryParse(j['again_at'] as String)?.toLocal() : null)
      : null;
}

/// 私訊那顆按鈕：寫什麼；[open]＝打開對話（false＝寫邀請）；[wait]＝還不能再邀（不能按，下面寫哪天可以）
({String label, bool open, DateTime? wait}) communityTalk(CommunityPair? p, {bool interested = false, DateTime? now}) {
  switch (p?.state) {
    case 'accepted':
      return (label: '打開對話', open: true, wait: null);
    case 'invited_out':
      return (label: '已邀請，等對方回覆', open: true, wait: null);
    case 'invited_in':
      return (label: '對方邀請你聊，去回覆', open: true, wait: null);
    case 'closed':
      return (label: '看之前的對話', open: true, wait: null);
  }
  final again = p?.againAt;
  return (
    label: interested ? '我有興趣' : '私訊這家店',
    open: false,
    wait: again != null && again.isAfter(now ?? DateTime.now()) ? again : null,
  );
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
  const CommunityStoreRef(
      {this.cid, required this.name, this.area = '', this.kind = 'other', this.intro, this.left = false, this.hours, this.ig});
  static const gone = CommunityStoreRef(name: '已離開的店家', left: true);
  final String? cid;
  final String name;
  final String area;
  final String kind;
  final String? intro;
  final bool left;

  /// 只有名片頁和名錄帶（ops 0334）
  final String? hours;
  final String? ig;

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
          hours: _text(j['hours']),
          ig: _text(j['ig']),
        )
      : gone;
}

/// 名錄裡的一家店
class CommunityDirectoryEntry {
  const CommunityDirectoryEntry(this.store, this.posts30d);
  final CommunityStoreRef store;

  /// 近 30 天發了幾篇（看得到的）
  final int posts30d;
}

class CommunityComment {
  const CommunityComment(
      {required this.id,
      required this.body,
      required this.createdAt,
      required this.mine,
      required this.store,
      this.replyToId,
      this.replyToStore,
      this.isNew = false});
  final String id;
  final String body;
  final DateTime createdAt;
  final bool mine;
  final CommunityStoreRef store;

  /// 這次打開才第一次看到的（ops 0359）：旁邊標紅點
  final bool isNew;

  /// 回覆哪一則留言（ops 0334）；那則被刪、下架或封鎖就不帶
  final String? replyToId;
  final CommunityStoreRef? replyToStore;

  static CommunityComment fromJson(Map j) {
    final r = j['reply_to'];
    return CommunityComment(
      id: '${j['id']}',
      body: '${j['body'] ?? ''}',
      createdAt: _time(j['created_at']),
      mine: j['mine'] == true,
      store: CommunityStoreRef.fromJson(j['store']),
      replyToId: r is Map ? '${r['id']}' : null,
      replyToStore: r is Map ? CommunityStoreRef.fromJson(r['store']) : null,
      isNew: j['new'] == true,
    );
  }
}

/// 徵求的日期、時段、人數、薪資（ops 0334，只有「徵求」能填，都可以不填）
class CommunityNeed {
  const CommunityNeed({this.on, this.time, this.people, this.pay});

  /// 哪一天（只看日期）
  final DateTime? on;
  final String? time;
  final int? people;
  final String? pay;

  bool get isEmpty => on == null && time == null && people == null && pay == null;

  /// 日期和時段都有了：標題就說得清楚，內容可以不寫（ops 0359）
  bool get enough => on != null && time != null;

  /// 三天內要用人：發出去會馬上通知同區的店（ops 0359）
  bool urgent({DateTime? today}) {
    final d = on, t = today ?? DateTime.now();
    if (d == null) return false;
    final day0 = DateTime(t.year, t.month, t.day);
    return !d.isBefore(day0) && !d.isAfter(DateTime(t.year, t.month, t.day + 3));
  }

  bool same(CommunityNeed? o) => o != null && on == o.on && time == o.time && people == o.people && pay == o.pay;

  /// 「12/27（六）」
  String? get dateLabel {
    final d = on;
    if (d == null) return null;
    const week = ['一', '二', '三', '四', '五', '六', '日'];
    return '${d.month}/${d.day}（${week[d.weekday - 1]}）';
  }

  /// 卡片上的一行：日期、時段、人數、薪資，有填的才出現
  List<String> get parts => [
        if (dateLabel != null) dateLabel!,
        if (time != null) time!,
        if (people != null) '$people 位',
        if (pay != null) pay!,
      ];

  Map<String, Object> toJson() => {
        if (on != null) 'on': '${on!.year}-${on!.month.toString().padLeft(2, '0')}-${on!.day.toString().padLeft(2, '0')}',
        if (time != null) 'time': time!,
        if (people != null) 'people': people!,
        if (pay != null) 'pay': pay!,
      };

  static CommunityNeed? fromJson(Object? j) {
    if (j is! Map) return null;
    final d = DateTime.tryParse('${j['on'] ?? ''}');
    final n = CommunityNeed(
      on: d == null ? null : DateTime(d.year, d.month, d.day),
      time: _text(j['time']),
      people: j['people'] == null ? null : _int(j['people']),
      pay: _text(j['pay']),
    );
    return n.isEmpty ? null : n;
  }
}

/// 時段、營業時間先拿掉「18:00」這種時間再檢查電話（跟資料庫 app.community_time_text_ok 一樣）
bool communityTimeHasContact(String s) => communityHasContact(s
    .replaceAllMapped(RegExp('[０-９：]'), (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xFEE0))
    .replaceAll(RegExp(r'[0-9]{1,2}:[0-9]{2}'), ''));

/// 徵求欄位的檢查，回每一欄的問題。[keep]：改貼文時原本就是這一天的不擋（只改錯字，日期剛好過了也存得了）
Map<String, String> communityNeedProblems(CommunityNeed n, {DateTime? today, DateTime? keep}) {
  final out = <String, String>{};
  final t = today ?? DateTime.now();
  final day0 = DateTime(t.year, t.month, t.day);
  if (n.on != null && n.on != keep && (n.on!.isBefore(day0) || n.on!.isAfter(day0.add(const Duration(days: 120))))) {
    out['on'] = '日期要在今天到 120 天內';
  }
  if ((n.time ?? '').length > 20) {
    out['time'] = '最多 20 個字';
  } else if (communityTimeHasContact(n.time ?? '')) {
    out['time'] = '不能放網址或電話';
  }
  if (n.people != null && (n.people! < 1 || n.people! > 20)) out['people'] = '1 到 20 位';
  if ((n.pay ?? '').length > 20) {
    out['pay'] = '最多 20 個字';
  } else if (communityHasContact(n.pay ?? '')) {
    out['pay'] = '不能放網址或電話';
  }
  return out;
}

/// 名片的營業時間、IG 檢查（跟資料庫 community_card_more_save 一樣）
Map<String, String> communityCardMoreProblems({String? hours, String? ig}) {
  final out = <String, String>{};
  final h = (hours ?? '').trim(), i = (ig ?? '').trim().replaceFirst(RegExp('^@'), '');
  if (h.length > 24) {
    out['hours'] = '最多 24 個字';
  } else if (communityTimeHasContact(h)) {
    out['hours'] = '不能放網址或電話';
  }
  if (i.isNotEmpty && !RegExp(r'^[A-Za-z0-9._]{1,30}$').hasMatch(i)) out['ig'] = '只能有英文、數字、底線和點，最多 30 個字';
  return out;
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
    this.removed = false,
    this.photoCount = 0,
    this.comments = 0,
    this.newComments = 0,
    this.commentList = const [],
    this.need,
    this.expired = false,
    this.edited = false,
    this.rev,
    this.pair,
    this.notifyAt,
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

  /// 平台看過檢舉、已經移除了（ops 0364，測試報告 F-09）；只有自己的貼文會帶
  final bool removed;

  /// 動態只帶張數，開啟貼文時再依當下權限讀照片。
  final int photoCount;
  final int comments;
  final int newComments;
  final List<CommunityComment> commentList;

  /// 徵求的日期、時段、人數、薪資（ops 0334）
  final CommunityNeed? need;

  /// 還沒解決、日期已經過了；徵求沒寫日期的，放了 30 天也算（ops 0359）
  final bool expired;

  /// 內容改過（ops 0359；沒寫日期的徵求按「還在找」再放 30 天不算）
  final bool edited;

  /// 改貼文時帶回去比對：打開之後別人先改過就不存（只有本店的貼文有）
  final String? rev;

  /// 我跟發文的店聊到哪（打開別家店的貼文才有）
  final CommunityPair? pair;

  /// 剛發出去、改好的那一刻才有：什麼時候通知同區的店（不用通知是 null）
  final DateTime? notifyAt;

  /// 已解決、已過期：列表上收成一行
  bool get closed => solved || expired;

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
        removed: removed,
        photoCount: photoCount,
        comments: comments ?? this.comments,
        newComments: newComments,
        commentList: commentList ?? this.commentList,
        need: need,
        expired: (status ?? this.status) == 'solved' ? false : expired,
        edited: edited,
        rev: rev,
        pair: pair,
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
        removed: j['removed'] == true,
        photoCount: _int(j['photo_count']),
        comments: _int(j['comments']),
        newComments: _int(j['new_comments']),
        commentList: [
          for (final c in (j['comment_list'] as List? ?? const []))
            if (c is Map) CommunityComment.fromJson(c)
        ],
        need: CommunityNeed.fromJson(j['need']),
        expired: j['expired'] == true,
        edited: j['edited'] == true,
        rev: j['rev'] as String?,
        pair: CommunityPair.fromJson(j['thread']),
        notifyAt: j['notify_at'] is String ? DateTime.tryParse(j['notify_at'] as String)?.toLocal() : null,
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
  const CommunityStoreCard({required this.store, required this.blocked, this.pair, this.posts = const []});
  final CommunityStoreRef store;
  final bool blocked;
  final CommunityPair? pair;
  final List<CommunityPost> posts;

  static CommunityStoreCard fromJson(Map j) => CommunityStoreCard(
        // 營業時間和 IG 在外層（ops 0334）
        store: CommunityStoreRef.fromJson(j['store'] is Map ? {...j['store'] as Map, 'hours': j['hours'], 'ig': j['ig']} : null),
        blocked: j['blocked'] == true,
        pair: CommunityPair.fromJson(j['thread']),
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
    this.acceptedNew = false,
  });
  final String id;
  final String state;
  final CommunityStoreRef partner;
  final DateTime lastMessageAt;
  final int unread;

  /// 對方剛接受我的邀請，還沒打開過（ops 0359；[unread] 裡已經算一則）
  final bool acceptedNew;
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
      acceptedNew: j['accepted_new'] == true,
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

// 有協定、www 開頭或裸網域都算。整個詞必須是連結，避免誤判數量「2.5」或吃掉前後的說明。
final _communityLink = RegExp(
  r'^(?:https?://\S+|www\.\S+|(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+'
  r'(?:[a-z]{2,63}|xn--[a-z0-9-]{1,59})(?::[0-9]{1,5})?(?:[/?#]\S*)?)[.!?]*$',
  caseSensitive: false,
);
final _communityLinkSeparator = RegExp(r'[\s，、；。！？「」【】（）]+');

/// 發文合併標題和內容檢查，留言單獨檢查。
bool communityOnlyLink(String s) => s.split(_communityLinkSeparator).where((word) => word.isNotEmpty).every(_communityLink.hasMatch);

void _checkComment(String body) {
  if (body.isEmpty || body.length > 300) throw Exception('message: 留言要 1 到 300 個字');
  if (communityOnlyLink(body)) throw Exception('message: 只有網址不能留，請說明一下是什麼');
}

/// 發文的檢查，回每一欄的問題
const communityPostTemplates = {
  'help': '希望協助的事：\n區域：\n最晚回覆時間：',
  'collab': '活動時間：\n我們可以提供：\n想找的合作夥伴：',
  'used': '型號與尺寸：\n電壓與機況：\n可試機的區域：',
  'news': '想跟大家分享：\n適用的店型：',
};

/// [need]：徵求填了日期和時段，內容可以不寫（ops 0359）
Map<String, String> communityPostProblems({String? category, required String title, required String body, CommunityNeed? need}) {
  final out = <String, String>{};
  final t = title.trim(), b = body.trim();
  final optional = category == 'help' && (need?.enough ?? false);
  if (category == null || !communityCategories.containsKey(category)) out['category'] = '請選分類';
  if (t.isEmpty || t.length > 40) out['title'] = '標題要 1 到 40 個字';
  if ((b.isEmpty && !optional) || b.length > 500) {
    out['body'] = b.isEmpty && category == 'help' ? '寫一下要幫什麼忙；上面的日期和時段都填了，這裡可以空著' : '內容要 1 到 500 個字';
  }
  if (b.isNotEmpty &&
      communityPostTemplates.values.any((text) {
        final labels = text.split('\n').toSet();
        return b.split('\n').map((line) => line.trim()).every((line) => line.isEmpty || labels.contains(line));
      })) {
    out['body'] = '請先填寫範本內容';
  }
  if (!out.containsKey('body')) {
    // 範本填了一半：留下空的「區域：」這種行，貼出去會很像漏寫（12/20 實測）
    final labels = {for (final text in communityPostTemplates.values) ...text.split('\n')};
    final empty = b.split('\n').map((line) => line.trim()).where(labels.contains).firstOrNull;
    if (empty != null) out['body'] = '「${empty.replaceAll('：', '')}」還沒填，填好或刪掉這一行';
  }
  if (!out.containsKey('body') && !out.containsKey('title') && communityOnlyLink('$t $b')) out['body'] = '只有網址不能發，請說明一下是什麼';
  return out;
}

void _checkPost(String category, String title, String body, [CommunityNeed? need]) {
  final problems = communityPostProblems(category: category, title: title, body: body, need: need);
  if (problems.isNotEmpty) throw Exception('message: ${problems.values.first}');
}

/// 只有徵求能帶欄位；沒填的回 null
CommunityNeed? _checkNeed(String category, CommunityNeed? need, {DateTime? keep}) {
  if (need == null || need.isEmpty || category != 'help') return null;
  final problems = communityNeedProblems(need, keep: keep);
  if (problems.isNotEmpty) throw Exception('message: ${problems.values.first}');
  return need;
}

const communityPhotoLimit = 3;
const communityPhotoMaxBytes = 384 * 1024;

void _checkPhotos(List<Uint8List> photos) {
  if (photos.isEmpty || photos.length > communityPhotoLimit) throw Exception('message: 每篇可附 1 到 3 張照片');
  for (final bytes in photos) {
    if (bytes.length > communityPhotoMaxBytes) throw Exception('message: 每張照片最多 384 KB，請縮小再試');
    // 這裡只做快速格式檢查，尺寸及 JPEG 段落另由伺服器驗證。
    final n = bytes.length;
    if (n < 16 || bytes[0] != 0xff || bytes[1] != 0xd8 || bytes[n - 2] != 0xff || bytes[n - 1] != 0xd9) {
      throw Exception('message: 照片格式不符，請重新選擇照片');
    }
  }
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

/// 對話裡的日期分隔：今天、昨天，其他寫月日和星期
String communityDayLabel(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day), day = DateTime(t.year, t.month, t.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return '今天';
  if (diff == 1) return '昨天';
  const week = ['一', '二', '三', '四', '五', '六', '日'];
  final md = '${t.month}/${t.day}（${week[t.weekday - 1]}）';
  return t.year == n.year ? md : '${t.year}/$md';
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

/// 同區（跟資料庫 app.community_same_area 一樣）：都有縣市就要一樣；只寫區的舊名片比區
bool communitySameArea(String a, String b) {
  String normalize(String area) => area.replaceAll(RegExp(r'\s+'), '').replaceAll('臺', '台');
  final x = normalize(a), y = normalize(b);
  if (x.isEmpty || y.isEmpty) return false;
  if (x == y) return true;
  final full = RegExp(r'^(.+?[縣市])(.+[區鄉鎮市])$');
  final first = full.firstMatch(x), second = full.firstMatch(y);
  if (first != null && second != null) return false;
  return first?.group(2) == y || second?.group(2) == x;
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
  /// local：只看同區的店；q：搜尋標題、內容、店名（最多 30 字）
  Future<CommunityFeedPage> feed(String storeId,
      {String? category, DateTime? before, bool mine = false, bool local = false, String? q}) async {
    final query = (q ?? '').trim();
    // 同區、搜尋有用到才送：雲端還是舊版（0334 之前）時，一般動態照樣讀得到（Codex）
    final r = await _db.rpc('community_feed', params: {
      'p_store': storeId,
      'p_category': category,
      'p_before': before?.toUtc().toIso8601String(),
      'p_mine': mine,
      if (local) 'p_local': true,
      if (query.isNotEmpty) 'p_q': query,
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
          {required String category, required String title, required String body, required String clientId, CommunityNeed? need}) =>
      _create(storeId, category, title, body, clientId, null, need);

  Future<CommunityPost> createPhotoPost(
    String storeId, {
    required String category,
    required String title,
    required String body,
    required String clientId,
    required List<Uint8List> photos,
    CommunityNeed? need,
  }) {
    _checkPhotos(photos);
    return _create(storeId, category, title, body, clientId, photos, need);
  }

  // 有徵求欄位才用 0334 的新函式（照片、欄位和貼文同一筆，失敗整筆不算）；
  // 沒填欄位照舊用原本的兩支，雲端還沒更新時發文也不受影響（Codex）
  Future<CommunityPost> _create(
      String storeId, String category, String title, String body, String clientId, List<Uint8List>? photos, CommunityNeed? need) async {
    _checkPost(category, title, body, need);
    final n = _checkNeed(category, need);
    if (n == null) {
      final result = await _db.rpc(photos == null ? 'community_post_create' : 'community_post_create_photos', params: {
        'p_store': storeId,
        'p_category': category,
        'p_title': title.trim(),
        'p_body': body.trim(),
        'p_client_id': clientId,
        if (photos != null) 'p_photos': [for (final bytes in photos) base64Encode(bytes)],
      });
      return CommunityPost.fromJson(result as Map);
    }
    final result = await _db.rpc('community_post_create_more', params: {
      'p_store': storeId,
      'p_category': category,
      'p_title': title.trim(),
      'p_body': body.trim(),
      'p_client_id': clientId,
      'p_photos': photos == null ? null : [for (final bytes in photos) base64Encode(bytes)],
      'p_need': n.toJson(),
    });
    return CommunityPost.fromJson(result as Map);
  }

  /// 改本店的貼文（ops 0359）：標題、內容、徵求的欄位整組換掉；分類和照片不能改。
  /// 沒寫日期、放了 30 天收起來的徵求：原樣再存一次＝還在找，再放 30 天
  Future<CommunityPost> editPost(String storeId, CommunityPost post,
      {required String title, required String body, CommunityNeed? need}) async {
    _checkPost(post.category, title, body, need);
    final n = _checkNeed(post.category, need, keep: post.need?.on);
    return CommunityPost.fromJson(await _db.rpc('community_post_edit', params: {
      'p_store': storeId,
      'p_post': post.id,
      'p_title': title.trim(),
      'p_body': body.trim(),
      'p_need': n?.toJson(),
      'p_expect': post.rev,
    }) as Map);
  }

  /// 還沒看過的新留言、回覆，一篇一列（ops 0359）
  Future<List<CommunityUnseen>> unseen(String storeId) async {
    try {
      return [
        for (final x in (await _db.rpc('community_notices', params: {'p_store': storeId}) as List? ?? const []))
          if (x is Map) CommunityUnseen.fromJson(x),
      ];
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202') return const []; // 雲端還沒更新：訊息照樣看得到
      rethrow;
    }
  }

  Future<List<Uint8List>> postPhotos(String storeId, String postId) async {
    final raw = await _db.rpc('community_post_photos', params: {'p_store': storeId, 'p_post': postId});
    if (raw is! List || raw.length > communityPhotoLimit) throw Exception('message: 無法讀取照片，請稍後再試');
    final photos = <Uint8List>[];
    for (final item in raw) {
      if (item is! String || item.length > (communityPhotoMaxBytes ~/ 3) * 4) {
        throw Exception('message: 無法讀取照片，請稍後再試');
      }
      try {
        photos.add(base64Decode(item));
      } on FormatException {
        // 格式錯誤時，不把原始字串帶到畫面或紀錄中。
        throw Exception('message: 無法讀取照片，請稍後再試');
      }
    }
    if (photos.isNotEmpty) _checkPhotos(photos);
    return photos;
  }

  Future<CommunityPost> solvePost(String storeId, String postId, bool solved) async => CommunityPost.fromJson(
      await _db.rpc('community_post_solve', params: {'p_store': storeId, 'p_post': postId, 'p_solved': solved}) as Map);

  Future<void> deletePost(String storeId, String postId) async =>
      _db.rpc('community_post_delete', params: {'p_store': storeId, 'p_post': postId});

  Future<CommunityComment> addComment(String storeId, String postId, String body, String clientId, {String? replyTo}) async {
    final b = body.trim();
    _checkComment(b);
    final result = await _db.rpc('community_comment_add', params: {
      'p_store': storeId,
      'p_post': postId,
      'p_body': b,
      'p_client_id': clientId,
      if (replyTo != null) 'p_reply_to': replyTo,
    });
    return CommunityComment.fromJson(result as Map);
  }

  Future<void> deleteComment(String storeId, String commentId) async =>
      _db.rpc('community_comment_delete', params: {'p_store': storeId, 'p_comment': commentId});

  Future<CommunityStoreCard> storeCard(String storeId, String cid) async =>
      CommunityStoreCard.fromJson(await _db.rpc('community_store_card', params: {'p_store': storeId, 'p_cid': cid}) as Map);

  /// 名片的營業時間、IG（ops 0334）；空白＝清掉。
  /// expect：打開名片時看到的營業時間和 IG，別人先改過雲端就不存（40001 COMMUNITY_STALE）
  Future<CommunityCard?> saveCardMore(String storeId, {String? hours, String? ig, required (String?, String?) expect}) async {
    final p = communityCardMoreProblems(hours: hours, ig: ig);
    if (p.isNotEmpty) throw Exception('message: ${p.values.first}');
    return CommunityCard.fromJson(await _db.rpc('community_card_more_save', params: {
      'p_store': storeId,
      'p_hours': (hours ?? '').trim().isEmpty ? null : hours!.trim(),
      'p_ig': (ig ?? '').trim().isEmpty ? null : ig!.trim(),
      'p_expect': {'hours': expect.$1, 'ig': expect.$2},
    }));
  }

  /// 店家名錄（ops 0334）：同區的排前面；kind 類型、area 縣市或區（前綴）、q 店名或介紹（ops 0359，最多 30 字）
  Future<List<CommunityDirectoryEntry>> directory(String storeId, {String? kind, String? area, String? q}) async {
    final a = (area ?? '').trim(), query = (q ?? '').trim();
    final j = await _db.rpc('community_directory', params: {
      'p_store': storeId,
      'p_kind': kind,
      'p_area': a.isEmpty ? null : a,
      if (query.isNotEmpty) 'p_q': query,
    }) as Map;
    return [
      for (final x in (j['stores'] as List? ?? const []))
        if (x is Map) CommunityDirectoryEntry(CommunityStoreRef.fromJson(x), _int(x['posts_30d'])),
    ];
  }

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
  DemoCommunityApi(Membership m) : this.preview(m, Uri.base);

  // 僅示範版讀取網址情境。測試可傳入固定時間，驗證重建 API 和到期後的行為。
  DemoCommunityApi.preview(this.m, Uri uri, {DateTime Function()? now, this.samplePhoto})
      : _scenario = uri.queryParameters['cm'],
        _now = now ?? DateTime.now;

  final Membership m;
  // 由獨立示範入口提供，正式版與一般測試均不需要這份圖檔。
  final Uint8List? samplePhoto;
  final String? _scenario;
  final DateTime Function() _now;
  static final _pendingRules = <String>{};
  static final _suspensions = <String, DateTime>{};

  DateTime? _suspendedUntil(String storeId) {
    final until = _suspensions[storeId];
    return until != null && until.isAfter(_now()) ? until : null;
  }

  static final _cards = <String, CommunityCard>{};
  static final _delegates = <String, Set<String>>{};
  static const rulesVersion = communityRulesVersion;
  static final _push = <String, bool>{};
  static const _demoManagers = [('demo-mgr-1', '店長小美'), ('demo-mgr-2', '店長阿明')];
  // 示範版登入成店長時，算成名單上的第一位店長
  static const _meAsManager = 'demo-mgr-1';

  String? _role(String storeId) {
    if (storeId != m.storeId) return null;
    if (m.role == Role.owner) return 'owner';
    if (m.role == Role.manager && (_delegates[m.storeId]?.contains(_meAsManager) ?? false)) return 'delegate';
    return null;
  }

  @override
  Future<CommunityStatus> status(String storeId) async {
    final role = _role(storeId);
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
      rulesOk: !_pendingRules.contains(storeId),
      suspendedUntil: card == null ? null : _suspendedUntil(storeId),
      pushAvailable: true,
      pushOn: _push[m.storeId] ?? false,
      areas: card != null
          ? const {}
          : {for (final a in {for (final s in _others.values) s.area}) a: _others.values.where((s) => s.area == a).length},
      address: card == null && role == 'owner' ? '台北市大同區示範路 8 號' : null,
    );
  }

  @override
  Future<void> acceptRules(String storeId, String rulesVersion) async {
    if (_role(storeId) != 'owner') throw Exception('message: 只有老闆可以同意商圈規範');
    _gate(storeId);
    if (rulesVersion != DemoCommunityApi.rulesVersion) throw Exception('message: 規範又更新了，請重新整理再看一次');
    _pendingRules.remove(storeId);
  }

  @override
  Future<void> setPush(bool on) async => _push[m.storeId] = on;

  void _check(String name, String area, String kind, String? intro) {
    final p = communityCardProblems(name: name, area: area, kind: kind, intro: intro);
    if (p.isNotEmpty) throw Exception('message: ${p.values.first}');
  }

  @override
  Future<void> join(String storeId,
      {required String name, required String area, required String kind, String? intro, required String rulesVersion}) async {
    if (_role(storeId) != 'owner') throw Exception('message: 沒有權限');
    if (_cards.containsKey(storeId)) throw Exception('message: 這家店已經加入商圈了');
    if (rulesVersion != DemoCommunityApi.rulesVersion) throw Exception('message: 商圈規範已更新，請重新閱讀後再加入');
    _check(name, area, kind, intro);
    final i = (intro ?? '').trim();
    _cards[storeId] = CommunityCard(name: name.trim(), area: area.trim(), kind: kind, intro: i.isEmpty ? null : i, cid: 'me-$storeId');
    // 僅第一次加入時模擬規範更新或平台暫停。重開畫面或重新加入都不重設到期日。
    if (!_posts.containsKey(storeId)) {
      if (_scenario == 'rules') _pendingRules.add(storeId);
      if (_scenario == 'stop') _suspensions[storeId] = _now().add(const Duration(days: 7));
    }
    _seed(storeId);
  }

  @override
  Future<void> saveCard(String storeId, {required String name, required String area, required String kind, String? intro}) async {
    if (_role(storeId) == null) throw Exception('message: 沒有權限');
    if (!_cards.containsKey(storeId)) throw Exception('message: 這家店還沒加入商圈');
    _check(name, area, kind, intro);
    final i = (intro ?? '').trim(), old = _cards[storeId]!;
    _cards[storeId] = CommunityCard(
        name: name.trim(), area: area.trim(), kind: kind, intro: i.isEmpty ? null : i, cid: 'me-$storeId', hours: old.hours, ig: old.ig);
  }

  @override
  Future<CommunityCard?> saveCardMore(String storeId, {String? hours, String? ig, required (String?, String?) expect}) async {
    if (_role(storeId) == null) throw Exception('message: 沒有權限');
    final c = _cards[storeId];
    if (c == null) throw Exception('message: 這家店還沒加入商圈');
    if (c.hours != expect.$1 || c.ig != expect.$2) throw Exception('message: 名片剛剛被別人改過，請重新打開再改');
    final p = communityCardMoreProblems(hours: hours, ig: ig);
    if (p.isNotEmpty) throw Exception('message: ${p.values.first}');
    final h = (hours ?? '').trim(), i = (ig ?? '').trim().replaceFirst(RegExp('^@'), '');
    return _cards[storeId] = c.copyWith(hours: h.isEmpty ? null : h, ig: i.isEmpty ? null : i);
  }

  @override
  Future<List<CommunityDirectoryEntry>> directory(String storeId, {String? kind, String? area, String? q}) async {
    _gate(storeId);
    final query = (q ?? '').trim().toLowerCase();
    if (query.length > 30) throw Exception('message: 搜尋最多 30 個字');
    final myArea = _cards[storeId]!.area;
    final a = (area ?? '').replaceAll(RegExp(r'\s+'), '').replaceAll('臺', '台');
    final since = _now().subtract(const Duration(days: 30));
    final out = [
      for (final s in _others.values)
        if (!_isBlocked(storeId, s.cid!) &&
            (kind == null || s.kind == kind) &&
            (query.isEmpty || '${s.name} ${s.intro ?? ''}'.toLowerCase().contains(query)) &&
            (a.isEmpty || s.area.replaceAll('臺', '台').startsWith(a) || communitySameArea(s.area, a)))
          CommunityDirectoryEntry(s, _posts[storeId]!.where((p) => p.by == s.cid && _visible(storeId, p) && p.at.isAfter(since)).length),
    ];
    int near(CommunityDirectoryEntry e) => communitySameArea(e.store.area, myArea) ? 1 : 0;
    DateTime last(CommunityDirectoryEntry e) => _posts[storeId]!
        .where((p) => p.by == e.store.cid && _visible(storeId, p))
        .fold(DateTime(2000), (t, p) => p.at.isAfter(t) ? p.at : t);
    return out
      ..sort((x, y) {
        final n = near(y) - near(x);
        if (n != 0) return n;
        final l = last(y).compareTo(last(x));
        return l != 0 ? l : x.store.name.compareTo(y.store.name);
      });
  }

  @override
  Future<void> leave(String storeId) async {
    if (_role(storeId) != 'owner') throw Exception('message: 沒有權限');
    _gate(storeId);
    _cards.remove(storeId);
    _pendingRules.remove(storeId);
    _clientIds.remove(storeId);
    // 退圈前的公開內容不能在換名片重新加入後復活。保留原時間供發文限額計算。
    for (final p in _posts[storeId]!) {
      if (p.by == 'me') p.delete();
      for (final c in p.comments) {
        if (c.by == 'me') c.deleted = true;
      }
    }
  }

  @override
  Future<void> setDelegate(String storeId, String userId, bool on) async {
    if (_role(storeId) != 'owner') throw Exception('message: 沒有權限');
    final set = _delegates.putIfAbsent(storeId, () => <String>{});
    on ? set.add(userId) : set.remove(userId);
  }

  // ---------------- 第 2 階段（示範版）：假的店家、貼文、對話，只放在記憶體 ----------------
  static const _others = <String, CommunityStoreRef>{
    'demo-mumian':
        CommunityStoreRef(cid: 'demo-mumian', name: '木棉小館', area: '台北市中山區', kind: 'restaurant', intro: '巷子裡的家常菜', hours: '11:30–21:00，週一休'),
    'demo-riverside': CommunityStoreRef(
        cid: 'demo-riverside',
        name: '河岸麵包坊',
        area: '台北市大同區',
        kind: 'bakery',
        intro: '每天早上七點出爐',
        hours: '07:00–19:00',
        ig: 'riverside.bakery'),
    'demo-night': CommunityStoreRef(cid: 'demo-night', name: '晚安滷味', area: '台北市萬華區', kind: 'other', intro: '開到凌晨兩點'),
    'demo-corner': CommunityStoreRef(cid: 'demo-corner', name: '轉角咖啡', area: '台北市大同區', kind: 'cafe'),
    'demo-tea': CommunityStoreRef(cid: 'demo-tea', name: '青田茶屋', area: '台北市大安區', kind: 'cafe'),
    'demo-egg': CommunityStoreRef(
        cid: 'demo-egg', name: '日出蛋餅', area: '台北市大同區', kind: 'breakfast', intro: '早上六點就開門，下午座位可以借', hours: '06:00–13:00'),
    'demo-slow': CommunityStoreRef(cid: 'demo-slow', name: '慢半拍茶飲', area: '台北市中山區', kind: 'drink', intro: '現煮茶、手作糖漿'),
  };
  static final _posts = <String, List<_DemoPost>>{};
  static final _threads = <String, List<_DemoThread>>{};
  static final _blocked = <String, Set<String>>{};
  static final _clientIds = <String, Map<String, Object>>{};
  static int _seq = 0;
  static String _id() => 'demo-${++_seq}';

  void _seed(String storeId) {
    if (_posts.containsKey(storeId)) return;
    final now = _now();
    final myComment = _id();
    _posts[storeId] = [
      _DemoPost(
          _id(), 'demo-mumian', 'help', '週六晚上缺一位內場，有人可以支援嗎', '會切菜和備料就可以。我們在中山區，捷運站走路 3 分鐘。', now.subtract(const Duration(minutes: 20)),
          need: CommunityNeed(
              on: DateTime(now.year, now.month, now.day).add(Duration(days: (DateTime.saturday - now.weekday) % 7)),
              time: '18:00–23:00',
              people: 1,
              pay: '時薪 220'),
          comments: [
            _DemoComment(_id(), 'demo-night', '我們有一位兼職週六沒排班，可以幫你問問看。', now.subtract(const Duration(minutes: 10))),
            _DemoComment(_id(), 'demo-riverside', '我們週六也很缺人，等你找到經驗分享一下。', now.subtract(const Duration(minutes: 5))),
          ]),
      _DemoPost(_id(), 'demo-riverside', 'collab', '想找附近的咖啡店一起做聖誕套餐', '我們出可頌和司康，想找能出飲料的店，一起在兩邊店裡賣。',
          now.subtract(samplePhoto == null ? const Duration(hours: 2) : const Duration(minutes: 12)), photos: [
        if (samplePhoto != null) Uint8List.fromList(samplePhoto!)
      ], comments: [
        _DemoComment(
            _id(), 'demo-tea', '我們有興趣，晚點私訊你。', now.subtract(samplePhoto == null ? const Duration(hours: 1) : const Duration(minutes: 4))),
        _DemoComment(myComment, 'me', '我們可以出兩款熱飲，想先試吃看看。',
            now.subtract(samplePhoto == null ? const Duration(minutes: 50) : const Duration(minutes: 3))),
        _DemoComment(_id(), 'demo-riverside', '太好了，下週二下午方便過來試吃嗎？',
            now.subtract(samplePhoto == null ? const Duration(minutes: 35) : const Duration(minutes: 2)),
            replyTo: myComment, replyUnseen: true),
      ]),
      // 本店發的，有一則還沒看過的新留言
      _DemoPost(_id(), 'me', 'used', '讓出一台義式磨豆機', '用了兩年，功能正常，因為換機所以讓出。可以來店裡試磨。', now.subtract(const Duration(hours: 26)), comments: [
        _DemoComment(_id(), 'demo-corner', '還在嗎？想約個時間看機器。', now.subtract(const Duration(minutes: 40))),
      ]),
      _DemoPost(_id(), 'demo-night', 'used', '收一台二手製冰機', '一天大概要 60 公斤，有要換的店家可以留言。', now.subtract(const Duration(days: 1, hours: 2)),
          status: 'solved'),
      _DemoPost(_id(), 'demo-tea', 'news', '冬季限定的桂花烏龍上了', '這週末前來店裡的同業，報掌燈商圈送一杯試喝。', now.subtract(const Duration(days: 2))),
      _DemoPost(_id(), 'demo-corner', 'help', '週日早上缺一位吧台', '會基本手沖就可以。', now.subtract(const Duration(days: 4)),
          need:
              CommunityNeed(on: DateTime(now.year, now.month, now.day).subtract(const Duration(days: 2)), time: '08:00–12:00', people: 1)),
    ];
    // 晚安滷味的對話超過一頁，從手機往上翻可看見最早的邀請。
    const history = [
      ('看到你們在找製冰機，還需要嗎？', '還需要，請問機器有多寬？'),
      ('寬六十公分。', '深度呢？'),
      ('五十五公分。', '是氣冷的嗎？'),
      ('對，兩側要留散熱空間。', '了解，有附濾水器嗎？'),
      ('濾水器要自己準備。', '沒問題，我們有。'),
      ('你們需要什麼冰？', '做冷飲的方冰。'),
      ('可以先來試冰。', '什麼時間方便？'),
      ('下午可以。', '三點好嗎？'),
      ('好，我們先開機。', '謝謝！'),
      ('過來前再跟我說一聲。', '沒問題。'),
      ('找到原廠排水管了，也會附上。', '太好了。'),
      ('要先留一些冰塊嗎？', '好，我們會帶保冷袋。'),
      ('到附近了嗎？', '再五分鐘。'),
      ('門口見。', '看到你們了。'),
      ('機器合用嗎？', '很適合，想約時間搬。'),
      ('平日下午都可以。', '週三好嗎？'),
      ('可以，兩點前都在。', '那我們一點半到。'),
      ('記得帶推車。', '已經借到了。'),
      ('前一天會先排空水。', '謝謝！'),
      ('需要幫忙包裝嗎？', '我們會自備保護墊。'),
      ('好，側門會先清空。', '太好了。'),
      ('說明書會放在旁邊。', '收到。'),
      ('清潔保養的部分也有附圖。', '這樣就方便多了。'),
      ('要再附一把冰鏟嗎？', '好啊，謝謝。'),
      ('還有其他需求嗎？', '想問一下附近好停車嗎？'),
      ('側門可以臨停搬貨。', '好，我們會先把推車準備好。'),
      ('到的時候再傳個訊息。', '沒問題，週三見！'),
    ];
    final start = now.subtract(const Duration(days: 1));
    final declined = now.subtract(const Duration(days: 3));
    final left = now.subtract(const Duration(days: 5));
    final expired = now.subtract(const Duration(days: 9));
    _threads[storeId] = [
      _DemoThread(_id(), 'demo-riverside', 'invited_in', start, [_DemoMsg(++_seq, '我們想一起做聖誕套餐，方便聊聊嗎？', false, start)]),
      _DemoThread(
          _id(),
          'demo-night',
          'accepted',
          start,
          [
            for (final (i, pair) in history.indexed) ...[
              _DemoMsg(++_seq, pair.$1, true, start.add(Duration(minutes: i * 45))),
              _DemoMsg(++_seq, pair.$2, false, start.add(Duration(minutes: i * 45 + 5))),
            ],
            _DemoMsg(++_seq, '另外，徵求文已經改成已解決了，謝謝你們！', false, now.subtract(const Duration(minutes: 25))),
          ],
          unread: 1,
          postId: _posts[storeId]!.firstWhere((p) => p.by == 'demo-night').id),
      _DemoThread(_id(), 'demo-corner', 'declined', declined, [_DemoMsg(++_seq, '有興趣一起辦週末市集嗎？', true, declined)],
          answeredAt: now.subtract(const Duration(days: 2))),
      // 對方剛接受本店的邀請，還沒打開過（ops 0359）
      _DemoThread(_id(), 'demo-egg', 'accepted', now.subtract(const Duration(hours: 6)),
          [_DemoMsg(++_seq, '你們下午不開店，座位可以借我們辦手沖課嗎？', true, now.subtract(const Duration(hours: 6)))],
          answeredAt: now.subtract(const Duration(minutes: 30)), acceptUnseen: true),
      // 已退出的店不在名片清單，仍保留對話記錄。
      _DemoThread(_id(), 'demo-left', 'accepted', left, [
        _DemoMsg(++_seq, '謝謝上次推薦的烘豆師。', true, left),
        _DemoMsg(++_seq, '不客氣，很高興有幫上忙！', false, left.add(const Duration(minutes: 10))),
      ]),
      _DemoThread(_id(), 'demo-tea', 'expired', expired, [_DemoMsg(++_seq, '想問你們的茶葉是跟哪家進的？', true, expired)]),
    ];
  }

  void _gate(String storeId) {
    if (_role(storeId) == null) throw Exception('message: 只有老闆和授權的店長可以用商圈');
    if (!_cards.containsKey(storeId)) throw Exception('message: 這家店還沒加入商圈');
    _seed(storeId);
  }

  // 與 0320 相同，唯讀期間仍能瀏覽、檢舉和封鎖。
  void _requireWrite(String storeId) {
    _gate(storeId);
    if (_suspendedUntil(storeId) != null) throw Exception('message: 平台暫停本店在商圈發言，這段時間只能瀏覽');
    if (_pendingRules.contains(storeId)) throw Exception('message: 商圈使用規範更新了，請老闆同意新版後再發言');
  }

  CommunityStoreRef _ref(String storeId, String key) => key == 'me' ? _myRef(storeId) : (_others[key] ?? CommunityStoreRef.gone);

  CommunityStoreRef _myRef(String storeId) {
    final c = _cards[storeId]!;
    return CommunityStoreRef(cid: c.cid, name: c.name, area: c.area, kind: c.kind, intro: c.intro);
  }

  bool _visible(String storeId, _DemoPost p) => !p.deleted && (p.by == 'me' || (!p.hidden && !_isBlocked(storeId, p.by)));

  // 沒看過的留言：本店貼文下別家店的新留言；別家店回覆本店的留言（跟資料庫 app.community_comment_notices 一樣）
  bool _unseenOf(String storeId, _DemoPost p, _DemoComment c) =>
      c.by != 'me' &&
      !c.deleted &&
      !_isBlocked(storeId, c.by) &&
      (p.by == 'me' ? c.at.isAfter(p.seenAt) : c.replyUnseen && p.comments.any((r) => r.id == c.replyTo && !r.deleted));

  void _seen(_DemoPost p) {
    p.seenAt = _now();
    for (final c in p.comments) {
      c.replyUnseen = false;
    }
  }

  CommunityPair? _pair(String storeId, String cid) {
    final t = _threads[storeId]!.where((t) => t.partner == cid).lastOrNull;
    if (t == null) return null;
    final again = t.outgoing && t.state == 'declined' ? t.answeredAt!.add(const Duration(days: 30)) : null;
    return CommunityPair(threadId: t.id, state: _state(storeId, t), againAt: again != null && again.isAfter(_now()) ? again : null);
  }

  bool _expired(_DemoPost p) =>
      p.status == 'open' &&
      (p.need?.on != null
          ? p.need!.on!.isBefore(_today())
          : p.category == 'help' &&
              [p.at, p.editedAt, p.renewedAt].whereType<DateTime>().every((t) => t.isBefore(_now().subtract(const Duration(days: 30)))));

  CommunityPost _post(String storeId, _DemoPost p, {bool withComments = false, DateTime? notifyAt}) {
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
      hidden: p.hidden,
      photoCount: p.photos.length,
      comments: cs.length,
      newComments: p.by == 'me' ? cs.where((c) => _unseenOf(storeId, p, c)).length : 0,
      commentList: withComments ? [for (final c in cs) _comment(storeId, c, cs, isNew: _unseenOf(storeId, p, c))] : const [],
      need: p.need,
      expired: _expired(p),
      edited: p.editedAt != null,
      rev: p.by == 'me' ? '${p.rev}' : null,
      pair: withComments && p.by != 'me' ? _pair(storeId, p.by) : null,
      notifyAt: notifyAt,
    );
  }

  DateTime _today() {
    final n = _now();
    return DateTime(n.year, n.month, n.day);
  }

  CommunityComment _comment(String storeId, _DemoComment c, List<_DemoComment> visible, {bool isNew = false}) {
    final r = c.replyTo == null ? null : visible.where((x) => x.id == c.replyTo).firstOrNull;
    return CommunityComment(
        id: c.id,
        body: c.body,
        createdAt: c.at,
        mine: c.by == 'me',
        store: _ref(storeId, c.by),
        replyToId: r?.id,
        replyToStore: r == null ? null : _ref(storeId, r.by),
        isNew: isNew);
  }

  CommunityUnread _unread(String storeId) {
    _seed(storeId);
    final ts = _threads[storeId] ?? const <_DemoThread>[];
    int count(bool mine) => _posts[storeId]!
        .where((p) => (p.by == 'me') == mine && _visible(storeId, p))
        .fold(0, (a, p) => a + p.comments.where((c) => _unseenOf(storeId, p, c)).length);
    return CommunityUnread(
      invites: ts.where((t) => _state(storeId, t) == 'invited_in').length,
      messages: ts.where((t) => _state(storeId, t) == 'accepted').fold(0, (a, t) => a + t.waiting),
      comments: count(true),
      replies: count(false),
    );
  }

  @override
  Future<List<CommunityUnseen>> unseen(String storeId) async {
    _gate(storeId);
    final out = <CommunityUnseen>[];
    for (final p in _posts[storeId]!) {
      if (!_visible(storeId, p)) continue;
      final news = [
        for (final c in p.comments)
          if (_unseenOf(storeId, p, c)) c
      ];
      if (news.isEmpty) continue;
      out.add(CommunityUnseen(
          postId: p.id,
          postTitle: p.title,
          reply: p.by != 'me',
          count: news.length,
          at: news.last.at,
          store: _ref(storeId, news.last.by),
          body: news.last.body));
    }
    return out..sort((a, b) => b.at.compareTo(a.at));
  }

  bool _isBlocked(String storeId, String cid) => _blocked[storeId]?.contains(cid) ?? false;

  /// 同一個送出代號重送：回上次的結果
  T _once<T>(String clientId, T Function() make) {
    final previous = _clientIds.putIfAbsent(m.storeId, () => <String, Object>{});
    final prev = previous[clientId];
    if (prev is T) return prev;
    final v = make();
    previous[clientId] = v as Object;
    return v;
  }

  @override
  Future<CommunityFeedPage> feed(String storeId,
      {String? category, DateTime? before, bool mine = false, bool local = false, String? q}) async {
    _gate(storeId);
    final query = (q ?? '').trim().toLowerCase();
    if (query.length > 30) throw Exception('message: 搜尋最多 30 個字');
    final myArea = _cards[storeId]!.area;
    final list = [
      for (final p in _posts[storeId]!)
        if (_visible(storeId, p) &&
            (category == null || p.category == category) &&
            (!mine || p.by == 'me') &&
            (!local || communitySameArea(_ref(storeId, p.by).area, myArea)) &&
            (query.isEmpty || '${p.title} ${p.body}\n${_ref(storeId, p.by).name}'.toLowerCase().contains(query)))
          p,
    ]..sort((a, b) => b.at.compareTo(a.at));
    final out = [for (final p in list) _post(storeId, p)];
    if (mine) list.forEach(_seen);
    return CommunityFeedPage(out, false);
  }

  @override
  Future<CommunityPost> post(String storeId, String postId) async {
    _gate(storeId);
    final p = _posts[storeId]!.where((x) => x.id == postId && _visible(storeId, x)).firstOrNull;
    if (p == null) throw Exception('message: 這篇貼文已經看不到了');
    final out = _post(storeId, p, withComments: true);
    _seen(p); // 看過就消（ops 0359）
    return out;
  }

  @override
  Future<CommunityPost> createPost(String storeId,
          {required String category, required String title, required String body, required String clientId, CommunityNeed? need}) =>
      _createPost(storeId, category, title, body, clientId, need: need);

  @override
  Future<CommunityPost> createPhotoPost(
    String storeId, {
    required String category,
    required String title,
    required String body,
    required String clientId,
    required List<Uint8List> photos,
    CommunityNeed? need,
  }) =>
      _createPost(storeId, category, title, body, clientId, photos: photos, need: need);

  Future<CommunityPost> _createPost(String storeId, String category, String title, String body, String clientId,
      {List<Uint8List>? photos, CommunityNeed? need}) async {
    _requireWrite(storeId);
    _checkPost(category, title, body, need);
    if (photos != null) _checkPhotos(photos);
    final n = _checkNeed(category, need);
    return _once(clientId, () {
      // 刪掉的不算進 5 篇；連刪掉的一起最多 10 篇（跟資料庫 app.community_limit 一樣）
      final today = _posts[storeId]!.where((p) => p.by == 'me' && _now().difference(p.at).inHours < 24);
      if (today.where((p) => !p.deleted).length >= 5) throw Exception('message: 一家店一天最多發 5 篇，明天再發');
      if (today.length >= 10) throw Exception('message: 今天發了又刪太多次，明天再發');
      final p = _DemoPost(_id(), 'me', category, title.trim(), body.trim(), _now(), need: n, photos: [
        if (photos != null)
          for (final bytes in photos) Uint8List.fromList(bytes)
      ]);
      _posts[storeId]!.add(p);
      return _post(storeId, p, notifyAt: _urgent(storeId, p));
    });
  }

  /// 三天內要用人：什麼時候通知同區（示範版不會真的通知）。一家店 24 小時一次；晚上 11 點到早上 8 點等到 8 點
  DateTime? _urgent(String storeId, _DemoPost p) {
    final now = _now();
    if (p.category != 'help' || p.urgentAt != null || !(p.need?.urgent(today: now) ?? false)) return null;
    if (_posts[storeId]!.any((x) => x.by == 'me' && x.urgentAt != null && now.difference(x.urgentAt!).inHours < 24)) return null;
    p.urgentAt = now;
    if (now.hour >= 8 && now.hour < 23) return now;
    return DateTime(now.year, now.month, now.day + (now.hour >= 23 ? 1 : 0), 8);
  }

  @override
  Future<CommunityPost> editPost(String storeId, CommunityPost post,
      {required String title, required String body, CommunityNeed? need}) async {
    _requireWrite(storeId);
    final p = _mine(storeId, post.id);
    if (p.hidden) throw Exception('message: 這篇正在等平台處理，暫時不能改');
    if (post.rev != null && post.rev != '${p.rev}') throw Exception('message: 這篇剛剛有人改過，請重新打開再改');
    _checkPost(p.category, title, body, need);
    final n = _checkNeed(p.category, need, keep: p.need?.on);
    final same = p.title == title.trim() && p.body == body.trim() && (n == null ? p.need == null : n.same(p.need));
    if (same && !_expired(p)) return _post(storeId, p);
    if (same) {
      p.renewedAt = _now(); // 只是再放 30 天，內容沒改，不標「改過」
    } else {
      p.editedAt = _now();
    }
    p
      ..title = title.trim()
      ..body = body.trim()
      ..need = n
      ..rev += 1;
    return _post(storeId, p, notifyAt: _urgent(storeId, p));
  }

  @override
  Future<List<Uint8List>> postPhotos(String storeId, String postId) async {
    _gate(storeId);
    final p = _posts[storeId]!.where((x) => x.id == postId && !x.hidden && _visible(storeId, x)).firstOrNull;
    if (p == null) throw Exception('message: 這篇貼文已經看不到了');
    return [for (final bytes in p.photos) Uint8List.fromList(bytes)];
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
    p.rev += 1;
    return _post(storeId, p);
  }

  @override
  Future<void> deletePost(String storeId, String postId) async {
    _gate(storeId);
    _mine(storeId, postId).delete();
  }

  @override
  Future<CommunityComment> addComment(String storeId, String postId, String body, String clientId, {String? replyTo}) async {
    _requireWrite(storeId);
    final b = body.trim();
    _checkComment(b);
    final p = _posts[storeId]!.where((x) => x.id == postId && _visible(storeId, x)).firstOrNull;
    if (p == null) throw Exception('message: 這篇貼文已經看不到了');
    final visible = [
      for (final c in p.comments)
        if (!c.deleted && !_isBlocked(storeId, c.by)) c
    ];
    if (replyTo != null && !visible.any((c) => c.id == replyTo)) throw Exception('message: 要回覆的留言已經看不到了');
    return _once(clientId, () {
      final c = _DemoComment(_id(), 'me', b, _now(), replyTo: replyTo);
      p.comments.add(c);
      return _comment(storeId, c, [...visible, c]);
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
    return CommunityStoreCard(
      store: s,
      blocked: _isBlocked(storeId, cid),
      pair: _pair(storeId, cid),
      posts: [
        for (final p in _posts[storeId]!)
          if (p.by == cid && _visible(storeId, p)) _post(storeId, p)
      ],
    );
  }

  // 封鎖是暫時的顯示狀態，解除時要回到原對話，邀請期限仍照常計算。
  String _state(String storeId, _DemoThread t) {
    if (t.pending && t.at.isBefore(_now().subtract(const Duration(days: 7)))) return 'expired';
    if (t.state == 'declined' || t.state == 'expired') return t.state;
    if (!_others.containsKey(t.partner) || _isBlocked(storeId, t.partner)) return 'closed';
    return t.state;
  }

  bool _hiddenInvite(String storeId, _DemoThread t) => t.state == 'invited_in' && _isBlocked(storeId, t.partner);

  CommunityThread _thread(String storeId, _DemoThread t) {
    final state = _state(storeId, t);
    final post = t.postId == null ? null : _posts[storeId]!.where((p) => p.id == t.postId && _visible(storeId, p)).firstOrNull;
    return CommunityThread(
      id: t.id,
      state: state,
      partner: _isBlocked(storeId, t.partner) ? const CommunityStoreRef(name: '無法聯絡的店家') : _others[t.partner] ?? CommunityStoreRef.gone,
      // 剛接受的邀請排到最上面（跟資料庫一樣）
      lastMessageAt: t.state == 'accepted' && (t.answeredAt?.isAfter(t.msgs.last.at) ?? false) ? t.answeredAt! : t.msgs.last.at,
      unread: state == 'accepted' ? t.waiting : 0,
      acceptedNew: state == 'accepted' && t.acceptUnseen,
      lastBody: String.fromCharCodes(t.msgs.last.body.runes.take(60)),
      lastMine: t.msgs.last.mine,
      postId: post?.id,
      postTitle: post?.title,
    );
  }

  // 邀請與一般訊息共用送出代號。重送只回原訊息或對話的最新狀態。
  (_DemoThread, _DemoMsg)? _sent(String storeId, String clientId) {
    for (final t in _threads[storeId]!) {
      final msg = t.msgs.where((m) => m.clientId == clientId).firstOrNull;
      if (msg != null) return (t, msg);
    }
    return null;
  }

  @override
  Future<CommunityThread> invite(String storeId, String cid, String body, String clientId, {String? postId}) async {
    _requireWrite(storeId);
    final b = body.trim();
    final sent = _sent(storeId, clientId);
    if (sent != null) {
      final (t, msg) = sent;
      if (t.outgoing && t.partner == cid && msg.body == b) return _thread(storeId, t);
      throw Exception('message: 這一筆已經送出過了');
    }
    if (b.isEmpty || b.runes.length > 200) throw Exception('message: 邀請的話要 1 到 200 個字');
    if (!_others.containsKey(cid)) throw Exception('message: 這家店已經不在商圈了');
    if (_isBlocked(storeId, cid)) throw Exception('message: 你封鎖了這家店，先到本店解除封鎖');
    if (postId != null && !_posts[storeId]!.any((p) => p.id == postId && p.by == cid && _visible(storeId, p))) {
      throw Exception('message: 這篇貼文已經看不到了');
    }
    final now = _now();
    final threads = _threads[storeId]!;
    final pair = threads.where((t) => t.partner == cid);
    for (final t in pair) {
      if (t.pending && _state(storeId, t) == 'expired') t.state = 'expired';
    }
    final live = pair.where((t) => t.state == 'accepted' || t.pending).firstOrNull;
    if (live != null) {
      throw Exception(live.state == 'accepted'
          ? 'message: 你們已經在對話了，到訊息找這家店'
          : live.state == 'invited_out'
              ? 'message: 已經邀請過了，等對方回覆'
              : 'message: 對方已經邀請你了，到訊息回覆');
    }
    // 只限制被婉拒的發起店，另一方仍可主動發起新邀請。
    if (pair.any((t) => t.outgoing && t.state == 'declined' && t.answeredAt!.isAfter(now.subtract(const Duration(days: 30))))) {
      throw Exception('message: 對方婉拒了上次的邀請，30 天內不能再邀');
    }
    if (threads.where((t) => t.outgoing && t.at.isAfter(now.subtract(const Duration(hours: 24)))).length >= 10) {
      throw Exception('message: 一家店一天最多邀請 10 家，明天再邀');
    }
    final t = _DemoThread(_id(), cid, 'invited_out', now, [_DemoMsg(++_seq, b, true, now, clientId: clientId)], postId: postId);
    threads.add(t);
    return _thread(storeId, t);
  }

  @override
  Future<CommunityThread> answerInvite(String storeId, String threadId, bool accept) async {
    _gate(storeId);
    final t = _threads[storeId]!.where((t) => t.id == threadId && _state(storeId, t) == 'invited_in').firstOrNull;
    if (t == null) throw Exception('message: 這個邀請已經不能回覆了');
    t.state = accept ? 'accepted' : 'declined';
    t.answeredAt = _now();
    t.unread = 0;
    return _thread(storeId, t);
  }

  @override
  Future<List<CommunityThread>> inbox(String storeId) async {
    _gate(storeId);
    final now = _now();
    final ts = <CommunityThread>[];
    for (final t in _threads[storeId]!) {
      if (_hiddenInvite(storeId, t)) continue;
      if ((t.state == 'expired' || t.state == 'declined') && t.at.isBefore(now.subtract(const Duration(days: 30)))) continue;
      if (t.pending && t.at.isBefore(now.subtract(const Duration(days: 37)))) continue;
      ts.add(_thread(storeId, t));
    }
    return ts..sort((a, b) => b.lastMessageAt.compareTo(a.lastMessageAt));
  }

  @override
  Future<CommunityConversation> messages(String storeId, String threadId, {int? before}) async {
    _gate(storeId);
    final t = _threads[storeId]!.where((t) => t.id == threadId).firstOrNull;
    if (t == null || _hiddenInvite(storeId, t)) throw Exception('message: 找不到這個對話');
    final page = t.msgs.reversed.where((m) => before == null || m.id < before).take(51).toList();
    if (before == null) {
      t.unread = 0;
      t.acceptUnseen = false;
    }
    return CommunityConversation(
      _thread(storeId, t),
      [for (final m in page.take(50).toList().reversed) m.toMessage()],
      page.length > 50,
    );
  }

  @override
  Future<CommunityMessage> send(String storeId, String threadId, String body, String clientId) async {
    _requireWrite(storeId);
    final b = body.trim();
    final sent = _sent(storeId, clientId);
    if (sent != null) {
      final (t, msg) = sent;
      if (t.id == threadId && msg.body == b) return msg.toMessage();
      throw Exception('message: 這一筆已經送出過了');
    }
    final t = _threads[storeId]!.where((t) => t.id == threadId).firstOrNull;
    if (t == null) throw Exception('message: 找不到這個對話');
    final state = _state(storeId, t);
    if (state == 'invited_out') throw Exception('message: 對方接受邀請之後才能再傳');
    if (state == 'invited_in') throw Exception('message: 先接受邀請才能回覆');
    if (state != 'accepted') throw Exception('message: 這個對話已經不能傳訊息了');
    if (b.isEmpty || b.runes.length > 1000) throw Exception('message: 訊息要 1 到 1000 個字');
    final now = _now();
    if (t.msgs.where((msg) => msg.mine && msg.at.isAfter(now.subtract(const Duration(minutes: 1)))).length >= 20) {
      throw Exception('message: 傳太快了，等一下再傳');
    }
    final msg = _DemoMsg(++_seq, b, true, now, clientId: clientId);
    t.msgs.add(msg);
    t.unread = 0;
    t.acceptUnseen = false;
    return msg.toMessage();
  }

  @override
  Future<void> block(String storeId, String cid, bool on) async {
    _gate(storeId);
    if (!_others.containsKey(cid)) throw Exception('message: 找不到這家店');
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
  _DemoPost(this.id, this.by, this.category, this.title, this.body, this.at,
      {this.status = 'open', List<_DemoComment>? comments, this.photos = const [], this.need})
      : comments = comments ?? [],
        seenAt = at;
  CommunityNeed? need;
  final String id;
  final String by; // 'me' 或別家店的 cid
  final String category;
  String title;
  String body;
  final DateTime at;
  DateTime? editedAt;
  DateTime? renewedAt;
  DateTime? urgentAt;

  /// 改過幾次（跟資料庫的 updated_at 一樣用來比對）
  int rev = 0;

  /// 本店的貼文：看過留言的時間
  DateTime seenAt;
  String status;
  bool deleted = false;
  final List<_DemoComment> comments;
  bool hidden = false;
  List<Uint8List> photos;

  void delete() {
    deleted = true;
    photos = const [];
  }
}

class _DemoComment {
  _DemoComment(this.id, this.by, this.body, this.at, {this.replyTo, this.replyUnseen = false});
  final String? replyTo;

  /// 回覆本店的留言，本店還沒看過
  bool replyUnseen;
  final String id;
  final String by;
  final String body;
  final DateTime at;
  bool deleted = false;
}

class _DemoThread {
  _DemoThread(this.id, this.partner, this.state, this.at, this.msgs,
      {this.unread = 0, this.postId, this.answeredAt, this.acceptUnseen = false});
  final String id;
  final String partner;
  String state;
  final DateTime at;
  final List<_DemoMsg> msgs;
  int unread;
  final String? postId;
  DateTime? answeredAt;

  /// 對方接受了本店的邀請，本店還沒打開過
  bool acceptUnseen;
  int get waiting => unread + (acceptUnseen ? 1 : 0);
  bool get outgoing => msgs.first.mine;
  bool get pending => state == 'invited_in' || state == 'invited_out';
}

class _DemoMsg {
  _DemoMsg(this.id, this.body, this.mine, this.at, {this.clientId});
  final int id;
  final String body;
  final bool mine;
  final DateTime at;
  final String? clientId;

  CommunityMessage toMessage() => CommunityMessage(id: id, body: body, createdAt: at, mine: mine);
}

/// 自己的貼文被藏起來時寫的那一句：還沒看過的說會看；看過、移除了的就照實說（測試報告 F-09）
String communityHiddenText(CommunityPost p) => p.removed
    ? '平台看過檢舉，這篇已經移除了，別家店看不到。'
    : '這篇被多家店檢舉，先隱藏起來了，別家店看不到。平台看過後會恢復或移除。';
