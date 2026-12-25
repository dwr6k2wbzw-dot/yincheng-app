// GPT63D 驗收（掌櫃正式版五身分，12/14，ChatGPT 78 分）修正的單元測試：純文字、純計算的部分
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/stock_count_text.dart';
import 'package:yincheng_ops/data/schedule_month_memory.dart';
import 'package:yincheng_ops/widgets/format.dart';

void main() {
  group('#02 成本率只四捨五入一次', () {
    test('營收 2,200、酒水進貨 340：15.5%（資料庫給的是已經四捨五入的 0.1545）', () {
      final s = summaryFromRows({'revenue': 2200}, {'drink_cost': 340, 'total_cost_rate': 0.1545, 'misc_cost': 0, 'misc_cost_rate': 0},
          DateTime(2026, 12));
      expect(s.totalCostRate, closeTo(340 / 2200, 1e-12));
      expect(pct(s.totalCostRate), '15.5%');
    });
    test('資料庫沒給比率（營收 0、沒資料）照舊是 null', () {
      final s = summaryFromRows({'revenue': 0}, {'drink_cost': 340, 'total_cost_rate': null}, DateTime(2026, 12));
      expect(s.totalCostRate, isNull);
      expect(summaryFromRows(null, null, DateTime(2026, 12)).totalCostRate, isNull);
    });
  });

  group('#03 班表記住看到哪個月', () {
    test('30 分鐘內回來照舊停在記住的月份，太久就回到本月', () {
      // 用「下個月」，不寫死月份：原本寫 2027 年 1 月，到了那個月就等於「本月」，整個月都會失敗（程式碼檢查 2026-12-25）
      final t = DateTime(2026, 12, 14, 22), next = DateTime(bizMonth().year, bizMonth().month + 1);
      rememberScheduleMonth('store-x', DateTime(next.year, next.month, 18), now: t);
      expect(scheduleStartMonth('store-x', now: t.add(const Duration(minutes: 5))), next);
      expect(scheduleStartMonth('store-x', now: t.add(const Duration(minutes: 31))), bizMonth());
    });
    test('別家店不受影響', () {
      rememberScheduleMonth('store-a', DateTime(bizMonth().year, bizMonth().month + 3), now: DateTime(2026, 12, 14));
      expect(scheduleStartMonth('store-b', now: DateTime(2026, 12, 14)), bizMonth());
    });
  });

  group('#11 同一天兩次盤點分得出來', () {
    StockCount c(String id, int h, int m) => StockCount(
        id: id,
        bizDate: DateTime(2026, 12, 14),
        countedBy: 'u',
        status: CountStatus.submitted,
        lineCount: 1,
        countedAt: DateTime(2026, 12, 14, h, m));
    test('寫時間和當天第幾次', () {
      final a = c('a', 22, 50), b = c('b', 23, 13);
      expect(stockCountSubtitle(a, [b, a]), '22:50 盤・1 項・當天第 1 次');
      expect(stockCountSubtitle(b, [b, a]), '23:13 盤・1 項・當天第 2 次');
    });
    test('當天只有一次：不寫第幾次', () {
      final a = c('a', 22, 50);
      expect(stockCountSubtitle(a, [a]), '22:50 盤・1 項');
    });
  });

  group('#15 提醒通知照現在的樣子', () {
    test('刪掉了：寫不用做', () {
      expect(reminderNoticeBody('清點玻璃杯', null), contains('已經刪掉了'));
    });
    test('改過名字：寫新名字', () {
      expect(reminderNoticeBody('清點玻璃杯', '清點玻璃杯、冰桶'), startsWith('清點玻璃杯、冰桶（改過名字'));
      // 通知只存前 80 個字：很長的名字前 80 個字一樣不算改過
      final long = '杯' * 90;
      expect(reminderNoticeBody('杯' * 80, long), '杯' * 80);
      expect(reminderNoticeBody('清點玻璃杯', '補冰塊'), contains('補冰塊'));
      expect(reminderNoticeBody('清點玻璃杯', '補冰塊'), contains('原本是「清點玻璃杯」'));
    });
    test('沒改：照原本', () {
      expect(reminderNoticeBody('清點玻璃杯', '清點玻璃杯'), '清點玻璃杯');
    });
  });

  group('#16 已取消的訂位只留電話末 3 碼', () {
    test('只留末 3 碼', () {
      expect(phoneTail('0912-345-678'), '電話尾號 678');
      expect(phoneTail('0912345678'), isNot(contains('0912')));
    });
    test('太短的不露出來', () {
      expect(phoneTail('12'), '電話已隱藏');
    });
  });

  // GPT63E-02：資料庫給的比率已經四捨五入到萬分位，0.1545 要顯示 15.5%；酒水也用金額算
  group('GPT63E-02 百分比與酒水成本率', () {
    test('0.1545 顯示 15.5%', () {
      expect(pct(0.1545), '15.5%');
      expect(pct(-0.1545), '−15.5%');
      expect(pct(0.15444), '15.4%');
    });
    test('酒水成本率用金額除（酒水營收＋專案）', () {
      final s = summaryFromRows({'revenue': 2200, 'drinks_revenue': 2000, 'project_amount': 200},
          {'drink_cost': 340, 'drink_cost_rate': 0.1545, 'total_cost_rate': 0.1545}, DateTime(2026, 12));
      expect(s.drinkCostRate, closeTo(340 / 2200, 1e-12));
      expect(pct(s.drinkCostRate), pct(s.totalCostRate));
    });
  });
}
