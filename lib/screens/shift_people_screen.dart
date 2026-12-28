import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/staff_add.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/format.dart';
import '../widgets/read_only.dart';
import 'staff_leave.dart';
import 'staff_screen.dart';
import 'package:yincheng_ops/zg_now.dart';

/// 排班人員（班表頁的按鈕，老闆 2026-12-06）：每個人排班／不排班在這裡切。
/// 老闆 2026-12-12 晚上：排不排班改回在這裡改、只分排班／不排班（不排班＝能打卡、自動排班不排他）；
/// 正職兼職、名字到「員工」（staff_screen.dart）點那個人改。
class ShiftPeopleScreen extends StatefulWidget {
  const ShiftPeopleScreen({super.key, required this.membership});
  final Membership membership;

  @override
  State<ShiftPeopleScreen> createState() => _ShiftPeopleScreenState();
}

class _ShiftPeopleScreenState extends State<ShiftPeopleScreen> {
  List<ShiftPerson>? _people;
  Object? _error;
  final _saving = <String>{};

  bool get _canEdit => widget.membership.role == Role.owner || widget.membership.role == Role.manager;

  Future<void> _setMode(ShiftPerson p, bool on) async {
    final np = withShiftMode(p, on);
    setState(() {
      _saving.add(p.id);
      _people = [for (final x in _people!) x.id == p.id ? np : x];
    });
    try {
      await AppScope.of(context).repo.saveShiftPerson(widget.membership.storeId, np);
      markOverviewDataChanged(); // 收費前報告 資料準確性 7：總覽的人事、損益跟著重算
    } catch (e) {
      if (!mounted) return;
      // 只把存失敗的那個人改回去（別人同時改好的不動；Codex P2）
      setState(() => _people = [for (final x in _people!) x.id == p.id ? p : x]);
      showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _saving.remove(p.id));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_people == null && _error == null) _load();
  }

  Future<void> _load() async {
    try {
      final repo = AppScope.of(context).repo;
      final d = await repo.shiftMonth(widget.membership.storeId, zgNow());
      // 已經離職（最後工作日過了）的人不列（老闆 2026-12-12）；讀不到員工資料就照舊全列
      final dir = await repo.staffDirectory(widget.membership.storeId).then<List<StaffEntry>?>((v) => v, onError: (_) => null);
      final today = bizToday();
      if (!mounted) return;
      setState(() {
        _people = [
          for (final p in d.people)
            if (!isDeparted(dir?.where((e) => e.personId == p.id).firstOrNull, today)) p
        ];
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _openStaff(Membership staff) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => StaffScreen(membership: staff)));
    if (mounted) _load();
  }

  Widget _row(ShiftPerson p) {
    final mode = staffShiftMode(p);
    return Padding(
      key: Key('shift-person-${p.id}'),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.label, style: TextStyle(color: mode == 'off' ? AppColors.muted : null)),
            Text(p.isFull ? '正職' : '兼職',
                key: Key('shift-kind-${p.id}'),
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ]),
        ),
        ReadOnlyGate(
          label: '${p.label} 排不排班',
          child: SegmentedButton<String>(
            key: Key('shift-mode-${p.id}'),
            showSelectedIcon: false,
            segments: [
              const ButtonSegment(value: 'on', label: Text('排班')),
              ButtonSegment(value: 'off', label: Text(noAutoShiftLabel)),
            ],
            selected: {mode},
            onSelectionChanged: !_canEdit || _saving.contains(p.id) ? null : (v) => _setMode(p, v.first == 'on'),
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final people = _people, staff = AppScope.of(context).staffPage(widget.membership);
    return Scaffold(
      appBar: AppBar(title: Text(pageTitle('排班人員', widget.membership.storeName))),
      body: _error != null
          ? ErrorView(
              message: friendlyError(_error!),
              onRetry: () {
                setState(() => _error = null);
                _load();
              })
          : people == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
                  InfoLine(
                    icon: Icons.info_outline,
                    text: '只手動排班的員工仍可打卡',
                    detail: staff == null ? '變更會立即儲存。名字、正職兼職請老闆或店長修改。' : '變更會立即儲存。正職、兼職身分請到「員工」修改。',
                  ),
                  if (people.isNotEmpty)
                    SectionCard(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Material(
                        type: MaterialType.transparency,
                        child: Column(children: [
                          for (final (i, p) in people.indexed) ...[
                            if (i > 0) Divider(height: 1, indent: 16, color: AppColors.line),
                            _row(p),
                          ],
                        ]),
                      ),
                    ),
                  if (people.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text('還沒有人。', style: TextStyle(color: AppColors.muted)),
                    ),
                  if (staff != null) ...[
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      key: const Key('shift-people-staff'),
                      onPressed: () => _openStaff(staff),
                      icon: const Icon(Icons.badge_outlined),
                      label: const Text('改名字、正職兼職：到「員工」'),
                    ),
                  ],
                ]),
    );
  }
}
