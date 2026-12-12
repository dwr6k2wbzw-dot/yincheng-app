import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 兩家店：設定離職＝從員工名單拿掉（老闆 2026-12-12「離職人員改為可以刪除，選項為離職，刪除後舊資料不要動」）。
/// 不是真的刪掉資料列：存最後工作日（shift_people_hr.leave_date），過了那天不再加入排班（active=false），
/// 員工頁把他收進最下面的「已離職」；以前的班表、打卡、薪資、交接、待匯款都照原樣，名字照樣顯示。
/// 公版照舊（名單上標「已離職」，畫面不變）；要給公版也用，把這裡改成 true。
bool get leaveRemovesFromList => !AppConfig.selfSignup;

/// 最後工作日已經過了＝離職、不在員工名單上
bool isDeparted(StaffEntry? e, DateTime today) => e?.leaveDate != null && e!.leaveDate!.isBefore(today);

/// 員工離職（兩份實測 12/9，老闆：之後的班自動清掉、App 帳號和打卡密碼只提醒）：
/// 選最後工作日 → 列出之後排好的班 → 確認後存離職日、清掉那些班；最後工作日已經過了就不再加入排班。
/// 歷史班表、打卡、薪資單都留著；離職日之後的月份資料庫本來就不算薪資（payroll_in_period）。
/// 回傳 true＝設定好了。
///
/// [accountUserId]＋[canStopAccount]（兩家店、老闆）：他有 App 帳號、最後工作日已經過了，可以順手停權（預設打勾）。
/// [accountActive]＝false：帳號已經停權，不再提醒。
Future<bool> showStaffLeaveFlow(BuildContext context,
    {required Membership membership,
    required StaffEntry entry,
    PinStatus? pin,
    String? accountUserId,
    bool? accountActive,
    bool canStopAccount = false}) async {
  final repo = AppScope.of(context).repo;
  final today = bizToday();
  final removes = leaveRemovesFromList;
  final day = await showDatePicker(
    context: context,
    initialDate: today,
    // 兩家店：之前只關掉「顯示在班表」的人，可能好幾個月前就走了，最後工作日可以選更早
    firstDate: removes ? DateTime(today.year - 10) : today.subtract(const Duration(days: 62)),
    lastDate: today.add(const Duration(days: 180)),
    helpText: '${entry.name} 的最後工作日',
  );
  if (day == null || !context.mounted) return false;

  // 之後排好的班：最後工作日那個月到今天之後兩個月。
  // 兩家店只清今天起的（舊資料不動：最後工作日選得比較早，已經過去的班照樣留著）
  final List<({DateTime date, String mark})> later;
  ShiftPerson? person;
  try {
    final r = await laterShifts(repo, membership.storeId, entry.personId, day, today, onlyFromToday: removes);
    later = r.shifts;
    person = r.person;
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return false;
  }
  if (!context.mounted) return false;

  final f = DateFormat('M/d');
  final account = accountUserId ?? entry.userId;
  if (removes) {
    final r = await _removeDialog(context,
        entry: entry,
        day: day,
        today: today,
        later: later,
        hasAccount: account != null && accountActive != false,
        canStopAccount: canStopAccount,
        isOwner: membership.role == Role.owner);
    if (r == null || !context.mounted) return false;
    final ok = await _saveLeave(context, membership, entry, person, day, today, later);
    if (!ok || !context.mounted) return false;
    if (r.stopAccount && account != null) {
      try {
        await repo.updateMember(membership.storeId, account, active: false);
      } catch (e) {
        if (context.mounted) showMessage(context, '已設定離職，但 App 帳號沒有停權成功：${friendlyError(e)}', error: true);
      }
    }
    return true;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('${entry.name} 離職'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('最後工作日：${DateFormat('yyyy/M/d').format(day)}', style: const TextStyle(fontWeight: AppFont.heading)),
          const SizedBox(height: 8),
          Text(later.isEmpty
              ? '之後沒有排好的班。'
              : '之後排好的 ${later.length} 格班會清掉：${later.take(8).map((x) => '${f.format(x.date)} ${x.mark}').join('、')}${later.length > 8 ? '…' : ''}'),
          const SizedBox(height: 8),
          const Text('之前的班表、打卡、薪資單都留著；之後的月份不算薪資、自動排班也不排他。'),
          if (entry.userId != null || pin?.hasPin == true) ...[
            const SizedBox(height: 12),
            Text('還要你自己處理：',
                key: const Key('leave-remind'), style: TextStyle(color: AppColors.warn, fontWeight: AppFont.heading)),
            if (entry.userId != null)
              Text('・他的 App 帳號還能登入，記得到右上角 ⋯ →「成員」把他停權', style: TextStyle(color: AppColors.warn)),
            if (pin?.hasPin == true) Text('・打卡密碼還能用，記得在他的員工資料清掉', style: TextStyle(color: AppColors.warn)),
          ],
        ]),
      ),
      actions: [
        TextButton(key: const Key('leave-cancel'), onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
        FilledButton(key: const Key('leave-go'), onPressed: () => Navigator.pop(c, true), child: const Text('設定離職')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  return _saveLeave(context, membership, entry, person, day, today, later);
}

/// 存離職日、清掉之後的班；最後工作日已經過了就不再加入排班
Future<bool> _saveLeave(BuildContext context, Membership membership, StaffEntry entry, ShiftPerson? person,
    DateTime day, DateTime today, List<({DateTime date, String mark})> later) async {
  final repo = AppScope.of(context).repo;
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
/// [onlyFromToday]：只列今天起的（兩家店：已經過去的格子是舊資料，不動）
Future<({List<({DateTime date, String mark})> shifts, ShiftPerson? person})> laterShifts(
    Repository repo, String storeId, String personId, DateTime last, DateTime today,
    {bool onlyFromToday = false}) async {
  final start = onlyFromToday && last.isBefore(today) ? today.subtract(const Duration(days: 1)) : last;
  final from = DateTime(start.year, start.month);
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
      if (d.isAfter(start) && e.value.isNotEmpty) {
        out.add((date: d, mark: e.value));
      }
    }
  }
  out.sort((a, b) => a.date.compareTo(b.date));
  return (shifts: out, person: person);
}

/// 兩家店的離職確認：會從名單拿掉、舊資料都留著；他有 App 帳號時（老闆、最後工作日已經過了）可以順手停權。
/// 回傳 null＝取消
Future<({bool stopAccount})?> _removeDialog(BuildContext context,
    {required StaffEntry entry,
    required DateTime day,
    required DateTime today,
    required List<({DateTime date, String mark})> later,
    required bool hasAccount,
    required bool canStopAccount,
    required bool isOwner}) {
  final f = DateFormat('M/d');
  final gone = day.isBefore(today); // 最後工作日已經過了：確定後馬上從名單拿掉
  final canStop = hasAccount && canStopAccount && gone;
  var stop = canStop;
  return showDialog<({bool stopAccount})>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text('${entry.name} 離職'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('最後工作日：${DateFormat('yyyy/M/d').format(day)}', style: const TextStyle(fontWeight: AppFont.heading)),
            const SizedBox(height: 8),
            Text(gone ? '確定後，他會從員工名單和排班選單拿掉。' : '${f.format(day)} 過了之後，他會從員工名單和排班選單拿掉；在那之前照常排班、打卡。'),
            const SizedBox(height: 8),
            const Text('以前的班表、打卡、薪資、交接都原樣保留，舊班表上照樣顯示他的名字。', key: Key('leave-keep')),
            if (later.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                  '之後排好的 ${later.length} 格班會清掉：${later.take(8).map((x) => '${f.format(x.date)} ${x.mark}').join('、')}${later.length > 8 ? '…' : ''}'),
            ],
            if (canStop) ...[
              const SizedBox(height: 4),
              CheckboxListTile(
                key: const Key('leave-stop-account'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: stop,
                onChanged: (v) => set(() => stop = v ?? false),
                title: const Text('同時停用他的 App 帳號'),
                subtitle: const Text('停用後他登不進這家店；之後可以恢復', style: TextStyle(fontSize: AppType.small)),
              ),
            ] else if (hasAccount) ...[
              const SizedBox(height: 12),
              Text(
                  !isOwner
                      ? '他的 App 帳號還能登入，請老闆停權'
                      : gone
                          ? '他的 App 帳號還能登入：到員工頁最下面「已離職」點他停權'
                          : '他的 App 帳號還能登入：${f.format(day)} 過了之後，到員工頁最下面「已離職」點他停權',
                  key: const Key('leave-remind'), style: TextStyle(color: AppColors.warn)),
            ],
          ]),
        ),
        actions: [
          TextButton(key: const Key('leave-cancel'), onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(
              key: const Key('leave-go'),
              style: FilledButton.styleFrom(backgroundColor: AppColors.bad),
              onPressed: () => Navigator.pop(c, (stopAccount: stop)),
              child: const Text('確定離職')),
        ],
      ),
    ),
  );
}

/// 讓離職的人回到名單（按錯、回來上班）：清掉離職日、重新加入排班。App 帳號停權了要另外恢復
Future<bool> rejoinStaff(BuildContext context,
    {required Membership membership, required StaffEntry entry, ShiftPerson? person}) async {
  final repo = AppScope.of(context).repo;
  try {
    await repo.saveStaffHr(membership.storeId, entry.personId,
        phone: entry.phone,
        emergencyContact: entry.emergencyContact,
        emergencyPhone: entry.emergencyPhone,
        leaveDate: null);
    if (person != null && !person.active) await repo.saveShiftPerson(membership.storeId, person.asActive());
    markOverviewDataChanged();
    return true;
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return false;
  }
}

/// 同一個人、不再加入排班
ShiftPerson inactiveCopy(ShiftPerson p) => p.asInactive();
