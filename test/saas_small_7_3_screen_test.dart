// 第 7 批之 3「公版其他的 16 件」的畫面（測試報告 2026-12-23，ops 0372）：
// 加老闆、移交、被邀請的店長（F-11）；改店型（A-17）；分店照原店的設定（A-18）；日薪填勞健保（F-20）；
// 外送沒填抽成（C-09）、沒有請人填 0（C-10）。
//   flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/saas_small_7_3_screen_test.dart
@TestOn('browser')
library;

import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/booking_profile.dart';
import 'package:yincheng_ops/data/repository.dart' show StaleWrite;
import 'package:yincheng_ops/services/home_icon.dart';
import 'package:yincheng_ops/data/insurance.dart' show calcInsurance;
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/store_features.dart';
import 'package:yincheng_ops/data/store_owner.dart';
import 'package:yincheng_ops/data/subscription.dart';
import 'package:yincheng_ops/screens/add_branch_screen.dart';
import 'package:yincheng_ops/screens/booking_import_screen.dart';
import 'package:yincheng_ops/screens/dashboard_screen.dart';
import 'package:yincheng_ops/screens/home_shell.dart';
import 'package:yincheng_ops/screens/payroll_screen.dart';
import 'package:yincheng_ops/screens/plan_screen.dart';
import 'package:yincheng_ops/screens/purchase_quotes_card.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/screens/staff_screen.dart';
import 'package:yincheng_ops/screens/store_info_screen.dart';
import 'package:yincheng_ops/screens/store_owner_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/terms_consent.dart' show TermsGateView;
import 'package:yincheng_ops/widgets/format.dart' show ntd;

const _store = 'demo-new';
MemberInfo _person(String id, String name, Role role) => MemberInfo(userId: id, displayName: name, role: role, active: true, email: '$id@demo');

const _phone = Size(390, 844);

/// 剛開好的店；[kind]＝店型
class _Repo extends DemoRepository {
  Role role = Role.owner;
  OwnerState owner = const OwnerState(holderId: 'demo-user', meHolder: true);
  List<MemberInfo> others = const [];
  List<OwnerInvite> invites = const [];
  StoreKindPlan? plan;
  bool readOnly = false; // 試用到期
  bool canAddBranch = true; // 不是開帳號的老闆＝false
  List<TermsDoc> terms = const []; // 還沒同意的條款
  List<AppNotification>? bell; // 鈴鐺裡的通知
  String? fail;
  final did = <String>[];
  final copies = <List<String>>[];

  @override
  Future<List<Membership>> myMemberships() async => [Membership(storeId: _store, storeName: '轉角酒吧', role: role, displayName: '阿闆')];
  @override
  Future<List<MemberInfo>> storeMembers(String storeId) async => [_person('demo-user', '阿闆', role), ...others];
  @override
  Future<PayrollEstimate> payrollEstimate(String storeId, DateTime month) async => const PayrollEstimate([]); // 還沒有請人
  @override
  Future<SubscriptionStatus> subscriptionStatus(String storeId) async =>
      readOnly
          ? const SubscriptionStatus(managed: true, status: 'trial', access: 'readonly', daysLeft: 0)
          : canAddBranch
              ? await super.subscriptionStatus(storeId)
              : const SubscriptionStatus(
                  managed: true, status: 'trial', daysLeft: 30, priceFirst: 990, priceExtra: 690, canAddBranch: false);
  @override
  Future<OwnerState?> ownerState(String storeId) async => role == Role.owner ? owner : null;
  @override
  Future<OwnerState> offerOwner(String storeId, String userId, {required bool transfer}) async {
    did.add('${transfer ? 'transfer' : 'add'} $userId');
    return owner = OwnerState(
        holderId: owner.holderId, meHolder: owner.meHolder, owners: owner.owners, stores: owner.stores, linked: owner.linked,
        offer: OwnerOffer(id: 'o', transfer: transfer, toUserId: userId, toName: others.firstWhere((m) => m.userId == userId).displayName, fromName: '阿闆', expiresAt: DateTime(2027, 1, 1, 12)));
  }

  @override
  Future<NotificationFeed> notifications(String storeId) async => bell == null ? await super.notifications(storeId) : NotificationFeed(bell!, null);
  @override
  Future<List<TermsDoc>> termsPending() async => terms;
  @override
  Future<List<TermsDoc>> termsAccept(List<TermsDoc> docs) async => terms = const [];
  @override
  Future<OwnerState> cancelOwnerOffer(String storeId, String offerId) async {
    if (fail case final f?) throw Exception('message: $f');
    did.add('cancel $offerId');
    return owner = OwnerState(holderId: owner.holderId, meHolder: owner.meHolder, owners: owner.owners, stores: owner.stores, linked: owner.linked);
  }

