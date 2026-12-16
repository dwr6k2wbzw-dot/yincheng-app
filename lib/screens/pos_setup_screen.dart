// 點單開店 3 步（老闆 2026-12-16：設定簡單，3 分鐘內可以開始收錢）：
//   1. 選範本（西式早餐／中式早餐／麵店小吃／便當；自己建＝到菜單頁）
//   2. 一頁改價：勾掉不賣的、點名稱或價錢直接改、星號＝常用（櫃檯第一頁），最後一次存
//   3. 收錢習慣：先收後做或先做後收、外帶或內用、收哪些錢、一滑結帳
// 收錢習慣之後在「設定 → 點單設定」也能改（同一個表單 [PosHabitsForm]）。
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import 'pos_menu_screen.dart';

class PosSetupScreen extends StatefulWidget {
  const PosSetupScreen({super.key, required this.membership});
  final Membership membership;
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
  PosSettings _habits = const PosSettings();

  @override
  void dispose() {
    for (final c in [..._names.values, ..._prices.values]) {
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

  Future<void> _pickTemplate(String kind) => _run(() async {
        await _repo.posMenuTemplate(_store, kind);
        final m = await _repo.posMenu(_store);
        markPosMenuChanged();
        if (!mounted) return;
        setState(() {
          _menu = m;
          _habits = m.settings;
          _step = 1;
        });
      });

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
          if (active && c != null && int.tryParse(c.text.trim()) == null) {
            throw Exception('message: POS_MENU：「${_names[it.id]?.text.trim() ?? it.name}」的價錢要填,');
          }
        }
        if (_edits.isNotEmpty)
          await _repo.posMenuQuickSave(_store, _edits.values.toList());
        markPosMenuChanged();
        if (mounted) setState(() => _step = 2);
      });

  Future<void> _finish() => _run(() async {
        await _repo.setPosCounter(_store, posHabitsJson(_habits));
        markPosMenuChanged();
        if (!mounted) return;
        showMessage(context, '設定好了，可以開始點單', top: true);
        Navigator.of(context).pop();
      });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('開始點單・第 ${_step + 1}／3 步')),
      body: AbsorbPointer(
        absorbing: _busy,
        child: switch (_step) {
          0 => _templates(),
          1 => _priceStep(),
          _ => _habitsStep()
        },
      ),
    );
  }

  Widget _templates() => ListView(padding: const EdgeInsets.all(16), children: [
        const Text('你的店主要賣什麼？',
            style: TextStyle(
                fontSize: AppType.heading, fontWeight: AppFont.heading)),
        const SizedBox(height: 4),
        Text('選一個最像的，菜單、加料、冰量都先幫你放好，下一步改價錢就好。',
            style: TextStyle(color: AppColors.muted)),
        const SizedBox(height: 12),
        for (final (kind, name, sub) in posTemplateChoices)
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
                onTap: () => _pickTemplate(kind),
              ),
            ),
          ),
        TextButton(
            key: const Key('pos-tpl-own'),
            onPressed: _ownMenu,
            child: const Text('都不像，我自己建菜單')),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
      ]);

  Widget _priceStep() {
    final m = _menu!;
    final cats = m.liveCategories;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            children: [
              const Text('價錢對一下',
                  style: TextStyle(
                      fontSize: AppType.heading, fontWeight: AppFont.heading)),
              const SizedBox(height: 4),
              Text('價錢是範例，請照你的店改。不賣的取消勾選；星號＝常用，放在櫃檯第一頁。其他的之後在「設定 → 菜單」補。',
                  style: TextStyle(color: AppColors.muted)),
              for (final c in cats) ...[
                const SizedBox(height: 16),
                Text(c.name,
                    style: TextStyle(
                        color: AppColors.muted, fontWeight: AppFont.heading)),
                for (final it in m.itemsIn(c.id)) _priceRow(it),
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
            child: const Text('下一步：收錢習慣'),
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
    final price = _prices.putIfAbsent(
        it.id, () => TextEditingController(text: '${it.price}'));
    return Row(children: [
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
      SizedBox(
        width: 80,
        child: NumberField(
          key: Key('pos-price-${it.name}'),
          controller: price,
          grouping: false,
          enabled: active,
          selectAllOnFocus: true,
          decoration: const InputDecoration(prefixText: '\$', isDense: true),
          onChanged: (v) {
            final n = int.tryParse(v);
            if (n != null) _edit(it.id, 'price', n);
          },
        ),
      ),
      IconButton(
        key: Key('pos-fav-${it.name}'),
        tooltip: fav ? '常用（放櫃檯第一頁）' : '設成常用',
        icon: Icon(fav ? Icons.star : Icons.star_border,
            color: fav ? AppColors.primary : AppColors.muted),
        onPressed: active ? () => _edit(it.id, 'featured', !fav) : null,
      ),
    ]);
  }

  Widget _habitsStep() =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.all(16), children: [
            const Text('收錢習慣',
                style: TextStyle(
                    fontSize: AppType.heading, fontWeight: AppFont.heading)),
            const SizedBox(height: 4),
            Text('照你平常的做法選，之後在「設定 → 點單設定」隨時能改。',
                style: TextStyle(color: AppColors.muted)),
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
            subtitle: Text('外帶為主的早餐店。櫃檯一按「現金收訖」就送出。'),
          ),
          RadioListTile<bool>(
            key: Key('pos-habit-paylater'),
            contentPadding: EdgeInsets.zero,
            value: false,
            title: Text('吃完、取餐再收'),
            subtitle: Text('內用為主的麵店、小吃店。先送出，客人要走時在「出單 → 待收款」收。'),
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
      for (final m in const ['mobile', 'card'])
        CheckboxListTile(
          key: Key('pos-habit-$m'),
          contentPadding: EdgeInsets.zero,
          value: v.payMethods.contains(m),
          title: Text(m == 'mobile' ? '行動支付（LINE Pay、街口…）' : '刷卡'),
          onChanged: (x) => onChanged(v.copyWith(payMethods: [
            for (final p in posPayMethods)
              if (p == m ? x == true : v.payMethods.contains(p)) p
          ])),
        ),
      title('結帳要滑一下嗎？'),
      SwitchListTile(
        key: const Key('pos-habit-swipe'),
        contentPadding: EdgeInsets.zero,
        value: v.swipePay,
        title: const Text('一滑結帳'),
        subtitle: const Text('怕誤按的店打開：結帳鈕改成往右滑到底才算。手上常有油、水的建議維持一鍵。'),
        onChanged: (x) => onChanged(v.copyWith(swipePay: x)),
      ),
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

  Future<void> _load() async {
    try {
      final m =
          await AppScope.of(context).repo.posMenu(widget.membership.storeId);
      if (mounted) setState(() => _v = _saved = m.settings);
    } catch (e) {
      if (mounted) setState(() => _err = e);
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
