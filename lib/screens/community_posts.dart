import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../app_state.dart';
import '../data/community.dart';
import '../data/repository.dart' show friendlyError;
import '../theme.dart';
import 'community_access.dart';
import 'community_photos.dart';
import '../widgets/common.dart';
import '../widgets/unsaved_guard.dart';
import 'community_inbox.dart' show CommunityThreadScreen;
import 'community_directory.dart';

/// 掌櫃商圈第 2 階段（ops 0310）：需求布告欄、貼文內頁、發文、別家店的名片、檢舉。
/// 每篇貼文是一個需求，發文的店可以改成「已解決」；沒有按讚和收藏。網址、電話照字顯示，不會變成連結。
/// 內容不存在手機裡（不用 RowCache），每次打開都重新問資料庫。
/// 2026-12-23（ops 0359）：貼文可以改、寫到一半可以先留著、已解決和過期的收成一行、送不出去的原因寫在按鈕上面。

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
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(size * .34),
            gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppColors.primary.withValues(alpha: .19), AppColors.cardHigh]),
            border: Border.all(color: AppColors.primary.withValues(alpha: .33)),
          ),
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
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: strong ? AppColors.primary.withValues(alpha: 0.5) : AppColors.line),
        ),
        child: Text(text,
            style: TextStyle(
                fontSize: AppType.caption,
                fontWeight: FontWeight.w500,
                color: strong ? AppColors.primary : (quiet ? AppColors.muted : AppColors.text))),
      );
}

/// 貼文的標籤：還在找的用金色標分類；解決了分類變一般色、旁邊標「已解決」。
/// 原本「徵求」旁邊再放「徵求中」，兩個字重複（12/20 實測）。
List<Widget> communityPostTags(CommunityPost p) => [
      if (!p.hasStatus)
        CommunityTag(p.categoryLabel)
      else if (p.solved) ...[
        CommunityTag(p.categoryLabel, quiet: true),
        const CommunityTag('已解決', quiet: true),
      ] else if (p.expired) ...[
        // 徵求的日期過了、發文的店還沒改已解決（ops 0334）
        CommunityTag(p.categoryLabel, quiet: true),
        const CommunityTag('已過期', quiet: true),
      ] else
        CommunityTag(p.categoryLabel, strong: true),
    ];

/// 徵求的日期、時段、人數、薪資：一格一個，有填的才出現
class CommunityNeedLine extends StatelessWidget {
  const CommunityNeedLine(this.need, {super.key, this.dim = false});
  final CommunityNeed need;

  /// 已解決、已過期：字變灰
  final bool dim;
  @override
  Widget build(BuildContext context) {
    final color = dim ? AppColors.muted : AppColors.text;
    Widget item(IconData icon, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 16, color: dim ? AppColors.muted : AppColors.primary),
          const SizedBox(width: 5),
          Text(text, style: TextStyle(fontSize: AppType.small, color: color, fontWeight: FontWeight.w500)),
        ]);
    return Wrap(spacing: 14, runSpacing: 6, children: [
      if (need.dateLabel != null) item(Icons.event_outlined, need.dateLabel!),
      if (need.time != null) item(Icons.schedule_outlined, need.time!),
      if (need.people != null) item(Icons.group_outlined, '${need.people} 位'),
      if (need.pay != null) item(Icons.payments_outlined, need.pay!),
    ]);
  }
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
        child: SingleChildScrollView(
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
      {super.key,
      required this.storeId,
      required this.api,
      required this.onChanged,
      this.mine = false,
      this.canWrite = true,
      this.category,
      this.local = false});
  final String storeId;
  final CommunityApi api;

  /// 發文、留言之後：重讀上一層的未讀
  final Future<void> Function() onChanged;

  /// 只看本店發的（本店頁「我發的貼文」）
  final bool mine;

  /// 被暫停發言、規範還沒同意新版（ops 0320）：不顯示「發文」，上方提示條說明
  final bool canWrite;

  /// 一打開先選好的分類、同區（點「同區有店家缺人」的通知進來）
  final String? category;
  final bool local;
  @override
  State<CommunityFeedView> createState() => _CommunityFeedViewState();
}

class _CommunityFeedViewState extends State<CommunityFeedView> with AutomaticKeepAliveClientMixin, CommunityVisibility<CommunityFeedView> {
  late String? _category = widget.category;

  /// 只看同區（ops 0334，取代原本的「本週精選」）
  late bool _local = widget.local;

