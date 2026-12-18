// 程式碼檢查第 6 批（ops 0309）：AI 與對外接口在 App 這邊的部分
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/ai_connect.dart';
import 'package:yincheng_ops/data/booking_assist.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/store_docs.dart';
import 'package:yincheng_ops/data/subscription.dart';
import 'package:yincheng_ops/data/support_ticket.dart';

void main() {
  group('CR-AC-21 總成本率用扣掉退款的營收', () {
    test('收 1,000、退 200、食材 400：總成本率 50%（原本 40%）', () {
      final s = summaryFromRows({'revenue': 1000}, {'food_cost': 400, 'total_cost_rate': 0.4, 'misc_cost': 100, 'misc_cost_rate': 0.1},
          DateTime(2026, 12),
          lines: {'refund': 200});
      expect(s.revenue, 800);
      expect(s.totalCostRate, closeTo(0.5, 1e-9));
      expect(s.miscCostRate, closeTo(0.125, 1e-9));
    });
    test('沒有退款：照舊', () {
      final s = summaryFromRows({'revenue': 1000}, {'food_cost': 400, 'total_cost_rate': 0.4}, DateTime(2026, 12));
      expect(s.totalCostRate, closeTo(0.4, 1e-9));
    });
    test('退到沒有營收：不算比率', () {
      final s = summaryFromRows({'revenue': 200}, {'food_cost': 100, 'total_cost_rate': 0.5}, DateTime(2026, 12),
          lines: {'refund': 200});
      expect(s.totalCostRate, isNull);
    });
  });

  test('CR-AI-13 改回的提示：有沒改回的說可以再按一次', () {
    expect(aiUndoMessage(3, 0), '已改回 3 筆');
    expect(aiUndoMessage(0, 2), startsWith('沒有改回任何一筆'));
    expect(aiUndoMessage(1, 1), contains('處理好可以再按一次'));
  });

  test('CR-AI-25 訂位設定改回：過去的日子沒改回要講清楚', () {
    expect(bookingUndoNote({'skipped': <dynamic>[]}), isNull);
    expect(bookingUndoNote(null), isNull);
    expect(bookingUndoNote({'skipped': ['2026-12-18']}), '其他都改回去了；12/18 已經過去，沒辦法改回');
  });

  test('CR-AI-21 上傳超過 3 分鐘還沒開始讀：不要一直轉圈', () {
    StoreDoc doc(String status, DateTime at) => StoreDoc.fromJson({
          'id': 'd', 'store_id': 's', 'title': 't', 'visibility': 'owner', 'storage_path': 's/d.pdf',
          'status': status, 'created_at': at.toUtc().toIso8601String(),
        });
    final now = DateTime(2026, 12, 19, 12);
    expect(doc('pending', now.subtract(const Duration(minutes: 1))).stalled(now), isFalse);
    expect(doc('pending', now.subtract(const Duration(minutes: 4))).stalled(now), isTrue);
    expect(doc('reading', now.subtract(const Duration(minutes: 4))).stalled(now), isFalse);
    expect(doc('ready', now.subtract(const Duration(minutes: 40))).stalled(now), isFalse);
  });

  group('CR-AI-38 能不能恢復店家', () {
    final now = DateTime(2026, 12, 19);
    test('資料庫說不行：不給恢復按鈕', () {
      final s = SubscriptionStatus.fromJson(
          {'managed': true, 'access': 'readonly', 'closing': true, 'delete_after': '2026-12-25T00:00:00Z', 'can_restore': false});
      expect(s.canRestore(now), isFalse);
      expect(subscriptionBanner(s, owner: true, now: now)!.text, isNot(contains('恢復')));
    });
    test('資料庫還沒更新：照刪除日期', () {
      final ok = SubscriptionStatus.fromJson({'managed': true, 'access': 'readonly', 'closing': true, 'delete_after': '2026-12-25T00:00:00Z'});
      expect(ok.canRestore(now), isTrue);
      final late = SubscriptionStatus.fromJson({'managed': true, 'access': 'readonly', 'closing': true, 'delete_after': '2026-12-01T00:00:00Z'});
      expect(late.canRestore(now), isFalse);
    });
  });

  test('CR-AI-22 問這份：帶文件的 id；沒帶的跟以前一樣', () {
    final b = assistantRequestBody(storeId: 's', question: 'q', history: const [], docId: 'd1');
    expect(b['doc_id'], 'd1');
    expect(assistantRequestBody(storeId: 's', question: 'q', history: const []).containsKey('doc_id'), isFalse);
  });
}
