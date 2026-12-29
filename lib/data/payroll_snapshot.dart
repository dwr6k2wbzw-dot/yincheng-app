import 'package:flutter/foundation.dart' show mapEquals;

import 'insurance.dart';
import 'payroll_review.dart';
import 'repository.dart';
import 'staff_order.dart';

/// 同一次讀取的薪資和主班表，綁定店別、月份，供帶入、發布、匯出與待匯前核對。
/// estimate：薪資預估（ops 0129）；讀不到（例如資料庫還沒更新）＝null，不影響其他部分
/// insured（公版，修改清單 #59）：每個人在員工資料填的投保級距（勞健保試算用；讀不到＝null，不試算）
/// pensions（ops 0360）：每個人現在的勞退自提（整個月的金額），發布前比草稿用；讀不到的人不在裡面，不比
typedef PayrollSnapshot = ({
  String storeId,
  DateTime month,
  PayrollSettings settings,
  PayrollReport report,
  List<PayrollRow> rows,
  PayrollEstimate? estimate,
  ShiftPlanDraft? plan,
  Map<String, double?>? insured,
  Map<String, double?> pensions,
});

/// 為什麼算不出這個人的完整實發：沒有班表預估或薪率、還沒帶入草稿、缺加班或假日加給明細
enum PayrollGap { noRate, notInDraft, noExtras }

/// 唯讀。從待匯或匯出進來不能觸發補薪率或更新草稿。
Future<PayrollSnapshot> readPayrollSnapshot(Repository repo, String store, DateTime m,
    {bool insuranceCalc = false, PayrollReport? report}) async {
  final r = await Future.wait([
    repo.payrollSettings(store),
    report == null ? repo.payrollReport(store, m) : Future.value(report),
    repo.payrollMonth(store, m),
    repo.payrollEstimate(store, m).then<PayrollEstimate?>((v) => v, onError: (_) => null),
    repo.shiftPlanDraft(store, m).catchError((_) => null),
    // 這個月適用的薪率：公版的投保級距（勞健保試算；照薪率歷史挑，不拿最新的，Codex P2）、勞退自提；讀不到不影響其他部分
    repo.storePayRates(store).then<Map<String, PayRate?>?>(
        (v) => {for (final e in v.entries) e.key: payRateOn(e.value, m)},
        onError: (_) => null),
  ]);
  final settings = r[0] as PayrollSettings;
  final rows = r[2] as List<PayrollRow>;
  final estimate = r[3] as PayrollEstimate?;
  final rates = r[5] as Map<String, PayRate?>?;
  // 看不到薪率的人不列（不比）
  Map<String, double?> pensionsOf(List<PayrollRow> rows) => {
        for (final x in rows)
          if (rates?[x.personId] case final rate?) x.personId: pensionSelfMonth(m, rate, fullTime: x.kind == 'full'),
      };
  return (
    storeId: store,
    month: m,
    settings: settings,
    report: r[1] as PayrollReport,
    // 正職在前（2026-11-28）；沒有薪資資料、不計薪的照舊放後面
    rows: fullTimeFirst(rows, (x) => x.kind == 'full', group: (x) => (x.missingRate, x.exempt)),
    estimate: estimate,
    plan: r[4] as ShiftPlanDraft?,
    insured: insuranceCalc ? rates?.map((k, v) => MapEntry(k, v?.insuredSalary)) : null,
    pensions: pensionsOf(rows),
  );
}

extension PayrollSnapshotReview on PayrollSnapshot {
  int get untimed =>
      estimate?.rows
          .where((x) => x.payType == 'hourly' && !x.hidden && x.basis != 'exempt')
          .fold<int>(0, (sum, x) => sum + x.untimed) ??
      0;

  List<PayrollChange> get changes => payrollScheduleChanges(rows, estimate, settings: settings, pensions: pensions);

  List<PayTypeChange> get switches => payrollTypeChanges(month, rows, estimate);

  // 確認之前別人可能已經改過兩人的明細，實發合計恰好互抵。不能只核對總額。
  Map<String, Record> get _entryVersions => {
        for (final e in rows)
          e.personId: (
            e.updatedAtRaw,
            e.hidden,
            e.exempt,
            e.missingRate,
            e.gross,
            e.extras.cashPaid,
            e.autoHours,
            e.autoDays,
            e.hoursOverride,
            e.daysOverride
          ),
      };

