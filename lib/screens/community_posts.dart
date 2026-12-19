import 'package:flutter/material.dart';
import '../data/community.dart';
import '../data/repository.dart' show friendlyError;
import '../theme.dart';
import '../widgets/common.dart';
import 'community_inbox.dart' show CommunityThreadScreen;

/// 掌櫃商圈第 2 階段（ops 0310）：需求布告欄、貼文內頁、發文、別家店的名片、檢舉。
/// 每篇貼文是一個需求，發文的店可以改成「已解決」；沒有按讚和收藏。網址、電話照字顯示，不會變成連結。
/// 內容不存在手機裡（不用 RowCache），每次打開都重新問資料庫。

/// 一欄的最大寬度：電腦上貼文不要拉得太寬，讀起來比較舒服
const communityColumnWidth = 640.0;

Widget communityColumn(Widget child) => Center(
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: communityColumnWidth), child: child),
    );

/// 店家頭像：名字第一個字
class CommunityAvatar extends StatelessWidget {
  const CommunityAvatar(this.store, {super.key, this.size = 40});
  final CommunityStoreRef store;
  final double size;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: AppColors.cardHigh, shape: BoxShape.circle, border: Border.all(color: AppColors.line)),
          child: Text(store.initial,
              style:
                  TextStyle(color: store.left ? AppColors.muted : AppColors.primary, fontSize: size * 0.42, fontWeight: FontWeight.w600)),
        ),
      );
}

/// 小標籤（分類、徵求中、已解決）
class CommunityTag extends StatelessWidget {
  const CommunityTag(this.text, {super.key, this.strong = false, this.quiet = false});
  final String text;

  /// 徵求中：金色框
  final bool strong;

  /// 已解決：灰色
  final bool quiet;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: strong ? AppColors.primary.withValues(alpha: 0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.xs),
          border: Border.all(color: strong ? AppColors.primary.withValues(alpha: 0.5) : AppColors.line),
        ),
        child: Text(text,
            style: TextStyle(
                fontSize: AppType.caption,
                fontWeight: FontWeight.w500,
                color: strong ? AppColors.primary : (quiet ? AppColors.muted : AppColors.text))),
      );
}

/// 有未讀時的小紅點（朱紅：等你處理）
class CommunityDot extends StatelessWidget {
  const CommunityDot({super.key, this.size = 8});
  final double size;
  @override
  Widget build(BuildContext context) =>
      Container(width: size, height: size, decoration: BoxDecoration(color: AppColors.seal, shape: BoxShape.circle));
}

/// 載入、空白、錯誤：置中一段字（每個列表都有這三種）
class CommunityNotice extends StatelessWidget {
  const CommunityNotice({super.key, required this.icon, required this.title, required this.text, this.action});
  final IconData icon;
  final String title;
  final String text;
  final (String, VoidCallback)? action;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 40, color: AppColors.muted),
              const SizedBox(height: 16),
              Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Text(text, textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
              if (action != null) ...[
                const SizedBox(height: 20),
                OutlinedButton(onPressed: action!.$2, child: Text(action!.$1)),
              ],
            ]),
          ),
        ),
      );
}

/// 讀不到商圈：只影響這一頁
CommunityNotice communityLoadError(String error, VoidCallback retry) => CommunityNotice(
      icon: Icons.wifi_off_outlined,
      title: '暫時讀不到商圈',
      text: '你的店裡資料都沒事，只是商圈這頁沒載入。\n$error',
      action: ('再試一次', retry),
    );

// ---------------------------------------------------------------------
// 動態
// ---------------------------------------------------------------------
class CommunityFeedView extends StatefulWidget {
  const CommunityFeedView(
      {super.key, required this.storeId, required this.api, required this.onChanged, this.mine = false, this.canWrite = true});
  final String storeId;
  final CommunityApi api;

  /// 發文、留言之後：重讀上一層的未讀
  final Future<void> Function() onChanged;

  /// 只看本店發的（本店頁「我發的貼文」）
  final bool mine;

  /// 被暫停發言、規範還沒同意新版（ops 0320）：不顯示「發文」，上方提示條說明
  final bool canWrite;
  @override
  State<CommunityFeedView> createState() => _CommunityFeedViewState();
}

