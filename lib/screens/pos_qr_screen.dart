// 掃碼點餐（ops 0278；老闆 2026-12-16）：打開客人掃碼點餐、暫停、待做上限；外帶網址；桌子和每張桌的 QR、一次列印。
// 桌上的 QR＝那張桌內用；外帶網址（不帶桌子）客人自己選內用、外帶，外帶要留稱呼。
import 'package:yincheng_ops/zg_now.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../data/repository.dart';
import '../data/store_hours.dart';
import '../services/open_external.dart';
import '../services/pl_export.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/copy_button.dart';
import '../widgets/number_field.dart';
import '../widgets/read_only.dart';

class PosQrScreen extends StatefulWidget {
  const PosQrScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<PosQrScreen> createState() => _PosQrScreenState();
}

class _PosQrScreenState extends State<PosQrScreen> {
  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;
  PosSettings? _s;
  List<PosTable> _tables = const [];
  StoreHours? _hours; // 營業時間：休息時間不收單那一行寫今天幾點到幾點
  Object? _err;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_s == null && _err == null) _load();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait<dynamic>([
        _repo.posMenu(_store),
        _repo.posTables(_store),
        _repo.storeHours(_store).then<StoreHours?>((v) => v, onError: (_) => null),
      ]);
      if (!mounted) return;
      setState(() {
        _s = (r[0] as PosMenu).settings;
        _tables = r[1] as List<PosTable>;
        _hours = r[2] as StoreHours?;
        _err = null;
      });
    } catch (e) {
      if (mounted) setState(() => _err = e);
    }
  }

  Future<void> _set(Map<String, dynamic> v, String done) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    setState(() => _busy = true);
    try {
      await _repo.setPosSettings(_store, v);
      markPosMenuChanged();
      if (mounted) showMessage(context, done, top: true);
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      appBar: AppBar(title: const Text('掃碼點餐')),
      body: s == null
          ? (_err != null
              ? ErrorView(message: friendlyError(_err!), onRetry: _load)
              : const Center(child: CircularProgressIndicator()))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                  SectionCard(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SwitchListTile(
                            key: const Key('pos-accept-online'),
                            contentPadding: EdgeInsets.zero,
                            title: const Text('客人掃碼點餐',
                                style: TextStyle(fontWeight: AppFont.heading)),
                            subtitle: Text(s.acceptOnline
                                ? '可掃桌上 QR 碼或用外帶網址點餐'
                                : '只能看菜單，無法點餐'),
                            value: s.acceptOnline,
                            onChanged: _busy
                                ? null
                                : (v) => _set({'accept_online': v},
                                    v ? '客人可以掃碼點餐了' : '掃碼點餐關掉了'),
                          ),
                          if (s.acceptOnline) ...[
                            const Divider(),
                            _pauseRow(s),
                            SwitchListTile(
                              key: const Key('pos-require-confirm'),
                              contentPadding: EdgeInsets.zero,
                              title: const Text('掃碼的單要店員按「接單」才開始做'),
                              subtitle: const Text('可避免誤做店外送出的訂單'),
                              value: s.requireConfirm,
                              onChanged: _busy
                                  ? null
                                  : (v) => _set({'require_confirm': v}, '存好了'),
                            ),
                            if (s.followHours != null)
                              SwitchListTile(
                                key: const Key('pos-follow-hours'),
                                contentPadding: EdgeInsets.zero,
                                title: const Text('休息時間不收單'),
                                subtitle: Text(_hoursNote()),
                                value: s.followHours!,
                                onChanged: _busy ? null : (v) => _set({'follow_hours': v}, '存好了'),
                              ),
                            // 上班族、公司團訂都是前一天訂（測試報告 E-21）
                            if (s.preorder case final pre?)
                              SwitchListTile(
                                key: const Key('pos-preorder'),
                                contentPadding: EdgeInsets.zero,
                                title: const Text('可以先訂明天的'),
                                subtitle: Text(pre
                                    ? '外帶可以選下一個營業日幾點來拿，休息時間也能先訂；單子的號碼前面會寫「預」'
                                    : '打開後，客人外帶可以選下一個營業日幾點來拿，休息時間也能先訂'),
                                value: pre,
                                onChanged: _busy ? null : (v) => _set({'preorder': v}, v ? '客人可以先訂明天的了' : '只收今天來拿的了'),
                              ),
                            _numberRow(
                                '還沒做好的單到幾張，先暫停掃碼',
                                'pos-max-open',
                                s.maxOpenOrders,
                                1,
                                500,
                                'max_open_orders',
                                '低於上限自動恢復，櫃檯不受影響'),
                            _numberRow('客人一張單最多幾份', 'pos-max-items', s.maxItems,
                                1, 200, 'max_items', null),
                          ],
                        ]),
                  ),
                  const SizedBox(height: 16),
                  _linkCard(s),
                  const SizedBox(height: 16),
                  _callCard(s),
                  const SizedBox(height: 16),
                  _tablesCard(s),
                ]),
    );
  }

  /// 休息時間不收單照哪裡的營業時間：寫今天幾點到幾點，設錯了一眼看得出來
  String _hoursNote() {
    final h = _hours;
    if (h == null || (!h.hasHours && h.closed.isEmpty)) return '還沒設營業時間，目前整天都收。先設「營業時間與公休」';
    final today = zgNow().weekday;
    if (h.closed.contains(today)) return '照「營業時間與公休」：今天公休，客人只能看菜單';
    if (!h.hasHours) return '照「營業時間與公休」：${h.closedText}，其他日子整天都收';
    return '照「營業時間與公休」：今天 ${partsText(h.partsOn(today))}';
  }

  Widget _pauseRow(PosSettings s) {
    final paused = s.pausedAt(zgNow());
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            paused
                ? '暫停至 ${_hm(s.pausedUntil!)}，櫃檯仍可點餐'
                : '暫停掃碼點餐',
            style: TextStyle(color: paused ? AppColors.warn : null)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final m in const [15, 30, 60])
            OutlinedButton(
              key: Key('pos-pause-$m'),
              onPressed: _busy
                  ? null
                  : () => _set({'pause_minutes': m}, '掃碼點餐暫停 $m 分鐘'),
              child: Text('暫停 $m 分鐘'),
            ),
          if (paused)
            FilledButton(
              key: const Key('pos-resume'),
              onPressed:
                  _busy ? null : () => _set({'pause_minutes': 0}, '恢復掃碼點餐了'),
              child: const Text('恢復'),
            ),
        ]),
      ]),
    );
  }

  Widget _numberRow(String label, String key, int value, int min, int max,
          String field, String? note) =>
      ListTile(
        key: Key(key),
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        subtitle: note == null ? null : Text(note),
        trailing: Text('$value',
            style: const TextStyle(
                fontSize: AppType.title, fontWeight: AppFont.heading)),
        onTap: () async {
          final c = TextEditingController(text: '$value');
          String? err;
          final v = await showDialog<int>(
              context: context,
              builder: (d) => StatefulBuilder(
                  builder: (d, set) => AlertDialog(
                        title: Text(label),
                        content: NumberField(
                            controller: c,
                            grouping: false,
                            autofocus: true,
                            decoration: InputDecoration(
                                helperText: '$min～$max', errorText: err)),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(d),
                              child: const Text('取消')),
                          FilledButton(
                              onPressed: () {
                                final n = int.tryParse(c.text);
                                if (n == null || n < min || n > max)
                                  return set(() => err = '請填 $min～$max');
                                Navigator.pop(d, n);
                              },
                              child: const Text('存好')),
                        ],
                      )));
          if (v != null && v != value) await _set({field: v}, '存好了');
        },
      );

  // ---------------- 外帶網址 ----------------
  Widget _linkCard(PosSettings s) {
    final url = posOrderUrl(s.publicKey);
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('外帶點餐網址',
            style: TextStyle(
                fontSize: AppType.title, fontWeight: AppFont.heading)),
        const SizedBox(height: 4),
        Text('客人到店取餐，可以留稱呼（不填也能送）。',
            style: TextStyle(color: AppColors.muted)),
        const SizedBox(height: 8),
        SelectableText(url,
            key: const Key('pos-order-url'),
            style: const TextStyle(fontSize: AppType.small)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          CopyButton(text: url, label: '複製網址'),
          OutlinedButton.icon(
              onPressed: () => openExternal(url),
              icon: const Icon(Icons.open_in_new),
              label: const Text('打開看看')),
          OutlinedButton.icon(
              key: const Key('pos-print-link'),
              onPressed: () => _print([('外帶點餐', url)]),
              icon: const Icon(Icons.print_outlined),
              label: const Text('印 QR')),
        ]),
      ]),
    );
  }

  // ---------------- 取餐叫號螢幕（ops 0285） ----------------
  Widget _callCard(PosSettings s) {
    final url = posCallUrl(s.publicKey);
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('取餐叫號螢幕',
            style: TextStyle(
                fontSize: AppType.title, fontWeight: AppFont.heading)),
        const SizedBox(height: 4),
        Text('免登入，只顯示號碼。按「完成」後，取餐號碼會保留 10 分鐘。',
            style: TextStyle(color: AppColors.muted)),
        const SizedBox(height: 8),
        SelectableText(url,
            key: const Key('pos-call-url'),
            style: const TextStyle(fontSize: AppType.small)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          CopyButton(text: url, label: '複製網址'),
          OutlinedButton.icon(
              key: const Key('pos-call-open'),
              onPressed: () => openExternal(url),
              icon: const Icon(Icons.open_in_new),
              label: const Text('打開叫號螢幕')),
        ]),
      ]),
    );
  }

  // ---------------- 桌子 ----------------
  Widget _tablesCard(PosSettings s) {
    final live = [
      for (final t in _tables)
        if (t.active) t
    ];
    final mgr = widget.membership.isManager;
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(
              child: Text('桌子的 QR',
                  style: TextStyle(
                      fontSize: AppType.title, fontWeight: AppFont.heading))),
          if (mgr)
            ReadOnlyGate(
              label: '加桌子',
              child: TextButton.icon(
                  key: const Key('pos-table-add'),
                  onPressed: _addTables,
                  icon: const Icon(Icons.add),
                  label: const Text('加桌子')),
            ),
        ]),
        Text('內用每桌一個 QR 碼，只做外帶免設桌位。',
            style: TextStyle(color: AppColors.muted)),
        const SizedBox(height: 8),
        if (_tables.isEmpty)
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('還沒有桌子', style: TextStyle(color: AppColors.muted))),
        for (final t in _tables)
          ListTile(
            key: Key('pos-table-${t.name}'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.qr_code_2),
            title: Text(t.active ? t.name : '${t.name}（停用）',
                style: TextStyle(color: t.active ? null : AppColors.muted)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _tableSheet(s, t),
          ),
        if (live.isNotEmpty) ...[
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const Key('pos-print-tables'),
            onPressed: () => _print([
              for (final t in live)
                (t.name, posOrderUrl(s.publicKey, tableKey: t.tableKey))
            ]),
            icon: const Icon(Icons.print_outlined),
            label: Text('一次印 ${live.length} 張桌的 QR'),
          ),
        ],
      ]),
    );
  }

  Future<void> _addTables() async {
    final prefix = TextEditingController(text: 'A');
    final from = TextEditingController(text: '1');
    final to = TextEditingController(text: '6');
    String? err;
    final names = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final list = posTableBatch(prefix.text, int.tryParse(from.text) ?? 0,
            int.tryParse(to.text) ?? -1, [for (final t in _tables) t.name]);
        return Padding(
          padding: EdgeInsets.fromLTRB(
              16, 0, 16, 16 + MediaQuery.viewInsetsOf(c).bottom),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const SheetTitle('加桌子'),
                Row(children: [
                  Expanded(
                      child: TextField(
                          key: const Key('pos-table-prefix'),
                          controller: prefix,
                          maxLength: 4,
                          decoration: const InputDecoration(
                              labelText: '開頭',
                              hintText: 'A、外、吧',
                              counterText: ''),
                          onChanged: (_) => set(() {}))),
                  const SizedBox(width: 8),
                  Expanded(
                      child: NumberField(
                          key: const Key('pos-table-from'),
                          controller: from,
                          grouping: false,
                          decoration: const InputDecoration(labelText: '從'),
                          onChanged: (_) => set(() {}))),
                  const SizedBox(width: 8),
                  Expanded(
                      child: NumberField(
                          key: const Key('pos-table-to'),
                          controller: to,
                          grouping: false,
                          decoration: const InputDecoration(labelText: '到'),
                          onChanged: (_) => set(() {}))),
                ]),
                const SizedBox(height: 8),
                Text(
                    list.isEmpty
                        ? '沒有要新增的（一次最多 30 張，已經有的會跳過）'
                        : '會新增：${list.join('、')}',
                    style: TextStyle(color: AppColors.muted)),
                if (err != null) FieldNote(err!),
                const SizedBox(height: 8),
                FilledButton(
                  key: const Key('pos-table-batch-go'),
                  onPressed: () {
                    if (list.isEmpty) return set(() => err = '請填開頭和號碼');
                    if (list.any((n) => n.length > 10))
                      return set(() => err = '桌名最多 10 個字');
                    Navigator.pop(c, list);
                  },
                  child: Text(list.isEmpty ? '新增' : '新增 ${list.length} 張'),
                ),
              ]),
        );
      }),
    );
    if (names == null || names.isEmpty) return;
    if (!mounted) return;
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    try {
      var i = _tables.length;
      for (final n in names) {
        await _repo.savePosTable(_store, name: n, sortOrder: i++);
      }
      if (mounted) showMessage(context, '新增了 ${names.length} 張桌', top: true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
    await _load();
  }

  Future<void> _tableSheet(PosSettings s, PosTable t) async {
    final url = posOrderUrl(s.publicKey, tableKey: t.tableKey);
    final mgr = widget.membership.isManager;
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              SheetTitle('${t.name} 的 QR'),
              Center(
                child: Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(12),
                  child: QrImageView(
                      data: url, size: 220, backgroundColor: Colors.white),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    CopyButton(text: url, label: '複製網址'),
                    OutlinedButton.icon(
                        onPressed: () => Navigator.pop(c, 'print'),
                        icon: const Icon(Icons.print_outlined),
                        label: const Text('印這張')),
                    if (mgr)
                      OutlinedButton(
                          key: const Key('pos-table-rename'),
                          onPressed: () => Navigator.pop(c, 'rename'),
                          child: const Text('改桌名')),
                    if (mgr)
                      OutlinedButton(
                          key: const Key('pos-table-toggle'),
                          onPressed: () => Navigator.pop(c, 'toggle'),
                          child: Text(t.active ? '停用這張桌' : '重新使用')),
                  ]),
            ]),
      ),
    );
    if (!mounted) return;
    if (r == 'print') {
      await _print([(t.name, url)]);
    } else if (r == 'rename') {
      final c = TextEditingController(text: t.name);
      final n = await showDialog<String>(
          context: context,
          builder: (d) => AlertDialog(
                title: const Text('改桌名'),
                content:
                    TextField(controller: c, maxLength: 10, autofocus: true),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(d),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(d, c.text.trim()),
                      child: const Text('存好')),
                ],
              ));
      if (n == null || n.isEmpty || n == t.name) return;
      await _saveTable(
          () => _repo.savePosTable(_store, id: t.id, name: n),
          '桌名改好了，QR 不用重印');
    } else if (r == 'toggle') {
      await _saveTable(
          () => _repo.savePosTable(_store, id: t.id, active: !t.active),
          t.active ? '${t.name} 停用了，這張桌的 QR 掃了點不了' : '${t.name} 可以用了');
    }
  }

  Future<void> _saveTable(Future<void> Function() f, String done) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    try {
      await f();
      if (mounted) showMessage(context, done, top: true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
    await _load();
  }

  /// 印 QR：另開一頁（每張一格，下面寫桌名和「掃碼點餐」），按瀏覽器的列印；開不了就存成網頁檔
  Future<void> _print(List<(String, String)> codes) async {
    final store = widget.membership.storeName;
    final cells = StringBuffer();
    for (final (name, url) in codes) {
      final png = await QrPainter(
              data: url,
              version: QrVersions.auto,
              gapless: true,
              color: Colors.black,
              emptyColor: Colors.white)
          .toImageData(600);
      if (png == null) continue;
      final b64 = base64Encode(png.buffer.asUint8List());
      cells.write(
          '<div class="c"><img src="data:image/png;base64,$b64" alt="QR"><b>${const HtmlEscape().convert(name)}</b>'
          '<span>掃碼點餐・${const HtmlEscape().convert(store)}</span></div>');
    }
    final html =
        '<!doctype html><html lang="zh-Hant"><head><meta charset="utf-8"><title>${const HtmlEscape().convert(store)} 點餐 QR</title>'
        '<style>body{font-family:system-ui,"Noto Sans TC",sans-serif;margin:0;padding:12mm;color:#111}'
        '.g{display:grid;grid-template-columns:repeat(2,1fr);gap:10mm}.c{border:1px solid #ccc;border-radius:4mm;padding:6mm;text-align:center;break-inside:avoid}'
        '.c img{width:60mm;height:60mm}.c b{display:block;font-size:22pt;margin-top:3mm}.c span{display:block;font-size:11pt;color:#555;margin-top:1mm}'
        '@media print{body{padding:8mm}}</style></head><body><div class="g">$cells</div>'
        '<script>window.onload=function(){setTimeout(function(){window.print()},300)}</script></body></html>';
    if (!openHtml(html)) {
      await saveFile(utf8.encode(html), '點餐QR.html', 'text/html');
      if (mounted) showMessage(context, '已經存成「點餐QR.html」，打開後列印');
    }
  }

  String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}
