import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/assistant.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/store_docs.dart';
import '../services/clock.dart';
import '../data/gmail_link.dart';
import '../services/open_external.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'store_doc_ask_screen.dart';
import 'store_docs_screen.dart' show docKindIcon;

/// 一份文件（ops 0176）：AI 整理的重點、要提醒的日期、報價品項；看原檔、問這份、重新讀。
/// 老闆，或看得到這份的店長可以修改、刪除；其他人只能看。
class StoreDocDetailScreen extends StatefulWidget {
  const StoreDocDetailScreen(
      {super.key, required this.membership, required this.docId});
  final Membership membership;
  final String docId;
  @override
  State<StoreDocDetailScreen> createState() => _StoreDocDetailScreenState();
}

class _StoreDocDetailScreenState extends State<StoreDocDetailScreen> {
  StoreDoc? _doc;
  List<DocDate> _dates = const [];
  List<DocQuoteItem> _items = const [];
  String? _url; // 原檔的暫時網址（先拿好，點了直接開：iPhone 擋非點擊當下開的視窗）
  DateTime? _urlAt; // 網址 10 分鐘有效：8 分鐘就換新的（Codex P2）
  Timer? _urlTimer;
  String? _error;
  bool _gone = false;
  bool _busy = false;
  bool _started = false;
  Timer? _poll;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;
  bool get _canEdit => widget.membership.isManager;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _urlTimer?.cancel();
    super.dispose();
  }

  bool get _urlFresh => _url != null && _urlAt != null && DateTime.now().difference(_urlAt!) < const Duration(minutes: 9);

  void _refreshUrl(String path) {
    _repo.storeDocUrl(path).then((u) {
      if (mounted) {
        setState(() {
          _url = u;
          _urlAt = DateTime.now();
        });
      }
    }, onError: (_) {});
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait([
        _repo.storeDocs(_store),
        _repo.storeDocDates(_store),
        _repo.storeDocQuoteItems(_store)
      ]);
      final doc = (r[0] as List<StoreDoc>)
          .where((d) => d.id == widget.docId)
          .firstOrNull;
      if (!mounted) return;
      if (doc == null) {
        setState(() => _gone = true);
        return;
      }
      setState(() {
        _doc = doc;
        _dates = [
          for (final x in r[1] as List<DocDate>)
            if (x.docId == doc.id) x
        ]..sort((a, b) => a.dueDate.compareTo(b.dueDate));
        _items = [
          for (final x in r[2] as List<DocQuoteItem>)
            if (x.docId == doc.id) x
        ];
        _error = null;
      });
      if (_url == null || _urlAt == null || DateTime.now().difference(_urlAt!) > const Duration(minutes: 8)) {
        _refreshUrl(doc.storagePath);
      }
      _urlTimer ??= Timer.periodic(const Duration(minutes: 8), (_) {
        final d = _doc;
        if (d != null) _refreshUrl(d.storagePath);
      });
      _poll?.cancel();
      if (doc.reading && !doc.stalled()) _poll = Timer(const Duration(seconds: 4), _load);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  Future<void> _run(Future<void> Function() job, {String? ok}) async {
    setState(() => _busy = true);
    try {
      await job();
      if (ok != null && mounted) showMessage(context, ok);
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openFile() {
    final d = _doc!;
    if (!_urlFresh) {
      showMessage(context, '檔案還在準備，請再點一次');
      _refreshUrl(d.storagePath);
      return;
    }
    if (d.isImage) {
      showDialog<void>(
        context: context,
        builder: (c) => Dialog(
          insetPadding: const EdgeInsets.all(8),
          child: InteractiveViewer(
            maxScale: 6,
            child: Image.network(_url!,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Padding(
                    padding: EdgeInsets.all(24), child: Text('照片載入失敗，請再試一次'))),
          ),
        ),
      );
      return;
    }
    openExternal(_url!);
  }

  Future<void> _reread() async {
    setState(() => _busy = true);
    final err = await _repo.readStoreDoc(widget.docId);
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      showMessage(context, err, error: true);
    } else {
      showMessage(context, 'AI 重新讀取中');
    }
    _load();
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('刪除這份文件？'),
        content: Text('「${_doc!.title}」和它的提醒日期、報價品項都會刪掉，刪了找不回來。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.bad),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('刪除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _repo.deleteStoreDoc(widget.docId);
      if (!mounted) return;
      Navigator.of(context).pop();
      showMessage(context, '刪掉了');
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, friendlyError(e), error: true);
      }
    }
  }

  Future<void> _editInfo() async {
    final patch = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (_) => _InfoEditor(
          doc: _doc!, isOwner: widget.membership.role == Role.owner),
    );
    if (patch == null || patch.isEmpty) return;
    await _run(() => _repo.updateStoreDoc(widget.docId, patch), ok: '存好了');
  }

  Future<void> _editDate([DocDate? old]) async {
    final r = await showDialog<_DateResult>(
        context: context,
        builder: (_) => _DateEditor(docId: widget.docId, old: old));
    if (r == null) return;
    // 用 id 比對（背景重新讀取會換成新的物件，Codex P2）
    final next = [
      for (final x in _dates)
        if (old == null || !_sameDate(x, old)) x,
      if (r.date != null) r.date!,
    ];
    await _run(() => _repo.saveStoreDocDates(widget.docId, next),
        ok: r.date == null ? '刪掉了' : '存好了');
  }

  static bool _sameDate(DocDate a, DocDate b) =>
      a.id != null && b.id != null ? a.id == b.id : identical(a, b) || (a.label == b.label && a.dueDate == b.dueDate);

  Future<void> _toggleDone(DocDate x) => _run(() =>
      _repo.saveStoreDocDates(widget.docId, [for (final y in _dates) _sameDate(y, x) ? y.copyWith(done: !x.done) : y]));

  Future<void> _editItems() async {
    final items = await showModalBottomSheet<List<DocQuoteItem>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (_) => _ItemsEditor(docId: widget.docId, items: _items),
    );
    if (items == null) return;
    await _run(() => _repo.saveStoreDocItems(widget.docId, items), ok: '存好了');
  }

  @override
  Widget build(BuildContext context) {
    final d = _doc;
    return Scaffold(
      appBar: AppBar(
        title: Text(d?.kindLabel ?? '文件'),
        actions: [
          if (d != null && _canEdit)
            PopupMenuButton<String>(
              tooltip: '更多',
              enabled: !_busy,
              onSelected: (v) {
                if (v == 'edit') _editInfo();
                if (v == 'read') _reread();
                if (v == 'del') _delete();
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                    value: 'edit',
                    child: ListTile(
                        leading: Icon(Icons.edit_outlined),
                        title: Text('修改資料'))),
                const PopupMenuItem(
                    value: 'read',
                    child: ListTile(
                        leading: Icon(Icons.refresh), title: Text('讓 AI 重新讀'))),
                PopupMenuItem(
                    value: 'del',
                    child: ListTile(
                        leading:
                            Icon(Icons.delete_outline, color: AppColors.bad),
                        title: Text('刪除',
                            style: TextStyle(color: AppColors.bad)))),
              ],
            ),
        ],
      ),
      body: _gone
          ? const Center(child: Text('這份文件已經刪掉，或你看不到'))
          : _error != null && d == null
              ? ErrorView(message: _error!, onRetry: _load)
              : d == null
                  ? const Center(child: CircularProgressIndicator())
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                        children: [
                          _header(d),
                          const SizedBox(height: 16),
                          if (d.isStatement)
                            _statementButtons(d)
                          else
                          Row(children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _openFile,
                                icon: Icon(
                                    d.isImage
                                        ? Icons.image_outlined
                                        : Icons.open_in_new,
                                    size: 18),
                                label: Text(d.isImage ? '看照片' : '看原檔'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                        builder: (_) => StoreDocAskScreen(
                                            membership: widget.membership,
                                            aboutDoc: d,
                                            // 公版的正職、兼職的小掌櫃只教 App 怎麼用（ops 0286）：問文件照舊走問資料
                                            assistant: canUseAssistant(
                                                    widget.membership) &&
                                                !supportHelpOnly(
                                                    widget.membership)))),
                                icon: const Icon(Icons.mic_none, size: 18),
                                label: const Text('問這份'),
                              ),
                            ),
                          ]),
                          const SizedBox(height: 16),
                          if (d.reading && !d.stalled())
                            _banner(Icons.auto_awesome, 'AI 正在讀這份文件，大約一分鐘',
                                AppColors.primary,
                                spinner: true),
                          if (d.stalled())
                            _banner(Icons.schedule, 'AI 還沒開始讀這份（可能今天讀文件的次數用完了）',
                                AppColors.warn,
                                action: _canEdit
                                    ? TextButton(
                                        key: const Key('doc-reread-stalled'),
                                        onPressed: _busy ? null : _reread,
                                        child: const Text('重新讀'))
                                    : null),
                          if (d.failed)
                            _banner(Icons.error_outline, d.error ?? 'AI 讀不出來',
                                AppColors.bad,
                                action: _canEdit
                                    ? TextButton(
                                        onPressed: _busy ? null : _reread,
                                        child: const Text('重新讀'))
                                    : null),
                          if (d.summary != null || d.keyPoints.isNotEmpty) ...[
                            _Title('AI 整理的重點',
                                action: _canEdit ? _editInfo : null),
                            SectionCard(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (d.summary != null)
                                      SelectableText(d.summary!,
                                          style: const TextStyle(
                                              fontSize: AppType.body,
                                              height: 1.6)),
                                    if (d.summary != null &&
                                        d.keyPoints.isNotEmpty)
                                      const SizedBox(height: 10),
                                    for (final p in d.keyPoints)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 3),
                                        child: Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                    top: 8, right: 10),
                                                child: Container(
                                                    width: 5,
                                                    height: 5,
                                                    decoration: BoxDecoration(
                                                        color:
                                                            AppColors.primary,
                                                        shape:
                                                            BoxShape.circle)),
                                              ),
                                              Expanded(
                                                  child: SelectableText(p,
                                                      style: const TextStyle(
                                                          fontSize:
                                                              AppType.body,
                                                          height: 1.5))),
                                            ]),
                                      ),
                                  ]),
                            ),
                            const SizedBox(height: 20),
                          ],
                          if (d.isStatement) ...[
                            const _Title('來源'),
                            _statementSource(d),
                          ] else ...[
                          _Title('提醒日期',
                              action: _canEdit ? () => _editDate() : null,
                              actionIcon: Icons.add),
                          SectionCard(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: _dates.isEmpty
                                ? Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Text(
                                        _canEdit
                                            ? '還沒有要提醒的日期，點右上 + 新增'
                                            : '沒有要提醒的日期',
                                        style: TextStyle(
                                            color: AppColors.muted,
                                            fontSize: AppType.small)),
                                  )
                                : Column(children: [
                                    for (final (i, x) in _dates.indexed) ...[
                                      if (i > 0)
                                        Divider(
                                            height: 1,
                                            color: AppColors.line,
                                            indent: 16,
                                            endIndent: 16),
                                      _dateRow(x),
                                    ],
                                  ]),
                          ),
                          ],
                          if (_items.isNotEmpty || d.kind == 'quote') ...[
                            const SizedBox(height: 20),
                            _Title('報價品項',
                                trailing: _items.isEmpty
                                    ? null
                                    : '${_items.length} 項',
                                action: _canEdit ? _editItems : null),
                            SectionCard(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: _items.isEmpty
                                  ? Padding(
                                      padding: const EdgeInsets.all(16),
                                      child: Text('沒有讀到品項',
                                          style: TextStyle(
                                              color: AppColors.muted,
                                              fontSize: AppType.small)),
                                    )
                                  : Column(children: [
                                      for (final (i, it) in _items.indexed) ...[
                                        if (i > 0)
                                          Divider(
                                              height: 1,
                                              color: AppColors.line,
                                              indent: 16,
                                              endIndent: 16),
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 16, vertical: 10),
                                          child: Row(children: [
                                            Expanded(
                                              child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(it.itemName,
                                                        style: const TextStyle(
                                                            fontSize:
                                                                AppType.body)),
                                                    if (it.note != null)
                                                      Text(it.note!,
                                                          style: TextStyle(
                                                              color: AppColors
                                                                  .muted,
                                                              fontSize: AppType
                                                                  .caption)),
                                                  ]),
                                            ),
                                            const SizedBox(width: 12),
                                            Text(
                                              it.unitPrice == null
                                                  ? '—'
                                                  : '${NumberFormat('#,##0.##').format(it.unitPrice)}${it.unit == null ? '' : ' / ${it.unit}'}',
                                              style: const TextStyle(
                                                  fontSize: AppType.body,
                                                  fontWeight: AppFont.figure),
                                            ),
                                          ]),
                                        ),
                                      ],
                                    ]),
                            ),
                          ],
                        ],
                      ),
                    ),
    );
  }

  Widget _header(StoreDoc d) {
    final meta = [
      d.visibilityLabel,
      if (d.pageCount != null && d.pageCount! > 1) '${d.pageCount} 頁',
      if (d.bytes != null) fileSizeText(d.bytes),
      d.fromEmail
          ? '${DateFormat('yyyy/M/d').format(d.createdAt)} 收到（信件）'
          : '${DateFormat('yyyy/M/d').format(d.createdAt)} 上傳${d.source == 'line' ? '（LINE）' : ''}',
    ].join('・');
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
            color: AppColors.cardHigh,
            borderRadius: BorderRadius.circular(AppRadius.md)),
        child: Icon(docKindIcon(d.kind), color: AppColors.primary),
      ),
      const SizedBox(width: 14),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(d.title,
              style: const TextStyle(
                  fontSize: AppType.heading,
                  fontWeight: AppFont.heading,
                  height: 1.3)),
          const SizedBox(height: 4),
          if (d.vendorName != null || d.validUntil != null)
            Text(
              [
                if (d.vendorName != null) d.vendorName!,
                if (d.validUntil != null)
                  '有效到 ${DateFormat('yyyy/M/d').format(d.validUntil!)}',
              ].join('・'),
              style: TextStyle(color: AppColors.text, fontSize: AppType.small),
            ),
          Text(meta,
              style:
                  TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
        ]),
      ),
    ]);
  }

  // 對帳單（ops 0249）：看原檔、回到原信件。AI 沒讀過對帳單，「問這份」問不出東西，所以不放
  Widget _statementButtons(StoreDoc d) {
    final link = d.mailLink;
    final file = FilledButton.icon(
        onPressed: _openFile,
        icon: const Icon(Icons.open_in_new, size: 18),
        label: const Text('看原檔'));
    if (link == null) return SizedBox(width: double.infinity, child: file);
    return Row(children: [
      Expanded(child: file),
      const SizedBox(width: 12),
      Expanded(
        child: OutlinedButton.icon(
            onPressed: () => openExternal(gmailOpenUrl(link)),
            icon: const Icon(Icons.mail_outline, size: 18),
            label: const Text('原信件')),
      ),
    ]);
  }

  Widget _statementSource(StoreDoc d) => SectionCard(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(d.fromEmail ? Icons.mark_email_read_outlined : Icons.upload_file,
              size: 20, color: AppColors.muted),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              d.fromEmail
                  ? '${statementMonthText(d)}的對帳單，${DateFormat('M/d').format(d.createdAt)} 從信箱自動存進來。之後每個月收到新的也會自動存。'
                  : '${statementMonthText(d)}的對帳單。',
              style: TextStyle(
                  color: AppColors.text, fontSize: AppType.small, height: 1.6),
            ),
          ),
        ]),
      );

  Widget _banner(IconData icon, String text, Color color,
          {bool spinner = false, Widget? action}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: color.withValues(alpha: 0.35)),
          ),
          child: Row(children: [
            spinner
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child:
                        CircularProgressIndicator(strokeWidth: 2, color: color))
                : Icon(icon, size: 18, color: color),
            const SizedBox(width: 10),
            Expanded(
                child: Text(text,
                    style: TextStyle(color: color, fontSize: AppType.small))),
            if (action != null) action,
          ]),
        ),
      );

  Widget _dateRow(DocDate x) {
    final left = x.daysLeft(taipeiNow());
    final color = x.done
        ? AppColors.muted
        : left < 0
            ? AppColors.bad
            : left <= 14
                ? AppColors.warn
                : AppColors.primary;
    return InkWell(
      onTap: _canEdit ? () => _editDate(x) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
        child: Row(children: [
          Checkbox(
            value: x.done,
            onChanged: _canEdit && !_busy ? (_) => _toggleDone(x) : null,
          ),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(x.label,
                  style: TextStyle(
                      fontSize: AppType.body,
                      decoration: x.done ? TextDecoration.lineThrough : null,
                      color: x.done ? AppColors.muted : null)),
              Text(
                  '${DateFormat('yyyy/M/d').format(x.dueDate)}・提前 ${x.remindDays} 天提醒',
                  style: TextStyle(
                      color: AppColors.muted, fontSize: AppType.caption)),
            ]),
          ),
          Text(x.done ? '已完成' : daysLeftText(left),
              style: TextStyle(
                  color: color,
                  fontSize: AppType.small,
                  fontWeight: AppFont.label)),
        ]),
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text,
      {this.action, this.actionIcon = Icons.edit_outlined, this.trailing});
  final String text;
  final VoidCallback? action;
  final IconData actionIcon;
  final String? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 0, 6),
        child: Row(children: [
          Text(text,
              style: const TextStyle(
                  fontSize: AppType.title, fontWeight: AppFont.heading)),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            Text(trailing!,
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ],
          const Spacer(),
          if (action != null)
            IconButton(
                onPressed: action,
                icon: Icon(actionIcon, size: 20),
                tooltip: '修改'),
        ]),
      );
}