class _CommunityFeedViewState extends State<CommunityFeedView> with AutomaticKeepAliveClientMixin {
  String? _category;
  List<CommunityPost>? _posts;
  bool _more = false;
  bool _loadingMore = false;
  String? _error;
  int _seq = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    setState(() => _error = null);
    try {
      final page = await widget.api.feed(widget.storeId, category: _category, mine: widget.mine);
      if (!mounted || seq != _seq) return;
      setState(() {
        _posts = page.posts;
        _more = page.more;
      });
      if (widget.mine) widget.onChanged(); // 看過本店貼文的新留言：未讀歸零
    } catch (e) {
      if (mounted && seq == _seq) setState(() => _error = friendlyError(e));
    }
  }

  Future<void> _loadMore() async {
    final posts = _posts;
    if (posts == null || posts.isEmpty || _loadingMore) return;
    final seq = _seq; // 換分類或重新整理後，舊的「看更多」結果就不要了
    setState(() => _loadingMore = true);
    try {
      final page = await widget.api.feed(widget.storeId, category: _category, before: posts.last.createdAt, mine: widget.mine);
      if (!mounted || seq != _seq) return;
      setState(() {
        _posts = [...posts, ...page.posts];
        _more = page.more;
      });
    } catch (e) {
      if (mounted && seq == _seq) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _pick(String? c) {
    if (c == _category) return;
    setState(() {
      _category = c;
      _posts = null;
    });
    _load();
  }

  Future<void> _compose() async {
    final post = await showCommunityComposer(context, storeId: widget.storeId, api: widget.api, category: _category);
    if (post == null) return;
    if (mounted) showMessage(context, '發出去了，加入的店家都看得到');
    await _load();
  }

  Future<void> _open(CommunityPost p) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CommunityPostScreen(storeId: widget.storeId, api: widget.api, postId: p.id, preview: p),
    ));
    await _load();
    await widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final posts = _posts;
    Widget list;
    if (_error != null && posts == null) {
      list = communityLoadError(_error!, _load);
    } else if (posts == null) {
      list = const Center(child: CircularProgressIndicator());
    } else if (posts.isEmpty) {
      list = widget.mine
          ? const CommunityNotice(icon: Icons.edit_note_outlined, title: '本店還沒發過貼文', text: '到「動態」按發文，附近的店家都會看到。')
          : CommunityNotice(
              icon: Icons.dynamic_feed_outlined,
              title: _category == null ? '商圈還沒有貼文' : '這個分類還沒有貼文',
              text: widget.canWrite ? '你可以發第一則，加入的店家都會看到。' : '現在還不能發文，上方有說明。',
              action: widget.canWrite ? ('發文', _compose) : null,
            );
    } else {
      list = RefreshIndicator(
        onRefresh: _load,
        child: ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          itemCount: posts.length + 1,
          separatorBuilder: (_, __) => const SizedBox(height: 12),
          itemBuilder: (_, i) {
            if (i == posts.length) {
              return communityColumn(_more
                  ? Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: OutlinedButton(
                          key: const Key('community-feed-more'),
                          onPressed: _loadingMore ? null : _loadMore,
                          child: Text(_loadingMore ? '載入中…' : '看更早的貼文')),
                    )
                  : const SizedBox(height: 8));
            }
            return communityColumn(CommunityPostCard(post: posts[i], onTap: () => _open(posts[i])));
          },
        ),
      );
    }
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: widget.mine || !widget.canWrite
          ? null
          : FloatingActionButton.extended(
              key: const Key('community-compose'),
              onPressed: _compose,
              icon: const Icon(Icons.edit_outlined),
              label: const Text('發文'),
            ),
      body: Column(children: [
        if (!widget.mine)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(children: [
              for (final (key, label) in [(null, '全部'), ...communityCategories.entries.map((e) => (e.key, e.value))])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    key: Key('community-cat-${key ?? 'all'}'),
                    label: Text(label),
                    selected: _category == key,
                    onSelected: (_) => _pick(key),
                  ),
                ),
            ]),
          ),
        Expanded(child: list),
      ]),
    );
  }
}

