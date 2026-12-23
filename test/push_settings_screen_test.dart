// 手機通知（修改清單 #56、ops 0212；只在公版的「更多」）：讀不到金鑰、iPhone 要先加到主畫面、被擋掉、
// 打開／關掉（先跟瀏覽器要權限再存進資料庫）、同一支手機換帳號、登出一起關掉。
// App 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/push_settings_screen_test.dart
@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/push_open.dart';
import 'package:yincheng_ops/screens/push_settings_screen.dart';
import 'package:yincheng_ops/services/push.dart';
import 'package:yincheng_ops/theme.dart';

const _key = 'BKEYKEYKEY';
const _ep = 'https://fcm.googleapis.com/fcm/send/this-phone';

class _Repo extends DemoRepository {
  String? key = _key;
  List<PushPref>? prefs; // null：照示範版（老闆，九種）
  final prefSets = <String>[];
  String? failKind;
  Completer<void>? hold; // 有設：failKind 那一種等這個放開才失敗（模擬兩種同時在存）
  @override
  Future<List<PushPref>> pushPrefs() async => prefs ?? await super.pushPrefs();
  @override
  Future<void> pushPrefSet(String kind, bool on) async {
    prefSets.add('$kind=$on');
    if (kind == failKind) {
      if (hold != null) await hold!.future;
      throw Exception('message: 存不進去,');
    }
    await super.pushPrefSet(kind, on);
  }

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

  testWidgets('ops 0292：列出收得到的種類，每一種可以自己關', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, _Bridge(PushState.ok));
    for (final t in ['每日營運摘要', '新訂位、取消', '訂位待確認', '待匯款提醒', '文件快到期', '試用快到期']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    final sw = find.byKey(const Key('push-pref-digest'));
    expect(tester.widget<Switch>(sw).value, isTrue);
    await tester.ensureVisible(sw);
    await tester.tap(sw);
    await tester.pumpAndSettle();
    expect(repo.prefSets, ['digest=false']);
    expect(tester.widget<Switch>(sw).value, isFalse);
  });

  testWidgets('ops 0292：某一種存不進去，只退回那一種（另一種同時存好的不被蓋掉）', (tester) async {
    final repo = _Repo()
      ..failKind = 'trial'
      ..hold = Completer<void>();
    await _pump(tester, repo, _Bridge(PushState.ok));
    // 畫面拉長，每一種開關都在畫面上，不用捲
    tester.view.physicalSize = const Size(390 * 3, 2000 * 3);
    await tester.pumpAndSettle();
    final dg = find.byKey(const Key('push-pref-digest'));
    final tr = find.byKey(const Key('push-pref-trial'));
    // 先關試用（還在存），存的時候再關摘要（存好了），然後試用存失敗
    await tester.tap(tr);
    await tester.pump();
    await tester.tap(dg);
    await tester.pumpAndSettle();
    repo.hold!.complete();
    await tester.pumpAndSettle();
    expect(repo.prefSets, ['trial=false', 'digest=false']);
    expect(tester.widget<Switch>(dg).value, isFalse);
    expect(tester.widget<Switch>(tr).value, isTrue);
  });

  testWidgets('ops 0292：正職只列班表、今天要做；資料庫還沒 0292 照舊寫三件事', (tester) async {
    await _pump(
        tester,
        _Repo()
          ..prefs = const [
            PushPref('published', true),
            PushPref('changed', true),
            PushPref('reminder', false)
          ],
        _Bridge(PushState.ok));
    expect(find.text('每日營運摘要'), findsNothing);
    expect(tester.widget<Switch>(find.byKey(const Key('push-pref-reminder'))).value, isFalse);
    await _pump(tester, _Repo()..prefs = const [], _Bridge(PushState.ok));
    expect(find.text('有這三件事，會推到這支手機：'), findsOneWidget);
    expect(find.byKey(const Key('push-pref-digest')), findsNothing);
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
