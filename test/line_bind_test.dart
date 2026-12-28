import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestClient;
import 'package:yincheng_ops/data/repository.dart';

void main() {
  group('LINE 群組綁定代碼（ops 0156）', () {
    final now = DateTime(2026, 11, 27, 18, 0, 0);

    test('從資料庫回傳讀出代碼與到期時間', () {
      final c = LineBindCode.fromJson({'code': '01234567', 'expires_at': '2026-11-27T10:10:00Z'});
      expect(c.code, '01234567');
      expect(c.expiresAt.isUtc, isFalse);
      expect(c.expiresAt.toUtc(), DateTime.utc(2026, 11, 27, 10, 10));
    });

    test('群組裡要打的那一句', () {
      expect(LineBindCode('12345678', now).command('隱城'), '綁定 隱城 12345678');
    });

    test('倒數與過期', () {
      final c = LineBindCode('12345678', now.add(const Duration(minutes: 9, seconds: 5)));
      expect(c.remaining(now), '還有 9 分 05 秒');
      expect(c.expired(now), isFalse);
      expect(c.remaining(now.add(const Duration(minutes: 10))), '已過期，請重新產生');
      expect(c.expired(now.add(const Duration(minutes: 9, seconds: 5))), isTrue);
    });
  });

  // ops 0350（資安檢查 2026-12-22）、0383：資料庫照「群組裡可以問營業額、進貨」那個開關決定，畫面要說一樣的話
  test('公版：群組裡問得到什麼，照群組自己的開關寫', () {
    final off = lineGroupScopeText(money: false), on = lineGroupScopeText(money: true), unknown = lineGroupScopeText(money: null);
    expect(off, '群組裡每個人都能 @它 問：訂位、班表、交接、庫存。營業額、成本、客人電話、廠商帳號只回答老闆、店長的私訊。');
    expect(on, '群組裡每個人都能 @它 問：訂位、班表、交接、庫存、營業額、進貨。客人電話、廠商帳號、房租人事只回答老闆、店長的私訊。');
    expect(unknown, isNot(contains('營業額')), reason: '開關還沒讀到：不能說問不到');
    expect(lineGroupScopeText(money: false, pos: true), startsWith('群組裡每個人都能 @它 問：班表、交接、庫存。'), reason: '早餐店、飲料店沒有訂位');
  });

  // 這個開關管的是營業額給誰看：兩台同時改，早送出、晚到的「打開」不能蓋掉另一台剛存好的「關閉」（Codex #565）
  group('群組看營業額的開關：存的時候帶版本（ops 0383）', () {
    Map<String, Object?>? row; // 資料庫裡那一列；每存一次版本往前
    late PostgrestClient db;
    setUp(() {
      row = null;
      var n = 0;
      db = PostgrestClient('https://demo.invalid', httpClient: MockClient((req) async {
        http.Response reply(Object json, [int status = 200]) =>
            http.Response(jsonEncode(json), status, request: req, headers: {'content-type': 'application/json'});
        final q = req.url.queryParameters;
        Map<String, Object?> sent() => jsonDecode(req.body) as Map<String, dynamic>;
        expect(req.url.path, endsWith('/store_settings'));
        switch (req.method) {
          case 'GET':
            expect(q['store_id'], 'eq.s');
            return reply([if (row != null) row!]);
          case 'POST':
            if (row != null) return reply({'code': '23505', 'message': 'duplicate key value'}, 409);
            return reply([row = {...sent(), 'updated_at': 'v${++n}'}], 201);
          case 'PATCH':
            expect(q['store_id'], 'eq.s');
            if (row == null || q['updated_at'] != 'eq.${row!['updated_at']}') return reply(const []);
            return reply([row = {...row!, ...sent(), 'updated_at': 'v${++n}'}]);
          default:
            return reply({'message': '不該用 ${req.method}'}, 400);
        }
      }));
    });
    final stale = throwsA(isA<StaleWrite>());

    test('還沒有設定那一列：讀到關著，打開就新增；別台先存了一份就擋', () async {
      expect(await readLineGroupMoney(db, 's'), (on: false, version: null));
      expect(await writeLineGroupMoney(db, 's', true, version: null), (on: true, version: 'v1'));
      expect(row, containsPair('store_id', 's'));
      await expectLater(writeLineGroupMoney(db, 's', true, version: null), stale);
    });

    test('晚到的「打開」不會蓋掉剛存好的「關閉」', () async {
      row = {'line_group_money': false, 'updated_at': 'v0'};
      final a = await readLineGroupMoney(db, 's'); // 這台按了打開，還在路上
      final b = await writeLineGroupMoney(db, 's', true, version: 'v0');
      await writeLineGroupMoney(db, 's', false, version: b.version); // 另一台打開又關掉
      await expectLater(writeLineGroupMoney(db, 's', true, version: a.version), stale);
      expect(row!['line_group_money'], isFalse);
    });

    test('存好回新的版本，接著再按不會被自己擋下來', () async {
      row = {'line_group_money': true, 'updated_at': 'v0'};
      var now = await readLineGroupMoney(db, 's');
      expect(now.on, isTrue);
      now = await writeLineGroupMoney(db, 's', false, version: now.version);
      now = await writeLineGroupMoney(db, 's', true, version: now.version);
      expect(now, (on: true, version: 'v2'));
    });
  });
}
