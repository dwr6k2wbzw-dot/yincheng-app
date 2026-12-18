// 程式碼檢查第 3 批：權限與個資（ops 0304）App 這一邊
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/member_perms.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pending_invite.dart';
import 'package:yincheng_ops/data/repository.dart';

Membership _mem(Role role, [Map<String, bool> perms = const {}]) =>
    Membership(storeId: 's1', storeName: '示範酒吧', role: role, displayName: '測試', perms: perms);

void main() {
  group('建立帳號時記下的邀請碼只給同一個 Email（GPT CR-DB-01）', () {
    test('同一個 Email（大小寫、空白不同也算）拿得到', () {
      final v = pendingInviteValue(' abcd-12345x ', 'Ming@Example.com ');
      expect(pendingInviteFor(v, 'ming@example.com'), 'ABCD-12345X');
    });
    test('換別的帳號在這台登入：拿不到', () {
      final v = pendingInviteValue('ABCD12345X', 'ming@example.com');
      expect(pendingInviteFor(v, 'other@example.com'), isNull);
    });
    test('舊版只記碼（沒有 Email）的不用', () {
      expect(pendingInviteFor('ABCD12345X', 'ming@example.com'), isNull);
    });
    test('沒登入、沒記東西、壞掉的資料：都拿不到', () {
      expect(pendingInviteFor(null, 'a@b.c'), isNull);
      expect(pendingInviteFor(pendingInviteValue('X', 'a@b.c'), null), isNull);
      expect(pendingInviteFor('{"code": 1}', 'a@b.c'), isNull);
      expect(pendingInviteFor('[1,2]', 'a@b.c'), isNull);
    });
  });

  group('資料庫的代碼不給客人看', () {
    test('權限被別台改過', () {
      expect(friendlyError(Exception('message: MEMBER_PERMS_STALE：這位成員的權限剛剛在別的地方改過了')),
          '這位成員的權限剛剛在別的地方改過了');
    });
    test('停權的人用店長的邀請碼', () {
      expect(friendlyError(Exception('message: INVITE_INACTIVE：你在這家店的帳號被老闆停用了')), '你在這家店的帳號被老闆停用了');
    });
  });

  group('排班被關掉的店長不轉去改排班（GPT CR-AI-07）', () {
    bool shiftOk(Membership m) => m.inArea('schedule')?.isManager ?? false;
    test('老闆、店長可以', () {
      expect(shiftOk(_mem(Role.owner)), isTrue);
      expect(shiftOk(_mem(Role.manager)), isTrue);
    });
    test('排班被關掉的店長、正職不行', () {
      expect(shiftOk(_mem(Role.manager, {'schedule': false})), isFalse);
      expect(shiftOk(_mem(Role.staff)), isFalse);
    });
  });

  test('點單頁今天收多少照營收的權限（GPT CR-DB-10）', () {
    bool v(Membership m, {bool staffMoney = true, bool saas = true}) =>
        revenueMoneyVisible(m, staffMoney: staffMoney, saas: saas);
    expect(v(_mem(Role.owner)), isTrue);
    expect(v(_mem(Role.manager)), isTrue);
    expect(v(_mem(Role.manager, {'revenue': false})), isFalse, reason: '營收被關掉的店長');
    expect(v(_mem(Role.staff, {'revenue': false})), isFalse, reason: '營收被關掉的正職');
    expect(v(_mem(Role.staff), staffMoney: false), isFalse, reason: '公版全店開關關著的正職');
    expect(v(_mem(Role.staff, {'revenue': true}), staffMoney: false), isTrue, reason: '老闆單獨打開營收');
    expect(v(_mem(Role.bartender)), isFalse);
    expect(v(_mem(Role.parttime)), isFalse);
  });
}
