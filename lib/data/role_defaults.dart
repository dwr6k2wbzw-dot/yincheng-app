import '../config.dart';
import 'models.dart';

/// 每個身分的預設權限（ops 0377，老闆 2026-12-26「每個職位可設為預設，也可單獨在新增成員時就設定好」）。
/// 新的邀請、換身分的人都從這家店這個身分的預設開始；只有老闆能改，改的時候選現在的人要不要一起改。

/// 可以設預設的身分（老闆一律全看得到；自訂身分每個人自己一份）
const defaultRoles = [Role.parttime, Role.staff, Role.manager];

class RoleDefault {
  const RoleDefault(
      {required this.role, required this.base, required this.builtin, this.isSet = false, this.people = 0, this.invites = 0});
  final Role role;

  /// 這家店現在的預設、老闆沒設過的話原本的樣子（都是 11 塊）
  final Perms base, builtin;

  /// 老闆設過沒有
  final bool isSet;

  /// 改的話會一起變的有幾個人（在職；不算自訂身分、打卡平板）
  final int people;

  /// 邀請了還沒加入的有幾位：一起改的話，他們的邀請也會跟著變（GPT 驗收 RP26-02）
  final int invites;

  factory RoleDefault.fromRow(Map<String, dynamic> r) => RoleDefault(
      role: roleFrom(r['role'] as String),
      base: parsePerms(r['base']),
      builtin: parsePerms(r['builtin']),
      isSet: r['is_set'] == true,
      people: (r['people'] as num?)?.toInt() ?? 0,
      invites: (r['invites'] as num?)?.toInt() ?? 0);
}

/// 存好的預設：[base] 新的 11 塊；[kept]＝營收、帳務有一個單獨調過，這兩項沒有跟著變的人（名字）
typedef SavedRoleDefault = ({Perms base, List<String> kept});

/// 新增員工、邀請、「各身分的預設權限」共用的草稿：每個身分各調各的，從這家店的預設開始
class RolePermsDraft {
  RolePermsDraft(Iterable<RoleDefault> defaults, {this.adding = false, this.saas = AppConfig.selfSignup})
      : _defaults = {for (final d in defaults) d.role: d};

  /// 新增員工、邀請用的（false＝改預設用的）
  final bool adding;
  final bool saas;
  final Map<Role, RoleDefault> _defaults;
  final Map<Role, Perms> _now = {};

  RoleDefault? defaultOf(Role r) => _defaults[r];

  /// 畫面上 11 個開關現在的樣子
  Perms now(Role r) => _now[r] ?? _start(_defaults[r]!);

  /// 公版邀請店長：老闆還沒設過店長的預設時，薪資從關開始，要給他看再打開
  /// （測試報告 A-05：原本一加入就看得到大家的薪水）
  Perms _start(RoleDefault d) =>
      adding && saas && d.role == Role.manager && !d.isSet && d.base['payroll'] == true
          ? {...d.base, 'payroll': false}
          : d.base;

  /// 跟這家店的預設不一樣的那幾塊
  Perms changed(Role r) => permDiff(now(r), _defaults[r]!.base);

  /// 有老闆調過、還沒存成預設的（離開前要先問）
  bool get touched => _now.entries.any((e) => permDiff(e.value, _defaults[e.key]!.base).isNotEmpty);

  void set(Role r, String key, bool? v) => _now[r] = permSet(now(r), key, v);

  /// 恢復成預設；[to] 給了就換成那個樣子（例如一開始的樣子）
  void reset(Role r, [Perms? to]) => _now[r] = to ?? _defaults[r]!.base;

  /// 剛存成預設：畫面上的就是新的預設
  void saved(Role r, Perms base) {
    final d = _defaults[r]!;
    _defaults[r] = RoleDefault(role: r, base: base, builtin: d.builtin, isSet: true, people: d.people, invites: d.invites);
    _now.remove(r);
  }
}

