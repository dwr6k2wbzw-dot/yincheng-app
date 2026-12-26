import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../theme.dart';
import 'common.dart';
import 'perm_switches.dart';
import 'read_only.dart';
import 'stale_dialog.dart';

/// 新增員工、邀請他用 App 共用：選了哪個身分、看得到什麼。
/// 老闆 2026-12-26「每個職稱下面就有一排權限開關，每個職位可設為預設，也可單獨在新增成員時就設定好」（ops 0377）
class RolePick {
  RolePick({this.role = Role.parttime});
  Role role;

  /// 自訂身分（ops 0275，只有老闆）：從這家店的兼職能看的開始，一塊一塊多開或關掉
  bool custom = false;
  final label = TextEditingController();
  String? labelErr;

  /// 點了哪個快速範本（畫面標示用）
  String? preset;
  Perms? _customState;

  /// 從之前那張邀請開始的是哪個身分（[startFrom]）
  Role? _from;

  /// 每個身分的開關，從這家店的預設開始調；null＝還沒讀到、讀不到、資料庫還沒更新（照預設新增）
  RolePermsDraft? draft;
  Object? error;

  /// 讀不到開關時，公版邀請店長照舊問看不看得到大家的薪水，沒選就是看不到（測試報告 A-05）
  bool payroll = false;

  /// 從之前那張邀請開始、身分沒換，但開關讀不到：不知道他原本看得到什麼，重試好了才能送，
  /// 不然會照現在的預設、可能多給他（Codex #558）
  bool get needRetry => !custom && draft == null && error != null && _from == role;

  Perms get customBase => draft?.defaultOf(Role.parttime)?.base ?? permsState(Role.parttime, const {});
  Perms get customState => _customState ?? customBase;
  bool get touched => custom || (draft?.touched ?? false);

  void customToggle(String key, bool? v) {
    _customState = permSet(customState, key, v);
    preset = null;
  }

  void applyPreset(String name, Perms perms) {
    _customState = permsState(Role.parttime, perms);
    preset = name;
    if (label.text.trim().isEmpty || isPresetName(label.text.trim())) {
      label.text = name;
      labelErr = null;
    }
  }

  void customReset() {
    _customState = null;
    preset = null;
  }

  /// 重新邀請還沒加入的人：從之前那張的身分、開關開始，不會默默換回預設、多給他（GPT 複驗 RP26B）
  void startFrom(MemberInvite old) {
    role = _from = old.role;
    custom = old.label != null;
    final d = draft?.defaultOf(old.role);
    // 自訂的那張自己帶著開關：讀不到這家店的預設也照它，不會退回兼職的預設多給他（Codex #558）
    final state = {...(d?.builtin ?? permsState(old.role, const {})), ...old.perms};
    if (custom) {
      label.text = old.label!;
      _customState = state;
    } else if (d != null) {
      draft!.reset(old.role, state);
    }
  }

  Future<void> load(Repository repo, String storeId) async {
    try {
      final d = await repo.roleDefaults(storeId);
      draft = d == null ? null : RolePermsDraft(d, adding: true);
      error = null;
    } catch (e) {
      error = e;
    }
  }

  /// 送出去的開關：老闆照畫面上看到的 11 塊送；沒有開關的時候（讀不到、邀好幾家店）照預設，
  /// 公版邀請店長另外帶看不看得到薪水（[askPayroll]）
  ({Perms? perms, bool? payroll}) choice({required bool switches, required bool askPayroll}) =>
      switches && draft != null
          ? (perms: draft!.now(role), payroll: null)
          : (perms: null, payroll: askPayroll && role == Role.manager ? payroll : null);

  void dispose() => label.dispose();
}

/// 身分的選項，下面直接是這個身分的權限開關（老闆才能調；店長看得到一句話）
class RolePicker extends StatelessWidget {
  const RolePicker({
    super.key,
    required this.keyPrefix,
    required this.pick,
    required this.current,
    required this.roles,
    required this.onChanged,
    required this.onRetry,
    this.askPayroll = false,
    this.manyStores = false,
    this.enabled = true,
  });

  /// 測試用的 key 開頭（staff-add、invite）
  final String keyPrefix;
  final RolePick pick;
  final Membership current;
  final List<Role> roles;

  /// [pick] 改過了：外面那一頁重畫
  final VoidCallback onChanged;
  final VoidCallback onRetry;

  /// 開關不在的時候要不要問店長看不看得到薪水（公版的老闆）
  final bool askPayroll;

  /// 一次邀好幾家店（或別家店）：每家店照自己的預設，不能在這裡單獨調
  final bool manyStores;
  final bool enabled;

  bool get _owner => current.role == Role.owner;
  void _do(VoidCallback f) {
    f();
    onChanged();
  }