/// 修改：名稱、種類、誰看得到、對象、有效期限、摘要、重點
class _InfoEditor extends StatefulWidget {
  const _InfoEditor({required this.doc, required this.isOwner});
  final StoreDoc doc;
  final bool isOwner;
  @override
  State<_InfoEditor> createState() => _InfoEditorState();
}

class _InfoEditorState extends State<_InfoEditor> {
  late final _title = TextEditingController(text: widget.doc.title);
  late final _vendor = TextEditingController(text: widget.doc.vendorName ?? '');
  late final _summary = TextEditingController(text: widget.doc.summary ?? '');
  late final _points =
      TextEditingController(text: widget.doc.keyPoints.join('\n'));
  late String _kind = widget.doc.kind;
  late String _vis = widget.doc.visibility;
  late DateTime? _until = widget.doc.validUntil;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _vendor.dispose();
    _summary.dispose();
    _points.dispose();
    super.dispose();
  }

  void _save() {
    final d = widget.doc;
    if (_title.text.trim().isEmpty) {
      setState(() => _error = '名稱不能空白');
      return;
    }
    final points = [
      for (final l in _points.text.split('\n'))
        if (l.trim().isNotEmpty) l.trim()
    ];
    final patch = <String, dynamic>{
      if (_title.text.trim() != d.title) 'title': _title.text.trim(),
      if (_kind != d.kind) 'kind': _kind,
      if (_vis != d.visibility) 'visibility': _vis,
      if (_vendor.text.trim() != (d.vendorName ?? ''))
        'vendor_name': _vendor.text.trim(),
      if (_summary.text.trim() != (d.summary ?? ''))
        'summary': _summary.text.trim(),
      if (points.join('\n') != d.keyPoints.join('\n')) 'key_points': points,
      if (_until != d.validUntil)
        'valid_until':
            _until == null ? '' : DateFormat('yyyy-MM-dd').format(_until!),
    };
    Navigator.of(context).pop(patch);
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 16 + pad),
        child: SingleChildScrollView(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('修改資料',
                    style: TextStyle(
                        fontSize: AppType.heading,
                        fontWeight: AppFont.heading)),
                const SizedBox(height: 16),
                TextField(
                    controller: _title,
                    maxLength: 80,
                    decoration: const InputDecoration(
                        labelText: '名稱', counterText: '')),
                const SizedBox(height: 12),
                Text('種類',
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.small)),
                Wrap(spacing: 8, children: [
                  for (final k in [
                    ...docKinds,
                    if (widget.doc.kind == 'statement') 'statement'
                  ])
                    SelectChip(
                        label: Text(docKindLabel[k]!),
                        selected: _kind == k,
                        onSelected: (_) => setState(() => _kind = k)),
                ]),
                const SizedBox(height: 8),
                Text('誰看得到',
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.small)),
                Wrap(spacing: 8, children: [
                  for (final v in docVisibilities)
                    SelectChip(
                      label: Text(docVisibilityLabel[v]!),
                      selected: _vis == v,
                      onSelected: v == 'owner' && !widget.isOwner
                          ? null
                          : (_) => setState(() => _vis = v),
                    ),
                ]),
                const SizedBox(height: 12),
                TextField(
                    controller: _vendor,
                    maxLength: 60,
                    decoration: const InputDecoration(
                        labelText: '對象（廠商、房東、保險公司…）', counterText: '')),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                    child: Text(
                        _until == null
                            ? '沒有有效期限'
                            : '有效到 ${DateFormat('yyyy/M/d').format(_until!)}',
                        style: const TextStyle(fontSize: AppType.body)),
                  ),
                  TextButton(
                    onPressed: () async {
                      final now = taipeiNow();
                      final p = await showDatePicker(
                        context: context,
                        initialDate: _until ?? now,
                        firstDate: DateTime(now.year - 5),
                        lastDate: DateTime(now.year + 20),
                      );
                      if (p != null) setState(() => _until = p);
                    },
                    child: const Text('選日期'),
                  ),
                  if (_until != null)
                    TextButton(
                        onPressed: () => setState(() => _until = null),
                        child: const Text('清除')),
                ]),
                const SizedBox(height: 8),
                TextField(
                    controller: _summary,
                    maxLines: 3,
                    maxLength: 1500,
                    decoration: const InputDecoration(
                        labelText: '摘要', counterText: '')),
                const SizedBox(height: 12),
                TextField(
                    controller: _points,
                    maxLines: 6,
                    decoration: const InputDecoration(labelText: '重點（一行一條）')),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!,
                      style: TextStyle(
                          color: AppColors.bad, fontSize: AppType.small)),
                ],
                const SizedBox(height: 16),
                SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                        onPressed: _save, child: const Text('存檔'))),
              ]),
        ),
      ),
    );
  }
}

