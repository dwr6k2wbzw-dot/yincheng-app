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
import '../widgets/perm_switches.dart';
import '../widgets/read_only.dart';
import '../widgets/unsaved_guard.dart';

/// 新增員工（ops 0252，老闆 2026-12-12「邀請、對應帳號、加入排班這些設定改成簡單易懂」）：
/// 一頁填完：名字、正職兼職、排不排班、要不要 App 帳號。
/// 老闆 2026-12-12 晚上：只加到目前這家店（另一家店的選項拿掉），排班方式只分排班／不排班（不排班＝能打卡、自動排班不排他）。
/// 按「新增」就建立每家店的人、連成同一個人、產生一組各店通用的打卡密碼、要 App 就產生邀請碼（他加入自動對上）。
/// 老闆 2026-12-16「員工那就統一一個 app 成員就好」：員工頁只剩這一個加人的入口，
/// 所以多了「只用 App（不上班表）」和老闆才有的「自訂」身分（原本在「邀請成員」那一頁）。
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
  // 只用 App、不上班表（例如會計、另一位老闆）：不建班表上的人、不產生打卡密碼，只產生邀請碼
  bool _appOnly = false;
  // 自訂身分（ops 0275，只有老闆）：從兼職能看的開始，一塊一塊多開或關掉
  bool _custom = false;
  final _label = TextEditingController();
  Map<String, bool> _customPerms = const {};
  String? _preset;
  String? _labelErr;
  // 自訂身分＋排班：人和打卡密碼建好了，邀請碼沒產生（回名單點他再邀一次）
  String? _inviteErr;

  bool get _canCustom => widget.current.role == Role.owner;

  /// 會產生邀請碼（要用 App）
  bool get _wantsApp => _appOnly || _app;

  /// 真的用自訂身分（要用 App、老闆、選了自訂）
  bool get _useCustom => _wantsApp && _canCustom && _custom;

  @override
  void dispose() {
    _name.dispose();
    _label.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_choices.isNotEmpty) return;
    _choices = [widget.current];
    _stores = {widget.current.storeId: StaffStoreMode.schedule};
  }

  List<Membership> _storeChoices() => _choices;

  Role get _effectiveRole => _role ?? (_kind == 'full' ? Role.staff : Role.parttime);

  bool _dirty() =>
      _done == null && (_name.text.trim().isNotEmpty || _kind != 'part' || !_app || _appOnly || _custom);

  Future<void> _create() async {
    if (_busy) return;
    final name = _name.text.trim();
    final label = _label.text.trim();
    if (_appOnly) {
      setState(() {
        _nameErr = name.isEmpty ? '請填名字' : null;
        _labelErr = _useCustom && label.isEmpty ? '請填稱呼，名單上用它認出這個人做什麼' : null;
      });
      if (_nameErr != null || _labelErr != null) return;
      return _send(() async {
        final repo = AppScope.of(context).repo;
        final store = [widget.current.storeId];
        final code = _useCustom
            ? await repo.createCustomInvite(store, name, label, permsEffective(Role.parttime, _customPerms))
            : await repo.createStaffInvite(store, _effectiveRole, name, mode: 'none');
        return StaffCreateResult(people: const {}, code: code);
      });
    }
    var taken = widget.takenNames;
    if (taken.isEmpty && name.isNotEmpty) {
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
      _labelErr = _useCustom && label.isEmpty ? '請填稱呼，名單上用它認出這個人做什麼' : null;
    });
    if (problem != null || _labelErr != null) return;
    final custom = _useCustom;
    return _send(() async {
      final repo = AppScope.of(context).repo;
      final r = await repo.staffCreate(
        fullName: name,
        kind: _kind,
        stores: [
          for (final e in _stores.entries)
            if (e.value == StaffStoreMode.schedule) e.key
        ],
        support: [
          for (final e in _stores.entries)
            if (e.value == StaffStoreMode.support) e.key
        ],
        // 自訂身分：先建班表上的人和打卡密碼，再產生一組對到這個人的自訂邀請碼
        role: _app && !custom ? _effectiveRole : null,
      );
      if (!custom) return r;
      final person = r.people[widget.current.storeId];
      try {
        if (person == null) throw Exception('message: 找不到剛新增的人，請回名單點他再邀請,');
        final code = await repo.createCustomInvite([widget.current.storeId], name, label,
            permsEffective(Role.parttime, _customPerms),
            mode: 'person', personId: person);
        return StaffCreateResult(people: r.people, pin: r.pin, code: code);
      } catch (e) {
        _inviteErr = friendlyError(e);
        return r;
      }
    });
  }

  /// 送出：送出中整份表單鎖住；成功就換到結果頁
  Future<void> _send(Future<StaffCreateResult> Function() go) async {
    setState(() => _busy = true);
    try {
      final r = await go();
      if (!mounted) return;
      setState(() => _done = r);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 邀請訊息上的身分：自訂的用稱呼
  String get _roleText => _useCustom ? _label.text.trim() : roleLabel(_effectiveRole);

  String get _storeNames => _appOnly
      ? widget.current.storeName
      : [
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
            role: _roleText,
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
              const ButtonSegment(value: StaffStoreMode.support, label: Text(noAutoShiftLabel)),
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

  /// 一家店：排班／只手動排班／只用 App 三選一
  String get _shiftChoice => _appOnly
      ? 'app'
      : _stores[widget.current.storeId] == StaffStoreMode.support
          ? 'support'
          : 'schedule';

  static String _shiftChoiceNote(String v) => switch (v) {
        'app' => '不上班表、不用打卡，只用手機 App（例如會計、另一位老闆）',
        'support' => staffShiftModeNote('off'),
        _ => staffShiftModeNote('on'),
      };

  Widget _shiftPicker() => SizedBox(
        width: double.infinity,
        child: SegmentedButton<String>(
          key: const Key('staff-add-shift'),
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 'schedule', label: Text('排班')),
            ButtonSegment(value: 'support', label: Text(noAutoShiftLabel)),
            ButtonSegment(value: 'app', label: Text('只用 App')),
          ],
          selected: {_shiftChoice},
          onSelectionChanged: (v) => setState(() {
            _appOnly = v.first == 'app';
            if (!_appOnly) {
              _stores[widget.current.storeId] = v.first == 'support' ? StaffStoreMode.support : StaffStoreMode.schedule;
            }
            _storeErr = null;
          }),
        ),
      );

  Widget _roleChips() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final r in [Role.parttime, Role.staff, Role.manager])
            ChoiceChip(
              key: Key('staff-add-role-${r.name}'),
              label: Text(roleLabel(r)),
              selected: !_useCustom && _effectiveRole == r,
              onSelected: (_) => setState(() {
                _role = r;
                _custom = false;
              }),
            ),
          if (_canCustom)
            ChoiceChip(
              key: const Key('staff-add-role-custom'),
              label: const Text('自訂'),
              selected: _useCustom,
              onSelected: (_) => setState(() => _custom = true),
            ),
        ]),
        const SizedBox(height: 4),
        Text(
            _useCustom
                ? '自己決定他能看什麼，例如會計只看錢、外場只看訂位'
                : 'App 裡的身分決定他看得到什麼（店長能排班、看出勤；正職、兼職只看自己的）',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        if (_useCustom) ...[
          const SizedBox(height: 8),
          CustomPermsEditor(
            keyPrefix: 'staff-add',
            label: _label,
            perms: _customPerms,
            preset: _preset,
            labelErr: _labelErr,
            onLabelChanged: () {
              if (_labelErr != null) setState(() => _labelErr = null);
            },
            onToggle: (k, on) => setState(() {
              _customPerms = customPermsToggle(_customPerms, k, on);
              _preset = null;
            }),
            onPreset: (name, perms) => setState(() {
              _customPerms = permsNormalize(Role.parttime, perms);
              _preset = name;
              if (_label.text.trim().isEmpty || customPresets.any((p) => p.$1 == _label.text.trim())) {
                _label.text = name;
                _labelErr = null;
              }
            }),
            onReset: () => setState(() {
              _customPerms = const {};
              _preset = null;
            }),
          ),
        ],
      ]);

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
      _section(only ? '排不排班' : '在哪幾家店上班'),
      if (only) _shiftPicker() else for (final s in stores) _storeRow(s, only: only),
      if (_storeErr != null) FieldNote(_storeErr!),
      const SizedBox(height: 4),
      Text(_shiftChoiceNote(_shiftChoice), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      if (!_appOnly) ...[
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
      ],
      _section(_appOnly ? 'App 裡的身分' : '手機 App'),
      if (!_appOnly)
        SwitchListTile(
          key: const Key('staff-add-app'),
          contentPadding: EdgeInsets.zero,
          value: _app,
          onChanged: (v) => setState(() => _app = v),
          title: const Text('讓他用手機 App'),
          subtitle: Text(_app ? '會產生一組邀請碼，他用邀請碼加入就自動連好，不用再設定' : '不用 App 也能在店裡的平板打卡',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ),
      if (_wantsApp) ...[
        const SizedBox(height: 4),
        _roleChips(),
      ],
      const SizedBox(height: 20),
      if (_appOnly)
        const InfoLine(icon: Icons.send_outlined, text: '會產生一組邀請碼', detail: '他用邀請碼加入 App；不會出現在班表上，也不用打卡')
      else
        const InfoLine(icon: Icons.pin_outlined, text: '會自動產生一組打卡密碼', detail: '每家店都能用同一組，下一步會顯示給你'),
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
            if (_appOnly) '只用 App，不上班表',
            if (_useCustom) _roleText,
            if (!_appOnly && _stores.values.contains(StaffStoreMode.support))
              '$noAutoShiftLabel：${[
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
            Text(_appOnly ? '14 天內有效。他用這組加入 App 就好，不用再設定' : '14 天內有效。他用這組加入，就自動連到「$name」，不用再設定',
                textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ]),
        ),
      ],
      if (_inviteErr != null) ...[
        const SizedBox(height: 12),
        Text('人和打卡密碼新增好了，但邀請碼沒產生（$_inviteErr）。回名單點「$name」，按「邀請他用 App」再試一次。',
            key: const Key('staff-add-invite-failed'),
            style: TextStyle(color: AppColors.warn, fontSize: AppType.small, height: 1.4)),
      ],
      const SizedBox(height: 16),
      Text('${r.pin == null ? '邀請碼' : r.code == null ? '打卡密碼' : '密碼和邀請碼'}只顯示這一次。按下面的按鈕複製，貼到 LINE 傳給他。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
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
