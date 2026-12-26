import 'dart:collection';

import '../config.dart';
import 'models.dart';

/// 權限開關：true 開、false 關、null 只看昨天和今天（只有正職的營收、進貨；ops 0377）。
/// 「跟原本不一樣的那幾塊」和「11 塊現在的樣子」都是這個
typedef Perms = Map<String, bool?>;

/// 成員的權限開關（ops 0275，老闆 2026-12-16）：每個人 11 個開關，一開始照身分；
/// 打開＝這一塊當成至少 [grant] 的身分，關掉＝這一塊最多當成 [deny] 的身分（[deny] 是 null＝完全看不到）。
/// 資料庫照 App 打的路徑判斷是哪一塊（app.req_areas），這裡只負責畫面上顯示、藏起來，真正擋的是資料庫。
class PermArea {
  const PermArea(this.key, this.group, this.grant, this.deny, this._title, this.on, this.off, {this.recent});
  final String key;
  final String group;
  final Role grant;
  final Role? deny;
  final String _title;

  /// 開著能做什麼、關掉會怎樣（一句話，給老闆看）
  final String on, off;

  /// 正職沒打開、也沒關掉的樣子（公版預設）：要記日結、記進貨，所以看得到昨天和今天的（測試報告 A-06）
  final String? recent;
  String get title => key == 'docs' && !AppConfig.selfSignup ? '資料庫' : _title;

  /// 早餐店、飲料店（[pos]）「訂位」那一塊管的是點單：字要跟著換，不然老闆以為用不到就關掉，員工就點不了單
  bool _posArea(bool pos) => pos && key == 'reservations';
  String titleFor({bool pos = false}) => _posArea(pos) ? '點單' : title;

  /// [role]：店長的「訂位」還管訂位設定、營業時間（ops 0374），「進貨與成本」還管月結廠商，公版還有零用金、員工先墊的錢（ops 0366）；
  /// 寫出來，老闆才知道關掉會一起不能看（原本只關「帳務」，以為零用金也看不到了；GPT 驗收 RP26-04）
  String textFor(bool open, {bool pos = false, Role? role}) {
    final base = _posArea(pos) ? (open ? '可以點單、收錢、看單' : '看不到點單') : (open ? on : off);
    if (key == 'purchases' && role == Role.manager) {
      const cash = AppConfig.selfSignup ? '、零用金、員工先墊的錢' : '';
      return open ? '可以記進貨、核對月結廠商，看得到進貨和成本率$cash' : '完全看不到進貨和成本，也不能記進貨；月結廠商$cash也看不到';
    }
    if (key != 'reservations' || role != Role.manager) return base;
    return '$base，${open ? '也能改' : '也不能改'}${pos ? '' : '訂位設定、'}營業時間';
  }
}

const permGroupDaily = '每天的工作';
const permGroupPeople = '排班與員工';
const permGroupMoney = '錢';
const permGroups = [permGroupDaily, permGroupPeople, permGroupMoney];

const permAreas = <PermArea>[
  PermArea('handover', permGroupDaily, Role.parttime, null, '交接與提醒', '看得到交接、可以寫，提醒可以打勾', '看不到交接與提醒'),
  PermArea('reservations', permGroupDaily, Role.parttime, null, '訂位', '看得到訂位，可以登記、修改', '看不到訂位'),
  PermArea('stock', permGroupDaily, Role.parttime, null, '庫存', '可以盤點、管理品項', '看不到庫存'),
  PermArea('docs', permGroupDaily, Role.parttime, null, '文件庫', '看得到開放給他的文件', '看不到文件'),
  PermArea('schedule', permGroupPeople, Role.manager, Role.staff, '排班', '可以排班、改班表', '只看得到班表，不能改'),
  PermArea('attendance', permGroupPeople, Role.manager, Role.staff, '出勤管理', '看得到大家的出勤，可以審補登、加班', '只能自己打卡、看自己的出勤'),
  PermArea('staff', permGroupPeople, Role.manager, Role.staff, '員工資料', '看得到員工名單，可以新增員工', '看不到員工名單'),
  PermArea('revenue', permGroupMoney, Role.staff, Role.parttime, '營收', '可以記日結，看得到全店營收', '完全看不到營收，也不能記日結',
      recent: '可以記日結，只看得到昨天和今天的'),
  PermArea('purchases', permGroupMoney, Role.staff, Role.parttime, '進貨與成本', '可以記進貨，看得到進貨和成本率', '完全看不到進貨和成本，也不能記進貨',
      recent: '可以記進貨，只看得到昨天和今天的'),
  PermArea('payroll', permGroupMoney, Role.manager, Role.staff, '薪資', '看得到、可以算別人的薪資', '只看得到自己的薪資單'),
  PermArea('accounts', permGroupMoney, Role.owner, Role.manager, '帳務', '其他支出、待匯款都看得到、可以改（營收會一起打開）。要看損益，「進貨與成本」也要全部看得到', '看不到其他支出、待匯款、損益'),
];