  /// 一句話：他看得到什麼
  String _note(BuildContext context) {
    if (pick.custom) return '自己決定他能看什麼，例如會計只看錢';
    final pos = posStoreOf(context);
    final d = pick.draft?.defaultOf(pick.role);
    if (d == null) return roleHint(pick.role, pos: pos);
    if (_owner && !manyStores) {
      return pick._from == pick.role && pick.draft!.changed(pick.role).isNotEmpty
          ? '先照之前那張邀請，直接按開關可以再調。'
          : '先照這家店${roleLabel(pick.role)}的預設，直接按開關可以只替他調。';
    }
    return '打卡、看自己的班表和薪資單；${permStateLine(d.base, pos: pos)}${_owner ? '' : '。這是老闆設的，只有老闆能調'}';
  }

  @override
  Widget build(BuildContext context) {
    final draft = pick.draft;
    final switches = _owner && !pick.custom && !manyStores;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final r in roles)
          ChoiceChip(
            key: Key('$keyPrefix-role-${r.name}'),
            label: Text(roleLabel(r)),
            selected: !pick.custom && pick.role == r,
            onSelected: (_) => _do(() {
              pick.role = r;
              pick.custom = false;
            }),
          ),
        if (_owner)
          ChoiceChip(
            key: Key('$keyPrefix-role-custom'),
            label: const Text('自訂'),
            selected: pick.custom,
            onSelected: (_) => _do(() => pick.custom = true),
          ),
      ]),
      const SizedBox(height: 6),
      Text(_note(context),
          key: Key('$keyPrefix-role-note'),
          style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
      if (pick.custom) ...[
        const SizedBox(height: 8),
        CustomPermsEditor(
          keyPrefix: keyPrefix,
          label: pick.label,
          state: pick.customState,
          base: pick.customBase,
          preset: pick.preset,
          labelErr: pick.labelErr,
          onLabelChanged: () {
            if (pick.labelErr != null) _do(() => pick.labelErr = null);
          },
          onToggle: (k, v) => _do(() => pick.customToggle(k, v)),
          onPreset: (name, p) => _do(() => pick.applyPreset(name, p)),
          onReset: () => _do(pick.customReset),
        ),
      ] else if (switches && draft != null)
        PermSwitchList(
          key: ValueKey('$keyPrefix-perms-${pick.role.name}'),
          role: pick.role,
          state: draft.now(pick.role),
          adjusted: draft.changed(pick.role).keys.toSet(),
          adjustedText: '跟預設不同',
          onChanged: enabled ? (k, v) => _do(() => draft.set(pick.role, k, v)) : null,
        )
      else if (switches && pick.error != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(children: [
            Expanded(
              child: Text(
                  pick.needRetry
                      ? '之前那張邀請的權限讀不到（${friendlyError(pick.error!)}）。先重試，才不會多給他。'
                      : '權限開關讀不到（${friendlyError(pick.error!)}）。照樣可以新增，先照預設，之後點他的名字再調。',
                  style: TextStyle(color: AppColors.warn, fontSize: AppType.small, height: 1.4)),
            ),
            TextButton(key: const Key('role-perm-retry'), onPressed: onRetry, child: const Text('重試')),
          ]),
        )
      else if (_owner && manyStores)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('每家店照自己的預設。要替他單獨調，先只選「${current.storeName}」，或加入後點他的名字調。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.4)),
        ),
      if (askPayroll && !pick.custom && pick.role == Role.manager && (draft == null || manyStores))
        ManagerPayrollSwitch(
            keyPrefix: keyPrefix, value: pick.payroll, onChanged: enabled ? (v) => _do(() => pick.payroll = v) : null),
    ]);
  }
}

/// 固定在畫面最下面的一條：開關跟預設不一樣的時候，寫差在哪、可以恢復、可以設為預設；右邊是這一頁的主按鈕。
/// 開關很長，主按鈕不能跟著捲走
class RolePermsBar extends StatelessWidget {
  const RolePermsBar({super.key, required this.primary, this.title, this.diff = const {}, this.onReset, this.onDefault, this.role});
  final Widget primary;

  /// 差在哪的上面那一行，例如「只有他這樣，其他兼職不變」
  final String? title;
  final Perms diff;
  final VoidCallback? onReset;

  /// 按「設為○○的預設」；null＝不放這顆
  final VoidCallback? onDefault;
  final Role? role;

  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.card,
        child: Container(
          decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (diff.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(children: [
                      Expanded(
                        child: Semantics(
                          liveRegion: true,
                          child: Text.rich(
                            TextSpan(children: [
                              TextSpan(text: '$title\n', style: const TextStyle(fontWeight: AppFont.label)),
                              TextSpan(
                                  text: permSummary(diff, pos: posStoreOf(context)), style: TextStyle(color: AppColors.warn)),
                            ]),
                            key: const Key('role-perm-diff'),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: AppType.small, height: 1.4),
                          ),
                        ),
                      ),
                      TextButton(key: const Key('role-perm-reset'), onPressed: onReset, child: const Text('恢復')),
                    ]),
                  ),
                if (diff.isNotEmpty && onDefault != null)
                  Row(children: [
                    Expanded(
                      child: ReadOnlyGate(
                        label: '設為${roleLabel(role!)}的預設',
                        child: OutlinedButton(
                          key: const Key('role-perm-default'),
                          onPressed: onDefault,
                          style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(52), padding: const EdgeInsets.symmetric(horizontal: 8)),
                          child: Text('設為${roleLabel(role!)}的預設', textAlign: TextAlign.center),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: primary),
                  ])
                else
                  primary,
              ]),
            ),
          ),
        ),
      );
}