  /// 搜尋標題、內容、店名
  final _search = TextEditingController();
  String _q = '';
  Timer? _searchWait;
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
    watchCommunity(widget.storeId, () {
      setState(() {
        _posts = null;
        _more = false;
      });
      _load();
    }, list: CommunityChange.posts);
    _load();
  }

  @override
  void dispose() {
    _searchWait?.cancel();
    _search.dispose();
    super.dispose();
  }

  // 打字停一下再查，不要每個字都問一次資料庫
  void _typed(String v) {
    setState(() {}); // 有字才出現清除鈕
    _searchWait?.cancel();
    _searchWait = Timer(const Duration(milliseconds: 450), () => _searchNow(v));
  }

  void _searchNow(String v) {
    _searchWait?.cancel();
    final q = v.trim();
    if (q == _q || !mounted) return;
    setState(() {
      _q = q;
      _posts = null;
    });
    _load();
  }

  void _toggleLocal() {
    setState(() {
      _local = !_local;
      _posts = null;
    });
    _load();
  }

  Future<void> _directory([String q = '']) async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => CommunityDirectoryScreen(storeId: widget.storeId, api: widget.api, query: q)));
    if (mounted) await widget.onChanged(); // 從名錄進去的貼文、對話看過了，未讀跟著更新
  }

  bool get _filtered => _local || _q.isNotEmpty;

  Future<void> _load() async {
    if (!mounted) return;
    final seq = ++_seq;
    setState(() {
      _loadingMore = false;
      _error = null;
    });
    try {
      final page = await widget.api.feed(widget.storeId, category: _category, mine: widget.mine, local: _local, q: _q);
      if (!mounted || seq != _seq) return;
      setState(() {
        _posts = page.posts;
        _more = page.more;
      });
      if (widget.mine) widget.onChanged(); // 看過本店貼文的新留言：未讀歸零
    } catch (_) {
      _feedFailed(seq);
    }
  }

  void _feedFailed(int seq) {
    if (!mounted || seq != _seq) return;
    // 讀取失敗時不能保證舊內容仍可見，移除快取和附圖。
    setState(() {
      _posts = null;
      _more = false;
      _error = '請確認連線及商圈權限。';
    });
  }

  Future<void> _loadMore() async {
    final posts = _posts;
    if (posts == null || posts.isEmpty || _loadingMore) return;
    final seq = _seq; // 換分類或重新整理後，舊的「看更多」結果就不要了
    setState(() => _loadingMore = true);
    try {
      final page =
          await widget.api.feed(widget.storeId, category: _category, before: posts.last.createdAt, mine: widget.mine, local: _local, q: _q);
      if (!mounted || seq != _seq) return;
      setState(() {
        _posts = [...posts, ...page.posts];
        _more = page.more;
      });
    } catch (_) {
      _feedFailed(seq);
    } finally {
      if (mounted && seq == _seq) setState(() => _loadingMore = false);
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
    if (!widget.canWrite) return;
    final post = await showCommunityComposer(context,
        storeId: widget.storeId,
        api: widget.api,
        category: _category,
        draftKey: '${AppScope.of(context).repo.currentUserId ?? ''}|${widget.storeId}');
    if (post == null || !mounted) return;
    if (_category != null && _category != post.category) setState(() => _category = post.category);
    if (mounted) showMessage(context, communityPostedText(post), top: true);
    notifyCommunityChanged(widget.storeId, CommunityChange.posts);
  }

  Future<void> _open(CommunityPost p) async {
    final seq = _seq;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CommunityPostScreen(storeId: widget.storeId, api: widget.api, postId: p.id, preview: p),
    ));
    if (!mounted) return;
    if (seq == _seq) await _load();
    if (mounted) await widget.onChanged();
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
          : _filtered
              ? CommunityNotice(
                  icon: Icons.search_off_outlined,
                  title: _q.isNotEmpty ? '找不到「$_q」' : '同區還沒有貼文',
                  text: _q.isNotEmpty ? '貼文的標題、內容和店名都沒有。要找店家的話，可以到店家名錄找。' : '可以看看全部的動態，或按「找店家」看附近有哪些店。',
                  action: _q.isNotEmpty ? ('到店家名錄找', () => _directory(_q)) : ('看全部', _toggleLocal),
                )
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
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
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
            return communityColumn(CommunityPostCard(
                key: ValueKey(posts[i].id), storeId: widget.storeId, api: widget.api, post: posts[i], onTap: () => _open(posts[i])));
          },
        ),
      );
    }
    return Scaffold(
      backgroundColor: Colors.transparent,
      bottomNavigationBar: _error != null || widget.mine || !widget.canWrite
          ? null
          : Container(
              decoration: BoxDecoration(color: AppColors.bg, border: Border(top: BorderSide(color: AppColors.line))),
              child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                    child: Align(
                        alignment: Alignment.center,
                        heightFactor: 1,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: communityColumnWidth),
                          child: FilledButton.icon(
                            key: const Key('community-compose'),
                            onPressed: _compose,
                            icon: const Icon(Icons.add_rounded, size: 20),
                            label: const Text('發文'),
                            style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 46), shape: const StadiumBorder()),
                          ),
                        )),
                  )),
            ),
      body: Column(children: [
        if (!widget.mine)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: communityColumn(Row(children: [
              Expanded(
                child: CommunitySearchField(
                    fieldKey: const Key('community-search'),
                    controller: _search,
                    hint: '搜尋貼文或店名',
                    onChanged: _typed,
                    onSubmitted: _searchNow),
              ),
              const SizedBox(width: 4),
              // 原本只有圖示，看不懂是什麼（老闆 2026-12-23）
              TextButton.icon(
                key: const Key('community-directory'),
                onPressed: _directory,
                icon: const Icon(Icons.storefront_outlined, size: 20),
                label: const Text('找店家'),
              ),
            ])),
          ),
        if (!widget.mine)
          // 電腦上跟搜尋框、貼文同一欄靠左（12/20 預覽）
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: communityColumn(SizedBox(
                width: double.infinity,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(0, 10, 0, 8),
                  child: Row(children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilterChip(
                        key: const Key('community-local'),
                        avatar: Icon(Icons.near_me_outlined, size: 16, color: _local ? AppColors.onPrimary : AppColors.primary),
                        showCheckmark: false,
                        selectedColor: AppColors.primary,
                        labelStyle: AppFont.base.copyWith(color: _local ? AppColors.onPrimary : AppColors.text, fontWeight: FontWeight.w600),
                        shape: const StadiumBorder(),
                        label: const Text('同區'),
                        tooltip: '只看跟本店同一區的店家',
                        selected: _local,
                        onSelected: (_) => _toggleLocal(),
                      ),
                    ),
                    Container(width: 1, height: 22, margin: const EdgeInsets.only(right: 8), color: AppColors.line),
                    for (final (key, label) in [(null, '全部'), ...communityCategories.entries.map((e) => (e.key, e.value))])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          key: Key('community-cat-${key ?? 'all'}'),
                          showCheckmark: false,
                          selectedColor: AppColors.primary,
                          labelStyle: AppFont.base
                              .copyWith(color: _category == key ? AppColors.onPrimary : AppColors.text, fontWeight: FontWeight.w600),
                          shape: const StadiumBorder(),
                          label: Text(label),
                          selected: _category == key,
                          onSelected: (_) => _pick(key),
                        ),
                      ),
                  ]),
                ),
              ))),
        Expanded(child: list),
      ]),
    );
  }
}

/// 圓角的搜尋框（動態、店家名錄共用）；有字才有清除鈕
class CommunitySearchField extends StatelessWidget {
  const CommunitySearchField(
      {super.key, required this.fieldKey, required this.controller, required this.hint, required this.onChanged, required this.onSubmitted});
  final Key fieldKey;
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  @override
  Widget build(BuildContext context) => TextField(
        key: fieldKey,
        controller: controller,
        maxLength: 30,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        textInputAction: TextInputAction.search,
        buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          hintText: hint,
          isDense: true,
          prefixIcon: const Icon(Icons.search, size: 20),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: '清除搜尋',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () {
                    controller.clear();
                    onSubmitted('');
                  }),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(22)), borderSide: BorderSide.none),
          enabledBorder: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(22)), borderSide: BorderSide.none),
          focusedBorder: OutlineInputBorder(
              borderRadius: const BorderRadius.all(Radius.circular(22)),
              borderSide: BorderSide(color: AppColors.primary.withValues(alpha: 0.6))),
        ),
      );
}

/// 動態裡的一張貼文
class CommunityPostCard extends StatelessWidget {
  const CommunityPostCard({super.key, required this.storeId, required this.api, required this.post, this.onTap});
  final String storeId;
  final CommunityApi api;
  final CommunityPost post;
  final VoidCallback? onTap;

