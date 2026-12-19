import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/vendor_check.dart';
import 'package:yincheng_ops/data/vendor_check_service.dart';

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

  test('正職及關閉進貨的店長都不能讀取核對資料', () async {
    for (final m in [_member(Role.staff), _member(Role.staff, {'purchases': true}),
        _member(Role.manager, {'purchases': false}), _member(Role.parttime)]) {
      var called = false;
      final service = VendorCheckService(membership: m, month: month, repo: _Repo(),
        demo: false, rpc: (_, args) async { called = true; return _reply(); });
      await expectLater(service.vendors(), throwsA(isA<VendorCheckException>()));
      expect(called, isFalse);
    }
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
