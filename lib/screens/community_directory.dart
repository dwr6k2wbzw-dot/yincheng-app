import 'package:flutter/material.dart';

import '../data/community.dart';
import '../data/tw_districts.dart';
import '../theme.dart';
import 'community_access.dart';
import 'community_posts.dart';

/// 店家名錄（ops 0334）：加入商圈的店，跟本店同區的排前面，可以照縣市、區、類型找。
/// 只列對外名片上的東西（店名、區、類型、介紹、營業時間、IG），沒有地址電話。
class CommunityDirectoryScreen extends StatefulWidget {
  const CommunityDirectoryScreen({super.key, required this.storeId, required this.api});
  final String storeId;
  final CommunityApi api;
  @override
  State<CommunityDirectoryScreen> createState() => _CommunityDirectoryScreenState();
}

class _CommunityDirectoryScreenState extends State<CommunityDirectoryScreen> with CommunityVisibility<CommunityDirectoryScreen> {
  String? _city;
  String? _district;
  String? _kind;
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

  Future<void> _load() async {
    if (!mounted) return;
    final seq = ++_seq;
    setState(() => _error = null);
    try {
      final list = await widget.api.directory(widget.storeId, kind: _kind, area: _area);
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
        title: _city == null && _kind == null ? '商圈裡還沒有別家店' : '這個條件找不到店家',
        text: _city == null && _kind == null ? '有店家加入後會出現在這裡。' : '換個縣市或類型看看。',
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
          child: communityColumn(Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: DropdownButtonFormField<String?>(
                key: const Key('community-dir-city'),
                initialValue: _city,
                isExpanded: true,
                menuMaxHeight: 360,
                decoration: const InputDecoration(labelText: '縣市', isDense: true),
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
                decoration: const InputDecoration(labelText: '區', isDense: true),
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