  // 看過差異、打開確認框後若再改班或調薪，也須讓使用者重新確認。
  Map<String, Record> get _reviewInputs => {
        'settings': (settings.otMode, settings.otRate, plan?.updatedAtRaw),
        for (final e in estimate?.rows ?? const <PayrollEstimateRow>[])
          if (!e.hidden && e.basis != 'exempt')
            'shift-${e.personId}': (
              e.basis,
              e.payType,
              e.rate,
              e.schedHours,
              e.schedDays,
              e.schedPaidDays,
              e.untimed,
              e.schedLsa?.toJson().toString(),
              e.days,
              e.payType == 'monthly' ? (e.lsaExtra, e.leave.sick, e.leave.personal) : null,
              pensions[e.personId]
            ),
      };

  // 舊版資料庫或連線異常可能回空陣列，不能解讀成班表完全相同。
  bool get missingEstimate =>
      estimate == null || (estimate!.rows.isEmpty && rows.any((r) => !r.hidden && !r.exempt && !r.missingRate));

  /// 兩邊分別按人員 ID 核對，避免同名、同人數或未帶入的人被當作已核對：算不出完整實發的人和原因
  Map<String, PayrollGap> get gaps {
    final draft = {for (final r in rows) r.personId: r};
    final scheduled = {for (final e in estimate?.rows ?? const <PayrollEstimateRow>[]) e.personId: e};
    final out = <String, PayrollGap>{};
    for (final id in {...draft.keys, ...scheduled.keys}) {
      final r = draft[id], e = scheduled[id];
      if (r?.hidden == true || r?.exempt == true || r?.published == true || e?.hidden == true || e?.basis == 'exempt') {
        continue;
      }
      if (e == null || e.basis == 'none' || e.rate == null || e.payType == null) {
        if (r != null || (e?.schedDays ?? 0) > 0 || (e?.schedHours ?? 0) > 0) out[id] = PayrollGap.noRate;
      } else if (r == null || r.missingRate) {
        out[id] = PayrollGap.notInDraft;
      } else if (r.lsaApplies && !keepScheduleExtras(r) && e.schedLsa == null) {
        out[id] = PayrollGap.noExtras;
      }
    }
    return out;
  }

  /// 已經列進待匯款的草稿，班表、薪率後來又改了：幾個人要再核對、照現在的班表實發會多多少（算不準＝null）。
  /// 都一樣、已經發布、讀不到預估＝null（實測 2026-12-30 A01：班表補了工時，待匯款卻寫沒有薪資要匯）
  ({int people, int? delta})? get recheck {
    if (report.published || missingEstimate) return null;
    final est = {for (final e in estimate!.rows) e.personId: e};
    final cs = changes, sw = switches;
    // 還沒帶入草稿的：時薪、日薪這個月有班才算（先加進來、下個月才上班的人不用提）
    final left = [
      for (final g in gaps.entries)
        if (g.value == PayrollGap.notInDraft)
          if (est[g.key] case final e? when e.payType == 'monthly' || e.schedDays > 0 || e.schedHours > 0) g.key,
    ];
    final who = {...left, for (final c in cs) c.row.personId, for (final s in sw) s.row.personId};
    if (who.isEmpty) return null;
    final sure = left.isEmpty && sw.isEmpty && cs.every((c) => c.projected != null && c.row.gross != null);
    return (people: who.length, delta: sure ? cs.fold<int>(0, (n, c) => n + c.projected! - c.row.gross!.round()) : null);
  }

  /// 首次核對時允許班表有變動，讓使用者看差異。看完再變就不能沿用這次的決定。
  String? reviewError(PayrollSnapshot shown, {required bool afterConfirm}) {
    if (storeId != shown.storeId ||
        month != shown.month ||
        report.status != shown.report.status ||
        report.people != shown.report.people ||
        report.total != shown.report.total ||
        report.visibleTotal != shown.report.visibleTotal ||
        report.missingRate != shown.report.missingRate ||
        !mapEquals(_entryVersions, shown._entryVersions)) {
      return '薪資草稿已變動，請重新確認。';
    }
    if (!report.published && missingEstimate) return '暫時無法核對主班表與薪資，請稍後重試。';
    if (afterConfirm && !mapEquals(_reviewInputs, shown._reviewInputs)) {
      return '班表或薪資剛有變動，請重新核對後再確認。';
    }
    return null;
  }
}