/// 一起動的開關：損益要用到營收，所以打開帳務＝營收也打開，關掉營收＝帳務也關掉
/// （Codex 2026-12-16：只開帳務、沒開營收的人沒有地方看損益）
Map<String, bool> permLinked(String key, bool on) => switch ((key, on)) {
      ('accounts', true) => const {'accounts': true, 'revenue': true},
      ('revenue', false) => const {'revenue': false, 'accounts': false},
      _ => {key: on},
    };

/// 一起動的那一句（儲存成功時講給老闆聽）：只有另一個開關真的跟著變了才講；沒有就是空字串
String permLinkedNote(String key, bool on, {bool otherWas = false}) => switch ((key, on)) {
      ('accounts', true) when !otherWas => '（營收也一起打開）',
      ('revenue', false) when otherWas => '（帳務也一起關掉）',
      _ => '',
    };

/// 這個身分的這一塊關著的時候，有沒有分「只看昨天和今天」（null）「完全不給看」（false）兩種（ops 0364，測試報告 A-06）。
/// 正職沒打開營收、進貨時要記日結、記進貨，看得到最近兩天的。兩家店（不是公版）只有開、關
bool permHasRecent(Role role, String key, {bool saas = AppConfig.selfSignup}) =>
    saas &&
    (key == 'revenue' && role == Role.staff ||
        key == 'purchases' && (role == Role.staff || role == Role.bartender));

PermArea? permArea(String key) {
  for (final a in permAreas) {
    if (a.key == key) return a;
  }
  return null;
}

int roleRank(Role r) => switch (r) {
      Role.owner => 5,
      Role.manager => 4,
      Role.staff || Role.bartender => 3,
      Role.parttime => 2,
    };

/// 這個人邀得了哪些身分（資料庫 app.invites_issuer_guard 同一套，GPT CR-DB-23）：照他原本的身分 [mine]，不看另外打開的開關。
/// 老闆、店長都可以邀；老闆把「員工資料」開給正職，他只邀得了正職、兼職（原本列出店長，選了按送出才被擋）
bool canInviteRole(Role mine, Role target) =>
    mine == Role.owner || mine == Role.manager || target == mine || roleRank(target) < roleRank(mine);

/// 讀資料庫的開關：只留 11 塊裡的開關，其他（舊資料、亂塞的）丟掉；null 只有營收、進貨有
Perms parsePerms(Object? raw) {
  if (raw is! Map) return const {};
  return {
    for (final e in raw.entries)
      if (e.value is bool && permArea('${e.key}') != null ||
          e.value == null && (e.key == 'revenue' || e.key == 'purchases'))
        '${e.key}': e.value as bool?,
  };
}

Map<String, bool> _onOff(Perms p) => {for (final e in p.entries) e.key: e.value == true};

/// 0313：仍能當成有效權限 Map 使用。下一次比對用伺服器實際保存的原始值 [stored]；[state]＝他 11 塊現在的樣子（0377）
class SavedMemberPerms extends UnmodifiableMapView<String, bool> {
  final Perms stored;
  final Perms? state;
  SavedMemberPerms(super.effective, this.stored, [this.state]);

