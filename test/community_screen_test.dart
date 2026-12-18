// 掌櫃商圈第 1 階段（ops 0305）畫面：加入、本店名片、授權店長、退出（假的雲端）
// App 會載入網頁專用的程式，要用瀏覽器跑（pr-check 的 chrome 那一行）
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/community.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/community_screen.dart';
import 'package:yincheng_ops/theme.dart';

/// 假的商圈雲端：記住呼叫，狀態照呼叫改
class _FakeApi extends CommunityApi {
  _FakeApi(this.s);
  CommunityStatus s;
  final calls = <String>[];

  CommunityStatus _joined(
          String name, String area, String kind, String? intro) =>
      CommunityStatus(
          available: true,
          role: s.role,
          joined: true,
          card: CommunityCard(name: name, area: area, kind: kind, intro: intro),
          storeName: s.storeName,
          rulesVersion: s.rulesVersion,
          managers: s.managers);

  @override
  Future<CommunityStatus> status(String storeId) async => s;

  @override
  Future<void> join(String storeId,
      {required String name,
      required String area,
      required String kind,
      String? intro,
      required String rulesVersion}) async {
    calls.add('join $name/$area/$kind/${intro ?? '-'}/$rulesVersion');
    s = _joined(name, area, kind, intro);
  }

  @override
  Future<void> saveCard(String storeId,
      {required String name,
      required String area,
      required String kind,
      String? intro}) async {
    calls.add('save $name/$area/$kind');
    s = _joined(name, area, kind, intro);
  }

  @override
  Future<void> leave(String storeId) async {
    calls.add('leave');
    s = CommunityStatus(
        available: true,
        role: 'owner',
        storeName: s.storeName,
        rulesVersion: s.rulesVersion);
  }

  @override
  Future<void> setDelegate(String storeId, String userId, bool on) async {
    calls.add('delegate $userId $on');
    s = CommunityStatus(
        available: true,
        role: s.role,
        joined: s.joined,
        card: s.card,
        storeName: s.storeName,
        rulesVersion: s.rulesVersion,
        managers: [
          for (final m in s.managers) m.userId == userId ? m.copyWith(on: on) : m
        ]);
  }
}

final _m = Membership(
    storeId: 'a', storeName: '示範酒吧', role: Role.owner, displayName: '老闆');

Future<void> _open(WidgetTester t, _FakeApi api) async {
  t.view.physicalSize = const Size(1200, 2000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AppScope(
    state: AppState(DemoRepository()),
    child: MaterialApp(
        theme: buildTheme(StorePalette.gold),
        home: CommunityScreen(membership: _m, api: api)),
  ));
  await t.pumpAndSettle();
}

void main() {
  group('畫面', () {
    testWidgets('沒開放：只說還沒開放，沒有表單', (t) async {
      await _open(t, _FakeApi(CommunityStatus.hidden));
      expect(find.text('商圈還沒對這家店開放'), findsOneWidget);
      expect(find.byKey(const Key('community-join')), findsNothing);
    });

    testWidgets('被授權的店長：老闆還沒加入就只看到說明', (t) async {
      await _open(
          t,
          _FakeApi(const CommunityStatus(
              available: true,
              role: 'delegate',
              storeName: '示範酒吧',
              rulesVersion: 'v1')));
      expect(find.text('老闆還沒加入商圈'), findsOneWidget);
      expect(find.byKey(const Key('community-join')), findsNothing);
    });

    testWidgets('老闆加入：要同意規則、擋電話，加入後看到本店名片', (t) async {
      final api = _FakeApi(const CommunityStatus(
          available: true,
          role: 'owner',
          storeName: '示範酒吧',
          rulesVersion: 'v1',
          managers: [CommunityManager(userId: 'u1', name: '店長小美', on: false)]));
      await _open(t, api);
      expect(find.widgetWithText(TextField, '示範酒吧'), findsOneWidget,
          reason: '店名先帶入');

      await t.enterText(find.byKey(const Key('community-area')), '台北市大同區');
      await t.enterText(
          find.byKey(const Key('community-intro')), '訂位打 0225551234');
      await t.tap(find.byKey(const Key('community-join')));
      await t.pumpAndSettle();
      expect(find.text('要先同意商圈使用規則'), findsOneWidget);
      expect(find.text('名片不能放網址或電話'), findsOneWidget);
      expect(api.calls, isEmpty);

      await t.enterText(find.byKey(const Key('community-intro')), '老房子裡的調酒');
      await t.tap(find.byKey(const Key('community-agree')));
      await t.tap(find.byKey(const Key('community-join')));
      await t.pumpAndSettle();
      expect(api.calls, ['join 示範酒吧/台北市大同區/bar/老房子裡的調酒/v1']);
      expect(find.text('本店'), findsOneWidget);
      expect(find.text('大同區　酒吧'), findsOneWidget);
      expect(find.text('哪些店長也能用商圈'), findsOneWidget);
    });

    testWidgets('本店：授權店長、改名片、退出要確認', (t) async {
      final api = _FakeApi(const CommunityStatus(
        available: true,
        role: 'owner',
        joined: true,
        storeName: '示範酒吧',
        rulesVersion: 'v1',
        card: CommunityCard(name: '示範酒吧', area: '台北市大同區', kind: 'bar'),
        managers: [CommunityManager(userId: 'u1', name: '店長小美', on: false)],
      ));
      await _open(t, api);

      await t.tap(find.byKey(const Key('community-mgr-u1')));
      await t.pumpAndSettle();
      expect(api.calls.last, 'delegate u1 true');
      // 切到動態再切回本店，開關要照存好的值，不能跳回關（預覽時發現的問題）
      await t.tap(find.text('動態'));
      await t.pumpAndSettle();
      await t.tap(find.text('本店'));
      await t.pumpAndSettle();
      expect(
          t.widget<SwitchListTile>(find.byKey(const Key('community-mgr-u1'))).value,
          isTrue);

      await t.tap(find.byKey(const Key('community-edit')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-kind-cafe')));
      await t.tap(find.byKey(const Key('community-save')));
      await t.pumpAndSettle();
      expect(api.calls.last, 'save 示範酒吧/台北市大同區/cafe');
      expect(find.text('大同區　咖啡'), findsOneWidget);

      await t.tap(find.byKey(const Key('community-leave')));
      await t.pumpAndSettle();
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(api.calls.last, isNot('leave'));
      await t.tap(find.byKey(const Key('community-leave')));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, '退出'));
      await t.pumpAndSettle();
      expect(api.calls.last, 'leave');
      expect(find.byKey(const Key('community-join')), findsOneWidget,
          reason: '退出後回到加入畫面');
    });

    testWidgets('店長（被授權）：看得到本店名片，沒有授權名單、沒有退出', (t) async {
      await _open(
          t,
          _FakeApi(const CommunityStatus(
            available: true,
            role: 'delegate',
            joined: true,
            storeName: '示範酒吧',
            rulesVersion: 'v1',
            card: CommunityCard(name: '示範酒吧', area: '台北市大同區', kind: 'bar'),
          )));
      expect(find.byKey(const Key('community-edit')), findsOneWidget);
      expect(find.text('哪些店長也能用商圈'), findsNothing);
      expect(find.byKey(const Key('community-leave')), findsNothing);
    });
  });
}
