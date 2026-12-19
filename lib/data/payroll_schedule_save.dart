import 'repository.dart';

/// 整批帶入時用確認清單的原始版本逐人存。任何一筆衝突都交由畫面停下、重讀。
Future<void> savePayrollScheduleRow(
    Repository repo, String store, DateTime month, PayrollRow row, ScheduleFill fill) async {
  final version = row.updatedAtRaw;
  if (version == null || version.isEmpty) throw const StaleWrite('讀不到薪資版本，請重讀後再試。');
  await repo.savePayrollEntry(store, row.personId, month,
      expectUpdatedAt: version,
      days: row.payType == 'daily' ? fill.value : null,
      hours: row.payType == 'hourly' ? fill.value : null,
      bonus: row.bonus,
      insurance: row.payType == 'daily' ? 0 : row.insurance,
      deduction: row.deduction,
      extras: row.extras,
      lsa: !row.lsaApplies ? null : keepScheduleExtras(row) ? row.lsa : fill.lsa ?? row.lsa,
      note: row.note,
      reason: '照班表一次帶入');
}
