import 'package:yincheng_ops/zg_now.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/open_api.dart';
import 'package:yincheng_ops/screens/open_api_screen.dart';
import 'package:yincheng_ops/theme.dart';

typedef _Json = Map<String, dynamic>;

class _Fake extends OpenApiClient {
  int loads = 0;
  bool enabled = true;
  bool fail = false;
  bool noHooks = false;
  num? actual;
  bool staleOnReview = false;
  int hookLoads = 0;
  _Json hookFields = {};
  final written = <String>[];
  String expires = '2099-01-01T19:45:00Z';
  final Completer<_Json> pending = Completer<_Json>();
  @override
  String get baseUrl => 'https://demo.invalid/example';
  @override
  bool get demo => false;
  @override
  Future<bool> visible() async => true;
  @override
  Future<_Json> overview() async {
    loads++;
    if (fail) throw StateError('private connection details');
    return {
      'enabled': enabled,
      'keys': [
        {
          'id': 'id',
          'name': '自動對帳',
          'scopes': ['revenue:read'],
          'suffix': '012345',
          'rpm': 30,
          'expires_at': expires,
          'last_used_at': null,
          'revoked_at': null
        },
      ],
      'reports': [
        {
          'id': 'p',
          'key_name': '收銀機',
          'biz_date': '2026-01-01',
          'amount': 0,
          'actual': actual,
          'created_at': '2026-01-01T19:00:00Z'
        },
        {
          'id': 'q',
          'key_name': '收銀機',
          'biz_date': '2026-01-02',
          'amount': -12.39,
          'actual': -12.38,
          'created_at': '2026-01-02T19:00:00Z'
        },
      ],
      'logs': [
        {'key_name': '自動對帳', 'action': 'purchases:read', 'status': 403, 'created_at': '2026-01-01T23:00:00Z'},
      ]
    };
  }

  @override
  Future<_Json> hookStatus() async {
    hookLoads++;
    if (noHooks) throw StateError('private connection details');
    return {
      'enabled': true,
      'host': 'hook.eu1.make.com',
      'last_status': 0,
      'last_at': '2026-01-01T23:00:00Z',
      'pending': 3,
      ...hookFields,
    };
  }

  @override
  Future<_Json> issue(String name, List<String> scopes, int days, int rpm) async {
    written.add('$name ${scopes.join(',')} $days $rpm');
    return pending.future;
  }

  @override
  Future<_Json> hookSet(String? url) async {
    written.add(url == null ? 'disable' : 'replace');
    hookFields = {};
    return {'ok': true, if (url != null) 'secret': 'test-only'};
  }
  @override
  Future<_Json> review(String id, String decision, num? expectedActual) async {
    written.add('$decision $id $expectedActual');
    if (staleOnReview) {
      actual = -0.01;
      throw OpenApiError.staleReport;
    }
    return {'ok': true};
  }
  @override
  Future<_Json> revoke(String id) async {
    written.add('revoke $id');
    return {'ok': true};
  }

  @override
  Future<_Json> extend(String id) async {
    written.add('extend $id');
    expires = zgNow().toUtc().add(const Duration(days: 90)).toIso8601String();
    return {'expires_at': expires};
  }
}

Finder _find(String id) => find.byKey(Key('open-api-$id'));

Future<void> _screen(WidgetTester t, OpenApiClient api,
    {String store = 'A',
    Role role = Role.owner,
    double width = 390,
    double scale = 1,
    StorePalette palette = StorePalette.gold}) async {
  t.view.physicalSize = Size(width, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  AppColors.p = palette;
  addTearDown(() => AppColors.p = StorePalette.gold);
  final m = Membership(storeId: store, storeName: '示範咖啡店 $store', role: role, displayName: '示範');
  await t.pumpWidget(MaterialApp(
    theme: buildTheme(palette),
    home: Builder(
        builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: OpenApiScreen(membership: m, client: api),
            )),
  ));
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String key) => _press(t, _find(key));

