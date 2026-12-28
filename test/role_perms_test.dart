// 每個身分的預設權限（ops 0377，老闆 2026-12-26「每個職位可設為預設，也可單獨在新增成員時就設定好」）：
// 開關怎麼算、草稿、示範版照資料庫同一套（tests/377_role_perms.sql）。兩家店、公版（--dart-define=SELF_SIGNUP=true）都跑
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';

import 'vendor_tick_helper.dart';

const saas = AppConfig.selfSignup;

Membership _mem(Role role, Perms perms) =>
    Membership(storeId: 'yc', storeName: '範例店', role: role, displayName: 'x', perms: perms);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('開關多一種「只看昨天和今天」（null）', () {
    test('讀資料庫：只有營收、進貨的 null 留著，其他的丟掉', () {
      final p = parsePerms({'revenue': null, 'purchases': null, 'stock': null, 'docs': false, 'x': true, 'staff': 'on'});
      expect(p, {'revenue': null, 'purchases': null, 'docs': false});
      expect(p.containsKey('stock'), isFalse);
    });

    test('哪幾塊關著時分兩種：公版正職的營收、進貨（全店打開也有）；兩家店只有開、關', () {
      expect(permHasRecent(Role.staff, 'revenue', saas: true), isTrue);
      expect(permHasRecent(Role.staff, 'purchases', saas: true), isTrue);
      expect(permHasRecent(Role.bartender, 'purchases', saas: true), isTrue);
      expect(permHasRecent(Role.bartender, 'revenue', saas: true), isFalse);
      expect(permHasRecent(Role.parttime, 'revenue', saas: true), isFalse);
      expect(permHasRecent(Role.staff, 'payroll', saas: true), isFalse);
      expect(permHasRecent(Role.staff, 'revenue', saas: false), isFalse);
    });

    test('單獨設成只看昨天和今天：全店打開也看不到全部；另一塊照舊', () {
      final m = _mem(Role.staff, const {'revenue': null});
      expect(canSeeMoneyFor(m, staffMoney: true, saas: true, area: 'revenue'), isFalse);
      expect(canSeeMoneyFor(m, staffMoney: true, saas: true, area: 'purchases'), isTrue);
      expect(canSeeMoneyFor(m, staffMoney: true, saas: true), isTrue);
      expect(revenueMoneyVisible(m, staffMoney: true, saas: true), isFalse);
      expect(m.sees('revenue'), isTrue, reason: '還是要記日結，分頁照樣在');
      expect(canSeeMoneyFor(_mem(Role.staff, const {'revenue': null, 'purchases': null}), staffMoney: true, saas: true), isFalse);
      expect(canSeeMoneyFor(_mem(Role.staff, const {}), staffMoney: true, saas: true, area: 'revenue'), isTrue);
    });

    test('11 塊的樣子；算不算看得到（null 算關著）', () {
      final s = permsState(Role.staff, const {'stock': false, 'revenue': null}, staffMoney: true, saas: true);
      expect(s.length, permAreas.length);
      expect((s['revenue'], s['purchases'], s['stock'], s['payroll']), (null, true, false, false));
      expect(permsState(Role.staff, const {}, staffMoney: false, saas: true)['revenue'], isNull);
      final e = permsEffective(Role.staff, const {'revenue': null}, staffMoney: true);
      expect((e['revenue'], e['purchases']), (false, true));
    });
  });

  group('按一個開關之後', () {
    final staff = permsState(Role.staff, const {}, staffMoney: true, saas: true);
    test('打開帳務，營收一起打開；營收選「只看昨天和今天」或「完全不給看」，帳務一起關', () {
      final on = permSet({...staff, 'revenue': null}, 'accounts', true);
      expect((on['accounts'], on['revenue']), (true, true));
      for (final v in [null, false]) {
        final off = permSet(on, 'revenue', v);
        expect((off['revenue'], off['accounts'], off['purchases']), (v, false, true), reason: '$v');
      }
      expect(permSet(on, 'accounts', false)['revenue'], isTrue, reason: '關帳務不用關營收');
      expect(permSet(on, 'purchases', null)['accounts'], isTrue);
      expect(staff['revenue'], isTrue, reason: '原本那一份不能被改到');
    });

    test('店長的「進貨與成本」還管月結廠商、零用金、員工先墊的錢：寫出來，關帳務的時候才知道這些還看得到（GPT RP26-04）', () {
      final p = permArea('purchases')!, a = permArea('accounts')!;
      final cash = saas ? contains('零用金、員工先墊的錢') : isNot(contains('零用金')); // 兩家店照日報表，沒有這兩樣
      for (final on in [true, false]) {
        expect(p.textFor(on, role: Role.manager), allOf(contains('月結廠商'), cash), reason: '$on');
        expect(p.textFor(on, role: Role.staff), isNot(contains('零用金')), reason: '正職打開也看不到那兩樣');
      }
      expect(a.textFor(false, role: Role.manager), '看不到其他支出、待匯款、損益', reason: '跟畫面上「其他支出」同一個名字');
      expect(a.textFor(true, role: Role.staff), contains('「進貨與成本」也要全部看得到'), reason: '只看兩天的算不出損益');
    });

    test('跟預設差在哪、一句話講完', () {
      final base = permsState(Role.parttime, const {});
      final now = {...base, 'revenue': true, 'stock': false};
      expect(permDiff(now, base), {'revenue': true, 'stock': false});
      expect(permDiff(base, base), isEmpty);
      expect(permSummary(permDiff(now, base)), '多開：營收；關掉：庫存');
      expect(permSummary(const {'revenue': null, 'purchases': null, 'docs': false}), '只看昨天和今天：營收、進貨與成本；關掉：文件庫'.replaceAll('文件庫', permArea('docs')!.title));
    });

    test('一個身分看得到什麼：開得少就列看得到的，開得多就列看不到的', () {
      final docs = permArea('docs')!.title;
      expect(permStateLine(permsState(Role.parttime, const {})), '看得到交接與提醒、訂位、庫存、$docs');
      expect(permStateLine(permsState(Role.parttime, const {}), pos: true), '看得到交接與提醒、點單、庫存、$docs');
      expect(permStateLine(permsState(Role.staff, const {}, staffMoney: false, saas: true)),
          '看得到交接與提醒、訂位、庫存、$docs；營收、進貨與成本只看昨天和今天');
      expect(permStateLine(permsState(Role.manager, const {}, managerPayroll: false)), '看不到薪資、帳務，其他都看得到');
      expect(permStateLine({for (final a in permAreas) a.key: true}), '全部都看得到');
      expect(permStateLine({for (final a in permAreas) a.key: false}), '這些都看不到');
    });
  });

  group('草稿：每個身分各調各的，從這家店的預設開始', () {
    RoleDefault def(Role r, {Perms change = const {}, bool isSet = false, int people = 2, bool managerPayroll = true}) {
      final b = permsState(r, const {}, managerPayroll: managerPayroll, staffMoney: false, saas: true);
      return RoleDefault(role: r, base: {...b, ...change}, builtin: b, isSet: isSet, people: people, invites: 1);
    }

    test('讀資料庫的一列', () {
      final d = RoleDefault.fromRow({
        'role': 'staff',
        'base': {'revenue': null, 'stock': false, 'payroll': false},
        'builtin': {'revenue': null, 'stock': true, 'payroll': false},
        'is_set': true,
        'people': 4,
        'invites': 2,
      });
      expect((d.role, d.isSet, d.people, d.invites), (Role.staff, true, 4, 2));
      expect(d.base, {'revenue': null, 'stock': false, 'payroll': false});
      expect(d.builtin['stock'], isTrue);
    });

    test('調了兼職，換到正職再換回來，各自都在；恢復＝回到預設', () {
      final d = RolePermsDraft([def(Role.parttime, change: const {'docs': false}, isSet: true), def(Role.staff)], saas: true);
      expect(d.changed(Role.parttime), isEmpty);
      expect(d.now(Role.parttime)['docs'], isFalse, reason: '從這家店的預設開始，不是最原本的');
      d.set(Role.parttime, 'revenue', true);
      d.set(Role.staff, 'stock', false);
      expect(d.changed(Role.parttime), {'revenue': true});
      expect(d.changed(Role.staff), {'stock': false});
      expect(d.touched, isTrue);
      final same = RolePermsDraft([def(Role.parttime)], saas: true)
        ..set(Role.parttime, 'stock', false)
        ..set(Role.parttime, 'stock', true);
      expect(same.touched, isFalse, reason: '按了又按回來＝沒有調');
      d.reset(Role.parttime);
      expect(d.changed(Role.parttime), isEmpty);
      expect(d.changed(Role.staff), {'stock': false});
      d.set(Role.staff, 'revenue', false);
      expect(d.changed(Role.staff), {'stock': false, 'revenue': false});
      d.set(Role.staff, 'revenue', null);
      expect(d.changed(Role.staff), {'stock': false}, reason: '這家店的預設就是只看昨天和今天');
    });

    test('公版邀請店長：老闆還沒設過店長的預設，薪資從關開始（報告 A-05）；設過就照他設的', () {
      final d = RolePermsDraft([def(Role.manager)], adding: true, saas: true);
      expect(d.now(Role.manager)['payroll'], isFalse);
      expect(d.changed(Role.manager), {'payroll': false}, reason: '跟預設不一樣，要標出來');
      expect(d.touched, isFalse, reason: '老闆還沒動過');
      d.reset(Role.manager);
      expect(d.now(Role.manager)['payroll'], isTrue, reason: '按恢復＝照預設');
      expect(RolePermsDraft([def(Role.manager, isSet: true)], adding: true, saas: true).now(Role.manager)['payroll'], isTrue);
      expect(RolePermsDraft([def(Role.manager)], adding: true, saas: false).now(Role.manager)['payroll'], isTrue,
          reason: '兩家店照老闆原本的開關');
      expect(RolePermsDraft([def(Role.manager, managerPayroll: false)], adding: true, saas: true).changed(Role.manager), isEmpty);
      expect(RolePermsDraft([def(Role.manager)], saas: true).changed(Role.manager), isEmpty, reason: '改預設那一頁照實顯示');
    });

    test('存成預設之後換成新的一份：剛剛調的變成預設，其他身分調的還在', () {
      final d = RolePermsDraft([def(Role.parttime), def(Role.staff)], saas: true);
      d.set(Role.parttime, 'revenue', true);
      d.set(Role.staff, 'stock', false);
      d.saved(Role.parttime, d.now(Role.parttime));
      expect((d.defaultOf(Role.parttime)!.people, d.defaultOf(Role.parttime)!.invites), (2, 1), reason: '再改一次，確認視窗照樣寫得出有幾位');
      expect(d.changed(Role.parttime), isEmpty);
      expect(d.now(Role.parttime)['revenue'], isTrue);
      expect(d.defaultOf(Role.parttime)!.isSet, isTrue);
      expect(d.changed(Role.staff), {'stock': false});
    });
  });

  group('改預設、一起改：營收、帳務一個單獨調過，另一個不會自己變（跟資料庫 app.perms_rebase 同一套，GPT RP26-05）', () {
    final builtin = permsState(Role.staff, const {}, staffMoney: false, saas: true);
    Perms go(Perms mine, Perms from, Perms to, {bool follow = true}) => permsRebase(mine,
        follow: follow, oldBase: {...builtin, ...from}, newBase: {...builtin, ...to}, oldBuiltin: builtin, newBuiltin: builtin);
    bool kept(Perms mine, Perms from, Perms to, {bool follow = true}) =>
        permPairKept({...builtin, ...mine}, follow: follow, oldBase: {...builtin, ...from}, newBase: {...builtin, ...to});

    test('沒調過的一起變', () {
      const to = {'revenue': true, 'accounts': true};
      expect(go(const {}, const {}, to), to);
      expect(kept(const {}, const {}, to), isFalse);
    });

    test('營收單獨關掉：預設打開帳務，他的營收、帳務都維持原樣，其他照樣跟著變', () {
      const mine = {'revenue': false}, to = {'revenue': true, 'accounts': true, 'schedule': true};
      expect(go(mine, const {}, to), {'revenue': false, 'schedule': true});
      expect(kept(mine, const {}, to), isTrue);
      expect(kept(mine, const {}, const {'stock': false}), isFalse, reason: '這次沒動到營收、帳務，不用講');
    });

    test('帳務單獨打開：預設把營收關掉，他的營收留著，不然沒有地方看損益', () {
      const mine = {'revenue': true, 'accounts': true};
      expect(go(mine, const {'revenue': true}, const {'revenue': null}), mine);
      expect(kept(mine, const {'revenue': true}, const {'revenue': null}), isTrue);
    });

    test('只有以後新增的：本來就不動，不算沒跟著變', () {
      expect(kept(const {'revenue': false}, const {}, const {'revenue': true, 'accounts': true}, follow: false), isFalse);
    });
  });

  test('改預設時跟 LINE 有關的事：畫面先講（資料庫 0377 的店長私訊同一套；公版的群組 0383 起不跟著變）', () {
    final staff = permsState(Role.staff, const {}, staffMoney: false, saas: true);
    final both = {...staff, 'revenue': true, 'purchases': true};
    expect(roleDefaultEffects(Role.staff, staff, both, saas: true), isEmpty, reason: '打開正職的營收，群組不會跟著開');
    for (final after in [staff, {...both, 'purchases': null}, {...both, 'revenue': false}]) {
      expect(roleDefaultEffects(Role.staff, both, after, saas: true).single, contains('LINE 群組不會跟著關'));
    }
    expect(roleDefaultEffects(Role.staff, both, {...both, 'stock': false}, saas: true), isEmpty);
    final two = permsState(Role.staff, const {}, saas: false);
    expect(roleDefaultEffects(Role.staff, two, {...two, 'revenue': false}, saas: false).single, contains('照舊問得到營業額'));
    expect(roleDefaultEffects(Role.staff, two, {...two, 'stock': false}, saas: false), isEmpty);
    final mgr = permsState(Role.manager, const {}, managerPayroll: false);
    expect(roleDefaultEffects(Role.manager, mgr, {...mgr, 'stock': false}).single, contains('不能用 LINE 私訊問'));
    expect(roleDefaultEffects(Role.manager, {...mgr, 'stock': false}, {...mgr, 'stock': false, 'docs': false}), isEmpty, reason: '本來就不能問了');
    expect(roleDefaultEffects(Role.manager, {...mgr, 'payroll': true}, mgr), isEmpty, reason: '薪資照原本的全店開關');
    expect(roleDefaultEffects(Role.manager, mgr, {...mgr, 'accounts': true}), isEmpty);
    expect(roleDefaultEffects(Role.parttime, mgr, {...mgr, 'stock': false}), isEmpty);
  });

  group('示範版照資料庫同一套', () {
    // 示範資料沒有一般兼職（只有自訂身分的會計），補一位
    Future<DemoRepository> signIn(String email) async {
      final repo = DemoRepository();
      await repo.signIn(email, 'x');
      repo.debugAddMember(MemberInfo(userId: 'u9', displayName: '工讀生', role: Role.parttime, active: true, email: 'p@demo'));
      return repo;
    }

    Future<RoleDefault> def(DemoRepository repo, Role r) async =>
        (await repo.roleDefaults('yc'))!.firstWhere((d) => d.role == r);
    Future<MemberInfo> who(DemoRepository repo, String id) async =>
        (await repo.storeMembers('yc')).firstWhere((m) => m.userId == id);

    test('原本的樣子：三個身分，都還沒設過；名單上沒有人算調過（會計除外）', () async {
      final repo = await signIn('owner@demo');
      final list = (await repo.roleDefaults('yc'))!;
      expect(list.map((d) => d.role), [Role.parttime, Role.staff, Role.manager]);
      expect(list.every((d) => !d.isSet), isTrue);
      expect(list.map((d) => d.people), [1, 1, 1], reason: '會計是自訂身分，不算兼職');
      expect(list.first.base, permsState(Role.parttime, const {}));
      expect((await def(repo, Role.staff)).base['revenue'], saas ? isNull : isTrue);
      final u3 = await who(repo, 'u3');
      expect(u3.adjusted, isEmpty);
      expect((await who(repo, 'u-acct')).adjusted, containsAll(['revenue', 'accounts', 'stock']));
    });

    test('改兼職的預設、一起改：沒調過的跟著變，單獨調過的那一項不動，自訂身分不動', () async {
      final repo = await signIn('owner@demo');
      final acctBefore = (await who(repo, 'u-acct')).state;
      final before = await def(repo, Role.parttime);
      final saved = await repo.setRoleDefault('yc', Role.parttime, {...before.base, 'revenue': true, 'stock': false},
          everyone: true, expect: before.base);
      expect((saved.base['revenue'], saved.base['stock'], saved.kept.isEmpty), (true, false, true));
      final now = await def(repo, Role.parttime);
      expect((now.isSet, now.base['revenue'], now.builtin['revenue']), (true, true, false));
      var m = await who(repo, 'u9');
      expect((m.state!['revenue'], m.state!['stock']), (true, false));
      expect(m.adjusted, isEmpty, reason: '跟著預設走，不算調過');
      expect((await who(repo, 'u-acct')).state, acctBefore);

      await repo.setMemberPerms('yc', 'u9', {...m.perms, 'docs': false}, expect: m.perms);
      await repo.setRoleDefault('yc', Role.parttime, const {'revenue': false, 'stock': true}, everyone: true);
      m = await who(repo, 'u9');
      expect(m.state!['docs'], isFalse, reason: '單獨關掉的照樣關著');
      expect((m.state!['revenue'], m.state!['stock']), (false, true));
      expect(m.adjusted, {'docs'});

      await repo.setMemberPerms('yc', 'u9', null, expect: m.perms);
      expect((await who(repo, 'u9')).adjusted, isEmpty, reason: '恢復＝照這家店的預設');
    });

    test('只有以後新增的：現在的人維持原本；新的邀請照預設，單獨調的記在邀請上', () async {
      final repo = await signIn('owner@demo');
      await repo.setRoleDefault('yc', Role.parttime, const {'revenue': true}, everyone: false);
      final m = await who(repo, 'u9');
      expect(m.state!['revenue'], isFalse);
      expect(m.adjusted, {'revenue'}, reason: '跟現在的預設不一樣了');
      await repo.staffCreate(fullName: '新來的甲', kind: 'part', stores: ['yc'], role: Role.parttime);
      expect((await repo.openInvites('yc')).first.perms, {'revenue': true});
      final d = await def(repo, Role.parttime);
      await repo.staffCreate(
          fullName: '新來的乙', kind: 'part', stores: ['yc'], role: Role.parttime, perms: {...d.base, 'revenue': false, 'purchases': true});
      expect((await repo.openInvites('yc')).first.perms, {'purchases': true});
    });

    test('還沒加入的有幾位算得出來（自訂身分不算）；營收單獨關掉的，帳務沒有跟著打開，回得出是誰', () async {
      final repo = await signIn('owner@demo');
      expect((await repo.roleDefaults('yc'))!.map((d) => d.invites), [0, 0, 0]);
      await repo.staffCreate(fullName: '等加入的甲', kind: 'part', stores: ['yc'], role: Role.parttime);
      await repo.staffCreate(
          fullName: '等加入的乙', kind: 'part', stores: ['yc'], role: Role.parttime, perms: {...(await def(repo, Role.parttime)).base, 'docs': false});
      await repo.createCustomInvite(['yc'], '等加入的會計', '會計', const {'revenue': true});
      expect((await repo.roleDefaults('yc'))!.map((d) => (d.role, d.invites)), [(Role.parttime, 2), (Role.staff, 0), (Role.manager, 0)]);

      await repo.setMemberPerms('yc', 'u3', const {'revenue': false}, expect: const {});
      final staff = await def(repo, Role.staff);
      final saved = await repo.setRoleDefault('yc', Role.staff, {...staff.base, 'revenue': true, 'accounts': true},
          everyone: true, expect: staff.base);
      expect(saved.kept, ['張哲瑋'], reason: '用班表上的名字，不是帳號的');
      final u3 = await who(repo, 'u3');
      expect((u3.state!['revenue'], u3.state!['accounts']), (false, false));
    });

    test('新增員工的邀請：加入後就是剛剛建的那一位，不會再多一個人（GPT RP26-07）', () async {
      final repo = await signIn('owner@demo');
      final r = await repo.staffCreate(fullName: '栗子', kind: 'part', stores: ['yc'], role: Role.parttime);
      final i = (await repo.openInvites('yc')).first;
      expect((i.shiftMode, i.shiftPersonId), ('person', r.people['yc']));
    });

    test('班表上同一個人只留一組碼：再邀請一次，之前那組就沒了；老闆發的店長不能換掉（GPT 複驗 RP26B）', () async {
      final repo = await signIn('owner@demo');
      final p = (await repo.shiftMonth('yc', DateTime.now())).people.firstWhere((p) => p.userId == null);
      Future<List<MemberInvite>> his() async => [for (final i in await repo.openInvites('yc')) if (i.shiftPersonId == p.id) i];
      await repo.createStaffInvite(['yc'], Role.staff, p.label, mode: 'person', personId: p.id, perms: {'payroll': true});
      expect((await his()).single.perms['payroll'], isTrue);
      await repo.createStaffInvite(['yc'], Role.staff, p.label, mode: 'person', personId: p.id, perms: {'stock': false});
      expect([for (final i in await his()) i.perms], [{'stock': false}], reason: '只剩新的那張，沒有薪資');
      await repo.createCustomInvite(['yc'], p.label, '會計', {'revenue': true}, mode: 'person', personId: p.id);
      expect([for (final i in await his()) i.label], ['會計']);
      final other = (await repo.openInvites('yc')).length;
      await repo.reissueInvite((await his()).single.id);
      expect([for (final i in await his()) (i.label, i.perms['revenue'])], [('會計', true)], reason: '重發照舊');
      expect((await repo.openInvites('yc')).length, other, reason: '別人的邀請不受影響');
      await repo.signOut();
      await repo.signIn('manager@demo.tw', 'x');
      await expectLater(repo.createStaffInvite(['yc'], Role.parttime, p.label, mode: 'person', personId: p.id),
          throwsA(predicate((e) => '$e'.contains('已經有邀請碼了'))));
      expect((await his()).single.label, '會計', reason: '老闆那張還在');
    });

    test('改身分＝換成新身分的預設', () async {
      final repo = await signIn('owner@demo');
      await repo.setRoleDefault('yc', Role.parttime, const {'docs': false}, everyone: true);
      await repo.setMemberRole('yc', 'u3', Role.parttime);
      final m = await who(repo, 'u3');
      expect((m.role, m.state!['docs']), (Role.parttime, false));
      expect(m.adjusted, isEmpty);
    });

    test('誰能改、亂填的、別台改過的都擋', () async {
      final repo = await signIn('owner@demo');
      final d = await def(repo, Role.parttime);
      await expectLater(repo.setRoleDefault('yc', Role.owner, const {'revenue': false}, everyone: true), throwsException);
      await expectLater(repo.setRoleDefault('yc', Role.parttime, const {'revenue': null}, everyone: true), throwsException,
          reason: '「只看昨天和今天」只有正職的營收、進貨有');
      await expectLater(repo.setRoleDefault('yc', Role.parttime, const {'accounts': true}, everyone: true), throwsException,
          reason: '帳務開、營收關：畫面上會一起動，硬送也不收');
      await repo.setRoleDefault('yc', Role.parttime, const {'docs': false}, everyone: true);
      await expectLater(repo.setRoleDefault('yc', Role.parttime, const {'stock': false}, everyone: true, expect: d.base),
          throwsA(isA<StaleWrite>()));
      final mgr = await signIn('manager@demo');
      expect(await mgr.roleDefaults('yc'), isNotNull, reason: '店長新增員工時要知道預設');
      await expectLater(mgr.setRoleDefault('yc', Role.parttime, const {'revenue': true}, everyone: true), throwsException);
      await expectLater(
          mgr.staffCreate(fullName: '偷開', kind: 'part', stores: ['yc'], role: Role.parttime, perms: const {'payroll': true}), throwsException);
      final staff = await signIn('staff@demo');
      await expectLater(staff.roleDefaults('yc'), throwsException);
    });

    test('店長的薪資、公版正職的營收＋進貨：跟原本的全店開關是同一份', () async {
      final repo = await signIn('owner@demo');
      await repo.setRoleDefault('yc', Role.manager, const {'payroll': false}, everyone: true);
      expect((await repo.attendanceSettings('yc')).managerPayroll, isFalse);
      expect((await who(repo, 'u2')).state!['payroll'], isFalse);
      await repo.setRoleDefault('yc', Role.manager, const {'payroll': true}, everyone: false);
      expect((await who(repo, 'u2')).state!['payroll'], isFalse, reason: '只有以後新增的：現在的店長照舊看不到');
      if (!saas) return;
      await repo.setRoleDefault('yc', Role.staff, const {'revenue': true, 'purchases': true}, everyone: true);
      expect(await repo.staffMoneyVisible('yc'), isTrue);
      expect((await who(repo, 'u3')).adjusted, isEmpty);
      await repo.setMemberPerms('yc', 'u3', const {'revenue': null}, expect: const {});
      final u3 = await who(repo, 'u3');
      expect(u3.state!.containsKey('revenue') && u3.state!['revenue'] == null, isTrue);
      expect(u3.adjusted, {'revenue'});
      await repo.setRoleDefault('yc', Role.staff, const {'revenue': true, 'purchases': false}, everyone: true);
      expect(await repo.staffMoneyVisible('yc'), isFalse, reason: 'LINE 群組照它：兩樣都開才算');
      expect((await who(repo, 'u3')).state!['revenue'], isNull, reason: '單獨調過的不動');
    });

    test('只能看的時候不能改', () async {
      final repo = await signIn('owner@demo');
      DemoRepository.debugReadOnly = true;
      addTearDown(() => DemoRepository.debugReadOnly = null);
      await expectLater(repo.setRoleDefault('yc', Role.parttime, const {'revenue': true}, everyone: true), throwsException);
    });
  });

  // 預覽、示範版拿來驗收的：原本只看登入的是誰，老闆改了開關，換他登入看到的還是舊的，看不出開關有沒有用
  group('示範版：老闆改了開關，登出換那個人登入，看到的跟著變', () {
    late DemoRepository repo;
    setUp(() async {
      repo = DemoRepository();
      await repo.signIn('owner@demo.tw', 'x');
    });
    Future<Membership> login(String who) async {
      await repo.signOut();
      await repo.signIn('$who@demo.tw', 'x');
      return (await repo.myMemberships()).firstWhere((m) => m.storeId == 'yc');
    }

    Future<void> setDefault(Role role, Perms change, {bool everyone = true}) async {
      final d = (await repo.roleDefaults('yc'))!.firstWhere((d) => d.role == role);
      await repo.setRoleDefault('yc', role, {...d.base, ...change}, everyone: everyone, expect: d.base);
    }

    final last = DateTime(bizToday().year, bizToday().month - 1);

    test('沒改過：三個身分都跟原本一樣', () async {
      for (final (who, role, pay) in [('manager', Role.manager, true), ('staff', Role.staff, false), ('part', Role.parttime, false)]) {
        final m = await login(who);
        expect((m.role, m.perms.isEmpty, await repo.payrollAccess('yc')), (role, true, pay), reason: who);
      }
    });

    test('在名單上改了身分，他登出再登入就是新的（GPT RP26-03：原本只看 Email，降成兼職的店長照樣看得到營收和月薪）', () async {
      await repo.setMemberRole('yc', 'u2', Role.parttime);
      await repo.setMemberRole('yc', 'u3', Role.manager);
      var m = await login('manager');
      expect((m.role, m.sees('revenue'), m.sees('staff'), m.sees('accounts')), (Role.parttime, false, false, false));
      expect(await repo.payrollAccess('yc'), isFalse);
      expect((await repo.staffDirectory('yc')).length, 1, reason: '只看得到自己');
      expect((await repo.monthlySummary('yc', last)).revenue, 0);
      await expectLater(repo.setMemberRole('yc', 'u3', Role.staff), throwsException, reason: '降職的人不能再改別人');
      m = await login('staff');
      expect((m.role, m.sees('staff'), m.inArea('schedule')!.isManager), (Role.manager, true, true));
      expect((await repo.staffDirectory('yc')).length, greaterThan(3));
      await expectLater(repo.setMemberRole('yc', 'u2', Role.manager), throwsException, reason: '升店長還不是老闆');
      await expectLater(repo.setRoleDefault('yc', Role.staff, const {'stock': false}, everyone: true), throwsException);
    });

    test('零用金、員工先墊的錢照「進貨與成本」：店長關掉就看不到；只開帳務的正職也看不到（同資料庫）', () async {
      if (!saas) return;
      await login('manager');
      expect(await repo.pettyCash('yc'), isNotNull);
      await login('owner');
      await setDefault(Role.manager, {'purchases': false});
      await setDefault(Role.staff, {'accounts': true, 'revenue': true, 'purchases': true});
      for (final who in ['manager', 'staff']) {
        await login(who);
        await expectLater(repo.pettyCash('yc'), throwsException, reason: who);
        await expectLater(repo.staffAdvances('yc'), throwsException, reason: who);
      }
    });

    test('正職：關掉庫存、打開排班和薪資', () async {
      await setDefault(Role.staff, {'stock': false, 'schedule': true, 'payroll': true});
      final m = await login('staff');
      expect((m.sees('stock'), m.inArea('schedule')!.isManager, m.sees('payroll'), m.sees('staff')), (false, true, true, false));
      expect(await repo.payrollAccess('yc'), isTrue);
      expect((await repo.payrollEstimate('yc', last)).rows.length, greaterThan(1), reason: '看得到大家的，不是只有自己');
      await expectLater(repo.setPayrollCompany('yc', 'x'), throwsA(anything), reason: '只有老闆能改的還是不行');
      expect((await repo.staffDirectory('yc')).length, 1, reason: '員工資料沒打開，只看得到自己');
    });

    test('正職：打開出勤管理、員工資料', () async {
      await login('staff');
      expect((await repo.attendanceMe('yc'))!.canManage, isFalse);
      final own = (await repo.overtimeList('yc', DateTime(2020), DateTime(2030))).length;
      await login('owner');
      await setDefault(Role.staff, {'attendance': true, 'staff': true});
      await login('staff');
      expect((await repo.attendanceMe('yc'))!.canManage, isTrue);
      expect((await repo.overtimeList('yc', DateTime(2020), DateTime(2030))).length, greaterThan(own));
      expect((await repo.staffDirectory('yc')).length, greaterThan(3));
      expect(await repo.roleDefaults('yc'), hasLength(3));
      await expectLater(setDefault(Role.staff, {'stock': false}), throwsA(anything), reason: '改預設還是只有老闆');
    });

    test('店長：關掉薪資、員工資料，打開帳務', () async {
      await login('manager');
      await expectLater(repo.payablesMonth('yc', last), throwsA(anything));
      await login('owner');
      await setDefault(Role.manager, {'payroll': false, 'staff': false, 'accounts': true});
      final m = await login('manager');
      expect((m.sees('payroll') && await repo.payrollAccess('yc'), m.sees('staff'), m.sees('accounts')), (false, false, true));
      await expectLater(repo.payrollMonth('yc', last), throwsA(anything));
      expect(await repo.payablesMonth('yc', last), isA<List<PayableItem>>());
      expect((await repo.staffDirectory('yc')).map((e) => e.personId), ['p1'], reason: '只看得到自己');
    });

    test('只有以後新增的：現在的正職不變；兼職登入的就是照預設的人', () async {
      await setDefault(Role.staff, {'stock': false}, everyone: false);
      await setDefault(Role.parttime, {'reservations': false, 'purchases': true}, everyone: false);
      expect((await login('staff')).sees('stock'), isTrue);
      final p = await login('part');
      expect((p.sees('reservations'), p.sees('purchases'), p.sees('stock'), p.sees('revenue')), (false, true, true, false));
    });

    test('只替一個人調：換他登入跟著變，稱呼也在', () async {
      final u = (await repo.storeMembers('yc')).firstWhere((m) => m.role == Role.staff);
      await repo.setMemberPerms('yc', u.userId, {...u.state!, 'handover': false, 'accounts': true, 'revenue': true}, label: '會計');
      final m = await login('staff');
      expect((m.sees('handover'), m.sees('accounts'), m.label), (false, true, '會計'));
      expect(await repo.payablesMonth('yc', last), isA<List<PayableItem>>());
    });

    test('只開帳務、沒開薪資和員工資料的店長：全店保費一樣多，但看不到每個人的投保薪資（Codex #558）', () async {
      final whole = (await repo.employerInsMonth('yc', last))!;
      expect((whole.total > 0, whole.counted.length > 1), (true, true));
      await setDefault(Role.manager, {'payroll': false, 'staff': false, 'accounts': true});
      await login('manager');
      final m = (await repo.employerInsMonth('yc', last))!;
      expect((m.summaryOnly, m.counted.length, m.total, m.summaryMissing), (true, 0, whole.total, whole.missingNames.isNotEmpty));
    });

    test('待匯款的勞健保：員工代扣的合計，店長登入也不會少算他自己那一份（Codex #558）', () async {
      if (!saas) return;
      await repo.preparePayroll('yc', last);
      Future<double> ins() async => (await repo.payablesMonth('yc', last)).firstWhere((x) => x.key == 'ins').amount;
      final owner = await ins();
      final mine = (await repo.payrollMonth('yc', last)).firstWhere((r) => r.personId == 'p1');
      expect(mine.insurance + mine.extras.laborIns + mine.extras.healthIns, greaterThan(0), reason: '店長自己有代扣，才測得到');
      await setDefault(Role.manager, {'accounts': true});
      await login('manager');
      expect((await repo.payrollMonth('yc', last)).firstWhere((r) => r.personId == 'p1').hidden, isTrue, reason: '明細照樣遮住他自己的');
      expect(await ins(), owner);
    });

    test('待匯款的月結廠商：只開帳務的正職看到的跟老闆一樣，不會因為進貨只看兩天就少列（同資料庫；Codex #558）', () async {
      if (!saas) return;
      final me = (await repo.myMemberships()).firstWhere((m) => m.storeId == 'yc');
      await tickVendors(repo, me, last);
      Future<List<(String, double)>> vendors() async =>
          [for (final x in await repo.payablesMonth('yc', last)) if (x.kind == 'vendor') (x.name, x.amount)];
      final owner = await vendors();
      expect(owner, isNotEmpty);
      await setDefault(Role.staff, {'accounts': true, 'revenue': true});
      await login('staff');
      // 每月 1 號，昨天就在上個月裡：那天他看得到昨天那幾筆，更早的照樣沒有（原本寫「一筆都沒有」，每月 1 號會失敗）
      final yesterday = bizToday().subtract(const Duration(days: 1));
      expect((await repo.billPurchases('yc', last)).where((p) => p.purchaseDate.isBefore(yesterday)), isEmpty, reason: '他自己看進貨，照樣只有昨天和今天的');
      expect(await vendors(), owner);
    });

    test('只開薪資、沒開員工資料的正職：算薪水照樣用得到大家的薪率（Codex #558）', () async {
      final whole = await repo.payrollEstimate('yc', last);
      await setDefault(Role.staff, {'payroll': true});
      await login('staff');
      final mine = await repo.payrollEstimate('yc', last);
      expect([for (final r in mine.rows) (r.name, r.rate, r.estimate)], [for (final r in whole.rows) (r.name, r.rate, r.estimate)]);
    });

    test('關掉員工資料、只開排班：成員名單、等待加入的邀請讀不到（同資料庫 member_perm_list；GPT 複驗 RP26B）', () async {
      await setDefault(Role.parttime, {'schedule': true});
      await setDefault(Role.manager, {'staff': false});
      for (final who in ['part', 'manager']) {
        final m = await login(who);
        expect((m.sees('schedule'), m.sees('staff')), (true, false), reason: who);
        await expectLater(repo.storeMembers('yc'), throwsA(predicate((e) => '$e'.contains('可以查看成員'))), reason: who);
      }
      await login('part');
      expect(await repo.openInvites('yc'), isEmpty);
    });

    test('關掉「進貨與成本」的店長：進貨單價、報價、廠商資料都讀不到（同資料庫 zz_perm_area_guard；GPT 複驗 RP26B）', () async {
      await login('manager');
      expect(await repo.purchaseQuoteLines('yc'), isNotEmpty);
      expect(await repo.vendorContacts('yc'), isNotEmpty);
      await login('owner');
      await setDefault(Role.manager, {'purchases': false});
      await login('manager');
      expect(await repo.purchaseQuoteLines('yc'), isEmpty);
      expect(await repo.purchaseQuoteEdits('yc'), isEmpty);
      expect(await repo.vendorContacts('yc'), isEmpty);
      expect(await repo.products('yc'), isNotEmpty, reason: '庫存照舊');
    });

    test('帳務只開在這家店：另一家店的支出寫不進去（Codex #558）', () async {
      await setDefault(Role.staff, {'accounts': true, 'revenue': true});
      await login('staff');
      final x = ExpenseItem(id: 'n1', name: '電費', category: 'misc', amount: 10);
      await repo.saveExpenseItem('yc', last, x, isNew: true);
      await expectLater(repo.saveExpenseItem('xc', last, x, isNew: true), throwsA(anything));
      await expectLater(repo.saveCardFeeRate('xc', 0.02), throwsA(anything));
      await expectLater(repo.savePlTitle('xc', 'x'), throwsA(anything));
    });

    test('薪資、員工資料只開在這家店：另一家店的看不到也改不了，店長也一樣（Codex #558）', () async {
      await setDefault(Role.staff, {'payroll': true, 'staff': true});
      for (final who in ['staff', 'manager']) {
        await login(who);
        await repo.payrollMonth('yc', last);
        expect(await repo.payrollAccess('xc'), isFalse, reason: who);
        for (final (name, call) in <(String, Future<Object?> Function())>[
          ('設定', () => repo.payrollSettings('xc')),
          ('預估', () => repo.payrollEstimate('xc', last)),
          ('草稿', () => repo.payrollMonth('xc', last)),
          ('總計', () => repo.payrollReport('xc', last)),
          ('帶入', () => repo.preparePayroll('xc', last)),
          ('發布', () => repo.publishPayroll('xc', last)),
          ('加班費', () => repo.setPayrollOvertime('xc', 'fixed', 1)),
          ('到職日', () => repo.saveHireDate('xc', 'p1', DateTime(2026))),
        ]) {
          await expectLater(call(), throwsA(predicate((e) => '$e'.contains('只有老闆') || '$e'.contains('沒有權限'))), reason: '$who $name');
        }
      }
    });

    test('關掉訂位、交接：小鈴鐺不再出現那些通知（同資料庫 zz_notif_area）', () async {
      Future<Set<String>> kinds() async => {for (final n in (await repo.notifications('yc')).items) n.kind};
      await login('manager');
      expect(await kinds(), containsAll(['reservation', 'schedule']));
      await login('owner');
      await setDefault(Role.manager, {'reservations': false, 'handover': false});
      await login('manager');
      final k = await kinds();
      expect(k.intersection({'reservation', 'handover', 'reminder'}), isEmpty);
      expect(k, contains('schedule'));
    });

    test('關掉營收、進貨的店長問小燈：不會照樣說出數字', () async {
      await setDefault(Role.manager, {'revenue': false, 'purchases': false, 'reservations': false});
      await login('manager');
      // help：掌燈的小燈帶著說明書，原本先照說明回成怎麼操作（GPT 複驗第三輪）
      for (final help in [null, '說明']) {
        for (final q in ['本月營業額多少', '這個月賺多少', '成本率多少', '明天幾組訂位']) {
          final a = (await repo.askAssistant('yc', q, const [], help: help)).answer;
          expect(a, contains('看不到'), reason: '$q（$help）');
          expect(a, isNot(matches(RegExp(r'\d,\d{3}|\d+ ?[組元%]'))), reason: '$q → $a');
        }
      }
      // 沒關掉的、問怎麼用的，照舊照說明回答
      expect((await repo.askAssistant('yc', '怎麼邀請同事加入', const [], help: '說明')).answer, isNot(contains('看不到')));
      // 報價單看得到（文件庫），上次實際進貨多少不說
      expect((await repo.askAssistant('yc', '報價哪家的 gin 便宜', const [])).answer, allOf(contains('990'), isNot(contains('1,080'))));
    });

    test('看不到薪資的店長問小燈賺多少：講明沒有扣薪水，不拿 0 去扣', () async {
      await setDefault(Role.manager, {'payroll': false});
      await login('manager');
      repo.assistantToday = () => DateTime(bizMonth().year, bizMonth().month, 0); // 上個月最後一天：每月 1 號這個月還沒有營收，那天會改答「還沒有營收」
      final a = (await repo.askAssistant('yc', '這個月賺多少', const [])).answer;
      expect(a, contains('沒有扣薪水'));
      expect(a, isNot(contains('人事預估')));
      expect(a, isNot(contains('看總覽的「本月損益」')), reason: '帳務沒開，總覽沒有那一塊（GPT 複驗 RP26C-03）');
      expect(a, contains('請問老闆'));
      expect((await repo.askAssistant('yc', '誰工時最多', const [])).answer, contains('老闆或店長才看得到'));
    });

    test('正職的營收、進貨：開著看得到金額；公版關掉先只剩昨天和今天', () async {
      await setDefault(Role.staff, {'revenue': true, 'purchases': true});
      await login('staff');
      expect((await repo.monthlySummary('yc', last)).revenue, greaterThan(0));
      final all = (await repo.revenueEntries('yc')).length, buys = (await repo.recentPurchases('yc', limit: 999)).length;
      if (!saas) return;
      await login('owner');
      await setDefault(Role.staff, {'revenue': null, 'purchases': true});
      await login('staff');
      expect((await repo.monthlySummary('yc', last)).revenue, 0);
      expect((await repo.revenueEntries('yc')).length, lessThan(all));
      expect((await repo.recentPurchases('yc', limit: 999)).length, buys, reason: '進貨另外算');
    });
  });
}