/// 動態裡的一張貼文
class CommunityPostCard extends StatelessWidget {
  const CommunityPostCard({super.key, required this.post, this.onTap});
  final CommunityPost post;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final p = post;
    return Material(
      color: AppColors.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg), side: BorderSide(color: AppColors.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('community-post-${p.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CommunityStoreLine(store: p.store, time: p.createdAt, mine: p.mine),
            const SizedBox(height: 12),
            Text(p.title,
                style: TextStyle(
                    fontSize: AppType.title,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                    color: p.solved ? AppColors.muted : AppColors.text)),
            const SizedBox(height: 6),
            Text(p.body,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.55)),
            const SizedBox(height: 12),
            Row(children: [
              CommunityTag(p.categoryLabel),
              if (p.hasStatus) ...[
                const SizedBox(width: 6),
                p.solved ? const CommunityTag('已解決', quiet: true) : const CommunityTag('徵求中', strong: true),
              ],
              const Spacer(),
              if (p.newComments > 0) ...[
                const CommunityDot(),
                const SizedBox(width: 6),
                Text('${p.newComments} 則新留言', style: TextStyle(fontSize: AppType.caption, color: AppColors.text)),
              ] else if (p.comments > 0)
                Text('${p.comments} 則留言', style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
            ]),
            if (p.hidden) ...[
              const SizedBox(height: 10),
              Text('這篇被多家店檢舉，先隱藏起來了，別家店看不到。平台看過後會恢復或移除。', style: TextStyle(color: AppColors.warn, fontSize: AppType.caption, height: 1.5)),
            ],
          ]),
        ),
      ),
    );
  }
}

/// 店名、區域、類型、時間那一行
class CommunityStoreLine extends StatelessWidget {
  const CommunityStoreLine({super.key, required this.store, required this.time, this.mine = false, this.onTap, this.avatar = 40});
  final CommunityStoreRef store;
  final DateTime time;
  final bool mine;
  final VoidCallback? onTap;
  final double avatar;
  @override
  Widget build(BuildContext context) {
    final sub = [if (store.area.isNotEmpty) store.shortArea, if (!store.left) store.kindLabel, if (mine) '本店'].join('　');
    final row = Row(children: [
      CommunityAvatar(store, size: avatar),
      const SizedBox(width: 10),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(store.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w600, color: store.left ? AppColors.muted : AppColors.text)),
          if (sub.isNotEmpty) Text(sub, style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
        ]),
      ),
      Text(communityAgo(time), style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
    ]);
    return onTap == null ? row : InkWell(onTap: onTap, borderRadius: BorderRadius.circular(AppRadius.sm), child: row);
  }
}

// ---------------------------------------------------------------------
// 發文
// ---------------------------------------------------------------------
Future<CommunityPost?> showCommunityComposer(BuildContext context,
        {required String storeId, required CommunityApi api, String? category}) =>
    showModalBottomSheet<CommunityPost>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ComposeSheet(storeId: storeId, api: api, category: category ?? 'help'),
    );

class _ComposeSheet extends StatefulWidget {
  const _ComposeSheet({required this.storeId, required this.api, required this.category});
  final String storeId;
  final CommunityApi api;
  final String category;
  @override
  State<_ComposeSheet> createState() => _ComposeSheetState();
}

