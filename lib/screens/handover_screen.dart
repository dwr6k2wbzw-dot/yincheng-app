import 'dart:async';
import '../data/store_features.dart';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/models.dart';
import '../data/polling.dart';
import '../data/repository.dart';
import '../data/shift_marks.dart';
import '../later.dart' as later;
import '../services/clock.dart';
import '../services/slip_scan.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'line_hub_screen.dart';
import '../widgets/read_only.dart';
import '../widgets/unsaved_guard.dart';
import '../data/biz_cutoff.dart';

/// 標題列（小鈴鐺左邊）的「交接・提醒」按鈕（老闆 2026-10-14，原本是總覽最上面的卡片）。
/// 數字＝今天還沒做的提醒＋未讀交接；打開 App、回到 App、之後每 2 分鐘更新，從交接頁回來也更新。
class HandoverButton extends StatefulWidget {
  const HandoverButton({super.key, required this.membership, this.labeled = false});
  final Membership membership;
  /// 公版：圖示下面加「交接」兩個字（修改清單 #31）
  final bool labeled;
  @override
  State<HandoverButton> createState() => _HandoverButtonState();
}

class _HandoverButtonState extends State<HandoverButton> with WidgetsBindingObserver {
  final _board = StampedLoad<HandoverBoard>();
  Timer? _timer;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(minutes: 2), (_) => _refresh());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final repo = AppScope.of(context).repo, store = widget.membership.storeId;
      await _board.refresh(() => repo.handoverStamp(store), () => repo.handoverBoard(store));
      if (mounted) setState(() {}); // 內容沒變也重畫：可能過了換日時間，數字照新的一天算
    } catch (_) {
      // 沒網路時保留上一次的數字
    }
  }

  Future<void> _open() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => later.handoverScreen(membership: widget.membership)));
    if (mounted) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final me = AppScope.of(context).repo.currentUserId;
    final b = _board.value;
    final n = b == null ? 0 : b.pendingCount(bizToday()) + b.unreadCount(me);
    final icon = Badge(
      isLabelVisible: n > 0,
      // 公版（老闆 2026-12-17）：待辦是要你處理的事，用朱紅；圖示本身不變色。兩家店照舊
      backgroundColor: AppConfig.selfSignup ? AppColors.seal : AppColors.warn,
      textColor: AppConfig.selfSignup ? Colors.white : null,
      label: Text(n > 9 ? '9+' : '$n'),
      child: Icon(Icons.checklist, color: n > 0 && !AppConfig.selfSignup ? AppColors.warn : null),
    );
    // 公版：圖示下面加字（修改清單 #31）
    if (widget.labeled) {
      return LabeledIconButton(
          icon: icon, label: '交接', onPressed: _open, semanticLabel: n > 0 ? '交接・提醒，$n 件要看' : '交接・提醒');
    }
    return IconButton(tooltip: '交接・提醒', onPressed: _open, icon: icon);
  }
}

/// 交接・提醒頁：兩個分頁「交接」「提醒」
class HandoverScreen extends StatefulWidget {
  const HandoverScreen({super.key, required this.membership, this.initialTab = 0, this.embedded = false});
  final Membership membership;
  final int initialTab; // 0＝交接、1＝提醒（從小鈴鐺通知點進來）
  /// 放在主畫面分頁裡（公版兼職的「交接」分頁，老闆 2026-12-08）：不要標題、返回鍵，只留「交接／提醒」兩個分頁
  final bool embedded;
  @override
  State<HandoverScreen> createState() => _HandoverScreenState();
}