  @override
  Future<OwnerState> removeOwner(String storeId, String userId) async {
    did.add('remove $userId');
    others = [for (final m in others) m.userId == userId ? _person(m.userId, m.displayName, Role.manager) : m];
    return owner = const OwnerState(holderId: 'demo-user', meHolder: true);
  }

  @override
  Future<void> stepDownOwner(String storeId) async {
    did.add('leave');
    role = Role.manager;
  }

  @override
  Future<List<OwnerInvite>> myOwnerInvites() async => invites;
  @override
  Future<void> answerOwnerInvite(String id, bool accept) async {
    if (fail case final f?) throw Exception('message: $f');
    did.add('${accept ? 'yes' : 'no'} $id');
    invites = const [];
    if (accept) role = Role.owner;
  }

  @override
  Future<StoreKindPlan> storeKindPlan(String storeId, String kind) async => plan ?? await super.storeKindPlan(storeId, kind);
  @override
  Future<void> changeStoreKind(String storeId, StoreKindPlan seen) async {
    did.add('kind ${seen.to}');
    await super.changeStoreKind(storeId, seen);
  }

  @override
  Future<String> addBranchStore(String fromStoreId, String storeName, {String? kind, List<String> copy = const []}) async {
    copies.add(copy);
    throw Exception('message: BRANCH_DEMO：示範版只能開一家店');
  }
}

Future<void> _settle(WidgetTester tester, [int times = 3]) async {
  for (var i = 0; i < times; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _tap(WidgetTester tester, Finder f, [int times = 3]) async {
  expect(f, findsOneWidget);
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _settle(tester, times);
}

Future<void> _key(WidgetTester tester, String key, [int times = 3]) => _tap(tester, find.byKey(Key(key)), times);

Future<AppState> _pump(WidgetTester tester, _Repo repo, Widget Function(Membership m) home,
    {String kind = 'bar', Future<void> Function()? before, Size size = const Size(430, 3600)}) async {
  SharedPreferences.setMockInitialValues({'install_hint_seen': true});
  await initializeDateFormatting('zh_TW');
  final keep = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed') || d.exceptionAsString().contains('ListTile background color')) return;
    keep?.call(d);
  };
  addTearDown(() => FlutterError.onError = keep);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    await repo.signIn('new@demo', 'demo');
    await repo.signupCreateStore('轉角酒吧', '阿闆', kind: kind);
    await before?.call();
  });
  final state = AppState(repo);
  await tester.runAsync(state.loadMemberships);
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
  final m = state.current!;
  await tester.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(StorePalette.gold), home: home(m))));
  await _settle(tester);
  return state;
}

/// 訊息、復原的倒數跑完，不留計時器
Future<void> _end(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 60));
}

