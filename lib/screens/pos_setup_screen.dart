// 點單開店 3 步（老闆 2026-12-16：設定簡單，3 分鐘內可以開始收錢）：
//   1. 選範本（西式早餐／中式早餐／麵店小吃／便當；飲料店是手搖飲／果汁冰沙；自己建＝到菜單頁）
//   2. 一頁改價：勾掉不賣的、點名稱或價錢直接改、星號＝常用（櫃檯第一頁），最後一次存
//   3. 收錢習慣：先收後做或先做後收、外帶或內用、收哪些錢、一滑結帳
// 走到哪一步記在資料庫（ops 0371 pos_settings.setup_step）：返回鍵回上一步，選錯範本可以整份換；
// 沒走完就離開，點單頁上面會寫還差哪一步，點了接著做（測試報告 E-01）。
// 收錢習慣之後在「設定 → 點單設定」也能改（同一個表單 [PosHabitsForm]）。
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../data/repository.dart';
import '../data/store_features.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import '../widgets/pos_dialogs.dart' show askPosFloat;
import '../widgets/unsaved_guard.dart';
import 'pos_menu_photo_screen.dart';
import 'pos_menu_screen.dart';

class PosSetupScreen extends StatefulWidget {
  const PosSetupScreen({super.key, required this.membership, this.pricesOnly = false});
  final Membership membership;

  /// 只開第 2 步：菜單建好之後一次改全部的價錢（測試報告 E-17：漲價要一樣一樣點進去改，18 樣約 90 下）
  final bool pricesOnly;
  @override
  State<PosSetupScreen> createState() => _PosSetupScreenState();
}