  static Map<String, bool> fromRpc(Object? raw) {
    final effective = _onOff(parsePerms(raw));
    return raw is Map && raw['_stored'] is Map
        ? SavedMemberPerms(effective, parsePerms(raw['_stored']), raw['_state'] is Map ? parsePerms(raw['_state']) : null)
        : effective;
  }
}

/// 跟預設（[base]）不一樣的那幾塊；兩份都是 11 塊的樣子
Perms permDiff(Perms now, Perms base) => {
      for (final a in permAreas)
        if (now[a.key] != base[a.key]) a.key: now[a.key],
    };

/// 按一個開關之後 11 塊的樣子：true 開、false 關、null 只看昨天和今天（[permHasRecent] 的那幾塊才選得到）；連動的一起改
Perms permSet(Perms state, String key, bool? v) => {...state, ...permLinked(key, v == true), key: v};

List<String> _titles(Perms p, bool? v, {required bool pos}) => [
      for (final a in permAreas)
        if (p.containsKey(a.key) && p[a.key] == v) a.titleFor(pos: pos)
    ];

/// 跟預設差在哪一句話講完（[diff] 是 [permDiff]）：打開了哪些、關掉了哪些
String permSummary(Perms diff, {bool pos = false}) {
  if (diff.isEmpty) return '照身分預設';
  final on = _titles(diff, true, pos: pos), recent = _titles(diff, null, pos: pos), off = _titles(diff, false, pos: pos);
  return [
    if (on.isNotEmpty) '多開：${on.join('、')}',
    if (recent.isNotEmpty) '只看昨天和今天：${recent.join('、')}',
    if (off.isNotEmpty) '關掉：${off.join('、')}',
  ].join('；');
}

/// 這個樣子看得到什麼，一句話（選身分時寫在下面）：開得多就講哪些看不到
String permStateLine(Perms state, {bool pos = false}) {
  final on = _titles(state, true, pos: pos), recent = _titles(state, null, pos: pos), off = _titles(state, false, pos: pos);
  if (on.isEmpty && recent.isEmpty) return '這些都看不到';
  if (off.isEmpty && recent.isEmpty) return '全部都看得到';
  final two = recent.isEmpty ? '' : '${recent.join('、')}只看昨天和今天';
  if (off.length <= 3 && on.length > off.length) {
    return '${[if (off.isNotEmpty) '看不到${off.join('、')}', if (two.isNotEmpty) two].join('；')}，其他都看得到';
  }
  return [if (on.isNotEmpty) '看得到${on.join('、')}', if (two.isNotEmpty) two].join('；');
}

/// 這個身分沒調開關時，畫面上看不看得到這一塊（照原本的寫法，兩家店不變）
bool _roleSees(Membership m, String area) => switch (area) {
      'staff' || 'payroll' => m.isManager,
      'revenue' => m.canSeeRevenue,
      'purchases' => !m.isPartTime,
      'accounts' => m.role == Role.owner,
      _ => true,
    };

extension MembershipPerms on Membership {
  /// 有沒有調過任何開關（老闆不會有）
  bool get customized => role != Role.owner && perms.isNotEmpty;

  /// 這一塊用什麼身分看：沒調過＝原本的身分；打開＝至少 grant；關掉＝最多 deny（null＝完全看不到）
  Membership? inArea(String area) {
    final o = perms[area];
    final a = permArea(area);
    if (role == Role.owner || o == null || a == null) return this;
    final Role r;
    if (o) {
      // 同一級但不同身分（調酒師 vs 正職）：照打開的那個身分，不然調酒師開了營收還是看不到（Codex 2026-12-16）
      r = roleRank(role) > roleRank(a.grant) ? role : a.grant;
    } else {
      final d = a.deny;
      if (d == null) return null;
      r = roleRank(role) < roleRank(d) ? role : d;
    }
    return r == role ? this : withRole(r);
  }

  /// 畫面上要不要出現這一塊（分頁、選單）
  bool sees(String area) {
    final m = inArea(area);
    return m != null && _roleSees(m, area);
  }
}

