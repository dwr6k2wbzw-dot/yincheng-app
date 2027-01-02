// 勞健保・勞退公司負擔（掌櫃收費前該做：資料準確性 4，ops 0287）：App 的試算跟資料庫算出來一樣
// （數字跟 ops tests/187_employer_insurance.sql 同一組：勞保局 115.1.1 分擔金額表、健保署 115 年保費負擔表）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/employer_ins.dart';
import 'package:yincheng_ops/data/insurance.dart';
import 'package:yincheng_ops/data/models.dart';

void main() {
  final may = DateTime(2026, 5);

  test('29,500：勞保 2,375、就保 207、職災 56（餐飲 0.19%）、墊償 7、健保 1,428、勞退 1,770', () {
    final c = calcEmployerInsurance(may, 29500, fullTime: true)!;
    expect([c.laborGrade, c.labor, c.employment, c.injury, c.wageFund, c.health, c.pension, c.total],
        [29500, 2375, 207, 56, 7, 1428, 1770, 5843]);
    expect(c.verified, isTrue);
  });

  test('45,800：勞保 3,687、就保 321、健保 2,216，合計 9,070', () {
    final c = calcEmployerInsurance(may, 45800, fullTime: true)!;
    expect([c.labor, c.employment, c.health, c.total], [3687, 321, 2216, 9070]);
  });

  test('60,000：勞保停在 45,800，職災、健保、勞退照 60,800', () {
    final c = calcEmployerInsurance(may, 60000, fullTime: true)!;
    expect([c.laborGrade, c.healthGrade, c.pensionGrade, c.injury, c.pension], [45800, 60800, 60800, 116, 3648]);
  });

  test('部分工時 12,540：勞保照 12,540，健保、職災最低 29,500（D-22：原本職災只算 24 元）', () {
    final c = calcEmployerInsurance(may, 12540)!;
    expect([c.laborGrade, c.healthGrade, c.labor, c.health, c.injury], [12540, 29500, 1009, 1428, 56]);
    // 2027：第 1 級 30,900；勞保表裡留給職訓受訓者的 29,500 不能拿來算職災
    expect(calcEmployerInsurance(DateTime(2027, 2), 12540)!.injury, 59);
    expect(injuryGradesOf(insuranceTableOn(DateTime(2027, 2))!).first, 30900);
  });

  test('2027 年正職填了比第 1 級低的照 30,900 算；2026 年以前、沒填都不算', () {
    final c = calcEmployerInsurance(DateTime(2027, 2), 29500, fullTime: true)!;
    expect(c.laborGrade, 30900);
    expect(c.verified, isTrue, reason: '健保署、勞動部的公告出來、逐級核對過（2027-01-02）');
    expect(calcEmployerInsurance(DateTime(2025, 12), 29500, fullTime: true), isNull);
    expect(calcEmployerInsurance(may, null), isNull);
  });

  test('算進人事的那一筆：關掉自動算、沒人就沒有；有的話是人事、註明以繳費單為準', () {
    const row = EmployerInsRow(personId: 'p', name: '王', insured: 29500, total: 5843);
    final on = EmployerInsMonth(month: may, rows: const [row]);
    final item = employerInsItem(on)!;
    expect(item.category, 'payroll');
    expect(item.amount, 5843);
    expect(item.note, employerInsNote);
    expect(employerInsItem(EmployerInsMonth(month: may, rows: const [row], auto: false)), isNull);
    expect(employerInsItem(EmployerInsMonth(month: may)), isNull);
    expect(employerInsItem(null), isNull);
  });

  test('沒填投保級距的人列出來、不算進合計', () {
    final m = EmployerInsMonth(month: may, rows: const [
      EmployerInsRow(personId: 'a', name: '王', insured: 29500, total: 5843),
      EmployerInsRow(personId: 'b', name: '陳', missing: true),
    ]);
    expect(m.total, 5843);
    expect(m.missingNames, ['陳']);
    expect(m.counted.length, 1);
  });

  test('其他支出自己記了勞健保：提醒可能算兩次（只看人事大項）', () {
    final items = [
      ExpenseItem(id: '1', name: '勞健保 5 月', category: 'payroll', amount: 6000),
      ExpenseItem(id: '2', name: '健保（雜項）', category: 'misc', amount: 100),
      ExpenseItem(id: '3', name: '加班費', category: 'payroll', amount: 3000),
    ];
    expect(manualInsuranceNames(items, const [], may), ['勞健保 5 月']);
  });
}
