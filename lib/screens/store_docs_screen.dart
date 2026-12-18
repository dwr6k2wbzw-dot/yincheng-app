import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/store_docs.dart';
import '../services/clock.dart';
import '../services/file_pick.dart';
import '../services/slip_scan.dart' show pickSlipImage, dataUrlBytes;
import '../theme.dart';
import '../widgets/common.dart';
import 'store_doc_compare_screen.dart';
import 'store_doc_detail_screen.dart';
import '../widgets/read_only.dart';

IconData docKindIcon(String kind) => switch (kind) {
      'contract' => Icons.handshake_outlined,
      'quote' => Icons.request_quote_outlined,
      'warranty' => Icons.verified_outlined,
      'insurance' => Icons.shield_outlined,
      'license' => Icons.badge_outlined,
      'statement' => Icons.receipt_long_outlined,
      _ => Icons.description_outlined,
    };

/// 資料庫（ops 0176，老闆 2026-11-30）：店裡的合約、報價單、保固、保險、證照。
/// 上傳後 AI 讀出重點、到期日、報價品項；可以用問的（打字或說話）、比價、到期前提醒。
/// 看得到哪些文件由資料庫決定（每份文件設誰看得到）；上傳、修改只有老闆、店長。
class StoreDocsScreen extends StatefulWidget {
  const StoreDocsScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<StoreDocsScreen> createState() => _StoreDocsScreenState();
}

