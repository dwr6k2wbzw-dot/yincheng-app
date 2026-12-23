// 100 家店壓力測試（2026-12-23）找到的：清單超過 1,000 列會不出聲地少掉、每 2 分鐘整份重抓太浪費、
// 指定日期的提醒做完 62 天後會變回沒做
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestClient;
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/polling.dart';

void main() {
  group('一頁一頁讀到完', () {
    // 假的伺服器：共 total 列，一次最多給 cap 列（超過的不會說）
    Future<(List<int>, int)> read(int total, int cap) async {
      var calls = 0;
      final rows = await readAllPages((from, to) async {
        calls++;
        final want = to - from + 1;
        final n = (total - from).clamp(0, want < cap ? want : cap);
        return [for (var i = 0; i < n; i++) {'i': from + i}];
      });
      return ([for (final r in rows) r['i'] as int], calls);
    }

    test('一列不少、不重複：伺服器上限 1,000 或 2 萬都一樣', () async {
      for (final cap in [1000, 5000, 20000]) {
        for (final total in [0, 1, 999, 1000, 1001, 2914, 5000, 5001, 12345]) {
          final (rows, _) = await read(total, cap);
          expect(rows, [for (var i = 0; i < total; i++) i], reason: '共 $total 列、上限 $cap');
        }
      }
    });

    test('沒幾列的只問一次', () async {
      expect((await read(300, 1000)).$2, 1);
      expect((await read(0, 1000)).$2, 1);
    });
  });

  group('先問有沒有變，沒變就不重抓', () {
    test('代號一樣：不重抓、沿用上一份；代號變了：重抓', () async {
      final l = StampedLoad<String>();
      var stamp = 'a', loads = 0;
      Future<bool> go() => l.refresh(() async => stamp, () async => '第 ${++loads} 份');
      expect(await go(), isTrue);
      expect(l.value, '第 1 份');
      expect(await go(), isFalse);
      expect(await go(), isFalse);
      expect((l.value, loads), ('第 1 份', 1));
      stamp = 'b';
      expect(await go(), isTrue);
      expect(l.value, '第 2 份');
    });

    test('問不到代號（示範版、資料庫還沒更新）：照舊每次重抓', () async {
      final l = StampedLoad<int>();
      var loads = 0;
      for (var i = 0; i < 3; i++) {
        expect(await l.refresh(() async => null, () async => ++loads), isTrue);
      }
      expect(l.value, 3);
    });

    test('斷線：錯誤往外丟，畫面留著上一份；連上之後照樣會重抓', () async {
      final l = StampedLoad<String>();
      await l.refresh(() async => 'a', () async => '舊的');
      await expectLater(l.refresh(() async => throw Exception('沒網路'), () async => '不會讀到'), throwsException);
      await expectLater(l.refresh(() async => 'b', () async => throw Exception('讀到一半斷了')), throwsException);
      expect(l.value, '舊的');
      expect(await l.refresh(() async => 'b', () async => '新的'), isTrue, reason: '上次沒讀成，代號不能先記下來');
      expect(l.value, '新的');
    });

    test('問完代號、讀內容之前有人改了：下一次問就會發現', () async {
      final l = StampedLoad<String>();
      var stamp = 'a', content = '改之前';
      await l.refresh(() async {
        final s = stamp;
        stamp = 'b'; // 這時候有人改了
        content = '改之後';
        return s;
      }, () async => content);
      expect(l.value, '改之後');
      expect(await l.refresh(() async => stamp, () async => content), isTrue);
    });
  });

  group('提醒的打勾要讀哪幾天', () {
    WorkReminder r(String id, String repeat, {DateTime? due, int? weekday, int? monthDay, bool active = true}) => WorkReminder(
        id: id, title: id, repeat: repeat, dueDate: due, weekday: weekday, monthDay: monthDay, startDate: DateTime(2026, 1, 1), active: active);
    final today = DateTime(2026, 12, 23); // 週三
    final list = [
      r('每天', 'daily'),
      r('每週一', 'weekly', weekday: 1),
      r('每月 31 號', 'monthly', monthDay: 31),
      r('繳年費', 'once', due: DateTime(2026, 8, 10)),
      r('還沒到', 'once', due: DateTime(2027, 3, 20)),
      r('停用的', 'once', due: DateTime(2026, 2, 2), active: false),
    ];

    test('每個提醒最近一次的那天；很久以前的指定日期也要讀，還沒到的、停用的不用', () {
      expect(HandoverBoard.doneDays(list, today),
          {DateTime(2026, 12, 23), DateTime(2026, 12, 21), DateTime(2026, 11, 30), DateTime(2026, 8, 10)});
      expect(HandoverBoard.doneDays(const [], today), isEmpty);
    });

    test('四個多月前做完的「指定日期」提醒，不會變回沒做', () {
      final days = HandoverBoard.doneDays(list, today);
      // 資料庫裡的打勾：只有「要讀的那幾天」會讀回來
      final rows = [
        ReminderDone('繳年費', DateTime(2026, 8, 10), 'u', '阿明', DateTime(2026, 8, 10, 15)),
        ReminderDone('每週一', DateTime(2026, 12, 21), 'u', '阿明', DateTime(2026, 12, 21, 15)),
        ReminderDone('每月 31 號', DateTime(2026, 11, 30), 'u', '阿明', DateTime(2026, 11, 30, 15)),
      ].where((d) => days.contains(d.occurrence));
      final b = HandoverBoard(const [], list, {for (final d in rows) d.key: d}, const [], const {});
      expect([for (final x in b.todayItems(today)) x.$1.id], ['每天']);
      expect(b.pendingCount(today), 1);
    });

    test('指定日期的提醒做了 300 個、每天還有 6 個：勾超過 1,000 筆也讀得完，不會有做完的變回沒做（Codex P2）', () async {
      String d(DateTime x) => '${x.year}-${'${x.month}'.padLeft(2, '0')}-${'${x.day}'.padLeft(2, '0')}';
      final due = [for (var i = 1; i <= 300; i++) DateTime(2026, 12, 23 - i)];
      Map<String, Object?> reminder(String id, String repeat, [DateTime? day]) => {
            'id': id, 'title': id, 'repeat': repeat, 'due_date': day == null ? null : d(day), 'start_date': '2025-01-01',
            'active': true, 'created_at': '2025-01-01T00:00:00Z', //
          };
      Map<String, Object?> mark(String id, DateTime day) =>
          {'reminder_id': id, 'occurrence': d(day), 'done_by': 'u', 'done_name': '陳小安', 'done_at': '2026-12-01T00:00:00Z'};
      final marks = [
        for (final (i, x) in due.indexed) mark('once${'$i'.padLeft(3, '0')}', x),
        for (var k = 0; k < 6; k++) ...[for (final x in due) mark('daily$k', x)],
      ]..sort((a, b) => '${b['reminder_id']}${b['occurrence']}'.compareTo('${a['reminder_id']}${a['occurrence']}'));
      var longest = 0;
      final client = MockClient((req) async {
        final q = req.url.queryParameters;
        expect(q['store_id'], 'eq.store-a');
        if ('${req.url}'.length > longest) longest = '${req.url}'.length;
        List rows;
        if (req.url.path == '/work_reminders') {
          rows = [
            for (final (i, x) in due.indexed) reminder('once${'$i'.padLeft(3, '0')}', 'once', x),
            for (var k = 0; k < 6; k++) reminder('daily$k', 'daily'),
          ];
        } else {
          expect(req.url.path, '/reminder_done');
          expect(q['order'], startsWith('reminder_id.desc'), reason: '要有固定順序，頁跟頁之間才不會漏');
          final days = q['occurrence']!;
          final from = int.parse(q['offset'] ?? '0');
          rows = [for (final m in marks) if (days.contains('${m['occurrence']}')) m].skip(from).take(1000).toList(); // 伺服器一次最多給 1,000
        }
        return http.Response.bytes(utf8.encode(jsonEncode(rows)), 200, request: req, headers: {'content-type': 'application/json'});
      });
      final db = PostgrestClient('https://demo.invalid', httpClient: client);
      final (reminders, done) = await loadReminders(db, 'store-a', today);
      await db.dispose();
      client.close();
      expect(done.length, 300 * 7);
      final b = HandoverBoard(const [], reminders, {for (final x in done) x.key: x}, const [], const {});
      expect([for (final x in b.todayItems(today)) x.$1.id], unorderedEquals([for (var k = 0; k < 6; k++) 'daily$k']), reason: '只剩今天要做的六個');
      expect(longest, lessThan(4000), reason: '網址太長會被擋');
    });
  });
}