class _ComposeSheetState extends State<_ComposeSheet> {
  late String _category = widget.category;
  final _title = TextEditingController();
  final _body = TextEditingController();
  // 這一次送出的代號：網路不穩重按，資料庫只會收一篇
  final _clientId = communityClientId();
  Map<String, String> _problems = const {};
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final problems = communityPostProblems(category: _category, title: _title.text, body: _body.text);
    setState(() => _problems = problems);
    if (problems.isNotEmpty) return;
    setState(() => _busy = true);
    try {
      final p = await widget.api.createPost(widget.storeId, category: _category, title: _title.text, body: _body.text, clientId: _clientId);
      if (mounted) Navigator.pop(context, p);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, friendlyError(e), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(20, 8, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SheetTitle('發一則貼文'),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final e in communityCategories.entries)
                ChoiceChip(
                  key: Key('community-compose-cat-${e.key}'),
                  label: Text(e.value),
                  selected: _category == e.key,
                  onSelected: (_) => setState(() => _category = e.key),
                ),
            ]),
            if (_problems['category'] != null) FieldNote(_problems['category']!),
            const SizedBox(height: 16),
            TextField(
              key: const Key('community-compose-title'),
              controller: _title,
              maxLength: 40,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(labelText: '標題', hintText: '一句話說要找什麼', errorText: _problems['title']),
            ),
            const SizedBox(height: 4),
            TextField(
              key: const Key('community-compose-body'),
              controller: _body,
              maxLength: 500,
              minLines: 4,
              maxLines: 10,
              decoration: InputDecoration(
                labelText: '內容',
                hintText: '時間、地點、需要什麼，寫清楚比較容易有人回',
                alignLabelWithHint: true,
                errorText: _problems['body'],
              ),
            ),
            const SizedBox(height: 8),
            Text('不要貼營收、成本、員工薪資或客人的個資，也不要跟同業約定售價。貼文所有加入的店家都看得到；每家店一天最多 5 則。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.55)),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('community-compose-send'),
              onPressed: _busy ? null : _send,
              child: Text(_busy ? '送出中…' : '送出'),
            ),
          ]),
        ),
      );
}

// ---------------------------------------------------------------------
// 貼文內頁
// ---------------------------------------------------------------------
class CommunityPostScreen extends StatefulWidget {
  const CommunityPostScreen({super.key, required this.storeId, required this.api, required this.postId, this.preview});
  final String storeId;
  final CommunityApi api;
  final String postId;

  /// 從列表點進來時先畫出來，資料回來再補留言
  final CommunityPost? preview;
  @override
  State<CommunityPostScreen> createState() => _CommunityPostScreenState();
}

