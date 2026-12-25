import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/store_owner.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/read_only.dart';
import 'staff_screen.dart';

/// 老闆與移交（公版，ops 0372；只有老闆，測試報告 F-11）：加一位老闆（合夥、夫妻）、把店交給別人（頂讓）、不當老闆了。
/// 對方要先是這家店的店長，在他自己的 App 按接受才算；送出去 7 天內有效，還沒接受之前什麼都不會變。
class StoreOwnerScreen extends StatefulWidget {
  const StoreOwnerScreen({super.key, required this.membership, this.suggest});
  final Membership membership;

  /// 從員工名單點某個店長進來的：不用再選一次人
  final String? suggest;
  @override
  State<StoreOwnerScreen> createState() => _StoreOwnerScreenState();
}

class _StoreOwnerScreenState extends State<StoreOwnerScreen> {
  OwnerState? _s;
  List<MemberInfo> _members = const [];
  bool _loading = true, _busy = false;
  String? _err;

  String get _store => widget.membership.storeId;
  String get _name => widget.membership.storeName;
  Repository get _repo => AppScope.of(context).repo;
  String? get _me => _repo.currentUserId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait<dynamic>([_repo.ownerState(_store), _repo.storeMembers(_store)]);
      if (!mounted) return;
      setState(() {
        _s = r[0] as OwnerState?;
        _members = r[1] as List<MemberInfo>;
        _loading = false;
        _err = _s == null ? '現在讀不到，請晚一點再試。' : null;
      });
    } catch (e) {
      if (!mounted) return;
      if (_notOwner(e)) return _lost();
      setState(() {
        _loading = false;
        _err = friendlyError(e);
      });
    }
  }

  bool _notOwner(Object e) => '$e'.contains('OWNER_ONLY');

  /// 這一頁開著的時候，對方已經接手（或被另一位老闆改回店長）：身分重讀，回主畫面說清楚，不要只跳「只有老闆可以改」
  Future<void> _lost() async {
    final state = AppScope.of(context), nav = Navigator.of(context), messenger = ScaffoldMessenger.of(context);
    final o = _s?.offer;
    await state.refreshRoles();
    nav.popUntil((r) => r.isFirst);
    messenger.showSnackBar(SnackBar(
        content: Text(o != null && o.transfer ? '${o.toName} 已經接手「$_name」，你現在是店長' : '你現在不是「$_name」的老闆了'), behavior: SnackBarBehavior.floating));
  }

  List<MemberInfo> get _owners => [for (final m in _members) if (m.active && m.role == Role.owner) m];
  List<MemberInfo> get _managers => [for (final m in _members) if (m.active && m.role == Role.manager && !m.kiosk) m];
  String _nameOf(String? id) => _members.where((m) => m.userId == id).firstOrNull?.displayName ?? '開這個帳號的老闆';

  /// 送出、取消、改身分共用：按下去的時候鎖住，做完照資料庫回的重畫
  Future<bool> _run(Future<OwnerState?> Function() job, String done) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      final s = await job();
      if (!mounted) return true;
      if (s != null) setState(() => _s = s);
      showMessage(context, done);
      await _load();
      return true;
    } catch (e) {
      if (!mounted) return false;
      if (_notOwner(e)) {
        await _lost();
      } else {
        showMessage(context, friendlyError(e), error: true);
        _load().ignore(); // 對方剛剛回覆了、過期了：照最新的重畫
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<MemberInfo?> _pick(String title) async {
    final s = _managers.where((m) => m.userId == widget.suggest).firstOrNull;
    if (s != null) return s;
    return showModalBottomSheet<MemberInfo>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
            SheetTitle(title),
            for (final m in _managers)
              ListTile(
                key: Key('owner-pick-${m.userId}'),
                contentPadding: EdgeInsets.zero,
                title: Text(m.displayName),
                subtitle: Text('店長・${m.email}', style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pop(c, m),
              ),
          ]),
        ),
      ),
    );
  }

  Future<bool> _ask(String title, List<String> lines, String action, {List<String> linked = const [], bool danger = false}) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          scrollable: true,
          content: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final l in lines) _Dot(l),
            if (linked.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text('這些接的是你自己的帳號，換人之後記得換掉：', style: TextStyle(fontWeight: AppFont.heading)),
              const SizedBox(height: 4),
              for (final l in linked) _Dot(l),
            ],
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(
              key: const Key('owner-confirm'),
              style: danger ? FilledButton.styleFrom(backgroundColor: AppColors.bad, foregroundColor: AppColors.bg) : null,
              onPressed: () => Navigator.pop(c, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _offer({required bool transfer}) async {
    final m = await _pick(transfer ? '把「$_name」交給誰？' : '加誰當老闆？');
    if (m == null || !mounted) return;
    final s = _s!;
    final ok = await _ask(
        transfer ? '把「$_name」交給 ${m.displayName}？' : '加 ${m.displayName} 當老闆？',
        transfer
            ? [
                '他會收到通知和信（${m.email}），7 天內在自己的 App 按接受才算；在那之前什麼都不會變。',
                '他接受之後就是老闆，你改成店長：看不到損益、改不了員工的權限和方案，也不能自己改回來。',
                '資料、員工、方案和到期日都照舊，之後由他付款。',
              ]
            : [
                '他會收到通知和信（${m.email}），7 天內在自己的 App 按接受才算。',
                '接受之後他跟你一樣，看得到、改得到全部：營收、薪資、員工的權限、方案與付款。',
                '之後要把他改回店長、要新增分店，只有${s.meHolder ? '你' : ' ${_nameOf(s.holderId)}'}（開這個帳號的老闆）可以按。',
              ],
        transfer ? '送出移交' : '送出邀請',
        linked: transfer ? ownerLinkedLines(s.linked) : const [],
        danger: transfer);
    if (!ok || !mounted) return;
    await _run(() => _repo.offerOwner(_store, m.userId, transfer: transfer), '送出了，等 ${m.displayName} 回覆');
  }

  Future<void> _cancel(OwnerOffer o) async {
    await _run(() => _repo.cancelOwnerOffer(_store, o.id), o.transfer ? '取消移交了，店還是你的' : '取消邀請了');
  }

  Future<void> _remove(MemberInfo m) async {
    final ok = await _ask('把 ${m.displayName} 改回店長？',
        ['他就看不到損益，改不了員工的權限和方案。他會收到信。', '之後要再加他當老闆，重新邀請一次就好。'], '改回店長', danger: true);
    if (!ok || !mounted) return;
    await _run(() => _repo.removeOwner(_store, m.userId), '${m.displayName} 改回店長了');
  }

  Future<void> _stepDown() async {
    final s = _s!, state = AppScope.of(context), nav = Navigator.of(context), messenger = ScaffoldMessenger.of(context);
    final ok = await _ask(
        '不當「$_name」的老闆了？',
        ['你會改成店長：看不到損益，改不了員工的權限和方案，也不能自己改回來。', if (s.meHolder) '方案和付款交給另一位老闆。', '其他老闆會收到通知和信。'],
        '改成店長',
        linked: s.meHolder ? ownerLinkedLines(s.linked) : const [],
        danger: true);
    if (!ok || !mounted || _busy) return;
    setState(() => _busy = true);
    try {
      await state.repo.stepDownOwner(_store);
      await state.refreshRoles();
      nav.popUntil((r) => r.isFirst);
      messenger.showSnackBar(SnackBar(content: Text('你現在是「$_name」的店長'), behavior: SnackBarBehavior.floating));
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(pageTitle('老闆與移交', _name))),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _err != null
                ? ErrorView(
                    message: _err!,
                    onRetry: () {
                      setState(() => _loading = true);
                      _load();
                    })
                : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: _body(_s!)),
      );

  List<Widget> _body(OwnerState s) {
    final many = _owners.length > 1;
    final offer = s.offer;
    return [
      SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('現在的老闆', style: _head),
          for (final m in _owners)
            ListTile(
              key: Key('owner-row-${m.userId}'),
              contentPadding: EdgeInsets.zero,
              title: Text('${m.displayName}${m.userId == _me ? '（你）' : ''}'),
              subtitle: Text([m.email, if (many && m.userId == s.holderId) '開這個帳號的'].join('・'), style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
              trailing: s.meHolder && m.userId != _me
                  ? TextButton(key: Key('owner-remove-${m.userId}'), onPressed: _busy ? null : () => _remove(m), child: const Text('改回店長'))
                  : null,
            ),
          if (many)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('owner-leave'),
                style: TextButton.styleFrom(foregroundColor: AppColors.bad, padding: EdgeInsets.zero),
                onPressed: _busy ? null : _stepDown,
                child: const Text('不當老闆了…'),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 12),
      if (offer != null) _pending(offer) else ..._actions(s),
    ];
  }

  Widget _pending(OwnerOffer o) => SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.hourglass_top_rounded, size: 20, color: AppColors.warn),
            const SizedBox(width: 8),
            Expanded(child: Text(o.transfer ? '等 ${o.toName} 接手' : '等 ${o.toName} 接受當老闆', key: const Key('owner-pending'), style: _head)),
          ]),
          const SizedBox(height: 6),
          _muted('已經寄信、傳通知給他，他打開掌燈也會看到。${o.expiresAt == null ? '' : '${DateFormat('M/d').format(o.expiresAt!)} 前按接受都可以；'}還沒接受之前什麼都不會變。'),
          const SizedBox(height: 12),
          OutlinedButton(
              key: const Key('owner-cancel'),
              onPressed: _busy ? null : () => _cancel(o),
              child: Text(o.transfer ? '取消移交' : '取消邀請')),
        ]),
      );

  List<Widget> _actions(OwnerState s) {
    final none = _managers.isEmpty;
    Widget card(String title, String desc, Widget? action) => SectionCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: _head),
            const SizedBox(height: 6),
            _muted(desc),
            if (action != null) ...[const SizedBox(height: 12), ReadOnlyGate(label: title, child: action)],
          ]),
        );
    return [
      if (none) ...[
        SectionCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('先請對方加入，當這家店的店長', style: _head),
            const SizedBox(height: 6),
            _muted('要加老闆、要把店交給他，都要先有他的帳號。到「員工」邀請他（身分選店長），或把他的身分改成店長，再回來這裡。'),
            const SizedBox(height: 12),
            OutlinedButton(
              key: const Key('owner-go-staff'),
              onPressed: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StaffScreen(membership: widget.membership)));
                if (mounted) _load();
              },
              child: const Text('到「員工」'),
            ),
          ]),
        ),
        const SizedBox(height: 12),
      ],
      card(
          '加一位老闆',
          '合夥、夫妻一起顧店用。他跟你一樣，看得到、改得到全部：營收、薪資、員工的權限、方案與付款。',
          none
              ? null
              : FilledButton.tonal(key: const Key('owner-add'), onPressed: _busy ? null : () => _offer(transfer: false), child: const Text('加一位老闆'))),
      const SizedBox(height: 12),
      card(
          '把店交給別人',
          !s.meHolder
              ? '頂讓、換人經營用。只有開這個帳號的老闆（${_nameOf(s.holderId)}）可以按；你自己不做了，按上面的「不當老闆了」。'
              : s.stores > 1
                  ? '頂讓、換人經營用。你有 ${s.stores} 家店，方案和付款是一起算的，要一家一家交：先到每一家店把他加成老闆，再到每一家店按「不當老闆了」。'
                  : '頂讓、換人經營用。他變成老闆，你改成店長；資料、員工、方案和到期日都照舊，之後由他付款。'
                      '${_owners.length > 1 ? '要交給現在的另一位老闆，按上面的「不當老闆了」就好。' : ''}',
          none || !s.meHolder || s.stores > 1
              ? null
              : OutlinedButton(key: const Key('owner-transfer'), onPressed: _busy ? null : () => _offer(transfer: true), child: const Text('把店交給別人'))),
    ];
  }

  static const _head = TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading);
  Widget _muted(String t) => Text(t, style: TextStyle(color: AppColors.muted, height: 1.5));
}