  /// 已解決、過期：一行就好，版面留給還在找的（老闆 2026-12-23）；點進去照樣看得到全文
  Widget _closedRow() {
    final p = post;
    return Material(
      color: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md), side: BorderSide(color: AppColors.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('community-post-${p.id}'),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(children: [
              CommunityTag(p.solved ? '已解決' : '已過期', quiet: true),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppColors.muted))),
              const SizedBox(width: 10),
              if (p.newComments > 0) ...[
                const CommunityDot(),
                const SizedBox(width: 6),
                Text('${p.newComments} 則新留言', style: const TextStyle(fontSize: AppType.caption)),
              ] else
                Text(communityAgo(p.createdAt), style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = post;
    if (p.closed && !p.hidden) return _closedRow();
    return Material(
      color: AppColors.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg), side: BorderSide(color: AppColors.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('community-post-${p.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CommunityStoreLine(store: p.store, time: p.createdAt, mine: p.mine, edited: p.edited),
            const SizedBox(height: 12),
            Text(p.title,
                style:
                    TextStyle(fontSize: 19, fontWeight: FontWeight.w600, height: 1.35, color: p.solved ? AppColors.muted : AppColors.text)),
            if (p.need != null) ...[
              const SizedBox(height: 10),
              CommunityNeedLine(p.need!, dim: p.solved || p.expired),
            ],
            if (p.body.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(p.body,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Color.lerp(AppColors.muted, AppColors.text, .36), fontSize: AppType.body, height: 1.6)),
            ],
            if (!p.hidden && p.photoCount > 0) ...[
              const SizedBox(height: 16),
              CommunityPhotoGallery(key: ValueKey(p.id), api: api, storeId: storeId, post: p, compact: true),
            ],
            const SizedBox(height: 16),
            Divider(height: 1, color: AppColors.line),
            const SizedBox(height: 12),
            SizedBox(
                width: double.infinity,
                child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    runSpacing: 6,
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Wrap(spacing: 6, runSpacing: 5, children: communityPostTags(p)),
                      if (p.newComments > 0)
                        Row(mainAxisSize: MainAxisSize.min, children: [
                          const CommunityDot(),
                          const SizedBox(width: 6),
                          Text('${p.newComments} 則新留言', style: TextStyle(fontSize: AppType.caption, color: AppColors.text)),
                        ])
                      else if (p.comments > 0)
                        Text('${p.comments} 則留言', style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
                    ])),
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
  const CommunityStoreLine(
      {super.key, required this.store, required this.time, this.mine = false, this.edited = false, this.onTap, this.avatar = 40});
  final CommunityStoreRef store;
  final DateTime time;
  final bool mine;

  /// 貼文改過：時間旁邊寫「改過」（ops 0359）
  final bool edited;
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
      const SizedBox(width: 8),
      Text(edited ? '${communityAgo(time)}・改過' : communityAgo(time), style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
    ]);
    return onTap == null ? row : InkWell(onTap: onTap, borderRadius: BorderRadius.circular(AppRadius.sm), child: row);
  }
}

// ---------------------------------------------------------------------
// 發文
// ---------------------------------------------------------------------
/// 寫到一半先留著的貼文（老闆 2026-12-23）：只放在記憶體，關掉 App 就沒了；帳號＋店家分開
class _PostDraft {
  const _PostDraft({required this.category, this.title = '', this.body = '', this.need, this.photos = const []});
  final String category;
  final String title;
  final String body;
  final CommunityNeed? need;
  final List<Uint8List> photos;

  bool get isEmpty => title.trim().isEmpty && body.trim().isEmpty && need == null && photos.isEmpty;

  /// 內容一樣（只換分類、什麼都沒寫的不算有寫）
  bool same(_PostDraft o) =>
      title.trim() == o.title.trim() &&
      body.trim() == o.body.trim() &&
      (need == null ? o.need == null : need!.same(o.need)) &&
      (category == o.category || (isEmpty && o.isEmpty)) &&
      photos.length == o.photos.length &&
      [for (var i = 0; i < photos.length; i++) identical(photos[i], o.photos[i])].every((x) => x);
}

final _drafts = <String, _PostDraft>{};

/// 發出去之後的提示：三天內要用人的，說一聲有沒有通知同區（晚上 11 點到早上 8 點發的，早上 8 點才通知）
String communityPostedText(CommunityPost p, {DateTime? now}) {
  final at = p.notifyAt;
  if (at == null) return '發出去了，加入的店家都看得到';
  return at.isAfter((now ?? DateTime.now()).add(const Duration(minutes: 5))) ? '發出去了，早上 ${at.hour} 點會通知同區的店' : '發出去了，也通知同區的店了';
}

/// 發文；給 [edit] 就是改那一篇（分類和照片不能改）
Future<CommunityPost?> showCommunityComposer(BuildContext context,
        {required String storeId, required CommunityApi api, String? category, String draftKey = '', CommunityPost? edit}) =>
    showModalBottomSheet<CommunityPost>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      // 往下滑會直接關掉、來不及問要不要留著：只能按 ✕ 或點外面（這兩個都會先問）
      enableDrag: false,
      builder: (_) => _ComposeSheet(storeId: storeId, api: api, category: category ?? 'help', draftKey: draftKey, edit: edit),
    );

class _ComposeSheet extends StatefulWidget {
  const _ComposeSheet({required this.storeId, required this.api, required this.category, required this.draftKey, this.edit});
  final String storeId;
  final CommunityApi api;
  final String category;
  final String draftKey;
  final CommunityPost? edit;
  @override
  State<_ComposeSheet> createState() => _ComposeSheetState();
}

class _ComposeSheetState extends State<_ComposeSheet> {
  CommunityPost? get _edit => widget.edit;

  /// 上次先留著的
  late bool _restored = _edit == null && _drafts.containsKey(widget.draftKey);

  /// 打開時的內容：改貼文＝原本那篇；發文＝上次留著的草稿（沒有就空白）
  late _PostDraft _start = _edit != null
      ? _PostDraft(category: _edit!.category, title: _edit!.title, body: _edit!.body, need: _edit!.need)
      : _drafts[widget.draftKey] ?? _PostDraft(category: widget.category);

  late String _category = _start.category;
  late List<Uint8List> _photos = _start.photos;
  late final _title = TextEditingController(text: _start.title);
  late final _body = TextEditingController(text: _start.body);

  // 徵求的日期、時段、人數、薪資（ops 0334，都可以不填）
  late DateTime? _needOn = _start.need?.on;
  late int? _needPeople = _start.need?.people;
  late final _needTime = TextEditingController(text: _start.need?.time);
  late final _needPay = TextEditingController(text: _start.need?.pay);

  bool _picking = false;
  bool _tried = false;
  bool _busy = false;
  // 這一次送出的代號：網路不穩重按，資料庫只會收一篇
  final _clientId = communityClientId();
  Map<String, String> _problems = const {};
  Map<String, String> _needProblems = const {};

  /// 送不出去的原因，寫在按鈕上面
  String? _error;

  /// 已經有寫內容還按了範本：在範本按鈕下面說
  bool _templateBlocked = false;

