import 'insurance.dart';
import 'payroll.dart';
import 'repository.dart';

/// 把一個人的勞保、健保、眷屬健保換成試算的（第 5 批 F-16：原本要一個一個點進去改）。
/// 其他數字照原本存的送回去；帶讀到的版本，中間被別人改過就不存（丟 [StaleWrite]）。
/// 眷屬人數照原本填的眷屬健保推回。舊的勞健保合計還有金額的人不能用這個（要人看過再改）。
Future<void> savePayrollInsurance(Repository repo, String store, DateTime month, PayrollRow row, InsuranceCalc c) async {
  final version = row.updatedAtRaw;
  if (version == null || version.isEmpty) throw const StaleWrite('讀不到薪資版本，請重讀後再試。');
  final x = row.extras, monthly = row.payType == 'monthly';
  await repo.savePayrollEntry(store, row.personId, month,
      expectUpdatedAt: version,
      days: row.payType == 'daily' ? row.daysOverride : null,
      hours: row.payType == 'hourly' ? row.hoursOverride : null,
      otHours: !monthly ? 0 : row.otMode == 'lsa' ? row.otHours : row.otHours + row.otHours2,
      otHours2: monthly && row.otMode == 'lsa' ? row.otHours2 : 0,
      bonus: row.bonus,
      insurance: row.insurance,
      deduction: row.deduction,
      extras: PayExtras(
          attendanceBonus: x.attendanceBonus,
          laborIns: c.labor.toDouble(),
          healthIns: c.healthPerPerson.toDouble(),
          dependentsIns: c.dependents(c.dependentsFrom(x.dependentsIns)).toDouble(),
          incomeTax: x.incomeTax,
          cashPaid: x.cashPaid,
          items: x.items),
      lsa: row.lsaApplies ? row.lsa : null,
      note: row.note,
      reason: '照試算帶入勞健保');
}

/// 「勞保 738・健保 458・眷屬 916」
String insuranceLine(num labor, num health, num dependents) =>
    '勞保 ${labor.round()}・健保 ${health.round()}${dependents == 0 ? '' : '・眷屬 ${dependents.round()}'}';
