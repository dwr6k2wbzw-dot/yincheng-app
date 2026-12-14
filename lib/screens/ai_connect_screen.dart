import 'package:flutter/material.dart';

import '../config.dart';

import '../app_state.dart';
import '../data/ai_connect.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../services/open_external.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../data/data_changes.dart';
import '../widgets/copy_button.dart';
import '../widgets/read_only.dart';

/// 外面的 AI 要接上時，Supabase 把人帶回 App（網址帶 ?authorization_id=）：主畫面讀到店家清單就打開同意頁
String? pendingAiAuth = authorizationIdOf(Uri.base);

/// 接到我的 AI（ops 0238，老闆 2026-12-10；兩家店和公版，老闆、店長）
class AiConnectScreen extends StatefulWidget {
  const AiConnectScreen({super.key, required this.membership, this.embedded = false});
  final Membership membership;

  /// 放在「AI」頁裡（`AiHubScreen`）：不另外放標題列
  final bool embedded;

  @override
  State<AiConnectScreen> createState() => _AiConnectScreenState();
}

class _AiConnectScreenState extends State<AiConnectScreen> {
  bool? _enabled;
  bool _loaded = false;
  List<AiGrant> _grants = const [];
  List<AiConnectLog> _log = const [];
  Object? _error;
  final _busy = <String>{};