  CommunityNeed? get _need {
    if (_category != 'help') return null;
    String? t(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    final n = CommunityNeed(on: _needOn, time: t(_needTime), people: _needPeople, pay: t(_needPay));
    return n.isEmpty ? null : n;
  }

  _PostDraft get _now => _PostDraft(category: _category, title: _title.text, body: _body.text, need: _need, photos: _photos);
  bool get _dirty => !_now.same(_start);

  void _check() {
    final need = _need;
    _problems = communityPostProblems(category: _category, title: _title.text, body: _body.text, need: need);
    _needProblems = need == null ? const {} : communityNeedProblems(need, keep: _edit?.need?.on);
  }

  /// 打字、選日期：畫面上的提示跟著變；按過送出的，紅字也跟著重新檢查
  void _changed([String? _]) => setState(() {
        _error = null;
        _templateBlocked = false;
        if (_tried) _check();
      });

  void _template() {
    final text = communityPostTemplates[_category] ?? communityPostTemplates['news']!;
    if (_body.text.trim().isNotEmpty) {
      setState(() => _templateBlocked = true);
      return;
    }
    _body.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.indexOf('：') + 1));
    _changed();
  }

  /// 不要上次留著的，重新寫
  void _restart() {
    _drafts.remove(widget.draftKey);
    _title.clear();
    _body.clear();
    _needTime.clear();
    _needPay.clear();
    setState(() {
      _restored = false;
      _needOn = null;
      _needPeople = null;
      _photos = const [];
      _tried = false;
      _error = null;
      _problems = const {};
      _needProblems = const {};
      _start = _PostDraft(category: _category);
    });
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final d = await showDatePicker(
      context: context,
      initialDate: _needOn == null || _needOn!.isBefore(today) ? today : _needOn,
      firstDate: today,
      lastDate: today.add(const Duration(days: 120)),
      helpText: '哪一天需要',
    );
    if (d != null && mounted) {
      _needOn = d;
      _changed();
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _needTime.dispose();
    _needPay.dispose();
    super.dispose();
  }

  /// 按 ✕、點外面、按返回：寫了東西先問要不要留著
  Future<void> _leave() async {
    if (_busy) return;
    if (!_dirty) {
      Navigator.pop(context);
      return;
    }
    if (_edit != null) {
      if (await confirmDiscard(context) && mounted) Navigator.pop(context);
      return;
    }
    final pick = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('要先留著嗎？'),
        content: const Text('這篇還沒送出。留著的話，下次按「發文」會接著寫。'),
        actions: [
          TextButton(key: const Key('community-draft-stay'), onPressed: () => Navigator.pop(c), child: const Text('繼續寫')),
          TextButton(
              key: const Key('community-draft-drop'),
              style: TextButton.styleFrom(foregroundColor: AppColors.bad),
              onPressed: () => Navigator.pop(c, 'drop'),
              child: const Text('不要了')),
          FilledButton(key: const Key('community-draft-keep'), onPressed: () => Navigator.pop(c, 'keep'), child: const Text('先留著')),
        ],
      ),
    );
    if (pick == null || !mounted) return;
    if (pick == 'keep' && !_now.isEmpty) {
      _drafts[widget.draftKey] = _now;
    } else {
      _drafts.remove(widget.draftKey);
    }
    Navigator.pop(context);
  }

  Future<void> _send() async {
    if (_busy || _picking) return;
    _tried = true;
    setState(() {
      _check();
      // 有錯的欄位可能捲到上面看不到，按鈕旁邊也要說
      const names = {'category': '分類', 'title': '標題', 'body': '內容', 'on': '哪一天', 'time': '時段', 'people': '幾位', 'pay': '薪資'};
      final wrong = [for (final k in names.keys) if (_problems.containsKey(k) || _needProblems.containsKey(k)) names[k]!];
      _error = wrong.isEmpty ? null : '${wrong.join('、')}還沒填好，看上面的紅字。';
    });
    if (_error != null) return;
    setState(() => _busy = true);
    try {
      final reason = await communitySendProblem(widget.api, widget.storeId);
      if (!mounted) return;
      if (reason != null) {
        setState(() {
          _busy = false;
          _error = reason;
        });
        return;
      }
      final CommunityPost p;
      if (_edit != null) {
        p = await widget.api.editPost(widget.storeId, _edit!, title: _title.text, body: _body.text, need: _need);
      } else if (_photos.isEmpty) {
        p = await widget.api
            .createPost(widget.storeId, category: _category, title: _title.text, body: _body.text, clientId: _clientId, need: _need);
      } else {
        p = await widget.api.createPhotoPost(widget.storeId,
            category: _category,
            title: _title.text,
            body: _body.text,
            clientId: _clientId,
            photos: List.unmodifiable(_photos),
            need: _need);
      }
      if (_edit == null) _drafts.remove(widget.draftKey);
      if (mounted) Navigator.pop(context, p);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final need = _need;
    final edit = _edit;
    // 改貼文：本來就在三天內的不會再通知一次
    final urgent = (need?.urgent() ?? false) && !(edit?.need?.urgent() ?? false);
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 8, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SheetTitle(edit == null ? '發一則貼文' : '修改貼文'),
            const SizedBox(height: 4),
            Text(edit == null ? '以店家名義公開給商圈成員' : '改好會標「改過」。分類和照片不能改，要換的話請刪掉重發。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            if (_restored)
              Row(key: const Key('community-draft-restored'), children: [
                Icon(Icons.edit_note_outlined, size: 20, color: AppColors.primary),
                const SizedBox(width: 6),
                const Expanded(child: Text('接著寫上次留著的', style: TextStyle(fontSize: AppType.small))),
                TextButton(key: const Key('community-draft-restart'), onPressed: _busy ? null : _restart, child: const Text('重新寫')),
              ]),
            const SizedBox(height: 12),
            if (edit == null) ...[
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final e in communityCategories.entries)
                  ChoiceChip(
                    key: Key('community-compose-cat-${e.key}'),
                    label: Text(e.value),
                    selected: _category == e.key,
                    onSelected: _busy
                        ? null
                        : (_) {
                            _category = e.key;
                            _changed();
                          },
                  ),
              ]),
              if (_problems['category'] != null) FieldNote(_problems['category']!),
              const SizedBox(height: 16),
            ],
            TextField(
              key: const Key('community-compose-title'),
              controller: _title,
              enabled: !_busy,
              onChanged: _changed,
              maxLength: 40,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(labelText: '標題', hintText: '一句話說要找什麼', errorText: _problems['title']),
            ),
            if (_category == 'help') ...[
              const SizedBox(height: 8),
              _NeedFields(
                on: _needOn,
                people: _needPeople,
                time: _needTime,
                pay: _needPay,
                problems: _needProblems,
                enabled: !_busy,
                onPickDate: _pickDate,
                onClearDate: () {
                  _needOn = null;
                  _changed();
                },
                onPeople: (v) {
                  _needPeople = v;
                  _changed();
                },
                onText: _changed,
              ),
              if (urgent)
                Padding(
                  key: const Key('community-urgent-note'),
                  padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.notifications_active_outlined, size: 18, color: AppColors.primary),
                    const SizedBox(width: 8),
                    const Expanded(
                        child: Text('三天內要用人，送出後會通知同區的店（一天一次，不寫店名）。',
                            style: TextStyle(fontSize: AppType.small, height: 1.45, fontWeight: FontWeight.w500))),
                  ]),
                ),
              const SizedBox(height: 8),
            ],
            if (edit == null) ...[
              Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('community-template'),
                    onPressed: _busy ? null : _template,
                    icon: const Icon(Icons.notes_outlined, size: 18),
                    label:
                        Text(switch (_category) { 'help' => '套用臨時支援範本', 'collab' => '套用聯名提案範本', 'used' => '套用器材規格範本', _ => '套用經驗分享範本' }),
                  )),
              if (_templateBlocked)
                const Padding(padding: EdgeInsets.only(bottom: 10), child: FieldNote('已經有寫內容了，清空之後才能套用範本。')),
            ] else
              const SizedBox(height: 8),
            TextField(
              key: const Key('community-compose-body'),
              controller: _body,
              enabled: !_busy,
              onChanged: _changed,
              maxLength: 500,
              minLines: need?.enough ?? false ? 2 : 4,
              maxLines: 10,
              decoration: InputDecoration(
                // 日期和時段都填了，標題就說得清楚（老闆 2026-12-23）
                labelText: need?.enough ?? false ? '內容（可以不填）' : '內容',
                hintText: '時間、地點、需要什麼，寫清楚比較容易有人回',
                alignLabelWithHint: true,
                errorText: _problems['body'],
                errorMaxLines: 2,
              ),
            ),
            const SizedBox(height: 8),
            if (edit == null) ...[
              CommunityPhotoPicker(
                  photos: _photos,
                  samplePhoto: widget.api is DemoCommunityApi ? (widget.api as DemoCommunityApi).samplePhoto : null,
                  disabled: _busy,
                  onChanged: (photos) {
                    _photos = photos;
                    _changed();
                  },
                  onBusy: (busy) => setState(() => _picking = busy)),
              const SizedBox(height: 12),
              Text('一天最多 5 篇。不要放客人、員工的個資和店裡的營業數字，也不要跟同業約定售價。',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.55)),
              const SizedBox(height: 16),
            ],
            CommunityProblem(_error),
            FilledButton(
              key: const Key('community-compose-send'),
              onPressed: _busy || _picking ? null : _send,
              child: Text(_busy
                  ? (edit == null ? '送出中…' : '儲存中…')
                  : _picking
                      ? '處理照片中…'
                      : edit != null
                          ? '儲存修改'
                          : _photos.isEmpty
                              ? '送出'
                              : '發布貼文與 ${_photos.length} 張照片'),
            ),
          ]),
        ),
      ),
    );
  }
}

