// 點單的菜單（ops 0274；老闆、店長）：分類、餐點、加料這類選項。賣完在這裡、櫃檯長按都能標。
// 分類可以選「算進哪個營收分類」，帶入每日營收時照這個放（老闆 2026-12-16）。
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import '../widgets/read_only.dart';

class PosMenuScreen extends StatefulWidget {
  const PosMenuScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<PosMenuScreen> createState() => _PosMenuScreenState();
}

class _PosMenuScreenState extends State<PosMenuScreen> {
  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;
  bool get _canEdit => widget.membership.isManager;
  PosMenu? _menu;
  List<RevenueLine> _sale = const [];
  Object? _err;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_menu == null && _err == null) _load();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait<dynamic>([
        _repo.posMenu(_store),
        _repo.revenueLines(_store).catchError((_) => RevenueLineSet.empty)
      ]);
      if (!mounted) return;
      setState(() {
        _menu = r[0] as PosMenu;
        _sale = [
          for (final l in (r[1] as RevenueLineSet).sale)
            if (l.active) l
        ];
        _err = null;
      });
    } catch (e) {
      if (mounted) setState(() => _err = e);
    }
  }

  Future<void> _run(Future<void> Function() f, String done) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    try {
      await f();
      markPosMenuChanged();
      if (mounted) showMessage(context, done, top: true);
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, _friendly(e), error: true);
    }
  }

  String _friendly(Object e) {
    final s = friendlyError(e);
    if (s.contains('pos_categories_store_id_name_key'))
      return '已經有同名的分類了，換一個名字';
    if (s.contains('pos_categories_name_check') ||
        s.contains('pos_items_name_check')) return '名字請填 1～30 個字';
    if (s.contains('pos_items_price_check')) return '價錢請填 0～99,999';
    return s;
  }

  @override
  Widget build(BuildContext context) {
    final menu = _menu;
    return Scaffold(
      appBar: AppBar(title: const Text('菜單')),
      body: menu == null
          ? (_err != null
              ? ErrorView(message: friendlyError(_err!), onRetry: _load)
              : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    Text(
                        _canEdit
                            ? '先建分類，再把餐點放進去；加蛋、冰塊這類選項建好後勾到餐點上。'
                            : '只有老闆、店長能改菜單；賣完可以在櫃檯長按餐點標。',
                        style: TextStyle(color: AppColors.muted)),
                    const SizedBox(height: 16),
                    _sectionTitle(
                        '分類',
                        _canEdit ? () => _editCategory(null) : null,
                        'pos-add-cat'),
                    if (menu.categories.isEmpty) _empty('還沒有分類，例如：蛋餅、漢堡吐司、飲料'),
                    for (final c in [
                      ...menu.categories
                    ]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)))
                      _categoryTile(c, menu),
                    if (_canEdit && menu.featuredItems.length >= 2) ...[
                      const SizedBox(height: 12),
                      ListTile(
                        key: const Key('pos-fav-order'),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.star_outline),
                        title: const Text('「常用」的順序'),
                        subtitle: Text(menu.featuredItems.map((i) => i.name).join('、'),
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _editFeaturedOrder(menu),
                      ),
                    ],
                    const SizedBox(height: 20),
                    _sectionTitle('餐點', _canEdit ? () => _editItem(null) : null,
                        'pos-add-item'),
                    if (menu.items.isEmpty) _empty('還沒有餐點'),
                    for (final c in [
                      ...menu.categories
                    ]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)))
                      ..._itemGroup(
                          c.name,
                          [
                            for (final i in menu.items)
                              if (i.categoryId == c.id) i
                          ],
                          menu),
                    ..._itemGroup(
                        '沒有分類',
                        [
                          for (final i in menu.items)
                            if (i.categoryId == null ||
                                !menu.categories
                                    .any((c) => c.id == i.categoryId))
                              i
                        ],
                        menu),
                    const SizedBox(height: 20),
                    _sectionTitle(
                        '選項（加料、冰塊、甜度…）',
                        _canEdit ? () => _editGroup(null) : null,
                        'pos-add-group'),
                    if (menu.groups.isEmpty)
                      _empty('還沒有選項；例如「加料」：加蛋 +10、加起司 +10'),
                    for (final g in menu.groups) _groupTile(g, menu),
                  ]),
            ),
    );
  }

  /// 拖曳排「常用」的順序：櫃檯第一頁照這個排（GPT 第二輪 P2-06）
  Future<void> _editFeaturedOrder(PosMenu menu) async {
    var list = [...menu.featuredItems];
    final start = [for (final i in list) i.id];
    bool changed() => !listEquals(start, [for (final i in list) i.id]);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => StatefulBuilder(
        // 排過了沒存就關掉：先問一句（GPT 第四輪 P2-15）
        builder: (c, set) => PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, result) async {
            if (didPop) return;
            if (!changed()) return Navigator.pop(c);
            final save = await showDialog<bool>(
                context: c,
                builder: (d) => AlertDialog(
                      title: const Text('剛剛排的順序要存嗎？'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('不要了')),
                        FilledButton(
                            key: const Key('pos-fav-close-save'),
                            onPressed: () => Navigator.pop(d, true),
                            child: const Text('存好')),
                      ],
                    ));
            if (save != null && c.mounted) Navigator.pop(c, save);
          },
          child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SheetTitle('「常用」的順序'),
            Text('按住右邊的把手上下拖，櫃檯第一頁就照這個順序排。', style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: 8),
            Flexible(
              child: ReorderableListView(
                shrinkWrap: true,
                buildDefaultDragHandles: false,
                onReorder: (from, to) => set(() {
                  if (to > from) to--;
                  list.insert(to, list.removeAt(from));
                }),
                children: [
                  for (final (i, it) in list.indexed)
                    ListTile(
                      key: Key('pos-fav-${it.id}'),
                      contentPadding: EdgeInsets.zero,
                      leading: Text('${i + 1}', style: TextStyle(color: AppColors.muted)),
                      title: Text(it.name),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        // 一下移到最上面（GPT 第三輪 P2：拖到第一位不好放準）
                        if (i > 0)
                          // 寫字：圖示沒出來也認得（GPT 第四輪 P1-6）
                          TextButton.icon(
                            key: Key('pos-fav-top-${it.id}'),
                            icon: const Icon(Icons.vertical_align_top, size: 18),
                            label: const Text('移到第一個'),
                            onPressed: () => set(() => list.insert(0, list.removeAt(i))),
                          ),
                        ReorderableDragStartListener(
                            index: i,
                            child: const Padding(
                                padding: EdgeInsets.all(12), child: Icon(Icons.drag_handle))),
                      ]),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            FilledButton(
                key: const Key('pos-fav-save'),
                onPressed: () => Navigator.pop(c, true),
                child: const Text('存好')),
          ]),
        ),
        ),
      ),
    );
    if (ok != true) return;
    await _run(() => _repo.savePosFeaturedOrder(_store, [for (final i in list) i.id]), '常用的順序存好了');
  }

  Widget _sectionTitle(String t, VoidCallback? onAdd, String key) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(children: [
          Expanded(
              child: Text(t,
                  style: const TextStyle(
                      fontSize: AppType.title, fontWeight: AppFont.heading))),
          if (onAdd != null)
            ReadOnlyGate(
              label: '新增',
              child: TextButton.icon(
                  key: Key(key),
                  onPressed: onAdd,
                  icon: const Icon(Icons.add),
                  label: const Text('新增')),
            ),
        ]),
      );

  Widget _empty(String t) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(t, style: TextStyle(color: AppColors.muted)));

  Widget _categoryTile(PosCategory c, PosMenu menu) {
    final n = menu.items.where((i) => i.categoryId == c.id).length;
    // 沒特別設：照點單寫營收時一樣的找法（同名、餐點類、第一個），寫實際會記到哪裡（GPT 第四輪 P2-2）
    final line = _sale.where((l) => l.id == c.revenueLineId).firstOrNull ??
        _sale.where((l) => l.name == c.name).firstOrNull ??
        _sale.where((l) => l.bucket == 'food').firstOrNull ??
        _sale.firstOrNull;
    return ListTile(
      key: Key('pos-cat-row-${c.id}'),
      contentPadding: EdgeInsets.zero,
      title: Text(c.active ? c.name : '${c.name}（停用）',
          style: TextStyle(color: c.active ? null : AppColors.muted)),
      subtitle:
          Text('$n 樣餐點${_sale.isEmpty ? '' : '・營收算進「${line?.name ?? '還沒設'}」'}'),
      trailing: _canEdit ? const Icon(Icons.chevron_right) : null,
      onTap: _canEdit ? () => _editCategory(c) : null,
    );
  }

  List<Widget> _itemGroup(String title, List<PosItem> items, PosMenu menu) {
    if (items.isEmpty) return const [];
    items.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return [
      Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 2),
          child: Text(title, style: TextStyle(color: AppColors.muted))),
      for (final i in items)
        ListTile(
          key: Key('pos-item-row-${i.id}'),
          contentPadding: EdgeInsets.zero,
          title: Text(i.active ? i.name : '${i.name}（停用）',
              style: TextStyle(color: i.active ? null : AppColors.muted)),
          subtitle: Text([
            ntd(i.price),
            if (i.featured) '常用',
            for (final g in menu.groupsOf(i)) g.name
          ].join('・')),
          // 停用的不顯示有貨開關（GPT 第四輪 P2-5）
          trailing: !i.active
              ? Text('停用中', style: TextStyle(color: AppColors.muted, fontSize: AppType.small))
              : Row(mainAxisSize: MainAxisSize.min, children: [
            Text(i.soldOut ? '賣完' : '有貨',
                style: TextStyle(
                    color: i.soldOut ? AppColors.bad : AppColors.muted,
                    fontSize: AppType.small)),
            Switch(
              key: Key('pos-soldout-${i.id}'),
              value: !i.soldOut,
              onChanged: (v) => _run(
                  () => _repo.setPosSoldOut('item', i.id, !v),
                  v ? '「${i.name}」有貨了' : '「${i.name}」標賣完了'),
            ),
          ]),
          onTap: _canEdit ? () => _editItem(i) : null,
        ),
    ];
  }

  Widget _groupTile(PosOptionGroup g, PosMenu menu) {
    final used = menu.items.where((i) => i.groupIds.contains(g.id)).length;
    return ListTile(
      key: Key('pos-group-row-${g.id}'),
      contentPadding: EdgeInsets.zero,
      title: Text(g.active ? g.name : '${g.name}（停用）'),
      subtitle: Text('${g.ruleText}・${[
        for (final o in g.options)
          '${o.name}${o.priceDelta > 0 ? ' +${o.priceDelta}' : ''}${o.soldOut ? '（沒了）' : ''}'
      ].join('、')}'
          '${used == 0 ? '・還沒勾到餐點上' : '・$used 樣餐點用'}'),
      trailing: _canEdit ? const Icon(Icons.chevron_right) : null,
      onTap: _canEdit ? () => _editGroup(g) : null,
    );
  }

  // ---------------- 分類 ----------------
  Future<void> _editCategory(PosCategory? c) async {
    final menu = _menu!;
    final name = TextEditingController(text: c?.name ?? '');
    var active = c?.active ?? true;
    String? line = c?.revenueLineId ??
        _sale.where((l) => l.name == c?.name).firstOrNull?.id;
    String? err;
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
          builder: (ctx, set) => Padding(
                padding: EdgeInsets.fromLTRB(
                    16, 0, 16, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SheetTitle(c == null ? '新增分類' : '修改分類'),
                      TextField(
                          key: const Key('pos-cat-name'),
                          controller: name,
                          maxLength: 20,
                          autofocus: c == null,
                          decoration: InputDecoration(
                              labelText: '名稱', hintText: '蛋餅', errorText: err)),
                      if (_sale.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          key: const Key('pos-cat-line'),
                          initialValue:
                              _sale.any((l) => l.id == line) ? line : null,
                          decoration:
                              const InputDecoration(labelText: '帶入每日營收時算進'),
                          items: [
                            for (final l in _sale)
                              DropdownMenuItem(value: l.id, child: Text(l.name))
                          ],
                          onChanged: (v) => set(() => line = v),
                        ),
                      ],
                      SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('使用中'),
                          subtitle: const Text('停用的分類，裡面的餐點櫃檯、客人都看不到'),
                          value: active,
                          onChanged: (v) => set(() => active = v)),
                      FilledButton(
                        key: const Key('pos-cat-save'),
                        onPressed: () {
                          if (name.text.trim().isEmpty)
                            return set(() => err = '請填名稱');
                          Navigator.pop(ctx, 'save');
                        },
                        child: const Text('儲存'),
                      ),
                      if (c != null)
                        TextButton(
                          key: const Key('pos-cat-delete'),
                          onPressed: () => Navigator.pop(ctx, 'delete'),
                          child: Text('刪掉這個分類',
                              style: TextStyle(color: AppColors.bad)),
                        ),
                    ]),
              )),
    );
    if (r == 'save') {
      await _run(
          () => _repo.savePosCategory(_store,
              id: c?.id,
              name: name.text,
              sortOrder: c?.sortOrder ?? menu.categories.length,
              active: active,
              revenueLineId: line),
          '分類存好了');
    } else if (r == 'delete' && c != null) {
      final n = menu.items.where((i) => i.categoryId == c.id).length;
      if (!mounted) return;
      final ok = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
                title: Text('刪掉「${c.name}」？'),
                content: Text(
                    n == 0 ? '這個分類沒有餐點。' : '裡面的 $n 樣餐點會變成沒有分類（還在，可以再放進別的分類）。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(d, false),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(d, true),
                      child: const Text('刪掉')),
                ],
              ));
      if (ok == true) await _run(() => _repo.deletePosCategory(c.id), '分類刪掉了');
    }
  }

  // ---------------- 餐點 ----------------
  Future<void> _editItem(PosItem? it) async {
    final menu = _menu!;
    final name = TextEditingController(text: it?.name ?? '');
    final price = TextEditingController(text: it == null ? '' : '${it.price}');
    // 新的餐點才先帶第一個分類；原本沒分類的照舊沒分類（Codex P2）
    String? cat = it != null
        ? it.categoryId
        : (menu.categories.isNotEmpty ? menu.liveCategories.firstOrNull?.id : null);
    final groups = <String>[...?it?.groupIds];
    var active = it?.active ?? true;
    var featured = it?.featured ?? false;
    var sameForCat = false;
    String? nameErr, priceErr;
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
          builder: (ctx, set) => Padding(
                padding: EdgeInsets.fromLTRB(
                    16, 0, 16, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
                child: SingleChildScrollView(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SheetTitle(it == null ? '新增餐點' : '修改餐點'),
                        TextField(
                            key: const Key('pos-item-name'),
                            controller: name,
                            maxLength: 30,
                            autofocus: it == null,
                            decoration: InputDecoration(
                                labelText: '名稱',
                                hintText: '火腿蛋餅',
                                errorText: nameErr)),
                        NumberField.money(
                            key: const Key('pos-item-price'),
                            controller: price,
                            grouping: false,
                            decoration: InputDecoration(
                                labelText: '價錢',
                                prefixText: '\$ ',
                                errorText: priceErr)),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String?>(
                          key: const Key('pos-item-cat'),
                          initialValue: menu.categories.any((c) => c.id == cat)
                              ? cat
                              : null,
                          decoration: const InputDecoration(labelText: '分類'),
                          items: [
                            const DropdownMenuItem<String?>(
                                value: null, child: Text('沒有分類')),
                            for (final c in menu.categories)
                              DropdownMenuItem<String?>(
                                  value: c.id, child: Text(c.name)),
                          ],
                          onChanged: (v) => set(() => cat = v),
                        ),
                        if (menu.groups.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          const Text('可以選的選項',
                              style: TextStyle(fontWeight: AppFont.heading)),
                          const SizedBox(height: 6),
                          Wrap(spacing: 8, runSpacing: 8, children: [
                            for (final g in menu.groups)
                              SelectChip(
                                key: Key('pos-item-group-${g.id}'),
                                label: Text(g.name),
                                selected: groups.contains(g.id),
                                onSelected: (_) => set(() =>
                                    groups.contains(g.id)
                                        ? groups.remove(g.id)
                                        : groups.add(g.id)),
                              ),
                          ]),
                          if (cat != null)
                            CheckboxListTile(
                              key: const Key('pos-item-same-cat'),
                              contentPadding: EdgeInsets.zero,
                              value: sameForCat,
                              onChanged: (v) => set(() => sameForCat = v ?? false),
                              title: Text('「${menu.categories.where((c) => c.id == cat).firstOrNull?.name ?? ''}」這一類都用一樣的選項'),
                            ),
                        ],
                        SwitchListTile(
                            key: const Key('pos-item-featured'),
                            contentPadding: EdgeInsets.zero,
                            title: const Text('常用'),
                            subtitle: const Text('放在櫃檯第一頁「常用」'),
                            value: featured,
                            onChanged: (v) => set(() => featured = v)),
                        SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('使用中'),
                            subtitle: const Text('不賣了就關掉；今天賣完用「賣完」，明天再打開'),
                            value: active,
                            onChanged: (v) => set(() => active = v)),
                        FilledButton(
                          key: const Key('pos-item-save'),
                          onPressed: () {
                            final p =
                                int.tryParse(price.text.replaceAll(',', ''));
                            set(() {
                              nameErr =
                                  name.text.trim().isEmpty ? '請填名稱' : null;
                              priceErr = p == null
                                  ? '請填價錢'
                                  : (p > 99999 ? '價錢太大了' : null);
                            });
                            if (nameErr != null || priceErr != null) return;
                            Navigator.pop(ctx, 'save');
                          },
                          child: const Text('儲存'),
                        ),
                        if (it != null)
                          TextButton(
                            key: const Key('pos-item-delete'),
                            onPressed: () => Navigator.pop(ctx, 'delete'),
                            child: Text('刪掉這樣餐點',
                                style: TextStyle(color: AppColors.bad)),
                          ),
                      ]),
                ),
              )),
    );
    if (r == 'save') {
      await _run(
          () => _repo.savePosItem(_store,
              id: it?.id,
              name: name.text,
              price: int.parse(price.text.replaceAll(',', '')),
              categoryId: cat,
              sortOrder: it?.sortOrder ?? menu.items.length,
              active: active,
              groupIds: groups,
              featured: featured),
          '餐點存好了');
      // 同一類都用一樣的選項（不用一樣一樣設）
      if (sameForCat && cat != null) {
        final others = [for (final x in menu.items) if (x.categoryId == cat && x.id != it?.id) x];
        await _run(() async {
          for (final x in others) {
            await _repo.savePosItem(_store,
                id: x.id, name: x.name, price: x.price, categoryId: x.categoryId, sortOrder: x.sortOrder,
                active: x.active, groupIds: groups, featured: x.featured);
          }
        }, '這一類 ${others.length + 1} 樣都用一樣的選項了');
      }
    } else if (r == 'delete' && it != null) {
      if (!mounted) return;
      final ok = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
                title: Text('刪掉「${it.name}」？'),
                content: const Text('以前的單照樣看得到這樣餐點；之後櫃檯、客人點不到。只是暫時不賣請改成「停用」。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(d, false),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(d, true),
                      child: const Text('刪掉')),
                ],
              ));
      if (ok == true) await _run(() => _repo.deletePosItem(it.id), '餐點刪掉了');
    }
  }

  // ---------------- 選項群組 ----------------
  Future<void> _editGroup(PosOptionGroup? g) async {
    final name = TextEditingController(text: g?.name ?? '');
    var min = g?.min ?? 0;
    var max = g?.max ?? 1;
    // 一般店只要分兩種：可以加好幾個（加料、要求）、一定選一個（冰量、份量）；其他的放「進階」
    // 可以不選、但最多選幾個是自己設的（例如 3 個選項最多 1 個）也算進階：
    // 不然改個名字存檔，最多幾個會被改成選項數（Codex P2）
    final optCount = g?.options.length ?? 0;
    var advanced = g != null &&
        !(min == 1 && max == 1) &&
        (min != 0 || max != optCount.clamp(1, 10));
    var one = g != null && min == 1 && max == 1;
    var seq = 0;
    final rows = [
      for (final o in g?.options ?? const <PosOption>[])
        (
          o,
          TextEditingController(text: o.name),
          TextEditingController(
              text: o.priceDelta == 0 ? '' : '${o.priceDelta}')
        )
    ];
    if (rows.isEmpty)
      rows.add((
        PosOption(id: 'new-${seq++}', groupId: '', name: ''),
        TextEditingController(),
        TextEditingController()
      ));
    String? err;
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
          builder: (ctx, set) => Padding(
                padding: EdgeInsets.fromLTRB(
                    16, 0, 16, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
                child: SingleChildScrollView(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SheetTitle(g == null ? '新增選項' : '修改選項'),
                        TextField(
                            key: const Key('pos-group-name'),
                            controller: name,
                            maxLength: 20,
                            decoration: const InputDecoration(
                                labelText: '名稱', hintText: '加料、冰塊、甜度')),
                        if (!advanced) ...[
                          const SizedBox(height: 4),
                          SegmentedButton<bool>(
                            key: const Key('pos-group-kind'),
                            segments: const [
                              ButtonSegment(value: false, label: Text('可以加好幾個')),
                              ButtonSegment(value: true, label: Text('一定選一個')),
                            ],
                            selected: {one},
                            showSelectedIcon: false,
                            onSelectionChanged: (v) => set(() => one = v.first),
                          ),
                          const SizedBox(height: 4),
                          Text(one ? '例如冰量、份量：點的時候先幫你選第一個' : '例如加料、要求（不要醬、切開）：可以不選、也可以選好幾個',
                              style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              key: const Key('pos-group-advanced'),
                              onPressed: () => set(() {
                                advanced = true;
                                min = one ? 1 : 0;
                                max = one ? 1 : rows.length.clamp(1, 10);
                              }),
                              child: const Text('進階：自己設最少、最多選幾個'),
                            ),
                          ),
                        ] else ...[
                        Row(children: [
                          const Expanded(child: Text('至少選幾個')),
                          IconButton(
                              onPressed:
                                  min <= 0 ? null : () => set(() => min--),
                              icon: const Icon(Icons.remove)),
                          Text('$min', key: const Key('pos-group-min')),
                          IconButton(
                              key: const Key('pos-group-min-plus'),
                              onPressed:
                                  min >= max ? null : () => set(() => min++),
                              icon: const Icon(Icons.add)),
                        ]),
                        Row(children: [
                          const Expanded(child: Text('最多選幾個')),
                          IconButton(
                              onPressed: max <= 1 || max <= min
                                  ? null
                                  : () => set(() => max--),
                              icon: const Icon(Icons.remove)),
                          Text('$max', key: const Key('pos-group-max')),
                          IconButton(
                              key: const Key('pos-group-max-plus'),
                              onPressed:
                                  max >= 10 ? null : () => set(() => max++),
                              icon: const Icon(Icons.add)),
                        ]),
                        Text(
                            min == 1 && max == 1
                                ? '例如冰塊：一定要選一個'
                                : (min == 0 ? '例如加料：可以不選' : ''),
                            style: TextStyle(
                                color: AppColors.muted,
                                fontSize: AppType.small)),
                        // 切回簡單的兩種（GPT 第四輪 P2-14）
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            key: const Key('pos-group-simple'),
                            onPressed: () => set(() {
                              advanced = false;
                              one = min >= 1 && max == 1;
                            }),
                            child: const Text('回到簡單設定（可以加好幾個／一定選一個）'),
                          ),
                        ),
                        ],
                        const SizedBox(height: 8),
                        for (final (i, row) in rows.indexed)
                          Row(children: [
                            Expanded(
                                flex: 3,
                                child: TextField(
                                    key: Key('pos-opt-name-$i'),
                                    controller: row.$2,
                                    maxLength: 20,
                                    decoration: const InputDecoration(
                                        labelText: '選項', counterText: ''))),
                            const SizedBox(width: 8),
                            Expanded(
                                flex: 2,
                                child: NumberField.money(
                                    key: Key('pos-opt-price-$i'),
                                    controller: row.$3,
                                    grouping: false,
                                    decoration: const InputDecoration(
                                        labelText: '加價', hintText: '0'))),
                            IconButton(
                                tooltip: '拿掉這個選項',
                                onPressed: rows.length <= 1
                                    ? null
                                    : () => set(() => rows.removeAt(i)),
                                icon: const Icon(Icons.delete_outline)),
                          ]),
                        TextButton.icon(
                          key: const Key('pos-opt-add-row'),
                          onPressed: () => set(() => rows.add((
                                PosOption(id: 'new-${seq++}', groupId: '', name: ''),
                                TextEditingController(),
                                TextEditingController()
                              ))),
                          icon: const Icon(Icons.add),
                          label: const Text('再加一個選項'),
                        ),
                        if (err != null) FieldNote(err!),
                        FilledButton(
                          key: const Key('pos-group-save'),
                          onPressed: () {
                            if (name.text.trim().isEmpty)
                              return set(() => err = '請填名稱');
                            if (rows.any((r) => r.$2.text.trim().isEmpty))
                              return set(() => err = '每個選項都要有名字（不要的按垃圾桶拿掉）');
                            if (advanced && min > rows.length)
                              return set(() =>
                                  err = '至少選 $min 個，但只有 ${rows.length} 個選項');
                            Navigator.pop(ctx, 'save');
                          },
                          child: const Text('儲存'),
                        ),
                        if (g != null)
                          TextButton(
                            key: const Key('pos-group-delete'),
                            onPressed: () => Navigator.pop(ctx, 'delete'),
                            child: Text('刪掉這組選項',
                                style: TextStyle(color: AppColors.bad)),
                          ),
                      ]),
                ),
              )),
    );
    if (r == 'save') {
      if (!advanced) {
        min = one ? 1 : 0;
        max = one ? 1 : rows.length.clamp(1, 10);
      }
      await _run(
          () => _repo.savePosGroup(_store,
                  id: g?.id,
                  name: name.text,
                  min: min,
                  max: max,
                  options: [
                    for (final (o, n, p) in rows)
                      PosOption(
                          id: o.id,
                          groupId: g?.id ?? '',
                          name: n.text.trim(),
                          priceDelta:
                              int.tryParse(p.text.replaceAll(',', '')) ?? 0,
                          soldOut: o.soldOut)
                  ]),
          '選項存好了');
    } else if (r == 'delete' && g != null) {
      await _run(() => _repo.deletePosGroup(g.id), '選項刪掉了');
    }
  }
}