class _DateResult {
  _DateResult(this.date);
  final DocDate? date; // null＝刪掉
}

class _DateEditor extends StatefulWidget {
  const _DateEditor({required this.docId, this.old});
  final String docId;
  final DocDate? old;
  @override
  State<_DateEditor> createState() => _DateEditorState();
}

class _DateEditorState extends State<_DateEditor> {
  late final _label = TextEditingController(text: widget.old?.label ?? '');
  late DateTime? _due = widget.old?.dueDate;
  late int _days = widget.old?.remindDays ?? 30;
  String? _error;

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  void _ok() {
    if (_label.text.trim().isEmpty) {
      setState(() => _error = '寫一下要提醒什麼，例如「續約通知期限」');
      return;
    }
    if (_due == null) {
      setState(() => _error = '選一個日期');
      return;
    }
    Navigator.of(context).pop(_DateResult(DocDate(
        docId: widget.docId,
        label: _label.text.trim(),
        dueDate: _due!,
        remindDays: _days,
        done: widget.old?.done ?? false,
        source: widget.old?.source ?? 'manual')));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.old == null ? '新增提醒日期' : '修改提醒日期'),
        content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                  controller: _label,
                  maxLength: 40,
                  autofocus: widget.old == null,
                  decoration: const InputDecoration(
                      labelText: '要提醒什麼',
                      hintText: '續約通知期限、保固到期…',
                      counterText: '')),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  final now = taipeiNow();
                  final p = await showDatePicker(
                      context: context,
                      initialDate: _due ?? now,
                      firstDate: DateTime(now.year - 2),
                      lastDate: DateTime(now.year + 20));
                  if (p != null) setState(() => _due = p);
                },
                icon: const Icon(Icons.event, size: 18),
                label: Text(_due == null
                    ? '選日期'
                    : DateFormat('yyyy/M/d').format(_due!)),
              ),
              const SizedBox(height: 12),
              Text('提前幾天提醒',
                  style: TextStyle(
                      color: AppColors.muted, fontSize: AppType.small)),
              Wrap(spacing: 8, children: [
                for (final n in const [3, 7, 14, 30, 60, 90])
                  SelectChip(
                      label: Text('$n 天'),
                      selected: _days == n,
                      onSelected: (_) => setState(() => _days = n)),
              ]),
              if (_error != null)
                Text(_error!,
                    style: TextStyle(
                        color: AppColors.bad, fontSize: AppType.small)),
            ]),
        actions: [
          if (widget.old != null)
            TextButton(
              onPressed: () => Navigator.of(context).pop(_DateResult(null)),
              child: Text('刪除', style: TextStyle(color: AppColors.bad)),
            ),
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消')),
          FilledButton(onPressed: _ok, child: const Text('存檔')),
        ],
      );
}