/// 徵求的四個欄位：哪一天、時段、幾位、薪資（都可以不填）
class _NeedFields extends StatelessWidget {
  const _NeedFields({
    required this.on,
    required this.people,
    required this.time,
    required this.pay,
    required this.problems,
    required this.enabled,
    required this.onPickDate,
    required this.onClearDate,
    required this.onPeople,
    required this.onText,
  });
  final DateTime? on;
  final int? people;
  final TextEditingController time;
  final TextEditingController pay;
  final Map<String, String> problems;
  final bool enabled;
  final VoidCallback onPickDate;
  final VoidCallback onClearDate;
  final ValueChanged<int?> onPeople;

  /// 時段、薪資打字
  final ValueChanged<String> onText;

  @override
  Widget build(BuildContext context) {
    final date = on == null ? null : CommunityNeed(on: on).dateLabel;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('時間和人數（可以不填，填了別家店一眼就看到）', style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
        const SizedBox(height: 10),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: InkWell(
              key: const Key('community-need-on'),
              onTap: enabled ? onPickDate : null,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: InputDecorator(
                isEmpty: date == null,
                decoration: InputDecoration(
                  labelText: '哪一天',
                  errorText: problems['on'],
                  suffixIcon: date == null
                      ? const Icon(Icons.event_outlined, size: 20)
                      : IconButton(
                          key: const Key('community-need-on-clear'),
                          tooltip: '清除日期',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: enabled ? onClearDate : null),
                ),
                child: Text(date ?? ''),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              key: const Key('community-need-time'),
              controller: time,
              enabled: enabled,
              onChanged: onText,
              maxLength: 20,
              buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
              decoration: InputDecoration(labelText: '時段', hintText: '18:00–23:00', errorText: problems['time']),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: DropdownButtonFormField<int>(
              key: const Key('community-need-people'),
              initialValue: people,
              isExpanded: true,
              menuMaxHeight: 320,
              decoration: InputDecoration(labelText: '幾位', errorText: problems['people']),
              items: [
                const DropdownMenuItem<int>(value: null, child: Text('不填')),
                for (var i = 1; i <= 20; i++) DropdownMenuItem(value: i, child: Text('$i 位')),
              ],
              onChanged: enabled ? onPeople : null,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              key: const Key('community-need-pay'),
              controller: pay,
              enabled: enabled,
              onChanged: onText,
              maxLength: 20,
              buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
              decoration: InputDecoration(labelText: '薪資', hintText: '時薪 220', errorText: problems['pay']),
            ),
          ),
        ]),
        const SizedBox(height: 8),
      ]),
    );
  }
}

// ---------------------------------------------------------------------
// 貼文內頁
// ---------------------------------------------------------------------
class CommunityPostScreen extends StatefulWidget {
  const CommunityPostScreen(
      {super.key, required this.storeId, required this.api, required this.postId, this.preview, this.toNew = false});
  final String storeId;
  final CommunityApi api;
  final String postId;

  /// 從列表點進來時先畫出來，資料回來再補留言
  final CommunityPost? preview;

  /// 從「訊息」的新留言點進來：直接捲到第一則還沒看過的
  final bool toNew;
  @override
  State<CommunityPostScreen> createState() => _CommunityPostScreenState();
}

class _CommunityPostScreenState extends State<CommunityPostScreen> with CommunityVisibility<CommunityPostScreen> {
  late CommunityPost? _post = widget.preview;
  bool _loaded = false;
  String? _error;
  final _comment = TextEditingController();
  final _commentFocus = FocusNode();
  String _clientId = communityClientId();
  bool _sending = false;

  /// 正在回覆哪一則留言（ops 0334）
  CommunityComment? _replyTo;

  /// 這次打開才第一次看到的留言：打開就算看過了，但這一頁還開著的時候紅點先留著
  final _new = <String>{};
  final _firstNew = GlobalKey();
  bool _jumped = false;
  bool _renewing = false;

