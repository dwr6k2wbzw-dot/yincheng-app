import 'package:yincheng_ops/zg_now.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import '../data/community.dart';
import '../data/repository.dart' show friendlyError;
import '../theme.dart';
import 'community_access.dart';
import '../widgets/common.dart';
import 'community_posts.dart';

/// 掌櫃商圈第 2 階段（ops 0310）：訊息。別人邀你的放上面，按接受才開對話；
/// 對話不是即時連線，打開時每 20 秒問一次（收件匣 30 秒），手機鎖定、切到別頁就停。
/// 2026-12-23（ops 0359）：最上面多「新留言」——我的貼文有新留言、別人回覆我的留言，點進去看過就消；
/// 對方剛接受邀請的對話寫「接受了你的邀請」。

class CommunityInboxView extends StatefulWidget {
  const CommunityInboxView({super.key, required this.storeId, required this.api, required this.onChanged});
  final String storeId;
  final CommunityApi api;
  final Future<void> Function() onChanged;
  @override
  State<CommunityInboxView> createState() => _CommunityInboxViewState();
}

class _CommunityInboxViewState extends State<CommunityInboxView>
    with AutomaticKeepAliveClientMixin, CommunityVisibility<CommunityInboxView> {
  List<CommunityThread>? _threads;
  List<CommunityUnseen> _unseen = const [];
  String? _error;
  final _busy = <String>{};
  int _loadVersion = 0;
  Timer? _timer;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    watchCommunity(widget.storeId, () {
      setState(() {
        _threads = null;
        _unseen = const [];
      });
      _load();
    }, list: CommunityChange.inbox);
    _load();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && TickerMode.valuesOf(context).enabled) _load(quiet: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!mounted) return;
    final version = ++_loadVersion;
    if (!quiet) setState(() => _error = null);
    try {
      final (t, u) = await (widget.api.inbox(widget.storeId), widget.api.unseen(widget.storeId)).wait;
      if (version != _loadVersion) return;
      if (mounted) {
        setState(() {
          _threads = t;
          _unseen = u;
          _error = null;
        });
      }
    } catch (_) {
      if (!mounted || version != _loadVersion) return;
      setState(() {
        _threads = null;
        _unseen = const [];
        _error = '未能更新訊息，請確認連線及商圈權限。';
      });
    }
  }

  Future<void> _answer(CommunityThread t, bool accept) async {
    setState(() => _busy.add(t.id));
    try {
      final next = await widget.api.answerInvite(widget.storeId, t.id, accept);
      if (!mounted) return;
      await _load();
      await widget.onChanged();
      if (!mounted) return;
      if (accept) {
        await _open(next);
      } else {
        showMessage(context, '已婉拒，對方 30 天內不能再邀請你');
      }
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(t.id));
    }
  }

  Future<void> _open(CommunityThread t) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CommunityThreadScreen(storeId: widget.storeId, api: widget.api, threadId: t.id, preview: t),
    ));
    await _load(quiet: true);
    if (mounted) await widget.onChanged();
  }

  Future<void> _openPost(CommunityUnseen u) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CommunityPostScreen(storeId: widget.storeId, api: widget.api, postId: u.postId, toNew: true),
    ));
    await _load(quiet: true);
    if (mounted) await widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final all = _threads;
    if (_error != null && all == null) {
      return communityLoadError(_error!, _load);
    }
    if (all == null) return const Center(child: CircularProgressIndicator());
    final invites = all.where((t) => t.isInvite).toList();
    final rest = all.where((t) => !t.isInvite).toList();
    if (all.isEmpty && _unseen.isEmpty) {
      return const CommunityNotice(
        icon: Icons.forum_outlined,
        title: '還沒有訊息',
        text: '從貼文或名片發出邀請，對方接受後即可私訊。',
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
        if (_unseen.isNotEmpty) ...[
          communityColumn(const _SectionLabel('新留言')),
          communityColumn(_TileCard([for (final u in _unseen) _UnseenTile(u, onTap: () => _openPost(u))])),
          const SizedBox(height: 12),
        ],
        if (invites.isNotEmpty) ...[
          communityColumn(const _SectionLabel('邀請')),
          for (final t in invites) communityColumn(_InviteCard(t, busy: _busy.contains(t.id), onAnswer: (a) => _answer(t, a))),
          const SizedBox(height: 12),
        ],
        if (rest.isNotEmpty) ...[
          communityColumn(const _SectionLabel('對話')),
          communityColumn(_TileCard([for (final t in rest) _ThreadTile(t, onTap: () => _open(t))])),
        ],
      ]),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
        child: Text(text, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontWeight: FontWeight.w500)),
      );
}

