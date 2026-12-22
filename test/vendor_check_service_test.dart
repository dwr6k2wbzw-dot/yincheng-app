import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/vendor_check.dart';
import 'package:yincheng_ops/data/vendor_check_service.dart';
import 'package:yincheng_ops/data/vendor_ticks.dart';

class _Repo implements Repository {
  @override
  String? currentUserId = 'test-owner';
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('不應呼叫其他進貨或匯款功能');
}

Membership _member(Role role, [Map<String, bool> perms = const {}]) => Membership(
  storeId: 'test-store', storeName: '測試店', role: role, displayName: '核對人', perms: perms,
);

Map<String, dynamic> _reply({String vendor = '測試商行', int revision = 4}) => {
  'vendor': vendor,
  'rows': [
    {'vendor': vendor, 'id': 'item', 'day': '2026-11-12', 'cents': 10125, 'slip': '00001', 'stamp': 'v1'},
  ],
  'state': <String, dynamic>{},
  'snapshot': 's1', 'revision': revision, 'done': false,
};

void main() {
  final month = DateTime(2026, 11);
  test('帳期以月初傳送，儲存只送核對動作與讀取時的版本，無付款與核銷呼叫', () async {
    final calls = <String>[];
    final service = VendorCheckService(membership: _member(Role.owner),
      month: DateTime(2026, 11, 29), repo: _Repo(), demo: false,
      rpc: (method, args) async {
        calls.add(method);
        expect(args['p_store'], 'test-store');
        expect(args['p_month'], '2026-11-01');
        expect(args['p_vendor'], '測試商行');
        if (method == 'vendor_check_save') {
          expect(args['p_revision'], 4);
          expect(args['p_snapshot'], 's1');
          expect(args['p_request'], 'request-one');
          expect(args['p_action'], 'mark');
          expect(args['p_data'], {'status': 'ok', 'id': 'item'});
          return _reply(revision: 5);
        }
        return _reply();
      });
    final check = await service.load('測試商行');
    final result = await service.save(check, 'mark', {'status': 'ok', 'id': 'item'}, requestId: 'request-one');
    expect(result.revision, 5);
    expect(result.rows.single.slip, '00001');
    expect(calls, ['vendor_check_load', 'vendor_check_save']);
    await expectLater(service.save(VendorCheck.fromJson(_reply(), month: DateTime(2026, 12)),
        'finish', {}, requestId: 'wrong-month'), throwsA(isA<VendorCheckException>()));
    expect(calls, hasLength(2));
  });

  test('不是老闆、店長都不能讀、也不能勾', () async {
    for (final m in [_member(Role.staff), _member(Role.parttime), _member(Role.bartender)]) {
      var called = false;
      final service = VendorCheckService(membership: m, month: month, repo: _Repo(),
        demo: false, rpc: (_, args) async { called = true; return _reply(); });
      await expectLater(service.vendors(), throwsA(isA<VendorCheckException>()));
      await expectLater(service.tick(const [VendorTick(vendor: '甲', count: 1, cents: 100)], true),
          throwsA(isA<VendorCheckException>()));
      expect(called, isFalse);
    }
  });

  test('清單與打勾：送畫面上看到的進貨合計，回來就是最新的清單；沒寫廠商的不送', () async {
    final calls = <(String, Map<String, dynamic>)>[];
    final service = VendorCheckService(membership: _member(Role.manager), month: month, repo: _Repo(), demo: false,
      rpc: (method, args) async {
        calls.add((method, args));
        final on = args['p_on'] == true;
        return {'vendors': [
          {'vendor': '甲', 'count': 2, 'cents': 12345, 'status': on ? 'done' : 'new'},
          {'vendor': '乙', 'count': 1, 'cents': 500, 'status': 'stale', 'from_cents': 400},
          {'vendor': null, 'count': 1, 'cents': 900, 'status': 'new'},
        ]};
      });
    final list = await service.vendors();
    expect(list.map((v) => (v.vendor, v.done, v.changed)), [('甲', false, false), ('乙', false, true), (null, false, false)]);
    final after = await service.tick([list[0], list[1]], true);
    expect(after.first.done, isTrue);
    expect(calls.last.$1, 'vendor_tick');
    expect(calls.last.$2, {
      'p_store': 'test-store', 'p_month': '2026-11-01',
      'p_items': [{'vendor': '甲', 'cents': 12345}, {'vendor': '乙', 'cents': 500}], 'p_on': true,
    });
    await service.tick([after.first], false);
    expect(calls.last.$2['p_on'], isFalse);
    await expectLater(service.tick([list[2]], true), throwsA(isA<VendorCheckException>()));
    await expectLater(service.tick(const [], true), throwsA(isA<VendorCheckException>()));
    expect(calls, hasLength(3));
  });

  test('資料庫說的話照樣給人看；內部訊息、斷線不照抄', () async {
    Future<String> said(Object error) async {
      final service = VendorCheckService(membership: _member(Role.owner), month: month, repo: _Repo(), demo: false,
          rpc: (_, args) async => throw error);
      try {
        await service.tick(const [VendorTick(vendor: '甲', count: 1, cents: 100)], true);
      } on VendorCheckException catch (e) {
        return e.message;
      }
      return '';
    }
    const changed = '進貨剛剛變了：「甲」現在是 120 元，這次沒有打勾，請看一下再勾';
    expect(await said(const PostgrestException(message: changed, code: '40001')), changed);
    expect(await said(const PostgrestException(message: '請先取消「已匯款」', code: 'P0001')), '請先取消「已匯款」');
    expect(await said(const PostgrestException(message: 'READONLY：這家店只能看', code: 'P0001')), '這家店只能看');
    expect(await said(const PostgrestException(message: 'relation "x" does not exist', code: '42P01')), contains('沒有存好'));
    expect(await said(const PostgrestException(message: 'not found', code: 'PGRST202')), contains('還在更新'));
    expect(await said(const PostgrestException(message: 'permission denied', code: '42501')), contains('進貨權限'));
    expect(await said(Exception('socket')), contains('連線中斷'));
  });

  test('切換帳戶時丟棄晚到的結果，拒絕串錯廠商的回覆', () async {
    final repo = _Repo();
    final reply = Completer<Map<String, dynamic>>();
    final service = VendorCheckService(membership: _member(Role.manager), month: month,
      repo: repo, demo: false, rpc: (_, args) => reply.future);
    final pending = service.load('測試商行');
    repo.currentUserId = 'another';
    reply.complete(_reply());
    await expectLater(pending, throwsA(isA<VendorCheckException>()));
    repo.currentUserId = 'test-owner';
    await expectLater(service.load('測試乙'), throwsA(isA<VendorCheckException>()));
  });
}