  void _jumpToNew() {
    if (!widget.toNew || _jumped || _new.isEmpty) return;
    _jumped = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final at = _firstNew.currentContext;
      if (at != null && at.mounted) {
        Scrollable.ensureVisible(at, alignment: 0.3, duration: AppMotion.fast, curve: AppMotion.curve);
      }
    });
  }

  void _reply(CommunityComment c) {
    setState(() => _replyTo = c);
    _commentFocus.requestFocus();
  }

  @override
  void initState() {
    super.initState();
    watchCommunity(widget.storeId, () {
      setState(() {
        _post = null;
        _loaded = false;
        _error = null;
      });
      _load();
    });
    _load();
  }

  @override
  void dispose() {
    _comment.dispose();
    _commentFocus.dispose();
    super.dispose();
  }

  String? _restriction = '確認發言權限中…';
  int _epoch = 0;
  Future<void> _load() async {
    if (!mounted) return;
    final epoch = ++_epoch;
    try {
      final readOnly = communityRestriction(widget.api, widget.storeId);
      final p = await widget.api.post(widget.storeId, widget.postId);
      final reason = await readOnly;
      if (epoch != _epoch) return;
      if (reason == communityAccessDenied) throw StateError(communityAccessDenied);
      _restriction = reason;
      if (mounted) {
        setState(() {
          _post = p;
          _new.addAll([for (final c in p.commentList) if (c.isNew) c.id]);
          _loaded = true;
          _error = null;
        });
        _jumpToNew();
      }
    } catch (_) {
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _post = null;
        _error = '貼文可能已移除，請確認連線及商圈權限。';
        _loaded = false;
      });
    }
  }

  Future<void> _send() async {
    final raw = _comment.text;
    final text = raw.trim();
    if (text.isEmpty || _sending || _restriction != null) return;
    if (communityOnlyLink(text)) {
      showMessage(context, '只有網址不能留，請說明一下是什麼', error: true);
      return;
    }
    if (text.length > 300) {
      showMessage(context, '留言最多 300 個字', error: true);
      return;
    }
    setState(() => _sending = true);
    try {
      final epoch = _epoch;
      if (!await communityMaySend(context, widget.api, widget.storeId) || !mounted || epoch != _epoch) return;
      await widget.api.addComment(widget.storeId, widget.postId, text, _clientId, replyTo: _replyTo?.id);
      notifyCommunityChanged(widget.storeId, CommunityChange.posts);
      if (!mounted) return;
      communityClearSent(_comment, raw);
      _clientId = communityClientId();
      setState(() => _replyTo = null);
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
      final epoch = _epoch;
      final next = await widget.api.solvePost(widget.storeId, p.id, !p.solved);
      notifyCommunityChanged(widget.storeId, CommunityChange.posts);
      if (!mounted || epoch != _epoch) return;
      setState(() => _post = p.copyWith(status: next.status));
      showMessage(context, next.solved ? '改成已解決了' : '改回徵求中');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  void _edited(String said) {
    notifyCommunityChanged(widget.storeId, CommunityChange.posts);
    if (!mounted) return;
    showMessage(context, said, top: true);
    _load();
  }

  Future<void> _edit() async {
    final next = await showCommunityComposer(context, storeId: widget.storeId, api: widget.api, edit: _post!);
    if (next == null) {
      await _load(); // 存的時候發現別人先改過：關掉面板就看得到最新的
      return;
    }
    final at = next.notifyAt;
    _edited(at == null
        ? '改好了'
        : at.isAfter(DateTime.now().add(const Duration(minutes: 5)))
            ? '改好了，早上 ${at.hour} 點會通知同區的店'
            : '改好了，也通知同區的店了');
  }

  /// 沒寫日期、放了 30 天收起來的徵求：還在找就原樣再放 30 天（ops 0359）
  Future<void> _renew() async {
    final p = _post!;
    setState(() => _renewing = true);
    try {
      await widget.api.editPost(widget.storeId, p, title: p.title, body: p.body, need: p.need);
      _edited('好，再放 30 天');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _renewing = false);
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
      notifyCommunityChanged(widget.storeId, CommunityChange.posts);
      notifyCommunityChanged(widget.storeId, CommunityChange.inbox);
      if (!mounted) return;
      showMessage(context, '貼文刪掉了');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _commentMenu(CommunityComment c) async {
    // 別家店的留言：⋯ 只剩檢舉，直接打開；看名片改成點頭像或店名（12/20 實測）
    final action = !c.mine
        ? 'report'
        : await showModalBottomSheet<String>(
            context: context,
            builder: (s) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                ListTile(
                  leading: Icon(Icons.delete_outline, color: AppColors.bad),
                  title: Text('刪除這則留言', style: TextStyle(color: AppColors.bad)),
                  onTap: () => Navigator.pop(s, 'delete'),
                ),
              ]),
            ),
          );
    if (!mounted || action == null) return;
    if (action == 'delete') {
      try {
        await widget.api.deleteComment(widget.storeId, c.id);
        notifyCommunityChanged(widget.storeId, CommunityChange.posts);
        await _load();
      } catch (e) {
        if (mounted) showMessage(context, friendlyError(e), error: true);
      }
    } else if (action == 'report') {
      await showCommunityReport(context,
          storeId: widget.storeId, api: widget.api, kind: 'comment', id: c.id, what: '這則留言', blockStore: c.store);
      await _load();
    }
  }

  Future<void> _message() async {
    final p = _post!;
    await communityTalkTo(context,
        storeId: widget.storeId, api: widget.api, store: p.store, pair: p.pair, postId: p.id, initial: communityInterestText(p));
    if (mounted) await _load(); // 按鈕照新的狀態換（已邀請、打開對話…）
  }

  /// 本店的貼文：過期的說怎麼再放出來；改成已解決、修改、刪除
  Widget _ownActions(CommunityPost p) {
    final canEdit = _restriction == null && !p.hidden && _loaded;
    final dated = p.need?.on != null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (p.expired) ...[
        Container(
          key: const Key('community-post-expired'),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(color: AppColors.cardHigh, borderRadius: BorderRadius.circular(AppRadius.md)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(dated ? '日期過了，已經收起來。還在找的話，改個日期就會再放出來。' : '放了 30 天，已經收起來。還在找的話，可以再放 30 天。',
                style: const TextStyle(fontSize: AppType.small, height: 1.5)),
            if (canEdit) ...[
              const SizedBox(height: 10),
              FilledButton.tonal(
                key: const Key('community-post-renew'),
                onPressed: _renewing ? null : (dated ? _edit : _renew),
                child: Text(dated ? '改日期' : '還在找，再放 30 天'),
              ),
            ],
          ]),
        ),
        const SizedBox(height: 12),
      ],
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
        if (p.hasStatus && canEdit && !p.solved) const SizedBox(width: 12),
        // 已解決的要改先「改回徵求中」
        if (canEdit && !p.solved)
          Expanded(
            child: OutlinedButton.icon(
              key: const Key('community-post-edit'),
              onPressed: _edit,
              icon: const Icon(Icons.edit_outlined),
              label: const Text('修改'),
            ),
          ),
      ]),
      const SizedBox(height: 4),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          key: const Key('community-post-delete'),
          style: TextButton.styleFrom(foregroundColor: AppColors.bad),
          onPressed: _delete,
          icon: const Icon(Icons.delete_outline),
          label: const Text('刪除'),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final p = _post;
    Widget body;
    if (p == null) {
      body = _error != null
          ? CommunityNotice(icon: Icons.visibility_off_outlined, title: '這篇貼文看不到了', text: _error!, action: ('再試一次', _load))
          : const Center(child: CircularProgressIndicator());
    } else {
      body = Column(children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(16, 16, 16, 24), children: [
              communityColumn(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                CommunityStoreLine(
                  store: p.store,
                  time: p.createdAt,
                  mine: p.mine,
                  edited: p.edited,
                  onTap: p.mine || p.store.cid == null
                      ? null
                      : () => openCommunityStore(context, storeId: widget.storeId, api: widget.api, cid: p.store.cid!),
                ),
                const SizedBox(height: 16),
                Wrap(spacing: 6, runSpacing: 5, children: communityPostTags(p)),
                const SizedBox(height: 12),
                SelectableText(p.title, style: const TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w600, height: 1.35)),
                if (p.need != null) ...[
                  const SizedBox(height: 12),
                  CommunityNeedLine(p.need!, dim: p.solved || p.expired),
                ],
                if (p.body.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  SelectableText(p.body, style: const TextStyle(fontSize: AppType.body, height: 1.7)),
                ],
                if (_loaded && !p.hidden && p.photoCount > 0) ...[
                  const SizedBox(height: 18),
                  CommunityPhotoGallery(key: ValueKey(p.id), storeId: widget.storeId, api: widget.api, post: p)
                ],
                if (p.hidden) ...[
                  const SizedBox(height: 12),
                  Text('這篇被多家店檢舉，先隱藏起來了，別家店看不到。平台看過後會恢復或移除。',
                      style: TextStyle(color: AppColors.warn, fontSize: AppType.small, height: 1.5)),
                ],
                const SizedBox(height: 20),
                if (p.mine)
                  _ownActions(p)
                else if (p.store.cid != null && _loaded && (_restriction == null || communityTalk(p.pair).open))
                  // 徵求、合作還在找：一鍵「我有興趣」，邀請先帶好一句話（ops 0334）；邀請過、在對話的照狀態寫（ops 0359）
                  CommunityTalkButton(
                      buttonKey: const Key('community-post-message'),
                      pair: p.pair,
                      interested: communityInterested(p),
                      onPressed: _message),
                const SizedBox(height: 24),
                Divider(color: AppColors.line, height: 1),
                const SizedBox(height: 16),
                Text(p.commentList.isEmpty ? (_loaded ? '還沒有留言' : '留言') : '${p.commentList.length} 則留言',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontWeight: FontWeight.w500)),
                const SizedBox(height: 8),
                for (final c in p.commentList)
                  _CommentTile(c,
                      key: c.id == p.commentList.where((x) => _new.contains(x.id)).firstOrNull?.id ? _firstNew : null,
                      isNew: _new.contains(c.id),
                      onMore: () => _commentMenu(c),
                      onReply: _restriction != null || p.hidden || !_loaded ? null : () => _reply(c),
                      onStore: c.mine || c.store.cid == null || c.store.left
                          ? null
                          : () async {
                              await openCommunityStore(context, storeId: widget.storeId, api: widget.api, cid: c.store.cid!);
                              await _load();
                            }),
              ])),
            ]),
          ),
        ),
        if (_restriction != null)
          CommunityReadOnly(_restriction!)
        else if (!p.hidden && _loaded)
          CommunityComposer(
            controller: _comment,
            focusNode: _commentFocus,
            replyTo: _replyTo?.store.name,
            onCancelReply: () => setState(() => _replyTo = null),
            hint: _replyTo == null ? '公開留言，加入的店家都看得到' : '回覆${_replyTo!.store.name}，大家都看得到',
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
  const _CommentTile(this.c, {super.key, this.isNew = false, required this.onMore, this.onStore, this.onReply});
  final CommunityComment c;

  /// 還沒看過的：時間旁邊一個紅點
  final bool isNew;
  final VoidCallback onMore;

  /// 回覆這則（ops 0334）；不能發言時沒有
  final VoidCallback? onReply;

  /// 點頭像或店名打開名片；自己的留言、已離開的店沒有
  final VoidCallback? onStore;
  @override
  Widget build(BuildContext context) {
    final name = Text(c.mine ? '${c.store.name}（本店）' : c.store.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontWeight: FontWeight.w600, fontSize: AppType.small, color: c.store.left ? AppColors.muted : AppColors.text));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(
          button: onStore != null,
          label: onStore == null ? null : '看 ${c.store.name} 的名片',
          excludeSemantics: onStore != null,
          child: InkWell(
            key: Key('community-comment-store-${c.id}'),
            onTap: onStore,
            customBorder: const CircleBorder(),
            child: CommunityAvatar(c.store, size: 32),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(
                child: onStore == null ? name : InkWell(onTap: onStore, borderRadius: BorderRadius.circular(4), child: name),
              ),
              const SizedBox(width: 8),
              Text(communityAgo(c.createdAt), style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
              if (isNew) ...[const SizedBox(width: 6), Semantics(label: '新留言', child: const CommunityDot(size: 7))],
            ]),
            if (c.replyToStore != null) ...[
              const SizedBox(height: 3),
              Row(children: [
                Icon(Icons.subdirectory_arrow_right, size: 14, color: AppColors.muted),
                const SizedBox(width: 3),
                Flexible(
                  child: Text('回覆${c.replyToStore!.name}',
                      key: Key('community-comment-replyto-${c.id}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
                ),
              ]),
            ],
            const SizedBox(height: 4),
            SelectableText(c.body, style: const TextStyle(height: 1.55)),
            if (onReply != null && !c.mine)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: Key('community-comment-reply-${c.id}'),
                  onPressed: onReply,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 0),
                    minimumSize: const Size(44, 32),
                    foregroundColor: AppColors.muted,
                    textStyle: AppFont.base.copyWith(fontSize: AppType.caption, fontWeight: FontWeight.w600),
                  ),
                  child: const Text('回覆'),
                ),
              ),
          ]),
        ),
        IconButton(
          key: Key('community-comment-more-${c.id}'),
          tooltip: c.mine ? '刪除留言' : '檢舉這則留言',
          visualDensity: VisualDensity.compact,
          icon: Icon(c.mine ? Icons.more_horiz : Icons.flag_outlined, color: AppColors.muted, size: 20),
          onPressed: onMore,
        ),
      ]),
    );
  }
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
    this.focusNode,
    this.replyTo,
    this.onCancelReply,
  });
  final FocusNode? focusNode;

  /// 正在回覆的店名（留言用）；按 × 取消
  final String? replyTo;
  final VoidCallback? onCancelReply;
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
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: communityColumn(Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (replyTo != null)
                Padding(
                  key: const Key('community-reply-chip'),
                  padding: const EdgeInsets.only(left: 6, bottom: 6),
                  child: Container(
                    padding: const EdgeInsets.only(left: 10),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppColors.primary.withValues(alpha: 0.35)),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.subdirectory_arrow_right, size: 16, color: AppColors.primary),
                      const SizedBox(width: 4),
                      Flexible(
                          child: Text('回覆$replyTo',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: AppType.small, fontWeight: FontWeight.w500))),
                      IconButton(
                        key: const Key('community-reply-cancel'),
                        tooltip: '不回覆了',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: onCancelReply,
                      ),
                    ]),
                  ),
                ),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(
                  child: TextField(
                    key: fieldKey,
                    focusNode: focusNode,
                    controller: controller,
                    minLines: 1,
                    maxLines: 5,
                    maxLength: maxLength,
                    textInputAction: TextInputAction.newline,
                    // 不留字數那一行的空間，輸入框才會跟右邊的送出鈕齊底
                    buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
                    decoration: InputDecoration(
                      hintText: hint,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(22)), borderSide: BorderSide.none),
                      enabledBorder:
                          const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(22)), borderSide: BorderSide.none),
                      focusedBorder: OutlineInputBorder(
                          borderRadius: const BorderRadius.all(Radius.circular(22)),
                          borderSide: BorderSide(color: AppColors.primary.withValues(alpha: 0.6))),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 44,
                  height: 44,
                  child: IconButton.filled(
                    key: sendKey,
                    tooltip: '送出',
                    padding: EdgeInsets.zero,
                    style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap, minimumSize: const Size(44, 44)),
                    onPressed: busy ? null : onSend,
                    icon: busy
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.arrow_upward),
                  ),
                ),
              ]),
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

