import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/store_docs.dart';
import 'package:yincheng_ops/data/subscription.dart';

void main() {
  test('0316 CR-AI-38 已載入可恢復的頁面，到期當下與之後都不能恢復', () {
    final until = DateTime.utc(2027, 1, 1);
    final s = SubscriptionStatus.fromJson({
      'managed': true,
      'access': 'readonly',
      'closing': true,
      'delete_after': until.toIso8601String(),
      'can_restore': true,
    });
    expect(s.canRestore(until.subtract(const Duration(seconds: 1))), isTrue);
    expect(s.canRestore(until), isFalse);
    expect(s.canRestore(until.add(const Duration(minutes: 1))), isFalse);
    expect(subscriptionBanner(s, owner: true, now: until)!.text, isNot(contains('恢復')));
  });

  test('0316 NEW-23 匯入舊信依入庫時間等待三分鐘，排序依然用收信日', () {
    final now = DateTime.utc(2026, 12, 19);
    final old = now.subtract(const Duration(days: 90));
    final row = {
      'id': 'd', 'store_id': 's', 'title': 't', 'source': 'email', 'visibility': 'owner',
      'storage_path': 's/d.pdf', 'status': 'pending', 'created_at': old.toIso8601String(),
    };
    final doc = StoreDoc.fromJson({...row, 'queued_at': now.toIso8601String()});
    expect(doc.createdAt.toUtc(), old);
    expect(doc.stalled(now), isFalse);
    expect(doc.stalled(now.add(const Duration(minutes: 3))), isFalse);
    expect(doc.stalled(now.add(const Duration(minutes: 4))), isTrue);
    expect(StoreDoc.fromJson(row).stalled(now), isTrue);
  });
}
