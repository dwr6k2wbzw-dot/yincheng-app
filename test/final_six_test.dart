// 收尾清單（2026-12-07，`/saas/` 最後 6 項）：
// #1 訂位頁切回來、通知鈴鐺讀到新訂位就重讀，切到別頁時不自動重讀
// #5 登入先看 Email 格式；兩個密碼欄各自顯示／隱藏；密碼太短也一起說兩次不一樣；切換登入／建立帳號時清掉紅字和密碼
// AppState 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/final_six_test.dart
@TestOn('browser')
library;

import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/data_changes.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/screens/login_screen.dart';
import 'package:yincheng_ops/screens/reservations_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _CountRepo extends DemoRepository {
  int reads = 0;
  int signIns = 0;
  @override
  Future<List<Reservation>> reservations(
      String storeId, DateTime from, DateTime to) {
    reads++;
    return super.reservations(storeId, from, to);
  }

  @override
  Future<void> signIn(String email, String password,
      {String? captchaToken}) async {
    signIns++;
    return super.signIn(email, password, captchaToken: captchaToken);
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    shownTab.value = null;
  });

  group('#1 訂位頁自動更新', () {
    Future<_CountRepo> pump(WidgetTester t) async {
      final repo = _CountRepo();
      await t.runAsync(() => repo.signIn('owner@demo', 'x'));
      final old = FlutterError.onError;
      FlutterError.onError = (d) {
        if (d.exceptionAsString().contains('overflowed')) return;
        old?.call(d);
      };
      addTearDown(() => FlutterError.onError = old);
      await t.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: Scaffold(
            body: ReservationsScreen(
              membership: Membership(
                  storeId: 'yc',
                  storeName: '示範酒吧',
                  role: Role.owner,
                  displayName: '示範'),
              embedded: true,
            ),
          ),
        ),
      ));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      return repo;
    }

    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
    }

    testWidgets('切去總覽再切回訂位：重讀一次（5 秒內剛讀過的不重讀）', (t) async {
      final repo = await pump(t);
      final first = repo.reads;
      expect(first, greaterThan(0));

      shownTab.value = '總覽';
      await settle(t);
      shownTab.value = '訂位';
      await settle(t);
      expect(repo.reads, first, reason: '剛打開不到 5 秒，不重讀');

      // 「5 秒內剛讀過」看的是真的時間（zgNow），要真的等
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5200)));
      shownTab.value = '總覽';
      await settle(t);
      shownTab.value = '訂位';
      await settle(t);
      expect(repo.reads, first + 1, reason: '切回訂位就重讀');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('通知鈴鐺讀到新訂位：在訂位頁馬上重讀；在別頁等切回來才讀', (t) async {
      final repo = await pump(t);
      final first = repo.reads;
      reservationsChanged.value++;
      await settle(t);
      expect(repo.reads, first + 1, reason: '停在訂位頁：馬上重讀');

      shownTab.value = '總覽';
      await settle(t);
      reservationsChanged.value++;
      await settle(t);
      expect(repo.reads, first + 1, reason: '在別頁先不讀');
      shownTab.value = '訂位';
      await settle(t);
      expect(repo.reads, first + 2, reason: '切回來馬上讀（不等 5 秒）');
      await t.pumpWidget(const SizedBox());
    });
  });

  group('#5 登入頁', () {
    Future<_CountRepo> pump(WidgetTester t) async {
      final repo = _CountRepo();
      t.view.physicalSize = const Size(390 * 3, 1000 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(
            theme: buildTheme(StorePalette.gold), home: const LoginScreen()),
      ));
      await t.pumpAndSettle();
      return repo;
    }

    Finder field(String label) =>
        find.ancestor(of: find.text(label), matching: find.byType(TextField));
    bool obscured(WidgetTester t, String label) =>
        t.widget<TextField>(field(label).first).obscureText;

    testWidgets('Email 格式不對：先在欄位下面說，不送出', (t) async {
      final repo = await pump(t);
      await t.enterText(field('Email'), 'notanemail');
      await t.enterText(field('密碼'), 'whatever1');
      await t.tap(find.widgetWithText(FilledButton, '登入'));
      await t.pumpAndSettle();
      expect(find.text('Email 格式不對，例如 name@gmail.com'), findsOneWidget);
      expect(repo.signIns, 0);
    });

    testWidgets('建立帳號：兩個密碼欄各自顯示；太短又不一樣兩個都說；回到登入清掉紅字、密碼遮回去', (t) async {
      await pump(t);
      await t.enterText(field('Email'), 'a@b.co');
      await t.enterText(field('密碼'), 'secret12');
      await t.tap(find.byTooltip('顯示密碼'));
      await t.pump();
      expect(obscured(t, '密碼'), isFalse);

      await t.tap(find.text('第一次使用？用邀請碼建立帳號'));
      await t.pumpAndSettle();
      expect(obscured(t, '設定密碼'), isTrue, reason: '切換後密碼遮回去');
      expect(t.widget<TextField>(field('設定密碼').first).controller!.text, '',
          reason: '登入打的密碼不帶過來');
      expect(
          t.widget<TextField>(field('Email').first).controller!.text, 'a@b.co',
          reason: 'Email 留著');

      await t.tap(find.byTooltip('顯示密碼').first);
      await t.pump();
      expect(obscured(t, '設定密碼'), isFalse);
      expect(obscured(t, '再輸入一次密碼'), isTrue, reason: '第二欄自己一個開關');

      await t.enterText(field('設定密碼'), '123');
      await t.enterText(field('再輸入一次密碼'), '456');
      await t.tap(find.widgetWithText(FilledButton, '建立帳號並加入'));
      await t.pumpAndSettle();
      expect(find.text('密碼至少 8 個字'), findsOneWidget);
      expect(find.text('兩次輸入的密碼不一樣'), findsOneWidget);

      await t.tap(find.text('已經有帳號？回到登入'));
      await t.pumpAndSettle();
      expect(find.text('密碼至少 8 個字'), findsNothing);
      expect(find.text('兩次輸入的密碼不一樣'), findsNothing);
      expect(obscured(t, '密碼'), isTrue);
    });
  });
}