class _CommunityPostScreenState extends State<CommunityPostScreen> {
  late CommunityPost? _post = widget.preview;
  bool _loaded = false;
  String? _error;
  final _comment = TextEditingController();
  String _clientId = communityClientId();
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final p = await widget.api.post(widget.storeId, widget.postId);
      if (mounted) {
        setState(() {
          _post = p;
          _loaded = true;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = friendlyError(e);
          _loaded = true;
        });
      }
    }
  }

  Future<void> _send() async {
    final raw = _comment.text;
    final text = raw.trim();
    if (text.isEmpty || _sending) return;
    if (text.length > 300) {
      showMessage(context, '留言最多 300 個字', error: true);
      return;
    }
    setState(() => _sending = true);
    try {
      await widget.api.addComment(widget.storeId, widget.postId, text, _clientId);
      communityClearSent(_comment, raw);
      _clientId = communityClientId();
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _toggleSolved() async {
    final p = _post!;
    try {
      final next = await widget.api.solvePost(widget.storeId, p.id, !p.solved);
      if (!mounted) return;
      setState(() => _post = p.copyWith(status: next.status));
      showMessage(context, next.solved ? '改成已解決了' : '改回徵求中');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('刪除這篇貼文？'),
        content: const Text('刪除後別家店看不到，底下的留言也一起看不到。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.bad),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('刪除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.deletePost(widget.storeId, widget.postId);
      if (!mounted) return;
      showMessage(context, '貼文刪掉了');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _commentMenu(CommunityComment c) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (s) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (c.mine)
            ListTile(
              leading: Icon(Icons.delete_outline, color: AppColors.bad),
              title: Text('刪除這則留言', style: TextStyle(color: AppColors.bad)),
              onTap: () => Navigator.pop(s, 'delete'),
            )
          else ...[
            if (c.store.cid != null)
              ListTile(
                leading: const Icon(Icons.storefront_outlined),
                title: Text('看 ${c.store.name} 的名片'),
                onTap: () => Navigator.pop(s, 'store'),
              ),
            ListTile(
              leading: const Icon(Icons.flag_outlined),
              title: const Text('檢舉這則留言'),
              onTap: () => Navigator.pop(s, 'report'),
            ),
          ],
        ]),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'delete') {
      try {
        await widget.api.deleteComment(widget.storeId, c.id);
        await _load();
      } catch (e) {
        if (mounted) showMessage(context, friendlyError(e), error: true);
      }
    } else if (action == 'store') {
      await openCommunityStore(context, storeId: widget.storeId, api: widget.api, cid: c.store.cid!);
      await _load();
    } else if (action == 'report') {
      await showCommunityReport(context,
          storeId: widget.storeId, api: widget.api, kind: 'comment', id: c.id, what: '這則留言', blockStore: c.store);
      await _load();
    }
  }

  Future<void> _message() async {
    final p = _post!;
    final cid = p.store.cid;
    if (cid == null) return;
    final t = await showCommunityInvite(context, storeId: widget.storeId, api: widget.api, store: p.store, postId: p.id);
    if (t == null || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CommunityThreadScreen(storeId: widget.storeId, api: widget.api, threadId: t.id, preview: t),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final p = _post;
    Widget body;
    if (p == null) {
      body = _error != null
          ? CommunityNotice(icon: Icons.visibility_off_outlined, title: '這篇貼文看不到了', text: _error!)
          : const Center(child: CircularProgressIndicator());
    } else if (_error != null) {
      body = CommunityNotice(icon: Icons.visibility_off_outlined, title: '這篇貼文看不到了', text: _error!);
    } else {
      body = Column(children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 24), children: [
              communityColumn(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                CommunityStoreLine(
                  store: p.store,
                  time: p.createdAt,
                  mine: p.mine,
                  onTap: p.mine || p.store.cid == null
                      ? null
                      : () => openCommunityStore(context, storeId: widget.storeId, api: widget.api, cid: p.store.cid!),
                ),
                const SizedBox(height: 16),
                Row(children: [
                  CommunityTag(p.categoryLabel),
                  if (p.hasStatus) ...[
                    const SizedBox(width: 6),
                    p.solved ? const CommunityTag('已解決', quiet: true) : const CommunityTag('徵求中', strong: true),
                  ],
                ]),
                const SizedBox(height: 12),
                SelectableText(p.title, style: const TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w600, height: 1.35)),
                const SizedBox(height: 10),
                SelectableText(p.body, style: const TextStyle(fontSize: AppType.body, height: 1.7)),
                if (p.hidden) ...[
                  const SizedBox(height: 12),
                  Text('這篇被多家店檢舉，先隱藏起來了，別家店看不到。平台看過後會恢復或移除。',
                      style: TextStyle(color: AppColors.warn, fontSize: AppType.small, height: 1.5)),
                ],
                const SizedBox(height: 20),
                if (p.mine)
                  Row(children: [
                    if (p.hasStatus)
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('community-post-solve'),
                          onPressed: _toggleSolved,
                          icon: Icon(p.solved ? Icons.replay : Icons.check_circle_outline),
                          label: Text(p.solved ? '改回徵求中' : '改成已解決'),
                        ),
                      ),
                    if (p.hasStatus) const SizedBox(width: 12),
                    TextButton.icon(
                      key: const Key('community-post-delete'),
                      style: TextButton.styleFrom(foregroundColor: AppColors.bad),
                      onPressed: _delete,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('刪除'),
                    ),
                  ])
                else if (p.store.cid != null)
                  FilledButton.tonalIcon(
                    key: const Key('community-post-message'),
                    onPressed: _message,
                    icon: const Icon(Icons.chat_bubble_outline),
                    label: const Text('私訊這家店'),
                  ),
                const SizedBox(height: 24),
                Divider(color: AppColors.line, height: 1),
                const SizedBox(height: 16),
                Text(p.commentList.isEmpty ? (_loaded ? '還沒有留言' : '留言') : '${p.commentList.length} 則留言',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontWeight: FontWeight.w500)),
                const SizedBox(height: 8),
                for (final c in p.commentList) _CommentTile(c, onMore: () => _commentMenu(c)),
              ])),
            ]),
          ),
        ),
        if (!p.hidden)
          CommunityComposer(
            controller: _comment,
            hint: '公開留言，加入的店家都看得到',
            maxLength: 300,
            busy: _sending,
            onSend: _send,
            sendKey: const Key('community-comment-send'),
            fieldKey: const Key('community-comment-field'),
          ),
      ]);
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('貼文'),
        actions: [
          if (p != null && !p.mine && _error == null)
            IconButton(
              key: const Key('community-post-report'),
              tooltip: '檢舉這篇貼文',
              icon: const Icon(Icons.flag_outlined),
              onPressed: () async {
                final blocked = await showCommunityReport(context,
                    storeId: widget.storeId, api: widget.api, kind: 'post', id: p.id, what: '這篇貼文', blockStore: p.store);
                if (blocked == true && context.mounted) Navigator.pop(context);
              },
            ),
        ],
      ),
      body: body,
    );
  }
}