class _StoreDocsScreenState extends State<StoreDocsScreen> {
  List<StoreDoc>? _docs;
  List<DocDate> _dates = const [];
  List<DocQuoteItem> _items = const [];
  String? _error;
  String _kind = '';
  bool _started = false;
  Timer? _poll;
  DateTime? _pollUntil;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;
  bool get _canUpload => widget.membership.isManager;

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
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait([
        _repo.storeDocs(_store),
        _repo.storeDocDates(_store),
        _repo.storeDocQuoteItems(_store)
      ]);
      if (!mounted) return;
      setState(() {
        _docs = r[0] as List<StoreDoc>;
        _dates = r[1] as List<DocDate>;
        _items = r[2] as List<DocQuoteItem>;
        _error = null;
      });
      _schedulePoll();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = friendlyError(e));
    }
  }

  // AI 讀取中的文件：每 4 秒看一次，最多看 3 分鐘
  void _schedulePoll() {
    _poll?.cancel();
    if (!(_docs ?? const []).any((d) => d.reading && !d.stalled())) return;
    _pollUntil ??= DateTime.now().add(const Duration(minutes: 3));
    if (DateTime.now().isAfter(_pollUntil!)) return;
    _poll = Timer(const Duration(seconds: 4), _load);
  }

  Future<void> _upload() async {
    final id = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (_) =>
          DocUploadSheet(repo: _repo, membership: widget.membership),
    );
    if (id == null || !mounted) return;
    _pollUntil = null;
    await _load();
  }

  Future<void> _openDoc(StoreDoc d) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          StoreDocDetailScreen(membership: widget.membership, docId: d.id),
    ));
    _pollUntil = null;
    _load();
  }

  void _compare() => Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => StoreDocCompareScreen(membership: widget.membership)));

  @override
  Widget build(BuildContext context) {
    final docs = _docs;
    final shown = docs == null
        ? const <StoreDoc>[]
        : [
            for (final d in docs)
              if (_kind.isEmpty || d.kind == _kind) d
          ];
    // 對帳單：月份新的在上面（老闆 2026-12-11）
    if (_kind == 'statement') shown.sort(compareStatements);
    final kinds = docs == null
        ? const <String>[]
        : [
            for (final k in docListKinds)
              if (docs.any((d) => d.kind == k)) k
          ];
    // 全部：每月的對帳單收成一列，點了看全部對帳單（不然一年 12 份會把合約、報價單擠下去）
    final group = _kind.isEmpty && docs != null ? statementGroup(docs) : null;
    final rows = <Widget>[];
    var groupShown = false;
    for (final d in shown) {
      if (group != null && group.count > 1 && d.isStatement) {
        if (groupShown) continue;
        groupShown = true;
        rows.add(_StatementGroupTile(
            count: group.count,
            latest: group.latest,
            onTap: () => setState(() => _kind = 'statement')));
        continue;
      }
      rows.add(d.isStatement
          ? _StatementTile(doc: d, onTap: () => _openDoc(d))
          : _DocTile(doc: d, onTap: () => _openDoc(d)));
    }
    final upcoming = docs == null
        ? const <(DocDate, StoreDoc)>[]
        : upcomingDocDates(_dates, docs, taipeiNow());
    return Scaffold(
      appBar: AppBar(
        // 公版的 ⋯ 選單叫「文件庫」（第四批驗收 2026-12-03），頁首跟著一樣；隱城／小城外照舊
        title: const Text(AppConfig.selfSignup ? '文件庫' : '資料庫'),
        actions: [
          if (_items.isNotEmpty)
            TextButton.icon(onPressed: _compare, icon: const Icon(Icons.compare_arrows, size: 20), label: const Text('比價')),
        ],
      ),
      // 一份都沒有時空白頁已經有「上傳第一份」，不要兩顆上傳（修改清單 #39）
      floatingActionButton: _canUpload && docs != null && docs.isNotEmpty
          ? ReadOnlyGate(label: '上傳', child: FloatingActionButton.extended(
              onPressed: _upload,
              icon: const Icon(Icons.upload_file),
              label: const Text('上傳')))
          : null,
      body: _error != null && docs == null
          ? ErrorView(message: _error!, onRetry: _load)
          : docs == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    children: [
                      // 問資料卡片拿掉（老闆 2026-12-01；改用標題列右上角的 AI 助理）
                      if (upcoming.isNotEmpty) ...[
                        _SectionTitle('快到期', trailing: '${upcoming.length} 件'),
                        const SizedBox(height: 8),
                        SectionCard(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Column(children: [
                            for (final (i, e) in upcoming.take(6).indexed) ...[
                              if (i > 0)
                                Divider(
                                    height: 1,
                                    color: AppColors.line,
                                    indent: 16,
                                    endIndent: 16),
                              _UpcomingRow(
                                  date: e.$1,
                                  doc: e.$2,
                                  onTap: () => _openDoc(e.$2)),
                            ],
                          ]),
                        ),
                      ],
                      if (upcoming.isNotEmpty) const SizedBox(height: 20),
                      _SectionTitle('文件',
                          trailing: docs.isEmpty ? null : '${docs.length} 份'),
                      if (kinds.length > 1) ...[
                        const SizedBox(height: 4),
                        Wrap(spacing: 8, children: [
                          SelectChip(
                              label: const Text('全部'),
                              selected: _kind.isEmpty,
                              onSelected: (_) => setState(() => _kind = '')),
                          for (final k in kinds)
                            SelectChip(
                                label: Text(docKindLabel[k]!),
                                selected: _kind == k,
                                onSelected: (_) => setState(() => _kind = k)),
                        ]),
                      ],
                      const SizedBox(height: 8),
                      if (docs.isEmpty)
                        _EmptyDocs(canUpload: _canUpload, onUpload: _upload)
                      else
                        SectionCard(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Column(children: [
                            for (final (i, row) in rows.indexed) ...[
                              if (i > 0)
                                Divider(
                                    height: 1,
                                    color: AppColors.line,
                                    indent: 64),
                              row,
                            ],
                          ]),
                        ),
                    ],
                  ),
                ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.trailing});
  final String text;
  final String? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(children: [
          Text(text,
              style: const TextStyle(
                  fontSize: AppType.title, fontWeight: AppFont.heading)),
          const Spacer(),
          if (trailing != null)
            Text(trailing!,
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ]),
      );
}

class _UpcomingRow extends StatelessWidget {
  const _UpcomingRow(
      {required this.date, required this.doc, required this.onTap});
  final DocDate date;
  final StoreDoc doc;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final left = date.daysLeft(taipeiNow());
    final color = left < 0
        ? AppColors.bad
        : left <= 14
            ? AppColors.warn
            : AppColors.primary;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(children: [
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(date.label,
                  style: const TextStyle(
                      fontSize: AppType.body, fontWeight: AppFont.label)),
              const SizedBox(height: 2),
              Text(doc.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: AppColors.muted, fontSize: AppType.small)),
            ]),
          ),
          const SizedBox(width: 12),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(dateText(date.dueDate, now: taipeiNow()),
                style: const TextStyle(fontSize: AppType.body)),
            const SizedBox(height: 2),
            Text(daysLeftText(left),
                style: TextStyle(
                    color: color,
                    fontSize: AppType.caption,
                    fontWeight: AppFont.label)),
          ]),
        ]),
      ),
    );
  }
}

