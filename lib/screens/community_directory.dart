import 'dart:async';

import 'package:flutter/material.dart';

import '../data/community.dart';
import '../data/tw_districts.dart';
import '../theme.dart';
import 'community_access.dart';
import 'community_posts.dart';

/// 店家名錄（ops 0334）：加入商圈的店，跟本店同區的排前面，可以打店名找（ops 0359），也可以照縣市、區、類型找。
/// 只列對外名片上的東西（店名、區、類型、介紹、營業時間、IG），沒有地址電話。
class CommunityDirectoryScreen extends StatefulWidget {
  const CommunityDirectoryScreen({super.key, required this.storeId, required this.api, this.query = ''});
  final String storeId;
  final CommunityApi api;

  /// 從動態搜尋帶過來的字
  final String query;
  @override
  State<CommunityDirectoryScreen> createState() => _CommunityDirectoryScreenState();
}

class _CommunityDirectoryScreenState extends State<CommunityDirectoryScreen> with CommunityVisibility<CommunityDirectoryScreen> {
  String? _city;
  String? _district;
  String? _kind;
  late final _search = TextEditingController(text: widget.query);
  late String _q = widget.query.trim();
  Timer? _searchWait;
  List<CommunityDirectoryEntry>? _stores;
  String? _error;
  int _seq = 0;

  String? get _area => _city == null ? null : '$_city${_district ?? ''}';

  @override
  void initState() {
    super.initState();
    watchCommunity(widget.storeId, () {
      setState(() => _stores = null);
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

  // 打字停一下再查，不要每個字都問一次資料庫（跟動態的搜尋一樣）
  void _typed(String v) {
    setState(() {}); // 有字才出現清除鈕
    _searchWait?.cancel();
    _searchWait = Timer(const Duration(milliseconds: 450), () => _searchNow(v));
  }

  void _searchNow(String v) {
    _searchWait?.cancel();
    if (v.trim() == _q || !mounted) return;
    _set(() => _q = v.trim());
  }

  bool get _filtered => _city != null || _kind != null || _q.isNotEmpty;

  Future<void> _load() async {
    if (!mounted) return;
    final seq = ++_seq;
    setState(() => _error = null);
    try {
      final list = await widget.api.directory(widget.storeId, kind: _kind, area: _area, q: _q);
      if (!mounted || seq != _seq) return;
      setState(() => _stores = list);
    } catch (_) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _stores = null;
        _error = '請確認連線及商圈權限。';
      });
    }
  }

  void _set(VoidCallback change) {
    setState(() {
      change();
      _stores = null;
    });
    _load();
  }

  Future<void> _open(CommunityDirectoryEntry e) async {
    final cid = e.store.cid;
    if (cid == null) return;
    await openCommunityStore(context, storeId: widget.storeId, api: widget.api, cid: cid);
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final stores = _stores;
    Widget list;
    if (_error != null) {
      list = communityLoadError(_error!, _load);
    } else if (stores == null) {
      list = const Center(child: CircularProgressIndicator());
    } else if (stores.isEmpty) {
      list = CommunityNotice(
        icon: Icons.storefront_outlined,
        title: !_filtered ? '商圈裡還沒有別家店' : (_q.isNotEmpty ? '找不到「$_q」' : '這個條件找不到店家'),
        text: !_filtered ? '有店家加入後會出現在這裡。' : (_q.isNotEmpty ? '可能還沒加入商圈。換個字，或把縣市、類型改成全部試試。' : '換個縣市或類型看看。'),
      );
    } else {
      list = RefreshIndicator(
        onRefresh: _load,
        child: ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          itemCount: stores.length,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (_, i) => communityColumn(_StoreTile(stores[i], onTap: () => _open(stores[i]))),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('店家名錄')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: communityColumn(CommunitySearchField(
              fieldKey: const Key('community-dir-search'), controller: _search, hint: '搜尋店名', onChanged: _typed, onSubmitted: _searchNow)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: communityColumn(Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: DropdownButtonFormField<String?>(
                key: const Key('community-dir-city'),
                initialValue: _city,
                isExpanded: true,
                menuMaxHeight: 360,
                // 不用 isDense：框太矮，字的上下會被切到（老闆 2026-12-23）
                decoration: const InputDecoration(labelText: '縣市'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('全部')),
                  for (final c in twDistricts.keys) DropdownMenuItem(value: c, child: Text(c)),
                ],
                onChanged: (v) => _set(() {
                  _city = v;
                  _district = null;
                }),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DropdownButtonFormField<String?>(
                key: ValueKey('community-dir-district-$_city'),
                initialValue: _district,
                isExpanded: true,
                menuMaxHeight: 360,
                decoration: const InputDecoration(labelText: '區'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('全部')),
                  for (final d in twDistricts[_city] ?? const <String>[]) DropdownMenuItem(value: d, child: Text(d)),
                ],
                onChanged: _city == null ? null : (v) => _set(() => _district = v),
              ),
            ),
          ])),
        ),
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: communityColumn(SizedBox(
                width: double.infinity,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(0, 12, 0, 10),
                  child: Row(children: [
                    for (final (key, label) in [(null, '全部類型'), ...communityKinds.entries.map((e) => (e.key, e.value))])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          key: Key('community-dir-kind-${key ?? 'all'}'),
                          showCheckmark: false,
                          selectedColor: AppColors.primary,
                          labelStyle: AppFont.base
                              .copyWith(color: _kind == key ? AppColors.onPrimary : AppColors.text, fontWeight: FontWeight.w600),
                          shape: const StadiumBorder(),
                          label: Text(label),
                          selected: _kind == key,
                          onSelected: (_) => _set(() => _kind = key),
                        ),
                      ),
                  ]),
                )))),
        Expanded(child: list),
      ]),
    );
  }
}

class _StoreTile extends StatelessWidget {
  const _StoreTile(this.e, {required this.onTap});
  final CommunityDirectoryEntry e;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final s = e.store;
    return Material(
      color: AppColors.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg), side: BorderSide(color: AppColors.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('community-dir-store-${s.cid}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CommunityAvatar(s, size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.name,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 17)),
                const SizedBox(height: 2),
                Text([if (s.area.isNotEmpty) s.shortArea, s.kindLabel].join('　'),
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
                if (s.intro != null && s.intro!.trim().isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(s.intro!, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(height: 1.45)),
                ],
                if (s.hours != null) ...[
                  const SizedBox(height: 6),
                  Row(children: [
                    Icon(Icons.schedule_outlined, size: 15, color: AppColors.muted),
                    const SizedBox(width: 5),
                    Flexible(child: Text(s.hours!, style: TextStyle(color: AppColors.muted, fontSize: AppType.caption))),
                  ]),
                ],
              ]),
            ),
            const SizedBox(width: 8),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              if (e.posts30d > 0) Text('近 30 天 ${e.posts30d} 篇', style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
              const SizedBox(height: 4),
              Icon(Icons.chevron_right, color: AppColors.muted),
            ]),
          ]),
        ),
      ),
    );
  }
}
