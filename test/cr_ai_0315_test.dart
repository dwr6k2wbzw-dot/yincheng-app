import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/ai_connect.dart';
import 'package:yincheng_ops/data/booking_assist.dart';

void main() {
  test('NEW-19 未完成才顯示原因，舊資料即使保留原因也不誤報失敗', () {
    final row = <String, dynamic>{
      'id': 1,
      'op': 'UPDATE',
      'table_name': 'work_reminders',
      'undo_note': '已經被改過',
    };
    expect(AiCallChange.fromRow(row).pendingUndoNote, '已經被改過');
    row['undone_at'] = '2026-12-19T01:00:00+08:00';
    expect(AiCallChange.fromRow(row).pendingUndoNote, isNull);
  });

  const row = <String, dynamic>{
    'id': 'test',
    'applied_at': '2026-12-18T22:30:00+08:00',
    'changes': [
      {'op': 'day', 'date': '2026-12-18', 'after': {'closed': true}},
      {'op': 'day', 'date': '2026-12-19', 'after': {'closed': true}},
    ],
  };

  test('NEW-20 舊版資料沒有清單仍可讀取，全部改回不標部分', () {
    const full = {...row, 'undone_at': '2026-12-19T01:00:00+08:00'};
    expect(AssistRecord.fromRow(full).undoSkipped, isEmpty);
    expect(AssistRecord.fromRow({...full, 'undo_skipped': []}).partiallyUndone,
        isFalse);
    expect(AssistRecord.fromRow({...row, 'undo_skipped': ['2026-12-18']}).partiallyUndone,
        isFalse);
  });
}
