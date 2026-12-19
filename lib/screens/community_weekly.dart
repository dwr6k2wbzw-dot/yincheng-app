import 'package:flutter/material.dart';

import '../data/community.dart';
import '../theme.dart';
import 'community_access.dart';
import 'community_posts.dart';

/// 即時用已授權的商圈動態產生精選，不記錄店內行為或在外部推播內文。
class CommunityWeekly extends StatefulWidget {
  const CommunityWeekly({super.key, required this.api, required this.storeId, required this.area});
  final CommunityApi api;
  final String storeId;
  final String area;
  @override
  State<CommunityWeekly> createState() => _CommunityWeeklyState();
}

/// 雙方都提供縣市時必須一致；僅填行政區的名片沿用行政區比對。
bool _sameArea(String a, String b) {
  String normalize(String area) => area.replaceAll(RegExp(r'\s+'), '').replaceAll('臺', '台');
  final x = normalize(a), y = normalize(b);
  if (x.isEmpty || y.isEmpty) return false;
  if (x == y) return true;
  final full = RegExp(r'^(.+?[縣市])(.+[區鄉鎮市])$');
  final first = full.firstMatch(x), second = full.firstMatch(y);
  if (first != null && second != null) return false;
  return first?.group(2) == y || second?.group(2) == x;
}

List<CommunityPost> weeklyPicks(Iterable<CommunityPost> posts, DateTime now, String area, Set<String> topics, bool localOnly) {
  final since = now.subtract(const Duration(days: 7));
  final visible = posts
      .where((p) =>
          !p.mine &&
          !p.hidden &&
          !p.solved &&
          !p.store.left &&
          topics.contains(p.category) &&
          (!localOnly || _sameArea(p.store.area, area)) &&
          !p.createdAt.isAfter(now) &&
          !p.createdAt.isBefore(since))
      .toList();
  visible.sort((a, b) {
    final local = (_sameArea(b.store.area, area) ? 1 : 0) - (_sameArea(a.store.area, area) ? 1 : 0);
    return local != 0 ? local : b.createdAt.compareTo(a.createdAt);
  });
  return visible.take(5).toList();
}

class _CommunityWeeklyState extends State<CommunityWeekly> with CommunityVisibility<CommunityWeekly> {
  final _topics = communityCategories.keys.toSet();
  bool _local = false;
  List<CommunityPost>? _items;
  String? _error;
  int _version = 0;
  @override
  void initState() {
    super.initState();
    watchCommunity(widget.storeId, _refresh, list: CommunityChange.posts);
    _refresh();
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    final version = ++_version;
    setState(() {
      _items = null;
      _error = null;
    });
    try {
      final loaded = <CommunityPost>[];
      DateTime? before;
      final since = DateTime.now().subtract(const Duration(days: 7));
      for (var i = 0; i < 5; i++) {
        final page = await widget.api.feed(widget.storeId, before: before);
        if (!mounted || version != _version) return;
        loaded.addAll(page.posts);
        if (!page.more || page.posts.isEmpty) break;
        final next = page.posts.last.createdAt;
        if (next.isBefore(since) || (before != null && !next.isBefore(before))) break;
        before = next;
      }
      if (mounted && version == _version) setState(() => _items = loaded);
    } catch (_) {
      if (mounted && version == _version) setState(() => _error = '請確認連線及商圈權限。');
    }
  }

  Future<void> _read(CommunityPost p) async {
    await Navigator.push(context,
        MaterialPageRoute(builder: (_) => CommunityPostScreen(api: widget.api, storeId: widget.storeId, postId: p.id, preview: p)));
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final label = CommunityCard(name: '', area: widget.area, kind: 'other').shortArea;
    final items = weeklyPicks(_items ?? const [], DateTime.now(), widget.area, _topics, _local);
    return Scaffold(
      appBar: AppBar(title: const Text('本週精選'), actions: [
        IconButton(icon: const Icon(Icons.refresh), tooltip: '重新整理', onPressed: _refresh),
      ]),
      body: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(16, 12, 16, 42), children: [
            communityColumn(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('近 7 天 · 同區優先', style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              const Text('選擇你想看的主題', style: TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text('從近期動態挑選最多五則，略過已解決的貼文。', style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 10),
              Wrap(spacing: 7, runSpacing: 4, children: [
                for (final e in communityCategories.entries)
                  FilterChip(
                      label: Text(e.value),
                      selected: _topics.contains(e.key),
                      onSelected: (on) => setState(() {
                            if (on) {
                              _topics.add(e.key);
                            } else {
                              _topics.remove(e.key);
                            }
                          })),
                if (widget.area.isNotEmpty)
                  FilterChip(label: Text('只看$label'), selected: _local, onSelected: (on) => setState(() => _local = on)),
              ]),
              const SizedBox(height: 18),
              if (_error != null)
                communityLoadError(_error!, _refresh)
              else if (_items == null)
                const Center(child: CircularProgressIndicator())
              else if (items.isEmpty)
                Text(_topics.isEmpty ? '請先選一個想看的主題。' : '這週沒有符合的貼文，可以換個主題看看。')
              else
                for (final p in items)
                  Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child:
                          CommunityPostCard(key: ValueKey(p.id), post: p, api: widget.api, storeId: widget.storeId, onTap: () => _read(p))),
            ])),
          ])),
    );
  }
}
