import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/staff_add.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/format.dart';
import 'staff_leave.dart';
import 'staff_screen.dart';

/// 排班人員（班表頁的按鈕，老闆 2026-12-06）：誰排班、正職還是兼職，只看。
/// 老闆 2026-12-12「正職兼職、排不排班只在一個地方改」：要改到「員工」（staff_screen.dart）點那個人。
class ShiftPeopleScreen extends StatefulWidget {
  const ShiftPeopleScreen({super.key, required this.membership});
  final Membership membership;

  @override
  State<ShiftPeopleScreen> createState() => _ShiftPeopleScreenState();
}

class _ShiftPeopleScreenState extends State<ShiftPeopleScreen> {
  List<ShiftPerson>? _people;
  Object? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_people == null && _error == null) _load();
  }

  Future<void> _load() async {
    try {
      final repo = AppScope.of(context).repo;
      final d = await repo.shiftMonth(widget.membership.storeId, DateTime.now());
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

  Future<void> _openStaff() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => StaffScreen(membership: widget.membership)));
    if (mounted) _load();
  }

  /// 只看（老闆 2026-12-12「正職兼職、排不排班只在一個地方改」）：要改點了到員工
  Widget _row(ShiftPerson p) {
    final mode = staffShiftMode(p);
    return ListTile(
      key: Key('shift-person-${p.id}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      title: Text(p.label, style: TextStyle(color: mode == 'off' ? AppColors.muted : null)),
      subtitle: Text(
          [
            p.isFull ? '正職' : '兼職',
            switch (mode) { 'support' => '只來支援', 'off' => '不排班', _ => '排班' },
          ].join('・'),
          key: Key('shift-mode-${p.id}'),
          style: const TextStyle(fontSize: AppType.small)),
      trailing: const Icon(Icons.chevron_right),
      onTap: _openStaff,
    );
  }

  @override
  Widget build(BuildContext context) {
    final people = _people;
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
                  const InfoLine(
                    icon: Icons.info_outline,
                    text: '這裡只看誰排班；要改到「員工」',
                    detail: '正職、兼職決定自動排班怎麼排（正職排滿班、兼職照想上的時段）。'
                        '「只來支援」＝在這家店能打卡、你可以手動排他，自動排班不會排他。'
                        '要改正職兼職、排不排班，到「員工」點那個人改（同一個地方改，不會兩邊不一樣）。已經離職的人不列在這裡。',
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
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const Key('shift-people-staff'),
                    onPressed: _openStaff,
                    icon: const Icon(Icons.badge_outlined),
                    label: const Text('要改：到「員工」點那個人'),
                  ),
                ]),
    );
  }
}
