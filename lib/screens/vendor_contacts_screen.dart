import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/billing_day.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/saas_words.dart';
import '../data/vendor_rules.dart';
import 'vendor_rules_screen.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/copy_text.dart';
import '../widgets/number_field.dart';
import '../widgets/read_only.dart';
import '../widgets/settings_path.dart';
import '../widgets/stale_dialog.dart';
import '../widgets/unsaved_guard.dart';

/// 廠商資料（0076，老闆 2026-10-29）：進貨分頁的廠商通訊錄。
/// 分「月結廠商」「其他廠商」兩類；只有老闆、店長看得到、能新增修改刪除（資料庫 RLS 也只允許這兩種角色）。
class VendorContactsScreen extends StatefulWidget {
  const VendorContactsScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<VendorContactsScreen> createState() => _VendorContactsScreenState();
}

/// 廠商資料頁要的：廠商、合併寫法、進貨裡有但還沒建資料的廠商（名字 → 最近 3 個月幾筆）
typedef _VendorData = ({List<VendorContact> all, Map<String, List<String>> aliases, Map<String, int> missing});

class _VendorContactsScreenState extends State<VendorContactsScreen> {
  late Future<_VendorData> _future;
  String _kind = 'monthly';
  String _q = '';
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _future = _load();
  }

  Future<_VendorData> _load() async {
    final repo = AppScope.of(context).repo;
    final sid = widget.membership.storeId;
    final all = await repo.vendorContacts(sid);
    // 合併寫法、最近的進貨：讀不到不影響廠商清單
    final rules = await VendorRules.load(repo, sid, widget.membership.storeName).catchError((_) => VendorRules(const []));
    final aliases = <String, List<String>>{};
    for (final r in rules.rules) {
      if (r.kind == 'alias' && r.name != null && r.target != null) (aliases[r.target!.trim()] ??= []).add(r.name!.trim());
    }
    final missing = <String, int>{};
    try {
      final m = bizMonth();
      final ps = [
        for (var i = 0; i < 3; i++) ...await repo.monthPurchases(sid, DateTime(m.year, m.month - i)),
      ];
      final known = {for (final v in all) v.name.trim().toLowerCase()};
      for (final p in ps) {
        if (p.paidBy != 'vendor') continue;
        final n = vendorGroupName(p, rules);
        if (n == '未填廠商' || known.contains(n.toLowerCase())) continue;
        missing[n] = (missing[n] ?? 0) + 1;
      }
    } catch (_) {}
    return (all: all, aliases: aliases, missing: missing);
  }
  void _reload() => setState(() {
        _future = _load();
      });

  Future<void> _edit(VendorContact? v, {String? name}) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => VendorContactFormScreen(
            membership: widget.membership, vendor: v, kind: name != null ? 'monthly' : _kind, initialName: name),
      ),
    );
    if (saved == true) _reload();
  }

  bool _match(VendorContact v) {
    final q = _q.trim();
    if (q.isEmpty) return true;
    return [v.name, v.items, v.contact, v.note].any((t) => t.contains(q));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: settingsTitle('廠商資料')),
        floatingActionButton: ReadOnlyGate(label: '新增廠商', child: FloatingActionButton.extended(
          onPressed: () => _edit(null),
          icon: const Icon(Icons.add),
          label: const Text('新增廠商'),
        )),
        body: FutureBuilder<_VendorData>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError) return ErrorView(message: friendlyError(snap.error!), onRetry: _reload);
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final all = snap.data!.all;
            final aliases = snap.data!.aliases;
            final missing = snap.data!.missing.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
            final count = {for (final k in VendorContact.kinds.keys) k: all.where((v) => v.kind == k).length};
            final shown = all.where((v) => v.kind == _kind && _match(v)).toList()
              ..sort((a, b) => a.name.compareTo(b.name));
            return RefreshIndicator(
              onRefresh: () async => _reload(),
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
                Row(children: [
                  for (final e in VendorContact.kinds.entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: SelectChip(
                        label: Text('${e.value} ${count[e.key]}'),
                        selected: _kind == e.key,
                        onSelected: (_) => setState(() => _kind = e.key),
                      ),
                    ),
                ]),
                if (all.length > 6) ...[
                  const SizedBox(height: 12),
                  TextField(
                    textAlignVertical: TextAlignVertical.center,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: '搜尋廠商、品項',
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => _q = v),
                  ),
                ],
                // 進貨裡有、還沒建資料的月結廠商：點一下就建（重測 12/10：待匯款一直寫沒有帳號，不知道要去哪裡填）
                if (_kind == 'monthly' && _q.trim().isEmpty && missing.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  SectionCard(
                    key: const Key('vendor-missing'),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('最近進貨有、還沒建資料（${missing.length}）',
                          style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
                      const SizedBox(height: 2),
                      Text('匯款帳號會帶入待匯款。同一廠商的其他名稱請填在「也叫做」。',
                          style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
                      for (final e in missing.take(12))
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(e.key),
                          subtitle: Text('最近 3 個月 ${e.value} 筆月結進貨', style: const TextStyle(fontSize: AppType.small)),
                          trailing: TextButton(
                            key: Key('vendor-create-${e.key}'),
                            onPressed: () => _edit(null, name: e.key),
                            child: const Text('建立'),
                          ),
                        ),
                    ]),
                  ),
                ],
                const SizedBox(height: 12),
                if (shown.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 48),
                    child: Text(
                      _q.trim().isNotEmpty
                          ? '找不到「${_q.trim()}」'
                          : '還沒有${VendorContact.kinds[_kind]}',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.muted, height: 1.6),
                    ),
                  )
                else
                  for (final v in shown) ...[
                    _VendorCard(v: v, aliases: aliases[v.name.trim()] ?? const [], onTap: () => _edit(v)),
                    const SizedBox(height: 10)
                  ],
                const SizedBox(height: 4),
                // 進階的名稱設定（選廠商清單隱藏、常用廠商提示）收在這裡，設定頁只留「廠商資料」一個入口
                Center(
                  child: TextButton.icon(
                    key: const Key('vendor-rules-advanced'),
                    onPressed: () async {
                      await Navigator.push(
                          context, MaterialPageRoute(builder: (_) => VendorRulesScreen(membership: widget.membership)));
                      if (mounted) _reload();
                    },
                    icon: const Icon(Icons.rule_outlined, size: 18),
                    label: const Text('進階：選廠商清單、常用廠商提示'),
                  ),
                ),
                const SizedBox(height: 8),
                Text('只有老闆、店長看得到這一頁（含匯款帳號）。',
                    textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
              ]),
            );
          },
        ),
      );
}

