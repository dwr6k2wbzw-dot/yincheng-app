import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/perm_switches.dart';
import '../widgets/read_only.dart';

/// 一個成員的權限頁（ops 0275，老闆 2026-12-16）：
/// 上面是他是誰、現在照不照身分預設；下面 11 個開關分三組，一按就存（真正擋的是資料庫）。
/// 只有老闆能調；店長打開只能看；老闆自己、打卡平板不用調。
/// 回傳 'member'＝要改身分、停權、重設密碼（員工頁接手），true＝有改過（員工頁重讀）
class MemberPermsScreen extends StatefulWidget {
  const MemberPermsScreen(
      {super.key, required this.viewer, required this.member, this.shiftName, this.canManage = false});

  /// 誰在看（員工資料這一塊的身分）
  final Membership viewer;
  final MemberInfo member;

  /// 他在班表上是誰（沒對應就是 null）
  final String? shiftName;

  /// 看的人能不能改他的身分、停權、重設密碼（老闆，對象不是自己也不是老闆）
  final bool canManage;

  @override
  State<MemberPermsScreen> createState() => _MemberPermsScreenState();
}

class _MemberPermsScreenState extends State<MemberPermsScreen> {
  late Map<String, bool> _perms = widget.member.perms;
  /// 資料庫現在存的開關（打開時讀到的、之後是自己送出去的）：存檔時帶去比，被別台改過就不存（GPT CR-DB-04）
  late Map<String, bool> _sent = widget.member.perms;
  late String? _label = widget.member.label;
  late Map<String, bool> _effective =
      widget.member.effective ?? permsEffective(widget.member.role, widget.member.perms, staffMoney: _staffMoney);
  String? _saving; // 正在存哪一塊（'label'、'reset' 或某一塊的 key）
  bool _changed = false;

  MemberInfo get _m => widget.member;
  bool get _staffMoney {
    try {
      return AppScope.of(context).staffMoney;
    } catch (_) {
      return true;
    }
  }

  bool get _isOwnerTarget => _m.role == Role.owner;
  bool get _viewerIsOwner => widget.viewer.role == Role.owner;

  /// 能不能調：看的人是老闆、對象不是老闆、不是打卡平板、沒被停權
  bool get _editable => _viewerIsOwner && !_isOwnerTarget && !_m.kiosk && _m.active;