void main() {
  if (!AppConfig.selfSignup) return;

  group('店家桌面圖示', () {
    const png = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
    testWidgets('新早餐店不開訂位也可以預覽、另存桌面圖，重開仍用同一張圖', (tester) async {
      final repo = _Repo();
      final calls = <List<String>>[];
      JSPromise<JSAny?> pick(JSString kind) => Future<JSAny?>.value(png.toJS).toJS;
      JSPromise<JSString> preview(JSString url, JSString bg) => Future.value(url).toJS;
      JSPromise<JSBoolean> install(JSString name, JSString url, JSString bg, JSString store) {
        calls.add([name.toDart, url.toDart, bg.toDart, store.toDart]);
        return Future.value((url.toDart.isEmpty || url.toDart == png).toJS).toJS;
      }
      JSString rendered() => png.toJS;
      final handlers = {'ycPickBrandImage': pick.toJS, 'ycPreviewHomeIcon': preview.toJS,
          'ycSetHomeIcon': install.toJS, 'ycHomeIconData': rendered.toJS};
      for (final e in handlers.entries) {
        final old = globalContext[e.key];
        globalContext[e.key] = e.value;
        addTearDown(() { globalContext[e.key] = old; });
      }
      final state = await _pump(tester, repo, (m) => StoreInfoScreen(membership: m),
          kind: 'other', size: const Size(360, 800));
      expect(state.isPosMode(_store), isTrue);
      await _key(tester, 'store-home-icon');
      expect(find.textContaining('尚未上傳 Logo'), findsOneWidget);
      for (final notice in ['公開瀏覽', '重新加一次']) {
        final text = find.textContaining(notice);
        expect(text, findsOneWidget);
        final paragraph = tester.renderObject<RenderParagraph>(text);
        expect(paragraph.didExceedMaxLines, isFalse, reason: '手機上應能完整讀到「$notice」的提示');
      }
      await _key(tester, 'home-icon-pick');
      await _tap(tester, find.text('米色'));
      expect(find.byKey(const Key('home-icon-preview')), findsOneWidget);
      await _key(tester, 'home-icon-save', 5);
      final saved = await repo.homeIconSettings(_store);
      expect(saved.background, '#F6F0E5');
      expect(homeIconUrl(repo, saved.logoUrl), png);
      expect((await repo.bookingProfile(_store))?.logoUrl, isNull);
      expect(calls.last, ['轉角酒吧', png, '#F6F0E5', _store]);
      await tester.pageBack();
      await _settle(tester);
      await _key(tester, 'store-home-icon');
      expect(find.byKey(const Key('home-icon-preview')), findsOneWidget);
      await _key(tester, 'home-icon-reset');
      await _key(tester, 'home-icon-save');
      expect((await repo.homeIconSettings(_store)).logoUrl, isNull);
      expect(repo.localBookingAsset(saved.logoUrl), isNull);
      await _end(tester);
    });

    test('訂位與桌面圖分開。示範圖不可跨店、刪掉使用中的圖或覆蓋別人的新版本', () async {
      final repo = _Repo();
      final bytes = base64Decode(png.split(',').last);
      final logo = await repo.uploadBookingAsset(_store, 'logo', bytes, 'image/png');
      await repo.saveBookingProfile(_store, BookingProfile(logoUrl: logo));
      final other = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=');
      final custom = await repo.uploadBookingAsset(_store, 'logo', other, 'image/png');
      expect(custom, isNot(logo));
      final saved = await repo.saveHomeIcon(_store, logoUrl: custom, version: null);
      await repo.deleteBookingAsset(custom);
      expect(repo.localBookingAsset(custom), other);
      expect(homeIconUrl(repo, (await repo.bookingProfile(_store))!.logoUrl), png);
      await expectLater(repo.saveHomeIcon('other-id', logoUrl: custom, version: null), throwsException);
      await expectLater(repo.saveHomeIcon(_store, version: null), throwsA(isA<StaleWrite>()));
      final reset = await repo.saveHomeIcon(_store, version: saved.version);
      expect(reset.source(await repo.bookingProfile(_store)), logo);
      await expectLater(repo.saveHomeIcon(_store, logoUrl: custom, version: saved.version), throwsA(isA<StaleWrite>()));
      await repo.saveHomeIcon(_store, logoUrl: custom, version: reset.version);
      await repo.signOut();
      await repo.signupCreateStore('第二家測試店', '店主', kind: 'other');
      expect((await repo.homeIconSettings(_store)).logoUrl, isNull);
      expect(await repo.bookingProfile(_store), isNull);
      expect(repo.localBookingAsset(custom), isNull);
    });
  });

  group('F-11 老闆與移交', () {
    testWidgets('方案與付款點進來；還沒有店長：先請他去邀人', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo, (m) => PlanScreen(membership: m));
      await _key(tester, 'plan-owner', 4);
      expect(find.text('現在的老闆'), findsOneWidget);
      expect(find.text('先請對方加入，當這家店的店長'), findsOneWidget);
      expect(find.byKey(const Key('owner-add')), findsNothing);
      expect(find.byKey(const Key('owner-transfer')), findsNothing);
      await _end(tester);
    });

    testWidgets('後來的老闆：方案頁不放「新增分店」，寫要請誰加（Codex P2）', (tester) async {
      await _pump(tester, _Repo()..canAddBranch = false, (m) => PlanScreen(membership: m));
      expect(find.byKey(const Key('plan-branch-holder')), findsOneWidget);
      expect(find.textContaining('新增分店（每月'), findsNothing);
      expect(find.textContaining('這個帳號的店：'), findsOneWidget);
      await _end(tester);
      await _pump(tester, _Repo(), (m) => PlanScreen(membership: m));
      expect(find.byKey(const Key('plan-branch-holder')), findsNothing);
      expect(find.textContaining('新增分店（每月'), findsOneWidget);
      await _end(tester);
    });

    testWidgets('加一位老闆：選店長、講清楚會怎樣、送出後等他回覆、可以取消', (tester) async {
      final repo = _Repo()..others = [_person('u2', '阿長', Role.manager), _person('u3', '阿正', Role.staff)];
      await _pump(tester, repo, (m) => StoreOwnerScreen(membership: m));
      await _key(tester, 'owner-add');
      expect(find.byKey(const Key('owner-pick-u3')), findsNothing, reason: '正職不列');
      await _key(tester, 'owner-pick-u2');
      expect(find.text('加 阿長 當老闆？'), findsOneWidget);
      expect(find.textContaining('u2@demo'), findsWidgets);
      await _key(tester, 'owner-confirm', 4);
      expect(repo.did, ['add u2']);
      expect(find.text('等 阿長 接受當老闆'), findsOneWidget);
      expect(find.textContaining('1/1 前按接受都可以'), findsOneWidget);
      expect(find.byKey(const Key('owner-add')), findsNothing, reason: '一次一個');
      await _key(tester, 'owner-cancel', 4);
      expect(repo.did.last, 'cancel o');
      expect(find.byKey(const Key('owner-add')), findsOneWidget);
      await _end(tester);
    });

    testWidgets('移交：先講還接著自己帳號的東西；有分店的不能一次交', (tester) async {
      final repo = _Repo()
        ..others = [_person('u2', '阿長', Role.manager)]
        ..owner = const OwnerState(holderId: 'demo-user', meHolder: true, linked: ['cloud', 'openapi']);
      await _pump(tester, repo, (m) => StoreOwnerScreen(membership: m, suggest: 'u2'));
      await _key(tester, 'owner-transfer');
      expect(find.text('把「轉角酒吧」交給 阿長？'), findsOneWidget, reason: '從員工名單點進來的，不用再選人');
      expect(find.textContaining('也不能自己改回來'), findsOneWidget);
      expect(find.textContaining('開放平台的金鑰'), findsOneWidget);
      await _tap(tester, find.text('取消'));
      expect(repo.did, isEmpty);
      await _end(tester);

      final two = _Repo()
        ..others = [_person('u2', '阿長', Role.manager)]
        ..owner = const OwnerState(holderId: 'demo-user', meHolder: true, stores: 2);
      await _pump(tester, two, (m) => StoreOwnerScreen(membership: m));
      expect(find.byKey(const Key('owner-transfer')), findsNothing);
      expect(find.textContaining('你有 2 家店'), findsOneWidget);
      await _end(tester);
    });

    testWidgets('按取消的時候對方已經接手：不是只跳「只有老闆可以改」，回主畫面說清楚', (tester) async {
      final repo = _Repo()
        ..others = [_person('u2', '阿長', Role.manager)]
        ..owner = OwnerState(
            holderId: 'demo-user', meHolder: true,
            offer: OwnerOffer(id: 'o', transfer: true, toUserId: 'u2', toName: '阿長', fromName: '阿闆', expiresAt: DateTime(2027, 1, 1, 12)));
      final state = await _pump(tester, repo, (m) => StoreOwnerScreen(membership: m));
      repo
        ..role = Role.manager
        ..fail = 'OWNER_ONLY：只有老闆可以改';
      await _key(tester, 'owner-cancel', 4);
      expect(state.current?.role, Role.manager);
      expect(find.text('阿長 已經接手「轉角酒吧」，你現在是店長'), findsOneWidget);
      await _end(tester);
    });

    testWidgets('兩位老闆：開帳號的可以改回店長；後來的只能自己退', (tester) async {
      final repo = _Repo()
        ..others = [_person('u2', '阿長', Role.owner)]
        ..owner = const OwnerState(holderId: 'demo-user', meHolder: true, owners: 2);
      await _pump(tester, repo, (m) => StoreOwnerScreen(membership: m));
      expect(find.textContaining('開這個帳號的'), findsOneWidget);
      await _key(tester, 'owner-remove-u2');
      await _key(tester, 'owner-confirm', 4);
      expect(repo.did, ['remove u2']);
      expect(find.byKey(const Key('owner-leave')), findsNothing, reason: '剩一位老闆，沒得退');
      await _end(tester);

      final later = _Repo()
        ..others = [_person('u2', '阿長', Role.owner)]
        ..owner = const OwnerState(holderId: 'u2', owners: 2);
      final state = await _pump(tester, later, (m) => StoreOwnerScreen(membership: m));
      expect(find.byKey(const Key('owner-remove-u2')), findsNothing);
      expect(find.textContaining('只有開這個帳號的老闆（阿長）'), findsOneWidget);
      await _key(tester, 'owner-leave');
      await _key(tester, 'owner-confirm', 4);
      expect([...later.did, state.current?.role], ['leave', Role.manager]);
      await _end(tester);
    });

    testWidgets('員工名單點店長：有「加他當老闆、把店交給他」；正職沒有', (tester) async {
      // 代號不要用 u2、u3：示範版把它們連到班表上的人了
      final repo = _Repo()..others = [_person('x2', '阿長', Role.manager), _person('x3', '阿正', Role.staff)];
      await _pump(tester, repo, (m) => StaffScreen(membership: m));
      await _key(tester, 'staff-member-x3');
      expect(find.byKey(const Key('staff-sheet-owner')), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await _settle(tester);
      await _key(tester, 'staff-member-x2');
      await _key(tester, 'staff-sheet-owner', 4);
      expect(find.byType(StoreOwnerScreen), findsOneWidget);
      await _end(tester);
    });

    OwnerInvite invite({bool transfer = true}) =>
        OwnerInvite(id: 'o1', storeId: _store, storeName: '轉角酒吧', transfer: transfer, fromName: '老張', expiresAt: DateTime(2027, 1, 1, 12));

    testWidgets('被邀請的店長：打開 App 就問；信箱沒驗證說清楚；接受之後變老闆、列出要換掉的', (tester) async {
      final repo = _Repo()
        ..role = Role.manager
        ..owner = const OwnerState(holderId: 'demo-user', meHolder: true, linked: ['cloud'])
        ..invites = [invite()]
        ..fail = 'OWNER_UNVERIFIED：請先到信箱點確認信，完成 Email 驗證，再回來接受';
      final state = await _pump(tester, repo, (m) => const HomeShell(), size: _phone);
      await _settle(tester, 4);
      expect(find.text('老張 想把「轉角酒吧」交給你'), findsOneWidget);
      expect(find.textContaining('不認識這個人或這家店'), findsOneWidget);
      await _key(tester, 'owner-invite-yes');
      expect(find.textContaining('請先到信箱點確認信'), findsOneWidget);
      expect(repo.did, isEmpty);
      repo.fail = null;
      await _key(tester, 'owner-invite-yes', 6);
      expect([...repo.did, state.current?.role], ['yes o1', Role.owner]);
      expect(find.text('「轉角酒吧」交給你了'), findsOneWidget);
      await _tap(tester, find.text('知道了'));
      expect(find.byKey(const Key('owner-invite')), findsNothing);
      await _end(tester);
    });

    testWidgets('還沒同意條款的：先看條款，同意之後才問要不要接手', (tester) async {
      final repo = _Repo()
        ..role = Role.manager
        ..terms = const [TermsDoc(doc: 'tos', version: '1', title: '服務條款', url: 'legal/terms.html')]
        ..invites = [invite()];
      final state = await _pump(tester, repo, (m) => const HomeShell(), size: _phone);
      await _settle(tester, 4);
      expect(find.byType(TermsGateView), findsOneWidget);
      expect(find.byKey(const Key('owner-invite')), findsNothing);
      await tester.runAsync(() => state.acceptTerms(state.termsPending));
      await _settle(tester, 4);
      expect(find.byKey(const Key('owner-invite')), findsOneWidget);
      await _end(tester);
    });

    testWidgets('條款改版：不同意也能先照原本的用，續付之前再看新版；第一次用的不能略過（老闆 2026-12-29）', (tester) async {
      List<TermsDoc> docs({bool first = false}) => [
            for (final (i, (title, url)) in termsLinks.indexed)
              TermsDoc(doc: const ['terms', 'privacy', 'dpa'][i], version: legalVersion, title: title, url: url, first: first),
          ];
      final repo = _Repo()..terms = docs();
      final state = await _pump(tester, repo, (m) => const HomeShell(), size: _phone);
      await _settle(tester, 4);
      expect(find.byType(TermsGateView), findsOneWidget);
      expect(find.text('這次改了什麼'), findsOneWidget);
      await _key(tester, 'terms-later', 5);
      expect(find.byType(TermsGateView), findsNothing, reason: '不同意也不能鎖在外面');
      await tester.runAsync(state.loadTerms);
      await _settle(tester);
      expect((state.termsPending.length, state.termsGate), (3, false), reason: '記著：重新打開 7 天內不再擋');

      // 方案頁看得到還沒同意；要續付先看新版，同意之後才寫信
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      nav.push(MaterialPageRoute<void>(builder: (_) => PlanScreen(membership: state.current!)));
      await _settle(tester, 4);
      expect(find.byKey(const Key('plan-terms')), findsOneWidget);
      await tester.scrollUntilVisible(find.byKey(const Key('plan-contact')), 300, scrollable: find.byType(Scrollable).last);
      await _key(tester, 'plan-contact');
      expect(find.text('先看一下新版的條款'), findsOneWidget);
      await _key(tester, 'terms-first-go', 5);
      expect(find.byType(PlanScreen), findsNothing);
      expect(find.byType(TermsGateView), findsOneWidget);
      await _tap(tester, find.byType(CheckboxListTile));
      await _tap(tester, find.text('同意並繼續'), 5);
      expect(find.byType(TermsGateView), findsNothing);
      expect(state.termsPending, isEmpty);

      repo.terms = docs(first: true);
      await tester.runAsync(state.loadTerms);
      await _settle(tester, 4);
      expect(find.byType(TermsGateView), findsOneWidget);
      expect(find.byKey(const Key('terms-later')), findsNothing, reason: '從來沒同意過的一定要同意');
      await _end(tester);
    });

    testWidgets('按了「晚點再說」：鈴鐺裡點那一則再問一次；已經取消的說清楚，不會打開老闆才能看的頁（Codex P2）', (tester) async {
      final repo = _Repo()
        ..role = Role.manager
        ..invites = [invite()]
        ..bell = [AppNotification(id: 1, kind: 'account', title: '老張 想把店交給你', body: '「轉角酒吧」', actorName: '老張', createdAt: DateTime.now())];
      await _pump(tester, repo, (m) => const HomeShell(), size: _phone);
      await _settle(tester, 4);
      await _key(tester, 'owner-invite-later');
      await _tap(tester, find.byTooltip('通知'), 4);
      await _tap(tester, find.textContaining('老張 想把店交給你'), 5);
      expect(find.byType(StoreOwnerScreen), findsNothing);
      expect(find.byKey(const Key('owner-invite')), findsOneWidget);
      await _key(tester, 'owner-invite-later');
      repo.invites = const [];
      await _tap(tester, find.byTooltip('通知'), 4);
      await _tap(tester, find.textContaining('老張 想把店交給你'), 5);
      expect(find.byKey(const Key('owner-invite')), findsNothing);
      expect(find.text('這個邀請已經取消或過期了'), findsOneWidget);
      await _end(tester);
    });

    testWidgets('晚點再說：這次打開不再問，點通知才再問；不要：回覆出去', (tester) async {
      final repo = _Repo()
        ..role = Role.manager
        ..invites = [invite(transfer: false)];
      final state = await _pump(tester, repo, (m) => const HomeShell(), size: _phone);
      await _settle(tester, 4);
      await _key(tester, 'owner-invite-later');
      await tester.runAsync(state.loadOwnerInvites);
      state.switchStore(state.current!);
      await _settle(tester);
      expect(find.byKey(const Key('owner-invite')), findsNothing);
      state.tabRequest.value = 'push:owner';
      await _settle(tester, 4);
      await _key(tester, 'owner-invite-no', 4);
      expect([...repo.did, state.current?.role], ['no o1', Role.manager]);
      await _end(tester);
    });
  });

  group('A-17 改店型', () {
    testWidgets('店家資料按「改」：先列出會變的，按下去才改，下面那一格跟著換', (tester) async {
      final repo = _Repo();
      final state = await _pump(tester, repo, (m) => StoreInfoScreen(membership: m));
      await _key(tester, 'store-kind');
      await _tap(tester, find.text('早餐店、小吃店'));
      expect(find.text('改成「早餐店、小吃店」？'), findsOneWidget);
      expect(find.textContaining('「訂位」那一格換成「點單」'), findsOneWidget);
      expect(find.text('營業日改成凌晨 3 點換日。'), findsOneWidget);
      await _tap(tester, find.text('取消'));
      expect(repo.did, isEmpty);
      await _tap(tester, find.text('早餐店、小吃店'));
      await _key(tester, 'kind-confirm', 5);
      expect([...repo.did, StoreFeatures.ofStore(_store).storeKind, state.isPosMode(_store)], ['kind other', 'other', true]);
      expect(find.byKey(const Key('store-kind')), findsOneWidget, reason: '回到店家資料');
      await _end(tester);
    });

    testWidgets('還有訂位沒處理：只說原因，不能改', (tester) async {
      final repo = _Repo()
        ..plan = StoreKindPlan.fromRpc({'to': 'other', 'from': 'bar', 'mode': 'pos', 'blocked': '還有 3 組之後的訂位，先到「訂位」處理完再改'});
      await _pump(tester, repo, (m) => StoreInfoScreen(membership: m));
      await _key(tester, 'store-kind');
      await _tap(tester, find.text('早餐店、小吃店'));
      expect(find.byKey(const Key('kind-blocked')), findsOneWidget);
      expect(find.byKey(const Key('kind-confirm')), findsNothing);
      await _tap(tester, find.text('知道了'));
      expect(repo.did, isEmpty);
      await _end(tester);
    });
  });

  testWidgets('A-18 新增分店：同一種店預設四樣都照原店；換店型預設不抄；自己點過照自己的', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, (m) => AddBranchScreen(membership: m));
    Future<void> build() async {
      await tester.enterText(find.byType(TextField).first, '轉角二店');
      await _tap(tester, find.text('建立分店'));
    }

    await build();
    expect(repo.copies.last, ['categories', 'lines', 'accounts', 'shifts']);
    await _tap(tester, find.text('飲料店').first);
    await build();
    expect(repo.copies.last, isEmpty);
    await _key(tester, 'branch-copy-lines');
    await build();
    expect(repo.copies.last, ['lines']);
    await _end(tester);
  });

  testWidgets('F-20 日薪的人：勞保、健保、眷屬都能填，照投保級距試算', (tester) async {
    final row = PayrollRow.fromRow({
      'person_id': 'd', 'name': '日薪仔', 'kind': 'full', 'pay_type': 'daily', 'base_amount': 1600, 'schedule_based': true,
      'editable': true, 'status': 'draft', 'auto_days': 20, 'days': 20, 'gross': 32000, 'updated_at': '2026-12-23T00:00:00Z',
    });
    await _pump(tester, _Repo(), (m) => PayrollEditScreen(membership: m, month: DateTime(2026, 11), row: row, insuranceCalc: true, insured: 29500));
    if (find.byKey(const Key('ins-calc')).evaluate().isEmpty) await _tap(tester, find.text('修改').first);
    expect(find.byKey(const Key('ins-calc')), findsOneWidget);
    expect(find.text(r'實際入帳金額 $32,000'), findsOneWidget);
    await _key(tester, 'ins-apply');
    final c = calcInsurance(DateTime(2026, 11), 29500, fullTime: true)!;
    for (final (label, v) in [('勞保費（自付）', c.labor), ('健保費（自付）', c.healthPerPerson)]) {
      final box = find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);
      expect(tester.widget<TextField>(box).controller!.text, '$v', reason: label);
    }
    expect(find.text('實際入帳金額 ${ntd(32000.0 - c.labor - c.healthPerPerson)}'), findsOneWidget);
    await _end(tester);
  });

  group('總覽的本月損益', () {
    /// 今天收現金 1,000、Uber Eats 9,000（抽成還沒填）
    Future<void> sell(_Repo repo) async {
      await repo.saveRevenueLine(_store, kind: 'pay', name: 'Uber Eats', bucket: 'delivery');
      final s = await repo.revenueLines(_store);
      String id(bool Function(RevenueLine l) f) => [...s.pay, ...s.sale].firstWhere(f).id;
      final cash = id((l) => l.isPay && l.name == '現金'), uber = id((l) => l.isDelivery && l.feeRate == null), sale = id((l) => !l.isPay);
      await repo.saveRevenueEntry(_store, RevenueEntry.withLines(bizDate: bizToday(), set: s, lines: {cash: 1000, uber: 9000, sale: 10000}));
    }

    testWidgets('C-10 沒有請人的店：寫「尚未輸入人事」，點進去可以直接「填 0」', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo, (m) => Scaffold(body: DashboardScreen(membership: m)), before: () => sell(repo));
      final warn = find.byKey(const Key('pl-missing-fixed'));
      expect(tester.widget<Text>(find.descendant(of: warn, matching: find.byType(Text))).data, contains('人事'));
      await _tap(tester, find.text('人事薪資'));
      expect(find.textContaining('還沒有算得到薪水的人'), findsOneWidget);
      await _key(tester, 'payroll-none', 5);
      expect((await tester.runAsync(() => repo.fixedCosts(_store, bizMonth())))!.payroll, 0);
      expect(warn.evaluate().isEmpty || !tester.widget<Text>(find.descendant(of: warn, matching: find.byType(Text))).data!.contains('人事'), isTrue);
      await _end(tester);
    });

    testWidgets('C-09 外送沒填抽成：寫出收了多少、沒有扣；點了直接去填', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo, (m) => Scaffold(body: DashboardScreen(membership: m)), before: () => sell(repo));
      expect(find.textContaining(r'外送平台收了 $9,000，還沒填抽成 %，沒有扣'), findsOneWidget);
      await _key(tester, 'pl-delivery-gap', 5);
      expect(find.text('抽成還沒填，損益不會扣'), findsWidgets);
      await _end(tester);
    });

    testWidgets('A-25 只能看的時候：刷卡手續費、人事、其他支出「新增」都先講，不打開視窗', (tester) async {
      final repo = _Repo();
      final state = await _pump(tester, repo, (m) => Scaffold(body: DashboardScreen(membership: m)), before: () => sell(repo));
      repo.readOnly = true;
      await tester.runAsync(state.loadSubscription);
      await _settle(tester);
      expect(state.sub.readOnly, isTrue);
      await _tap(tester, find.text('人事薪資'));
      expect(find.byKey(const Key('payroll-none')), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('只能看'), findsWidgets);
      await _end(tester);

      final two = _Repo();
      final s2 = await _pump(tester, two, (m) => Scaffold(body: SingleChildScrollView(child: Column(children: [DashboardScreen(membership: m, expensesMonth: bizMonth()), PurchaseQuotesCard(membership: m)]))));
      two.readOnly = true;
      await tester.runAsync(s2.loadSubscription);
      await _settle(tester);
      for (final t in ['新增', '新增酒水品項']) {
        final add = find.text(t);
        if (add.evaluate().isEmpty) fail('找不到「$t」');
        await tester.tap(add.first, warnIfMissed: false);
        await _settle(tester);
        expect(find.byType(AlertDialog), findsNothing, reason: t);
        expect(find.byType(BottomSheet), findsNothing, reason: t);
        expect(find.textContaining('只能看'), findsWidgets, reason: t);
      }
      await _end(tester);
    });
  });

  testWidgets('F-06 點一筆進貨：看得到買了哪些；打開修改也列出來，說明數量怎麼改', (tester) async {
    final repo = _Repo();
    late Purchase row;
    final state = await _pump(tester, repo, (_) => const Scaffold(body: Text('首頁')), before: () async {
      final cat = (await repo.costCategories()).firstWhere((c) => c.selectable).code;
      final id = await repo.savePurchaseWithItems(
          purchase: NewPurchase(
              storeId: _store, purchaseDate: bizToday(), categoryCode: cat, vendorName: '測試菜行', amount: 380, paidBy: 'vendor', clientRequestId: 'f06', noReceipt: true),
          items: [PurchaseItem(name: '高麗菜', qty: 2, unit: '顆', unitPrice: 90), PurchaseItem(name: '雞蛋', qty: 1, unit: '盒', unitPrice: 200)]);
      row = (await repo.monthPurchases(_store, bizMonth())).firstWhere((p) => p.id == id);
    });
    final m = state.current!;
    purchaseTapped(tester.element(find.text('首頁')), m, row, '餐食').ignore();
    await _settle(tester, 4);
    Finder items(String t) => find.descendant(of: find.byKey(const Key('purchase-items')), matching: find.textContaining(t));
    expect(find.text('買了 2 樣'), findsOneWidget);
    expect([items('高麗菜'), items(r'2 顆 × $90'), items('雞蛋')], everyElement(findsOneWidget));
    await tester.tapAt(const Offset(10, 10));
    await _settle(tester);
    tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute<void>(builder: (_) => PurchaseFormScreen(membership: m, editing: row))).ignore();
    await _settle(tester, 5);
    expect(find.text('這張單的品項'), findsOneWidget);
    expect(items('高麗菜'), findsOneWidget);
    expect(find.textContaining('請刪掉這筆重新登記'), findsOneWidget);
    await _end(tester);
  });

  testWidgets('B-18 匯入訂位的預覽：小孩、不在訂位時段的先列出來看；少 0 的手機補好', (tester) async {
    final repo = _Repo();
    final day = bizToday().add(const Duration(days: 20));
    final d = '${day.year}/${day.month}/${day.day}';
    final csv = '日期,時間,大人,小孩,姓名,電話\n$d,19:00,2,2,王家,912345678\n$d,07:30,2,,早鳥,0922333444\n$d,20:00,4,,林先生,0933444555';
    JSPromise<JSAny?> pick(JSString accept, JSNumber maxMb) =>
        Future<JSAny?>.value(jsonEncode({'name': '舊系統.csv', 'data': 'data:text/csv;base64,${base64Encode(utf8.encode(csv))}'}).toJS).toJS;
    globalContext['ycPickFile'] = pick.toJS;
    await _pump(tester, repo, (m) => BookingImportScreen(membership: m), before: () async {
      await repo.saveReservationSettings(_store, {'slot_times': ['18:00', '19:00', '20:00', '21:00'], 'weekday_slot_times': <String, dynamic>{}, 'closed_weekdays': <int>[]});
    });
    await _tap(tester, find.text('選擇檔案'), 6);
    expect(find.textContaining('2 筆匯入前看一下'), findsOneWidget);
    expect(find.text('大人 2＋小孩 2'), findsOneWidget);
    expect(find.text('不在訂位時段（18:00～21:00）'), findsOneWidget);
    expect(find.textContaining('0912345678'), findsOneWidget);
    expect(find.text('其他會匯入的訂位'), findsOneWidget);
    await _end(tester);
  });
}
