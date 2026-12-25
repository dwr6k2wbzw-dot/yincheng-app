// 員工設定簡化（ops 0252，老闆 2026-12-12）：新增員工一頁填完、只來支援、員工卡三個勾
import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/staff_add.dart';

void main() {
  test('送出前檢查：要名字、至少一家店（只來支援也算）', () {
    expect(staffAddProblem(name: ' ', stores: {'yc': StaffStoreMode.schedule}), '請填名字');
    expect(staffAddProblem(name: '小美', stores: {'yc': StaffStoreMode.none}), '請至少選一家店');
    expect(staffAddProblem(name: '小美', stores: {'yc': StaffStoreMode.support}), isNull);
  });

  test('排班方式只分排班／不排班（老闆 2026-12-12 晚上）：不排班＝能打卡、自動排班不排', () {
    final p = ShiftPerson(id: 'a', name: '小美', kind: 'part');
    expect(staffShiftMode(p), 'on');
    expect(staffShiftMode(p.withSupportOnly(true)), 'off');
    expect(staffShiftMode(p.asInactive()), 'off', reason: '以前停用的也算不排班');
    final off = withShiftMode(p, false);
    expect((off.active, off.supportOnly), (true, true), reason: '不排班照樣在名單上、能打卡');
    final on = withShiftMode(p.asInactive().withSupportOnly(true), true);
    expect((on.active, on.supportOnly), (true, false));
    expect(withShiftMode(p.asInactive(), false).active, isFalse, reason: '停用的人改不排班維持停用');
  });

  test('員工卡三個勾：看不到薪資、不用打卡的不列那一格', () {
    final p = ShiftPerson(id: 'a', name: '小美', kind: 'part');
    expect(
        staffChecks(p: p, hasAccount: true, invited: false, hasPin: false, hasPay: true).map((c) => (c.label, c.done)),
        [('App 帳號', true), ('打卡密碼', false), ('薪資', true)]);
    expect(staffChecks(p: p, hasAccount: false, invited: true).map((c) => c.label), ['App 帳號']);
  });

  test('結果：每家店的人、密碼、邀請碼', () {
    final r = StaffCreateResult.fromJson({
      'people': [
        {'store_id': 'yc', 'person_id': 'p1'},
        {'store_id': 'xc', 'person_id': 'p2'},
      ],
      'pin': '4821',
      'code': null,
    });
    expect(r.people, {'yc': 'p1', 'xc': 'p2'});
    expect((r.pin, r.code), ('4821', null));
  });

  test('示範版：兩家店一起新增，連成同一個人、打卡密碼一樣、只來支援的那家有標', () async {
    final repo = DemoRepository();
    await repo.signIn('owner@x', 'x');
    final r =
        await repo.staffCreate(fullName: '新來的', kind: 'part', stores: ['yc'], support: ['xc'], role: Role.parttime);
    expect(r.people.keys.toSet(), {'yc', 'xc'});
    expect(r.pin, matches(RegExp(r'^\d{4}$')));
    expect(r.code, isNotNull);
    final ycP = (await repo.shiftMonth('yc', zgNow())).people.singleWhere((p) => p.id == r.people['yc']);
    final xcP = (await repo.shiftMonth('xc', zgNow())).people.singleWhere((p) => p.id == r.people['xc']);
    expect((ycP.supportOnly, xcP.supportOnly), (false, true));
    expect(ycP.linkId, isNotNull);
    expect(ycP.linkId, xcP.linkId);
  });
}
