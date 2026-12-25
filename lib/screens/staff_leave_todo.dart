import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../data/repository.dart';
import '../data/shift_off_rules.dart' show dayText;
import '../data/staff_leave_todo.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/unsaved_guard.dart';

/// 離職要處理的三件事（D-16）：做完打勾，一個人記在同一份清單，老闆、店長都看得到。
/// 回傳最後的樣子（沒動過＝原本那一份）
Future<StaffLeaveTodo> showStaffLeaveTodo(BuildContext context, StaffLeaveTodo todo) async {
  final repo = AppScope.of(context).repo;
  var t = todo;
  final busy = <String>{};
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: false, // 往下拖不經過「還在存」的判斷
    backgroundColor: AppColors.card,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      Future<void> toggle(String item) async {
        if (busy.contains(item)) return;
        final before = t.tick(item), done = before == null;
        set(() {
          busy.add(item);
          t = t.withTick(item, done ? StaffLeaveTick(zgNow(), '') : null);
        });
        try {
          await repo.setStaffLeaveCheck(t.personId, item, done);
        } catch (e) {
          t = t.withTick(item, before);
          if (c.mounted) showMessage(c, friendlyError(e), error: true);
        }
        busy.remove(item);
        if (c.mounted) set(() {});
      }

      final m = '${t.payMonth.month} 月薪資';
      Widget row(String item, String title, String sub) {
        final tick = t.tick(item);
        return CheckboxListTile(
          key: Key('leave-todo-$item'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: tick != null,
          onChanged: (_) => toggle(item),
          title: Text(title),
          subtitle: Text(
              tick == null ? sub : '${DateFormat('M/d').format(tick.at)}${tick.by.isEmpty ? '' : ' ${tick.by}'} 打勾',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
        );
      }

      // 還在存的時候先不能關：存失敗要在這裡說、把勾拿掉，不能讓員工頁先當成做完了（Codex P2）
      return PopScope(
        canPop: busy.isEmpty,
        child: SafeArea(
         child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SheetTitle('${t.name} 離職，還有這幾件事'),
            Text('最後工作日 ${DateFormat('yyyy/M/d').format(t.leaveDate)}。做完打勾，之後在「員工」點他也看得到。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
            const SizedBox(height: 8),
            row('insurance', '退勞保、健保', '勞保離職當天要退，健保三天內'),
            if (t.specialLeft == null)
              row('leave', '沒休完的特休，折成錢給他', '他的特休沒有在 App 設定過，剩幾天請自己算；有剩的在 ${t.payMonth.month} 月的薪資單加一項收入，沒有剩就直接打勾')
            else if (t.specialLeft! > 0)
              row(
                  'leave',
                  '沒休完的特休 ${dayText(t.specialLeft!)} 天，折成錢給他',
                  t.specialAmount == null
                      ? '在 ${t.payMonth.month} 月的薪資單加一項收入'
                      : '照他的薪資大約 ${ntd(t.specialAmount!)}，在 ${t.payMonth.month} 月的薪資單加一項收入')
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 0, 10),
                child: Row(key: const Key('leave-todo-no-leave'), children: [
                  Icon(Icons.check, size: 20, color: AppColors.good),
                  const SizedBox(width: 20),
                  Expanded(child: Text('特休沒有剩，不用折成錢', style: TextStyle(color: AppColors.muted))),
                ]),
              ),
            row('pay', '最後一個月的薪水', switch (t.payStatus) {
              'published' => '$m單已經發布，錢給他了就打勾',
              'draft' => '$m還沒發布',
              _ => '$m還沒開始算',
            }),
            const SizedBox(height: 12),
            FilledButton(
                key: const Key('leave-todo-close'),
                onPressed: busy.isEmpty ? () => Navigator.pop(c) : null,
                child: Text(busy.isEmpty ? '好' : '儲存中…')),
          ]),
         ),
        ),
      );
    }),
  );
  return t;
}

/// 設定離職之後接著跳出來：讀這個人的清單，讀不到（資料庫還沒更新、沒有權限）就什麼都不做
Future<void> offerStaffLeaveTodo(BuildContext context, String storeId, String personId) async {
  final repo = AppScope.of(context).repo;
  List<StaffLeaveTodo>? all;
  try {
    all = await repo.staffLeaveTodo(storeId);
  } catch (_) {
    return;
  }
  final t = all?.where((x) => x.personId == personId).firstOrNull;
  if (t == null || !context.mounted) return;
  await showStaffLeaveTodo(context, t);
}