class _CommentTile extends StatelessWidget {
  const _CommentTile(this.c, {required this.onMore});
  final CommunityComment c;
  final VoidCallback onMore;
  @override
  Widget build(BuildContext context) => InkWell(
        onLongPress: onMore,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CommunityAvatar(c.store, size: 32),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(
                    child: Text(c.mine ? '${c.store.name}（本店）' : c.store.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontSize: AppType.small, color: c.store.left ? AppColors.muted : AppColors.text)),
                  ),
                  const SizedBox(width: 8),
                  Text(communityAgo(c.createdAt), style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
                ]),
                const SizedBox(height: 4),
                SelectableText(c.body, style: const TextStyle(height: 1.55)),
              ]),
            ),
            IconButton(
              key: Key('community-comment-more-${c.id}'),
              tooltip: c.mine ? '刪除留言' : '檢舉或看名片',
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.more_horiz, color: AppColors.muted),
              onPressed: onMore,
            ),
          ]),
        ),
      );
}

/// 下面的輸入列
class CommunityComposer extends StatelessWidget {
  const CommunityComposer({
    super.key,
    required this.controller,
    required this.hint,
    required this.maxLength,
    required this.busy,
    required this.onSend,
    this.sendKey,
    this.fieldKey,
  });
  final TextEditingController controller;
  final String hint;
  final int maxLength;
  final bool busy;
  final VoidCallback onSend;
  final Key? sendKey;
  final Key? fieldKey;
  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.card,
        child: SafeArea(
          top: false,
          child: Container(
            decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            child: communityColumn(Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(
                child: TextField(
                  key: fieldKey,
                  controller: controller,
                  minLines: 1,
                  maxLines: 5,
                  maxLength: maxLength,
                  textInputAction: TextInputAction.newline,
                  decoration: InputDecoration(hintText: hint, counterText: '', isDense: true),
                ),
              ),
              const SizedBox(width: 4),
              IconButton.filled(
                key: sendKey,
                tooltip: '送出',
                onPressed: busy ? null : onSend,
                icon: busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.arrow_upward),
              ),
            ])),
          ),
        ),
      );
}

// ---------------------------------------------------------------------
// 別家店的名片
// ---------------------------------------------------------------------
Future<void> openCommunityStore(BuildContext context, {required String storeId, required CommunityApi api, required String cid}) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => CommunityStoreScreen(storeId: storeId, api: api, cid: cid)));

class CommunityStoreScreen extends StatefulWidget {
  const CommunityStoreScreen({super.key, required this.storeId, required this.api, required this.cid});
  final String storeId;
  final CommunityApi api;
  final String cid;
  @override
  State<CommunityStoreScreen> createState() => _CommunityStoreScreenState();
}

class _CommunityStoreScreenState extends State<CommunityStoreScreen> {
  CommunityStoreCard? _card;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final c = await widget.api.storeCard(widget.storeId, widget.cid);
      if (mounted) {
        setState(() {
          _card = c;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  Future<void> _message() async {
    final c = _card!;
    if (c.threadId != null && const ['accepted', 'invited_in', 'invited_out', 'closed'].contains(c.threadState)) {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => CommunityThreadScreen(storeId: widget.storeId, api: widget.api, threadId: c.threadId!),
      ));
    } else {
      final t = await showCommunityInvite(context, storeId: widget.storeId, api: widget.api, store: c.store);
      if (t == null || !mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => CommunityThreadScreen(storeId: widget.storeId, api: widget.api, threadId: t.id, preview: t),
      ));
    }
    await _load();
  }