class _DocTile extends StatelessWidget {
  const _DocTile({required this.doc, required this.onTap});
  final StoreDoc doc;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final meta = [
      doc.kindLabel,
      if (doc.vendorName != null) doc.vendorName!,
      doc.visibilityLabel,
    ].join('・');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
                color: AppColors.cardHigh,
                borderRadius: BorderRadius.circular(AppRadius.sm)),
            child:
                Icon(docKindIcon(doc.kind), size: 20, color: AppColors.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(doc.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: AppType.body, fontWeight: AppFont.label)),
              const SizedBox(height: 2),
              Text(meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: AppColors.muted, fontSize: AppType.small)),
            ]),
          ),
          const SizedBox(width: 8),
          if (doc.stalled())
            Text('還沒開始讀', style: TextStyle(color: AppColors.warn, fontSize: AppType.caption))
          else if (doc.reading)
            Row(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: AppColors.primary)),
              const SizedBox(width: 6),
              Text('AI 讀取中',
                  style: TextStyle(
                      color: AppColors.primary, fontSize: AppType.caption)),
            ])
          else if (doc.failed)
            Text('讀取失敗',
                style: TextStyle(
                    color: AppColors.bad,
                    fontSize: AppType.caption,
                    fontWeight: AppFont.label))
          else
            Icon(Icons.chevron_right, color: AppColors.muted),
        ]),
      ),
    );
  }
}

/// 對帳單一列：左邊月份章（11月／2026），右邊名稱、收到日（ops 0249）
class _StatementTile extends StatelessWidget {
  const _StatementTile({required this.doc, required this.onTap});
  final StoreDoc doc;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final p = doc.period ?? DateTime(doc.createdAt.year, doc.createdAt.month);
    final meta = [
      doc.fromEmail
          ? '${DateFormat('M/d').format(doc.createdAt)} 從信箱存入'
          : '${DateFormat('M/d').format(doc.createdAt)} 上傳',
      doc.visibilityLabel,
    ].join('・');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
        child: Row(children: [
          _MonthBadge(month: p.month, year: p.year),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(doc.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: AppType.body, fontWeight: AppFont.label)),
              const SizedBox(height: 2),
              Text(meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: AppColors.muted, fontSize: AppType.small)),
            ]),
          ),
          const SizedBox(width: 8),
          Icon(Icons.chevron_right, color: AppColors.muted),
        ]),
      ),
    );
  }
}

class _MonthBadge extends StatelessWidget {
  const _MonthBadge({required this.month, required this.year});
  final int month;
  final int year;
  @override
  Widget build(BuildContext context) => Container(
        width: 36,
        height: 40,
        decoration: BoxDecoration(
            color: AppColors.cardHigh,
            borderRadius: BorderRadius.circular(AppRadius.sm)),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text('$month月',
              style: TextStyle(
                  color: AppColors.primary,
                  fontSize: AppType.small,
                  fontWeight: AppFont.heading,
                  height: 1.1)),
          Text('$year',
              style: TextStyle(
                  color: AppColors.muted,
                  fontSize: AppType.caption,
                  height: 1.2,
                  fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      );
}

/// 全部清單裡的對帳單：收成一列「世代對帳單・12 份・最新 2026年11月」，點了切到對帳單
class _StatementGroupTile extends StatelessWidget {
  const _StatementGroupTile(
      {required this.count, required this.latest, required this.onTap});
  final int count;
  final StoreDoc latest;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    // 名稱去掉月份：「世代 2026年11月 對帳單」→「世代對帳單」
    final name = latest.title
        .replaceAll(RegExp(r'\s*\d{4}年\d{1,2}月\s*'), '')
        .trim();
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
                color: AppColors.cardHigh,
                borderRadius: BorderRadius.circular(AppRadius.sm)),
            child: Icon(Icons.receipt_long_outlined,
                size: 20, color: AppColors.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name.isEmpty ? '對帳單' : name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: AppType.body, fontWeight: AppFont.label)),
              const SizedBox(height: 2),
              Text('最新 ${statementMonthText(latest)}・每月自動存入',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: AppColors.muted, fontSize: AppType.small)),
            ]),
          ),
          const SizedBox(width: 8),
          Text('$count 份',
              style: TextStyle(
                  color: AppColors.primary,
                  fontSize: AppType.caption,
                  fontWeight: AppFont.label)),
          const SizedBox(width: 2),
          Icon(Icons.chevron_right, color: AppColors.muted),
        ]),
      ),
    );
  }
}

