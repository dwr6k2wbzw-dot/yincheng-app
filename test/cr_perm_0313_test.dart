import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/employer_ins.dart';
import 'package:yincheng_ops/data/models.dart';

void main() {
  test('NEW-05 帳務合計算進人事，不當作個人名單或列出投保薪資', () {
    final row = EmployerInsRow.fromRow({
      'person_id': null,
      'name': '全部員工合計',
      'pay_type': null,
      'insured': null,
      'missing': true,
      'labor': 3000,
      'employment': 200,
      'health': 1800,
      'pension': 3000,
      'total': 8000,
      'verified': false,
    });
    final month = DateTime(2026, 12);
    final m = EmployerInsMonth(month: month, rows: [row]);
    expect(m.summaryOnly, isTrue);
    expect(m.summaryMissing, isTrue);
    expect(m.unverified, isTrue);
    expect(m.counted, isEmpty);
    expect(m.missingNames, isEmpty);
    expect(row.insured, isNull);
    expect(m.laborBill + m.health + m.pension, 8000);
    expect(employerInsItem(m)?.amount, 8000);
    expect(employerInsItem(EmployerInsMonth(month: month, rows: [row], auto: false)), isNull);
  });

  test('NEW-05 薪資權限仍可看本人明細，解析異常不會當成零元合計', () {
    final row = EmployerInsRow.fromRow({'person_id': 'p1', 'name': '甲', 'insured': 40100, 'total': 7000.0});
    final m = EmployerInsMonth(month: DateTime(2026, 12), rows: [row]);
    expect(m.counted.single.name, '甲');
    expect(m.counted.single.insured, 40100);
    expect(m.summaryOnly, isFalse);
    expect(() => EmployerInsRow.fromRow({'person_id': null, 'total': null}), throwsA(isA<TypeError>()));
  });

  test('NEW-06 管理畫面分開使用實存開關和有效權限，舊回傳格式仍可讀', () {
    final reply = SavedMemberPerms.fromRpc({
      'revenue': true,
      'handover': false,
      '_stored': {'handover': false},
    });
    expect(reply, {'revenue': true, 'handover': false});
    expect((reply as SavedMemberPerms).stored, {'handover': false});
    expect(SavedMemberPerms.fromRpc({'revenue': true}), {'revenue': true});
    final defaultsChanged = SavedMemberPerms.fromRpc({'revenue': true, '_stored': <String, bool>{}});
    expect(defaultsChanged['revenue'], isTrue);
    expect((defaultsChanged as SavedMemberPerms).stored, isEmpty);
  });

  test('NEW-06 連續修改同一成員用最新儲存值，過期畫面被擋下', () async {
    final repo = DemoRepository();
    final before = (await repo.storeMembers('yc')).firstWhere((m) => m.userId == 'u3').perms;
    final saved = await repo.setMemberPerms('yc', 'u3', const {'handover': false}, expect: before);
    expect(saved['handover'], isFalse);
    await expectLater(repo.setMemberPerms('yc', 'u3', const {}, expect: before), throwsA(isA<Exception>()));
    final again = await repo.setMemberPerms('yc', 'u3', const {}, expect: (saved as SavedMemberPerms).stored);
    expect(again['handover'], isTrue);
  });

  test('NEW-22 正職可以看今日收款時仍不出現銷售分析，依營收區的有效管理身分顯示', () {
    Membership member(Role r, [Map<String, bool> p = const {}]) =>
        Membership(storeId: 's1', storeName: '甲店', role: r, displayName: '甲', perms: p);
    final staff = member(Role.staff);
    expect(revenueMoneyVisible(staff, staffMoney: true, saas: true), isTrue);
    expect(posSalesVisible(staff), isFalse);
    expect(posSalesVisible(member(Role.bartender, {'revenue': true})), isFalse);
    expect(posSalesVisible(member(Role.owner)), isTrue);
    expect(posSalesVisible(member(Role.manager)), isTrue);
    expect(posSalesVisible(member(Role.manager, {'revenue': false})), isFalse);
  });
}
