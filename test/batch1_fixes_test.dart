// 兩份實測報告（2026-12-09）第一批：壞掉的地方。桌位畫面會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/batch1_fixes_test.dart
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/screens/reservation_timeline.dart';

void main() {
  group('桌號重複：視窗裡先擋、資料庫擋下的也寫中文', () {
    final tables = [
      const ReservationTable(id: 'a', name: 'A1'),
      const ReservationTable(id: 'b', name: 'B1', deleted: true),
      ReservationTable(id: 'c', name: 'C1', onlyDate: DateTime(2026, 12, 10)),
    ];
    test('每天都有的桌：同名就算重複，改自己不算', () {
      expect(tableNameTaken(tables, 'A1', null), isTrue);
      expect(tableNameTaken(tables, 'A1', null, exceptId: 'a'), isFalse);
    });
    test(
        '刪掉的桌號可以再用', () => expect(tableNameTaken(tables, 'B1', null), isFalse));
    test('只有那天加開的桌：同一天才算重複', () {
      expect(tableNameTaken(tables, 'C1', DateTime(2026, 12, 10)), isTrue);
      expect(tableNameTaken(tables, 'C1', DateTime(2026, 12, 11)), isFalse);
      expect(tableNameTaken(tables, 'C1', null), isFalse);
    });
    test('兩邊都擋：每天都有的、只有一天加開的不能同名（GPT CR-BK-24，2026-12-22）', () {
      final all = [
        const ReservationTable(id: 'a', name: 'A1', seats: 4),
        ReservationTable(id: 'b', name: 'B1', seats: 4, onlyDate: DateTime(2026, 12, 25)),
        ReservationTable(id: 'c', name: 'C1', seats: 4, onlyDate: DateTime(2026, 12, 1)),
      ];
      bool taken(String n, DateTime? only) => tableNameTaken(all, n, only, today: DateTime(2026, 12, 20));
      expect(taken('A1', DateTime(2026, 12, 31)), isTrue, reason: '那天已經有每天都有的 A1');
      expect(taken('B1', null), isTrue, reason: '12/25 會有兩張 B1');
      expect(taken('B1', DateTime(2026, 12, 26)), isFalse);
      expect(taken('C1', null), isFalse, reason: '加開的那天已經過了');
    });
    test('英文系統訊息換成中文', () {
      final m = friendlyError(Exception(
          'duplicate key value violates unique constraint "reservation_tables_store_name_live"'));
      expect(m, contains('桌號'));
      expect(m, isNot(contains('duplicate')));
    });
  });

  test('通知：網路訂位沒有來源寫「訂位頁」，不寫「不明」', () {
    final n = AppNotification.fromRow({
      'id': 1,
      'kind': 'reservation',
      'title': '新訂位',
      'body': '12/10 19:00 王 2 位・來源 不明',
      'created_at': '2026-12-09T10:00:00Z',
    });
    expect(n.body, '12/10 19:00 王 2 位・來源 訂位頁');
  });
}
