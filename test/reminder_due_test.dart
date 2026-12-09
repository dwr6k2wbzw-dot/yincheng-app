// 指定日期的提醒到那天主動通知（ops 0228，老闆 2026-12-09）：「一次」改名「指定日期」、說明寫幾點通知
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/line_notify_events.dart';
import 'package:yincheng_ops/data/models.dart';

void main() {
  WorkReminder once(DateTime? due) => WorkReminder(id: 'r', title: '收澄清荔枝', repeat: 'once', dueDate: due, startDate: DateTime(2026, 12, 1));

  test('指定日期的提醒：清單寫那天的日期，沒有日期寫「指定日期」', () {
    expect(once(DateTime(2026, 12, 15)).repeatLabel, '12/15');
    expect(once(null).repeatLabel, '指定日期');
  });

  test('說明寫下午 3 點會通知', () {
    expect(reminderDueNote, contains('下午 3 點'));
    expect(reminderDueNote, contains('小鈴鐺'));
  });

  test('LINE 通知設定：提醒那格寫指定日期當天也發', () {
    final e = lineNotifyEvents.firstWhere((x) => x.key == 'reminder');
    expect(e.label, '提醒');
    expect(e.detail, contains('指定日期'));
  });
}