  Future<void> _block(bool on) async {
    final c = _card!;
    if (on) {
      final ok = await confirmCommunityBlock(context, c.store.name);
      if (ok != true) return;
    }
    try {
      await widget.api.block(widget.storeId, widget.cid, on);
      if (!mounted) return;
      showMessage(context, on ? '已封鎖 ${c.store.name}' : '已解除封鎖');
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _card;
    Widget body;
    if (_error != null) {
      body = CommunityNotice(icon: Icons.storefront_outlined, title: '看不到這家店', text: _error!);
    } else if (c == null) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      final s = c.store;
      body = ListView(padding: const EdgeInsets.fromLTRB(16, 20, 16, 32), children: [
        communityColumn(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            CommunityAvatar(s, size: 56),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.name, style: const TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text('${s.shortArea}　${s.kindLabel}', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ]),
            ),
          ]),
          if (s.intro != null) ...[
            const SizedBox(height: 14),
            Text(s.intro!, style: const TextStyle(height: 1.55)),
          ],
          const SizedBox(height: 20),
          if (c.blocked)
            Text('你封鎖了這家店：互相看不到貼文，也不能私訊。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small))
          else
            FilledButton.tonalIcon(
              key: const Key('community-store-message'),
              onPressed: _message,
              icon: const Icon(Icons.chat_bubble_outline),
              label: Text(c.threadState == 'accepted' ? '打開對話' : '私訊這家店'),
            ),
          const SizedBox(height: 8),
          Row(children: [
            TextButton.icon(
              key: const Key('community-store-block'),
              onPressed: () => _block(!c.blocked),
              icon: Icon(c.blocked ? Icons.lock_open_outlined : Icons.block),
              label: Text(c.blocked ? '解除封鎖' : '封鎖'),
            ),
            TextButton.icon(
              key: const Key('community-store-report'),
              onPressed: () =>
                  showCommunityReport(context, storeId: widget.storeId, api: widget.api, kind: 'store', id: widget.cid, what: '這家店'),
              icon: const Icon(Icons.flag_outlined),
              label: const Text('檢舉'),
            ),
          ]),
          const SizedBox(height: 16),
          Text(c.posts.isEmpty ? '這家店還沒發過貼文' : '最近的貼文',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontWeight: FontWeight.w500)),
          const SizedBox(height: 8),
          for (final p in c.posts) ...[
            CommunityPostCard(
              post: p,
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => CommunityPostScreen(storeId: widget.storeId, api: widget.api, postId: p.id, preview: p),
              )),
            ),
            const SizedBox(height: 12),
          ],
        ])),
      ]);
    }
    return Scaffold(appBar: AppBar(title: Text(c?.store.name ?? '店家名片')), body: body);
  }
}

Future<bool?> confirmCommunityBlock(BuildContext context, String name) => showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('封鎖 $name？'),
        content: const Text('封鎖後雙方互相看不到貼文和留言，也不能私訊，已有的對話變成只能看。對方不會收到通知，之後可以在「本店」解除。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('封鎖')),
        ],
      ),
    );

// ---------------------------------------------------------------------
// 私訊邀請
// ---------------------------------------------------------------------
Future<CommunityThread?> showCommunityInvite(BuildContext context,
        {required String storeId, required CommunityApi api, required CommunityStoreRef store, String? postId}) =>
    showModalBottomSheet<CommunityThread>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _InviteSheet(storeId: storeId, api: api, store: store, postId: postId),
    );

