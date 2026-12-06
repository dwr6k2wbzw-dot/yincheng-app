import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/attendance_settings.dart';
import '../data/invite_link.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/copy_button.dart';

/// 各身分能看到什麼（顯示在邀請與修改身分的選項下方）
const _roleHints = {
  // 店長看不看得到薪資是每家店的設定（ops 0139／0163），不能寫死「看不到人事」（試用報告 2026-12-04：說明跟設定打架）
  Role.manager: AppConfig.selfSignup
      ? '營收、進貨、成本率都看得到，可標已付款、核准盤點；看不到租金與損益。別人的薪資要老闆在這一頁打開「店長看得到薪資」才看得到（自己的看不到）'
      : '營收、進貨、成本率都看得到，可核銷、核准盤點；看不到租金與損益',
  Role.bartender: '進貨、盤點、訂位；看不到營收與成本',
  // 公版以 App 登記為準（沒有日報表），不寫「暫記」（試用報告 2026-12-02）
  Role.staff: AppConfig.selfSignup
      ? '看得到營收與進貨成本率、可以登記每日營收、進貨、盤點；看不到租金、人事與損益'
      : '看得到營收與進貨成本率、可手動登記每日營收（暫記，以日報表為準）、進貨、盤點；看不到租金、人事與損益',
  Role.parttime: '看得到訂位（可登記、修改）、庫存（可盤點、管理品項）、班表與交接、提醒（可以寫交接、打勾）；看不到營收、進貨、成本',
};
const _invitableRoles = [Role.manager, Role.staff, Role.parttime];

/// 成員管理：老闆可以邀請、修改身分、停權；店長（0068，老闆 2026-10-27）可以邀請、看清單、取消自己發的邀請
class MembersScreen extends StatefulWidget {
  const MembersScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<MembersScreen> createState() => _MembersScreenState();
}