/// 一張卡片裡好幾列（新留言、對話），中間一條細線
class _TileCard extends StatelessWidget {
  const _TileCard(this.tiles);
  final List<Widget> tiles;
  @override
  Widget build(BuildContext context) => SectionCard(
        padding: EdgeInsets.zero,
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (final (i, t) in tiles.indexed) ...[
              if (i > 0) Divider(height: 1, indent: 68, color: AppColors.line),
              t,
            ],
          ]),
        ),
      );
}

/// 朱紅底的未讀數字
class _Count extends StatelessWidget {
  const _Count(this.n);
  final int n;
  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 20),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(color: AppColors.seal, borderRadius: BorderRadius.circular(10)),
        child: Text(n > 99 ? '99+' : '$n',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: AppType.caption, fontWeight: FontWeight.w600)),
      );
}

/// 還沒看過的留言（ops 0359）：誰、留了什麼、哪一篇
class _UnseenTile extends StatelessWidget {
  const _UnseenTile(this.u, {required this.onTap});
  final CommunityUnseen u;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
        key: Key('community-unseen-${u.postId}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CommunityAvatar(u.store),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text.rich(
                    TextSpan(children: [
                      TextSpan(text: u.store.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                      TextSpan(text: u.reply ? '　回覆了你' : '　在你的貼文留言', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(u.body,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: AppType.small, fontWeight: FontWeight.w500)),
                const SizedBox(height: 4),
                Text('貼文：${u.postTitle}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
              ]),
            ),
            const SizedBox(width: 8),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(communityAgo(u.at), style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
              const SizedBox(height: 6),
              _Count(u.count),
            ]),
          ]),
        ),
      );
}

/// 別人邀我：卡片上直接接受或婉拒
class _InviteCard extends StatelessWidget {
  const _InviteCard(this.t, {required this.busy, required this.onAnswer});
  final CommunityThread t;
  final bool busy;
  final ValueChanged<bool> onAnswer;
  @override
  Widget build(BuildContext context) {
    final left = 7 - zgNow().difference(t.lastMessageAt).inDays;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            CommunityAvatar(t.partner),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.partner.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text('${t.partner.shortArea}　${t.partner.kindLabel}', style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
              ]),
            ),
            Text(left <= 1 ? '今天過期' : '剩 $left 天', style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
          ]),
          if (t.postTitle != null) ...[
            const SizedBox(height: 10),
            Text('看到你的貼文：${t.postTitle}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
          ],
          if (t.lastBody != null) ...[
            const SizedBox(height: 10),
            Text(t.lastBody!, style: const TextStyle(height: 1.55)),
          ],
          const SizedBox(height: 14),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(key: Key('community-decline-${t.id}'), onPressed: busy ? null : () => onAnswer(false), child: const Text('婉拒')),
            const SizedBox(width: 8),
            FilledButton(key: Key('community-accept-${t.id}'), onPressed: busy ? null : () => onAnswer(true), child: const Text('接受')),
          ]),
        ]),
      ),
    );
  }
}

class _ThreadTile extends StatelessWidget {
  const _ThreadTile(this.t, {required this.onTap});
  final CommunityThread t;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    // 對方剛接受邀請、還沒傳話過來：寫「接受了你的邀請」（ops 0359）
    final note = t.stateNote ?? (t.acceptedNew && t.lastMine ? '接受了你的邀請，可以開始聊了' : null);
    final line = note ?? (t.lastBody == null ? '' : (t.lastMine ? '你：${t.lastBody}' : t.lastBody!));
    final strong = t.unread > 0;
    return InkWell(
      key: Key('community-thread-${t.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(children: [
          CommunityAvatar(t.partner),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t.partner.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w600, color: t.partner.left ? AppColors.muted : AppColors.text)),
              const SizedBox(height: 2),
              Text(line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: AppType.small,
                      color: strong ? AppColors.text : AppColors.muted,
                      fontWeight: strong ? FontWeight.w500 : FontWeight.w400)),
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(communityAgo(t.lastMessageAt), style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
            const SizedBox(height: 6),
            if (strong) _Count(t.unread) else const SizedBox(height: 18),
          ]),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------
