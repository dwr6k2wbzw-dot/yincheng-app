// 拍菜單建菜單（ops 0376，老闆 2026-12-25）：拍一張（或從相簿選）→ 雲端讀出分類、品名、價格、大小杯
// → 在這一頁對過、改過，勾要的一次加進菜單。只新增，不會改到原本的餐點；菜單很大可以分幾張拍，接在同一份後面。
// 開店第 1 步和「菜單」頁都進得來。加好了回 true。
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../data/pos_menu_photo.dart';
import '../data/repository.dart';
import '../services/slip_scan.dart' show dataUrlBytes, pickSlipImage;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import '../widgets/pos_dialogs.dart' show askPosText;
import '../widgets/read_only.dart';
import '../widgets/unsaved_guard.dart';

/// 測試、截圖用：換掉真的選照片（回照片的 data URL；null＝沒有選）
@visibleForTesting
Future<String?> Function({required bool fromLibrary})? menuPhotoPicker;

class PosMenuPhotoScreen extends StatefulWidget {
  const PosMenuPhotoScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<PosMenuPhotoScreen> createState() => _PosMenuPhotoScreenState();
}

class _PosMenuPhotoScreenState extends State<PosMenuPhotoScreen> {
  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;
  final List<PosMenuDraft> _items = [];
  final List<Uint8List> _photos = [];
  final List<String> _notes = [];
  final Map<PosMenuDraft, _RowCtl> _ctl = {};
  PosMenu? _menu; // 原本的菜單：看得出哪幾樣已經有了
  bool _reading = false, _saving = false;
  String? _err;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    _repo.posMenu(_store).then((m) {
      if (mounted) setState(() => _menu = m);
    }).catchError((_) {}); // 讀不到：重複的資料庫照樣會跳過
  }

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _shoot({required bool fromLibrary, bool sample = false}) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    if (_reading || _saving) return;
    String? url;
    if (!sample) {
      try {
        url = await (menuPhotoPicker ?? ({required bool fromLibrary}) => pickSlipImage(fromLibrary: fromLibrary))(fromLibrary: fromLibrary);
      } catch (_) {
        if (mounted) setState(() => _err = '這張照片打不開，換一張試試');
        return;
      }
      if (url == null || !mounted) return;
    }
    final bytes = url == null ? null : dataUrlBytes(url);
    setState(() {
      _reading = true;
      _err = null;
      if (bytes != null) _photos.add(bytes);
    });
    try {
      final r = await _repo.readMenuPhoto(_store, url ?? '');
      if (!mounted) return;
      final had = _items.length;
      final added = mergeMenuDrafts(_items, r.items);
      for (final d in _items) {
        _ctl.putIfAbsent(d, () => _RowCtl(d));
        if (_menu != null && menuHasDraft(_menu!, d)) d.on = false;
      }
      setState(() {
        if (r.notes case final n? when !_notes.contains(n)) _notes.add(n);
        if (r.items.isEmpty) {
          _err = r.notes ?? '這張沒有讀到餐點，拍近一點、不要反光再試一次';
          _notes.remove(_err);
          if (bytes != null) _photos.remove(bytes);
        } else if (had > 0 && added == 0) {
          _err = '這一張的餐點上面都有了';
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _err = friendlyError(e);
          if (bytes != null) _photos.remove(bytes);
        });
      }
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  List<PosMenuDraft> get _wanted => [for (final d in _items) if (d.on) d];

  Future<void> _save() async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    final list = _wanted;
    if (list.isEmpty || _saving) return;
    setState(() {
      _saving = true;
      _err = null;
    });
    try {
      final r = await _repo.importPosMenu(_store, list);
      markPosMenuChanged();
      if (!mounted) return;
      showMessage(context, r.skipped.isEmpty ? '加了 ${r.added} 樣' : '加了 ${r.added} 樣，${r.skipped.length} 樣菜單本來就有，沒有動', top: true);
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _err = friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _renameCategory(String from) async {
    final v = await askPosText(context, title: '分類的名稱', hint: '例如：蛋餅', initial: from, max: 20);
    if (v == null || v.trim().isEmpty || !mounted) return;
    setState(() {
      for (final d in _items) {
        if (d.category == from) d.category = v.trim();
      }
    });
  }

  @override
  Widget build(BuildContext context) => UnsavedGuard(
        dirty: () => _items.isNotEmpty,
        busy: _saving,
        child: Scaffold(
          appBar: AppBar(title: const Text('拍菜單')),
          body: SafeArea(child: _items.isEmpty ? _start() : _review()),
        ),
      );

  Widget _start() {
    final muted = TextStyle(color: AppColors.muted, height: 1.6);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(24), children: [
          if (_reading && _photos.isNotEmpty)
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.lg),
              child: ConstrainedBox(constraints: const BoxConstraints(maxHeight: 320), child: Image.memory(_photos.last, fit: BoxFit.cover)),
            )
          else
            Icon(Icons.menu_book_outlined, size: 56, color: AppColors.primary),
          const SizedBox(height: 20),
          if (_reading) ...[
            const Text('正在讀菜單，大約半分鐘', textAlign: TextAlign.center, style: TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
            const SizedBox(height: 16),
            const LinearProgressIndicator(minHeight: 3),
          ] else ...[
            const Text('把菜單拍下來，不用一樣一樣打',
                textAlign: TextAlign.center, style: TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
            const SizedBox(height: 10),
            Text('分類、品名、價錢、大小杯會自己讀出來，你對過再加進菜單。\n菜單很大就分幾張拍，拍近一點、不要反光。', textAlign: TextAlign.center, style: muted),
            if (_err case final e?) ...[const SizedBox(height: 14), _error(e)],
            const SizedBox(height: 24),
            ReadOnlyGate(
              label: '拍照',
              child: SizedBox(
                height: 56,
                child: FilledButton.icon(
                    key: const Key('menu-photo-camera'),
                    onPressed: () => _shoot(fromLibrary: false),
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: const Text('拍照', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading))),
              ),
            ),
            const SizedBox(height: 10),
            ReadOnlyGate(
              label: '從相簿選',
              child: SizedBox(
                height: 52,
                child: OutlinedButton.icon(
                    key: const Key('menu-photo-library'),
                    onPressed: () => _shoot(fromLibrary: true),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('從相簿選')),
              ),
            ),
            // 示範版不真的讀照片：不用找一張菜單也看得到後面長什麼樣子
            if (AppConfig.demo)
              TextButton(key: const Key('menu-photo-sample'), onPressed: () => _shoot(fromLibrary: true, sample: true), child: const Text('用範例菜單看看（示範版不會真的讀照片）')),
          ],
        ]),
      ),
    );
  }

  Widget _error(String e) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.error_outline, size: 18, color: AppColors.bad),
        const SizedBox(width: 6),
        Expanded(child: Text(e, key: const Key('menu-photo-error'), style: TextStyle(color: AppColors.bad, height: 1.4))),
      ]);

  Widget _review() {
    final cats = <String>[for (final d in _items) if (_items.indexWhere((x) => x.category == d.category) == _items.indexOf(d)) d.category];
    final wanted = _wanted, bad = wanted.where((d) => d.problem != null).length;
    final look = wanted.where((d) => d.unsure && d.problem == null).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 20), children: [
          Text('讀到 ${_items.length} 樣，對一下再加',
              key: const Key('menu-photo-count'), style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
          const SizedBox(height: 10),
          SizedBox(
            height: 64,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final (i, p) in _photos.indexed)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: InkWell(
                    key: Key('menu-photo-thumb-$i'),
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    onTap: () => _look(p),
                    child: ClipRRect(
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        child: Image.memory(p, width: 64, height: 64, fit: BoxFit.cover, semanticLabel: '看第 ${i + 1} 張照片')),
                  ),
                ),
              OutlinedButton.icon(
                  key: const Key('menu-photo-more'),
                  onPressed: _reading || _saving ? null : _more,
                  icon: const Icon(Icons.add_a_photo_outlined, size: 20),
                  label: Text(_reading ? '正在讀…' : '再拍一張')),
            ]),
          ),
          if (_reading) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator(minHeight: 3)),
          for (final n in _notes)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.info_outline, size: 18, color: AppColors.muted),
                const SizedBox(width: 6),
                Expanded(child: Text(n, style: TextStyle(color: AppColors.muted, height: 1.4))),
              ]),
            ),
          for (final c in cats) ...[
            const SizedBox(height: 16),
            Row(children: [
              Expanded(child: Text(c, style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading))),
              TextButton.icon(
                  key: Key('menu-photo-cat-$c'),
                  onPressed: _saving ? null : () => _renameCategory(c),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('改分類')),
            ]),
            for (final d in _items)
              if (d.category == c) _row(d),
          ],
        ]),
      ),
      Material(
        color: AppColors.cardHigh,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            if (_err case final e?)
              Padding(padding: const EdgeInsets.only(bottom: 8), child: _error(e))
            else if (bad > 0 || look > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                    [if (bad > 0) '$bad 樣還沒填好', if (look > 0) '$look 樣看不太清楚，請對一下'].join('，'),
                    key: const Key('menu-photo-todo'),
                    style: TextStyle(color: AppColors.warn, fontWeight: AppFont.label)),
              ),
            ReadOnlyGate(
              label: '加進菜單',
              child: SizedBox(
                height: 56,
                child: FilledButton(
                    key: const Key('menu-photo-save'),
                    onPressed: wanted.isEmpty || bad > 0 || _reading || _saving ? null : _save,
                    child: Text(_saving ? '正在加…' : '加進菜單（${wanted.length} 樣）',
                        style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading))),
              ),
            ),
          ]),
        ),
      ),
    ]);
  }

  Widget _row(PosMenuDraft d) {
    final c = _ctl.putIfAbsent(d, () => _RowCtl(d));
    final had = _menu != null && menuHasDraft(_menu!, d);
    final problem = d.on ? d.problem : null;
    final hint = had ? '菜單本來就有，不會重複加' : problem ?? (d.unsure && d.on ? '看不太清楚，對一下' : d.note);
    Widget money(Key key, TextEditingController ctl, void Function(int?) set, {String? label}) => SizedBox(
          width: label == null ? 96 : 92,
          child: NumberField(
            key: key,
            controller: ctl,
            grouping: false,
            maxDigits: 5,
            enabled: d.on && !_saving,
            selectAllOnFocus: true,
            decoration: InputDecoration(
                prefixText: '\$',
                isDense: true,
                hintText: '多少',
                contentPadding: label == null ? null : const EdgeInsets.fromLTRB(16, 7, 10, 7),
                labelText: label,
                floatingLabelBehavior: FloatingLabelBehavior.always),
            onChanged: (v) => setState(() {
              set(int.tryParse(v.trim()));
              d.unsure = false;
            }),
          ),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Checkbox(
              key: Key('menu-photo-on-${d.name}'),
              value: d.on,
              onChanged: _saving ? null : (v) => setState(() => d.on = v ?? true)),
          Expanded(
            child: TextField(
              key: Key('menu-photo-name-${_items.indexOf(d)}'),
              controller: c.name,
              maxLength: 30,
              enabled: d.on && !_saving,
              decoration: const InputDecoration(counterText: '', isDense: true, hintText: '品名'),
              onChanged: (v) => setState(() {
                d.name = v;
                d.unsure = false;
              }),
            ),
          ),
          if (d.sizes.isEmpty) ...[
            const SizedBox(width: 8),
            money(Key('menu-photo-price-${_items.indexOf(d)}'), c.price, (v) => d.price = v),
          ],
        ]),
        if (d.sizes.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(48, 8, 0, 4),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (i, z) in d.sizes.indexed)
                money(Key('menu-photo-size-${_items.indexOf(d)}-$i'), c.sizes[i],
                    (v) => d.sizes = [for (final (j, x) in d.sizes.indexed) j == i ? (x.$1, v) : x],
                    label: z.$1),
            ]),
          ),
        if (hint != null && hint.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(48, 4, 0, 4),
            child: Text(hint,
                style: TextStyle(
                    fontSize: AppType.small, color: had ? AppColors.muted : (problem != null || (d.unsure && d.on) ? AppColors.warn : AppColors.muted))),
          ),
      ]),
    );
  }

  /// 再拍一張：拍照還是從相簿選
  Future<void> _more() async {
    final lib = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (c) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 8, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SheetTitle('再拍一張，接在後面'),
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('拍照'), onTap: () => Navigator.pop(c, 'camera')),
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('從相簿選'), onTap: () => Navigator.pop(c, 'library')),
        ]),
      ),
    );
    if (lib != null && mounted) await _shoot(fromLibrary: lib == 'library');
  }

  /// 放大看照片，跟下面對
  Future<void> _look(Uint8List p) => showDialog<void>(
        context: context,
        builder: (c) => Dialog.fullscreen(
          backgroundColor: Colors.black,
          child: Stack(children: [
            Positioned.fill(child: InteractiveViewer(maxScale: 6, child: Center(child: Image.memory(p)))),
            SafeArea(
              child: Align(
                alignment: Alignment.topRight,
                child: IconButton(
                    key: const Key('menu-photo-close'),
                    tooltip: '關閉',
                    onPressed: () => Navigator.pop(c),
                    icon: const Icon(Icons.close, color: Colors.white, size: 28)),
              ),
            ),
          ]),
        ),
      );
}

/// 一列的輸入框：照片讀出來的字先填好
class _RowCtl {
  _RowCtl(PosMenuDraft d)
      : name = TextEditingController(text: d.name),
        price = TextEditingController(text: d.price == null ? '' : '${d.price}'),
        sizes = [for (final z in d.sizes) TextEditingController(text: z.$2 == null ? '' : '${z.$2}')];
  final TextEditingController name, price;
  final List<TextEditingController> sizes;
  void dispose() {
    for (final c in [name, price, ...sizes]) {
      c.dispose();
    }
  }
}