class _MembersScreenState extends State<MembersScreen> {
  late Future<(List<MemberInfo>, List<MemberInvite>, AttendanceSettings?)> _future;
  bool _savingPayroll = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _future = _load();
    }
  }

  Future<(List<MemberInfo>, List<MemberInvite>, AttendanceSettings?)> _load() async {
    final repo = AppScope.of(context).repo;
    final id = widget.membership.storeId;
    final r = await Future.wait([repo.storeMembers(id), repo.openInvites(id)]);
    // 公版：「店長看得到薪資」放在成員管理（試用報告 2026-12-04：原本藏在打卡設定裡）；讀不到就不顯示開關
    AttendanceSettings? settings;
    if (AppConfig.selfSignup && _isOwner) {
      try {
        settings = await repo.attendanceSettings(id);
      } catch (_) {}
    }
    return (r[0] as List<MemberInfo>, r[1] as List<MemberInvite>, settings);
  }

  Future<void> _setManagerPayroll(AttendanceSettings before, bool on) async {
    setState(() => _savingPayroll = true);
    try {
      await AppScope.of(context)
          .repo
          .saveAttendanceSettings(widget.membership.storeId, before.copyWith(managerPayroll: on).changesFrom(before));
      if (!mounted) return;
      showMessage(context, on ? '店長看得到別人的薪資了' : '薪資改成只有老闆看得到');
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _savingPayroll = false);
    }
  }

  void _reload() => setState(() => _future = _load());

  bool get _isOwner => widget.membership.role == Role.owner;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final me = state.repo.currentUserId;
    return Scaffold(
      appBar: AppBar(title: Text(pageTitle('成員管理', widget.membership.storeName))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _invite,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('邀請成員'),
      ),
      body: FutureBuilder(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) return ErrorView(message: friendlyError(snap.error!), onRetry: _reload);
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final (members, invites, settings) = snap.data!;
          final active = members.where((m) => m.active).toList();
          final inactive = members.where((m) => !m.active).toList();
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
              // 三份名單各是什麼（公版試用報告 2026-12-02：成員、員工、班表人員分不清）
              if (AppConfig.selfSignup)
                const InfoLine(
                  icon: Icons.info_outline,
                  text: '成員＝能登入這家店 App 的帳號',
                  detail: '排班、打卡、薪資用的是「班表人員」名單（「班表與人事」分頁），電話、薪資、身分資料在「員工資料」，那兩份是同一份名單。'
                      '同一個人要在班表人員裡對應他的 App 帳號，他的手機才看得到自己的出勤、薪資單（店裡的平板打卡不用帳號）。',
                ),
              _header('成員（${active.length}）'),
              for (final m in active) _memberTile(m, isMe: m.userId == me),
              if (settings != null && settings.canEdit) ...[
                const SizedBox(height: 16),
                _header('店長的權限'),
                SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  value: settings.managerPayroll,
                  onChanged: _savingPayroll ? null : (v) => _setManagerPayroll(settings, v),
                  title: const Text('店長看得到薪資'),
                  subtitle: const Text('開著＝店長能看、能算別人的薪資（看不到自己的）；關掉＝只有老闆',
                      style: TextStyle(fontSize: AppType.small)),
                ),
              ],
              if (invites.isNotEmpty) ...[
                const SizedBox(height: 16),
                _header('等待加入（邀請碼還沒被使用）'),
                for (final i in invites) _inviteTile(i, canRevoke: _isOwner || i.invitedBy == me),
              ],
              if (inactive.isNotEmpty) ...[
                const SizedBox(height: 16),
                _header('已停權（${inactive.length}）'),
                for (final m in inactive) _memberTile(m, isMe: false),
              ],
              const SizedBox(height: 16),
              InfoLine(
                icon: null,
                text: '邀請方式：產生邀請碼，用 LINE 傳給對方',
                detail: AppConfig.selfSignup
                    ? '按「邀請成員」產生邀請碼，再按「複製邀請訊息」用 LINE 傳給對方。對方點訊息裡的連結（邀請碼已經帶在裡面），'
                        '輸入 Email、設定密碼，按「建立帳號並加入」就會加入。邀請碼 14 天內有效、只能用一次；'
                        '忘了或過期，在「等待加入」按「重發」產生新的一組，舊的會作廢。'
                    : '按「邀請成員」產生邀請碼，用 LINE 傳給對方。對方打開 App 網址 → 「第一次使用？用邀請碼建立帳號」→ 輸入 Email、密碼和邀請碼就能加入。邀請碼 14 天內有效、只能用一次。',
              ),
            ]),
          );
        },
      ),
    );
  }

  Widget _header(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
        child: Text(t, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      );

  Widget _memberTile(MemberInfo m, {required bool isMe}) {
    final editable = _isOwner && !isMe && m.role != Role.owner; // 修改身分、停權只有老闆
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SectionCard(
        padding: EdgeInsets.zero,
        child: ListTile(
          onTap: editable ? () => _editMember(m) : null,
          leading: CircleAvatar(
            backgroundColor: AppColors.cardHigh,
            child: Text(m.displayName.isEmpty ? '?' : m.displayName.characters.first,
                style: TextStyle(color: m.active ? AppColors.primary : AppColors.muted)),
          ),
          title: Text('${m.displayName}${isMe ? '（你）' : ''}',
              style: TextStyle(color: m.active ? null : AppColors.muted)),
          subtitle: Text(m.email, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            _roleChip(m.role, muted: !m.active),
            if (editable) Icon(Icons.chevron_right, color: AppColors.muted),
          ]),
        ),
      ),
    );
  }

  Widget _roleChip(Role r, {bool muted = false}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: AppColors.cardHigh, borderRadius: BorderRadius.circular(AppRadius.sm)),
        child: Text(roleLabel(r),
            style: TextStyle(fontSize: AppType.small, color: muted ? AppColors.muted : (r == Role.owner ? AppColors.warn : null))),
      );

  Widget _inviteTile(MemberInvite i, {required bool canRevoke}) {
    // 公版：邀請碼不能重看，忘了或過期就重發一組（老闆 2026-12-03 選）；打卡用帳號的碼在「打卡開始使用」重新產生
    final reissue = AppConfig.selfSignup && canRevoke && !i.kiosk;
    final when = i.expired ? '已過期' : '${DateFormat('M/d').format(i.expiresAt)} 前有效';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SectionCard(
        padding: EdgeInsets.zero,
        child: ListTile(
          leading: CircleAvatar(backgroundColor: AppColors.cardHigh, child: Icon(Icons.key_outlined, size: 20)),
          title: Text(i.displayName),
          subtitle: Text(
            AppConfig.selfSignup && i.kiosk ? '$when・到「打卡開始使用」重新產生' : when,
            style: TextStyle(color: i.expired ? AppColors.bad : AppColors.muted, fontSize: AppType.small),
          ),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            _roleChip(i.role),
            if (reissue) TextButton(onPressed: () => _reissue(i), child: const Text('重發')),
            if (canRevoke) IconButton(tooltip: '取消邀請', icon: const Icon(Icons.close), onPressed: () => _revoke(i)),
          ]),
        ),
      ),
    );
  }

  /// 重發：產生一組新的邀請碼（同一個名字、身分、這家店），舊的那組作廢
  Future<void> _reissue(MemberInvite i) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('重發邀請碼'),
        content: Text('給「${i.displayName}」產生一組新的邀請碼？舊的那組會馬上不能用。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('重發')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final repo = AppScope.of(context).repo;
    final String code;
    try {
      code = await repo.createInvite([widget.membership.storeId], i.role, i.displayName);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      return;
    }
    // 先有新的再作廢舊的：作廢失敗時，對方手上的舊碼還能用，不會兩組都不能用
    String? revokeErr;
    try {
      await repo.revokeInvite(i.id);
    } catch (e) {
      revokeErr = friendlyError(e);
    }
    if (!mounted) return;
    _reload();
    await showInviteCodeDialog(context,
        code: code, name: i.displayName, storeNames: widget.membership.storeName, role: i.role);
    if (revokeErr != null && mounted) {
      showMessage(context, '新的邀請碼產生了，但舊的沒作廢成功（$revokeErr），請在清單上按 ✕ 取消舊的', error: true);
    }
  }

  Future<void> _revoke(MemberInvite i) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('取消邀請'),
        content: Text('取消給「${i.displayName}」的邀請碼？取消後這組邀請碼就不能用了。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('取消邀請')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.of(context).repo.revokeInvite(i.id);
      if (mounted) showMessage(context, '已取消邀請');
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 老闆幫成員重設登入密碼（ops 0172）：產生臨時密碼、只顯示一次；他登入後會被要求設新密碼
  Future<void> _resetPassword(MemberInfo m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('重設登入密碼'),
        content: Text('幫「${m.displayName}」重設登入密碼？\n\n'
            '他現在的密碼會馬上不能用。系統會產生一組臨時密碼給你，只會顯示這一次；'
            '他用臨時密碼登入後，要先設一組自己的新密碼。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('重設')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final repo = AppScope.of(context).repo;
    final nav = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(canPop: false, child: Center(child: CircularProgressIndicator())),
    );
    String? pw;
    String? err;
    try {
      pw = await repo.resetLoginPassword(widget.membership.storeId, m.userId);
    } on PasswordResetError catch (e) {
      err = e.message;
    } catch (e) {
      err = friendlyError(e);
    } finally {
      nav.pop();
    }
    if (!mounted) return;
    if (pw == null) {
      showMessage(context, err ?? '暫時重設不了，請稍後再試', error: true);
      return;
    }
    final temp = pw;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        title: const Text('臨時密碼'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('請把這組臨時密碼交給「${m.displayName}」：'),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
            decoration: BoxDecoration(color: AppColors.cardHigh, borderRadius: BorderRadius.circular(AppRadius.md)),
            child: SelectableText(temp,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: 2, fontFamily: 'monospace')),
          ),
          const SizedBox(height: 12),
          Text('登入帳號：${m.email}', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          const SizedBox(height: 4),
          Text('只會顯示這一次，關掉就看不到了。他登入後會被要求設新密碼。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ]),
        actions: [
          CopyButton(text: temp, label: '複製'),
          FilledButton(onPressed: () => Navigator.pop(c), child: const Text('我記下了')),
        ],
      ),
    );
  }

  Future<void> _editMember(MemberInfo m) async {
    final repo = AppScope.of(context).repo;
    final storeId = widget.membership.storeId;
    final result = await showModalBottomSheet<(Role?, bool?)>(
      context: context,
      backgroundColor: AppColors.card,
      isScrollControlled: true,
      builder: (c) {
        var role = m.role;
        return StatefulBuilder(
          builder: (c, setSheet) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(m.displayName, style: const TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w700)),
                Text(m.email, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                const SizedBox(height: 12),
                if (m.active) ...[
                  for (final r in _invitableRoles)
                    RadioListTile<Role>(
                      value: r,
                      groupValue: role,
                      onChanged: (v) => setSheet(() => role = v!),
                      title: Text(roleLabel(r)),
                      subtitle: Text(_roleHints[r]!, style: const TextStyle(fontSize: AppType.small)),
                      contentPadding: EdgeInsets.zero,
                    ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: role == m.role ? null : () => Navigator.pop(c, (role, null)),
                    child: const Text('儲存身分'),
                  ),
                  const SizedBox(height: 8),
                  // 重設登入密碼（ops 0172）：只有老闆（這個面板本來就只有老闆、對象不是自己也不是老闆時才打得開）
                  OutlinedButton.icon(
                    icon: const Icon(Icons.lock_reset_outlined, size: 18),
                    label: const Text('重設登入密碼（忘記密碼時用）'),
                    onPressed: () {
                      Navigator.pop(c);
                      _resetPassword(m);
                    },
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(foregroundColor: AppColors.bad),
                    onPressed: () => Navigator.pop(c, (null, false)),
                    child: const Text('停權（不能再登入看這家店）'),
                  ),
                ] else
                  FilledButton(
                    onPressed: () => Navigator.pop(c, (null, true)),
                    child: const Text('恢復權限'),
                  ),
              ]),
            ),
          ),
        );
      },
    );
    if (result == null || !mounted) return;
    final (role, active) = result;
    if (active == false) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('停權'),
          content: Text('停權「${m.displayName}」？他就不能再看這家店的資料。之後可以再恢復。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('停權')),
          ],
        ),
      );
      if (ok != true) return;
    }
    try {
      await repo.updateMember(storeId, m.userId, role: role, active: active);
      if (mounted) showMessage(context, active == false ? '已停權' : (active == true ? '已恢復' : '已更新身分'));
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _invite() async {
    final state = AppScope.of(context);
    // 可以邀請的店：自己是老闆或店長的店
    final ownerStores = state.memberships.where((x) => x.role == Role.owner || x.role == Role.manager).toList();
    final created = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => _InviteScreen(current: widget.membership, ownerStores: ownerStores),
    ));
    if (created == true) _reload();
  }
}

