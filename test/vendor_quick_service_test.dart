import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/vendor_check.dart';
import 'package:yincheng_ops/data/vendor_check_service.dart';

class _Repo implements Repository {
  @override
  String get currentUserId => 'test-user';
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('不可寫入進貨、核銷或付款紀錄');
}

final _month = DateTime(2032, 2);

VendorCheckService _service(Role role, CheckRpc rpc) => VendorCheckService(
  membership: Membership(storeId: 'store', storeName: '測試店', role: role, displayName: '測試者'),
  month: _month, repo: _Repo(), rpc: rpc, demo: false,
);

Map<String, dynamic> _reply({bool supported = true}) => {
  'vendor': '測試商行', 'snapshot': 'stamp', 'revision': 3, 'done': false,
  if (supported) 'quick_supported': true,
  'rows': [
    {'vendor': '測試商行', 'id': 'one', 'day': '2032-02-01', 'cents': 10125, 'stamp': 's1'},
  ],
  'state': <String, dynamic>{},
};

void main() {
  test('應付總額只接受正整元，拒絕超額或帶角分的資料', () {
    for (final amount in [null, -100, 0, 99, 101, 999999999999, 1000000000000]) {
      expect(validQuickCents(amount), isFalse);
    }
    expect(validQuickCents(100), isTrue);
    expect(validQuickCents(999999999900), isTrue);
    for (final raw in [0, -100, '100', 100.5, 1000000000000]) {
      expect(() => VendorCheck.fromJson({..._reply(), 'state': {'quick_cents': raw}}),
          throwsFormatException);
    }
  });

  test('確認總額保留原單及待回覆，不會變成逐筆相符，重開後可接著核對', () {
    final first = VendorCheck.fromJson(_reply(), month: _month);
    final waiting = applyVendorCheckDemo(first, 'mark', {'id': 'one', 'status': 'waiting', 'note': '待回覆'});
    final draft = applyVendorCheckDemo(waiting, 'quick_draft', {'cents': 11000});
    final done = applyVendorCheckDemo(draft, 'quick', {'cents': 12000}, completedName: '測試者');
    final saved = VendorCheck.fromJson(done.toJson(), month: _month);
    expect(saved.done, isTrue);
    expect(saved.completedName, '測試者');
    expect(saved.quickCents, 12000);
    expect(saved.quickDraftCents, isNull);
    expect(saved.rows.single.cents, 10125);
    expect(saved.markFor(saved.rows.single)?.note, '待回覆');
    expect(evaluateVendorCheck(saved).waiting, hasLength(1));
    expect(evaluateVendorCheck(saved).matched, isEmpty);
    expect(() => applyVendorCheckDemo(saved, 'quick_clear', {}), throwsFormatException);
    final open = applyVendorCheckDemo(saved, 'reopen', {});
    expect(open.done, isFalse);
    expect(open.quickCents, isNull);
    expect(open.quickDraftCents, 12000);
    expect(() => applyVendorCheckDemo(open, 'finish', {'all_seen': true}), throwsFormatException);
    final verified = applyVendorCheckDemo(open, 'mark', {'id': 'one', 'status': 'ok'});
    final approved = applyVendorCheckDemo(verified, 'finish', {'all_seen': true});
    expect(approved.quickDraftCents, isNull);
    expect(approved.quickCents, isNull);
    expect(approved.done, isTrue);
  });

  test('草稿不切換整月，無進貨也能確認，失效總額可由老闆清除或轉回逐筆', () {
    final first = VendorCheck.fromJson({..._reply(), 'revision': 0, 'legacy_month': true, 'rows': []}, month: _month);
    final draft = applyVendorCheckDemo(first, 'quick_draft', {'cents': 11000});
    expect(draft.enabled, isFalse);
    expect(draft.legacyMonth, isTrue);
    expect(draft.draftOnly, isTrue);
    final empty = applyVendorCheckDemo(draft, 'quick_clear', {});
    expect(empty.quickDraftCents, isNull);
    expect(empty.enabled, isFalse);
    expect(() => applyVendorCheckDemo(empty, 'quick_clear', {}), throwsFormatException);
    final done = applyVendorCheckDemo(empty, 'quick', {'cents': 11000});
    expect(done.done && done.enabled, isTrue);
    expect(done.legacyMonth, isFalse);
    expect(done.draftOnly, isFalse);
    final stale = VendorCheck.fromJson({...done.toJson(), 'done': false}, month: _month);
    final cleared = applyVendorCheckDemo(stale, 'quick_clear', {});
    expect(cleared.quickCents, isNull);
    expect(cleared.quickDraftCents, isNull);
    final backToDetails = applyVendorCheckDemo(stale, 'paper', {'total': 20000});
    expect(backToDetails.quickCents, isNull);
    expect(backToDetails.quickDraftCents, 11000);
    expect(backToDetails.total, 20000);
  });

  test('正式版列表及明細需有後端支援，舊版維持原逐筆請求', () async {
    for (final supported in [false, true]) {
      final calls = <String>[];
      final service = _service(Role.owner, (method, args) async {
        calls.add(method);
        if (args['p_vendor'] == null) {
          return {
            if (supported) 'quick_supported': true,
            if (supported) 'legacy_month': true,
            'vendors': [{'vendor': '測試商行', 'count': 1, 'cents': 10125, 'status': 'new'}],
          };
        }
        if (method == 'vendor_check_save') {
          expect(args['p_data'], {'id': 'one', 'status': 'ok', if (supported) 'keep_listed': true});
          expect(args['p_action'], 'mark');
        }
        return {..._reply(supported: supported), if (supported) 'legacy_month': true};
      });
      final vendor = (await service.vendors()).single;
      expect(vendor['quick_supported'] == true, supported);
      expect(vendor['legacy_month'] == true, supported);
      final check = await service.load('測試商行');
      expect(check.quickSupported, supported);
      if (!supported) {
        await expectLater(service.save(check, 'quick', {'cents': 100}, requestId: 'blocked'),
            throwsA(isA<VendorCheckException>()));
      }
      await service.save(check, 'mark', {'id': 'one', 'status': 'ok'}, requestId: 'mark');
      expect(calls, ['vendor_check_load', 'vendor_check_load', 'vendor_check_save']);
    }
  });

  test('打開時尚未整月列款，另一裝置在儲存前開啟也要保留其他廠商', () async {
    final service = _service(Role.owner, (method, args) async {
      expect(method, 'vendor_check_save');
      expect(args['p_data'], {'total': 13000, 'keep_listed': true});
      return {..._reply(), 'revision': 1, 'enabled': true};
    });
    final check = VendorCheck.fromJson({..._reply(), 'revision': 0, 'legacy_month': false}, month: _month);
    final saved = await service.save(check, 'paper', {'total': 13000}, requestId: 'paper');
    expect(saved.enabled, isTrue);
  });

  test('店長僅可暫存、清除，總額核准須老闆，RPC 只傳分與版本，失效總額仍受保護', () async {
    final calls = <String>[];
    Future<Object?> rpc(String method, Map<String, dynamic> args) async {
      expect(method, 'vendor_check_save');
      expect(args['p_store'], 'store');
      expect(args['p_month'], '2032-02-01');
      expect(args['p_vendor'], '測試商行');
      expect(args['p_snapshot'], 'stamp');
      expect(args['p_revision'], 3);
      final action = args['p_action'] as String;
      calls.add(action);
      expect(args['p_request'], action);
      expect(args['p_data'], action == 'quick_clear' ? <String, dynamic>{} : {'cents': 12000});
      return {
        ..._reply(), 'done': action == 'quick', 'revision': 4,
        'state': {
          if (action == 'quick') 'quick_cents': 12000,
          if (action == 'quick_draft') 'quick_draft_cents': 12000,
        },
      };
    }
    final manager = _service(Role.manager, rpc);
    final owner = _service(Role.owner, rpc);
    final check = VendorCheck.fromJson({..._reply(), 'legacy_month': true}, month: _month);
    final draft = await manager.save(check, 'quick_draft', {'cents': 12000}, requestId: 'quick_draft');
    expect(draft.quickDraftCents, 12000);
    await manager.save(VendorCheck.fromJson({...draft.toJson(), 'revision': 3}, month: _month),
        'quick_clear', {}, requestId: 'quick_clear');
    await expectLater(manager.save(check, 'quick', {'cents': 12000}, requestId: 'forbidden'),
        throwsA(isA<VendorCheckException>()));
    for (final data in [{'cents': 102}, {'cents': 0}, {'cents': 100, 'paid': true}]) {
      await expectLater(owner.save(check, 'quick', data, requestId: 'bad-amount'),
          throwsA(isA<VendorCheckException>()));
    }
    final done = await owner.save(check, 'quick', {'cents': 12000}, requestId: 'quick');
    expect(done.quickCents, 12000);
    final stale = VendorCheck.fromJson({...done.toJson(), 'done': false}, month: _month);
    await expectLater(manager.save(stale, 'quick_clear', {}, requestId: 'denied'),
        throwsA(isA<VendorCheckException>()));
    expect(calls, ['quick_draft', 'quick_clear', 'quick']);
  });
}