/// 改預設時跟 LINE 有關的事先講：店長私訊照這份預設（資料庫 0377）；
/// 公版的群組 0383 起自己一個開關，關掉正職的營收、進貨，群組不會跟著關
List<String> roleDefaultEffects(Role role, Perms before, Perms after, {bool saas = AppConfig.selfSignup}) {
  bool less(String k) => before[k] == true && after[k] != true;
  if (role == Role.staff && saas && (less('revenue') || less('purchases'))) {
    return const ['LINE 群組問不問得到營業額、進貨是另一個開關，不會跟著關（設定 → LINE）'];
  }
  if (role == Role.staff && !saas && before['revenue'] == true && after['revenue'] != true) {
    return const ['LINE 群組裡照舊問得到營業額（群組不分身分）'];
  }
  // 薪資照原本的全店開關，不算關掉一塊（同資料庫 app.line_manager_ok）
  bool closed(Perms p) => p.entries.any((e) => e.key != 'payroll' && e.value != true && permDefault(Role.manager, e.key));
  if (role == Role.manager && !closed(before) && closed(after)) {
    return const ['店長就不能用 LINE 私訊問這家店的資料（LINE 分不出哪些不能看）'];
  }
  return const [];
}

/// 營收、帳務一起動（[permLinked]）：其中一個單獨調過、另一個照新的預設變，會變成「看得到帳務、看不到營收」
/// → true，這個人的這兩項都維持原樣（同資料庫 app.perms_pair_kept）。[state]＝他 11 塊現在的樣子
bool permPairKept(Perms state, {required bool follow, required Perms oldBase, required Perms newBase}) {
  bool? next(String k) => state[k] == oldBase[k] ? newBase[k] : state[k];
  final accounts = next('accounts'), revenue = next('revenue');
  return follow && accounts == true && revenue != true && (accounts != state['accounts'] || revenue != state['revenue']);
}

/// 預設動了之後，一個人存的開關要變成什麼（示範版用；跟資料庫 app.perms_rebase 同一套）。
/// [follow]＝跟著走：跟舊的預設一樣的那幾塊換成新的；其他維持他原本看得到的樣子，單獨調過的原樣留著
Perms permsRebase(Perms perms,
    {required bool follow, required Perms oldBase, required Perms newBase, required Perms oldBuiltin, required Perms newBuiltin}) {
  final out = <String, bool?>{};
  final state = {...oldBuiltin, ...perms};
  final kept = permPairKept(state, follow: follow, oldBase: oldBase, newBase: newBase);
  for (final MapEntry(key: k, value: v) in state.entries) {
    final f = follow && v == oldBase[k] && !(kept && (k == 'revenue' || k == 'accounts'));
    final next = f ? newBase[k] : v;
    if (next != newBuiltin[k] || (!f && perms.containsKey(k))) out[k] = next;
  }
  return out;
}

/// 各身分原本能看到什麼（邀請、修改身分的選項下面；讀得到這家店的預設時改寫 [permStateLine]）
const roleHints = {
  // 看不看得到大家的薪水：邀請、改身分時下面有開關（ManagerPayrollSwitch，ops 0363），這裡不寫死
  // （測試報告 A-05：原本寫「要老闆打開才看得到」，其實沒動過就是開著的）
  Role.manager: '營收、進貨、成本率都看得到，可核銷、核准盤點、改訂位設定和營業時間；看不到租金與損益',
  Role.bartender: '進貨、盤點、訂位；看不到營收與成本',
  // 公版以 App 登記為準（沒有日報表），不寫「暫記」（試用報告 2026-12-02）
  // 公版：全店營收、成本率、進貨單價預設只有老闆、店長看得到，老闆可以打開（ops 0209、0377）
  Role.staff: AppConfig.selfSignup
      ? '可以記日結、記進貨，只看得到昨天和今天的；可以盤點。全店營收、成本率、進貨單價要老闆打開「營收」「進貨與成本」才看得到；看不到租金、人事與損益'
      : '看得到營收與進貨成本率、可手動登記每日營收（暫記，以日報表為準）、進貨、盤點；看不到租金、人事與損益',
  Role.parttime: '看得到訂位（可登記、修改）、庫存（可盤點、管理品項）、班表與交接、提醒（可以寫交接、打勾）；看不到營收、進貨、成本',
};

/// 早餐店、飲料店（[pos]）沒有訂位，兼職看到的是點單，店長能改的只有營業時間
String roleHint(Role r, {bool pos = false}) {
  final hint = roleHints[r]!;
  if (!pos) return hint;
  return switch (r) {
    Role.parttime => '可以點單、收錢、看單，看得到庫存（可盤點、管理品項）、班表與交接、提醒（可以寫交接、打勾）；看不到營收、進貨、成本',
    Role.staff => '可以點單、收錢、${hint.replaceFirst('可以', '')}',
    Role.manager => hint.replaceFirst('訂位設定和', ''),
    _ => hint,
  };
}