class _VendorCard extends StatelessWidget {
  const _VendorCard({required this.v, required this.onTap, this.aliases = const []});
  final VendorContact v;
  final List<String> aliases;
  final VoidCallback onTap;

  Future<void> _copy(BuildContext context, String text, String what) => copyAndTell(context, text, '已複製$what');

  @override
  Widget build(BuildContext context) {
    final label = TextStyle(color: AppColors.muted, fontSize: AppType.small);
    Widget fact(String k, String val, {Widget? trailing}) => Padding(
          // 後面有按鈕（48 高）的那一行置中，圖示才跟字在同一條線上（操作驗收 2026-12-22：複製圖示往下掉）
          padding: EdgeInsets.only(top: trailing == null ? 6 : 0),
          child: Row(crossAxisAlignment: trailing == null ? CrossAxisAlignment.start : CrossAxisAlignment.center, children: [
            SizedBox(width: 72, child: Text(k, style: label)),
            Expanded(child: Text(val, style: const TextStyle(fontSize: AppType.small, height: 1.45))),
            if (trailing != null) trailing,
          ]),
        );
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: onTap,
        child: SectionCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // 廠商名稱後面接品項，品項用金色、字大一點（老闆 2026-10-29）；結帳日移到下面一行
            Text.rich(
              TextSpan(children: [
                TextSpan(text: v.name, style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
                if (v.items.trim().isNotEmpty) ...[
                  const TextSpan(text: '   '),
                  TextSpan(
                    text: v.items.trim(),
                    style: TextStyle(fontSize: AppType.body, fontWeight: AppFont.label, color: AppColors.primary),
                  ),
                ],
              ]),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            if (aliases.isNotEmpty) fact('也叫做', aliases.join('、')),
            if (splitBillingDay(v.billingDay) case final b) ...[
              if (b.closing.isNotEmpty) fact('結帳', v.closeDay == null ? b.closing : '${b.closing}（${v.closeDay! + 1} 號以後的貨算下個月）'),
              if (b.payDay != null) fact('付款', b.payDay! >= 31 ? '月底' : '下個月 ${b.payDay} 號'),
            ],
            if (v.contact.trim().isNotEmpty) fact('聯絡', v.contact.trim()),
            // 匯款：銀行、帳號分兩行（老闆 2026-10-29），帳號那行可以複製
            if (v.bank.trim().isNotEmpty) fact('匯款銀行', v.bank.trim()),
            if (v.account.trim().isNotEmpty)
              fact(
                '匯款帳號',
                v.account.trim(),
                trailing: SizedBox(
                  height: 48, // 原本 28 點太小不好按，改成標準 48（2026-11-12）
                  child: IconButton(
                    tooltip: '複製帳號',
                    iconSize: 18,
                    icon: Icon(Icons.copy_outlined, color: AppColors.muted),
                    onPressed: () => _copy(context, v.account.trim(), '帳號'),
                  ),
                ),
              ),
            if (v.note.trim().isNotEmpty) fact('備註', v.note.trim()),
          ]),
        ),
      ),
    );
  }
}