/// 沒調開關時這個身分這一塊開不開（跟資料庫 app.perm_default 同一套）。
/// [staffMoney]：這家店的正職看不看得到營收（公版員工頁的開關；兩家店一律算開）；
/// [managerPayroll]：這家店的店長看不看得到薪資
bool permDefault(Role role, String area, {bool staffMoney = true, bool managerPayroll = true}) {
  if (role == Role.owner) return true;
  final mgr = role == Role.manager;
  return switch (area) {
    'handover' || 'reservations' || 'stock' || 'docs' => true,
    'schedule' || 'attendance' || 'staff' => mgr,
    // 調酒師本來就看不到營收（資料庫 0020），進貨看得到
    'revenue' => mgr || (role == Role.staff && staffMoney),
    'purchases' => mgr || ((role == Role.staff || role == Role.bartender) && staffMoney),
    'payroll' => mgr && managerPayroll,
    _ => false,
  };
}

/// 11 塊的樣子（調過的照調的，其他照身分原本的）；跟資料庫 app.role_builtin 同一套
Perms permsState(Role role, Perms perms,
        {bool staffMoney = true, bool managerPayroll = true, bool saas = AppConfig.selfSignup}) =>
    {
      for (final a in permAreas)
        a.key: role == Role.owner
            ? true
            : perms.containsKey(a.key)
                ? perms[a.key]
                : permDefault(role, a.key, staffMoney: staffMoney, managerPayroll: managerPayroll)
                    ? true
                    : (permHasRecent(role, a.key, saas: saas) ? null : false),
    };

/// 資料庫還沒 0377（沒有回 11 塊的樣子）：用「開著還是關著」（[effective]）和存著的開關拼出來
Perms permsFromEffective(Role role, Map<String, bool> effective, Perms stored, {bool saas = AppConfig.selfSignup}) => {
      for (final a in permAreas)
        a.key: effective[a.key] == true
            ? true
            : (!stored.containsKey(a.key) && permHasRecent(role, a.key, saas: saas) ? null : false),
    };

/// 11 塊實際開著還是關著（只看昨天和今天算關著）
Map<String, bool> permsEffective(Role role, Perms perms, {bool staffMoney = true, bool managerPayroll = true}) =>
    _onOff(permsState(role, perms, staffMoney: staffMoney, managerPayroll: managerPayroll));

/// 自訂成員的快速範本：點一下先幫忙勾好，再自己微調
const customPresets = <(String, Map<String, bool>)>[
  (
    '會計',
    {
      'handover': false,
      'reservations': false,
      'stock': false,
      'revenue': true,
      'purchases': true,
      'payroll': true,
      'accounts': true
    }
  ),
  ('外場主管', {'schedule': true, 'attendance': true}),
  ('只看訂位', {'handover': false, 'stock': false, 'docs': false}),
];

/// 快速範本照店：早餐店、飲料店（[pos]）最後一個叫「只點單、收錢」（同一組開關）
List<(String, Map<String, bool>)> customPresetsFor({bool pos = false}) => [
      for (final (name, p) in customPresets) (pos && name == '只看訂位' ? '只點單、收錢' : name, p),
    ];

/// 稱呼是不是照快速範本自動填的（換範本時才跟著換）
bool isPresetName(String name) =>
    customPresetsFor().any((p) => p.$1 == name) || customPresetsFor(pos: true).any((p) => p.$1 == name);

/// 看不看得到營收的金額（GPT CR-DB-10／POS-10）：照「營收」那一塊的權限（被關掉就看不到）、身分和全店開關
bool revenueMoneyVisible(Membership m, {required bool staffMoney, required bool saas}) {
  final r = m.inArea('revenue');
  if (r == null || !r.canSeeRevenue) return false;
  return canSeeMoneyFor(r, staffMoney: staffMoney, saas: saas, area: 'revenue');
}

/// 0304：今日收款另看全店金額設定，銷售分析只給營收區的老闆和店長。
bool posSalesVisible(Membership m) => m.inArea('revenue')?.isManager == true;