Future<void> _press(WidgetTester t, Finder f) async {
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(f, 220, scrollable: find.byType(Scrollable).first);
  }
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  testWidgets('未授權的店長、正職不查詢狀態', (t) async {
    final c = _Fake();
    for (final r in [Role.manager, Role.staff]) {
      await _screen(t, c, role: r);
      expect(find.textContaining('只有本店老闆'), findsOneWidget);
      expect(_find('add'), findsNothing);
    }
    expect(c.loads, 0);
  });

  testWidgets('連線錯誤不顯示底層資訊，可重試，通知服務失敗仍可撤銷', (t) async {
    final c = _Fake()..fail = true;
    await _screen(t, c);
    expect(find.textContaining('private'), findsNothing);
    c
      ..fail = false
      ..noHooks = true;
    await _press(t, find.text('再試一次'));
    expect(_find('revoke-id'), findsOneWidget);
    await _tap(t, 'tab-pos');
    expect(find.text('暫時讀不到通知設定'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
  });

  testWidgets('建立金鑰須主動勾選權限，送出中不能重送，完整金鑰僅在建立時顯示', (t) async {
    final c = _Fake();
    await _screen(t, c);
    await _tap(t, 'add');
    await _tap(t, 'save');
    expect(c.written, isEmpty);
    expect(find.text('請填寫串接名稱。'), findsOneWidget);
    expect(find.text('至少勾選一項權限。'), findsOneWidget);
    await t.enterText(_find('input'), '  收銀機  ');
    await _tap(t, 'pos:write');
    await _press(t, find.text('7 天'));
    await _press(t, find.text('10 次'));
    await _tap(t, 'save');
    expect(c.written, ['收銀機 pos:write 7 10']);
    await _tap(t, 'save');
    expect(c.written, hasLength(1));
    const fake = 'fake-test-only';
    c.pending.complete({'token': fake});
    await t.pumpAndSettle();
    expect(_find('secret'), findsNothing);
    await _tap(t, 'reveal');
    expect(t.widget<SelectableText>(_find('secret')).data, fake);
    String? clipboard;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard = call.arguments['text'] as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await _tap(t, 'copy-複製金鑰');
    expect(clipboard, fake);
    await _tap(t, 'copy-複製串接網址');
    expect(clipboard, c.baseUrl);
    await _tap(t, 'done');
    expect(_find('secret'), findsNothing);
    expect(_find('reveal'), findsNothing);
    expect(c.loads, 2);
  });

  testWidgets('期限與每分鐘上限的六個選項都使用內建中文字型', (t) async {
    await _screen(t, _Fake());
    await _tap(t, 'add');
    for (final label in ['7 天', '30 天', '90 天', '10 次', '30 次', '60 次']) {
      final chip = t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, label));
      expect((chip.label as Text).style?.fontFamily, AppFont.cjk, reason: label);
    }
  });

  const methods = {
    'revenue:read': 'GET /revenue?date=YYYY-MM-DD',
    'purchases:read': 'GET /purchases?month=YYYY-MM',
    'pos:write': 'POST /pos-reports',
  };
  Future<void> checkGuide(WidgetTester t, Iterable<String> scopes) async {
    await _press(t, find.byType(ExpansionTile));
    final snippets = t.widgetList<SelectableText>(find.byType(SelectableText)).map((w) => w.data ?? '');
    for (final entry in methods.entries) {
      expect(snippets.contains(entry.value), scopes.contains(entry.key), reason: entry.value);
    }
    final writes = scopes.contains('pos:write');
    expect(snippets.any((s) => s.contains('"amount"')), writes);
    expect(find.textContaining('Idempotency-Key'), writes ? findsOneWidget : findsNothing);
  }

  testWidgets('金鑰總覽保留三種串接方式的完整說明', (t) async {
    await _screen(t, _Fake());
    await checkGuide(t, methods.keys);
  });

  for (final scopes in const [
    ['pos:write'],
    ['revenue:read'],
    ['purchases:read'],
    ['revenue:read', 'purchases:read'],
    ['pos:write', 'revenue:read'],
    ['purchases:read', 'pos:write'],
    ['pos:write', 'revenue:read', 'purchases:read'],
  ]) {
    testWidgets('建立金鑰後僅說明已授權的操作與範例 ${scopes.join('、')}', (t) async {
      final api = OpenApiClient.demo('guide-${scopes.join('-')}');
      await _screen(t, api);
      await _tap(t, 'add');
      await t.enterText(_find('input'), '串接測試');
      for (final scope in scopes) {
        await _tap(t, scope);
      }
      await _tap(t, 'save');
      expect(find.text('金鑰已建立'), findsOneWidget);
      await checkGuide(t, scopes);
    });
  }

  testWidgets('五把有效金鑰到頂後仍可撤銷並釋出名額', (t) async {
    final api = OpenApiClient.demo('ui-limit');
    for (var n = 1; n <= 4; n++) {
      await api.issue('測試 $n', ['revenue:read'], 90, 60);
    }
    final first = (await api.overview())['keys'].first;
    await _screen(t, api);
    expect(find.textContaining('已達上限'), findsOneWidget);
    await _tap(t, 'add');
    expect(_find('input'), findsNothing);
    await _tap(t, 'revoke-${first['id']}');
    await _tap(t, 'confirm');
    expect((await api.overview())['keys'].firstWhere((v) => v['id'] == first['id'])['revoked_at'], isNotNull);
    await t.drag(find.byType(ListView).first, const Offset(0, 640));
    await t.pumpAndSettle();
    expect(find.textContaining('已達上限'), findsNothing);
    await _tap(t, 'add');
    expect(_find('input'), findsOneWidget);
  });

  testWidgets('複製失敗可手動選取，離開 App 再回來會遮住金鑰', (t) async {
    final api = OpenApiClient.demo('ui-hide');
    await _screen(t, api);
    await _tap(t, 'add');
    await t.enterText(_find('input'), '會計');
    await _tap(t, 'revenue:read');
    await _tap(t, 'save');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') throw PlatformException(code: 'denied');
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await _tap(t, 'copy-複製金鑰');
    expect(find.textContaining('無法複製'), findsOneWidget);
    await _tap(t, 'reveal');
    expect(_find('secret'), findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(_find('secret'), findsNothing);
    await _tap(t, 'done');
    expect(_find('reveal'), findsNothing);
  });

  testWidgets('分店切換中收到的舊店憑證不會顯示在新店', (t) async {
    final a = _Fake(), b = _Fake();
    await _screen(t, a);
    await _tap(t, 'add');
    await t.enterText(_find('input'), '會計');
    await _tap(t, 'purchases:read');
    await _tap(t, 'save');
    await _screen(t, b, store: 'B');
    a.pending.complete({'token': 'fake-only'});
    await t.pumpAndSettle();
    expect(_find('reveal'), findsNothing);
    expect(find.text('示範咖啡店 B'), findsOneWidget);
    expect(b.written, isEmpty);
  });

  testWidgets('停用時禁止發行新金鑰，撤銷舊金鑰需確認', (t) async {
    final c = _Fake()..enabled = false;
    await _screen(t, c);
    expect(find.text('未到期的金鑰'), findsOneWidget);
    await _tap(t, 'add');
    expect(_find('input'), findsNothing);
    await _tap(t, 'revoke-id');
    await _press(t, find.text('取消'));
    expect(c.written, isEmpty);
    await _tap(t, 'revoke-id');
    await _tap(t, 'confirm');
    expect(c.written, ['revoke id']);
  });

  testWidgets('快到期的金鑰寫剩幾天、會斷線；確認後延長 90 天，金鑰不換（ops 0372）', (t) async {
    final c = _Fake()..expires = zgNow().toUtc().add(const Duration(days: 2, hours: 5)).toIso8601String();
    await _screen(t, c);
    expect(find.textContaining('剩 3 天。到期那一刻串接就會斷掉'), findsOneWidget);
    await _tap(t, 'extend-id');
    expect(find.text('「自動對帳」再用 90 天？'), findsOneWidget);
    await _press(t, find.text('取消'));
    expect(c.written, isEmpty);
    await _tap(t, 'extend-id');
    await _tap(t, 'confirm');
    expect(c.written, ['extend id']);
    expect(find.textContaining('就會斷掉'), findsNothing);
    expect(find.text('已延長 90 天'), findsOneWidget);
  });

  testWidgets('示範版：延長之後紀錄寫「延長金鑰」；撤銷的不能延長', (t) async {
    final api = OpenApiClient.demo('ui-extend');
    final id = ((await api.overview())['keys'] as List).first['id'] as String;
    await api.extend(id);
    final o = await api.overview();
    expect(openApiDaysLeft((o['keys'] as List).first['expires_at']), 90);
    expect((o['logs'] as List).first['action'], 'extend');
    await api.revoke(id);
    await expectLater(api.extend(id), throwsA(isA<OpenApiError>()));
  });

  testWidgets('POS 日報清楚顯示差額，核對與忽略皆需確認', (t) async {
    final api = OpenApiClient.demo('ui-reports');
    final before = (await api.overview())['reports'] as List;
    await _screen(t, api);
    await _tap(t, 'tab-pos');
    expect(find.text(r'POS 多 $300'), findsOneWidget);
    expect(find.text('金額相符'), findsOneWidget);
    await _tap(t, 'checked-${before.first['id']}');
    await _press(t, find.text('取消'));
    expect((await api.overview())['reports'], hasLength(2));
    await _tap(t, 'checked-${before.first['id']}');
    await _tap(t, 'confirm');
    expect((await api.overview())['reports'], hasLength(1));
    await _tap(t, 'ignored-${before.last['id']}');
    await _tap(t, 'confirm');
    expect(find.textContaining('目前沒有待核對'), findsOneWidget);
    await _tap(t, 'tab-logs');
    expect(find.text('完成核對'), findsOneWidget);
    expect(find.text('忽略日報'), findsOneWidget);
  });

  for (final decision in ['checked', 'ignored']) {
    testWidgets('$decision 在確認期間未登錄變成零元，須重讀並重新確認才可送出', (t) async {
      final api = _Fake();
      await _screen(t, api);
      await _tap(t, 'tab-pos');
      await _tap(t, '$decision-p');
      api.actual = 0;
      await _tap(t, 'confirm');
      expect(api.written, isEmpty);
      expect(find.text(OpenApiError.staleReport.message), findsOneWidget);
      expect(find.text('金額相符'), findsOneWidget);
      expect(find.text('POS 日報 (2)'), findsOneWidget);
      expect(api.loads, 2);
      await _tap(t, '$decision-p');
      await _tap(t, 'confirm');
      expect(api.written, ['$decision p 0']);
      expect(api.hookLoads, 1);
    });
  }

  testWidgets('後端在送出前最後一刻發現營收異動，保留日報並更新差額', (t) async {
    final api = _Fake()..staleOnReview = true;
    await _screen(t, api);
    await _tap(t, 'tab-pos');
    await _tap(t, 'checked-p');
    await _tap(t, 'confirm');
    expect(api.written, ['checked p null']);
    expect(find.text(OpenApiError.staleReport.message), findsOneWidget);
    expect(find.text('已完成核對'), findsNothing);
    expect(find.text('POS 日報 (2)'), findsOneWidget);
    expect(find.text(r'POS 多 $0.01'), findsOneWidget);
    expect(api.loads, 3);
  });

  testWidgets('確認後重讀失敗時不進行核對，可重新整理，保留原日報', (t) async {
    final api = _Fake();
    await _screen(t, api);
    await _tap(t, 'tab-pos');
    await _tap(t, 'checked-p');
    api.fail = true;
    await _tap(t, 'confirm');
    expect(api.written, isEmpty);
    expect(find.text('無法讀取串接資訊'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    api.fail = false;
    await _press(t, find.text('再試一次'));
    expect(find.text('POS 日報 (2)'), findsOneWidget);
  });

  testWidgets('示範模式也會拒絕與畫面不一致的金額，包含未登錄與零元', (t) async {
    final api = OpenApiClient.demo('ui-compare');
    final id = (await api.overview())['reports'].first['id'] as String;
    for (final stale in [null, 0, 12380.01]) {
      await expectLater(api.review(id, 'ignored', stale), throwsA(same(OpenApiError.staleReport)));
    }
    expect((await api.overview())['reports'], hasLength(2));
  });

  testWidgets('通知設定暫時讀不到時顯示下次重試的台北時間並保留關閉操作', (t) async {
    final api = _Fake()
      ..hookFields = {'config_error': true, 'needs_reset': false, 'retry_at': '2026-01-01T23:05:00Z'};
    await _screen(t, api);
    await _tap(t, 'tab-pos');
    expect(find.text('通知設定暫時無法讀取，稍後會自動重試'), findsOneWidget);
    await _tap(t, 'hook-toggle');
    expect(find.textContaining('連線失敗'), findsNothing);
    expect(find.textContaining('2026/01/02 07:05'), findsOneWidget);
    await _tap(t, 'hook-remove');
    await _tap(t, 'confirm');
    expect(api.written, ['disable']);
  });

  testWidgets('通知暫停時提示重新設定，可更換網址並取得新簽章密鑰', (t) async {
    final api = _Fake()..hookFields = {'config_error': true, 'needs_reset': true, 'retry_at': null};
    await _screen(t, api);
    await _tap(t, 'tab-pos');
    expect(find.text('通知已暫停，請重新設定網址'), findsOneWidget);
    await _tap(t, 'hook-toggle');
    expect(find.textContaining('自動重試'), findsNothing);
    expect(find.textContaining('連線失敗'), findsNothing);
    expect(find.text('重新設定網址'), findsOneWidget);
    expect(_find('hook-remove'), findsOneWidget);
    await _tap(t, 'hook');
    expect(find.textContaining('正式接收網址'), findsOneWidget);
    expect(find.text('填入示範網址'), findsNothing);
    await t.enterText(_find('input'), 'https://demo.invalid/webhook/pos');
    await _tap(t, 'save');
    expect(api.written, isEmpty);
    await t.enterText(_find('input'), 'https://example.app.n8n.cloud/webhook/example-test-only');
    await _tap(t, 'save');
    expect(api.written, ['replace']);
    expect(_find('secret'), findsNothing);
    await _tap(t, 'reveal');
    expect(t.widget<SelectableText>(_find('secret')).data, 'test-only');
    await _tap(t, 'done');
    expect(find.textContaining('通知已暫停'), findsNothing);
  });

  testWidgets('示範通知不要求正式網址，格式錯誤後可一鍵填入範例並啟用', (t) async {
    final api = OpenApiClient.demo('ui-sample-hook');
    await _screen(t, api);
    await _tap(t, 'tab-pos');
    await _tap(t, 'hook-toggle');
    await _tap(t, 'hook');
    expect(find.textContaining('請勿輸入正式網址'), findsOneWidget);
    expect(find.textContaining('正式接收網址'), findsNothing);
    await t.enterText(_find('input'), 'https://hook.eu1.make.com/short');
    await _tap(t, 'save');
    expect((await api.hookStatus())['enabled'], false);
    expect(find.textContaining('正式 Webhook 網址'), findsNothing);
    await _press(t, find.text('填入示範網址'));
    final sample = t.widget<TextField>(_find('input')).controller!.text;
    expect(sample, 'https://demo.invalid/webhook/pos');
    await _tap(t, 'save');
    expect(find.text('已設定通知'), findsOneWidget);
    expect(_find('secret'), findsNothing);
    expect((await api.hookStatus())['host'], Uri.parse(sample).host);
  });

  testWidgets('Webhook 拒絕錯誤網址，儲存後隱藏網址及簽章密鑰，可確認移除', (t) async {
    final api = OpenApiClient.demo('ui-notices');
    await _screen(t, api);
    await _tap(t, 'tab-pos');
    await _tap(t, 'hook-toggle');
    await _tap(t, 'hook');
    await t.enterText(_find('input'), 'http://example.invalid/hook');
    await _tap(t, 'save');
    expect(find.textContaining('完整的 HTTPS'), findsOneWidget);
    expect((await api.hookStatus())['enabled'], false);
    await t.enterText(_find('input'), 'https://example.app.n8n.cloud/webhook/example-test-only');
    await _tap(t, 'reveal');
    await _tap(t, 'save');
    expect(_find('secret'), findsNothing);
    await _tap(t, 'reveal');
    expect(t.widget<SelectableText>(_find('secret')).data, startsWith('demo_signature_'));
    await _tap(t, 'done');
    expect(find.textContaining('example-test-only'), findsNothing);
    expect(find.textContaining('example.app.n8n.cloud'), findsOneWidget);
    if (_find('hook-remove').evaluate().isEmpty) await _tap(t, 'hook-toggle');
    await _tap(t, 'hook-remove');
    await _tap(t, 'confirm');
    expect((await api.hookStatus())['enabled'], false);
  });

  testWidgets('顯示台灣時間，分清未登錄和零元，保留小數，提供明確失敗原因', (t) async {
    await _screen(t, _Fake());
    expect(find.textContaining('2099/01/02 03:45'), findsOneWidget);
    await _tap(t, 'tab-pos');
    expect(find.text('掌燈尚無當日營收'), findsOneWidget);
    expect(find.text(r'POS 少 $0.01'), findsOneWidget);
    expect(find.text(r'−$12.39'), findsOneWidget);
    expect(find.textContaining('已扣除手記與跨日退款'), findsOneWidget);
    await _tap(t, 'hook-toggle');
    expect(find.textContaining('連線失敗'), findsOneWidget);
    await _tap(t, 'tab-logs');
    expect(find.textContaining('權限不足'), findsOneWidget);
    expect(find.textContaining('2026/01/02 07:00'), findsOneWidget);
  });

  for (final width in [320.0, 390.0, 1280.0]) {
    testWidgets('寬度 $width 的分頁、授權、說明保持可操作', (t) async {
      final api = OpenApiClient.demo('ui-width-$width');
      await _screen(t, api,
          width: width, scale: width == 320 ? 1.3 : 1, palette: width == 1280 ? StorePalette.light : StorePalette.gold);
      await _tap(t, 'tab-pos');
      await _tap(t, 'tab-logs');
      await _tap(t, 'tab-keys');
      await _tap(t, 'add');
      await t.enterText(_find('input'), '示範一組');
      await _tap(t, 'revenue:read');
      await _tap(t, 'save');
      await _tap(t, 'reveal');
      await _press(t, find.text('給串接人員的說明'));
      await _tap(t, 'done');
      expect(find.text('示範一組'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