class _CommunityStoreScreenState extends State<CommunityStoreScreen> with CommunityVisibility<CommunityStoreScreen> {
  CommunityStoreCard? _card;
  String? _error;

  @override
  void initState() {
    super.initState();
    watchCommunity(widget.storeId, () {
      setState(() {
        _card = null;
        _error = null;
      });
      _load();
    }, list: CommunityChange.posts);
    _load();
  }

  String? _restriction = '確認發言權限中…';
  int _epoch = 0;
  Future<void> _load() async {
    if (!mounted) return;
    final epoch = ++_epoch;
    try {
      final readOnly = communityRestriction(widget.api, widget.storeId);
      final c = await widget.api.storeCard(widget.storeId, widget.cid);
      final reason = await readOnly;
      if (epoch != _epoch) return;
      if (reason == communityAccessDenied) throw StateError(communityAccessDenied);
      _restriction = reason;
      if (mounted) {
        setState(() {
          _card = c;
          _error = null;
        });
      }
    } catch (_) {
      if (epoch != _epoch || !mounted) return;
      setState(() {
        _card = null;
        _error = '請確認連線及商圈權限。';
      });
    }
  }

  Future<void> _message() async {
    final c = _card!;
    await communityTalkTo(context, storeId: widget.storeId, api: widget.api, store: c.store, pair: c.pair);
    await _load();
  }