class _InviteSheet extends StatefulWidget {
  const _InviteSheet({required this.storeId, required this.api, required this.store, this.postId});
  final String storeId;
  final CommunityApi api;
  final CommunityStoreRef store;
  final String? postId;
  @override
  State<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends State<_InviteSheet> {
  final _text = TextEditingController();
  final _clientId = communityClientId();
  String? _problem;
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final t = _text.text.trim();
    if (t.isEmpty || t.length > 200) {
      setState(() => _problem = '第一則訊息要 1 到 200 個字');
      return;
    }
    setState(() {
      _problem = null;
      _busy = true;
    });
    try {
      final thread = await widget.api.invite(widget.storeId, widget.store.cid!, t, _clientId, postId: widget.postId);
      if (mounted) Navigator.pop(context, thread);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, friendlyError(e), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(20, 8, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SheetTitle('私訊${widget.store.name}'),
            const SizedBox(height: 4),
            Text('對方接受前，你只能傳這一則。7 天沒回會自動過期；對方婉拒的話，30 天內不能再邀。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.55)),
            const SizedBox(height: 16),
            TextField(
              key: const Key('community-invite-text'),
              controller: _text,
              autofocus: true,
              maxLength: 200,
              minLines: 3,
              maxLines: 6,
              decoration: InputDecoration(
                labelText: '第一則訊息',
                hintText: '簡單說是哪家店、想聊什麼',
                alignLabelWithHint: true,
                errorText: _problem,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: const Key('community-invite-send'),
              onPressed: _busy ? null : _send,
              child: Text(_busy ? '送出中…' : '送出邀請'),
            ),
          ]),
        ),
      );
}

// ---------------------------------------------------------------------
// 檢舉
// ---------------------------------------------------------------------
/// 回 true＝順便封鎖了那家店
Future<bool?> showCommunityReport(BuildContext context,
        {required String storeId,
        required CommunityApi api,
        required String kind,
        required String id,
        required String what,
        CommunityStoreRef? blockStore}) =>
    showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ReportSheet(storeId: storeId, api: api, kind: kind, id: id, what: what, blockStore: blockStore),
    );

class _ReportSheet extends StatefulWidget {
  const _ReportSheet({required this.storeId, required this.api, required this.kind, required this.id, required this.what, this.blockStore});
  final String storeId;
  final CommunityApi api;
  final String kind;
  final String id;
  final String what;
  final CommunityStoreRef? blockStore;
  @override
  State<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<_ReportSheet> {
  String? _reason;
  final _note = TextEditingController();
  bool _block = false;
  bool _missing = false;
  bool _busy = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_reason == null) {
      setState(() => _missing = true);
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.api.report(widget.storeId, kind: widget.kind, id: widget.id, reason: _reason!, note: _note.text);
      final cid = widget.blockStore?.cid;
      if (_block && cid != null) {
        await widget.api.block(widget.storeId, cid, true);
      }
      if (!mounted) return;
      showMessage(context, _block ? '收到了，也封鎖了這家店' : '收到了，平台會看過再處理');
      Navigator.pop(context, _block && cid != null);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, friendlyError(e), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final canBlock = widget.blockStore?.cid != null && !(widget.blockStore?.left ?? true);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 8, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SheetTitle('檢舉${widget.what}'),
          const SizedBox(height: 4),
          RadioGroup<String>(
            groupValue: _reason,
            onChanged: (v) => setState(() {
              _reason = v;
              _missing = false;
            }),
            child: Column(children: [
              for (final e in communityReportReasons.entries)
                RadioListTile<String>(
                  key: Key('community-report-${e.key}'),
                  contentPadding: EdgeInsets.zero,
                  value: e.key,
                  title: Text(e.value),
                ),
            ]),
          ),
          if (_missing) const FieldNote('請選一個原因'),
          const SizedBox(height: 8),
          TextField(
            key: const Key('community-report-note'),
            controller: _note,
            maxLength: 200,
            decoration: const InputDecoration(labelText: '補充說明（可以不填）'),
          ),
          if (canBlock)
            CheckboxListTile(
              key: const Key('community-report-block'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _block,
              onChanged: (v) => setState(() => _block = v ?? false),
              title: Text('同時封鎖${widget.blockStore!.name}', style: const TextStyle(fontSize: AppType.small)),
              subtitle: Text('之後看不到它的貼文，它也不能私訊你', style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
            ),
          const SizedBox(height: 12),
          FilledButton(
            key: const Key('community-report-send'),
            onPressed: _busy ? null : _send,
            child: Text(_busy ? '送出中…' : '送出檢舉'),
          ),
          const SizedBox(height: 10),
          Text('三家不同的店檢舉同一則貼文或留言，會先自動隱藏，等平台看過再決定。',
              textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.5)),
        ]),
      ),
    );
  }
}

/// 送出成功後清掉已送出的字；等回應時又多打的字留著，整個改掉的也不動
void communityClearSent(TextEditingController c, String sent) {
  final next = communityAfterSent(c.text, sent);
  if (next != null) c.value = TextEditingValue(text: next, selection: TextSelection.collapsed(offset: next.length));
}
