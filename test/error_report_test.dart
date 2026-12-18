import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/services/error_report.dart';

void main() {
  test('預設關掉：沒有 SENTRY_DSN（兩家店、測試）就不動作', () {
    expect(ErrorReport.dsn, '');
    expect(ErrorReport.enabled, isFalse);
    // 沒開時叫了也不會出錯、不會送
    ErrorReport.install(release: 'x');
    ErrorReport.capture(StateError('x'), null);
  });

  test('DSN 轉成送出的網址；格式不對就不送', () {
    final u = ErrorReporter.endpointFor(
        'https://abc123@o45.ingest.us.sentry.io/678')!;
    expect(u.toString(),
        'https://o45.ingest.us.sentry.io/api/678/envelope/?sentry_key=abc123&sentry_version=7&sentry_client=zhanggui-web%2F1');
    expect(ErrorReporter.endpointFor('https://k@host.example/sub/9')!.path,
        '/sub/api/9/envelope/');
    expect(ErrorReporter.endpointFor(''), isNull);
    expect(ErrorReporter.endpointFor('http://k@host/1'), isNull,
        reason: '一定要 https');
    expect(ErrorReporter.endpointFor('https://host/1'), isNull, reason: '沒有金鑰');
    expect(ErrorReporter.endpointFor('https://k@host/abc'), isNull,
        reason: '專案編號要是數字');
  });

  test('個資遮掉、訊息最多 300 字', () {
    expect(ErrorReporter.scrub('寄給 boss@example.com 失敗'), '寄給 <email> 失敗');
    expect(ErrorReporter.scrub('電話 0912-345-678 不對'), '電話 <number> 不對');
    expect(ErrorReporter.scrub('store 0f8fad5b-d9cb-469f-a165-70867728950e'),
        'store <id>');
    expect(ErrorReporter.scrub('第 3 筆'), '第 3 筆');
    expect(ErrorReporter.scrub('a' * 400).length, 301);
  });

  test('組出來的 envelope：三行 JSON、帶版本與路徑，不帶網址參數', () {
    final r = ErrorReporter(
      endpoint: Uri.parse('https://h/api/1/envelope/'),
      dsn: 'https://k@h/1',
      release: 'abc12345',
      clock: () => DateTime.utc(2026, 12, 17, 4, 5),
      path: () => '/yincheng-app/saas/',
    );
    final lines = r
        .envelope(
            StateError('壞了 boss@example.com'), StackTrace.fromString('#0 main'),
            where: '畫面', eventId: 'e' * 32)
        .trim()
        .split('\n');
    expect(lines, hasLength(3));
    expect(jsonDecode(lines[0]), {
      'event_id': 'e' * 32,
      'sent_at': '2026-12-17T04:05:00.000Z',
      'dsn': 'https://k@h/1'
    });
    expect(jsonDecode(lines[1]), {'type': 'event'});
    final ev = jsonDecode(lines[2]) as Map<String, dynamic>;
    expect(ev['release'], 'zhanggui@abc12345');
    expect(ev['environment'], 'saas');
    expect(ev['level'], 'error');
    expect(ev['request'], {'url': '/yincheng-app/saas/'});
    expect(ev['tags'], {'where': '畫面'});
    expect(ev['exception']['values'][0]['type'], 'StateError');
    expect(ev['exception']['values'][0]['value'], 'Bad state: 壞了 <email>');
    expect(ev.containsKey('extra'), isFalse);
    expect(ev['exception']['values'][0]['stacktrace'], {
      'frames': [
        {'function': '#0 main'},
      ],
    });
  });

  test('錯誤的呼叫順序拆成 Sentry 的 frames（出錯的地方在最後）', () {
    final dart = ErrorReporter.stackFrames(StackTrace.fromString(
        '#0      Foo.bar (package:yincheng_app/a.dart:12:5)\n'
        '<asynchronous suspension>\n'
        '#1      main (package:flutter/src/b.dart:3)\n'));
    expect(dart, [
      {
        'function': 'main',
        'filename': 'package:flutter/src/b.dart',
        'lineno': 3,
        'in_app': false,
      },
      {
        'function': 'Foo.bar',
        'filename': 'package:yincheng_app/a.dart',
        'lineno': 12,
        'colno': 5,
        'in_app': true,
      },
    ]);
    final chrome = ErrorReporter.stackFrames(StackTrace.fromString('Error: x\n'
        '    at Object.a (https://h/saas/main.dart.js?v=1:1:2345)\n'
        '    at https://h/saas/other.js:4:5'));
    expect(chrome.last, {
      'function': 'Object.a',
      'filename': 'https://h/saas/main.dart.js',
      'lineno': 1,
      'colno': 2345,
      'in_app': true,
    });
    expect(chrome.first['filename'], 'https://h/saas/other.js');
    expect(chrome, hasLength(2));
    final ff = ErrorReporter.stackFrames(
        StackTrace.fromString('b@https://h/saas/main.dart.js:7:8'));
    expect(ff.single['function'], 'b');
    expect(ErrorReporter.stackFrames(null), isEmpty);
  });

  test('同一個錯誤只送一次、一次最多 10 則、網路斷線不送、送不出去不影響', () async {
    final sent = <String>[];
    final r = ErrorReporter(
      endpoint: Uri.parse('https://h/api/1/envelope/'),
      dsn: 'https://k@h/1',
      send: (url, body) async {
        sent.add(body);
        if (sent.length == 2) throw Exception('送不出去');
      },
    );
    expect(r.capture(StateError('a'), null), isTrue);
    expect(r.capture(StateError('a'), null), isFalse, reason: '同一個錯誤');
    expect(
        r.capture(Exception('ClientException: Failed to fetch'), null), isFalse,
        reason: '網路斷線');
    for (var i = 0; i < 20; i++) {
      r.capture(StateError('b$i'), null);
    }
    await Future<void>.delayed(Duration.zero);
    expect(sent, hasLength(10));
  });

  test('網頁版的非同步錯誤：包在 zone 裡接得到（Codex #488）', () async {
    final caught = <Object>[];
    ErrorReporter.runGuarded(
      () async {
        await Future<void>.delayed(Duration.zero);
        Future<void>.delayed(Duration.zero, () => throw StateError('沒人接的錯'));
      },
      (e, st) => caught.add(e),
      forward: false,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(caught, hasLength(1));
    expect(caught.single, isA<StateError>());
  });

  test('沒開時 ErrorReport.run 直接跑', () async {
    var ran = false;
    ErrorReport.run(() async => ran = true);
    await Future<void>.delayed(Duration.zero);
    expect(ran, isTrue);
  });
}