  String get _sid => widget.membership.storeId;
  bool get _owner => widget.membership.role == Role.owner;
  Repository get _repo => AppScope.of(context).repo;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final enabled = await _repo.aiConnectEnabled(_sid);
      final grants = await _repo.aiGrants();
      final log = _owner && enabled != null
          ? await _repo.aiConnectLog(_sid)
          : const <AiConnectLog>[];
      if (!mounted) return;
      setState(() {
        _enabled = enabled;
        _grants = grants;
        _log = log;
        _loaded = true;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(String key, Future<void> Function() f,
      {String? done}) async {
    if (_busy.contains(key)) return;
    setState(() => _busy.add(key));
    try {
      await f();
      if (done != null && mounted) showMessage(context, done, top: true);
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Future<void> _revoke(AiGrant g) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('中斷「${g.name}」？'),
        content: const Text('中斷之後它就查不到、也改不了你的店；要再用，回到那個 AI 重新連接、按允許。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消')),
          FilledButton(
              key: const Key('ai-revoke-go'),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('中斷')),
        ],
      ),
    );
    if (ok != true) return;
    await _run('revoke-${g.clientId}', () => _repo.revokeAiGrant(g.clientId),
        done: '已經中斷');
  }

  Widget _muted(String t, {double top = 0}) => Padding(
        padding: EdgeInsets.only(top: top),
        child: Text(t,
            style: TextStyle(
                color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
      );

  Widget _title(String t) => Text(t,
      style: TextStyle(
          color: AppColors.text,
          fontSize: AppType.body,
          fontWeight: FontWeight.w600));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: widget.embedded ? null : AppBar(title: const Text('接到我的 AI')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            _muted('用你自己的 Claude 或 ChatGPT 查、新增、修改、刪除這家店的資料，能動的範圍跟你在 App 裡一樣；每一次改了什麼都會記下來，老闆在這頁下面「最近 AI 做了什麼」點進去可以改回。'),
            const SizedBox(height: 12),
            if (_error != null)
              ErrorView(message: friendlyError(_error!), onRetry: _load)
            else if (!_loaded)
              const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: CircularProgressIndicator()))
            else if (_enabled == null)
              _muted('這個功能還沒開通，請稍後再打開這一頁。')
            else ...[
              _switchCard(),
              const SizedBox(height: 12),
              _urlCard(),
              const SizedBox(height: 12),
              _grantsCard(),
              if (_owner) ...[const SizedBox(height: 12), _logCard()],
              const SizedBox(height: 16),
              _muted('你問的問題和查到的資料會傳給那家 AI 公司處理；客人的電話、訂位備註不會給它。'
                  '試用結束只能看的時候，AI 也只能查、不能改。'),
            ],
          ],
        ),
      ),
    );
  }

  Widget _switchCard() {
    final on = _enabled == true;
    if (!_owner) {
      return SectionCard(
        child: Row(children: [
          Icon(on ? Icons.check_circle_outline : Icons.block,
              color: on ? AppColors.primary : AppColors.muted),
          const SizedBox(width: 12),
          Expanded(child: _title(on ? '老闆已經打開，這家店可以接' : '老闆還沒打開這家店，打開後才能接')),
        ]),
      );
    }
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _title('讓這家店可以接'),
            _muted(on ? '老闆、店長都可以把自己的 AI 接上這家店' : '關著的時候，誰的 AI 都查不到這家店', top: 4),
          ]),
        ),
        const SizedBox(width: 8),
        Switch(
          key: const Key('ai-connect-switch'),
          value: on,
          onChanged: _busy.contains('switch')
              ? null
              : (v) => _run('switch', () => _repo.setAiConnectEnabled(_sid, v), done: v ? '已經打開' : '已經關掉'),
        ),
      ]),
    );
  }

  String _guide = aiConnectGuides.first.name;

  Widget _urlCard() {
    final url = aiConnectUrl();
    final g = aiConnectGuides.firstWhere((x) => x.name == _guide);
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title('怎麼接'),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<String>(
            key: const Key('ai-guide-pick'),
            showSelectedIcon: false,
            segments: [
              for (final x in aiConnectGuides)
                ButtonSegment(value: x.name, label: Text(x.name, key: Key('ai-guide-${x.name}'))),
            ],
            selected: {_guide},
            onSelectionChanged: (v) => setState(() => _guide = v.first),
          ),
        ),
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
          decoration: BoxDecoration(
            color: AppColors.cardHigh,
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Row(children: [
            Expanded(
              child: Text(url,
                  key: const Key('ai-connect-url'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.4)),
            ),
            CopyButton(key: const Key('ai-connect-copy'), text: url, label: '複製'),
          ]),
        ),
        for (var i = 0; i < g.steps.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.line)),
                child: Text('${i + 1}', style: TextStyle(color: AppColors.text, fontSize: 12)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(g.steps[i],
                      key: Key('ai-step-$i'),
                      style: TextStyle(color: AppColors.text, fontSize: AppType.small, height: 1.5)),
                  // 第 2 步：直接打開那個設定頁（老闆 2026-12-10「直接給連結」）
                  if (i == 1)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: OutlinedButton.icon(
                        key: Key('ai-open-${g.name}'),
                        onPressed: () => openExternal(g.link),
                        icon: const Icon(Icons.open_in_new, size: 18),
                        label: Text(g.linkLabel),
                      ),
                    ),
                ]),
              ),
            ]),
          ),
        _muted(g.after, top: 12),
      ]),
    );
  }

  Widget _grantsCard() => SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _title('你接上的 AI'),
          if (_grants.isEmpty)
            _muted('還沒有。照上面的步驟接好，這裡就會出現。', top: 6)
          else
            for (final g in _grants)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(children: [
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(g.name,
                              style: TextStyle(
                                  color: AppColors.text,
                                  fontSize: AppType.body)),
                          if (g.grantedAt != null)
                            _muted('${dateText(g.grantedAt!)}允許'),
                        ]),
                  ),
                  TextButton(
                    key: Key('ai-revoke-${g.clientId}'),
                    onPressed: _busy.contains('revoke-${g.clientId}')
                        ? null
                        : () => _revoke(g),
                    child: const Text('中斷'),
                  ),
                ]),
              ),
        ]),
      );

  Widget _logCard() => SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _title('最近 AI 做了什麼'),
          if (_log.isEmpty)
            _muted('還沒有紀錄。', top: 6)
          else
            for (final l in _log.take(30))
              _logRow(l),
        ]),
      );

  Widget _logRow(AiConnectLog l) {
    final row = Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 92,
                        child: Text('${dateText(l.at)} ${_hm(l.at)}',
                            style: TextStyle(
                                color: AppColors.muted,
                                fontSize: AppType.small)),
                      ),
                      Expanded(
                        child: Text(
                          [
                            if (l.userName.isNotEmpty) l.userName,
                            l.toolLabel,
                            if (l.tool == 'query')
                              aiSourceLabel(l.detail)
                            else if ((l.detail ?? '').isNotEmpty)
                              l.detail!,
                          ].join('・'),
                          style: TextStyle(
                              color: l.write ? AppColors.primary : AppColors.text,
                              fontSize: AppType.small,
                              height: 1.4),
                        ),
                      ),
                      if (l.hasChanges)
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Text(l.undoneAt != null ? '已改回' : '改了 ${l.changes} 筆 ›',
                              style: TextStyle(
                                  color: l.undoneAt != null ? AppColors.muted : AppColors.primary,
                                  fontSize: AppType.small,
                                  fontWeight: FontWeight.w600)),
                        ),
                    ]),
              );
    if (!l.hasChanges) return row;
    return InkWell(
      key: Key('ai-log-${l.id}'),
      onTap: () => _openChanges(l),
      child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 44), child: row),
    );
  }

  /// 這一次 AI 改了什麼；還沒改回的可以一鍵改回（ops 0250）
  Future<void> _openChanges(AiConnectLog l) async {
    final undone = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _AiCallSheet(log: l, repo: _repo),
    );
    if (undone == true) await _load();
  }
}