  Future<void> _block(bool on) async {
    final c = _card!;
    if (on) {
      final ok = await confirmCommunityBlock(context, c.store.name);
      if (ok != true) return;
    }
    try {
      await changeCommunityBlock(widget.api, widget.storeId, widget.cid, on);
      if (!mounted) return;
      showMessage(context, on ? '已封鎖 ${c.store.name}' : '已解除封鎖');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _card;
    Widget body;
    if (_error != null) {
      body = CommunityNotice(icon: Icons.storefront_outlined, title: '看不到這家店', text: _error!, action: ('再試一次', _load));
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
          if (s.hours != null || s.ig != null) ...[
            const SizedBox(height: 12),
            CommunityContactLines(hours: s.hours, ig: s.ig),
          ],
          const SizedBox(height: 20),
          if (c.blocked)
            Text('你封鎖了這家店：互相看不到貼文，也不能私訊。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small))
          else if (_restriction != null && !communityTalk(c.pair).open)
            CommunityReadOnly(_restriction!)
          else
            CommunityTalkButton(buttonKey: const Key('community-store-message'), pair: c.pair, onPressed: _message),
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
          if (!c.blocked)
            Text(c.posts.isEmpty ? '這家店還沒發過貼文' : '最近的貼文',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontWeight: FontWeight.w500)),
          const SizedBox(height: 8),
          if (!c.blocked)
            for (final p in c.posts) ...[
              CommunityPostCard(
                key: ValueKey(p.id),
                api: widget.api,
                storeId: widget.storeId,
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

/// 名片上的營業時間和 IG（ops 0334）。IG 只顯示帳號、可以複製，不做成連結（跟貼文裡的網址一樣）
class CommunityContactLines extends StatelessWidget {
  const CommunityContactLines({super.key, this.hours, this.ig});
  final String? hours;
  final String? ig;
  @override
  Widget build(BuildContext context) {
    Widget line(IconData icon, Widget text) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Icon(icon, size: 17, color: AppColors.muted),
            const SizedBox(width: 8),
            Expanded(child: text),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (hours != null) line(Icons.schedule_outlined, Text(hours!, key: const Key('community-card-hours'))),
      if (ig != null) line(Icons.photo_camera_outlined, SelectableText('IG　@$ig', key: const Key('community-card-ig'))),
    ]);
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
/// 徵求、合作還沒解決也沒過期：按鈕叫「我有興趣」
bool communityInterested(CommunityPost p) => (p.category == 'help' || p.category == 'collab') && !p.solved && !p.expired;

/// 「我有興趣」先帶好的第一句話（可以改）；不是徵求、合作就不帶
String? communityInterestText(CommunityPost p) => communityInterested(p) ? '看到你們的「${p.title}」，我們有興趣，方便聊聊嗎？' : null;

/// 按了私訊那顆按鈕：已經有對話（或邀請還在等）就打開；沒有就寫第一則邀請，送出後打開那個對話
Future<void> communityTalkTo(BuildContext context,
    {required String storeId,
    required CommunityApi api,
    required CommunityStoreRef store,
    CommunityPair? pair,
    String? postId,
    String? initial}) async {
  var id = communityTalk(pair).open ? pair!.threadId : null;
  CommunityThread? sent;
  if (id == null) {
    if (store.cid == null) return;
    sent = await showCommunityInvite(context, storeId: storeId, api: api, store: store, postId: postId, initial: initial);
    id = sent?.id;
  }
  if (id == null || !context.mounted) return;
  final thread = id;
  await Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => CommunityThreadScreen(storeId: storeId, api: api, threadId: thread, preview: sent),
  ));
}

Future<CommunityThread?> showCommunityInvite(BuildContext context,
        {required String storeId, required CommunityApi api, required CommunityStoreRef store, String? postId, String? initial}) =>
    showModalBottomSheet<CommunityThread>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false, // 往下滑會跳過「還沒儲存」的提醒
      builder: (_) => _InviteSheet(storeId: storeId, api: api, store: store, postId: postId, initial: initial),
    );

class _InviteSheet extends StatefulWidget {
  const _InviteSheet({required this.storeId, required this.api, required this.store, this.postId, this.initial});
  final String storeId;
  final CommunityApi api;
  final CommunityStoreRef store;
  final String? postId;
  final String? initial;
  @override
  State<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends State<_InviteSheet> {
  late final _text = TextEditingController(text: widget.initial);
  final _clientId = communityClientId();
  String? _problem;
  String? _error; // 送不出去的原因，寫在按鈕上面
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
      _error = null;
      _busy = true;
    });
    try {
      final reason = await communitySendProblem(widget.api, widget.storeId);
      if (!mounted) return;
      if (reason != null) {
        setState(() {
          _busy = false;
          _error = reason;
        });
        return;
      }
      final thread = await widget.api.invite(widget.storeId, widget.store.cid!, t, _clientId, postId: widget.postId);
      notifyCommunityChanged(widget.storeId, CommunityChange.inbox);
      if (mounted) Navigator.pop(context, thread);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => UnsavedGuard(
      busy: _busy,
      dirty: () => _text.text.trim().isNotEmpty && _text.text.trim() != (widget.initial ?? '').trim(),
      child: Padding(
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
            CommunityProblem(_error),
            FilledButton(
              key: const Key('community-invite-send'),
              onPressed: _busy ? null : _send,
              child: Text(_busy ? '送出中…' : '送出邀請'),
            ),
          ]),
        ),
      ));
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
  String? _error; // 送不出去的原因，寫在按鈕上面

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
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.report(widget.storeId, kind: widget.kind, id: widget.id, reason: _reason!, note: _note.text);
      final cid = widget.blockStore?.cid;
      if (_block && cid != null) {
        await changeCommunityBlock(widget.api, widget.storeId, cid, true);
      }
      if (!mounted) return;
      showMessage(context, _block ? '收到了，也封鎖了這家店' : '收到了，平台會看過再處理');
      Navigator.pop(context, _block && cid != null);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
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
          CommunityProblem(_error),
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
