import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/account_delete.dart';

void main() {
  group('刪除帳號（ops 0190）', () {
    test('讀資料庫回的格式', () {
      final c = AccountDeleteCheck.fromJson({
        'allowed': true,
        'blockers': [
          {'store_id': 's1', 'store_name': '甲店', 'reason': 'owner'},
        ],
        'closing_stores': ['乙店'],
      });
      expect(c.allowed, isTrue);
      expect(c.canDelete, isFalse);
      expect(c.blockers.single.storeName, '甲店');
      expect(c.closingStores, ['乙店']);
    });

    test('是唯一的老闆：店要繼續開就移交、不開了就刪除店家，同一家店只寫一次', () {
      const c = AccountDeleteCheck(allowed: true, blockers: [
        (storeId: 's1', storeName: '甲店', reason: 'owner'),
        (storeId: 's2', storeName: '甲店分店', reason: 'owner'),
        (storeId: 's1', storeName: '甲店', reason: 'owner'),
      ]);
      final t = accountDeleteBlockText(c)!;
      expect(t, contains('「甲店」、「甲店分店」唯一的老闆'));
      expect(t, contains('方案與付款 → 老闆與移交'));
      expect(t, contains('刪除店家'));
    });

    test('打卡平板的公用帳號：請老闆先取消', () {
      const c = AccountDeleteCheck(allowed: true, blockers: [(storeId: 's1', storeName: '甲店', reason: 'kiosk')]);
      expect(accountDeleteBlockText(c), contains('設定 → 店裡的平板'));
    });

    test('兩家店那一份（環境沒開放）：不能自己刪', () {
      const c = AccountDeleteCheck(allowed: false);
      expect(c.canDelete, isFalse);
      expect(accountDeleteBlockText(c), contains('不能自己刪除'));
    });

    test('沒有擋的：可以刪', () {
      final c = AccountDeleteCheck.fromJson({'allowed': true, 'blockers': [], 'closing_stores': []});
      expect(c.canDelete, isTrue);
      expect(accountDeleteBlockText(c), isNull);
    });
  });
}
