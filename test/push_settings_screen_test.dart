// 手機通知（修改清單 #56、ops 0212；只在公版的「更多」）：讀不到金鑰、iPhone 要先加到主畫面、被擋掉、
// 打開／關掉（先跟瀏覽器要權限再存進資料庫）、同一支手機換帳號、登出一起關掉。
// App 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/push_settings_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/screens/push_settings_screen.dart';
import 'package:yincheng_ops/services/push.dart';
import 'package:yincheng_ops/theme.dart';

const _key = 'BKEYKEYKEY';
const _ep = 'https://fcm.googleapis.com/fcm/send/this-phone';

class _Repo extends DemoRepository {
  String? key = _key;
  final registered = <String>{};
  final subscribed = <String>[];
  final unsubscribed = <String>[];
  @override
  Future<String?> pushPublicKey() async => key;
  @override
  Future<bool> pushRegistered(String endpoint) async =>
      registered.contains(endpoint);
  @override
  Future<void> pushSubscribe(
      {required String endpoint,
      required String p256dh,
      required String auth,
      String? device}) async {
    subscribed.add('$endpoint|$p256dh|$auth');
    registered.add(endpoint);
  }

  @override
  Future<void> pushUnsubscribe(String endpoint) async {
    unsubscribed.add(endpoint);
    registered.remove(endpoint);
  }
}

class _Bridge implements PushBridge {
  _Bridge(this.state, {this.sub});
  PushState state;
  PushSub? sub;
  String? keyAsked;
  bool deny = false;
  @override
  PushState info() => state;
  @override
  Future<PushSub?> current() async => sub;
  @override
  Future<PushSub> subscribe(String publicKey) async {
    keyAsked = publicKey;
    if (deny) {
      state = PushState.denied;
      throw Exception('message: 通知被擋掉了,');
    }
    return sub = const PushSub(endpoint: _ep, p256dh: 'P256', auth: 'AUTH');
  }

  @override
  Future<String?> unsubscribe() async {
    final e = sub?.endpoint;
    sub = null;
    return e;
  }
}

Future<void> _pump(WidgetTester tester, _Repo repo, _Bridge bridge) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390 * 3, 900 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: PushSettingsScreen(key: UniqueKey(), bridge: bridge))));
  await tester.pumpAndSettle();
}

bool _switchOn(WidgetTester tester) =>
    tester.widget<SwitchListTile>(find.byKey(const Key('push-switch'))).value;
bool _switchEnabled(WidgetTester tester) =>
    tester
        .widget<SwitchListTile>(find.byKey(const Key('push-switch')))
        .onChanged !=
    null;

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('寫清楚有哪兩種通知', (tester) async {
    await _pump(tester, _Repo(), _Bridge(PushState.ok));
    expect(find.text('班表公布'), findsOneWidget);
    expect(find.text('你的班被換了'), findsOneWidget);
  });

  testWidgets('讀不到公開金鑰：說稍後再試、開關按不了', (tester) async {
    await _pump(tester, _Repo()..key = null, _Bridge(PushState.ok));
    expect(find.text('現在讀不到手機通知的設定，請稍後再打開這一頁試試。'), findsOneWidget);
    expect(_switchEnabled(tester), isFalse);
  });

  testWidgets('iPhone 還沒加到主畫面：列步驟、開關按不了', (tester) async {
    await _pump(tester, _Repo(), _Bridge(PushState.iosHome));
    expect(find.textContaining('iPhone 要先把這個 App 加到主畫面'), findsOneWidget);
    expect(find.textContaining('加入主畫面'), findsOneWidget);
    expect(_switchEnabled(tester), isFalse);
  });

  testWidgets('不支援的瀏覽器、被擋掉：寫怎麼辦', (tester) async {
    await _pump(tester, _Repo(), _Bridge(PushState.unsupported));
    expect(find.textContaining('這個瀏覽器收不到通知'), findsOneWidget);
    expect(_switchEnabled(tester), isFalse);
    await _pump(tester, _Repo(), _Bridge(PushState.iosDenied));
    expect(find.textContaining('iPhone 的「設定 → 通知」'), findsOneWidget);
    expect(_switchEnabled(tester), isFalse);
  });

  testWidgets('打開：先跟瀏覽器要（帶公開金鑰），再存進資料庫；關掉：兩邊都退', (tester) async {
    final repo = _Repo();
    final b = _Bridge(PushState.ok);
    await _pump(tester, repo, b);
    expect(_switchOn(tester), isFalse);
    expect(_switchEnabled(tester), isTrue);
    await tester.tap(find.byKey(const Key('push-switch')));
    await tester.pumpAndSettle();
    expect(b.keyAsked, _key);
    expect(repo.subscribed, ['$_ep|P256|AUTH']);
    expect(_switchOn(tester), isTrue);
    expect(find.text('這支手機會收到通知了'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));

    await tester.tap(find.byKey(const Key('push-switch')));
    await tester.pumpAndSettle();
    expect(repo.unsubscribed, [_ep]);
    expect(b.sub, isNull);
    expect(_switchOn(tester), isFalse);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('按了「不允許」：沒存進資料庫、改寫怎麼打開', (tester) async {
    final repo = _Repo();
    final b = _Bridge(PushState.ok)..deny = true;
    await _pump(tester, repo, b);
    await tester.tap(find.byKey(const Key('push-switch')));
    await tester.pumpAndSettle();
    expect(repo.subscribed, isEmpty);
    expect(_switchOn(tester), isFalse);
    expect(find.text('通知被擋掉了'), findsOneWidget);
    expect(find.textContaining('網站設定'), findsOneWidget);
    expect(_switchEnabled(tester), isFalse);
  });

  testWidgets('這支手機已經開過：綁在自己帳號＝開著；綁在別的帳號（換人登入）＝關著', (tester) async {
    final repo = _Repo()..registered.add(_ep);
    await _pump(
        tester,
        repo,
        _Bridge(PushState.iosOk,
            sub: const PushSub(endpoint: _ep, p256dh: 'P', auth: 'A')));
    expect(_switchOn(tester), isTrue);
    await _pump(
        tester,
        _Repo(),
        _Bridge(PushState.iosOk,
            sub: const PushSub(endpoint: _ep, p256dh: 'P', auth: 'A')));
    expect(_switchOn(tester), isFalse);
  });

  test('登出：綁在這個帳號的通知一起關掉；別人的不動', () async {
    final repo = _Repo()..registered.add(_ep);
    final b = _Bridge(PushState.ok,
        sub: const PushSub(endpoint: _ep, p256dh: 'P', auth: 'A'));
    await pushSignOutCleanup(repo, bridge: b);
    expect(repo.unsubscribed, [_ep]);
    expect(b.sub, isNull);

    final other = _Repo();
    final b2 = _Bridge(PushState.ok,
        sub: const PushSub(endpoint: _ep, p256dh: 'P', auth: 'A'));
    await pushSignOutCleanup(other, bridge: b2);
    expect(other.unsubscribed, isEmpty);
    expect(b2.sub, isNotNull);
  });
}