/// 產生邀請碼
class _InviteScreen extends StatefulWidget {
  const _InviteScreen({required this.current, required this.ownerStores});
  final Membership current;
  final List<Membership> ownerStores;
  @override
  State<_InviteScreen> createState() => _InviteScreenState();
}

class _InviteScreenState extends State<_InviteScreen> {
  final _name = TextEditingController();
  // 預設看得最少的兼職，要給更多再選（第四批驗收 2026-12-03：預設正職，沒注意就多給了營收、進貨）
  Role _role = Role.parttime;
  late final Set<String> _stores = {widget.current.storeId};
  bool _busy = false;
  // 公版：沒填好的寫在那一欄下面、一次列出來（試用報告 2026-12-02：底部提示條一次只講一項）
  String? _nameErr, _storesErr;

  Future<void> _create() async {
    final name = _name.text.trim();
    if (AppConfig.selfSignup) {
      setState(() {
        _nameErr = name.isEmpty ? '請填名字（對方在 App 裡顯示的名字）' : null;
        _storesErr = _stores.isEmpty ? '請至少選一家店' : null;
      });
      if (_nameErr != null || _storesErr != null) return;
    } else {
      if (name.isEmpty) {
        showMessage(context, '請輸入名字', error: true);
        return;
      }
      if (_stores.isEmpty) {
        showMessage(context, '請至少選一家店', error: true);
        return;
      }
    }
    final repo = AppScope.of(context).repo;
    setState(() => _busy = true);
    try {
      final code = await repo.createInvite(_stores.toList(), _role, name);
      if (!mounted) return;
      final storeNames = widget.ownerStores.where((s) => _stores.contains(s.storeId)).map((s) => s.storeName).join('、');
      await showInviteCodeDialog(context, code: code, name: name, storeNames: storeNames, role: _role);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('邀請成員')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(
            controller: _name,
            maxLength: 40,
            onChanged: (_) {
              if (_nameErr != null) setState(() => _nameErr = null);
            },
            decoration: InputDecoration(
                labelText: '名字（App 裡顯示的名字）', prefixIcon: const Icon(Icons.badge_outlined), errorText: _nameErr),
          ),
          const SizedBox(height: 8),
          Text('身分', style: TextStyle(color: AppColors.muted)),
          for (final r in _invitableRoles)
            RadioListTile<Role>(
              value: r,
              groupValue: _role,
              onChanged: (v) => setState(() => _role = v!),
              title: Text(roleLabel(r)),
              subtitle: Text(_roleHints[r]!, style: const TextStyle(fontSize: AppType.small)),
              contentPadding: EdgeInsets.zero,
            ),
          if (widget.ownerStores.length > 1) ...[
            const SizedBox(height: 8),
            Text('加入哪幾家店', style: TextStyle(color: AppColors.muted)),
            for (final s in widget.ownerStores)
              CheckboxListTile(
                value: _stores.contains(s.storeId),
                onChanged: (v) => setState(() {
                  v == true ? _stores.add(s.storeId) : _stores.remove(s.storeId);
                  if (_stores.isNotEmpty) _storesErr = null;
                }),
                title: Text(s.storeName),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
              ),
            if (_storesErr != null) FieldNote(_storesErr!),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _create,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: _busy
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('產生邀請碼', style: TextStyle(fontSize: AppType.title)),
          ),
          const SizedBox(height: 12),
          Text('不能用邀請碼給「老闆」身分。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ]),
      );
}

/// 邀請碼產生了：大字顯示一次、複製邀請訊息（公版的訊息帶邀請連結）
Future<void> showInviteCodeDialog(BuildContext context,
    {required String code, required String name, required String storeNames, required Role role}) {
  final text = inviteMessage(
      name: name, storeNames: storeNames, role: roleLabel(role), code: code, base: Uri.base, saas: AppConfig.selfSignup);
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (c) => AlertDialog(
      title: const Text('邀請碼已產生'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SelectableText(code,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: AppType.display, fontWeight: FontWeight.w800, letterSpacing: 2)),
        const SizedBox(height: 12),
        Text(
            AppConfig.selfSignup
                ? '這組只會顯示這一次。複製邀請訊息貼到 LINE 傳給對方，連結裡已經帶了邀請碼；忘了可以按「重發」。'
                : '這組邀請碼只會顯示這一次。按下面的按鈕複製邀請訊息，貼到 LINE 傳給對方。',
            // 隱城／小城外這一份照原本的樣子
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: AppConfig.selfSignup ? 1.5 : null)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('完成')),
        // 按鈕自己寫「已複製」：對話框裡的提示條會被遮罩蓋住、看不清楚（第四批驗收 2026-12-03）
        CopyButton(text: text, label: '複製邀請訊息', copied: '已複製，貼到 LINE', filled: true),
      ],
    ),
  );
}
