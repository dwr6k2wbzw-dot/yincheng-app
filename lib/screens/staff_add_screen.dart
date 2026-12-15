import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/invite_link.dart';
import '../data/models.dart';
import '../data/repository.dart' show friendlyError;
import '../data/staff_add.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/copy_button.dart';
import '../widgets/read_only.dart';
import '../widgets/unsaved_guard.dart';

/// 新增員工（ops 0252，老闆 2026-12-12「邀請、對應帳號、加入排班這些設定改成簡單易懂」）：
/// 一頁填完：名字、正職兼職、排不排班、要不要 App 帳號。
/// 老闆 2026-12-12 晚上：只加到目前這家店（另一家店的選項拿掉），排班方式只分排班／不排班（不排班＝能打卡、自動排班不排他）。
/// 按「新增」就建立每家店的人、連成同一個人、產生一組各店通用的打卡密碼、要 App 就產生邀請碼（他加入自動對上）。
/// 回傳 true＝有新增。
class StaffAddScreen extends StatefulWidget {
  const StaffAddScreen({super.key, required this.current, this.takenNames = const []});
  final Membership current;

  /// 這家店已經有的名字（全名、班表上的稱呼）：同名的不收（GPT63B-14）
  final List<String> takenNames;

  @override
  State<StaffAddScreen> createState() => _StaffAddScreenState();
}