class _EmptyDocs extends StatelessWidget {
  const _EmptyDocs({required this.canUpload, required this.onUpload});
  final bool canUpload;
  final VoidCallback onUpload;
  @override
  Widget build(BuildContext context) => SectionCard(
        padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
        child: Column(children: [
          Icon(Icons.folder_open_outlined, size: 36, color: AppColors.muted),
          const SizedBox(height: 12),
          const Text('把店裡的文件放進來',
              style: TextStyle(
                  fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 6),
          Text(
            canUpload
                ? '合約、廠商報價單、保固卡、保險單都可以。AI 會讀出重點和到期日，之後用問的就找得到。'
                : '老闆或店長上傳文件後，這裡就看得到，也可以用問的找資料。',
            textAlign: TextAlign.center,
            style: TextStyle(
                color: AppColors.muted, fontSize: AppType.small, height: 1.5),
          ),
          if (canUpload) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
                onPressed: onUpload,
                icon: const Icon(Icons.upload_file),
                label: const Text('上傳第一份')),
          ],
        ]),
      );
}

/// 上傳：拍照或選檔案 → 名稱（可不填）→ 種類 → 誰看得到 → 上傳並讓 AI 讀。回傳文件 id。
class DocUploadSheet extends StatefulWidget {
  const DocUploadSheet(
      {super.key, required this.repo, required this.membership});
  final Repository repo;
  final Membership membership;
  @override
  State<DocUploadSheet> createState() => _DocUploadSheetState();
}

class _DocUploadSheetState extends State<DocUploadSheet> {
  String? _fileName;
  Uint8List? _bytes;
  final _title = TextEditingController();
  String _kind = 'quote';
  late String _vis;
  bool _visTouched = false;
  bool _busy = false;
  String? _error;

  bool get _isOwner => widget.membership.role == Role.owner;