// 對話
// ---------------------------------------------------------------------
class CommunityThreadScreen extends StatefulWidget {
  const CommunityThreadScreen({super.key, required this.storeId, required this.api, required this.threadId, this.preview});
  final String storeId;
  final CommunityApi api;
  final String threadId;
  final CommunityThread? preview;
  @override
  State<CommunityThreadScreen> createState() => _CommunityThreadScreenState();
}

class _CommunityThreadScreenState extends State<CommunityThreadScreen> with CommunityVisibility<CommunityThreadScreen> {
  String? _restriction = '確認發言權限中…';
  late CommunityThread? _thread = widget.preview;
  List<CommunityMessage>? _messages;
  bool _more = false;
  String? _error;
  final _text = TextEditingController();
  String _clientId = communityClientId();
  bool _sending = false;
  bool _answering = false;
  int _loadVersion = 0;
  Timer? _timer;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    watchCommunity(widget.storeId, () {
      setState(() {
        _restriction = '正在確認對話狀態…';
        _thread = null;
        _messages = null;
        _more = false;
      });
      _load();
    });
    _load();
    _timer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted && TickerMode.valuesOf(context).enabled) _load(quiet: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!mounted) return;
    final version = ++_loadVersion;
    if (!quiet && _error != null) setState(() => _error = null);
    try {
      final reason = communityRestriction(widget.api, widget.storeId);
      final c = await widget.api.messages(widget.storeId, widget.threadId);
      final restriction = await reason;
      if (version != _loadVersion) return;
      if (!mounted) return;
      if (restriction == communityAccessDenied) {
        _failed(version, communityAccessDenied);
        return;
      }
      final old = _messages;
      final lastOld = (old == null || old.isEmpty) ? null : old.last.id;
      final lastNew = c.messages.isEmpty ? null : c.messages.last.id;
      // 已經往上載過的舊訊息留著，只把最新一頁接上去
      final fresh = c.messages.map((m) => m.id).toSet();
      final firstNew = c.messages.isEmpty ? null : c.messages.first.id;
      final keep = (old == null || firstNew == null)
          ? const <CommunityMessage>[]
          : old.where((m) => m.id < firstNew && !fresh.contains(m.id)).toList();
      setState(() {
        _restriction = restriction;
        _thread = c.thread;
        _messages = [...keep, ...c.messages];
        if (keep.isEmpty) _more = c.more;
        _error = null;
      });
      // 只有第一次打開或有新訊息才捲到底，正在往上看舊訊息時不打擾
      if (old == null || lastNew != lastOld) _toBottom();
    } catch (_) {
      _failed(version);
    }
  }

  void _failed(int version, [String? reason]) {
    if (!mounted || version != _loadVersion) return;
    setState(() {
      _loadVersion++;
      _thread = null;
      _messages = null;
      _more = false;
      _restriction = reason;
      _error = reason ?? '無法更新訊息，請確認連線及商圈權限。';
    });
  }

  Future<void> _loadOlder() async {
    final version = _loadVersion;
    final ms = _messages;
    if (ms == null || ms.isEmpty) return;
    try {
      final c = await widget.api.messages(widget.storeId, widget.threadId, before: ms.first.id);
      if (mounted && version == _loadVersion && _messages != null) {
        setState(() {
          // 失權或更新後，不把延遲回傳的舊訊息放回畫面。
          final now = _messages!;
          final have = now.map((m) => m.id).toSet();
          _messages = [...c.messages.where((m) => !have.contains(m.id)), ...now];
          _more = c.more;
        });
      }
    } catch (_) {
      _failed(version);
    }
  }

  void _toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });

  Future<void> _send() async {
    final raw = _text.text;
    final text = raw.trim();
    if (text.isEmpty || _sending) return;
    if (text.length > 1000) {
      showMessage(context, '訊息最多 1000 個字', error: true);
      return;
    }
    setState(() => _sending = true);
    try {
      if (_restriction != null || !await communityMaySend(context, widget.api, widget.storeId) || !mounted) return;
      if (_thread?.canSend != true || _restriction != null) return;
      await widget.api.send(widget.storeId, widget.threadId, text, _clientId);
      notifyCommunityChanged(widget.storeId, CommunityChange.inbox);
      if (!mounted) return;
      communityClearSent(_text, raw);
      _clientId = communityClientId();
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _answer(bool accept) async {
    setState(() => _answering = true);
    try {
      await widget.api.answerInvite(widget.storeId, widget.threadId, accept);
      notifyCommunityChanged(widget.storeId, CommunityChange.inbox);
      await _load();
      if (mounted && !accept) showMessage(context, '已婉拒，對方 30 天內不能再邀請你');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _answering = false);
    }
  }

  Future<void> _menu(String v) async {
    final t = _thread;
    final cid = t?.partner.cid;
    if (t == null) return;
    switch (v) {
      case 'store':
        if (cid != null) {
          await openCommunityStore(context, storeId: widget.storeId, api: widget.api, cid: cid);
        }
      case 'report':
        if (cid != null) {
          await showCommunityReport(context,
              storeId: widget.storeId, api: widget.api, kind: 'store', id: cid, what: '這家店', blockStore: t.partner);
        }
      case 'block':
        if (cid == null) return;
        final ok = await confirmCommunityBlock(context, t.partner.name);
        if (ok != true) return;
        try {
          await changeCommunityBlock(widget.api, widget.storeId, cid, true);
          if (mounted) showMessage(context, '已封鎖 ${t.partner.name}');
        } catch (e) {
          if (mounted) showMessage(context, friendlyError(e), error: true);
        }
    }
    await _load(quiet: true);
  }

  Future<void> _messageMenu(CommunityMessage m) async {
    if (m.mine) return;
    final go = await showModalBottomSheet<bool>(
      context: context,
      builder: (s) => SafeArea(
        child: ListTile(
          leading: const Icon(Icons.flag_outlined),
          title: const Text('檢舉這則訊息'),
          onTap: () => Navigator.pop(s, true),
        ),
      ),
    );
    if (go != true || !mounted) return;
    await showCommunityReport(context,
        storeId: widget.storeId, api: widget.api, kind: 'message', id: '${m.id}', what: '這則訊息', blockStore: _thread?.partner);
    await _load(quiet: true);
  }

  @override
  Widget build(BuildContext context) {
    final t = _thread;
    final ms = _messages;
    Widget body;
    if (_error != null && ms == null) {
      body = CommunityNotice(icon: Icons.forum_outlined, title: '打不開這個對話', text: _error!, action: ('再試一次', _load));
    } else if (ms == null) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      body = Column(children: [
        Expanded(
          child: ListView(controller: _scroll, padding: const EdgeInsets.fromLTRB(16, 12, 16, 16), children: [
            if (t?.postTitle != null)
              communityColumn(Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text('從貼文開始：${t!.postTitle}',
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
              )),
            if (_more) Center(child: TextButton(onPressed: _loadOlder, child: const Text('看更早的訊息'))),
            for (final (i, m) in ms.indexed) ...[
              // 換一天的第一則上面標日期（12/20 實測：只看到時間，分不出是哪一天）
              if (i == 0 || !_sameDay(ms[i - 1].createdAt, m.createdAt)) communityColumn(_DayLabel(m.createdAt)),
              communityColumn(SizedBox(
                  width: double.infinity,
                  child: _Bubble(m,
                      showTime:
                          i == ms.length - 1 || ms[i + 1].mine != m.mine || ms[i + 1].createdAt.difference(m.createdAt).inMinutes > 10,
                      onLongPress: () => _messageMenu(m)))),
            ],
          ]),
        ),
        _footer(t),
      ]);
    }
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 72,
        titleSpacing: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t?.partner.name ?? '對話', overflow: TextOverflow.ellipsis, maxLines: 1),
          if (t != null && t.partner.cid != null)
            Text('${t.partner.shortArea}　${t.partner.kindLabel}', style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
        ]),
        actions: [
          if (t != null && t.partner.cid != null)
            PopupMenuButton<String>(
              key: const Key('community-thread-menu'),
              tooltip: '更多',
              onSelected: _menu,
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'store', child: Text('看店家名片')),
                PopupMenuItem(value: 'report', child: Text('檢舉這家店')),
                PopupMenuItem(value: 'block', child: Text('封鎖這家店')),
              ],
            ),
        ],
      ),
      body: body,
    );
  }

  /// 下面：能傳就是輸入列；不能傳就說原因和下一步
  Widget _footer(CommunityThread? t) {
    if (t == null) return const SizedBox.shrink();
    if (t.canSend && _restriction != null) return CommunityReadOnly(_restriction!);
    if (t.canSend) {
      return CommunityComposer(
        controller: _text,
        hint: '寫訊息給${t.partner.name}',
        maxLength: 1000,
        busy: _sending,
        onSend: _send,
        sendKey: const Key('community-send'),
        fieldKey: const Key('community-send-field'),
      );
    }
    final (title, text) = switch (t.state) {
      'invited_out' => ('等對方接受邀請', '對方接受前不能再傳。7 天沒回會自動過期。'),
      'invited_in' => ('${t.partner.name}想跟你聊', '接受之後才能回覆；婉拒的話，對方 30 天內不能再邀請你。'),
      'declined' => ('邀請沒有成立', '邀請被婉拒後，發出邀請的店家 30 天內不能再邀。'),
      'expired' => ('邀請已過期', '對方 7 天沒有回覆。想再聊可以重新邀請。'),
      _ => t.partner.left ? ('這家店已離開商圈', '之前的對話還留著給你看，但不能再傳訊息。') : ('已經不能傳訊息', '目前無法聯絡這家店，仍可查看之前的對話。'),
    };
    return Material(
      color: AppColors.card,
      child: SafeArea(
        top: false,
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
          child: communityColumn(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(text, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
            if (t.state == 'invited_in') ...[
              const SizedBox(height: 12),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                TextButton(
                    key: const Key('community-thread-decline'),
                    onPressed: _answering ? null : () => _answer(false),
                    child: const Text('婉拒')),
                const SizedBox(width: 8),
                FilledButton(
                    key: const Key('community-thread-accept'), onPressed: _answering ? null : () => _answer(true), child: const Text('接受')),
              ]),
            ],
          ])),
        ),
      ),
    );
  }
}

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