class _AiCallSheet extends StatefulWidget {
  const _AiCallSheet({required this.log, required this.repo});
  final AiConnectLog log;
  final Repository repo;
  @override
  State<_AiCallSheet> createState() => _AiCallSheetState();
}

class _AiCallSheetState extends State<_AiCallSheet> {
  List<AiCallChange>? _rows;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await widget.repo.aiCallChanges(widget.log.id!);
      if (mounted) setState(() => _rows = r);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _undo() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('改回這一次？'),
        content: const Text('AI 這一次新增的會刪掉、改的放回原本的樣子、刪掉的放回來。之後又被人改過的那幾筆不會動。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(key: const Key('ai-undo-go'), onPressed: () => Navigator.pop(c, true), child: const Text('改回')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final r = await widget.repo.undoAiCall(widget.log.id!);
      // 營收、進貨、班表這些分頁看過的留著舊資料：叫它們重讀（Codex P2；面板先被關掉也要叫）
      markOverviewDataChanged();
      markSettingsChanged();
      if (!mounted) return;
      Navigator.pop(context, true);
      showMessage(context, r.skipped == 0 ? '已改回 ${r.done} 筆' : '已改回 ${r.done} 筆，${r.skipped} 筆沒有動（之後又被改過或沒辦法改回）',
          top: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showMessage(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.log;
    final rows = _rows;
    final note = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Text('${l.userName.isEmpty ? '' : '${l.userName}・'}${l.toolLabel}',
                style: TextStyle(color: AppColors.text, fontSize: AppType.body, fontWeight: FontWeight.w600)),
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 12),
              child: Text('${dateText(l.at)} ${_hm(l.at)}${l.undoneAt != null ? '・${dateText(l.undoneAt!)} ${_hm(l.undoneAt!)} 已改回' : ''}',
                  style: note),
            ),
            if (_error != null)
              Text(friendlyError(_error!), style: TextStyle(color: AppColors.bad, fontSize: AppType.small))
            else if (rows == null)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            else ...[
              for (final c in rows)
                Padding(
                  key: Key('ai-change-${c.id}'),
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${c.opLabel}・${c.title}',
                        style: TextStyle(
                            color: c.undoneAt != null ? AppColors.muted : AppColors.text,
                            fontSize: AppType.small,
                            fontWeight: FontWeight.w600,
                            height: 1.4,
                            decoration: c.undoneAt != null ? TextDecoration.lineThrough : null)),
                    for (final d in c.diffs) Text(d, style: note),
                    if ((c.undoNote ?? '').isNotEmpty) Text(c.undoNote!, style: TextStyle(color: AppColors.warn, fontSize: AppType.small, height: 1.5)),
                  ]),
                ),
              const SizedBox(height: 8),
              if (l.undoneAt == null)
                ReadOnlyGate(
                  child: FilledButton(
                    key: const Key('ai-undo'),
                    onPressed: _busy ? null : _undo,
                    child: Text(_busy ? '改回中…' : '改回這一次'),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

String _hm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// 外面的 AI 要接上：問這個人要不要允許（只有在某家店當老闆或店長的人才能允許）
class AiConsentScreen extends StatefulWidget {
  const AiConsentScreen({super.key, required this.authorizationId});
  final String authorizationId;

  @override
  State<AiConsentScreen> createState() => _AiConsentScreenState();
}

class _AiConsentScreenState extends State<AiConsentScreen> {
  AiAuthRequest? _req;
  Object? _error;
  bool _busy = false;
  bool _sure = false; // 不是官方網址時，勾了「確定是我自己接的」才能按允許

  Repository get _repo => AppScope.of(context).repo;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final r = await _repo.aiAuthRequest(widget.authorizationId);
      if (!mounted) return;
      final again = r.alreadyApproved;
      if (again != null && again.isNotEmpty) {
        goTo(again); // 之前已經允許過：直接回去
        return;
      }
      setState(() {
        _req = r;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _decide(bool approve) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (approve) {
        // 送出前再跟資料庫確認一次身分（Codex P2：手機裡存的店家清單可能是舊的）
        final fresh = await _repo.myMemberships();
        if (!fresh.any((m) => m.isManager)) {
          throw Exception('message: 你現在在每家店都不是老闆或店長，不能接,');
        }
      }
      final url = await _repo.aiAuthDecide(widget.authorizationId, approve);
      if (!mounted) return;
      if (url.isEmpty) {
        // 示範版：沒有要回去的地方
        Navigator.of(context).pop();
        showMessage(context, approve ? '已經允許（示範）' : '已經拒絕（示範）', top: true);
        return;
      }
      goTo(url);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, friendlyError(e), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    // 身分還沒跟資料庫確認完（先用手機裡存的清單打開的）不給按允許
    final checking = !state.rolesConfirmed;
    final canApprove = !checking && state.memberships.any((m) => m.isManager);
    final stores = [
      for (final m in state.memberships)
        if (m.role == Role.owner || m.role == Role.manager) m.storeName,
    ];
    final r = _req;
    Widget line(String t) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Icon(Icons.circle, size: 5, color: AppColors.muted)),
            const SizedBox(width: 10),
            Expanded(
                child: Text(t,
                    style: TextStyle(
                        color: AppColors.text,
                        fontSize: AppType.small,
                        height: 1.5))),
          ]),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('接到我的 AI')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          if (_error != null)
            ErrorView(message: friendlyError(_error!), onRetry: _load)
          else if (r == null)
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator()))
          else ...[
            Text('「${r.clientName}」想接上你的帳號',
                key: const Key('ai-consent-title'),
                style: TextStyle(
                    color: AppColors.text,
                    fontSize: AppType.title,
                    fontWeight: FontWeight.w600,
                    height: 1.35)),
            const SizedBox(height: 6),
            Text('允許之後會回到 ${r.redirectHost}',
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            if (!r.isOfficial) ...[
              const SizedBox(height: 16),
              Container(
                key: const Key('ai-consent-warn'),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.bad),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('這不是 Claude 或 ChatGPT 官方的網址',
                          style: TextStyle(
                              color: AppColors.bad,
                              fontSize: AppType.body,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Text(
                          'AI 的名字誰都能自己取。官方的會回到 claude.ai 或 chatgpt.com，這個要回到 ${r.redirectHost.isEmpty ? '不明的網址' : r.redirectHost}。'
                          '不是你剛剛自己在 AI 那邊按連接的，請按「不允許」。',
                          style: TextStyle(
                              color: AppColors.text,
                              fontSize: AppType.small,
                              height: 1.5)),
                      const SizedBox(height: 4),
                      CheckboxListTile(
                        key: const Key('ai-consent-sure'),
                        value: _sure,
                        onChanged: _busy
                            ? null
                            : (v) => setState(() => _sure = v ?? false),
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text('我確定是我自己接的',
                            style: TextStyle(
                                color: AppColors.text,
                                fontSize: AppType.small)),
                      ),
                    ]),
              ),
            ],
            const SizedBox(height: 20),
            SectionCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('它可以',
                        style: TextStyle(
                            color: AppColors.primary,
                            fontSize: AppType.small,
                            fontWeight: FontWeight.w600)),
                    line('照你的話查、新增、修改、刪除店裡的資料（訂位、營收、進貨、班表、薪資、成員…），範圍跟你在 App 裡一樣'),
                    line('每一次改了什麼都會記下來，老闆可以在 App 一鍵改回'),
                    // ops 0256：讀店家信箱（只讀、只有老闆）
                    line('老闆：讀這家店在「信箱與雲端」連好的 Gmail，也能照你的意思把信和附件存進這家店的文件庫（Gmail 只讀，不會寄信、刪信）'),
                    line(stores.isEmpty
                        ? '只能用在你當老闆或店長的店'
                        : '用在：${stores.join('、')}（老闆有打開的店才行）'),
                    const SizedBox(height: 12),
                    Text('它不會',
                        style: TextStyle(
                            color: AppColors.primary,
                            fontSize: AppType.small,
                            fontWeight: FontWeight.w600)),
                    line('看到店裡資料記的電話、Email、身分證、銀行帳號這些個資'),
                    line('打開或關掉這個連接、刪店、新增分店、付款、碰登入密碼和金鑰'),
                  ]),
            ),
            const SizedBox(height: 12),
            Text('隨時可以到右上角 ⋯ →「${AppConfig.selfSignup ? 'AI 營運長' : 'AI'}」中斷。',
                style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.small,
                    height: 1.5)),
            if (checking) ...[
              const SizedBox(height: 12),
              Text('正在確認你的身分…',
                  key: const Key('ai-consent-checking'),
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
            ] else if (!canApprove) ...[
              const SizedBox(height: 12),
              Text('你在每家店都不是老闆或店長，不能接。',
                  key: const Key('ai-consent-no-role'),
                  style: TextStyle(
                      color: AppColors.bad,
                      fontSize: AppType.small,
                      height: 1.5)),
            ],
            const SizedBox(height: 24),
            if (canApprove || checking)
              FilledButton(
                key: const Key('ai-consent-approve'),
                onPressed: _busy || !canApprove || (!r.isOfficial && !_sure)
                    ? null
                    : () => _decide(true),
                child: const Text('允許'),
              ),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('ai-consent-deny'),
              onPressed: _busy ? null : () => _decide(false),
              child: const Text('不允許'),
            ),
          ],
        ],
      ),
    );
  }
}
