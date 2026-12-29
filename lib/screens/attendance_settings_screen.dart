import 'package:flutter/material.dart';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/time_picker24.dart';
import '../widgets/unsaved_guard.dart';

/// 打卡設定（ops 0163；只有老闆能改）：開不開放打卡、跟班表差幾分鐘算異常、早班排不排在班表上（ops 0386）、
/// 待處理從哪天起列、補登幾次後要老闆核准、店長看不看得到薪資。改了會記在出勤異動紀錄。
class AttendanceSettingsScreen extends StatefulWidget {
  const AttendanceSettingsScreen({super.key, required this.membership, this.embedded = false});
  final Membership membership;

  /// 放在「打卡」那一頁的分頁裡（修改清單 #42）：不另外畫標題列
  final bool embedded;
  @override
  State<AttendanceSettingsScreen> createState() =>
      _AttendanceSettingsScreenState();
}

class _AttendanceSettingsScreenState extends State<AttendanceSettingsScreen> {
  AttendanceSettings? _saved; // 資料庫裡的
  AttendanceSettings? _draft; // 畫面上改到一半的
  String? _loadError;
  bool _started = false;
  bool _busy = false;
  String? _formError;
  final _grace = TextEditingController();
  final _amend = TextEditingController();
  bool _amendUnlimited = false;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;
  bool get _canEdit =>
      (_saved?.canEdit ?? false) && widget.membership.role == Role.owner;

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
    _grace.dispose();
    _amend.dispose();
    super.dispose();
  }

  int _loads = 0;

  Future<void> _load() async {
    final load = ++_loads; // 只認最後一次讀的：先送的晚回來，不能蓋掉已經在改的（GPT 複查 SP30）
    setState(() => _loadError = null);
    try {
      final s = await _repo.attendanceSettings(_store);
      if (!mounted || load != _loads) return;
      setState(() {
        _saved = s;
        _draft = s;
        _grace.text = '${s.graceMin}';
        _amendUnlimited = s.amendOwnerAfter == null;
        _amend.text = '${s.amendOwnerAfter ?? 3}';
        _formError = null;
      });
    } catch (e) {
      if (mounted && load == _loads) setState(() => _loadError = friendlyError(e));
    }
  }

  /// 畫面上的值組成一份設定；打錯就回 null 並把原因寫在表單上
  AttendanceSettings? _collect({bool showError = true}) {
    final d = _draft!;
    final gp = attendanceGraceProblem(_grace.text);
    final ap = _amendUnlimited ? null : attendanceAmendProblem(_amend.text);
    final problem = gp ?? ap;
    if (problem != null) {
      if (showError) setState(() => _formError = problem);
      return null;
    }
    return d.copyWith(
      graceMin: int.parse(_grace.text.trim()),
      amendOwnerAfter: () =>
          _amendUnlimited ? null : int.parse(_amend.text.trim()),
    );
  }

  bool get _dirty {
    final s = _saved;
    if (s == null || _draft == null) return false;
    final c = _collect(showError: false);
    return c == null || c.changesFrom(s).isNotEmpty;
  }

  Future<void> _save() async {
    final next = _collect();
    final before = _saved;
    if (next == null || before == null) return;
    final changes = next.changesFrom(before);
    if (changes.isEmpty) return;
    if (before.enabled && !next.enabled) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('關掉打卡？'),
          content: const Text('關掉之後員工不能打卡、不能申請補登；已經打的卡和紀錄都會留著。'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('關掉')),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() {
      _busy = true;
      _formError = null;
    });
    try {
      await _repo.saveAttendanceSettings(_store, changes);
      notifyAttendanceSettingsSaved(_store);
    } catch (e) {
      if (mounted) setState(() => _formError = friendlyError(e));
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    // 存檔途中老闆已經按返回離開這頁：通知照發（上面），這頁不用再讀（Codex P2）。
    if (!mounted) return;
    await _load();
    if (mounted) showMessage(context, '打卡設定已儲存');
  }

  Future<void> _pickCheckFrom() async {
    final d = _draft!;
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: d.checkFrom ?? DateTime(now.year, now.month, now.day),
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1, now.month, now.day),
      helpText: '待處理從哪天起列',
    );
    if (picked != null) {
      setState(() => _draft = d.copyWith(checkFrom: () => picked));
    }
  }

  /// 幾點以前上班的算早班（早上 8 點到晚上 6 點，跟資料庫同一個範圍）
  Future<void> _pickEarly() async {
    final p = _draft!.earlyBefore!.split(':');
    final t = await pickTime24(context, TimeOfDay(hour: int.parse(p[0]), minute: int.parse(p[1])));
    if (t == null || !mounted) return;
    final m = t.hour * 60 + t.minute;
    if (m < 8 * 60 || m > 18 * 60) {
      showMessage(context, '早班的時間要在早上 8 點到晚上 6 點之間', error: true);
      return;
    }
    final v = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    setState(() => _draft = _draft!.copyWith(earlyBefore: () => v));
  }

  @override
  Widget build(BuildContext context) {
    final d = _draft;
    // 改到一半按返回先問（A-09）
    final body = UnsavedGuard(dirty: () => _canEdit && _dirty, busy: _busy, child: _body(d));
    if (widget.embedded) return body;
    return Scaffold(appBar: AppBar(title: const Text('打卡設定')), body: body);
  }

  Widget _body(AttendanceSettings? d) => d == null
          ? (_loadError != null
              ? ErrorView(message: _loadError!, onRetry: _load)
              : const Center(child: CircularProgressIndicator()))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                InfoLine(
                  icon: Icons.info_outline,
                  text: _canEdit ? '修改會記入出勤異動紀錄' : '僅老闆可修改',
                  detail:
                      '新規則適用於「待處理」、跟班表比對的報表與補登核准。原始打卡紀錄不得修改或刪除。',
                ),
                // 開放打卡只留一個開關，在「開始使用」（老闆 2026-12-12）
                _section(
                  icon: Icons.rule,
                  title: '跟班表比對',
                  children: [
                    TextField(
                      controller: _grace,
                      enabled: _canEdit && !_busy,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (_) => setState(() => _formError = null),
                      decoration: const InputDecoration(
                        labelText: '差幾分鐘以上算異常',
                        suffixText: '分鐘',
                        helperText: '早到、遲到、早退、晚走都照這個算（5～180）',
                      ),
                    ),
                    const SizedBox(height: 6),
                    // 老闆 2026-12-29：沒排在班表上的早班不算異常；同一天後面有排班的，兩段分開算
                    SwitchListTile(
                      key: const Key('att-early'),
                      contentPadding: EdgeInsets.zero,
                      value: d.earlyBefore != null,
                      onChanged: _canEdit && !_busy
                          ? (v) => setState(() => _draft = d.copyWith(earlyBefore: () => v ? _saved?.earlyBefore ?? '16:00' : null))
                          : null,
                      title: const Text('早班不排在班表上'),
                      subtitle: const Text('沒排班的早班打卡不算異常；同一天後面有排班的，兩段分開算',
                          style: TextStyle(fontSize: AppType.small)),
                    ),
                    if (d.earlyBefore != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(children: [
                          Expanded(
                            child: Text('${d.earlyBefore} 以前上班、晚上 8 點以前下班的算早班',
                                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
                          ),
                          if (_canEdit)
                            OutlinedButton(
                                key: const Key('att-early-time'),
                                onPressed: _busy ? null : _pickEarly,
                                child: const Text('改時間')),
                        ]),
                      ),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('待處理從哪天起列'),
                              const SizedBox(height: 2),
                              Text(
                                  d.checkFrom == null
                                      ? '不限（全部都列）'
                                      : DateFormat('yyyy/M/d')
                                          .format(d.checkFrom!),
                                  style: TextStyle(
                                      color: AppColors.muted,
                                      fontSize: AppType.small)),
                            ]),
                      ),
                      if (_canEdit && d.checkFrom != null)
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() =>
                                  _draft = d.copyWith(checkFrom: () => null)),
                          child: const Text('清除'),
                        ),
                      if (_canEdit)
                        OutlinedButton(
                            onPressed: _busy ? null : _pickCheckFrom,
                            child: const Text('選日期')),
                    ]),
                  ],
                ),
                _section(
                  icon: Icons.edit_calendar_outlined,
                  title: '補登',
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _amendUnlimited,
                      onChanged: _canEdit && !_busy
                          ? (v) => setState(() {
                                _amendUnlimited = v;
                                _formError = null;
                              })
                          : null,
                      title: const Text('補登店長都能核准'),
                      subtitle: const Text('關閉後，每人每月超過上限需由老闆核准。',
                          style: TextStyle(fontSize: AppType.small)),
                    ),
                    if (!_amendUnlimited)
                      TextField(
                        controller: _amend,
                        enabled: _canEdit && !_busy,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly
                        ],
                        onChanged: (_) => setState(() => _formError = null),
                        decoration: InputDecoration(
                          labelText: '一個月核准幾次以後要老闆核准',
                          suffixText: '次',
                          helperText: _amendHelper(),
                        ),
                      ),
                  ],
                ),
                // 「店長看得到薪資」移到成員管理（試用報告 2026-12-04：權限開關藏在打卡設定裡、跟邀請時的說明打架）
                _section(
                  icon: Icons.payments_outlined,
                  title: '薪資',
                  children: [
                    Text('店長看不看得到薪資，在「右上角 ⋯ → 員工 → 各身分的預設權限」設定（現在的預設：${d.managerPayroll ? '看得到' : '只有老闆'}）',
                        style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
                  ],
                ),
                if (_formError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 8),
                    child: Text(_formError!,
                        style: TextStyle(
                            color: AppColors.bad, fontWeight: AppFont.label)),
                  ),
                if (_canEdit)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: SizedBox(
                      height: 52,
                      child: FilledButton(
                        onPressed: _busy || !_dirty ? null : _save,
                        child: _busy
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : const Text('儲存'),
                      ),
                    ),
                  ),
              ],
            );

  String _amendHelper() {
    final n = int.tryParse(_amend.text.trim());
    if (n == null || n < 0 || n > 31) return '0～31；0＝每一筆都要老闆核准';
    if (n == 0) return '每一筆補登都要老闆核准';
    return '第 ${n + 1} 次補登起只有老闆能核准';
  }

  Widget _section(
          {required IconData icon,
          required String title,
          required List<Widget> children}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: SectionCard(
          // SwitchListTile 要自己的一層 Material，不然被卡片底色蓋住、除錯版會跳警告
          child: Material(
            type: MaterialType.transparency,
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(icon, color: AppColors.primary, size: 20),
                const SizedBox(width: 8),
                Text(title,
                    style: const TextStyle(
                        fontSize: AppType.title, fontWeight: AppFont.heading)),
              ]),
              const SizedBox(height: 8),
              ...children,
            ]),
          ),
        ),
      );
}
