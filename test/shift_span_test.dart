// 兩頭班、中間休息（第 6 批 D-05，ops 0367）：時數、顯示、人力檢查都要扣掉中間空班
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/next_shift.dart';
import 'package:yincheng_ops/data/schedule_health.dart';
import 'package:yincheng_ops/data/shift_planner.dart';

void main() {
  const split = '11:00-21:00|180@14:00', rest = '08:00-16:00|30';

  group('ShiftSpan', () {
    test('時數扣掉中間的休息；沒有休息的跟以前一樣', () {
      expect(ShiftMonth.hoursOf('18:00-00:30', const {}), 6.5);
      expect(ShiftMonth.hoursOf('18:00-18:00', const {}), 24);
      expect(ShiftMonth.hoursOf(split, const {}), 7);
      expect(ShiftMonth.hoursOf(rest, const {}), 7.5);
      expect(ShiftMonth.hoursOf('全天', const {'全天': 7}), 7);
      expect(ShiftMonth.hoursOf('25:00-26:00', const {}), 0, reason: '看不懂的不算');
    });
    test('給人看：兩頭班寫兩段，只有休息的寫幾分鐘', () {
      expect(shiftSpanText(split), '11:00–14:00、17:00–21:00');
      expect(shiftSpanText(rest), '08:00–16:00（休 30 分）');
      expect(shiftSpanText('18:00-00:30', dash: '～', nextDay: true), '18:00～隔日 00:30');
      expect(shiftSpanText('17:00-02:00|60@23:30', nextDay: true), '17:00–23:30、隔日 00:30–02:00');
      expect(shiftSpanText('V'), 'V', reason: '不是時間的照原樣');
    });
    test('存進資料庫的三欄，跟讀回來組成的一樣', () {
      for (final s in [split, rest, '18:00-00:30', '22:00-06:00|45@01:30']) {
        final x = ShiftSpan.parse(s)!;
        expect(shiftSpanCode(x.range, x.rest, x.restStart), s);
      }
    });
    test('打兩段合成一個班；對不起來的不收', () {
      ShiftSpan? j(String a, String b) => ShiftSpan.joined(ShiftSpan.parse(a)!, ShiftSpan.parse(b)!);
      expect(j('11:00-14:00', '17:00-21:00')!.code, split);
      expect(j('18:00-23:00', '00:30-02:00')!.code, '18:00-02:00|90@23:00', reason: '第二段過了午夜');
      expect(j('11:00-14:00', '14:00-21:00'), isNull, reason: '中間沒有空');
      expect(j('17:00-21:00', '11:00-14:00')!.code, '17:00-14:00|840@21:00', reason: '倒過來打的是隔天那一段，畫面會寫出算幾小時');
    });
    test('打字：全形、空白、兩段一起打都認得', () {
      expect(normShiftTime(' 11：00～21：00 '), '11:00-21:00');
      expect(twoPartRange('11:00-14:00、17:00-21:00'), isTrue);
      expect(twoPartRange('11:00-14:00 / 17:00-21:00'), isTrue);
      expect(twoPartRange('11:00-14:00'), isFalse);
      expect(manualShiftRange(split)!.preview, '11:00–14:00、17:00–21:00，共 7 小時');
      expect(manualShiftRange('18:00-00:30')!.preview, '18:00 → 隔日 00:30，共 6.5 小時');
    });
  });

  test('資料庫的列：班別、班的時間（舊的資料庫沒有休息那兩欄）', () {
    final o = ShiftMarkOption.fromRow({
      'id': 'x', 'kind': 'code', 'mark': 'F', 'time_range': '11:00-21:00', 'break_minutes': 180, 'break_start': '14:00',
    });
    expect(o.span, split);
    expect(ShiftMarkOption.fromRow({'id': 'x', 'kind': 'code', 'mark': 'B', 'time_range': '18:00-01:00'}).span, '18:00-01:00');
    final v = ShiftMarkTime.fromRow({'mark': 'V', 'weekday': 0, 'time_range': '08:00-16:00', 'break_minutes': 30, 'break_start': null});
    expect(markTimeOn([v], 'V', DateTime(2027, 1, 4)), rest);
  });

  test('營業時間沒人的時段：中間空班那三小時算沒人', () {
    expect(uncoveredTimes('11:00', '21:00', const [split]), ['14:00–17:00']);
    expect(uncoveredTimes('11:00', '21:00', const [split, '13:00-18:00']), isEmpty);
    expect(uncoveredTimes('08:00', '16:00', const [rest]), isEmpty, reason: '休 30 分是輪流休，不算沒人');
  });

  test('下一班幾點下班、補登帶班表時間：照整段的頭尾', () {
    expect(shiftBizMinutes(split), (660, 1260));
    expect(scheduleTimes('F', const {'F': split}), (inH: 11, inM: 0, outH: 21, outM: 0));
    final d = scheduleDiffMinutes(businessDate: DateTime(2027, 1, 4), range: split, punchType: 'out', at: DateTime(2027, 1, 4, 21, 20));
    expect(d, 20);
  });

  test('自動排班：兩頭班的班別照樣對得到兼職時段', () {
    expect(markSlotOf('16:30-22:00', const {'L': '10:30-15:00', 'D': '16:30-22:00', 'F': split}), 'D');
  });

  test('示範版：存了休息，班別、班表時數、停用之後都還在', () async {
    final repo = DemoRepository();
    await repo.saveShiftMarkOption('yc', const ShiftMarkOption(kind: 'code', mark: 'F', timeRange: '11:00-21:00', breakMinutes: 180, breakStart: '14:00'));
    ShiftMarkOption f(ShiftMonth m) => m.options!.allCodes.firstWhere((c) => c.mark == 'F');
    var o = f(await repo.shiftMonth('yc', bizMonth()));
    expect(o.span, split);
    await repo.setShiftMarkOptionHidden(o.id, true);
    o = f(await repo.shiftMonth('yc', bizMonth()));
    expect((o.span, o.hidden), (split, true));
    await repo.saveShiftMarkTime('yc', const ShiftMarkTime(mark: 'V', timeRange: '08:00-16:00', breakMinutes: 30));
    expect((await repo.shiftMarkTimes('yc')).firstWhere((t) => t.mark == 'V' && t.weekday == 0).span, rest);
  });
}
