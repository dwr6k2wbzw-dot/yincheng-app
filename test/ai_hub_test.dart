// 右上角 ⋯ →「AI」：「接到我的 AI」＋「AI 設定」合成一頁（老闆 2026-12-11）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/ai_connect.dart';
import 'package:yincheng_ops/data/repository.dart';

void main() {
  test('雲端程式寫的「AI 設定」換成新的位置', () {
    expect(friendlyError(Exception('message: 讀不到你的 AI 金鑰，請到「AI 設定」重新儲存,')),
        '讀不到你的 AI 金鑰，請到「AI → App 用我的金鑰」重新儲存');
  });

  test('AI 改過的一列：標題、改了哪幾欄（不列更新時間）', () {
    final c = AiCallChange.fromRow({
      'id': 5, 'table_name': 'reservations', 'op': 'UPDATE',
      'old_row': {'guest_name': '王先生', 'party_size': 4, 'updated_at': 'a'},
      'new_row': {'guest_name': '王先生', 'party_size': 6, 'updated_at': 'b'},
    });
    expect(c.opLabel, '修改');
    expect(c.title, '訂位：王先生');
    expect(c.diffs, ['人數 4 → 6']);
    final d = AiCallChange.fromRow({'id': 6, 'table_name': 'x_table', 'op': 'DELETE', 'old_row': {'id': 'r1'}});
    expect(d.title, 'x_table');
    expect(d.opLabel, '刪除');
  });

  test('紀錄：新欄位讀得到，舊資料庫沒有也不壞', () {
    final n = AiConnectLog.fromRow({'created_at': '2026-12-11T05:00:00Z', 'tool': 'write_rows', 'write': true, 'id': 9, 'changes': 2});
    expect(n.hasChanges, isTrue);
    expect(n.toolLabel, '改資料');
    final o = AiConnectLog.fromRow({'created_at': '2026-12-11T05:00:00Z', 'tool': 'query', 'write': false});
    expect(o.hasChanges, isFalse);
  });
}
