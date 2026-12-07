import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/account_delete.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../theme.dart';
import 'plan_screen.dart';
import 'push_settings_screen.dart' show signOutWithCleanup;

/// 自己刪除 App 帳號（公版，ops 0190，老闆 2026-12-04，#13）。
/// 先問資料庫擋在哪裡（還在當老闆、店沒申請刪除；打卡平板的公用帳號）；可以刪才出現確認欄位，
/// 一定要打「刪除帳號」四個字才按得下去。刪掉之後自動登出。
/// membership：從主畫面進來時是目前這家店（老闆被擋時給「前往方案與付款」）；還沒有店的人是 null。
class DeleteAccountScreen extends StatefulWidget {
  const DeleteAccountScreen({super.key, this.membership});
  final Membership? membership;
  @override
  State<DeleteAccountScreen> createState() => _DeleteAccountScreenState();
}

const _confirmWord = '刪除帳號';

class _DeleteAccountScreenState extends State<DeleteAccountScreen> {
  final _confirm = TextEditingController();
  AccountDeleteCheck? _check;
  String? _loadError;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final c = await AppScope.of(context).repo.accountDeleteCheck();
      if (mounted) setState(() => _check = c);
    } catch (e) {
      if (mounted) setState(() => _loadError = friendlyError(e));
    }
  }

  Future<void> _delete() async {
    if (_confirm.text.trim() != _confirmWord || _busy) return;
    final state = AppScope.of(context);
    final nav = Navigator.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await state.repo.deleteMyAccount();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
      return;
    }
    if (mounted) {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (c) => AlertDialog(
          title: const Text('帳號已刪除'),
          content: const Text('謝謝你用過掌櫃。'),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('好'))],
        ),
      );
    }
    // 帳號已經不在了：一定登出（這一頁不在了也一樣）；跟伺服器說不上話也沒關係，手機這邊照樣清掉
    nav.popUntil((r) => r.isFirst);
    try {
      await signOutWithCleanup(state.repo);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = _check;
    // 刪除中不能返回（返回了就不知道刪成功沒有）
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
      appBar: AppBar(title: const Text('刪除帳號')),
      body: c == null
          ? Center(
              child: _loadError == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(_loadError!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        OutlinedButton(onPressed: _load, child: const Text('再試一次')),
                      ]),
                    ),
            )
          : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              if ((state.repo.currentUserEmail ?? '').isNotEmpty) ...[
                Text('帳號：${state.repo.currentUserEmail}', style: TextStyle(color: AppColors.muted)),
                const SizedBox(height: 12),
              ],
              ..._body(c, state),
            ]),
      ),
    );
  }

  List<Widget> _body(AccountDeleteCheck c, AppState state) {
    final blocked = accountDeleteBlockText(c);
    if (blocked != null) {
      final m = widget.membership;
      final ownerHere = m != null && m.role == Role.owner && c.blockers.any((b) => b.reason == 'owner' && b.storeId == m.storeId);
      return [
        _note(blocked, AppColors.warn),
        if (ownerHere) ...[
          const SizedBox(height: 12),
          OutlinedButton(
            // 從方案與付款回來重新檢查（可能已經申請刪除店家了；Codex P2）
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlanScreen(membership: m)));
              if (mounted) await _load();
            },
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: const Text('前往方案與付款'),
          ),
        ],
      ];
    }
    final stores = [for (final m in state.memberships) m.storeName];
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('刪除之後', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
            const SizedBox(height: 8),
            _line('這個帳號馬上刪除，不能再登入，也不能復原。'),
            _line(stores.isEmpty ? '你目前沒有加入任何店。' : '你會離開所有的店（${stores.join('、')}）。'),
            _line('店家保存的資料（班表、打卡紀錄、薪資單）屬於店家，不會跟著刪；要刪請找老闆。'),
            _line('同意條款的紀錄依隱私權政策保留 1 年後刪除。'),
          ]),
        ),
      ),
      if (c.closingStores.isNotEmpty) ...[
        const SizedBox(height: 12),
        _note('${[for (final n in c.closingStores) '「$n」'].join('、')}已經申請刪除。你的帳號刪掉之後，就沒有人能恢復了。',
            AppColors.bad),
      ],
      const SizedBox(height: 20),
      TextField(
        controller: _confirm,
        enabled: !_busy,
        onChanged: (_) => setState(() => _error = null),
        onSubmitted: (_) => _delete(),
        decoration: InputDecoration(
          labelText: '輸入「$_confirmWord」確認',
          errorText: _error,
          errorMaxLines: 4,
        ),
      ),
      const SizedBox(height: 16),
      FilledButton(
        onPressed: _confirm.text.trim() == _confirmWord && !_busy ? _delete : null,
        style: FilledButton.styleFrom(backgroundColor: AppColors.bad, minimumSize: const Size.fromHeight(52)),
        child: _busy
            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
            : const Text('永久刪除我的帳號'),
      ),
    ];
  }

  Widget _line(String t) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('・', style: TextStyle(height: 1.5)),
          Expanded(child: Text(t, style: const TextStyle(height: 1.5))),
        ]),
      );

  Widget _note(String t, Color color) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Text(t, style: const TextStyle(height: 1.5)),
      );
}