class _HandoverScreenState extends State<HandoverScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this, initialIndex: widget.initialTab);
  late Future<HandoverBoard> _future;
  HandoverBoard? _board;
  bool _started = false, _shown = true;
  bool _late = false; // 上一次的資料，是人已經切到別的分頁才回來的
  final _seen = <String>{};
  static String _seenKey(HandoverNote n) => '${n.id}#${n.revisions.length}';
  // ops 0192：這家店的重要交接真的會發到 LINE 群組嗎（三份報告 #69：沒接 LINE 也說會發）；null＝不知道
  bool? _handoverToLine;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;
  bool get _canManage => widget.membership.isManager;
  String? get _me => _repo.currentUserId;
  // 提醒：任何成員都能新增；自己建的可以改、刪，老闆／店長可管理全部（0041）
  bool _canEditReminder(WorkReminder r) => _canManage || (_me != null && r.createdBy == _me);
  bool get _hasSchedule => StoreFeatures.ofStore(widget.membership.storeId).schedule;

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown = TickerMode.valuesOf(context).enabled;
    // 資料回來時人已經切走的，切回來重讀一次：沒看到的不算讀過，看到的也才是最新的（GPT 複查 SP30-13）
    if (!_started || (_late && _shown)) {
      _started = true;
      _late = false;
      _future = _load();
    }
  }

  @override
  void dispose() {
    for (final p in [..._leaving.values]) {
      if (p.timer.isActive) {
        p.timer.cancel();
        p.go().ignore();
      }
    }
    _tabs.dispose();
    super.dispose();
  }

  void _refreshHandoverLine() {
    _repo.handoverLineOn(_store).then((v) {
      if (mounted) setState(() => _handoverToLine = v);
    }).catchError((_) {});
  }

  Future<HandoverBoard> _load() async {
    _refreshHandoverLine();
    final b = await _repo.handoverBoard(_store, withSchedule: _hasSchedule);
    if (!mounted) return b;
    setState(() => _board = b); // 標題的未讀／待辦數字一起更新
    _late = !_shown;
    if (_late) return b;
    // 打開就算讀過（只標一次；失敗不影響畫面）。老闆 2026-12-11 中午：改回「點進來就算已讀」
    // 被改寫過要再算一次讀過（Codex P2）：記的是「哪一筆的第幾版」，不是只記哪一筆
    final fresh = b.notes.where((n) => n.unreadFor(_me) && !_seen.contains(_seenKey(n))).toList();
    final ids = [for (final n in fresh) n.id];
    _seen.addAll(fresh.map(_seenKey));
    _repo.markHandoverRead(_store, ids).catchError((_) {});
    return b;
  }

  void _reload() => setState(() {
        _future = _load();
      });

  /// 重讀中（剛新增、修改完）：提醒分頁先寫「正在更新」，不寫「今天沒有提醒」
  bool _refreshing = false;

  /// 做完先重讀、讀回來才跳「已新增」（GPT63U #10：提示說新增好了，上面卻還寫今天沒有提醒）
  Future<void> _run(Future<void> Function() f, {String? ok}) async {
    try {
      await f();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      return;
    }
    if (!mounted) return;
    final fut = _load();
    setState(() {
      _future = fut;
      _refreshing = true;
    });
    try {
      await fut;
    } catch (_) {} // 讀不到交給畫面的錯誤訊息
    if (!mounted) return;
    setState(() => _refreshing = false);
    if (ok != null) showMessage(context, ok);
  }

  // ---------------- 交接 ----------------
  // 0060：交接改成打勾清單（每一項一行）＋補充說明（選填）
  Future<_HandoverDraft?> _handoverSheet({HandoverNote? n}) {
    final editing = n != null;
    final items = <TextEditingController>[
      for (final i in n?.items ?? const <HandoverItem>[]) TextEditingController(text: i.body),
    ];
    // 舊交接（沒有清單）修改時：內容留在補充說明
    if (items.isEmpty) items.add(TextEditingController());
    final note = TextEditingController(text: n?.body ?? '');
    final focus = <FocusNode>[for (final _ in items) FocusNode()];
    String? photo;
    var important = n?.important ?? false;
    var target = n?.target ?? HandoverFor.none;
    // 什麼都沒寫按送出：提示寫在這個面板裡（提示條會被面板蓋住；掌櫃功能測試第二輪 #7：按了沒反應）
    String? emptyErr;
    // 打了字點外面、往下滑、按取消：先問要不要放棄（實測 1210 #15：點遮罩直接關掉、內容不見）
    String snap() => '${[for (final t in items) t.text].join('\n')}|${note.text}|$photo|$important';
    final init = snap();
    return showModalBottomSheet<_HandoverDraft>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        void addItem() {
          set(() {
            items.add(TextEditingController());
            focus.add(FocusNode());
          });
          WidgetsBinding.instance.addPostFrameCallback((_) => focus.last.requestFocus());
        }

        return UnsavedGuard(
          dirty: () => snap() != init,
          child: Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(c).viewInsets.bottom + 16),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.85),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(editing ? '修改交接' : '寫交接', style: const TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('每行一項，全部勾選後才能標為已處理。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                const SizedBox(height: 10),
                for (var i = 0; i < items.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(children: [
                      Icon(Icons.check_box_outline_blank, size: 20, color: AppColors.muted),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: items[i],
                          focusNode: focus[i],
                          autofocus: !editing && i == 0,
                          maxLength: 200,
                          textInputAction: TextInputAction.next,
                          onSubmitted: (_) => i == items.length - 1 ? addItem() : focus[i + 1].requestFocus(),
                          decoration: InputDecoration(
                            hintText: i == 0 ? '例：冰塊機漏水，明天下午師傅來' : '第 ${i + 1} 項',
                            counterText: '',
                            isDense: true,
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '刪除這一項',
                        onPressed: items.length == 1
                            ? () => set(() => items[0].clear())
                            : () => set(() {
                                  items.removeAt(i);
                                  focus.removeAt(i);
                                }),
                        icon: Icon(Icons.close, size: 18, color: AppColors.muted),
                      ),
                    ]),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                      onPressed: items.length >= 50 ? null : addItem, icon: const Icon(Icons.add), label: const Text('新增一項')),
                ),
                const SizedBox(height: 4),
                TextField(
                  controller: note,
                  maxLines: 4,
                  minLines: 1,
                  maxLength: 1000,
                  decoration: const InputDecoration(labelText: '補充說明（選填）', border: OutlineInputBorder()),
                ),
                // ops 0199「給誰、哪一班」：老闆 12/10 說不要了，新增時不再顯示；之前寫過的交接照舊顯示給誰、哪一班
                // 0079：只有勾「重要」的交接才會發到 LINE 群組（LINE 照群組人數計費）
                Material(
                  color: important ? AppColors.bad.withValues(alpha: 0.10) : Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    side: BorderSide(color: important ? AppColors.bad : AppColors.muted.withValues(alpha: 0.35)),
                  ),
                  child: CheckboxListTile(
                    value: important,
                    onChanged: (v) => set(() => important = v ?? false),
                    activeColor: AppColors.bad,
                    controlAffinity: ListTileControlAffinity.leading,
                    dense: true,
                    title: Row(children: [
                      Icon(Icons.warning_amber_rounded, size: 18, color: AppColors.bad),
                      const SizedBox(width: 6),
                      Flexible(
                          child: Text(_handoverToLine == false ? '重要' : '重要，發到 LINE 群組',
                              style: const TextStyle(fontWeight: FontWeight.w700))),
                    ]),
                    subtitle: Text(
                        _handoverToLine == false
                            ? '這家店的 LINE 群組沒接（或沒打開重要交接），只會在 App 裡標成紅色「重要」'
                            : editing && (n.important)
                                ? '已經發過；取消勾選不會收回 LINE 訊息'
                                : '一般交接僅顯示在 App。',
                        style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
                  ),
                ),
                const SizedBox(height: 12),
                Row(children: [
                  if (!editing) ...[
                    OutlinedButton.icon(
                      onPressed: () async {
                        try {
                          final p = await pickSlipImage();
                          if (p != null) set(() => photo = p);
                        } catch (e) {
                          if (c.mounted) showMessage(c, friendlyError(e), error: true);
                        }
                      },
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: Text(photo == null ? '附照片' : '換照片'),
                    ),
                    if (photo != null) ...[
                      const SizedBox(width: 8),
                      Icon(Icons.check_circle, color: AppColors.good, size: 18),
                      const Text(' 已附照片', style: TextStyle(fontSize: AppType.small)),
                      IconButton(tooltip: '移除照片', onPressed: () => set(() => photo = null), icon: const Icon(Icons.close, size: 18)),
                    ],
                  ],
                ]),
                // 取消、送出另起一行：附了照片時一行放不下（390 寬）
                Row(children: [
                  const Spacer(),
                  TextButton(key: const Key('handover-sheet-cancel'), onPressed: () => Navigator.maybePop(c), child: const Text('取消')),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () {
                      final list = [for (final t in items) t.text.trim()]..removeWhere((x) => x.isEmpty);
                      if (list.isEmpty && note.text.trim().isEmpty) {
                        set(() => emptyErr = '請至少寫一項交接');
                        return;
                      }
                      Navigator.pop(c, _HandoverDraft(note.text.trim(), list, photo, important, target));
                    },
                    child: Text(editing ? '儲存' : '送出'),
                  ),
                ]),
                if (emptyErr != null)
                  Align(alignment: Alignment.centerRight, child: FieldNote(emptyErr!, key: const Key('handover-empty-err'))),
              ]),
            ),
          ),
          ),
        );
      }),
    );
  }

  Future<void> _writeHandover() async {
    final d = await _handoverSheet();
    if (d == null) return;
    await _run(
        () => _repo.addHandover(_store, d.body, d.items, d.photo == null ? null : dataUrlBytes(d.photo!),
            important: d.important, target: d.target),
        ok: !d.important
            ? '已送出交接'
            : _handoverToLine == false
                ? '已送出，標成重要（LINE 群組沒接，只在 App 裡）'
                : '已送出，也會發到 LINE 群組');
  }

  Future<void> _showPhoto(String path) => showStoragePhoto(context, path);

  /// 按了刪除、還可以復原的：清單先不顯示，5 秒後才真的刪；先離開這一頁就馬上刪
  final _leaving = <String, ({Timer timer, Future<void> Function() go})>{};

  Future<void> _deleteHandover(HandoverNote n) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('刪除這則交接？'),
        // 誰寫的、寫什麼：條列的交接 body 是空的，原本這裡什麼都沒有（實測 2026-12-30 C09）
        content: Text(
            [
              '${n.authorName.isEmpty ? '有人' : n.authorName}・${_when(n.createdAt)}',
              for (final i in n.items) '・${i.body}',
              if (n.body.trim().isNotEmpty) n.body.trim(),
            ].join('\n'),
            key: const Key('handover-delete-what'),
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(height: 1.5)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('刪除')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final repo = _repo;
    // 只能看的店：不要先假裝刪掉，照原本的馬上說不能刪
    if (storeReadOnly(context)) return _run(() => repo.deleteHandover(n.id), ok: '已刪除');
    Future<void> go() async {
      try {
        await repo.deleteHandover(n.id);
      } catch (e) {
        if (mounted) showMessage(context, friendlyError(e), error: true);
      }
      _leaving.remove(n.id);
      if (mounted) _reload();
    }

    setState(() => _leaving[n.id] = (timer: Timer(const Duration(seconds: 5), go), go: go));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: const Text('已刪除這則交接'),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(milliseconds: 4700),
        persist: false,
        action: SnackBarAction(
          label: '復原',
          onPressed: () {
            final p = _leaving.remove(n.id);
            p?.timer.cancel();
            if (mounted) setState(() {});
          },
        ),
      ));
  }

  /// 改寫前的內容（ops 0265，驗收報告 GPT63C 03）：新的在上面
  Future<void> _showRevisions(HandoverNote n) => showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('修改紀錄'),
          content: SizedBox(
            width: 420,
            child: ListView(shrinkWrap: true, children: [
              Text('現在的內容是 ${n.lastEditedName ?? ''} 改的；原本是 ${n.authorName} 寫的。',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              for (final v in n.revisions.reversed) ...[
                const Divider(),
                Text('${v.editedName.isEmpty ? '有人' : v.editedName} ${_when(v.editedAt)} 改掉的內容：',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                const SizedBox(height: 4),
                for (final it in v.oldItems) Text('・$it', style: const TextStyle(height: 1.5)),
                if (v.oldBody.trim().isNotEmpty || v.oldItems.isEmpty)
                  SelectableText(v.oldBody.trim().isEmpty ? '（空白）' : v.oldBody, style: const TextStyle(height: 1.5)),
              ],
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('關閉'))],
        ),
      );

  Future<void> _editHandover(HandoverNote n) async {
    if (n.resolved) {
      showMessage(context, '這則交接已處理，要修改請先按「改回未處理」', error: true);
      return;
    }
    final d = await _handoverSheet(n: n);
    if (d == null) return;
    if (d.body == n.body.trim() &&
        listEquals(d.items, [for (final i in n.items) i.body]) &&
        d.important == n.important &&
        d.target == n.target) {
      return;
    }
    final nowImportant = d.important && !n.important;
    await _run(
        () => _repo.updateHandover(n.id, d.body, d.items,
            important: d.important == n.important ? null : d.important, target: d.target == n.target ? null : d.target),
        ok: nowImportant && _handoverToLine != false ? '已修改，並發到 LINE 群組' : '已修改');
  }

  // ---------------- 給誰、哪一班（ops 0199，修改清單 #53） ----------------
  String? _personName(String id) {
    for (final p in _board?.people ?? const <ShiftPerson>[]) {
      if (p.id == id) return p.label;
    }
    return null;
  }

  String _markName(String mark) => storeCodeLabels(_board?.options)[mark] ?? '$mark 班';

  /// 卡片上的「給誰・哪一班」；給我的寫「給你」
  String? _targetText(HandoverNote n, String? me) {
    final t = n.target;
    if (t.isEmpty) return null;
    return t.describe(
        nameOf: (id) => id == me ? '你' : _personName(id),
        markLabel: _markName)?.replaceFirst('給 你', '給你');
  }

  static String _when(DateTime t) {
    final now = DateTime.now();
    final sameDay = t.year == now.year && t.month == now.month && t.day == now.day;
    return sameDay ? '今天 ${DateFormat('HH:mm').format(t)}' : DateFormat('M/d（E）HH:mm', 'zh_TW').format(t);
  }

  // 清單一項：點一下打勾／取消（已處理的交接不能改）
  Widget _itemRow(HandoverNote n, HandoverItem it) {
    final muted = it.done || n.resolved;
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.sm),
      onTap: n.resolved
          ? null
          : () => _run(() => _repo.setHandoverItemDone(it.id, !it.done)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(it.done ? Icons.check_box : Icons.check_box_outline_blank,
              size: 24, color: it.done ? AppColors.good : (n.resolved ? AppColors.muted : AppColors.text)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(it.body,
                  style: TextStyle(
                    fontSize: AppType.body,
                    height: 1.4,
                    color: muted ? AppColors.muted : null,
                    decoration: it.done ? TextDecoration.lineThrough : null,
                    decorationColor: AppColors.muted,
                  )),
              if (it.done)
                Row(children: [
                  Icon(Icons.check, size: 14, color: AppColors.good),
                  const SizedBox(width: 4),
                  Flexible(child: Text('${it.doneName ?? ''}・${_when(it.doneAt!)}', style: TextStyle(color: AppColors.good, fontSize: AppType.caption))),
                ]),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _noteCard(HandoverNote n) {
    final readers = n.readers.entries.where((e) => e.key != n.authorId).map((e) => e.value).where((x) => x.isNotEmpty).toList();
    final isNew = n.unreadFor(_me) || (_seen.contains(_seenKey(n)) && !n.resolved);
    final myPerson = _board?.myPersonId(_me);
    final forMe = myPerson != null && n.target.personId == myPerson;
    final target = _targetText(n, myPerson);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (isNew)
              Container(
                margin: const EdgeInsets.only(right: 6),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(color: AppColors.warn, borderRadius: BorderRadius.circular(AppRadius.sm)),
                // 字用底色：深色配色時是黑字、淺色配色（公版 #54）時是米白字，在橘底上都看得清楚
                child: Text('新', style: TextStyle(fontSize: AppType.caption, color: AppColors.bg, fontWeight: FontWeight.w700)),
              ),
            if (n.important)
              Container(
                margin: const EdgeInsets.only(right: 6),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(color: AppColors.bad, borderRadius: BorderRadius.circular(AppRadius.sm)),
                child: const Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.warning_amber_rounded, size: 13, color: Colors.white),
                  SizedBox(width: 3),
                  Text('重要', style: TextStyle(fontSize: AppType.caption, color: Colors.white, fontWeight: FontWeight.w700)),
                ]),
              ),
            Text(n.authorName.isEmpty ? '—' : n.authorName, style: const TextStyle(fontWeight: FontWeight.w700)),
            // 別人改寫過：名字旁邊就寫，不會誤以為還是原作者的話（驗收報告 GPT63C 03）
            if (n.lastEditedAt != null && (n.lastEditedName ?? '').isNotEmpty && n.lastEditedName != n.authorName)
              Flexible(
                child: Text(' 寫・${n.lastEditedName} 改過',
                    key: Key('handover-editor-${n.id}'),
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: AppColors.warn, fontSize: AppType.small, fontWeight: FontWeight.w600)),
              ),
            const SizedBox(width: 8),
            Expanded(child: Text(_when(n.createdAt), style: TextStyle(color: AppColors.muted, fontSize: AppType.small))),
            if (n.items.isNotEmpty)
              Text('${n.items.length - n.itemsLeft}/${n.items.length}',
                  style: TextStyle(
                      color: n.itemsLeft == 0 ? AppColors.good : AppColors.muted, fontSize: AppType.small, fontWeight: FontWeight.w600)),
            // 任何成員都能修改、刪除（老闆 2026-10-12，0044）
            PopupMenuButton<String>(
              tooltip: '修改／刪除',
              icon: Icon(Icons.more_vert, size: 18, color: AppColors.muted),
              onSelected: (v) => v == 'edit' ? _editHandover(n) : _deleteHandover(n),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('修改內容'))),
                PopupMenuItem(value: 'delete', child: ListTile(leading: Icon(Icons.delete_outline), title: Text('刪除'))),
              ],
            ),
          ]),
          if (target != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(children: [
                Icon(Icons.assignment_ind_outlined, size: 16, color: forMe ? AppColors.primary : AppColors.muted),
                const SizedBox(width: 4),
                Flexible(
                    child: Text(target,
                        key: Key('handover-target-${n.id}'),
                        style: TextStyle(
                            color: forMe ? AppColors.primary : AppColors.muted,
                            fontSize: AppType.small,
                            fontWeight: forMe ? FontWeight.w700 : null))),
              ]),
            ),
          const SizedBox(height: 6),
          for (final it in n.items) _itemRow(n, it),
          if (n.body.trim().isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: n.items.isEmpty ? 0 : 4),
              child: SelectableText(n.body,
                  style: TextStyle(
                      fontSize: n.items.isEmpty ? 15 : 13, height: 1.5, color: n.resolved || n.items.isNotEmpty ? AppColors.muted : null)),
            ),
          if (n.lastEditedAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(children: [
                Flexible(
                  child: Text('已修改・${n.lastEditedName ?? ''}・${_when(n.lastEditedAt!)}',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
                ),
                if (n.revisions.isNotEmpty)
                  TextButton(
                    key: Key('handover-revisions-${n.id}'),
                    style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
                    onPressed: () => _showRevisions(n),
                    child: Text('修改紀錄（${n.revisions.length}）', style: const TextStyle(fontSize: AppType.caption)),
                  ),
              ]),
            ),
          if (n.id.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: OutlinedButton.icon(
                onPressed: () => _showPhoto(n.photoPath ?? 'qa/handover/${n.id}.jpg'),
                icon: const Icon(Icons.image_outlined, size: 18),
                label: const Text('看照片'),
              ),
            ),
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: DefaultTextStyle.merge(
                style: TextStyle(color: n.resolved ? AppColors.good : AppColors.muted, fontSize: AppType.small, height: 1.5),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (readers.isNotEmpty) Text('已讀：${readers.join('、')}'),
                  if (n.resolved)
                    Row(children: [
                      Icon(Icons.check, size: 16, color: AppColors.good),
                      const SizedBox(width: 4),
                      Flexible(child: Text('${n.resolvedName ?? ''} 已處理（${_when(n.resolvedAt!)}）')),
                    ]),
                ]),
              ),
            ),
            n.resolved
                ? TextButton(onPressed: () => _run(() => _repo.setHandoverResolved(n.id, false)), child: const Text('改回未處理'))
                : n.itemsLeft > 0
                    // 0060：清單全部勾完才能按已處理
                    ? FilledButton.tonal(onPressed: null, child: Text('還有 ${n.itemsLeft} 項'))
                    : FilledButton.tonal(
                        onPressed: () => _run(() => _repo.setHandoverResolved(n.id, true), ok: '已標成處理完'),
                        child: const Text('已處理'),
                      ),
          ]),
        ]),
      ),
    );
  }

  Widget _handoverTab(HandoverBoard b) {
    final open = b.notes.where((n) => !n.resolved && !_leaving.containsKey(n.id)).toList();
    final done = b.notes.where((n) => n.resolved && !_leaving.containsKey(n.id)).toList();
    // ops 0199：指定給我的放最上面（帳號要在班表人員對應好）
    final me = b.myPersonId(_me);
    final mine = [for (final n in open) if (me != null && n.target.personId == me) n];
    final others = [for (final n in open) if (!mine.contains(n)) n];
    Widget head(String t) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(t, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontWeight: FontWeight.w700)),
        );
    return RefreshIndicator(
      onRefresh: () async => _reload(),
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
        if (open.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Text('目前沒有待處理的交接', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
          ),
        if (mine.isNotEmpty) ...[
          head('給你的交接（${mine.length}）'),
          for (final n in mine) _noteCard(n),
          if (others.isNotEmpty) head('其他交接'),
        ],
        for (final n in others) _noteCard(n),
        if (done.isNotEmpty)
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('已處理（${done.length}）', style: TextStyle(color: AppColors.muted)),
              children: [for (final n in done) _noteCard(n)],
            ),
          ),
        const SizedBox(height: 8),
        // 一句話＋ⓘ（老闆 2026-10-29 的寫法），點了才展開完整說明
        // 公版：交接沒有分項時沒有東西可以勾，先寫誰看得到（驗收 2026-12-22）
        InfoLine(
          icon: null,
          text: AppConfig.selfSignup ? '全店都看得到、都能改；打開這一頁就算讀過' : '全部勾選後才能標為已處理',
          detail: AppConfig.selfSignup
              ? '寫了好幾項的，全部勾完才能按「已處理」。標「重要」的會通知有打開通知的 LINE 群組。'
              : '所有人都能新增、修改、刪除交接。僅重要交接會通知已開啟通知的 LINE 群組。開啟本頁即記為已讀。',
        ),
        // LINE 設定放在交接清單下面：每天要看的是交接，設定不用佔最上面（2026-11-10）
        // LINE 的設定集中在一頁（老闆 2026-12-12「LINE 設定改成一頁照步驟走」）；這裡只留一行入口
        if (_canManage)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: SectionCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Material(
                type: MaterialType.transparency,
                child: ListTile(
                  key: const Key('handover-line'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.forum_outlined, color: AppColors.primary),
                  title: const Text('LINE', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(
                      _handoverToLine == true ? '重要交接會發到 LINE 群組' : '群組通知與私訊助理',
                      style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await Navigator.of(context)
                        .push(MaterialPageRoute(builder: (_) => LineHubScreen(membership: widget.membership)));
                    _refreshHandoverLine();
                  },
                ),
              ),
            ),
          ),
      ]),
    );
  }

  // ---------------- 提醒 ----------------
  String _assignee(WorkReminder r, HandoverBoard b) {
    if (r.assignOnShift) {
      if (!_hasSchedule) return '當天上班的人';
      final on = b.people.where((p) => p.active && ShiftMonth.isOn(b.todayMarks[p.id])).map((p) => p.shortLabel).toList();
      return '當天上班的人${on.isEmpty ? '' : '（${on.join('、')}）'}';
    }
    if (r.assignPersonId != null) {
      for (final p in b.people) {
        if (p.id == r.assignPersonId) return p.label;
      }
      return '指定人員';
    }
    return '';
  }

  Future<void> _toggleDone(WorkReminder r, DateTime occ, ReminderDone? dn) async {
    if (dn == null) {
      await _run(() => _repo.setReminderDone(_store, r.id, occ, true));
      return;
    }
    // 內容改過、之前做的是舊內容：點一下＝照新內容做完（記成我，舊紀錄留著）（驗收報告 GPT63C 02）
    if (dn.changedFrom(r)) {
      await _run(() => _repo.refreshReminderDone(r.id, occ, keep: false), ok: '已照新內容打勾');
      return;
    }
    if (dn.doneBy != _me && !_canManage) {
      showMessage(context, '這是 ${dn.doneName} 打的勾，只有本人或老闆、店長能取消');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('取消打勾？'),
        content: Text('「${r.title}」會變回還沒做'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('不用')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('取消打勾')),
        ],
      ),
    );
    if (ok == true) await _run(() => _repo.setReminderDone(_store, r.id, occ, false));
  }

  Widget _todayTile(HandoverBoard b, WorkReminder r, DateTime occ, ReminderDone? stamp, DateTime today) {
    // 打勾之後提醒內容被改了：舊的「完成」不算這次的（驗收報告 GPT63C 02）
    final stale = stamp != null && stamp.changedFrom(r);
    final dn = stale ? null : stamp;
    final overdue = dn == null && !stale && occ.isBefore(today);
    final who = _assignee(r, b);
    final sub = [
      r.repeatLabel,
      if (who.isNotEmpty) '給：$who',
      if (overdue) '${occ.month}/${occ.day}（${WorkReminder.weekdayNames[occ.weekday % 7]}）那次還沒做',
      if (dn != null) '${dn.doneName} ${DateFormat('HH:mm').format(dn.doneAt)} 完成',
      if (dn?.keptName != null) '內容改過，${dn!.keptName} 說這次不用重做',
    ].join('・');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: overdue ? AppColors.bad.withValues(alpha: 0.16) : AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          onTap: () => _toggleDone(r, occ, stamp),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 12, 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(dn != null ? Icons.check_box : Icons.check_box_outline_blank,
                  color: dn != null ? AppColors.good : (overdue ? AppColors.bad : AppColors.muted), size: 28),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(r.title,
                      style: TextStyle(
                          fontSize: AppType.body,
                          fontWeight: FontWeight.w600,
                          color: dn != null ? AppColors.muted : (overdue ? AppColors.bad : null),
                          decoration: dn != null ? TextDecoration.lineThrough : null)),
                  if (r.detail != null && r.detail!.isNotEmpty)
                    Text(r.detail!, style: const TextStyle(fontSize: AppType.small, height: 1.4)),
                  Text(sub,
                      style: TextStyle(
                          fontSize: AppType.small, color: overdue ? AppColors.bad : (dn != null ? AppColors.good : AppColors.muted))),
                  if (stale)
                    Text(
                        '內容改過了：${stamp!.doneName} ${DateFormat('HH:mm').format(stamp.doneAt)} 做完的是改之前的「${stamp.doneTitle}」，'
                        '要照新內容再做一次，做完點一下',
                        style: TextStyle(fontSize: AppType.small, color: AppColors.warn)),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _reminderTab(HandoverBoard b) {
    final today = bizToday();
    final items = b.todayItems(today);
    final all = [...b.reminders]..sort((a, c) => (a.active == c.active ? 0 : (a.active ? -1 : 1)));
    return RefreshIndicator(
      onRefresh: () async => _reload(),
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
        Text('今天 ${DateFormat('M/d（E）', 'zh_TW').format(today)}',
            style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        if (items.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Text(_refreshing ? '正在更新…' : '今天沒有提醒', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
          ),
        for (final (r, occ, dn) in items) _todayTile(b, r, occ, dn, today),
        const SizedBox(height: 4),
        Text('勾選後記錄完成人與時間。${bizCutoffText()}前算前一天。', style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
        const SizedBox(height: 20),
        if (all.isNotEmpty) ...[
          Text('全部提醒', style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 6),
          SectionCard(
            padding: EdgeInsets.zero,
            // 卡片有底色：點下去的水波要畫在自己的 Material 上（不然看不到，測試也會擋）
            child: Material(
              type: MaterialType.transparency,
              child: Column(children: [
              for (final r in all)
                ListTile(
                  title: Text(r.title, style: TextStyle(color: r.active ? null : AppColors.muted)),
                  subtitle: Text(
                    [
                      r.repeatLabel,
                      if (_assignee(r, b).isNotEmpty) '給：${_assignee(r, b)}',
                      if (!r.active) '已暫停',
                      if (r.active && r.nextOccurrence(today) != null && r.repeat != 'daily')
                        '下次 ${DateFormat('M/d（E）', 'zh_TW').format(r.nextOccurrence(today)!)}',
                    ].join('・'),
                    style: const TextStyle(fontSize: AppType.small),
                  ),
                  trailing: _canEditReminder(r) ? const Icon(Icons.edit_outlined, size: 18) : null,
                  onTap: _canEditReminder(r) ? () => _editReminder(r, b) : null,
                ),
            ]),
            ),
          ),
        ],
        if (!_canManage)
          Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text('只能修改或刪除自己新增的提醒。', style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
          ),
      ]),
    );
  }

  Future<void> _editReminder(WorkReminder? r, HandoverBoard b) async {
    final title = TextEditingController(text: r?.title ?? '');
    final detail = TextEditingController(text: r?.detail ?? '');
    var repeat = r?.repeat ?? 'daily';
    var due = r?.dueDate ?? bizToday();
    final weekdays = <int>{...(r?.repeat == 'weekly' ? r!.days : const [1])}; // 可以選好幾天（ops 0369，A-20）
    var monthDay = r?.monthDay ?? 1;
    // 指派：'' 不指定、'shift' 當天上班的人、其他＝班表人員 id
    var assign = r == null ? '' : (r.assignOnShift ? 'shift' : (r.assignPersonId ?? ''));
    var active = r?.active ?? true;
    // 沒寫要做什麼就按儲存：寫在那一欄下面（試用報告 2026-12-02：按了沒反應）
    String? titleErr;
    final people = b.people.where((p) => p.active || p.id == r?.assignPersonId).toList();
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(c).viewInsets.bottom + 16),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(r == null ? '新增提醒' : '修改提醒', style: const TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              TextField(
                controller: title,
                maxLength: 60,
                onChanged: (_) {
                  if (titleErr != null) set(() => titleErr = null);
                },
                decoration: InputDecoration(
                    labelText: '要做什麼',
                    hintText: AppConfig.selfSignup ? '例：跟廠商叫貨' : '例：跟大倉捷叫貨',
                    errorText: titleErr),
              ),
              TextField(
                controller: detail,
                maxLength: 500,
                maxLines: 3,
                minLines: 1,
                decoration: const InputDecoration(labelText: '說明（選填）'),
              ),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'once', label: Text('指定日期')),
                  ButtonSegment(value: 'daily', label: Text('每天')),
                  ButtonSegment(value: 'weekly', label: Text('每週')),
                  ButtonSegment(value: 'monthly', label: Text('每月')),
                ],
                selected: {repeat},
                onSelectionChanged: (v) => set(() => repeat = v.first),
              ),
              const SizedBox(height: 10),
              if (repeat == 'once')
                OutlinedButton.icon(
                  onPressed: () async {
                    // 指定日期不能選過去（原本就是過去的舊提醒照樣能打開）
                    final now = DateUtils.dateOnly(DateTime.now());
                    final x = await showDatePicker(
                        context: c, initialDate: due, firstDate: due.isBefore(now) ? due : now, lastDate: DateTime(2035));
                    if (x != null) set(() => due = x);
                  },
                  icon: const Icon(Icons.event),
                  label: Text(DateFormat('yyyy/M/d（E）', 'zh_TW').format(due)),
                ),
              if (repeat == 'once')
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(reminderDueNoteFor(due, taipeiNow()),
                      key: const Key('reminder-due-note'),
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.4)),
                ),
              if (repeat == 'weekly')
                Wrap(spacing: 6, children: [
                  for (var i = 0; i < 7; i++)
                    SelectChip(
                      key: Key('reminder-day-$i'),
                      label: Text('週${WorkReminder.weekdayNames[i]}'),
                      selected: weekdays.contains(i),
                      onSelected: (on) => set(() {
                        // 至少留一天
                        if (on) {
                          weekdays.add(i);
                        } else if (weekdays.length > 1) {
                          weekdays.remove(i);
                        }
                      }),
                    ),
                ]),
              if (repeat == 'weekly')
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('可以選好幾天', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                ),
              if (repeat == 'monthly')
                Row(children: [
                  const Text('每月'),
                  const SizedBox(width: 8),
                  DropdownButton<int>(
                    value: monthDay,
                    items: [for (var i = 1; i <= 31; i++) DropdownMenuItem(value: i, child: Text('$i 號'))],
                    onChanged: (v) => set(() => monthDay = v ?? 1),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('（月份沒有這天就算月底）', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                  ),
                ]),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: assign,
                decoration: const InputDecoration(labelText: '給誰'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('不指定（大家都看得到）')),
                  if (_hasSchedule) const DropdownMenuItem(value: 'shift', child: Text('當天上班的人')),
                  for (final p in people) DropdownMenuItem(value: p.id, child: Text(p.label)),
                ],
                onChanged: (v) => set(() => assign = v ?? ''),
              ),
              if (r != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('啟用'),
                  subtitle: const Text('關掉就暫停，不會出現在今天的清單'),
                  value: active,
                  onChanged: (v) => set(() => active = v),
                ),
              const SizedBox(height: 8),
              Row(children: [
                if (r != null)
                  TextButton(
                    onPressed: () => Navigator.pop(c, 'delete'),
                    child: Text('刪除', style: TextStyle(color: AppColors.bad)),
                  ),
                const Spacer(),
                TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () {
                    if (title.text.trim().isEmpty) {
                      set(() => titleErr = '請寫要做什麼');
                      return;
                    }
                    Navigator.pop(c, 'save');
                  },
                  child: const Text('儲存'),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
    if (result == 'delete' && r != null) {
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('刪除「${r.title}」？'),
          content: const Text('完成紀錄也會一起刪掉。只是暫時不用的話，可以改成關掉「啟用」。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('刪除')),
          ],
        ),
      );
      if (ok == true) await _run(() => _repo.deleteReminder(r.id), ok: '已刪除提醒');
      return;
    }
    if (result != 'save') return;
    final days = weekdays.toList()..sort();
    final x = WorkReminder(
      id: r?.id ?? '',
      title: title.text.trim(),
      detail: detail.text.trim(),
      repeat: repeat,
      dueDate: repeat == 'once' ? due : null,
      weekday: repeat == 'weekly' ? days.first : null,
      weekdays: repeat == 'weekly' && (days.length > 1 || r != null && r.weekdays.length > 1) ? days : const [],
      monthDay: repeat == 'monthly' ? monthDay : null,
      startDate: r?.startDate ?? bizToday(),
      assignOnShift: assign == 'shift',
      assignPersonId: assign.isEmpty || assign == 'shift' ? null : assign,
      active: active,
      createdBy: r?.createdBy,
    );
    // 改了標題或說明、而這次已經有人做完：問這次要不要重做（驗收報告 GPT63C 02）
    final wordsChanged = r != null &&
        (x.title.trim() != r.title.trim() || (x.detail ?? '').trim() != (r.detail ?? '').trim());
    // 直接查最近一次的完成紀錄（不看畫面上的清單：昨天做完的一次性、上週做完的每週提醒不在清單裡，改錯字也要能留著。Codex P2）
    final occ = r?.lastOccurrence(bizToday());
    final found = r == null || occ == null ? null : b.done[ReminderDone.keyOf(r.id, occ)];
    final doneNow = found != null && !found.changedFrom(r!) ? found : null;
    await _run(() => _repo.saveReminder(_store, x, isNew: r == null), ok: r == null ? '已新增提醒' : '已儲存');
    if (!mounted || !wordsChanged || doneNow == null) return;
    final dn = doneNow;
    final keep = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        title: const Text('這次要照新內容重做嗎？'),
        content: Text('${dn.doneName} ${DateFormat('HH:mm').format(dn.doneAt)} 已經做完改之前的「${r!.title}」。\n'
            '選「要重做」，這次會變回還沒做；選「只改字」，${dn.doneName} 的完成照算。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('只改字，不用重做')),
          FilledButton(onPressed: () => Navigator.pop(c, false), child: const Text('要重做')),
        ],
      ),
    );
    if (keep == true) {
      await _run(() => _repo.refreshReminderDone(r!.id, occ!, keep: true), ok: '這次照算做完');
    }
  }

  // ---------------- 畫面 ----------------
  @override
  Widget build(BuildContext context) {
    final b = _board;
    final onReminders = _tabs.index == 1;
    return Scaffold(
      appBar: AppBar(
        title: widget.embedded ? null : Text(pageTitle('交接・提醒', widget.membership.storeName, storeFirst: true)),
        automaticallyImplyLeading: !widget.embedded,
        toolbarHeight: widget.embedded ? 0 : null,
        bottom: TabBar(controller: _tabs, tabs: [
          Tab(text: b == null || b.unreadCount(_me) == 0 ? '交接' : '交接（${b.unreadCount(_me)}）'),
          Tab(text: b == null || b.pendingCount(bizToday()) == 0 ? '提醒' : '提醒（${b.pendingCount(bizToday())}）'),
        ]),
      ),
      floatingActionButton: onReminders
          ? (b != null
              ? ReadOnlyGate(label: '新增提醒', child: FloatingActionButton.extended(
                  onPressed: () => _editReminder(null, b), icon: const Icon(Icons.add_alarm), label: const Text('新增提醒')))
              : null)
          : ReadOnlyGate(label: '寫交接', child: FloatingActionButton.extended(onPressed: _writeHandover, icon: const Icon(Icons.edit_note), label: const Text('寫交接'))),
      body: FutureBuilder<HandoverBoard>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) return ErrorView(message: friendlyError(snap.error!), onRetry: _reload);
          final d = _board ?? snap.data;
          if (d == null) return const Center(child: CircularProgressIndicator());
          return TabBarView(controller: _tabs, children: [_handoverTab(d), _reminderTab(d)]);
        },
      ),
    );
  }
}

/// 寫／改交接的內容（0060）
class _HandoverDraft {
  final String body;
  final List<String> items;
  final String? photo;
  final bool important; // 0079：發到 LINE 群組
  final HandoverFor target; // ops 0199：給誰、哪一班
  const _HandoverDraft(this.body, this.items, this.photo, [this.important = false, this.target = HandoverFor.none]);
}