  Future<void> _save(Map<String, bool> next, {String? label, required String busy, String? okText, String? hidden}) async {
    final repo = AppScope.of(context).repo;
    setState(() => _saving = busy);
    try {
      final eff = await repo.setMemberPerms(widget.viewer.storeId, _m.userId, next, label: label, expect: _sent);
      _sent = eff is SavedMemberPerms ? eff.stored : next;
      if (!mounted) return;
      setState(() {
        _perms = _sent;
        if (eff.isNotEmpty) _effective = eff;
        _label = label;
        _changed = true;
      });
      // 資料庫還沒更新（0364 之前）會把「完全不給看」當成沒調過：照實說，不要寫已儲存
      if (hidden != null && _sent[hidden] != false) {
        showMessage(context, '系統正在更新，請過幾分鐘再試一次', error: true);
      } else if (okText != null) {
        showMessage(context, okText);
      }
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _saving = null);
    }
  }

  /// [hide]：正職的營收、進貨關著時，連昨天、今天的也不給看（ops 0364，測試報告 A-06）
  void _toggle(String k, bool on, {bool hide = false}) {
    final next = Map<String, bool>.of(_perms);
    final other = k == 'accounts' ? 'revenue' : 'accounts';
    final otherWas = _effective[other] ?? false;
    // 全店預設可能已改變，讓資料庫依當下預設處理，不能把已保存值的反面視為預設。
    next.addAll(permLinked(k, on));
    // 開關關掉＝回到「只看昨天和今天」（不存東西）；要完全不給看，另外選
    final recent = !on && !hide && permHasRecent(_m.role, k, staffMoney: _staffMoney);
    if (recent) next.remove(k);
    final a = permArea(k)!;
    // 依「現在這樣他能做什麼」講結果，不講技術名詞
    _save(next,
        label: _label,
        busy: k,
        hidden: hide ? k : null,
        okText: '已儲存：$_name${on ? a.on : recent ? a.recent! : a.off}${permLinkedNote(k, on, otherWas: otherWas)}');
  }

  String get _name => _m.displayName.isEmpty ? '他' : _m.displayName;

  Future<void> _resetAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('全部恢復成身分預設？'),
        content: Text('「$_name」的開關會回到「${roleLabel(_m.role)}」原本能看、能做的樣子。稱呼會保留。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('恢復')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _save(const {}, label: _label, busy: 'reset', okText: '已恢復成${roleLabel(_m.role)}的預設');
  }

  Future<void> _editLabel() async {
    final ctl = TextEditingController(text: _label ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('稱呼'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('名單上會顯示這個，取代「${roleLabel(_m.role)}」。例如：會計、外場主管。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
          const SizedBox(height: 8),
          TextField(
            key: const Key('perm-label-field'),
            controller: ctl,
            autofocus: true,
            maxLength: 12,
            decoration: const InputDecoration(hintText: '不填就顯示原本的身分'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: const Text('儲存')),
        ],
      ),
    );
    if (result == null || !mounted) return;
    final next = result.isEmpty ? null : result;
    if (next == _label) return;
    await _save(_perms, label: next, busy: 'label', okText: next == null ? '已拿掉稱呼' : '稱呼改成「$next」');
  }

  @override
  Widget build(BuildContext context) {
    final adjusted = _perms.keys.toSet();
    final roleText = _label ?? roleLabel(_m.role);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('權限')),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
          // 他是誰
          SectionCard(
            child: Row(children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: AppColors.cardHigh,
                child: Text(_m.displayName.isEmpty ? '?' : _m.displayName.characters.first,
                    style: TextStyle(color: AppColors.primary, fontSize: AppType.title)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_m.displayName, style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
                  const SizedBox(height: 2),
                  Text(
                      [
                        _label != null ? '$roleText（${roleLabel(_m.role)}）' : roleText,
                        widget.shiftName != null ? '班表上是「${widget.shiftName}」' : '不在班表上',
                        if (!_m.active) '已停權',
                      ].join('・'),
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          _statusLine(adjusted),
          if (_editable) ...[
            ListTile(
              key: const Key('perm-label'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              leading: const Icon(Icons.sell_outlined),
              title: Text(_label == null ? '加一個稱呼（選填）' : '稱呼：$_label'),
              trailing: _saving == 'label'
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.edit_outlined, size: 20),
              onTap: _saving != null ? null : _editLabel,
            ),
          ],
          if (!_m.kiosk)
            ReadOnlyGate(
              label: '權限開關',
              child: PermSwitchList(
                role: _m.role,
                values: _isOwnerTarget ? {for (final a in permAreas) a.key: true} : _effective,
                adjusted: adjusted,
                busyKey: _saving,
                onChanged: _editable ? _toggle : null,
                recent: {
                  if (!_isOwnerTarget)
                    for (final a in permAreas)
                      if (permHasRecent(_m.role, a.key, staffMoney: _staffMoney)) a.key: !_perms.containsKey(a.key),
                },
                onRecent: _editable ? (k, recent) => _toggle(k, false, hide: !recent) : null,
              ),
            ),
          if (_editable && adjusted.isNotEmpty) ...[
            const SizedBox(height: 16),
            ReadOnlyGate(
              label: '全部恢復成身分預設',
              child: OutlinedButton.icon(
                key: const Key('perm-reset'),
                icon: const Icon(Icons.restart_alt, size: 18),
                label: Text('全部恢復成${roleLabel(_m.role)}的預設'),
                onPressed: _saving != null ? null : _resetAll,
              ),
            ),
          ],
          if (widget.canManage) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              key: const Key('perm-manage'),
              icon: const Icon(Icons.manage_accounts_outlined, size: 18),
              label: Text(_m.active ? '改身分、停權、重設密碼' : '恢復權限'),
              onPressed: _saving != null ? null : () => Navigator.of(context).pop('member'),
            ),
            if (_m.active)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text('改身分會重設權限。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ),
          ],
          const SizedBox(height: 16),
          Text('權限儲存後立即生效。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
        ]),
      ),
    );
  }

  /// 一行講現在的狀態：照身分預設／調過幾項；不能調的講為什麼
  Widget _statusLine(Set<String> adjusted) {
    final (IconData icon, String text, Color? color) = switch (null) {
      _ when _isOwnerTarget => (Icons.verified_user_outlined, '老闆什麼都看得到，不用調', null),
      _ when _m.kiosk => (Icons.tablet_mac_outlined, '店裡打卡平板的帳號只能打卡，不用調', null),
      _ when !_m.active => (Icons.block, '已停權，恢復權限後才能調', AppColors.warn),
      _ when !_viewerIsOwner => (Icons.lock_outline, '只有老闆能調整權限', null),
      _ when adjusted.isEmpty => (Icons.check_circle_outline, '照「${roleLabel(_m.role)}」的預設，還沒調過', null),
      _ => (Icons.tune, '調過 ${adjusted.length} 項（標「已調整」的），其他照「${roleLabel(_m.role)}」預設', AppColors.warn),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
      child: Row(children: [
        Icon(icon, size: 18, color: color ?? AppColors.muted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text,
              key: const Key('perm-status'),
              style: TextStyle(fontSize: AppType.small, color: color ?? AppColors.muted, fontWeight: AppFont.label)),
        ),
      ]),
    );
  }
}