/// 存成這個身分的預設：先確認哪家店、改了什麼、現在的人要不要一起改。存好 [draft] 就換成新的預設；
/// 別台剛改過、老闆要看最新的，叫 [onReload]。[bar]＝畫面最下面那一條：提示放在它上面，不蓋住主按鈕。回傳存好了沒
Future<bool> saveRoleDefault(BuildContext context,
    {required Membership store,
    required RolePermsDraft draft,
    required Role role,
    required Future<void> Function() onReload,
    GlobalKey? bar}) async {
  final state = AppScope.of(context);
  final d = draft.defaultOf(role)!;
  final now = draft.now(role);
  final name = roleLabel(role);
  // 一起改會動到誰：現在的人，還有邀請了還沒加入的（原本沒寫，發出去的邀請就默默跟著變了；GPT 驗收 RP26-02）
  final who = [
    if (d.people > 0) '現在的 ${d.people} 位$name',
    if (d.invites > 0) '邀請了還沒加入的 ${d.invites} 位',
  ].join('、');
  final everyone = await showDialog<bool>(
    context: context,
    builder: (c) => _RoleDefaultDialog(store: store.storeName, name: name, who: who, lines: [
      ...permSummary(draft.changed(role), pos: posStoreOf(context)).split('；'),
      ...roleDefaultEffects(role, d.base, now),
    ]),
  );
  if (everyone == null || !context.mounted) return false;
  try {
    final saved = await state.repo.setRoleDefault(store.storeId, role, now, everyone: everyone, expect: d.base);
    draft.saved(role, saved.base);
    if (role == Role.staff) await state.loadStaffMoney(); // 正職看不看得到營收：別頁的說明照這個寫
    if (!context.mounted) return true;
    if (saved.kept.isEmpty) {
      showMessage(context, '已設為$name的預設${everyone && who.isNotEmpty ? '，$who也改好了' : ''}', above: bar);
      return true;
    }
    // 營收、帳務要一起看：一個單獨調過的人，另一個沒有跟著變，要講是誰（GPT 驗收 RP26-05）
    final names = '${saved.kept.take(5).join('、')}${saved.kept.length > 5 ? ' 等 ${saved.kept.length} 位' : ''}';
    // 不等他按「知道了」：後面那一頁先換成存好的樣子，不會一邊說已設好、一邊寫還沒儲存
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('role-default-kept'),
        title: Text('已設為$name的預設'),
        content: Text('$names的「營收」或「帳務」是單獨調過的，這兩項維持原樣，其他都改好了。\n\n要改的話，到員工名單點他的名字。',
            style: const TextStyle(height: 1.5)),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('知道了'))],
      ),
    );
    return true;
  } on StaleWrite catch (e) {
    if (context.mounted && await showStaleDialog(context, e)) await onReload();
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true, above: bar);
  }
  return false;
}

class _RoleDefaultDialog extends StatefulWidget {
  const _RoleDefaultDialog({required this.store, required this.name, required this.who, required this.lines});

  /// [who]＝一起改會動到誰（現在的幾位、還沒加入的幾位）；空的＝沒有人，不用問
  final String store, name, who;

  /// 改了什麼、跟著變的別的地方
  final List<String> lines;
  @override
  State<_RoleDefaultDialog> createState() => _RoleDefaultDialogState();
}

class _RoleDefaultDialogState extends State<_RoleDefaultDialog> {
  bool _everyone = true;

  Widget _choice(String key, bool v, String title, String sub) => RadioListTile<bool>(
        key: Key(key),
        value: v,
        groupValue: _everyone,
        onChanged: (x) => setState(() => _everyone = x!),
        title: Text(title),
        subtitle: Text(sub, style: const TextStyle(fontSize: AppType.small)),
        contentPadding: EdgeInsets.zero,
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
        key: const Key('role-default-dialog'),
        title: Text('設為${widget.name}的預設？'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('以後「${widget.store}」新增的${widget.name}：', style: const TextStyle(height: 1.5)),
            const SizedBox(height: 8),
            for (final l in widget.lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('・'),
                  Expanded(child: Text(l, style: const TextStyle(fontWeight: AppFont.label, height: 1.4))),
                ]),
              ),
            if (widget.who.isNotEmpty) ...[
              const SizedBox(height: 8),
              _choice('role-default-everyone', true, '${widget.who}也一起改', '單獨調過的項目不動'),
              _choice('role-default-new-only', false, '只有以後新增的', '${widget.who}維持原本的'),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
              key: const Key('role-default-save'), onPressed: () => Navigator.pop(context, _everyone), child: const Text('設為預設')),
        ],
      );
}