  @override
  void initState() {
    super.initState();
    _vis = defaultDocVisibility(_kind, isOwner: _isOwner);
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _photo() async {
    setState(() => _error = null);
    try {
      final url = await pickSlipImage();
      if (url == null || !mounted) return;
      setState(() {
        _bytes = dataUrlBytes(url);
        _fileName = '照片 ${DateFormat('M-d HHmm').format(DateTime.now())}.jpg';
      });
    } catch (e) {
      if (mounted)
        setState(() => _error =
            e.toString().replaceFirst(RegExp(r'^(Exception|Error): '), ''));
    }
  }

  Future<void> _file() async {
    setState(() => _error = null);
    try {
      final f = await pickFile(docPickAccept, maxMb: 20);
      if (f == null || !mounted) return;
      if (docExtOf(f.name) == null) {
        setState(
            () => _error = '這種檔案不能上傳；可以傳 PDF、照片（JPEG、PNG）、Excel、Word、CSV、文字檔');
        return;
      }
      setState(() {
        _bytes = f.bytes;
        _fileName = f.name;
      });
    } catch (e) {
      if (mounted)
        setState(() => _error =
            e.toString().replaceFirst(RegExp(r'^(Exception|Error): '), ''));
    }
  }

  Future<void> _submit() async {
    if (_bytes == null || _fileName == null) {
      setState(() => _error = '先拍照或選一個檔案');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final (id, readError) = await widget.repo.uploadStoreDoc(
          widget.membership.storeId,
          fileName: _fileName!,
          bytes: _bytes!,
          title: _title.text.trim(),
          kind: _kind,
          visibility: _vis);
      if (!mounted) return;
      Navigator.of(context).pop(id);
      showMessage(context,
          readError == null ? '上傳好了，AI 正在讀重點（大約一分鐘）' : '上傳好了，但 $readError',
          error: readError != null);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is DocAskError ? e.message : friendlyError(e);
      });
    }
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
                const Text('上傳文件',
                    style: TextStyle(
                        fontSize: AppType.heading,
                        fontWeight: AppFont.heading)),
                const SizedBox(height: 4),
                Text('AI 會讀出重點、到期日和報價品項',
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.small)),
                const SizedBox(height: 16),
                if (_fileName == null)
                  Row(children: [
                    Expanded(
                        child: _PickButton(
                            icon: Icons.photo_camera_outlined,
                            label: '拍照',
                            onTap: _busy ? null : _photo)),
                    const SizedBox(width: 12),
                    Expanded(
                        child: _PickButton(
                            icon: Icons.attach_file,
                            label: '選檔案',
                            sub: 'PDF、Excel、Word',
                            onTap: _busy ? null : _file)),
                  ])
                else
                  Container(
                    padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                    decoration: BoxDecoration(
                      color: AppColors.cardHigh,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Row(children: [
                      Icon(Icons.insert_drive_file_outlined,
                          color: AppColors.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_fileName!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style:
                                      const TextStyle(fontSize: AppType.body)),
                              Text(fileSizeText(_bytes?.length),
                                  style: TextStyle(
                                      color: AppColors.muted,
                                      fontSize: AppType.caption)),
                            ]),
                      ),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                  _fileName = null;
                                  _bytes = null;
                                }),
                        child: const Text('換一個'),
                      ),
                    ]),
                  ),
                const SizedBox(height: 16),
                TextField(
                  controller: _title,
                  enabled: !_busy,
                  maxLength: 80,
                  decoration: const InputDecoration(
                      labelText: '名稱（可以不填）',
                      hintText: '不填的話 AI 幫你取',
                      counterText: ''),
                ),
                const SizedBox(height: 16),
                Text('種類',
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.small)),
                Wrap(spacing: 8, children: [
                  for (final k in docKinds)
                    SelectChip(
                      label: Text(docKindLabel[k]!),
                      selected: _kind == k,
                      onSelected: _busy
                          ? null
                          : (_) => setState(() {
                                _kind = k;
                                if (!_visTouched)
                                  _vis = defaultDocVisibility(k,
                                      isOwner: _isOwner);
                              }),
                    ),
                ]),
                const SizedBox(height: 12),
                Text('誰看得到',
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.small)),
                Wrap(spacing: 8, children: [
                  for (final v in docVisibilities)
                    SelectChip(
                      label: Text(docVisibilityLabel[v]!),
                      selected: _vis == v,
                      tooltip:
                          v == 'owner' && !_isOwner ? '店長不能選（選了你自己也看不到）' : null,
                      onSelected: _busy || (v == 'owner' && !_isOwner)
                          ? null
                          : (_) => setState(() {
                                _vis = v;
                                _visTouched = true;
                              }),
                    ),
                ]),
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(docVisibilityHint[_vis]!,
                      style: TextStyle(
                          color: AppColors.muted, fontSize: AppType.caption)),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!,
                      style: TextStyle(
                          color: AppColors.bad, fontSize: AppType.small)),
                ],
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _submit,
                    icon: _busy
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: AppColors.onPrimary))
                        : const Icon(Icons.auto_awesome),
                    label: Text(_busy ? '上傳中…' : '上傳並讓 AI 讀'),
                  ),
                ),
              ]),
        ),
      ),
    );
  }
}

class _PickButton extends StatelessWidget {
  const _PickButton(
      {required this.icon, required this.label, this.sub, this.onTap});
  final IconData icon;
  final String label;
  final String? sub;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.cardHigh,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Column(children: [
              Icon(icon, color: AppColors.primary, size: 28),
              const SizedBox(height: 6),
              Text(label,
                  style: const TextStyle(
                      fontSize: AppType.body, fontWeight: AppFont.label)),
              if (sub != null)
                Text(sub!,
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.caption)),
            ]),
          ),
        ),
      );
}
