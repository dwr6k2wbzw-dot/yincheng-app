// GPT63U 驗收（掌櫃 12/13，ChatGPT 73 項）修正的單元測試：純文字、純計算的部分
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/stock_count_text.dart';
import 'package:yincheng_ops/widgets/revenue_parts.dart';
import 'package:flutter/painting.dart';

void main() {
  group('#05 營收組成加「未分類」', () {
    const food = RevenuePart('餐食', 1500, Color(0xFF000000));
    test('營收 2,500、只分了餐食 1,500：多一個未分類 1,000', () {
      final p = withUncategorized([food], 2500);
      expect(p.map((x) => (x.label, x.amount)), [('餐食', 1500.0), ('未分類', 1000.0)]);
    });
    test('全部分好了（或差不到 1 元）：不加', () {
      expect(withUncategorized([food], 1500).length, 1);
      expect(withUncategorized([food], 1500.4).length, 1);
    });
  });

  group('#05 客單價寫有客數幾天', () {
    final m = DateTime(2026, 12);
    ({DateTime date, double revenue, int guests, bool event}) d(int day, double rev, int g, {bool event = false, int month = 12}) =>
        (date: DateTime(2026, month, day), revenue: rev, guests: g, event: event);
    test('3 天有營收、只有 1 天有來客數：有客數 1/3 天', () {
      expect(guestDaysNote([d(1, 1000, 2), d(2, 1000, 0), d(3, 500, 0)], m), '有客數 1/3 天');
    });
    test('每天都有填、或都沒填：不寫', () {
      expect(guestDaysNote([d(1, 1000, 2), d(2, 1000, 3)], m), isNull);
      expect(guestDaysNote([d(1, 1000, 0)], m), isNull);
    });
    test('不算活動、不算別的月份', () {
      expect(guestDaysNote([d(1, 1000, 2), d(1, 800, 0, event: true), d(30, 900, 0, month: 11)], m), isNull);
    });
  });

  group('#03 薪資草稿自動重新帶入的鑰匙', () {
    PayrollEstimateRow row(String id, String basis) => PayrollEstimateRow(personId: id, name: id, basis: basis);
    test('缺薪資的人補上時薪：鑰匙變了，會再自動帶一次', () {
      final m = DateTime(2026, 12);
      final before = payrollAutoPrepareKey('s', m, PayrollEstimate([row('a', 'none')]));
      final after = payrollAutoPrepareKey('s', m, PayrollEstimate([row('a', 'schedule')]));
      expect(before == after, isFalse);
    });
    test('沒變：鑰匙一樣，不會一直重帶', () {
      final m = DateTime(2026, 12);
      final e = PayrollEstimate([row('b', 'monthly'), row('a', 'none')]);
      expect(payrollAutoPrepareKey('s', m, e), payrollAutoPrepareKey('s', m, PayrollEstimate([row('a', 'none'), row('b', 'monthly')])));
      expect(payrollAutoPrepareKey('s', m, null), 's-2026-12-');
    });
  });

  group('#11 指定日期提醒的小字照台北時間', () {
    final due = DateTime(2026, 12, 13);
    test('今天下午 3 點前：照舊寫 3 點會通知', () {
      expect(reminderDueNoteFor(due, DateTime(2026, 12, 13, 14, 59)), reminderDueNote);
    });
    test('今天下午 3 點後加今天的：寫只會列在清單、不會再通知', () {
      final t = reminderDueNoteFor(due, DateTime(2026, 12, 13, 15, 0));
      expect(t, contains('已經過了'));
      expect(t, contains('不會再通知'));
      expect(t, isNot(contains('會通知（')));
    });
    test('明天的：照舊；過去的日子：不會再通知', () {
      expect(reminderDueNoteFor(DateTime(2026, 12, 14), DateTime(2026, 12, 13, 20)), reminderDueNote);
      expect(reminderDueNoteFor(DateTime(2026, 12, 12), DateTime(2026, 12, 13, 9)), contains('不會再通知'));
    });
  });

  group('#12 盤點按鈕和說明用同一套字', () {
    test('按鈕：入庫過寫同現在、沒盤過寫確認、其他同上次', () {
      expect(countKeepLabel(hasNow: true, hasLast: true), '同現在');
      expect(countKeepLabel(hasNow: false, hasLast: false), '確認');
      expect(countKeepLabel(hasNow: false, hasLast: true), '同上次');
    });
    test('說明只講這次會出現的按鈕', () {
      final t = countHelpText(['同現在', '確認']);
      expect(t, contains('「同現在」'));
      expect(t, contains('「確認」'));
      expect(t, isNot(contains('同上次')));
      expect(countHelpText(['同上次']), contains('「同上次」照上次盤的量'));
    });
  });
}
