// 省流量、讀得完整的小工具（100 家店壓力測試，2026-12-23）。
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestClient;

import 'models.dart';

/// 標題列上那種「只顯示一個數字、每 2 分鐘看一次」的資料：先問代號（ops 0358），代號沒變就不重抓整份。
/// 代號是 null（示範版、資料庫還沒更新）就照舊每次重抓。
class StampedLoad<T extends Object> {
  T? value;
  String? _stamp;

  /// 回 true＝抓了新的一份；false＝沒變，沿用 [value]。失敗會往外丟，[value] 留著上一次的。
  /// 一定是先問代號、再讀內容：中間有人改了，記下的是舊代號，下一次問就會發現。
  Future<bool> refresh(Future<String?> Function() stamp, Future<T> Function() load) async {
    final s = await stamp();
    if (s != null && s == _stamp && value != null) return false;
    value = await load();
    _stamp = s;
    return true;
  }
}

/// 一頁一頁讀到完。伺服器一次給的列數有上限（最少 1,000，超過的不會說），所以不到 1,000 列才算最後一頁。
/// [page] 一定要照固定順序排好，不然頁跟頁之間會漏掉或重複。
Future<List<Map<String, dynamic>>> readAllPages(Future<List<Map<String, dynamic>>> Function(int from, int to) page,
    {int size = 5000}) async {
  final out = <Map<String, dynamic>>[];
  while (true) {
    final rows = await page(out.length, out.length + size - 1);
    out.addAll(rows);
    if (rows.length < 1000) return out;
  }
}

/// 提醒和打勾。打勾只要 [HandoverBoard.doneDays] 那幾天的：指定日期的提醒會越積越多，日期分批問，網址才不會太長；
/// 那幾天裡每天、每週提醒的勾也會一起回來，所以每一批都要讀到完（Codex P2）
Future<(List<WorkReminder>, List<ReminderDone>)> loadReminders(PostgrestClient db, String storeId, DateTime today) async {
  final rows = await db.from('work_reminders').select().eq('store_id', storeId).order('created_at', ascending: true);
  final reminders = rows.map(WorkReminder.fromRow).toList();
  String day(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';
  final days = HandoverBoard.doneDays(reminders, today).map(day).toList();
  final done = <ReminderDone>[];
  for (var i = 0; i < days.length; i += 200) {
    final part = days.skip(i).take(200).toList();
    final marks = await readAllPages((from, to) async => await db.from('reminder_done').select().eq('store_id', storeId)
        .inFilter('occurrence', part).order('reminder_id', ascending: true).order('occurrence', ascending: true).range(from, to));
    done.addAll(marks.map(ReminderDone.fromRow));
  }
  return (reminders, done);
}
