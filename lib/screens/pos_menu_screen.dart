// 點單的菜單（ops 0274；老闆、店長）：分類、餐點、加料這類選項。賣完在這裡、櫃檯長按都能標。
// 分類可以選「算進哪個營收分類」，帶入每日營收時照這個放（老闆 2026-12-16）。
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../data/repository.dart';
import '../data/store_features.dart';
import '../theme.dart';
import '../services/brand_image.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import '../widgets/pos_menu_copy.dart';
import '../widgets/read_only.dart';
import '../widgets/unsaved_guard.dart';
import 'pos_menu_photo_screen.dart';
import 'pos_setup_screen.dart';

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
  String _sec = 'items'; // 現在看哪一塊：餐點、分類、選項

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_asked) {
      _asked = true;
      askPosMenuCopySources(context, widget.membership);
    }
    if (_menu == null && _err == null) _load();
  }

  bool _asked = false;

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
      if (mounted && (e is StaleWrite || staleWriteOf(e) != null)) await _load();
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
      appBar: AppBar(title: const Text('菜單'), actions: [
        // 漲價：一頁改完全部（測試報告 E-17）
        if (_canEdit && (menu?.items.any((i) => i.active) ?? false))
          ReadOnlyGate(
            label: '一次改價錢',
            child: TextButton.icon(
                key: const Key('pos-prices-all'),
                onPressed: _openPrices,
                icon: const Icon(Icons.price_change_outlined, size: 20),
                label: const Text('一次改價錢')),
          ),
      ]),
      body: menu == null
          ? (_err != null
              ? ErrorView(message: friendlyError(_err!), onRetry: _load)
              : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    if (!_canEdit) ...[
                      Text('僅老闆、店長可改菜單。在點單長按餐點可標記賣完。', style: TextStyle(color: AppColors.muted)),
                      const SizedBox(height: 16),
                    ],
                    // 餐點、分類、選項各一頁：飲料店二、三十樣，選項原本排在最下面要捲很久（老闆 2026-12-22）
                    SegmentedButton<String>(
                      key: const Key('pos-menu-sec'),
                      segments: [
                        ButtonSegment(value: 'items', label: Text('餐點 ${menu.items.length}')),
                        ButtonSegment(value: 'cats', label: Text('分類 ${menu.categories.length}')),
                        ButtonSegment(value: 'groups', label: Text('選項 ${menu.plainGroups.length}')),
                      ],
                      selected: {_sec},
                      showSelectedIcon: false,
                      onSelectionChanged: (v) => setState(() => _sec = v.first),
                    ),
                    const SizedBox(height: 8),
                    ...switch (_sec) {
                      'cats' => _catSection(menu),
                      'groups' => _groupSection(menu),
                      _ => _itemSection(menu),
                    },
                  ]),
            ),
    );
  }

  Future<void> _openPrices() async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => PosSetupScreen(membership: widget.membership, pricesOnly: true)));
    if (mounted) await _load();
  }

  static List<PosCategory> _sorted(PosMenu menu) =>
      [...menu.categories]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

  List<Widget> _catSection(PosMenu menu) => [
        _sectionTitle('點單最上面那一排就是分類', _canEdit ? () => _editCategory(null) : null, 'pos-add-cat'),
        if (menu.categories.isEmpty) _empty('還沒有分類，例如：蛋餅、漢堡吐司、飲料'),
        if (_canEdit && menu.categories.length >= 2)
          ListTile(
            key: const Key('pos-cat-order'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.swap_vert),
            title: const Text('排分類的順序'),
            subtitle: const Text('櫃檯和客人點餐頁都照這個排'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final cats = _sorted(menu);
              final ids = await _editOrder('分類的順序', '拖曳調整。櫃檯、客人點餐頁都照這個排。',
                  [for (final c in cats) (c.id, c.active ? c.name : '${c.name}（停用）')]);
              if (ids != null) await _run(() => _repo.sortPosMenu(_store, 'category', ids, seen: [for (final c in cats) c.id]), '分類的順序存好了');
            },
          ),
        for (final c in _sorted(menu)) _categoryTile(c, menu),
      ];

  List<Widget> _groupSection(PosMenu menu) => [
        _sectionTitle('甜度、冰塊、加料這類，一組可以給很多樣餐點用', _canEdit ? () => _editGroup(null) : null, 'pos-add-group'),
        if (menu.plainGroups.isEmpty) _empty('還沒有選項；例如「加料」：加蛋 +10、加起司 +10'),
        // 大小杯跟著餐點自己的價錢，在「修改餐點」裡改
        for (final g in menu.plainGroups) _groupTile(g, menu),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('中杯、大杯不在這裡：點那樣餐點，在價錢下面分大小。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ),
      ];

  List<Widget> _itemSection(PosMenu menu) {
    final drink = StoreFeatures.ofStore(_store).storeKind == 'drink';
    // 做成套餐（ops 0285）：主餐＋客人選一杯飲料，一頁設好。飲料店很少用到，放在最下面
    final combo = [
      if (_canEdit && menu.items.where((i) => i.active).length >= 2)
        ReadOnlyGate(
          label: '做成套餐',
          child: ListTile(
            key: const Key('pos-combo-new'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.lunch_dining_outlined),
            title: const Text('做成套餐'),
            subtitle: const Text('例如漢堡＋一杯飲料特價；飲料賣完，套餐裡也會跟著選不到'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _editCombo(menu),
          ),
        ),
      // 好幾家店：照另一家的菜單（ops 0368，測試報告 E-03）
      if (_canEdit && menu.settings.hasMoneyTools && posMenuCopySources(context, widget.membership).isNotEmpty)
        ReadOnlyGate(
          label: '照另一家店的菜單',
          child: ListTile(
            key: const Key('pos-menu-copy'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.copy_all_outlined),
            title: const Text('照另一家店的菜單'),
            subtitle: const Text('餐點、價錢、大小、選項一次改成一樣；先看會改什麼再決定'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              if (await copyPosMenu(context, widget.membership) && mounted) await _load();
            },
          ),
        ),
    ];
    return [
      _sectionTitle(_canEdit ? '點一下可以改；右邊關掉＝今天賣完' : '右邊關掉＝今天賣完', _canEdit ? () => _editItem(null) : null,
          'pos-add-item'),
      if (menu.items.isEmpty) _empty('還沒有餐點'),
      // 拍菜單：讀出品名、價錢，對過才加（ops 0376）
      if (_canEdit)
        ReadOnlyGate(
          label: '拍菜單',
          child: ListTile(
            key: const Key('pos-menu-photo'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('拍菜單'),
            subtitle: const Text('品名、價錢、大小杯自己讀出來，對過再加；原本的不會動'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final ok = await Navigator.of(context)
                  .push<bool>(MaterialPageRoute(builder: (_) => PosMenuPhotoScreen(membership: widget.membership)));
              if (ok == true && mounted) await _load();
            },
          ),
        ),
      if (!drink) ...combo,
      if (_canEdit && menu.featuredItems.length >= 2)
        ListTile(
          key: const Key('pos-fav-order'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.star_outline),
          title: const Text('「常用」的順序'),
          subtitle: Text(menu.featuredItems.map((i) => i.name).join('、'), maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _editFeaturedOrder(menu),
        ),
      for (final c in _sorted(menu))
        ..._itemGroup(c.name, [for (final i in menu.items) if (i.categoryId == c.id) i], menu),
      ..._itemGroup(
          '沒有分類',
          [
            for (final i in menu.items)
              if (i.categoryId == null || !menu.categories.any((c) => c.id == i.categoryId)) i
          ],
          menu),
      if (drink) ...combo,
    ];
  }

  /// 拖曳排「常用」的順序：櫃檯第一頁照這個排（GPT 第二輪 P2-06）
  Future<void> _editFeaturedOrder(PosMenu menu) async {
    final ids = await _editOrder(
        '「常用」的順序', '拖曳調整點單第一頁的順序。', [for (final i in menu.featuredItems) (i.id, i.name)]);
    if (ids != null) await _run(() => _repo.savePosFeaturedOrder(_store, ids), '常用的順序存好了');
  }

  /// 拖曳排順序的視窗：常用、分類、一個分類裡的餐點共用。回新的順序；沒改、不要存回 null
  Future<List<String>?> _editOrder(String title, String hint, List<(String, String)> entries) async {
    final list = [...entries];
    final start = [for (final (id, _) in list) id];
    bool changed() => !listEquals(start, [for (final (id, _) in list) id]);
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
            SheetTitle(title),
            Text(hint, style: TextStyle(color: AppColors.muted)),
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
                  for (final (i, (id, name)) in list.indexed)
                    ListTile(
                      key: Key('pos-fav-$id'),
                      contentPadding: EdgeInsets.zero,
                      leading: Text('${i + 1}', style: TextStyle(color: AppColors.muted)),
                      title: Text(name),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        // 一下移到最上面（GPT 第三輪 P2：拖到第一位不好放準）
                        if (i > 0)
                          // 寫字：圖示沒出來也認得（GPT 第四輪 P1-6）
                          TextButton.icon(
                            key: Key('pos-fav-top-$id'),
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
    return ok == true && changed() ? [for (final (id, _) in list) id] : null;
  }

  Widget _sectionTitle(String t, VoidCallback? onAdd, String key) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(children: [
          Expanded(
              child: Text(t,
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small))),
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
          child: Row(children: [
            Expanded(child: Text(title, style: TextStyle(color: AppColors.muted))),
            if (_canEdit && items.length >= 2)
              TextButton.icon(
                key: Key('pos-sort-$title'),
                onPressed: () async {
                  final ids = await _editOrder('「$title」的順序', '拖曳調整。櫃檯、客人點餐頁都照這個排。',
                      [for (final i in items) (i.id, i.active ? i.name : '${i.name}（停用）')]);
                  if (ids != null) await _run(() => _repo.sortPosMenu(_store, 'item', ids, seen: [for (final i in items) i.id]), '「$title」的順序存好了');
                },
                icon: const Icon(Icons.swap_vert, size: 18),
                label: const Text('排順序'),
              ),
          ])),
      for (final i in items)
        ListTile(
          key: Key('pos-item-row-${i.id}'),
          contentPadding: EdgeInsets.zero,
          title: Text(i.active ? i.name : '${i.name}（停用）',
              style: TextStyle(color: i.active ? null : AppColors.muted)),
          subtitle: Text([
            if (menu.sizesOf(i) case final z when z.isNotEmpty)
              z.map((x) => noBreak('${x.option.name} ${ntd(x.price)}')).join('、')
            else
              ntd(i.price),
            if (i.featured) '常用',
            if (i.imagePath != null) '有照片',
            for (final g in menu.groupsOf(i)) if (!g.isSize) noBreak(g.name)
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
                  v ? '「${i.name}」有貨了' : '「${i.name}」今天賣完，明天自動恢復'),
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
      subtitle: Text('${g.ruleText}${g.mustAsk ? '、每次都要問' : ''}・${[
        for (final o in g.options)
          noBreak('${o.name}${optionPriceText(o.priceDelta)}${o.soldOut ? '（今天賣完）' : ''}')
      ].join('、')}'
          '${used == 0 ? '・還沒勾到餐點上' : '・$used 樣餐點用'}'),
      trailing: _canEdit ? const Icon(Icons.chevron_right) : null,
      onTap: _canEdit ? () => _editGroup(g) : null,
    );
  }

  /// 新增、修改的那幾個面板：打了字又手滑碰到外面、按 ✕，先問要不要丟掉（測試報告 E-28）。
  /// [now]＝現在每一格的內容，跟打開時不一樣就是改過。往下拖不經過這個問法，所以關掉拖曳
  Future<T?> _sheet<T>(String Function() now, Widget Function(BuildContext ctx, StateSetter set) body) {
    final was = now();
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      builder: (ctx) => UnsavedGuard(dirty: () => now() != was, child: StatefulBuilder(builder: body)),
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
    String now() => [name.text.trim(), active, line].join('|');
    final r = await _sheet<String>(
      now,
      (ctx, set) => Padding(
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
              ),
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
  Widget _photoRow(BuildContext ctx, StateSetter set, PosItem? it, _PhotoEdit ph) {
    if (it == null) {
      return Text('存好之後可以加照片（客人掃碼點餐時看得到）',
          style: TextStyle(color: AppColors.muted, fontSize: AppType.small));
    }
    final url = posImageUrl(ph.path);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('照片', style: TextStyle(fontWeight: AppFont.heading)),
      Text('照片僅顯示於掃碼點餐頁。',
          style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      const SizedBox(height: 8),
      Row(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: SizedBox(
            width: 72,
            height: 72,
            child: url == null
                ? ColoredBox(color: AppColors.cardHigh, child: Icon(Icons.image_outlined, color: AppColors.muted))
                : Image.network(url,
                    key: const Key('pos-item-photo-img'),
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) =>
                        ColoredBox(color: AppColors.cardHigh, child: Icon(Icons.broken_image_outlined, color: AppColors.muted))),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            OutlinedButton.icon(
              key: const Key('pos-item-photo'),
              onPressed: ph.busy ? null : () => _pickPhoto(ctx, set, it, ph),
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: Text(url == null ? '選照片' : '換照片'),
            ),
            if (url != null)
              TextButton(
                key: const Key('pos-item-photo-remove'),
                onPressed: ph.busy ? null : () => _setPhoto(ctx, set, it, ph, null),
                child: const Text('拿掉照片'),
              ),
          ]),
        ),
      ]),
      if (ph.busy) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
      const SizedBox(height: 4),
    ]);
  }

  Future<void> _pickPhoto(BuildContext ctx, StateSetter set, PosItem it, _PhotoEdit ph) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    PickedImage? img;
    try {
      img = await pickBrandImage('item');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      return;
    }
    if (img == null || !ctx.mounted) return;
    await _setPhoto(ctx, set, it, ph, img);
  }

  /// 每次打開修改餐點各自一份（Codex P2：前一樣餐點的照片晚傳完，不會蓋到下一樣、也不會被當成舊照片刪掉）
  Future<void> _setPhoto(BuildContext ctx, StateSetter set, PosItem it, _PhotoEdit ph, PickedImage? img) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    void upd(VoidCallback f) => ctx.mounted ? set(f) : f();
    upd(() => ph.busy = true);
    try {
      final p = await _repo.setPosItemImage(_store, it.id,
          bytes: img?.bytes, contentType: img?.contentType, oldPath: ph.path);
      upd(() => ph.path = p);
      ph.changed = true;
      markPosMenuChanged();
      if (mounted) showMessage(context, img == null ? '照片拿掉了' : '照片換好了', top: true);
      // 面板已經關了才傳完：菜單重讀一次
      if (!ctx.mounted && mounted) await _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      upd(() => ph.busy = false);
    }
  }

  Future<void> _editItem(PosItem? it) async {
    final menu = _menu!;
    final ph = _PhotoEdit(it?.imagePath);
    final name = TextEditingController(text: it?.name ?? '');
    final price = TextEditingController(text: it == null ? '' : '${it.price}');
    // 新的餐點才先帶第一個分類；原本沒分類的照舊沒分類（Codex P2）
    String? cat = it != null
        ? it.categoryId
        : (menu.categories.isNotEmpty ? menu.liveCategories.firstOrNull?.id : null);
    // 大小杯在「價錢」那裡一起設，不列在可以選的選項裡（ops 0343）
    final groups = <String>[for (final g in it?.groupIds ?? const <String>[]) if (!(menu.group(g)?.isSize ?? false)) g];
    final sizes = <(TextEditingController, TextEditingController)>[
      if (it != null)
        for (final z in menu.sizesOf(it)) (TextEditingController(text: z.option.name), TextEditingController(text: '${z.price}'))
    ];
    final desc = TextEditingController(text: it?.description ?? '');
    final drink = StoreFeatures.ofStore(_store).storeKind == 'drink';
    var active = it?.active ?? true;
    var featured = it?.featured ?? false;
    var sameForCat = false;
    String? nameErr, priceErr;
    String now() => [
          name.text.trim(), price.text, cat, ([...groups]..sort()).join(','), [for (final z in sizes) '${z.$1.text}:${z.$2.text}'].join(','), //
          desc.text.trim(), active, featured, sameForCat,
        ].join('|');
    final r = await _sheet<String>(
      now,
      (ctx, set) => Padding(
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
                        if (sizes.isEmpty) ...[
                          NumberField.money(
                              key: const Key('pos-item-price'),
                              controller: price,
                              grouping: false,
                              decoration: InputDecoration(
                                  labelText: '價錢',
                                  prefixText: '\$ ',
                                  errorText: priceErr)),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              key: const Key('pos-item-sizes'),
                              onPressed: () => set(() {
                                priceErr = null;
                                sizes.addAll([
                                  (TextEditingController(text: '中杯'), TextEditingController(text: price.text)),
                                  (TextEditingController(text: '大杯'), TextEditingController()),
                                ]);
                              }),
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('分大小（中杯、大杯各自的價錢）'),
                            ),
                          ),
                        ] else ...[
                          for (final (i, z) in sizes.indexed) ...[
                            if (i > 0) const SizedBox(height: 6),
                            Row(children: [
                              Expanded(
                                  flex: 3,
                                  child: TextField(
                                      key: Key('pos-size-name-$i'),
                                      controller: z.$1,
                                      maxLength: 10,
                                      decoration: const InputDecoration(labelText: '大小', counterText: ''))),
                              const SizedBox(width: 8),
                              Expanded(
                                  flex: 2,
                                  child: NumberField.money(
                                      key: Key('pos-size-price-$i'),
                                      controller: z.$2,
                                      grouping: false,
                                      decoration: const InputDecoration(labelText: '價錢', prefixText: '\$ '))),
                              IconButton(
                                  key: Key('pos-size-remove-$i'),
                                  tooltip: '拿掉這種大小',
                                  onPressed: () => set(() {
                                        sizes.removeAt(i);
                                        // 只剩一種＝不分大小，價錢照剩下的那一種
                                        if (sizes.length == 1) {
                                          price.text = sizes.first.$2.text;
                                          sizes.clear();
                                        }
                                        priceErr = null;
                                      }),
                                  icon: const Icon(Icons.delete_outline)),
                            ]),
                          ],
                          if (priceErr != null) FieldNote(priceErr!),
                          if (sizes.length < 4)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                  key: const Key('pos-size-add'),
                                  onPressed: () => set(() => sizes.add((TextEditingController(), TextEditingController()))),
                                  icon: const Icon(Icons.add, size: 18),
                                  label: const Text('再加一種大小')),
                            ),
                        ],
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
                        if (menu.plainGroups.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          const Text('可以選的選項',
                              style: TextStyle(fontWeight: AppFont.heading)),
                          const SizedBox(height: 6),
                          Wrap(spacing: 8, runSpacing: 8, children: [
                            for (final g in menu.plainGroups)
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
                        const SizedBox(height: 12),
                        TextField(
                            key: const Key('pos-item-desc'),
                            controller: desc,
                            maxLength: 100,
                            decoration: InputDecoration(
                                labelText: '說明（客人點餐頁看得到，可不填）',
                                hintText: drink ? '例如 含咖啡因、大杯全糖含糖幾公克' : '例如 含花生、牛奶')),
                        const SizedBox(height: 4),
                        _photoRow(ctx, set, it, ph),
                        SwitchListTile(
                            key: const Key('pos-item-featured'),
                            contentPadding: EdgeInsets.zero,
                            title: const Text('常用'),
                            subtitle: const Text('放在點單第一頁「常用」'),
                            value: featured,
                            onChanged: (v) => set(() => featured = v)),
                        SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('使用中'),
                            subtitle: const Text('今天賣完的標「賣完」就好，明天自動恢復；不賣了才關掉。'),
                            value: active,
                            onChanged: (v) => set(() => active = v)),
                        FilledButton(
                          key: const Key('pos-item-save'),
                          onPressed: () {
                            final p =
                                int.tryParse(price.text.replaceAll(',', ''));
                            final names = [for (final z in sizes) z.$1.text.trim()];
                            final amounts = [for (final z in sizes) int.tryParse(z.$2.text.replaceAll(',', ''))];
                            set(() {
                              nameErr =
                                  name.text.trim().isEmpty ? '請填名稱' : null;
                              priceErr = sizes.isNotEmpty
                                  ? (names.any((n) => n.isEmpty) || amounts.contains(null)
                                      ? '每種大小都要有名稱和價錢（不要的按垃圾桶拿掉）'
                                      : names.toSet().length != names.length
                                          ? '大小的名稱不能一樣'
                                          : amounts.any((a) => a! > 9999)
                                              ? '價錢太大了'
                                              : null)
                                  : p == null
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
              ),
    );
    if (r != 'save' && ph.changed) await _load(); // 只換了照片就關掉：菜單照樣更新
    if (r == 'save') {
      await _run(
          () => _repo.savePosItem(_store,
              id: it?.id,
              name: name.text,
              price: int.parse((sizes.isEmpty ? price : sizes.first.$2).text.replaceAll(',', '')),
              sizes: [for (final z in sizes) (z.$1.text.trim(), int.parse(z.$2.text.replaceAll(',', '')))],
              description: desc.text,
              categoryId: cat,
              sortOrder: it?.sortOrder ?? menu.items.length,
              active: active,
              groupIds: groups,
              featured: featured),
          '餐點存好了');
      // 同一類都用一樣的選項（不用一樣一樣設）
      if (sameForCat && cat != null) {
        final others = [for (final x in menu.items) if (x.categoryId == cat && x.id != it?.id) x];
        // 只換選項連結：別台剛改的名字、價格不會被打開時的舊值蓋回去（GPT CR-POS-11）
        await _run(() => _repo.setPosItemsGroups(_store, [for (final x in others) x.id], groups),
            '這一類 ${others.length + 1} 樣都用一樣的選項了');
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

  // ---------------- 套餐（ops 0285） ----------------
  /// 主餐＋客人選一杯飲料、一個套餐價。飲料是連到菜單上的餐點：那杯賣完，套餐裡也選不到；銷售分析把套餐裡的份數算給那杯。
  /// 每次都要問是哪一杯，不先幫忙選（測試報告 E-18：原本直接帶第一種，忘了問就做錯）；可以再送一樣小點（A 餐、B 餐）
  Future<void> _editCombo(PosMenu menu) async {
    final catOrder = {for (final (i, c) in menu.liveCategories.indexed) c.id: i};
    final live = [for (final i in menu.items) if (i.active) i]..sort((a, b) {
        final ca = catOrder[a.categoryId] ?? 999, cb = catOrder[b.categoryId] ?? 999;
        return ca != cb ? ca.compareTo(cb) : a.sortOrder.compareTo(b.sortOrder);
      });
    String catName(PosItem i) => menu.categories.where((c) => c.id == i.categoryId).firstOrNull?.name ?? '';
    bool isDrink(PosItem i) => RegExp(r'飲|茶|咖啡|豆漿|奶|果汁|可樂|拿鐵').hasMatch('${catName(i)}${i.name}');
    String? mainId;
    final name = TextEditingController(), price = TextEditingController();
    var nameTouched = false;
    final drinksDefault = [for (final i in live) if (isDrink(i)) i.id];
    final picked = <String>{if (drinksDefault.length <= 12) ...drinksDefault};
    var side = false; // 再送一樣小點
    final sides = <String>{};
    String? err;
    PosItem? byId(String? id) => live.where((i) => i.id == id).firstOrNull;
    List<PosItem> drinksOf() => [for (final i in live) if (picked.contains(i.id) && i.id != mainId) i];
    List<PosItem> sidesOf() => [for (final i in live) if (side && sides.contains(i.id) && i.id != mainId && !picked.contains(i.id)) i];
    int lowOf(List<PosItem> l) => l.isEmpty ? 0 : l.map((d) => d.price).reduce((a, b) => a < b ? a : b);
    String deltaText(List<PosItem> l) => '加價：${[for (final d in l) '${d.name} +${posComboDeltas(l)[d.id]}'].join('、')}';
    final r = await _sheet<String>(
      () => [mainId, name.text, price.text, ([...picked]..sort()).join(','), side, ([...sides]..sort()).join(',')].join('|'),
      (ctx, set) {
        final main = byId(mainId);
        final drinks = drinksOf(), more = sidesOf();
        return Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              const SheetTitle('做成套餐'),
              Text('套餐含主餐和一杯飲料，點的時候會問要哪一杯。加價按單點價差計算，可在「選項」調整。',
                  style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                key: const Key('pos-combo-main'),
                initialValue: mainId,
                decoration: const InputDecoration(labelText: '主餐'),
                items: [
                  for (final i in live)
                    if (!isDrink(i)) DropdownMenuItem(value: i.id, child: Text('${i.name}　${ntd(i.price)}')),
                  for (final i in live)
                    if (isDrink(i)) DropdownMenuItem(value: i.id, child: Text('${i.name}　${ntd(i.price)}')),
                ],
                onChanged: (v) => set(() {
                  mainId = v;
                  picked.remove(v);
                  sides.remove(v);
                  if (!nameTouched) name.text = '${byId(v)?.name ?? ''}套餐';
                }),
              ),
              TextField(
                key: const Key('pos-combo-name'),
                controller: name,
                maxLength: 30,
                onChanged: (_) => nameTouched = true,
                decoration: const InputDecoration(labelText: '套餐名稱', hintText: '豬肉堡套餐'),
              ),
              NumberField.money(
                key: const Key('pos-combo-price'),
                controller: price,
                grouping: false,
                decoration: InputDecoration(
                  labelText: '套餐價',
                  prefixText: '\$ ',
                  helperText: main != null && drinks.isNotEmpty
                      ? '單點加起來 ${ntd(main.price + lowOf(drinks) + lowOf(more))}（配最便宜的）'
                      : null,
                ),
              ),
              const SizedBox(height: 12),
              const Text('客人選哪一杯（選一杯）', style: TextStyle(fontWeight: AppFont.heading)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final i in live)
                  if (i.id != mainId)
                    SelectChip(
                      key: Key('pos-combo-drink-${i.id}'),
                      label: Text('${i.name} ${ntd(i.price)}'),
                      selected: picked.contains(i.id),
                      onSelected: (_) => set(() {
                        picked.contains(i.id) ? picked.remove(i.id) : picked.add(i.id);
                        sides.remove(i.id);
                      }),
                    ),
              ]),
              if (drinks.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(deltaText(drinks),
                    key: const Key('pos-combo-deltas'),
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ],
              // A 餐、B 餐：主餐＋飲料＋一樣小點
              SwitchListTile(
                  key: const Key('pos-combo-side'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('再送一樣小點'),
                  subtitle: const Text('例如 薯餅、雞塊選一樣'),
                  value: side,
                  onChanged: (v) => set(() => side = v)),
              if (side) ...[
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final i in live)
                    if (i.id != mainId && !picked.contains(i.id))
                      SelectChip(
                        key: Key('pos-combo-side-${i.id}'),
                        label: Text('${i.name} ${ntd(i.price)}'),
                        selected: sides.contains(i.id),
                        onSelected: (_) => set(() => sides.contains(i.id) ? sides.remove(i.id) : sides.add(i.id)),
                      ),
                ]),
                if (more.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(deltaText(more),
                      key: const Key('pos-combo-side-deltas'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                ],
              ],
              if (err != null) FieldNote(err!),
              const SizedBox(height: 8),
              FilledButton(
                key: const Key('pos-combo-save'),
                onPressed: () {
                  final p = int.tryParse(price.text.replaceAll(',', ''));
                  final e = main == null
                      ? '請選主餐'
                      : name.text.trim().isEmpty
                          ? '請填套餐名稱'
                          : p == null
                              ? '請填套餐價'
                              : p > 99999
                                  ? '價錢太大了'
                                  : drinks.isEmpty
                                      ? '至少選一杯飲料'
                                      : side && more.isEmpty
                                          ? '小點至少選一樣，不送就關掉「再送一樣小點」'
                                          : null;
                  if (e != null) return set(() => err = e);
                  Navigator.pop(ctx, 'save');
                },
                child: const Text('建立套餐'),
              ),
            ]),
          ),
        );
      },
    );
    if (r != 'save') return;
    final main = byId(mainId)!;
    final drinks = drinksOf(), more = sidesOf();
    final comboName = name.text.trim();
    // 每次都要問：不先幫忙選第一種（資料庫還沒 0343 的店沒有這種用途，照舊）
    Future<String> groupOf(List<PosItem> list, String title) async {
      final deltas = posComboDeltas(list);
      return posComboSameGroup(menu.groups, deltas)?.id ??
          await _repo.savePosGroup(_store, name: posComboGroupName(menu.groups, title), min: 1, max: 1, kind: 'ask', options: [
            for (final (n, d) in list.indexed)
              PosOption(id: 'new-$n', groupId: '', name: d.name, priceDelta: deltas[d.id]!, itemId: d.id)
          ]);
    }

    await _run(() async {
      final own = [await groupOf(drinks, '套餐飲料'), if (more.isNotEmpty) await groupOf(more, '套餐小點')];
      // 飲料都有的選項（例如冰量）、主餐的加料，一起放到套餐上
      final shared = drinks.first.groupIds.where((g) => drinks.every((d) => d.groupIds.contains(g)));
      await _repo.savePosItem(_store,
          name: comboName,
          price: int.parse(price.text.replaceAll(',', '')),
          categoryId: main.categoryId,
          sortOrder: menu.items.length,
          groupIds: {...own, ...main.groupIds, ...shared}.toList());
    }, '套餐建好了：「$comboName」');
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
    var ask = g?.kind == 'ask';
    var seq = 0;
    // 減價的選項（自備杯 −5）：數字欄只收正的，旁邊按「加／減」
    final minus = {for (final o in g?.options ?? const <PosOption>[]) if (o.priceDelta < 0) o.id};
    final rows = [
      for (final o in g?.options ?? const <PosOption>[])
        (
          o,
          TextEditingController(text: o.name),
          TextEditingController(
              text: o.priceDelta == 0 ? '' : '${o.priceDelta.abs()}')
        )
    ];
    if (rows.isEmpty)
      rows.add((
        PosOption(id: 'new-${seq++}', groupId: '', name: ''),
        TextEditingController(),
        TextEditingController()
      ));
    String? err;
    String now() => [
          name.text.trim(), advanced ? '$min-$max' : '$one', ask, //
          for (final (o, n, p) in rows) '${o.id}:${n.text}:${p.text}:${minus.contains(o.id)}',
        ].join('|');
    final r = await _sheet<String>(
      now,
      (ctx, set) => Padding(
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
                          Text(one ? (ask ? '例如甜度、冰塊' : '例如冰量、份量：點的時候先幫你選第一個') : '例如加料、要求（不要醬、切開）：可以不選、也可以選好幾個',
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
                        if (advanced ? min >= 1 : one)
                          SwitchListTile(
                              key: const Key('pos-group-ask'),
                              contentPadding: EdgeInsets.zero,
                              title: const Text('每次都要問客人'),
                              subtitle: const Text('不先幫你選，沒選不能結帳，才不會做錯。'),
                              value: ask,
                              onChanged: (v) => set(() => ask = v)),
                        const SizedBox(height: 8),
                        for (final (i, row) in rows.indexed)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(children: [
                            Expanded(
                                flex: 3,
                                child: TextField(
                                    key: Key('pos-opt-name-$i'),
                                    controller: row.$2,
                                    maxLength: 30, // 跟餐點名稱一樣（ops 0337；套餐的選項就是餐點名字，GPT CR-POS-36）
                                    decoration: InputDecoration(
                                        labelText: row.$1.itemId == null ? '選項' : '選項（連到菜單）',
                                        counterText: ''))),
                            const SizedBox(width: 6),
                            SelectChip(
                                key: Key('pos-opt-sign-$i'),
                                tooltip: minus.contains(row.$1.id) ? '改成加價' : '改成減價（例如自備杯）',
                                label: Text(minus.contains(row.$1.id) ? '減' : '加'),
                                selected: minus.contains(row.$1.id),
                                onSelected: (_) => set(() =>
                                    minus.contains(row.$1.id) ? minus.remove(row.$1.id) : minus.add(row.$1.id))),
                            const SizedBox(width: 6),
                            Expanded(
                                flex: 2,
                                child: NumberField.money(
                                    key: Key('pos-opt-price-$i'),
                                    controller: row.$3,
                                    grouping: false,
                                    decoration: InputDecoration(
                                        labelText: minus.contains(row.$1.id) ? '減多少' : '加價', hintText: '0'))),
                            IconButton(
                                tooltip: '拿掉這個選項',
                                onPressed: rows.length <= 1
                                    ? null
                                    : () => set(() => rows.removeAt(i)),
                                icon: const Icon(Icons.delete_outline)),
                            ]),
                          ),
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
                            // 加價範圍跟資料庫一樣（GPT CR-POS-13：原本打太大，存到一半才被擋）
                            if (rows.any((r) => (int.tryParse(r.$3.text.replaceAll(',', '')) ?? 0).abs() > 9999))
                              return set(() => err = '加價最多 9,999 元');
                            Navigator.pop(ctx, 'save');
                          },
                          child: const Text('儲存'),
                        ),
                        // 跟「儲存」拉開一點，不會順手按到
                        if (g != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 16),
                            child: TextButton(
                              key: const Key('pos-group-delete'),
                              onPressed: () => Navigator.pop(ctx, 'delete'),
                              child: Text('刪掉這組選項',
                                  style: TextStyle(color: AppColors.bad)),
                            ),
                          ),
                      ]),
                ),
              ),
    );
    if (r == 'save') {
      if (!advanced) {
        min = one ? 1 : 0;
        max = one ? 1 : rows.length.clamp(1, 10);
      }
      await _run(
          () => _repo.savePosGroup(_store,
                  id: g?.id,
                  expectedGroup: g,
                  active: g?.active ?? true,
                  name: name.text,
                  min: min,
                  max: max,
                  kind: ask && min >= 1 ? 'ask' : 'normal',
                  options: [
                    for (final (o, n, p) in rows)
                      PosOption(
                          id: o.id,
                          groupId: g?.id ?? '',
                          name: n.text.trim(),
                          priceDelta:
                              (int.tryParse(p.text.replaceAll(',', '')) ?? 0) * (minus.contains(o.id) ? -1 : 1),
                          soldOut: o.soldOut,
                          active: o.active,
                          // 套餐連到餐點的選項（ops 0285）改名字、加價照樣連著
                          itemId: o.itemId)
                  ],
                  // 只刪畫面上按了垃圾桶的：別台剛加的選項留著（GPT CR-POS-12）
                  removedIds: [
                    for (final o in g?.options ?? const <PosOption>[])
                      if (!rows.any((r) => r.$1.id == o.id)) o.id
                  ]),
          '選項存好了');
    } else if (r == 'delete' && g != null) {
      // 先問，寫清楚有幾樣餐點在用（測試報告 E-02：原本一按就刪，12 樣飲料馬上不問甜度）
      final used = [for (final i in _menu?.items ?? const <PosItem>[]) if (i.active && i.groupIds.contains(g.id)) i.name];
      if (!mounted) return;
      final ok = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
                title: Text('刪掉「${g.name}」這組選項？'),
                content: Text(
                    used.isEmpty
                        ? '沒有餐點在用。'
                        : '${used.length} 樣餐點在用（${used.take(4).join('、')}${used.length > 4 ? '…' : ''}），刪掉之後點單、客人掃碼都不會再問${g.name}。以前的單照樣看得到。',
                    key: const Key('pos-group-delete-used'),
                    style: const TextStyle(height: 1.5)),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('取消')),
                  FilledButton(
                      key: const Key('pos-group-delete-go'),
                      style: FilledButton.styleFrom(backgroundColor: AppColors.bad),
                      onPressed: () => Navigator.pop(d, true),
                      child: const Text('刪掉')),
                ],
              ));
      if (ok == true) await _run(() => _repo.deletePosGroup(g.id), '選項刪掉了');
    }
  }
}

/// 修改餐點時的照片（選了就馬上傳、馬上換，不等按儲存）；每次打開修改各自一份
class _PhotoEdit {
  _PhotoEdit(this.path);
  String? path;
  bool busy = false;
  bool changed = false;
}