class _StaffAddScreenState extends State<StaffAddScreen> {
  final _name = TextEditingController();
  String _kind = 'part';
  bool _app = true;
  Role? _role; // null＝照正職兼職（正職→正職、兼職→兼職）
  Map<String, StaffStoreMode> _stores = {};
  List<Membership> _choices = [];
  String? _nameErr;
  String? _storeErr;
  bool _busy = false;
  StaffCreateResult? _done;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_choices.isNotEmpty) return;
    _choices = [widget.current];
    _stores = {widget.current.storeId: StaffStoreMode.schedule};
  }

  List<Membership> _storeChoices() => _choices;

  Role get _effectiveRole => _role ?? (_kind == 'full' ? Role.staff : Role.parttime);

  bool _dirty() => _done == null && (_name.text.trim().isNotEmpty || _kind != 'part' || !_app);

  Future<void> _create() async {
    if (_busy) return;
    var taken = widget.takenNames;
    if (taken.isEmpty && _name.text.trim().isNotEmpty) {
      setState(() => _busy = true); // 讀名單時按鈕先鎖住，連按不會建兩次（Codex P2）
      // 從右上角 ⋯ 直接打開的：自己讀一次這家店班表上的人（讀不到就不比）
      try {
        final m = await AppScope.of(context).repo.shiftMonth(widget.current.storeId, DateTime.now());
        taken = [for (final p in m.people) ...[p.name, if (p.fullName != null) p.fullName!]];
      } catch (_) {}
      if (!mounted) return;
      setState(() => _busy = false);
    }
    final problem = staffAddProblem(name: _name.text, stores: _stores, taken: taken);
    setState(() {
      _nameErr = problem == '請填名字' || (problem?.startsWith('已經有一位') ?? false) ? problem : null;
      _storeErr = problem == '請至少選一家店' ? problem : null;
    });
    if (problem != null) return;
    setState(() => _busy = true);
    try {
      final r = await AppScope.of(context).repo.staffCreate(
            fullName: _name.text.trim(),
            kind: _kind,
            stores: [
              for (final e in _stores.entries)
                if (e.value == StaffStoreMode.schedule) e.key
            ],
            support: [
              for (final e in _stores.entries)
                if (e.value == StaffStoreMode.support) e.key
            ],
            role: _app ? _effectiveRole : null,
          );
      if (!mounted) return;
      setState(() => _done = r);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _storeNames => [
        for (final s in _storeChoices())
          if (_stores[s.storeId] != StaffStoreMode.none) s.storeName
      ].join('、');

  /// 傳給他的一則訊息：邀請（有的話）＋打卡密碼
  String _message(StaffCreateResult r) {
    final name = _name.text.trim();
    return [
      if (r.code != null)
        inviteMessage(
            name: name,
            storeNames: _storeNames,
            role: roleLabel(_effectiveRole),
            code: r.code!,
            base: Uri.base,
            saas: AppConfig.selfSignup)
      else
        '$name 你好，',
      if (r.pin != null) '你的打卡密碼是 ${r.pin}（$_storeNames都能用，在店裡的平板輸入就能打卡）。',
    ].join('\n');
  }

  Widget _section(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 20, 0, 8),
        child: Text(t, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, letterSpacing: 1)),
      );

  Widget _storeRow(Membership s, {required bool only}) {
    final mode = _stores[s.storeId] ?? StaffStoreMode.none;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (!only) Text(s.storeName, style: const TextStyle(fontWeight: AppFont.heading)),
        if (!only) const SizedBox(height: 6),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<StaffStoreMode>(
            key: Key('staff-add-store-${s.storeId}'),
            showSelectedIcon: false,
            segments: [
              const ButtonSegment(value: StaffStoreMode.schedule, label: Text('排班')),
              ButtonSegment(value: StaffStoreMode.support, label: Text(noAutoShiftLabel)),
              if (!only) const ButtonSegment(value: StaffStoreMode.none, label: Text('不在這家')),
            ],
            selected: {mode},
            onSelectionChanged: (v) => setState(() {
              _stores[s.storeId] = v.first;
              _storeErr = null;
            }),
          ),
        ),
      ]),
    );
  }

  Widget _form() {
    final stores = _storeChoices();
    final only = stores.length == 1;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
      TextField(
        key: const Key('staff-add-name'),
        controller: _name,
        enabled: !_busy,
        autofocus: true,
        maxLength: 40,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(labelText: '名字（全名）', errorText: _nameErr, counterText: ''),
        onChanged: (_) {
          if (_nameErr != null) setState(() => _nameErr = null);
        },
      ),
      _section('正職還是兼職'),
      SizedBox(
        width: double.infinity,
        child: SegmentedButton<String>(
          key: const Key('staff-add-kind'),
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 'full', label: Text('正職')),
            ButtonSegment(value: 'part', label: Text('兼職')),
          ],
          selected: {_kind},
          onSelectionChanged: (v) => setState(() => _kind = v.first),
        ),
      ),
      _section(only ? '排不排班' : '在哪幾家店上班'),
      for (final s in stores) _storeRow(s, only: only),
      if (_storeErr != null) FieldNote(_storeErr!),
      Text(staffShiftModeNote(_stores[widget.current.storeId] == StaffStoreMode.support ? 'off' : 'on'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      _section('手機 App'),
      SwitchListTile(
        key: const Key('staff-add-app'),
        contentPadding: EdgeInsets.zero,
        value: _app,
        onChanged: (v) => setState(() => _app = v),
        title: const Text('讓他用手機 App'),
        subtitle: Text(_app ? '會產生一組邀請碼，他用邀請碼加入就自動連好，不用再設定' : '不用 App 也能在店裡的平板打卡',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      ),
      if (_app) ...[
        const SizedBox(height: 4),
        Wrap(spacing: 8, children: [
          for (final r in [Role.parttime, Role.staff, Role.manager])
            ChoiceChip(
              key: Key('staff-add-role-${r.name}'),
              label: Text(roleLabel(r)),
              selected: _effectiveRole == r,
              onSelected: (_) => setState(() => _role = r),
            ),
        ]),
        const SizedBox(height: 4),
        Text('App 裡的身分決定他看得到什麼（店長能排班、看出勤；正職、兼職只看自己的）',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      ],
      const SizedBox(height: 20),
      InfoLine(icon: Icons.pin_outlined, text: '會自動產生一組打卡密碼', detail: '每家店都能用同一組，下一步會顯示給你'),
      const SizedBox(height: 12),
      ReadOnlyGate(
        label: '新增員工',
        child: FilledButton(
          key: const Key('staff-add-go'),
          onPressed: _busy ? null : _create,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          child: _busy
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('新增', style: TextStyle(fontSize: AppType.title)),
        ),
      ),
    ]);
  }

  Widget _result(StaffCreateResult r) {
    final name = _name.text.trim();
    return ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
      Row(children: [
        Icon(Icons.check_circle, color: AppColors.good),
        const SizedBox(width: 8),
        Expanded(
            child: Text('已新增 $name', style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading))),
      ]),
      const SizedBox(height: 4),
      Text(
          [
            _storeNames,
            if (_stores.values.contains(StaffStoreMode.support))
              '不排班：${[
                for (final s in _storeChoices())
                  if (_stores[s.storeId] == StaffStoreMode.support) s.storeName
              ].join('、')}',
          ].join('・'),
          style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      if (r.pin != null) ...[
        _section('打卡密碼'),
        SectionCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SelectableText(r.pin!,
                key: const Key('staff-add-pin'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: AppType.display, fontWeight: FontWeight.w800, letterSpacing: 8)),
            const SizedBox(height: 6),
            Text(
                '在店裡的平板輸入這 4 個數字就能打卡${_storeChoices().where((s) => _stores[s.storeId] != StaffStoreMode.none).length > 1 ? '，每家店都一樣' : ''}',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ]),
        ),
      ],
      if (r.code != null) ...[
        _section('App 邀請碼'),
        SectionCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SelectableText(r.code!,
                key: const Key('staff-add-code'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: AppType.display, fontWeight: FontWeight.w800, letterSpacing: 2)),
            const SizedBox(height: 6),
            Text('14 天內有效。他用這組加入，就自動連到「$name」，不用再設定',
                textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ]),
        ),
      ],
      const SizedBox(height: 16),
      Text('密碼和邀請碼只顯示這一次。按下面的按鈕複製，貼到 LINE 傳給他。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      const SizedBox(height: 8),
      CopyButton(
          key: const Key('staff-add-copy'), text: _message(r), label: '複製給他的訊息', copied: '已複製，貼到 LINE', filled: true),
      const SizedBox(height: 8),
      OutlinedButton(
        key: const Key('staff-add-done'),
        onPressed: () => Navigator.of(context).pop(true),
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        child: const Text('完成'),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final done = _done;
    final page = Scaffold(
        appBar: AppBar(
          title: Text(done == null ? '新增員工' : '新增好了'),
          // 新增好了：返回＝完成（名單要重讀）
          leading: done == null ? null : BackButton(onPressed: () => Navigator.of(context).pop(true)),
        ),
        // 送出中整份表單不能改（結果頁照送出的內容顯示；Codex P2）
        body: done == null ? AbsorbPointer(absorbing: _busy, child: _form()) : _result(done),
      );
    // 新增好了：任何返回（含手機的返回鍵）都當作完成
    if (done != null) {
      return PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) Navigator.of(context).pop(true);
        },
        child: page,
      );
    }
    return UnsavedGuard(dirty: _dirty, busy: _busy, child: page);
  }
}