class _DayLabel extends StatelessWidget {
  const _DayLabel(this.t);
  final DateTime t;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(children: [
          Expanded(child: Divider(color: AppColors.line, height: 1)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(communityDayLabel(t), style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
          ),
          Expanded(child: Divider(color: AppColors.line, height: 1)),
        ]),
      );
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.m, {required this.showTime, required this.onLongPress});
  final CommunityMessage m;
  final bool showTime;
  final VoidCallback onLongPress;
  @override
  Widget build(BuildContext context) {
    final mine = m.mine;
    return Padding(
      padding: EdgeInsets.only(bottom: showTime ? 12 : 4),
      child: Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
        GestureDetector(
          onLongPress: mine ? null : onLongPress,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: (MediaQuery.sizeOf(context).width * 0.76).clamp(160.0, 440.0).toDouble()),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: mine ? AppColors.primary.withValues(alpha: 0.30) : AppColors.cardHigh,
                border: Border.all(color: mine ? AppColors.primary.withValues(alpha: 0.35) : AppColors.line),
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(AppRadius.lg),
                  topRight: const Radius.circular(AppRadius.lg),
                  bottomLeft: Radius.circular(mine ? AppRadius.lg : AppRadius.xs),
                  bottomRight: Radius.circular(mine ? AppRadius.xs : AppRadius.lg),
                ),
              ),
              child: SelectableText(m.body, style: const TextStyle(height: 1.55)),
            ),
          ),
        ),
        if (showTime)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 4, right: 4),
            // 上面已經有日期分隔，這裡只寫幾點幾分
            child: Text("${mine ? '本店' : '對方'}  ·  ${m.createdAt.hour.toString().padLeft(2, '0')}:${m.createdAt.minute.toString().padLeft(2, '0')}",
                style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
          ),
      ]),
    );
  }
}