/// 時薪的人第一次劃特休：問一天給幾小時（D-23）。原本劃了也不會算錢，沒有人知道。
/// 回傳存好的時數；沒存＝null
Future<double?> askLeaveDayHours(BuildContext context,
    {required String storeId, required String personId, required String name, double? now}) async {
  final repo = AppScope.of(context).repo;
  final start = now ?? 8.0;
  var hours = start;
  var seen = now; // 打開時（或剛剛被別支手機改過之後）是幾小時
  var busy = false;
  String? note;
  final saved = await showDialog<double>(
    context: context,
    builder: (c) => StatefulBuilder(
      // 存好之前不能關、改了沒存先問（Codex P1）
      builder: (c, set) => UnsavedGuard(
       dirty: () => hours != (note == null ? start : seen ?? start),
       busy: busy,
       child: AlertDialog(
        title: Text('$name 休一天特休，給幾小時的薪水？'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('他領時薪，要有時數才算得出特休的錢。一般填他平常一天上幾小時；填一次就好，之後在「員工」點他可以改。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
            const SizedBox(height: 12),
            HoursPicker(value: hours, onChanged: busy ? null : (v) => set(() => hours = v)),
            if (note != null) FieldNote('$note。要改的話再按一次儲存'),
          ]),
        ),
        actions: [
          TextButton(
              key: const Key('leave-hours-later'),
              onPressed: busy ? null : () => Navigator.pop(c),
              child: Text(seen == null ? '之後再填' : '取消')),
          FilledButton(
              key: const Key('leave-hours-save'),
              onPressed: busy
                  ? null
                  : () async {
                      set(() => busy = true);
                      final sent = hours; // 回傳真的存進去的那個數字
                      try {
                        await repo.setLeaveDayHours(storeId, personId, sent, was: seen);
                        markOverviewDataChanged(); // 薪資預估跟著變
                        if (c.mounted) Navigator.pop(c, sent);
                      } on StaleWrite catch (s) {
                        // 別支手機剛填好或改過：換成現在的給他看，要不要改自己決定
                        final all = await repo.leaveDayHours(storeId).catchError((_) => null);
                        if (!c.mounted) return;
                        set(() {
                          busy = false;
                          note = s.message;
                          seen = all?[personId] ?? seen;
                          hours = seen ?? hours;
                        });
                      } catch (e) {
                        if (!c.mounted) return;
                        set(() => busy = false);
                        showMessage(c, friendlyError(e), error: true);
                      }
                    },
              child: Text(busy ? '儲存中…' : '儲存')),
        ],
       ),
      ),
    ),
  );
  // 沒存就關掉，但別支手機剛填好或改過：回那個數字，外面跟著換成新的
  return saved ?? (note == null ? null : seen);
}

/// 一天幾小時：按減、加，一次半小時（0.5～12）；onChanged 是 null＝正在存，先不能按
class HoursPicker extends StatelessWidget {
  const HoursPicker({super.key, required this.value, required this.onChanged});
  final double value;
  final ValueChanged<double>? onChanged;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton.outlined(
            key: const Key('hours-less'), tooltip: '少半小時', onPressed: onChanged == null || value <= 0.5 ? null : () => onChanged!(value - 0.5), icon: const Icon(Icons.remove)),
        SizedBox(
            width: 112,
            child: Text('${dayText(value)} 小時',
                key: const Key('hours-value'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600))),
        IconButton.outlined(
            key: const Key('hours-more'), tooltip: '多半小時', onPressed: onChanged == null || value >= 12 ? null : () => onChanged!(value + 0.5), icon: const Icon(Icons.add)),
      ]);
}

/// 這個人是不是領時薪：看得到薪資就照薪資，看不到就照計薪方式，都沒有就看正職、兼職
bool paidByHour(StaffEntry e) => (e.ratePayType ?? e.payType ?? (e.kind == 'part' ? 'hourly' : 'monthly')) == 'hourly';