/// 新增／修改一筆廠商資料
class VendorContactFormScreen extends StatefulWidget {
  const VendorContactFormScreen(
      {super.key, required this.membership, this.vendor, required this.kind, this.initialName});
  final Membership membership;
  final VendorContact? vendor;
  final String kind; // 新增時預設的類別（目前在看的那一類）
  /// 新增時先填好的名字（進貨裡還沒建資料的廠商、待匯款還沒有帳號的那一家）
  final String? initialName;
  @override
  State<VendorContactFormScreen> createState() => _VendorContactFormScreenState();
}

class _VendorContactFormScreenState extends State<VendorContactFormScreen> {
  late String _kind;
  late final _name = TextEditingController(text: widget.vendor?.name ?? widget.initialName ?? '');
  late final _items = TextEditingController(text: widget.vendor?.items ?? '');
  late final _contact = TextEditingController(text: widget.vendor?.contact ?? '');
  late final _bank = TextEditingController(text: widget.vendor?.bank ?? '');
  late final _account = TextEditingController(text: widget.vendor?.account ?? '');
  // 結帳日、幾號付款拆成兩格（第 5 批 C-05：原本只有「結帳日」，填 25 就被當成 25 號要付款）
  late final _billingWas = splitBillingDay(widget.vendor?.billingDay ?? '');
  late final _billing = TextEditingController(text: _billingWas.closing);
  late final _payDay = TextEditingController(text: _billingWas.payDay == null ? '' : '${_billingWas.payDay}');
  String? _payDayErr;

  /// 沒動這兩格就照原本那一句存回去，不改老闆自己寫的字
  String get _billingText {
    final day = int.tryParse(_payDay.text.trim());
    return _billing.text.trim() == _billingWas.closing && day == _billingWas.payDay
        ? (widget.vendor?.billingDay ?? '')
        : joinBillingDay(_billing.text, day);
  }
  late final _note = TextEditingController(text: widget.vendor?.note ?? '');
  bool _saving = false;
  // 現在資料庫裡的那一份：廠商存好了、「也叫做」沒存進去再按一次時，拿剛存的（不然會說被別人改過、已經有同名的）
  late VendorContact? _at = widget.vendor;

