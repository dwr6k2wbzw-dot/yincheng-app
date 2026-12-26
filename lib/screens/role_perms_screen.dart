import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/perm_switches.dart';
import '../widgets/read_only.dart';
import '../widgets/role_picker.dart';
import '../widgets/unsaved_guard.dart';

/// 各身分的預設權限（ops 0377，老闆 2026-12-26「每個職位給老闆自己選擇什麼資訊要開放給哪個職位看」）：
/// 新增員工、邀請、改身分都從這裡開始；存的時候選現在的人要不要一起改。只有老闆進得來（員工頁那一列）
class RolePermsScreen extends StatefulWidget {
  const RolePermsScreen({super.key, required this.membership});
  final Membership membership;

  @override
  State<RolePermsScreen> createState() => _RolePermsScreenState();
}

class _RolePermsScreenState extends State<RolePermsScreen> {
  RolePermsDraft? _draft;
  Object? _error;
  Role _role = defaultRoles.first;
  bool _busy = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await AppScope.of(context).repo.roleDefaults(widget.membership.storeId);
      if (!mounted) return;
      setState(() {
        _error = d == null ? Exception('message: 系統正在更新，請過幾分鐘再試一次,') : null;
        _draft = d == null ? null : RolePermsDraft(d);
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save(RolePermsDraft draft) async {
    setState(() => _busy = true);
    await saveRoleDefault(context, store: widget.membership, draft: draft, role: _role, onReload: _load);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final draft = _draft;
    return UnsavedGuard(
      dirty: () => _draft?.touched ?? false,
      busy: _busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('各身分的預設權限')),
        body: draft == null
            ? (_error == null
                ? const Center(child: CircularProgressIndicator())
                : ErrorView(
                    message: friendlyError(_error!),
                    onRetry: () {
                      setState(() => _error = null);
                      _load();
                    }))
            : _body(draft),
      ),
    );
  }

  Widget _body(RolePermsDraft draft) {
    final d = draft.defaultOf(_role)!;
    final name = roleLabel(_role);
    final diff = draft.changed(_role);
    return Column(children: [
      Expanded(
        child: AbsorbPointer(
          absorbing: _busy,
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final r in defaultRoles)
                ChoiceChip(
                  key: Key('role-default-tab-${r.name}'),
                  label: Text(roleLabel(r)),
                  selected: _role == r,
                  onSelected: (_) => setState(() => _role = r),
                ),
            ]),
            const SizedBox(height: 6),
            Text(
                '新增$name、把人改成$name，一開始就是這樣。只想調一個人，到員工名單點他的名字。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
            ReadOnlyGate(
              label: '權限開關',
              child: PermSwitchList(
                key: ValueKey('role-default-${_role.name}'),
                role: _role,
                state: draft.now(_role),
                adjusted: diff.keys.toSet(),
                adjustedText: '還沒儲存',
                onChanged: (k, on) => setState(() => draft.toggle(_role, k, on)),
                onRecent: (k, recent) => setState(() => draft.chooseRecent(_role, k, recent)),
              ),
            ),
            if (permDiff(draft.now(_role), d.builtin).isNotEmpty) ...[
              const SizedBox(height: 12),
              ReadOnlyGate(
                label: '恢復成一開始的樣子',
                child: OutlinedButton.icon(
                  key: const Key('role-default-builtin'),
                  icon: const Icon(Icons.restart_alt, size: 18),
                  label: const Text('恢復成一開始的樣子'),
                  onPressed: () => setState(() => draft.reset(_role, d.builtin)),
                ),
              ),
            ],
          ]),
        ),
      ),
      if (diff.isNotEmpty)
        RolePermsBar(
          title: '$name還沒儲存',
          diff: diff,
          onReset: _busy ? null : () => setState(() => draft.reset(_role)),
          primary: ReadOnlyGate(
            label: '儲存預設',
            child: FilledButton(
              key: const Key('role-default-go'),
              onPressed: _busy ? null : () => _save(draft),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              child: _busy
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('儲存', style: TextStyle(fontSize: AppType.title)),
            ),
          ),
        ),
    ]);
  }
}
