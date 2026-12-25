// 第四份報告 Q09（ops 0209，老闆 2026-12-07）：公版的正職預設看不到全店營收、成本率、進貨單價，老闆可以打開。
// 開關關著：正職照樣能記日結、新增進貨，只看得到昨天以後的日結、最近 2 天的進貨。兩家店不變。
// 公版那一份：加 --dart-define=SELF_SIGNUP=true 跑（兩家店那一份只確認不變）。
import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<DemoRepository> signIn(String email) async {
    final repo = DemoRepository();
    await repo.signIn(email, 'x');
    return repo;
  }

  Membership who(Role r) =>
      Membership(storeId: 'yc', storeName: 's', role: r, displayName: 'a');

  test('誰看得到：老闆、店長一律；正職看開關；調酒師、兼職看不到；兩家店不看開關', () {
    for (final r in [Role.owner, Role.manager]) {
      expect(canSeeMoneyFor(who(r), staffMoney: false, saas: true), isTrue);
    }
    expect(canSeeMoneyFor(who(Role.staff), staffMoney: false, saas: true),
        isFalse);
    expect(
        canSeeMoneyFor(who(Role.staff), staffMoney: true, saas: true), isTrue);
    expect(
        canSeeMoneyFor(who(Role.staff), staffMoney: false, saas: false), isTrue,
        reason: '兩家店照 0020、0021');
    expect(canSeeMoneyFor(who(Role.bartender), staffMoney: true, saas: true),
        isFalse);
    expect(canSeeMoneyFor(who(Role.parttime), staffMoney: true, saas: false),
        isFalse);
  });

  test('兩家店：正職照舊看得到全部，開關不能設', () async {
    if (AppConfig.selfSignup) return;
    final repo = await signIn('staff@demo');
    expect(await repo.staffMoneyVisible('yc'), isTrue);
    final owner = await signIn('owner@demo');
    await expectLater(
        owner.setStaffMoneyVisible('yc', false), throwsA(isA<Exception>()));
  });

  test('公版正職、開關關著：日結只到昨天、進貨只看最近、月合計和單價看不到', () async {
    if (!AppConfig.selfSignup) return;
    final repo = await signIn('staff@demo');
    expect(await repo.staffMoneyVisible('yc'), isFalse);
    final t = bizToday();
    final yesterday = DateTime(t.year, t.month, t.day - 1);
    final rev = await repo.revenueEntries('yc');
    expect(rev.every((e) => !e.bizDate.isBefore(yesterday)), isTrue);
    final now = zgNow();
    expect(
        (await repo.monthlySummary('yc', DateTime(now.year, now.month - 1)))
            .revenue,
        0,
        reason: '上個月的月合計看不到');
    expect(await repo.purchaseQuoteLines('yc'), isEmpty);
    final pur = await repo.recentPurchases('yc', limit: 200);
    expect(pur.every((p) => !p.purchaseDate.isBefore(yesterday)), isTrue);
    await expectLater(
        repo.setStaffMoneyVisible('yc', true), throwsA(isA<Exception>()),
        reason: '正職不能自己打開');
  });

  test('公版老闆打開之後就看得到；老闆帳號在範例咖啡館是正職，那家沒打開就看不到月合計', () async {
    if (!AppConfig.selfSignup) return;
    final owner = await signIn('owner@demo');
    await owner.setStaffMoneyVisible('yc', true);
    expect(await owner.staffMoneyVisible('yc'), isTrue);
    expect(await owner.staffMoneyVisible('xc'), isFalse);
    final now = zgNow();
    expect(
        (await owner.monthlySummary('xc', DateTime(now.year, now.month - 1)))
            .revenue,
        0);
    expect(
        (await owner.monthlySummary('yc', DateTime(now.year, now.month - 1)))
            .revenue,
        greaterThan(0));
  });
}
