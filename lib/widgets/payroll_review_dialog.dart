import 'package:flutter/material.dart';

import '../data/payroll_review.dart';
import '../data/payroll_snapshot.dart';
import '../data/repository.dart';
import '../theme.dart';
import 'format.dart';

const payrollPrepareLabel = '照班表自動帶入薪資';

enum PayrollReviewAction { publish, export, listSalary, markPaid }

enum PayrollDecision { unchanged, keep, update }

String _n(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(v * 10 % 1 == 0 ? 1 : 2);

String? payrollOvertimeMessage(PayrollSnapshot d) {
  if (!d.rows.any((r) => payrollOvertimeChanged(r, d.settings))) return null;
  final rule = d.settings.otMode == 'lsa' ? '加班依勞基法試算' : '月薪、日薪的加班每小時 ${ntdExact(d.settings.otRate)}，時薪的人照自己的時薪';
  return '加班費設定已變更。重新帶入後，$rule。';
}

String payrollTypeMessage(PayTypeChange c) => [
      '${c.row.name}　${payrollTypeLabel(c.row.payType)} ${c.row.baseAmount == null ? '未設定' : ntdExact(c.row.baseAmount!)}'
          ' → ${payrollTypeLabel(c.next)} ${ntdExact(c.nextRate)}',
      if (c.removed.isNotEmpty) '會清除${c.removed.map((e) => '${e.name} ${ntdExact(e.amount)}').join('、')}。',
    ].join('\n');

String payrollChangeMessage(PayrollChange c) {
  final row = c.row, unit = row.payType == 'daily' ? '天' : '小時';
  // 只有月薪的天數、國定假日或勞退自提變了：不用寫班表時數
  final auto = row.payType == 'daily' ? row.autoDays : row.autoHours;
  final source = auto == null ? '草稿（無帶入值）' : '${row.autoSource}帶入';
  final sched = c.text == null || c.previous != c.scheduled || c.extrasChanged;
  return [
    sched ? '${row.name}　$source ${_n(c.previous)} → 主班表 ${_n(c.scheduled)} $unit' : '${row.name}　${c.text}',
    if (sched && c.text != null) c.text!,
    if (sched && c.manual != null) '保留手動調整的 ${_n(c.manual!)} $unit',
    if (c.extrasChanged) '加班或假日加給有變動',
    if (c.projected != null && row.gross != null) '實發 ${ntd(row.gross!)} → 預計 ${ntd(c.projected!)}',
  ].join('\n');
}

/// 兩邊分別按人員 ID 核對，避免同名、同人數或未帶入的人被當作已核對。
List<String> payrollReviewGaps(PayrollSnapshot d) {
  final draft = {for (final r in d.rows) r.personId: r};
  final scheduled = {for (final e in d.estimate!.rows) e.personId: e};
  final gaps = <String>[];
  for (final id in {...draft.keys, ...scheduled.keys}) {
    final r = draft[id], e = scheduled[id];
    if (r?.hidden == true || r?.exempt == true || r?.published == true || e?.hidden == true || e?.basis == 'exempt') {
      continue;
    }
    if (e == null || e.basis == 'none' || e.rate == null || e.payType == null) {
      if (r != null || (e?.schedDays ?? 0) > 0 || (e?.schedHours ?? 0) > 0) {
        gaps.add('${r?.name ?? e!.name}　缺少班表預估或薪率，無法核對實發。');
      }
    } else if (r == null || r.missingRate) {
      final qty = switch (e.payType) {
        'hourly' => '，主班表 ${_n(e.schedHours)} 小時',
        'daily' => '，主班表 ${_n(e.schedPaidDays ?? e.schedDays.toDouble())} 天',
        _ => '',
      };
      gaps.add('${e.name}　尚未帶入薪資草稿，${payrollTypeLabel(e.payType)} ${ntdExact(e.rate!)}$qty。');
    } else if (r.lsaApplies && !keepScheduleExtras(r) && e.schedLsa == null) {
      gaps.add('${r.name}　缺少加班或假日加給明細，無法核對完整實發。');
    }
  }
  return gaps;
}

/// 只顯示看得見的薪資。更新、保留與取消分開處理，關閉視窗視為取消。
Future<PayrollDecision?> reviewPayrollChanges(
  BuildContext context,
  PayrollSnapshot d, {
  required PayrollReviewAction action,
  required String storeName,
  required bool owner,
  bool attendanceEnabled = true,
}) async {
  final changes = d.changes, switches = d.switches;
  final overtimeChange = payrollOvertimeMessage(d);
  final gaps = payrollReviewGaps(d);
  if (changes.isEmpty && switches.isEmpty && overtimeChange == null && gaps.isEmpty) return PayrollDecision.unchanged;
  final marking = action == PayrollReviewAction.markPaid;
  final listing = marking || action == PayrollReviewAction.listSalary;
  final exporting = action == PayrollReviewAction.export;
  final total = d.report.total;
  final rates = {for (final s in d.estimate!.counted) s.personId: s.rate};
  final canSum = owner &&
      gaps.isEmpty &&
      total != null &&
      switches.isEmpty &&
      overtimeChange == null &&
      !d.estimate!.hasHidden &&
      rates.length == d.rows.where((x) => !x.exempt).length &&
      d.untimed == 0 &&
      d.rows.every((x) => !x.hidden && (x.exempt || rates[x.personId] == x.baseAmount)) &&
      changes.every((c) => c.projected != null && c.row.gross != null);
  final delta = canSum ? changes.fold<int>(0, (n, c) => n + c.projected! - c.row.gross!.round()) : null;
  return showDialog<PayrollDecision>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('payroll-review-changes'),
      scrollable: true,
      title: Text(changes.isEmpty ? '薪資或計薪方式有變動' : '有 ${changes.length} 人的班表與薪資草稿不同'),
      content: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('${d.month.year} 年 ${d.month.month} 月・$storeName'),
        if (delta != null && total != null) ...[
          const SizedBox(height: 10),
          Text('目前草稿實發 ${ntd(total)}'),
          Text('更新後預計實發 ${ntd(total + delta)}'),
          Text(delta == 0 ? '預計實發總額不變' : '實發預計${delta > 0 ? '增加' : '減少'} ${ntd(delta.abs())}',
              style: const TextStyle(fontWeight: AppFont.heading)),
          if (attendanceEnabled && d.rows.any((r) => !r.exempt && r.payType == 'monthly' && !r.otManual))
            const Text('月薪加班費先按草稿試算，更新後請再核對新核准的加班。'),
        ],
        if (changes.isNotEmpty)
          ExpansionTile(
            initiallyExpanded: listing || exporting,
            tilePadding: EdgeInsets.zero,
            title: const Text('查看差異'),
            children: [
              for (final c in changes)
                Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Align(alignment: Alignment.centerLeft, child: Text(payrollChangeMessage(c)))),
            ],
          ),
        for (final gap in gaps) Padding(padding: const EdgeInsets.only(top: 10), child: Text(gap)),
        if (overtimeChange != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(overtimeChange)),
        for (final c in switches) Padding(padding: const EdgeInsets.only(top: 10), child: Text(payrollTypeMessage(c))),
        const SizedBox(height: 10),
        if (marking)
          const Text('若還沒匯款，請先取消，回到「薪資」核對。已匯款請依實際匯款金額確認。')
        else if (listing)
          const Text('要更新金額，請先取消，回到「薪資」按「$payrollPrepareLabel」，再列入待匯款。')
        else
          Text('更新後仍是草稿，計薪方式相同時會保留手動時數與天數。${exporting ? "匯出" : "發布"}前請再核對。'),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
        TextButton(
            onPressed: () => Navigator.pop(ctx, PayrollDecision.keep),
            child: Text(exporting ? '保留目前草稿並匯出' : '保留目前草稿，繼續確認')),
        if (!listing)
          FilledButton(
              onPressed: () => Navigator.pop(ctx, PayrollDecision.update), child: const Text(payrollPrepareLabel)),
      ],
    ),
  );
}
