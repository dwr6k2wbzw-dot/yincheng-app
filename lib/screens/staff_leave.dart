import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 員工離職（兩份實測 12/9，老闆：之後的班自動清掉、App 帳號和打卡密碼只提醒）：
/// 選最後工作日 → 列出之後排好的班 → 確認後存離職日、清掉那些班；最後工作日已經過了就不再加入排班。
/// 歷史班表、打卡、薪資單都留著；離職日之後的月份資料庫本來就不算薪資（payroll_in_period）。
/// 回傳 true＝設定好了。
Future<bool> showStaffLeaveFlow(BuildContext context,
    {required Membership membership,
    required StaffEntry entry,
    PinStatus? pin}) async {
  final repo = AppScope.of(context).repo;
  final today = bizToday();
  final day = await showDatePicker(
    context: context,
    initialDate: today,
    firstDate: today.subtract(const Duration(days: 62)),
    lastDate: today.add(const Duration(days: 180)),
    helpText: '${entry.name} 的最後工作日',
  );
  if (day == null || !context.mounted) return false;

  // 之後排好的班：最後工作日那個月到今天之後兩個月
  final List<({DateTime date, String mark})> later;
  ShiftPerson? person;
  try {
    final r =
        await laterShifts(repo, membership.storeId, entry.personId, day, today);
    later = r.shifts;
    person = r.person;
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return false;
  }
  if (!context.mounted) return false;

  final f = DateFormat('M/d');
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('${entry.name} 離職'),
      content: SingleChildScrollView(
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('最後工作日：${DateFormat('yyyy/M/d').format(day)}',
                  style: const TextStyle(fontWeight: AppFont.heading)),
              const SizedBox(height: 8),
              Text(later.isEmpty
                  ? '之後沒有排好的班。'
                  : '之後排好的 ${later.length} 格班會清掉：${later.take(8).map((x) => '${f.format(x.date)} ${x.mark}').join('、')}${later.length > 8 ? '…' : ''}'),
              const SizedBox(height: 8),
              const Text('之前的班表、打卡、薪資單都留著；之後的月份不算薪資、自動排班也不排他。'),
              if (entry.userId != null || pin?.hasPin == true) ...[
                const SizedBox(height: 12),
                Text('還要你自己處理：',
                    key: const Key('leave-remind'),
                    style: TextStyle(
                        color: AppColors.warn, fontWeight: AppFont.heading)),
                if (entry.userId != null)
                  Text('・他的 App 帳號還能登入，記得到右上角 ⋯ →「成員」把他停權',
                      style: TextStyle(color: AppColors.warn)),
                if (pin?.hasPin == true)
                  Text('・打卡密碼還能用，記得在他的員工資料清掉',
                      style: TextStyle(color: AppColors.warn)),
              ],
            ]),
      ),
      actions: [
        TextButton(
            key: const Key('leave-cancel'),
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消')),
        FilledButton(
            key: const Key('leave-go'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('設定離職')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;

  try {
    await repo.saveStaffHr(membership.storeId, entry.personId,
        phone: entry.phone,
        emergencyContact: entry.emergencyContact,
        emergencyPhone: entry.emergencyPhone,
        leaveDate: day);
    for (final s in later) {
      await repo.setShift(membership.storeId, entry.personId, s.date, null);
    }
    // 最後工作日已經過了：不再加入排班（之前有班的月份照樣看得到他）
    if (day.isBefore(today) && person != null && person.active) {
      await repo.saveShiftPerson(membership.storeId, inactiveCopy(person));
    }
    markOverviewDataChanged(); // 薪資預估跟著變
    return true;
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return false;
  }
}

/// 最後工作日之後排好的班（任何記號都算，休、特休也清），照日期排
Future<({List<({DateTime date, String mark})> shifts, ShiftPerson? person})>
    laterShifts(Repository repo, String storeId, String personId, DateTime last,
        DateTime today) async {
  final from = DateTime(last.year, last.month);
  final to = DateTime(today.year, today.month + 2);
  final out = <({DateTime date, String mark})>[];
  ShiftPerson? person;
  for (var m = from; !m.isAfter(to); m = DateTime(m.year, m.month + 1)) {
    // 每個月讀一次（最多 3～8 個月）
    final sm = await repo.shiftMonth(storeId, m);
    person ??= sm.people.where((p) => p.id == personId).firstOrNull;
    final row = sm.marks[personId] ?? const <int, String>{};
    for (final e in row.entries) {
      final d = DateTime(m.year, m.month, e.key);
      if (d.isAfter(last) && e.value.isNotEmpty) {
        out.add((date: d, mark: e.value));
      }
    }
  }
  out.sort((a, b) => a.date.compareTo(b.date));
  return (shifts: out, person: person);
}

/// 同一個人、不再加入排班
ShiftPerson inactiveCopy(ShiftPerson p) => ShiftPerson(
    id: p.id,
    name: p.name,
    fullName: p.fullName,
    kind: p.kind,
    sortOrder: p.sortOrder,
    hireDate: p.hireDate,
    active: false,
    roleCode: p.roleCode,
    userId: p.userId,
    userVerified: p.userVerified,
    linkId: p.linkId);
