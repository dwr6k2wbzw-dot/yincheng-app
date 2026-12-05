// 填指休連點同一格：每點一下送一次，要照點的順序一筆一筆寫進資料庫。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/serial_writes.dart';

void main() {
  group('SerialWrites', () {
    test('前一個還沒回來，下一個不會先送出；照排的順序完成', () async {
      final q = SerialWrites();
      final first = Completer<void>();
      final log = <String>[];
      final a = q.run(() async {
        log.add('a 開始');
        await first.future;
        log.add('a 完成');
      });
      final b = q.run(() async {
        log.add('b 開始');
        log.add('b 完成');
      });
      await Future<void>.delayed(Duration.zero);
      expect(log, ['a 開始'], reason: 'a 還沒回來，b 不能先送');
      first.complete();
      await Future.wait([a, b]);
      expect(log, ['a 開始', 'a 完成', 'b 開始', 'b 完成']);
    });

    test('前一個失敗：錯誤回給它自己，後面的照樣送', () async {
      final q = SerialWrites();
      final a = q.run<void>(() async => throw StateError('寫入失敗'));
      final b = q.run(() async => 'ok');
      await expectLater(a, throwsStateError);
      expect(await b, 'ok');
    });

    test('結果原樣回給呼叫的人', () async {
      final q = SerialWrites();
      expect(await q.run(() async => 3), 3);
      expect(await q.run(() async => 'x'), 'x');
    });
  });

  group('bizMonth（班表一打開先看哪個月）', () {
    test('每月 1 號凌晨 6 點前還算上個月（酒吧還在上最後一天的班）', () {
      expect(bizMonth(DateTime(2026, 12, 1, 0, 30)), DateTime(2026, 11));
      expect(bizMonth(DateTime(2026, 12, 1, 5, 59)), DateTime(2026, 11));
      expect(bizMonth(DateTime(2026, 12, 1, 6, 0)), DateTime(2026, 12));
    });
    test('跨年也一樣', () {
      expect(bizMonth(DateTime(2027, 1, 1, 2, 0)), DateTime(2026, 12));
      expect(bizMonth(DateTime(2027, 1, 1, 12, 0)), DateTime(2027, 1));
    });
    test('平常日子就是當月', () {
      expect(bizMonth(DateTime(2026, 12, 15, 3, 0)), DateTime(2026, 12));
      expect(bizMonth(DateTime(2026, 12, 31, 23, 0)), DateTime(2026, 12));
    });
  });
}