/// 報價品項：一行一個（品名、單位、單價），可以新增、刪除
class _ItemsEditor extends StatefulWidget {
  const _ItemsEditor({required this.docId, required this.items});
  final String docId;
  final List<DocQuoteItem> items;
  @override
  State<_ItemsEditor> createState() => _ItemsEditorState();
}

class _ItemRow {
  _ItemRow(DocQuoteItem? it)
      : name = TextEditingController(text: it?.itemName ?? ''),
        unit = TextEditingController(text: it?.unit ?? ''),
        price = TextEditingController(
            text: it?.unitPrice == null
                ? ''
                : NumberFormat('0.##').format(it!.unitPrice)),
        note = it?.note;
  final TextEditingController name, unit, price;
  final String? note;
  void dispose() {
    name.dispose();
    unit.dispose();
    price.dispose();
  }
}

class _ItemsEditorState extends State<_ItemsEditor> {
  late final List<_ItemRow> _rows = [
    for (final it in widget.items) _ItemRow(it)
  ];
  String? _error;

  @override
  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  void _save() {
    final out = <DocQuoteItem>[];
    for (final r in _rows) {
      final n = r.name.text.trim();
      if (n.isEmpty) continue;
      final p = r.price.text.trim().replaceAll(',', '');
      final v = p.isEmpty ? null : double.tryParse(p);
      if (p.isNotEmpty && (v == null || v < 0)) {
        setState(() => _error = '「$n」的單價不是數字');
        return;
      }
      out.add(DocQuoteItem(
          docId: widget.docId,
          itemName: n,
          unit: r.unit.text.trim().isEmpty ? null : r.unit.text.trim(),
          unitPrice: v,
          note: r.note));
    }
    Navigator.of(context).pop(out);
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 20, 16, 16 + pad),
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('報價品項',
                  style: TextStyle(
                      fontSize: AppType.heading, fontWeight: AppFont.heading)),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final (i, r) in _rows.indexed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(children: [
                        Expanded(
                            flex: 5,
                            child: TextField(
                                controller: r.name,
                                decoration: const InputDecoration(
                                    labelText: '品名', isDense: true))),
                        const SizedBox(width: 6),
                        Expanded(
                            flex: 2,
                            child: TextField(
                                controller: r.unit,
                                decoration: const InputDecoration(
                                    labelText: '單位', isDense: true))),
                        const SizedBox(width: 6),
                        Expanded(
                          flex: 3,
                          child: TextField(
                              controller: r.price,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              decoration: const InputDecoration(
                                  labelText: '單價', isDense: true)),
                        ),
                        IconButton(
                          tooltip: '刪除這一項',
                          onPressed: () =>
                              setState(() => _rows.removeAt(i).dispose()),
                          icon: Icon(Icons.close,
                              color: AppColors.muted, size: 20),
                        ),
                      ]),
                    ),
                  TextButton.icon(
                    onPressed: () => setState(() => _rows.add(_ItemRow(null))),
                    icon: const Icon(Icons.add),
                    label: const Text('新增一項'),
                  ),
                ]),
              ),
              if (_error != null)
                Text(_error!,
                    style: TextStyle(
                        color: AppColors.bad, fontSize: AppType.small)),
              const SizedBox(height: 8),
              SizedBox(
                  width: double.infinity,
                  child:
                      FilledButton(onPressed: _save, child: const Text('存檔'))),
            ]),
      ),
    );
  }
}