class _PosSetupScreenState extends State<PosSetupScreen> {
  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;
  int _step = 0;
  bool _busy = false;
  PosMenu? _menu;
  // 第 2 步：改過的（id → 欄位）
  final Map<String, Map<String, dynamic>> _edits = {};
  final Map<String, TextEditingController> _names = {};
  final Map<String, TextEditingController> _prices = {};
  final Map<String, List<TextEditingController>> _sizes = {}; // 分大小杯的：每種大小一格
  final _old = <TextEditingController>[]; // 換成最新的之後，換下來的輸入框
  int _round = 0; // 換過幾次最新的：整頁的格子跟著重畫
  PosSettings _habits = const PosSettings();
  Object? _err;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    _loadMenu();
  }

  /// 菜單和上次走到哪一步：接著做
  int _loads = 0;

  Future<void> _loadMenu() async {
    final load = ++_loads; // 只認最後一次讀的：先送的晚回來，不能蓋掉已經在改的（GPT 複查 SP30）
    setState(() => _err = null);
    try {
      final m = await _repo.posMenu(_store);
      if (mounted && load == _loads) {
        setState(() {
          _menu = m;
          _habits = m.settings;
          _step = widget.pricesOnly ? 1 : (m.items.isEmpty ? 0 : m.settings.setupStep.clamp(0, 2));
        });
      }
    } catch (e) {
      if (mounted && load == _loads) setState(() => _err = e);
    }
  }

  /// 已經套了範本、還沒開始賣：選範本那一頁變成「換一份」
  bool get _hasMenu => _menu?.items.isNotEmpty ?? false;

  @override
  void dispose() {
    for (final c in [..._names.values, ..._prices.values, for (final z in _sizes.values) ...z, ..._old]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickTemplate(String kind, String name) async {
    final m = _menu;
    if (_hasMenu) {
      // 選錯了要換：現在這一份整份拿掉，先說清楚有幾樣
      final groups = m!.plainGroups.length;
      final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
                title: Text('換成「$name」？'),
                content: Text('現在的 ${m.items.length} 樣餐點${groups > 0 ? '、$groups 組選項' : ''}會整份換掉，改過的價錢也不會留。', style: const TextStyle(height: 1.5)),
                actions: [
                  TextButton(key: const Key('pos-tpl-stay'), onPressed: () => Navigator.pop(c, false), child: const Text('不換')),
                  FilledButton(key: const Key('pos-tpl-replace'), onPressed: () => Navigator.pop(c, true), child: const Text('整份換掉')),
                ],
              ));
      if (ok != true || !mounted) return;
    }
    await _run(() async {
      try {
        await _repo.posMenuTemplate(_store, kind, replacing: _hasMenu ? m : null);
      } on StaleWrite {
        // 確認的時候別台剛改過菜單：沒換，換成最新的給他看（Codex P1）
        final now = await _repo.posMenu(_store);
        if (!mounted) return;
        _show(now, 0);
        await showDialog<void>(
            context: context,
            builder: (c) => AlertDialog(
                  key: const Key('pos-tpl-stale'),
                  title: const Text('菜單剛剛被改過'),
                  content: Text('有人在別台改了菜單，這次沒有換成「$name」。現在有 ${now.items.length} 樣餐點，還是要換就再選一次。',
                      style: const TextStyle(height: 1.5)),
                  actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('知道了'))],
                ));
        return;
      }
      final next = await _repo.posMenu(_store);
      markPosMenuChanged();
      if (mounted) _show(next, 1);
    });
  }

  /// 換上新的菜單、到第幾步；之前打的都不算了
  void _show(PosMenu m, int step) => setState(() {
        _edits.clear();
        _old.addAll([..._names.values, ..._prices.values, for (final z in _sizes.values) ...z]);
        _names.clear();
        _prices.clear();
        _sizes.clear();
        _round++;
        _menu = m;
        _habits = m.settings;
        _step = step;
      });

  /// 拍菜單：加好了價錢就是店裡的，直接到收錢習慣
  Future<void> _fromPhoto() async {
    final ok = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => PosMenuPhotoScreen(membership: widget.membership)));
    if (ok != true || !mounted) return;
    await _run(() async {
      final next = await _repo.posMenu(_store);
      if (mounted) _show(next, 2);
    });
  }

  Future<void> _ownMenu() async {
    await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => PosMenuScreen(membership: widget.membership)));
  }

  void _edit(String id, String field, Object value) =>
      setState(() => (_edits[id] ??= {'id': id})[field] = value);

  Future<void> _savePrices() => _run(() async {
        for (final e in _edits.values) {
          if (e.containsKey('name') && (e['name'] as String).trim().isEmpty) {
            throw Exception('message: POS_MENU：餐點名稱不能空白,');
          }
        }
        // 價錢清空了：不能當成照舊（Codex P2）
        for (final it in _menu?.items ?? const <PosItem>[]) {
          final active = _edits[it.id]?['active'] as bool? ?? it.active;
          final c = _prices[it.id];
          final blank = [if (c != null) c, ...?_sizes[it.id]].any((x) => int.tryParse(x.text.trim()) == null);
          if (active && blank) {
            throw Exception('message: POS_MENU：「${_names[it.id]?.text.trim() ?? it.name}」的價錢要填,');
          }
        }
        // 開店第 2 步：沒改也送一次，資料庫才知道價錢對過了（ops 0371）
        if (_edits.isNotEmpty || !widget.pricesOnly) {
          final seen = _menu!, items = {for (final i in seen.items) i.id: i};
          try {
            await _repo.posMenuQuickSave(_store, [
              for (final MapEntry(key: id, value: e) in _edits.entries)
                {...e, if (items[id] case final it?) 'was': posQuickWas(seen, it, e.keys)}
            ]);
          } on StaleWrite {
            await _takeLatest(seen);
            return;
          }
        }
        markPosMenuChanged();
        if (!mounted) return;
        if (widget.pricesOnly) {
          showMessage(context, _edits.isEmpty ? '沒有改到價錢' : '價錢改好了，下一張單就照新的', top: true);
          Navigator.of(context).pop(true);
        } else {
          _show(await _repo.posMenu(_store), 2);
        }
      });

  /// 存的時候別台先改過了：那幾樣換成最新的，這裡改的其他價錢留著，看過再存一次（Codex P1）
  Future<void> _takeLatest(PosMenu seen) async {
    final now = await _repo.posMenu(_store);
    if (!mounted) return;
    final moved = dropStaleEdits(_edits, seen, now);
    // 沒在改的格子全部照最新的重畫；換下來的輸入框離開這一頁再收
    void renew<T>(Map<String, T> held, String field, void Function(T) keep) =>
        held.removeWhere((id, c) {
          if (_edits[id]?.containsKey(field) ?? false) return false;
          keep(c);
          return true;
        });
    setState(() {
      renew(_names, 'name', _old.add);
      renew(_prices, 'price', _old.add);
      renew(_sizes, 'sizes', _old.addAll);
      _menu = now;
      _round++;
    });
    final names = [for (final i in moved.take(5)) '「${i.name}」'].join();
    final save = widget.pricesOnly ? '存好' : '下一步';
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('pos-prices-stale'),
        title: const Text('菜單剛剛被改過'),
        content: Text(
            '${moved.isEmpty ? '' : '有人在別台改了$names${moved.length > 5 ? '等 ${moved.length} 樣' : ''}，'}已經換成最新的。'
            '${_edits.isEmpty ? '' : '你改的其他地方還在，看過再按一次「$save」。'}',
            style: const TextStyle(height: 1.5)),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('知道了'))],
      ),
    );
  }

  Future<void> _finish() => _run(() async {
        await _repo.setPosCounter(_store, posHabitsJson(_habits));
        markPosMenuChanged();
        if (!mounted) return;
        showMessage(context, '設定好了，可以開始點單', top: true);
        // 按的是「開始點餐」：直接到點單分頁（從新手待辦進來的原本停在總覽，還要自己找；驗收 2026-12-22）
        final state = AppScope.of(context);
        Navigator.of(context).popUntil((r) => r.isFirst);
        state.tabRequest.value = '點單';
      });

  @override
  Widget build(BuildContext context) {
    if (widget.pricesOnly) {
      return UnsavedGuard(
        dirty: () => _edits.isNotEmpty,
        busy: _busy,
        child: Scaffold(
          appBar: AppBar(title: const Text('一次改價錢')),
          body: _menu == null
              ? (_err != null
                  ? ErrorView(message: friendlyError(_err!), onRetry: _loadMenu)
                  : const Center(child: CircularProgressIndicator()))
              : AbsorbPointer(absorbing: _busy, child: _priceStep()),
        ),
      );
    }
    return PopScope<Object?>(
      // 返回＝回上一步；第 1 步才離開（價錢改到一半的先問）
      canPop: _step == 0 && !_busy && _edits.isEmpty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _busy) return;
        if (_step > 0) return setState(() => _step--);
        if (await confirmDiscard(context) && mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        appBar: AppBar(title: Text('開始點單・第 ${_step + 1}／3 步')),
        body: _menu == null
            ? (_err != null
                ? ErrorView(message: friendlyError(_err!), onRetry: _loadMenu)
                : const Center(child: CircularProgressIndicator()))
            : AbsorbPointer(
                absorbing: _busy,
                child: switch (_step) {
                  0 => _templates(),
                  1 => _priceStep(),
                  _ => _habitsStep()
                },
              ),
      ),
    );
  }

  Widget _templates() => ListView(padding: const EdgeInsets.all(16), children: [
        const Text('你的店主要賣什麼？',
            style: TextStyle(
                fontSize: AppType.heading, fontWeight: AppFont.heading)),
        const SizedBox(height: 4),
        Text(_hasMenu ? '現在有 ${_menu!.items.length} 樣餐點。選錯了就換一份，還沒開始賣都能換。' : '有菜單就拍下來，沒有就選一份範本再改價錢。',
            style: TextStyle(color: AppColors.muted)),
        if (_hasMenu) ...[
          const SizedBox(height: 12),
          OutlinedButton(
              key: const Key('pos-tpl-keep'),
              onPressed: () => setState(() => _step = 1),
              child: const Text('留著現在的菜單，繼續對價錢')),
        ],
        const SizedBox(height: 12),
        // 手上有菜單：拍下來最快，價錢也是自己的，直接到第 3 步（ops 0376）
        if (!_hasMenu)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SectionCard(
              child: ListTile(
                key: const Key('pos-tpl-photo'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.photo_camera_outlined, color: AppColors.primary),
                title: const Text('拍菜單，自動建好', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
                subtitle: const Text('品名、價錢自己讀出來，對過再加'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _fromPhoto,
              ),
            ),
          ),
        for (final (kind, name, sub) in posTemplatesFor(StoreFeatures.ofStore(_store).storeKind))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SectionCard(
              child: ListTile(
                key: Key('pos-tpl-$kind'),
                contentPadding: EdgeInsets.zero,
                title: Text(name,
                    style: const TextStyle(
                        fontSize: AppType.title, fontWeight: AppFont.heading)),
                subtitle: Text(sub),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _pickTemplate(kind, name),
              ),
            ),
          ),
        if (!_hasMenu)
          TextButton(
              key: const Key('pos-tpl-own'),
              onPressed: _ownMenu,
              child: const Text('都不像，我自己建菜單')),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
      ]);

  Widget _priceStep() {
    final m = _menu!;
    final cats = m.liveCategories;
    final loose = widget.pricesOnly
        ? [for (final i in m.items) if (i.active && !cats.any((c) => c.id == i.categoryId)) i]
        : const <PosItem>[];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            children: [
              if (!widget.pricesOnly) ...[
                Row(children: [
                  const Expanded(
                    child: Text('價錢對一下',
                        style: TextStyle(
                            fontSize: AppType.heading, fontWeight: AppFont.heading)),
                  ),
                  if (m.settings.hasSmallTools)
                    TextButton(
                        key: const Key('pos-tpl-change'),
                        onPressed: () => setState(() => _step = 0),
                        child: const Text('換別的範本')),
                ]),
                const SizedBox(height: 4),
              ],
              Text(widget.pricesOnly
                      ? '改完按最下面「存好」。取消勾選＝不賣了；星號是點單第一頁的常用餐點。'
                      : '價錢改成你店裡的，不賣的取消勾選。星號是點單第一頁的常用餐點。',
                  style: TextStyle(color: AppColors.muted)),
              for (final (name, items) in [
                for (final c in cats) (c.name, m.itemsIn(c.id)),
                ('沒有分類', loose),
              ])
                if (items.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(name,
                      style: TextStyle(
                          color: AppColors.muted, fontWeight: AppFont.heading)),
                  for (final it in items) KeyedSubtree(key: ValueKey('${it.id}-$_round'), child: _priceRow(it)),
                ],
            ]),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            key: const Key('pos-prices-next'),
            onPressed: _busy ? null : _savePrices,
            child: Text(widget.pricesOnly ? '存好' : '下一步：收錢習慣'),
          ),
        ),
      ),
    ]);
  }

  Widget _priceRow(PosItem it) {
    final e = _edits[it.id] ?? const {};
    final active = e['active'] as bool? ?? it.active;
    final fav = e['featured'] as bool? ?? it.featured;
    final name =
        _names.putIfAbsent(it.id, () => TextEditingController(text: it.name));
    final sizes = _menu!.sizesOf(it);
    Widget money(Key key, TextEditingController c, double width, ValueChanged<String> onChanged, {String? label}) => SizedBox(
          width: width,
          child: NumberField(
            key: key,
            controller: c,
            grouping: false,
            enabled: active,
            selectAllOnFocus: true,
            decoration: InputDecoration(
                prefixText: '\$',
                isDense: true,
                // 有「中、大」標籤的多留一點上下，字才不會貼著框
                contentPadding: label == null ? null : const EdgeInsets.fromLTRB(16, 7, 10, 7),
                labelText: label,
                floatingLabelBehavior: FloatingLabelBehavior.always),
            onChanged: onChanged,
          ),
        );
    final prices = <Widget>[];
    if (sizes.isEmpty) {
      final price = _prices.putIfAbsent(it.id, () => TextEditingController(text: '${it.price}'));
      prices.add(money(Key('pos-price-${it.name}'), price, 92, (v) {
        final n = int.tryParse(v);
        if (n != null) _edit(it.id, 'price', n);
      }));
    } else {
      // 中杯、大杯各一格
      final ctl = _sizes.putIfAbsent(it.id, () => [for (final z in sizes) TextEditingController(text: '${z.price}')]);
      for (final (i, z) in sizes.indexed) {
        if (i > 0) prices.add(const SizedBox(width: 8));
        prices.add(money(Key('pos-price-${it.name}-${z.option.name}'), ctl[i], 88, (_) {
          final n = [for (final c in ctl) int.tryParse(c.text.trim())];
          if (n.contains(null)) return;
          _edit(it.id, 'sizes', [for (final (j, x) in sizes.indexed) [x.option.name, n[j]]]);
        }, label: posSizeShort(z.option.name)));
      }
    }
    // 分大小杯的在手機上放兩行：價錢格要夠寬，不然 $105 只露出一部分（測試報告 E-34）
    final below = sizes.isNotEmpty && MediaQuery.sizeOf(context).width < 600;
    final row = Row(children: [
      Checkbox(
        key: Key('pos-sell-${it.name}'),
        value: active,
        onChanged: (v) => _edit(it.id, 'active', v ?? true),
      ),
      Expanded(
        child: TextField(
          controller: name,
          maxLength: 30,
          enabled: active,
          decoration: const InputDecoration(counterText: '', isDense: true),
          onChanged: (v) => _edit(it.id, 'name', v.trim()),
        ),
      ),
      const SizedBox(width: 8),
      if (!below) ...prices,
      IconButton(
        key: Key('pos-fav-${it.name}'),
        tooltip: fav ? '常用（放點單第一頁）' : '設成常用',
        icon: Icon(fav ? Icons.star : Icons.star_border,
            color: fav ? AppColors.primary : AppColors.muted),
        onPressed: active ? () => _edit(it.id, 'featured', !fav) : null,
      ),
    ]);
    if (!below) return row;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      row,
      Padding(padding: const EdgeInsets.fromLTRB(48, 6, 0, 10), child: Wrap(runSpacing: 8, children: prices)),
    ]);
  }

  Widget _habitsStep() =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.all(16), children: [
            const Text('收錢習慣',
                style: TextStyle(
                    fontSize: AppType.heading, fontWeight: AppFont.heading)),
            const SizedBox(height: 12),
            PosHabitsForm(
                value: _habits, onChanged: (v) => setState(() => _habits = v)),
          ]),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton(
              key: const Key('pos-setup-done'),
              onPressed: _busy ? null : _finish,
              child: const Text('開始點餐'),
            ),
          ),
        ),
      ]);
}