  // 結帳日之後的貨算下個月的帳（C-20，公版、ops 0370）
  late bool _nextBill = widget.vendor?.closeDay != null;
  DateTime _nextFrom = bizMonth();
  int? get _closeDay => billingCloseDay(_billing.text);
  /// 要存的：結到幾號（空的＝月底結）、有沒有改到
  ({int? day, bool changed}) get _close {
    final day = _nextBill ? _closeDay : null;
    return (day: day, changed: day != widget.vendor?.closeDay);
  }

  // 改到一半按返回先問（A-09）：打開時的內容
  late String _start = _snap();
  String _snap() => [
        _kind, _nextBill, _nextFrom, _quoteSkip, _newAliases.join(','), _removedAliases.length,
        for (final c in [_name, _items, _contact, _bank, _account, _billing, _payDay, _note, _addAlias]) c.text,
      ].join('|');

  // 也叫做（廠商名稱設定的「合併寫法」，ops 0166 kind alias）：在這裡一起管（重測 12/10：廠商資料、廠商名稱分兩個地方）
  List<VendorRule> _aliases = const [];
  final _addAlias = TextEditingController();
  final _newAliases = <String>[];
  final _removedAliases = <VendorRule>[];
  bool _aliasesLoaded = false;

  // 這家的品項不自動放進進貨報價（手寫單常常看不清楚；ops 0379 kind quote_skip，老闆 2026-12-27）
  VendorRule? _skipRule;
  bool _quoteSkip = false;

