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

Map<String, dynamic> _reply() => {
  'vendor': '測試商行', 'snapshot': 'stamp', 'revision': 3, 'done': false,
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

  test('請款金額只是看差額：可以清掉；沒有進貨也能照請款付；進貨變了之後先存進度，請款金額留著', () {
    final first = VendorCheck.fromJson({..._reply(), 'revision': 0, 'rows': []}, month: _month);
    final draft = applyVendorCheckDemo(first, 'quick_draft', {'cents': 11000});
    expect([draft.done, draft.quickDraftCents], [false, 11000]);
    final empty = applyVendorCheckDemo(draft, 'quick_clear', {});
    expect(empty.quickDraftCents, isNull);
    expect(() => applyVendorCheckDemo(empty, 'quick_clear', {}), throwsFormatException);
    final done = applyVendorCheckDemo(empty, 'quick', {'cents': 11000});
    expect([done.done, done.quickCents], [true, 11000]);
    final stale = VendorCheck.fromJson({...done.toJson(), 'done': false, 'changed': true, 'from_cents': 0}, month: _month);
    expect([stale.changed, stale.fromCents], [true, 0]);
    expect(applyVendorCheckDemo(stale, 'quick_clear', {}).quickDraftCents, isNull);
    final marked = applyVendorCheckDemo(stale, 'quick_draft', {'cents': 12000});
    expect([marked.quickCents, marked.quickDraftCents, marked.changed], [null, 12000, true], reason: '還沒重新核對，提醒還在');
  });

  test('店長可以填、可以清請款金額，照請款付須老闆；RPC 只傳分與版本', () async {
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
    final check = VendorCheck.fromJson(_reply(), month: _month);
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
    expect(calls, ['quick_draft', 'quick_clear', 'quick']);
  });
}