Map<String, dynamic> posHabitsJson(PosSettings s) => {
      'pay_first': s.payFirst,
      'swipe_pay': s.swipePay,
      'pay_methods': s.payMethods,
      'default_dine': s.defaultDine,
      'staff_discount': s.staffDiscount,
      if (s.autoDone != null) 'auto_done': s.autoDone, // ops 0363；資料庫還沒有這個開關就不送
      if (s.cashFloat != null) 'cash_float': s.cashFloat, // ops 0368
    };

/// 收錢習慣：先收後做或先做後收、外帶或內用、收哪些錢、一滑結帳（開店第 3 步、點單設定共用）
class PosHabitsForm extends StatelessWidget {
  const PosHabitsForm(
      {super.key, required this.value, required this.onChanged});
  final PosSettings value;
  final ValueChanged<PosSettings> onChanged;

  @override
  Widget build(BuildContext context) {
    final v = value;
    Widget title(String t) => Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: Text(t, style: const TextStyle(fontWeight: AppFont.heading)),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      title('什麼時候收錢？'),
      RadioGroup<bool>(
        groupValue: v.payFirst,
        onChanged: (x) => onChanged(v.copyWith(payFirst: x)),
        child: const Column(children: [
          RadioListTile<bool>(
            key: Key('pos-habit-payfirst'),
            contentPadding: EdgeInsets.zero,
            value: true,
            title: Text('點餐時先收錢'),
            subtitle: Text('按「現金收訖」即送出訂單。'),
          ),
          RadioListTile<bool>(
            key: Key('pos-habit-paylater'),
            contentPadding: EdgeInsets.zero,
            value: false,
            title: Text('吃完、取餐再收'),
            subtitle: Text('先送單，再到「看單 → 待收款」收款。'),
          ),
        ]),
      ),
      title('客人大多'),
      SegmentedButton<String>(
        key: const Key('pos-habit-dine'),
        segments: const [
          ButtonSegment(value: 'out', label: Text('外帶')),
          ButtonSegment(value: 'in', label: Text('內用'))
        ],
        selected: {v.defaultDine},
        showSelectedIcon: false,
        onSelectionChanged: (x) => onChanged(v.copyWith(defaultDine: x.first)),
      ),
      title('收哪些錢？'),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        value: true,
        onChanged: null,
        title: const Text('現金'),
      ),
      // 外送平台：平台的單自己打進來，看單上寫「外送」，錢記在外送平台那一格（抽成照營收分類設的算）
      for (final m in const ['mobile', 'card', 'delivery'])
        CheckboxListTile(
          key: Key('pos-habit-$m'),
          contentPadding: EdgeInsets.zero,
          value: v.payMethods.contains(m),
          title: Text(switch (m) {
            'mobile' => '行動支付（LINE Pay、街口…）',
            'card' => '刷卡',
            _ => '外送平台（Uber Eats、foodpanda）',
          }),
          subtitle: m == 'delivery' ? const Text('平台的單也打進來，看單才排得在一起。') : null,
          onChanged: (x) => onChanged(v.copyWith(payMethods: [
            for (final p in posPayMethods)
              if (p == m ? x == true : v.payMethods.contains(p)) p
          ])),
        ),
      // 交班點錢、打烊點現金自動扣掉（ops 0368，測試報告 E-25）
      if (v.cashFloat case final fl?) ...[
        title('收銀機平常放多少找零金？'),
        ListTile(
          key: const Key('pos-habit-float'),
          contentPadding: EdgeInsets.zero,
          title: Text(fl == 0 ? '沒有設定' : ntd(fl)),
          subtitle: const Text('交班、打烊點現金時，直接數抽屜裡全部的錢，找零金會自動扣掉。'),
          trailing: const Icon(Icons.edit_outlined),
          onTap: () async {
            final n = await askPosFloat(context, fl);
            if (n != null && n != fl) onChanged(v.copyWith(cashFloat: n));
          },
        ),
      ],
      title('誰可以打折？'),
      SwitchListTile(
        key: const Key('pos-habit-discount'),
        contentPadding: EdgeInsets.zero,
        value: v.staffDiscount,
        title: const Text('正職、兼職也能打折'),
        subtitle: const Text('關掉後只有老闆、店長能打折、招待。打了多少在點單右上角的「今日」看得到。'),
        onChanged: (x) => onChanged(v.copyWith(staffDiscount: x)),
      ),
      title('結帳要滑一下嗎？'),
      SwitchListTile(
        key: const Key('pos-habit-swipe'),
        contentPadding: EdgeInsets.zero,
        value: v.swipePay,
        title: const Text('一滑結帳'),
        subtitle: const Text('開啟後需往右滑到底才能結帳，避免誤按。'),
        onChanged: (x) => onChanged(v.copyWith(swipePay: x)),
      ),
      if (v.autoDone case final auto?) ...[
        title('做好了要按「完成」嗎？'),
        SwitchListTile(
          key: const Key('pos-habit-autodone'),
          contentPadding: EdgeInsets.zero,
          value: auto,
          title: const Text('收好錢就算完成'),
          subtitle: const Text('不看單的店打開：收了錢就不留在「看單」，也不用一張一張按完成。預訂晚點來拿的照樣留著。'),
          onChanged: (x) => onChanged(v.copyWith(autoDone: x)),
        ),
      ],
    ]);
  }
}