  @override
  void initState() {
    super.initState();
    _kind = widget.vendor?.kind ?? widget.kind;
    _start; // 記下打開時的內容
    _billing.addListener(() => setState(() {})); // 「26 號以後的貨」跟著結帳日變
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_aliasesLoaded) return;
    _aliasesLoaded = true;
    final old = widget.vendor?.name.trim();
    if (old == null || old.isEmpty) return;
    AppScope.of(context).repo.vendorRules(widget.membership.storeId).then((rules) {
      if (!mounted) return;
      setState(() {
        _aliases = [
          for (final r in rules)
            if (r.kind == 'alias' && (r.target ?? '').trim() == old) r
        ];
        _skipRule = rules.where((r) => r.kind == 'quote_skip' && (r.name ?? '').trim() == old).firstOrNull;
        if (_skipRule != null) {
          final untouched = _snap() == _start;
          _quoteSkip = true;
          if (untouched) _start = _snap();
        }
      });
    }).catchError((_) {});
  }

  void _addAliasNow() {
    final t = _addAlias.text.trim();
    if (t.isEmpty) return;
    final all = {_name.text.trim(), for (final r in _aliases) r.name?.trim(), ..._newAliases};
    if (all.contains(t)) {
      showMessage(context, '「$t」已經在上面了');
      return;
    }
    setState(() {
      _newAliases.add(t);
      _addAlias.clear();
    });
  }

  /// 存好廠商資料後，把「也叫做」寫進廠商名稱設定：新加的、拿掉的；改了名字，原本的寫法跟著換成新名字
  Future<void> _saveAliases(String name) async {
    final repo = AppScope.of(context).repo;
    final sid = widget.membership.storeId;
    for (final r in _removedAliases) {
      if (r.id != null) await repo.deleteVendorRule(r.id!);
    }
    final old = widget.vendor?.name.trim();
    if (old != null && old != name) {
      for (final r in _aliases) {
        await repo.saveVendorRule(sid, VendorRule(id: r.id, kind: 'alias', name: r.name, target: name, sortOrder: r.sortOrder));
      }
    }
    for (final a in _newAliases) {
      await repo.saveVendorRule(sid, VendorRule(kind: 'alias', name: a, target: name));
    }
    if (!_quoteSkip && _skipRule != null) {
      await repo.deleteVendorRule(_skipRule!.id!);
    } else if (_quoteSkip && _skipRule?.name?.trim() != name) {
      await repo.saveVendorRule(sid, VendorRule(id: _skipRule?.id, kind: 'quote_skip', name: name));
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _items, _contact, _bank, _account, _billing, _payDay, _note, _addAlias]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      showMessage(context, '請填廠商名稱', error: true);
      return;
    }
    if (_payDay.text.trim().isNotEmpty && payableDayError(_payDay.text) != null) {
      setState(() => _payDayErr = '請填 1～31，沒有就留空白');
      return;
    }
    setState(() => _saving = true);
    try {
      _at = await AppScope.of(context).repo.saveVendorContact(
            widget.membership.storeId,
            VendorContact(
              id: _at?.id,
              updatedAt: _at?.updatedAt,
              kind: _kind,
              name: _name.text,
              items: _items.text,
              contact: _contact.text,
              bank: _bank.text,
              account: _account.text,
              note: _note.text,
              billingDay: _billingText,
              closeDay: _close.day,
              closeFrom: _close.changed ? _nextFrom : widget.vendor?.closeFrom,
            ),
          );
      if (!mounted) return;
      try {
        await _saveAliases(_name.text.trim());
      } catch (e) {
        if (!mounted) return;
        showMessage(context, '廠商資料存好了，但「也叫做」或「不放進報價」沒存進去：${friendlyError(e)}', error: true);
        setState(() => _saving = false);
        return;
      }
      if (!mounted) return;
      showMessage(context, '已儲存');
      Navigator.pop(context, true);
    } on StaleWrite catch (st) {
      if (mounted) setState(() => _saving = false);
      if (mounted && await showStaleDialog(context, st, reloadLabel: '關掉重新打開') && mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      final msg = friendlyError(e);
      showMessage(context, msg.contains('duplicate') || msg.contains('23505') ? '已經有同名的廠商' : msg, error: true);
      setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('刪除「${widget.vendor!.name}」？'),
        content: const Text('刪除後這筆廠商資料就不見了，進貨紀錄不受影響。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('刪除')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.of(context).repo.deleteVendorContact(_at!);
      if (!mounted) return;
      showMessage(context, '已刪除');
      Navigator.pop(context, true);
    } on StaleWrite catch (st) {
      if (mounted && await showStaleDialog(context, st, reloadLabel: '關掉重新打開') && mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Widget _field(TextEditingController c, String label,
          {String? hint, int maxLength = 200, int maxLines = 1, TextInputType? keyboard, bool required = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: TextField(
          controller: c,
          maxLength: maxLength,
          minLines: 1,
          maxLines: maxLines,
          keyboardType: keyboard ?? (maxLines > 1 ? TextInputType.multiline : TextInputType.text),
          decoration: InputDecoration(labelText: required ? '$label（必填）' : label, hintText: hint, counterText: ''),
        ),
      );

  /// 每月 25 號結帳的廠商：26 號以後的貨算下個月的帳（C-20）。結帳日寫得出幾號才有得選
  Widget _nextBillSection() {
    final day = _closeDay, was = widget.vendor;
    if (!AppConfig.selfSignup || (was != null && !was.closeSupported) || (day == null && was?.closeDay == null)) {
      return const SizedBox.shrink();
    }
    final close = _close, now = bizMonth();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SwitchListTile(
          key: const Key('vendor-next-bill'),
          contentPadding: EdgeInsets.zero,
          title: Text(day == null ? '結帳日以後的貨，算下個月的帳' : '${day + 1} 號以後的貨，算下個月的帳'),
          subtitle: Text('帳務、待匯款、核對帳單都照這樣分。成本還是算在進貨那個月。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
          value: close.day != null,
          onChanged: day == null ? null : (v) => setState(() => _nextBill = v),
        ),
        if (close.changed)
          Row(children: [
            Expanded(child: Text(close.day == null ? '從哪個月的貨開始改回照月份算' : '從哪個月的貨開始這樣算')),
            DropdownButton<DateTime>(
              key: const Key('vendor-next-bill-from'),
              value: _nextFrom,
              items: [
                for (final d in [-1, 0, 1])
                  if (DateTime(now.year, now.month + d) case final m) DropdownMenuItem(value: m, child: Text('${m.year == now.year ? '' : '${m.year} 年 '}${m.month} 月')),
              ],
              onChanged: (v) => setState(() => _nextFrom = v ?? _nextFrom),
            ),
          ]),
      ]),
    );
  }

  /// 也叫做：進貨單、日報表上這家廠商的其他寫法，進貨分組、待匯款都當成同一家
  Widget _aliasSection() {
    final shown = [
      for (final r in _aliases)
        if (!_removedAliases.contains(r)) (r.name ?? '', () => setState(() => _removedAliases.add(r))),
      for (final a in _newAliases) (a, () => setState(() => _newAliases.remove(a))),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('也叫做（進貨單上其他的寫法）', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        if (shown.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (label, remove) in shown)
              InputChip(key: Key('alias-$label'), label: Text(label), onDeleted: remove, deleteButtonTooltipMessage: '拿掉'),
          ]),
        ],
        Row(children: [
          Expanded(
            child: TextField(
              key: const Key('alias-add-field'),
              controller: _addAlias,
              maxLength: 60,
              decoration: const InputDecoration(hintText: '例：大同酒業、大同', counterText: ''),
              onSubmitted: (_) => _addAliasNow(),
            ),
          ),
          TextButton(key: const Key('alias-add'), onPressed: _addAliasNow, child: const Text('加入')),
        ]),
        Text('進貨、帳務與待匯款會合併，使用同一匯款帳號。',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.5)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.vendor != null;
    return UnsavedGuard(dirty: () => _snap() != _start, busy: _saving, child: Scaffold(
      appBar: AppBar(
        title: Text(editing ? '修改廠商' : '新增廠商'),
        actions: [
          if (editing)
            TextButton.icon(
              onPressed: _saving ? null : _delete,
              icon: Icon(Icons.delete_outline, color: AppColors.bad),
              label: Text('刪除', style: TextStyle(color: AppColors.bad)),
            ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        Text('類別', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        const SizedBox(height: 8),
        Row(children: [
          for (final e in VendorContact.kinds.entries)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: SelectChip(label: Text(e.value), selected: _kind == e.key, onSelected: (_) => setState(() => _kind = e.key)),
            ),
        ]),
        const SizedBox(height: 18),
        _field(_name, '廠商名稱', maxLength: 60, required: true),
        _aliasSection(),
        _field(_items, '品項', hint: '例：琴酒、伏特加、蘭姆酒', maxLength: 500, maxLines: 4),
        _field(_contact, '聯絡方式', hint: '電話、LINE、聯絡人', maxLength: 200, maxLines: 3),
        _field(_bank, '匯款銀行', hint: '例：台灣銀行 004', maxLength: 60),
        _field(_account, '匯款帳號', maxLength: 40, keyboard: TextInputType.text),
        _field(_billing, '結帳日（選填）', hint: '例：每月 25 號、月底', maxLength: billingClosingMax),
        _nextBillSection(),
        SwitchListTile(
          key: const Key('vendor-quote-skip'),
          contentPadding: EdgeInsets.zero,
          title: Text(sw('這家的品項不放進進貨報價')),
          subtitle: Text('手寫單、品項常常看不清楚的可以打開。進貨照樣記帳，只是不列單價。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
          value: _quoteSkip,
          onChanged: (v) => setState(() => _quoteSkip = v),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: NumberField(
            key: const Key('vendor-pay-day'),
            controller: _payDay,
            grouping: false,
            decimals: false,
            maxDigits: 2,
            onChanged: (_) => _payDayErr == null ? null : setState(() => _payDayErr = null),
            decoration: InputDecoration(
              labelText: '下個月幾號付款（選填）',
              suffixText: '號',
              helperText: '待匯款照這天提醒，31＝月底。沒填就照待匯款設定的「月結廠商」那天',
              helperMaxLines: 2,
              errorText: _payDayErr,
            ),
          ),
        ),
        _field(_note, '備註', maxLength: 1000, maxLines: 5),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: _saving ? null : _save,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          child: Text(_saving ? '儲存中…' : '儲存'),
        ),
        const SizedBox(height: 12),
        Text('只有老闆、店長看得到廠商資料（含匯款帳號）。',
            textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
      ]),
    ));
  }
}
