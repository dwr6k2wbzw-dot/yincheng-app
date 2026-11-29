// 兼職預設時段（ops 0174）：讀設定列、設定畫面的一行摘要
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/shift_planner.dart';

void main() {
  const pd = {1: '18:00-01:30', 2: '18:00-01:30', 3: '18:00-01:30', 4: '18:00-01:30', 5: '18:00-02:30', 6: '18:00-02:30', 7: '18:00-01:30'};

  group('讀排班設定列', () {
    test('沒有設定列＝沒設', () => expect(partWeekdayMarksFromRow(null), isEmpty));
    test('資料庫還沒有這一欄＝null（設定畫面不顯示）', () => expect(partWeekdayMarksFromRow({'store_id': 'x', 'prefer_run': 5}), isNull));
    test('星期字串轉數字、不認得的星期略過', () {
      expect(partWeekdayMarksFromRow({'part_weekday_marks': {'1': '18:00-01:30', '6': '18:00-02:30', '9': 'V'}}),
          {1: '18:00-01:30', 6: '18:00-02:30'});
    });
  });

  group('一行摘要', () {
    test('沒設', () => expect(partWeekdaySummary(const {}), '沒設'));
    test('日～四、五六兩組，從週日排起', () => expect(partWeekdaySummary(pd), '日一二三四 18:00~01:30・五六 18:00~02:30'));
    test('只設幾天', () => expect(partWeekdaySummary(const {5: '18:00-02:30'}), '五 18:00~02:30'));
  });

  group('自動排班用哪個', () {
    test('兼職沒設＝預設', () => expect(planWeekdayMarks(part: true, ruleMarks: const [], ruleWeekdayMarks: const {}, partDefault: pd, valid: pd.values.toSet()), pd));
    test('平常時段是個人的、某天指定 V → 那天換成預設', () => expect(
        planWeekdayMarks(part: true, ruleMarks: const ['19:00-01:00'], ruleWeekdayMarks: const {6: 'V'}, partDefault: pd, valid: pd.values.toSet()),
        {6: '18:00-02:30'}));
    test('不在時段清單上的預設不用', () => expect(
        planWeekdayMarks(part: true, ruleMarks: const [], ruleWeekdayMarks: const {}, partDefault: pd, valid: const {'18:00-01:30'}),
        {1: '18:00-01:30', 2: '18:00-01:30', 3: '18:00-01:30', 4: '18:00-01:30', 7: '18:00-01:30'}));
    test('正職不套用', () => expect(planWeekdayMarks(part: false, ruleMarks: const [], ruleWeekdayMarks: const {}, partDefault: pd, valid: pd.values.toSet()), isEmpty));
  });

  group('歷史班表已有該時段，移除後再排', () {
    // 上個月照預設排了 18:00-01:30，之後店長把它從時段清單刪掉
    final hist = [
      {for (var d = 1; d <= 10; d++) d: '18:00-01:30'},
      {11: '19:00-01:00', 12: 'V'},
    ];
    final stale = stalePartDefaults(pd, const ['18:00-02:30', '19:00-01:00']);
    test('失效的預設時段＝不在清單上的那個', () => expect(stale, {'18:00-01:30'}));
    test('隱城：刪掉的預設時段不從歷史帶回來', () => expect(usualWorkMarks(hist, stale: stale), ['19:00-01:00', 'V']));
    test('只剩刪掉的預設時段 → 平常班別空的，排班照預設或 V', () {
      final usual = usualWorkMarks([{1: '18:00-01:30'}], stale: stale);
      expect(usual, isEmpty);
      expect(planWeekdayMarks(part: true, ruleMarks: const [], ruleWeekdayMarks: const {}, partDefault: pd, valid: const {'18:00-02:30', '19:00-01:00', 'V'}),
          {5: '18:00-02:30', 6: '18:00-02:30'});
    });
    test('還在清單上的照舊算', () => expect(usualWorkMarks(hist, stale: stalePartDefaults(pd, pd.values)).first, '18:00-01:30'));
    test('手動填的其他時段（不在清單上、也不是預設）照舊算', () =>
        expect(usualWorkMarks([{1: '20:30-01:00', 2: '20:30-01:00'}], stale: stale), ['20:30-01:00']));
    test('店家沒設預設：沒有失效的，手動時段照舊', () {
      expect(stalePartDefaults(const {}, const []), isEmpty);
      expect(usualWorkMarks([{1: '20:30-01:00'}]), ['20:30-01:00']);
    });
    test('停用的不算', () => expect(usualWorkMarks(hist, hidden: const {'18:00-01:30'}), ['19:00-01:00', 'V']));
    test('小城外（不給 stale）照舊', () => expect(usualWorkMarks([{1: 'B', 2: 'B', 3: '17:00-00:30'}]), ['B', '17:00-00:30']));
  });
}