/// 設定 → 點單設定：收錢習慣（老闆、店長）
class PosCounterSettingsScreen extends StatefulWidget {
  const PosCounterSettingsScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<PosCounterSettingsScreen> createState() =>
      _PosCounterSettingsScreenState();
}

class _PosCounterSettingsScreenState extends State<PosCounterSettingsScreen> {
  PosSettings? _v;
  PosSettings? _saved;
  Object? _err;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_v == null && _err == null) _load();
  }

  int _loads = 0;

  Future<void> _load() async {
    final load = ++_loads; // 只認最後一次讀的：先送的晚回來，不能蓋掉已經在改的（GPT 複查 SP30）
    try {
      final m =
          await AppScope.of(context).repo.posMenu(widget.membership.storeId);
      if (mounted && load == _loads) setState(() => _v = _saved = m.settings);
    } catch (e) {
      if (mounted && load == _loads) setState(() => _err = e);
    }
  }

  Future<void> _save(PosSettings v) async {
    setState(() {
      _v = v;
      _busy = true;
    });
    try {
      await AppScope.of(context)
          .repo
          .setPosCounter(widget.membership.storeId, posHabitsJson(v));
      markPosMenuChanged();
      _saved = v;
      if (mounted) showMessage(context, '存好了', top: true);
    } catch (e) {
      if (mounted) {
        setState(() => _v = _saved);
        showMessage(context, friendlyError(e), error: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = _v;
    return Scaffold(
      appBar: AppBar(title: const Text('點單設定')),
      body: v == null
          ? (_err != null
              ? ErrorView(message: friendlyError(_err!), onRetry: _load)
              : const Center(child: CircularProgressIndicator()))
          : AbsorbPointer(
              absorbing: _busy,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                Text('改了馬上存好，櫃檯下一張單就照新的。',
                    style: TextStyle(color: AppColors.muted)),
                PosHabitsForm(value: v, onChanged: _save),
              ]),
            ),
    );
  }
}
