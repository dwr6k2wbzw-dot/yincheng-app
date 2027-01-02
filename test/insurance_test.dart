// 勞健保自付額試算（修改清單 #59）：每一級都跟官方負擔金額表對一次。
// 2026 年的數字抄自高雄醫學大學「115.1.1 起勞保費及健保費被保險人與投保單位負擔金額表」（照勞保局、健保署公告的表）。
//   flutter test --platform chrome test/insurance_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/insurance.dart';

void main() {
  final m2026 = DateTime(2026, 12, 1);

  test('2025 年以前沒有表，不試算；投保薪資沒填也不試算', () {
    expect(calcInsurance(DateTime(2025, 12, 1), 34800), isNull);
    expect(calcInsurance(m2026, null), isNull);
    expect(calcInsurance(m2026, 0), isNull);
  });

  test('2026 勞保自付：每一級都跟官方表一樣（兩段各自四捨五入）', () {
    const official = {
      11100: 277,
      12540: 313,
      13500: 338,
      15840: 396,
      16500: 413,
      17280: 432,
      17880: 447,
      19047: 476,
      20008: 500,
      21009: 525,
      22000: 550,
      23100: 577,
      24000: 600,
      25250: 632,
      26400: 660,
      27600: 690,
      28590: 715,
      29500: 738,
      30300: 758,
      31800: 795,
      33300: 833,
      34800: 870,
      36300: 908,
      38200: 955,
      40100: 1002,
      42000: 1050,
      43900: 1098,
      45800: 1145,
    };
    for (final e in official.entries) {
      final c = calcInsurance(m2026, e.key.toDouble())!;
      expect(c.laborGrade, e.key);
      expect(c.labor, e.value, reason: '勞保 ${e.key}');
    }
    // 超過最高一級：照 45,800
    expect(calcInsurance(m2026, 60000)!.labor, 1145);
    expect(calcInsurance(m2026, 60000)!.laborGrade, 45800);
  });

  test('2026 健保本人：每一級都跟官方表一樣', () {
    const official = {
      29500: 458,
      30300: 470,
      31800: 493,
      33300: 516,
      34800: 540,
      36300: 563,
      38200: 592,
      40100: 622,
      42000: 651,
      43900: 681,
      45800: 710,
      48200: 748,
      50600: 785,
      53000: 822,
      55400: 859,
      57800: 896,
      60800: 943,
      63800: 990,
      66800: 1036,
      69800: 1083,
      72800: 1129,
      76500: 1187,
      80200: 1244,
      83900: 1301,
      87600: 1359,
      92100: 1428,
      96600: 1498,
      101100: 1568,
      105600: 1638,
      110100: 1708,
      115500: 1791,
      120900: 1875,
      126300: 1959,
      131700: 2043,
      137100: 2126,
      142500: 2210,
      147900: 2294,
      150000: 2327,
      156400: 2426,
      162800: 2525,
      169200: 2624,
      175600: 2724,
      182000: 2823,
      189500: 2939,
      197000: 3055,
      204500: 3172,
      212000: 3288,
      219500: 3404,
      228200: 3539,
      236900: 3674,
      245600: 3809,
      254300: 3944,
      263000: 4079,
      273000: 4234,
      283000: 4389,
      293000: 4544,
      303000: 4700,
      313000: 4855,
    };
    expect(insuranceTableOn(m2026)!.healthGrades.length, official.length);
    for (final e in official.entries) {
      final c = calcInsurance(m2026, e.key.toDouble())!;
      expect(c.healthGrade, e.key);
      expect(c.healthPerPerson, e.value, reason: '健保 ${e.key}');
    }
  });

  test('級距：落在兩級之間用高的那一級；健保低於第 1 級用第 1 級；勞保高於 45,800 用 45,800', () {
    final c = calcInsurance(m2026, 35000)!;
    expect(c.laborGrade, 36300);
    expect(c.healthGrade, 36300);
    final part = calcInsurance(m2026, 15000)!; // 部分工時
    expect(part.laborGrade, 15840);
    expect(part.healthGrade, 29500);
    final high = calcInsurance(m2026, 80000)!;
    expect(high.laborGrade, 45800);
    expect(high.healthGrade, 80200);
  });

  test('眷屬：每人跟本人一樣，最多算 3 人；從金額推回人數', () {
    final c = calcInsurance(m2026, 34800)!;
    expect(c.dependents(0), 0);
    expect(c.dependents(2), 1080);
    expect(c.dependents(5), 1620);
    expect(c.dependentsFrom(1080), 2);
    expect(c.dependentsFrom(0), 0);
    // 上個月照 33,300 算的 2 人（1,032），這個月級距變成 34,800 也推得回 2 人
    expect(c.dependentsFrom(1032), 2);
  });

  test('不扣就業保險（65 歲以上、外籍移工）：只剩普通事故那一段', () {
    expect(calcInsurance(m2026, 29500, employment: false)!.labor, 679);
  });

  test('2027：勞保 12%＋就保 1%、第 1 級 30,900（30,300 刪掉）；健保第 1 級 30,900', () {
    final m = DateTime(2027, 1, 1);
    final low = calcInsurance(m, 30300)!;
    expect(low.laborGrade, 30900);
    expect(low.labor, 804); // 742＋62
    expect(low.healthGrade, 30900);
    expect(low.healthPerPerson, 479);
    expect(low.verified, isTrue, reason: '健保署的表出來、逐級核對過（2027-01-02）');
    // 最高級 45,800：每月自付 1,191（新聞：最高多 46 元＝1,145＋46）
    expect(calcInsurance(m, 50000)!.labor, 1191);
    expect(calcInsurance(m2026, 50000)!.verified, isTrue);
  });

  test('2027：正職還填 2026 的 29,500 → 勞保照第 1 級 30,900 算（29,500 只給職訓受訓者、部分工時）', () {
    final m = DateTime(2027, 1, 1);
    final full = calcInsurance(m, 29500, fullTime: true)!;
    expect(full.laborGrade, 30900);
    expect(full.labor, 804);
    expect(full.healthGrade, 30900);
    expect(full.raisedToFirst, isTrue);
    // 兼職照填的級距
    final part = calcInsurance(m, 29500)!;
    expect(part.laborGrade, 29500);
    expect(part.raisedToFirst, isFalse);
    expect(calcInsurance(m, 12000)!.laborGrade, 12540);
    // 已經在第 1 級以上：不動、不提醒
    final ok = calcInsurance(m, 33300, fullTime: true)!;
    expect(ok.laborGrade, 33300);
    expect(ok.raisedToFirst, isFalse);
    // 2026：正職 28,590（2025 的最低工資）照 29,500 算
    expect(calcInsurance(m2026, 28590, fullTime: true)!.labor, 738);
    // 不扣就保也一樣照第 1 級
    expect(calcInsurance(m, 29500, employment: false, fullTime: true)!.labor, 742);
  });

  test('照薪資月份挑投保級距：之後才調的級距不拿來算舊月份（Codex P2）', () {
    PayRate r(DateTime from, double? insured) =>
        PayRate(id: '$from', effectiveFrom: from, payType: 'monthly', amount: 36000, insuredSalary: insured);
    final rates = [r(DateTime(2027, 1, 1), 40100), r(DateTime(2026, 6, 1), 36300), r(DateTime(2026, 12, 15), null)];
    expect(insuredOn(rates, DateTime(2026, 11, 1)), 36300);
    // 12 月月底以前最近的是 12/15 那筆（沒填投保級距）→ null，改照月薪推
    expect(insuredOn(rates, DateTime(2026, 12, 1)), isNull);
    expect(insuredOn(rates, DateTime(2027, 1, 1)), 40100);
    expect(insuredOn(rates, DateTime(2026, 5, 1)), isNull);
    expect(insuredOn(const [], DateTime(2026, 12, 1)), isNull);
  });

  test('示範版：storePayRates 回這家店每個人的薪率歷史', () async {
    final repo = DemoRepository();
    final all = await repo.storePayRates('yc');
    expect(all, isNotEmpty);
    for (final e in all.entries) {
      expect(e.value, await repo.payRates(e.key));
    }
  });
}