/// 一行一件事，前面一個小點
class _Dot extends StatelessWidget {
  const _Dot(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 9, right: 8),
            child: Container(width: 4, height: 4, decoration: BoxDecoration(color: AppColors.muted, shape: BoxShape.circle)),
          ),
          Expanded(child: Text(text, style: const TextStyle(height: 1.5))),
        ]),
      );
}

/// 有人想加我當老闆、把店交給我（ops 0372）：打開 App 問一次。回 null＝晚點再說（下次打開再問）
Future<bool?> showOwnerInvite(BuildContext context, OwnerInvite invite) =>
    showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _OwnerInviteDialog(invite));

class _OwnerInviteDialog extends StatefulWidget {
  const _OwnerInviteDialog(this.invite);
  final OwnerInvite invite;
  @override
  State<_OwnerInviteDialog> createState() => _OwnerInviteDialogState();
}

class _OwnerInviteDialogState extends State<_OwnerInviteDialog> {
  bool _busy = false;
  String? _err;

  Future<void> _answer(bool yes) async {
    if (_busy) return;
    final nav = Navigator.of(context), repo = AppScope.of(context).repo;
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      await repo.answerOwnerInvite(widget.invite.id, yes);
      nav.pop(yes);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _err = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.invite;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        key: const Key('owner-invite'),
        title: Text(i.title),
        scrollable: true,
        content: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final l in i.after) _Dot(l),
          if (i.expiresAt != null)
            Text('${DateFormat('M/d').format(i.expiresAt!)} 前有效', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          if (_err != null) ...[
            const SizedBox(height: 8),
            Semantics(liveRegion: true, child: Text(_err!, style: TextStyle(color: AppColors.bad, height: 1.5))),
          ],
        ]),
        actions: [
          TextButton(key: const Key('owner-invite-later'), onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('晚點再說')),
          TextButton(key: const Key('owner-invite-no'), onPressed: _busy ? null : () => _answer(false), child: const Text('不要')),
          FilledButton(key: const Key('owner-invite-yes'), onPressed: _busy ? null : () => _answer(true), child: Text(_busy ? '處理中…' : '接受')),
        ],
      ),
    );
  }
}

/// 接手之後：還接著原本老闆帳號的東西，一次列給他看（沒有就不跳）
Future<void> showOwnerLinked(BuildContext context, String storeName, List<String> linked) async {
  final lines = ownerLinkedLines(linked);
  if (lines.isEmpty) return;
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('「$storeName」交給你了'),
      scrollable: true,
      content: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('這些還接著原本老闆的帳號，找時間換成你自己的：', style: TextStyle(height: 1.5)),
        const SizedBox(height: 6),
        for (final l in lines) _Dot(l),
      ]),
      actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('知道了'))],
    ),
  );
}
