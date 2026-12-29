import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/attendance_models.dart' show StaffEntry;
import '../data/data_changes.dart' show markOverviewDataChanged;
import 'attendance_manage_screen.dart' show canEditStaffRate, editStaffPayRate;
import 'members_screen.dart' show invitableRolesIn;
import '../config.dart';
import '../data/invite_link.dart';
import '../data/models.dart';
import '../data/repository.dart' show StaleWrite, friendlyError;
import '../data/staff_add.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/copy_button.dart';
import '../widgets/read_only.dart';
import '../widgets/role_picker.dart';
import '../widgets/unsaved_guard.dart';

/// 新增員工（ops 0252，老闆 2026-12-12「邀請、對應帳號、加入排班這些設定改成簡單易懂」）：
/// 一頁填完：名字、正職兼職、排不排班、要不要 App 帳號。
/// 老闆 2026-12-12 晚上：只加到目前這家店（另一家店的選項拿掉），排班方式只分排班／不排班（不排班＝能打卡、自動排班不排他）。
/// 按「新增」就建立每家店的人、連成同一個人、產生一組各店通用的打卡密碼、要 App 就產生邀請碼（他加入自動對上）。
/// 老闆 2026-12-16「員工那就統一一個 app 成員就好」：員工頁只剩這一個加人的入口，
/// 所以多了「只用 App（不上班表）」和老闆才有的「自訂」身分（原本在「邀請成員」那一頁）。
/// 老闆 2026-12-26（ops 0377）：選了身分，下面直接是這個身分的權限開關；可以只替他調，也可以設為這個身分的預設。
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
  // 老闆 2026-12-16「新增員工的排不排班選項都移除、要不要讓他用 App 的開關也移除，改單純一點」：
  // 只填名字、選身分。每個人都上班表、都有打卡密碼、都產生 App 邀請碼。
  // 兼職→兼職、正職→正職、店長→正職（薪資照這個算）；排不排班之後在「班表 → 排班人員」改
  final _pick = RolePick();
  final _bar = GlobalKey();
  String? _nameErr;
  bool _busy = false;
  bool _started = false;
  StaffCreateResult? _done;
  StaffEntry? _payEntry;
  bool _rateSaved = false;

  // 新增已成功才讀權限，讀取失敗也不能擋住一次性的邀請碼與密碼。
  Future<void> _offerRate(StaffCreateResult created) async {
    final m = widget.current;
    final id = created.people[m.storeId];
    if (!AppConfig.selfSignup || id == null || !m.isManager) return;
    final repo = AppScope.of(context).repo;
    try {
      final staff = await repo.staffDirectory(m.storeId);
      final entry = staff.where((e) => e.personId == id).firstOrNull;
      if (!mounted || entry == null || !canEditStaffRate(context, m, entry)) return;
      setState(() => _payEntry = entry);
    } catch (_) {
      // 之後仍可從員工資料設定薪資。
    }
  }

  Future<void> _setRate(StaffEntry entry) async {
    if (_busy || _rateSaved) return;
    setState(() => _busy = true);
    try {
      final rates = await AppScope.of(context).repo.payRates(entry.personId);
      if (!mounted) return;
      if (rates.isNotEmpty) {
        setState(() => _payEntry = null);
        showMessage(context, '已有薪資紀錄，請從員工資料確認');
        return;
      }
      final ok = await editStaffPayRate(context, membership: widget.current, entry: entry, others: rates);
      if (ok && mounted) setState(() => _rateSaved = true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
  /// 哪一天開始上班（可以不填）：先加人、下個月才上班的，填了就不會算進這個月的薪資（第三份報告 2026-12-30）
  DateTime? _hire;
  Future<void> _setHire(String personId) async {
    final today = bizToday();
    final d = await showDatePicker(
        context: context,
        initialDate: _hire ?? today,
        currentDate: today,
        firstDate: DateTime(today.year - 20),
        lastDate: DateTime(today.year + 1, 12, 31),
        helpText: '哪一天開始上班');
    if (d == null || !mounted || _busy) return;
    final repo = AppScope.of(context).repo, store = widget.current.storeId;
    setState(() => _busy = true);
    try {
      await repo.saveHireDate(store, personId, d, seen: (date: _hire));
      markOverviewDataChanged();
      if (mounted) setState(() => _hire = d);
    } on StaleWrite catch (e) {
      // 別台先改了：換成現在存的那一天，要改再點一次
      final now = await repo.staffDirectory(store).then((l) => l.where((x) => x.personId == personId).firstOrNull, onError: (_) => null);
      if (!mounted) return;
      if (now != null) setState(() => _hire = now.hireDate);
      showMessage(context, e.message, error: true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // 自訂身分：人和打卡密碼建好了，邀請碼沒產生（回名單點他再邀一次）
  String? _inviteErr;

  bool get _owner => widget.current.role == Role.owner;

  /// 薪資上的正職兼職：兼職、自訂算兼職，正職、店長算正職（點人進去可以改）
  String get _kind => _pick.custom || _pick.role == Role.parttime ? 'part' : 'full';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _loadDefaults();
  }

  Future<void> _loadDefaults() async {
    await _pick.load(AppScope.of(context).repo, widget.current.storeId);
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _name.dispose();
    _pick.dispose();
    super.dispose();
  }

  /// 只是點別的身分看看、或開關已經存成預設，沒有東西會不見：直接離開（GPT 驗收 RP26-06）
  bool _dirty() => _done == null && (_name.text.trim().isNotEmpty || _pick.touched);
  bool _setDefault = false; // 這次有設過預設：那一份已經存好了

  /// 替他另外調了什麼（自訂身分整組都是他自己的，不用比）
  Perms get _adjusted => _owner && !_pick.custom ? _pick.draft?.changed(_pick.role) ?? const {} : const {};
  String get _onlyHim => '只有他這樣，其他${roleLabel(_pick.role)}不變';

  Future<void> _create() async {
    if (_busy) return;
    final name = _name.text.trim();
    final label = _pick.label.text.trim();
    var taken = widget.takenNames;
    if (taken.isEmpty && name.isNotEmpty) {
      setState(() => _busy = true); // 讀名單時按鈕先鎖住，連按不會建兩次（Codex P2）
      // 從別的地方直接打開的：自己讀一次這家店班表上的人（讀不到就不比）
      try {
        final m = await AppScope.of(context).repo.shiftMonth(widget.current.storeId, DateTime.now());
        taken = [for (final p in m.people) ...[p.name, if (p.fullName != null) p.fullName!]];
      } catch (_) {}
      if (!mounted) return;
      setState(() => _busy = false);
    }
    final store = widget.current.storeId;
    // 自訂的人多半不排班（例如會計），先放「只手動排班」：能打卡、自動排班不排他
    final custom = _pick.custom;
    final problem = staffAddProblem(
        name: _name.text,
        stores: {store: custom ? StaffStoreMode.support : StaffStoreMode.schedule},
        taken: taken);
    setState(() {
      _nameErr = problem;
      _pick.labelErr = custom && label.isEmpty ? '請填稱呼' : null;
    });
    if (problem != null || _pick.labelErr != null) return;
    final choice = _pick.choice(switches: _owner && !custom, askPayroll: AppConfig.selfSignup && _owner && !custom);
    return _send(() async {
      final repo = AppScope.of(context).repo;
      final r = await repo.staffCreate(
        fullName: name,
        kind: _kind,
        stores: [if (!custom) store],
        support: [if (custom) store],
        // 自訂身分：先建班表上的人和打卡密碼，再產生一組對到這個人的自訂邀請碼
        role: custom ? null : _pick.role,
        managerPayroll: choice.payroll,
        perms: choice.perms,
      );
      if (!custom) return r;
      final person = r.people[store];
      try {
        if (person == null) throw Exception('message: 找不到剛新增的人，請回名單點他再邀請,');
        final code =
            await repo.createCustomInvite([store], name, label, _pick.customState, mode: 'person', personId: person);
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
      _offerRate(r);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true, above: _bar);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 邀請訊息上的身分：自訂的用稱呼
  String get _roleText => _pick.custom ? _pick.label.text.trim() : roleLabel(_pick.role);

  String get _storeNames => widget.current.storeName;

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
      if (r.pin != null) '你的打卡密碼是 ${r.pin}（在店裡的平板輸入就能打卡）。',
    ].join('\n');
  }

  Widget _section(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 20, 0, 8),
        child: Text(t, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, letterSpacing: 1)),
      );

  Widget _form() {
    final role = _pick.role;
    void changed() => setState(() {});
    return Column(children: [
      Expanded(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          TextField(
            key: const Key('staff-add-name'),
            controller: _name,
            enabled: !_busy,
            autofocus: true,
            maxLength: 40,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(labelText: '名字（全名）', errorText: _nameErr, counterText: ''),
            onChanged: (_) => setState(() => _nameErr = null),
          ),
          const InfoLine(
              icon: Icons.send_outlined,
              text: '會產生打卡密碼和 App 邀請碼',
              detail: '使用邀請碼加入後會自動連結。'),
          _section('身分'),
          RolePicker(
            keyPrefix: 'staff-add',
            pick: _pick,
            current: widget.current,
            roles: invitableRolesIn(context, widget.current).reversed.toList(),
            askPayroll: AppConfig.selfSignup && _owner,
            enabled: !_busy,
            onChanged: changed,
            onRetry: _loadDefaults,
          ),
        ]),
      ),
      RolePermsBar(
        key: _bar,
        role: role,
        title: _onlyHim,
        diff: _adjusted,
        onReset: () => setState(() => _pick.draft!.reset(role)),
        onDefault: () async {
          final saved = await saveRoleDefault(context,
              store: widget.current, draft: _pick.draft!, role: role, onReload: _loadDefaults, bar: _bar);
          if (mounted) setState(() => _setDefault |= saved);
        },
        primary: ReadOnlyGate(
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
            _roleText,
            if (_pick.custom) '$noAutoShiftLabel（自動排班不排他）',
          ].join('・'),
          style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      if (_adjusted.isNotEmpty)
        Text('$_onlyHim\n${permSummary(_adjusted, pos: posStoreOf(context))}',
            key: const Key('staff-add-adjusted'), style: TextStyle(color: AppColors.warn, fontSize: AppType.small, height: 1.5)),
      if (r.pin != null) ...[
        _section('打卡密碼'),
        SectionCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SelectableText(r.pin!,
                key: const Key('staff-add-pin'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: AppType.display, fontWeight: FontWeight.w800, letterSpacing: 8)),
            const SizedBox(height: 6),
            Text('在店裡的平板輸入這 4 個數字就能打卡',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ]),
        ),
      ],
      if (r.code != null) ...[
        _section('App 邀請碼'),
        SectionCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SelectableText(inviteCodeText(r.code!),
                key: const Key('staff-add-code'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: AppType.display, fontWeight: FontWeight.w800, letterSpacing: 2)),
            const SizedBox(height: 6),
            Text('14 天內有效。他用這組加入，就自動連到「$name」，不用再設定',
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
      Text('${r.pin == null ? '邀請碼' : r.code == null ? '打卡密碼' : '密碼和邀請碼'}只顯示這一次，請複製後交給本人。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      const SizedBox(height: 8),
      CopyButton(
          key: const Key('staff-add-copy'), text: _message(r), label: '複製給他的訊息', copied: '已複製，貼到 LINE', filled: true),
      const SizedBox(height: 8),
      if (r.people[widget.current.storeId] case final String id)
        ListTile(
          key: const Key('staff-add-hire'),
          contentPadding: EdgeInsets.zero,
          enabled: !_busy,
          leading: const Icon(Icons.event_available_outlined),
          title: Text(_hire == null ? '哪一天開始上班？' : '${_hire!.year} 年 ${_hire!.month} 月 ${_hire!.day} 日開始上班'),
          subtitle: Text(_hire == null ? '還沒填，可以之後再填。填了，那天以前不排班、也不算薪水' : '那天以前不排班、也不算薪水。點一下可以改',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _setHire(id),
        ),
      if (_rateSaved)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text('薪資已儲存', textAlign: TextAlign.center, style: TextStyle(color: AppColors.good)),
        ),
      Row(children: [
        Expanded(
          child: OutlinedButton(
            key: const Key('staff-add-done'),
            onPressed: _busy ? null : () => Navigator.of(context).pop(true),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: Text(_payEntry != null && !_rateSaved ? '稍後再設' : '完成'),
          ),
        ),
        if (_payEntry != null && !_rateSaved) ...[
          const SizedBox(width: 8),
          Expanded(
            child: ReadOnlyGate(
              label: '設定薪資',
              child: OutlinedButton(
                key: const Key('staff-add-pay'),
                onPressed: _busy ? null : () => _setRate(_payEntry!),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                child: const Text('設定薪資'),
              ),
            ),
          ),
        ],
      ]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final done = _done;
    final page = Scaffold(
        appBar: AppBar(
          title: Text(done == null ? '新增員工' : '新增好了'),
          // 新增好了：返回＝完成（名單要重讀）
          leading: done == null ? null : BackButton(onPressed: () { if (!_busy) Navigator.of(context).pop(true); }),
        ),
        // 送出中整份表單不能改（結果頁照送出的內容顯示；Codex P2）
        body: done == null ? AbsorbPointer(absorbing: _busy, child: _form()) : _result(done),
      );
    // 新增好了：任何返回（含手機的返回鍵）都當作完成
    if (done != null) {
      return PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_busy) Navigator.of(context).pop(true);
        },
        child: page,
      );
    }
    return UnsavedGuard(
        dirty: _dirty,
        busy: _busy,
        ask: () => ('還沒新增這位員工，要離開嗎？', '剛剛填的不會留下來。${_setDefault ? '已經設好的預設會留著。' : ''}'),
        child: page);
  }
}
