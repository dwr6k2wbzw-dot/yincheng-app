import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/format.dart';
import 'staff_screen.dart';

/// 排班人員（班表頁的按鈕，老闆 2026-12-06）：每個人排班時是正職還是兼職、要不要加入排班。
/// 名字、App 帳號、電話薪資在「員工資料」（staff_screen.dart）；這一頁只管排班會用到的開關，改了馬上存。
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_people == null && _error == null) _load();
  }

  Future<void> _load() async {
    try {
      final d = await AppScope.of(context).repo.shiftMonth(widget.membership.storeId, DateTime.now());
      if (!mounted) return;
      setState(() {
        _people = d.people;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// 只改排班身份、加入排班；其他欄位照原本的送回去（示範版照整筆存，帳號、連結不能掉）
  Future<void> _save(ShiftPerson p, {String? kind, bool? active}) async {
    if (_saving.contains(p.id)) return;
    final np = ShiftPerson(
        id: p.id,
        name: p.name,
        fullName: p.fullName,
        kind: kind ?? p.kind,
        sortOrder: p.sortOrder,
        hireDate: p.hireDate,
        active: active ?? p.active,
        roleCode: p.roleCode,
        userId: p.userId,
        userVerified: p.userVerified,
        linkId: p.linkId);
    setState(() {
      _saving.add(p.id);
      _people = [for (final x in _people!) x.id == p.id ? np : x];
    });
    final repo = AppScope.of(context).repo;
    try {
      await repo.saveShiftPerson(widget.membership.storeId, np);
    } catch (e) {
      if (mounted) {
        showMessage(context, friendlyError(e), error: true);
        setState(() => _people = [for (final x in _people!) x.id == p.id ? p : x]);
      }
    } finally {
      if (mounted) setState(() => _saving.remove(p.id));
    }
  }

  Widget _row(ShiftPerson p) {
    final busy = _saving.contains(p.id);
    return Padding(
      key: Key('shift-person-${p.id}'),
      padding: const EdgeInsets.only(bottom: 8),
      child: SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(p.label,
                  style: TextStyle(
                      fontSize: AppType.title, fontWeight: AppFont.heading, color: p.active ? null : AppColors.muted)),
            ),
            SegmentedButton<String>(
              key: Key('shift-kind-${p.id}'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'full', label: Text('正職')),
                ButtonSegment(value: 'part', label: Text('兼職')),
              ],
              selected: {p.kind},
              onSelectionChanged: busy ? null : (v) => _save(p, kind: v.first),
            ),
          ]),
          // SectionCard 有底色：開關要包一層透明的 Material，點的水波紋才看得到
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile(
              key: Key('shift-active-${p.id}'),
              contentPadding: EdgeInsets.zero,
              value: p.active,
              onChanged: busy ? null : (v) => _save(p, active: v),
              title: const Text('加入排班'),
              subtitle: Text(p.active ? '會出現在班表、自動排班會排他' : '不出現在班表、自動排班不排他（已經排好的月份照樣顯示）',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            ),
          ),
        ]),
      ),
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
                    text: '排班身份、加入排班，改了馬上存',
                    detail: '正職、兼職決定自動排班怎麼排（正職排滿班、兼職照想上的時段）。'
                        '不排班的人關掉「加入排班」，人員不會刪除，之後可以再打開。',
                  ),
                  for (final p in people) _row(p),
                  if (people.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text('還沒有人。', style: TextStyle(color: AppColors.muted)),
                    ),
                  const SizedBox(height: 4),
                  OutlinedButton.icon(
                    key: const Key('shift-people-staff'),
                    onPressed: () async {
                      await Navigator.of(context)
                          .push(MaterialPageRoute(builder: (_) => StaffScreen(membership: widget.membership)));
                      if (mounted) _load();
                    },
                    icon: const Icon(Icons.badge_outlined),
                    label: const Text('新增員工、改名字、App 帳號：到員工資料'),
                  ),
                ]),
    );
  }
}
