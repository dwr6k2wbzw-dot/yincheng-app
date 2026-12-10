// 實測 1210 第二批（老闆 2026-12-11 決定的）：#6 月中參考、#9 班表公布狀態、#11 正兼職換班提醒、#21 班別代碼自動取、#25 說明
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/help_topics.dart';
import 'package:yincheng_ops/data/mid_month.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/schedule_health.dart';
import 'package:yincheng_ops/data/schedule_publish.dart';
import 'package:yincheng_ops/data/shift_code_auto.dart';

void main() {
  test('#6 本月損益：這個月還沒過完寫「月中參考」，月底那天、別的月份不寫', () {
    final dec = DateTime(2026, 12);
    expect(midMonthNote(dec, DateTime(2026, 12, 11)), contains('月中參考'));
    expect(midMonthNote(dec, DateTime(2026, 12, 11)), contains('12/11'));
    expect(midMonthNote(dec, DateTime(2026, 12, 31)), isNull);
    expect(midMonthNote(DateTime(2026, 11), DateTime(2026, 12, 11)), isNull);
    expect(midMonthNote(DateTime(2027, 2), DateTime(2027, 2, 27)), isNotNull);
    expect(midMonthNote(DateTime(2027, 2), DateTime(2027, 2, 28)), isNull);
  });

  test('#9 班表公布狀態那一句', () {
    expect(shiftPublishText(const ShiftMonthStatus(), 12), '12 月班表還沒公布');
    final s = ShiftMonthStatus(publishedAt: DateTime(2026, 12, 5, 20, 3), by: '阿公', changedAfter: 2);
    expect(shiftPublishText(s, 12), '12 月班表已公布（12/5 20:03・阿公），之後改了 2 格');
    expect(ShiftMonthStatus.fromJson({'published_at': null}).published, isFalse);
    expect(ShiftMonthStatus.fromJson({'published_at': '2026-12-05T12:03:00Z', 'by': '阿公', 'changed_after': 1}).changedAfter, 1);
  });

  test('#11 正職、兼職互換先提醒；同身分、同一個人不提醒', () {
    final full = ShiftPerson(id: 'f', name: '阿正');
    final full2 = ShiftPerson(id: 'f2', name: '阿明');
    final part = ShiftPerson(id: 'p', name: '小兼', kind: 'part');
    expect(swapKindNote(full, part), allOf(contains('阿正是正職'), contains('小兼是兼職')));
    expect(swapKindNote(part, full), contains('阿正是正職'));
    expect(swapKindNote(full, full2), isNull);
    expect(swapKindNote(full, full), isNull);
  });

  test('#21 班別代碼不填：照上班時間取，不撞已有的、不用 V／O', () {
    expect(autoShiftCode(const [], '18:00-00:30'), 'N');
    expect(autoShiftCode(const ['N', 'N2'], '20:00-02:00'), 'N3');
    expect(autoShiftCode(const ['m'], '09:00-15:00'), 'M2');
    expect(autoShiftCode(const [], '13:00-18:00'), 'D');
    expect(autoShiftCode(const [], '亂打'), 'S');
    expect(RegExp(r'^[A-Z][A-Z0-9]{0,3}[+-]?$').hasMatch(autoShiftCode(const ['D'], '12:00-16:00')), isTrue);
  });

  test('#25 說明找得到「排桌」「試用到期」', () {
    expect(searchFaq('排桌').map((f) => f.$1), contains('訂位怎麼排桌？'));
    expect(searchFaq('到期').map((f) => f.$1), contains('試用到期以後，資料會怎樣？'));
    final trial = helpFaq.firstWhere((f) => f.$1 == '試用到期以後，資料會怎樣？').$2;
    expect(trial, allOf(contains('60 天'), contains('只能看'), contains('14 天'), contains('聯絡開通')));
    expect(trial, isNot(contains('準備中')));
  });
}
