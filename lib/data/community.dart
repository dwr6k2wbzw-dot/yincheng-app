import 'package:supabase_flutter/supabase_flutter.dart';
import '../config.dart';
import 'models.dart';

/// 掌櫃商圈 第 1 階段（ops 0305，老闆 2026-12-18 選「分階段做」）：入口、加入、店家名片、授權店長。
/// 貼文、私訊是第 2 階段。誰看得到入口完全由資料庫決定（平台總開關＋試辦名單＋老闆或授權的店長），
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
  const CommunityCard({required this.name, required this.area, required this.kind, this.intro, this.active = true});
  final String name;
  final String area;
  final String kind;
  final String? intro;
  final bool active;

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

  bool get isOwner => role == 'owner';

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
    );
  }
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
}

/// 示範版的商圈（不連資料庫、重新整理就重來）：每家示範店都算在試辦名單裡、平台開關打開，
/// 老闆看得到入口；店長要老闆在「本店」授權後才看得到（跟正式版同一套規則）
class DemoCommunityApi extends CommunityApi {
  DemoCommunityApi(this.m);
  final Membership m;

  static final _cards = <String, CommunityCard>{};
  static final _delegates = <String, Set<String>>{};
  static const rulesVersion = '2026-12-試辦草稿';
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
    );
  }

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
    _cards[storeId] = CommunityCard(name: name.trim(), area: area.trim(), kind: kind, intro: i.isEmpty ? null : i);
  }

  @override
  Future<void> saveCard(String storeId, {required String name, required String area, required String kind, String? intro}) async {
    if (_role == null) throw Exception('message: 沒有權限');
    if (!_cards.containsKey(storeId)) throw Exception('message: 這家店還沒加入商圈');
    _check(name, area, kind, intro);
    final i = (intro ?? '').trim();
    _cards[storeId] = CommunityCard(name: name.trim(), area: area.trim(), kind: kind, intro: i.isEmpty ? null : i);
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
}
