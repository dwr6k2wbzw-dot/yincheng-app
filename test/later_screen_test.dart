// 晚一點才載入的畫面（lib/later.dart）：還沒載入好先轉圈、好了就換成那一頁；載入不到說原因，可以再試一次；
// 開著的時候上了新版、舊檔案不在了，按「換成新版」才重新載入（不會自己重新載入，填到一半的不會不見）
@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/later.dart';
import 'package:yincheng_ops/services/net_back.dart';

import 'pick_error_browser.dart' as pick_error;
import 'retry_online_browser.dart' as retry_online;

void main() {
  retry_online.main();
  pick_error.main();

  Future<void> open(WidgetTester t, LaterPart part) => t.pumpWidget(MaterialApp(home: LaterPage(part, () => const Text('那一頁'))));

  /// 問有沒有新版走的是網頁的程式（JS），要真的等一下
  Future<void> settle(WidgetTester t) async {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump();
  }

  testWidgets('先轉圈，載入好就換成那一頁；同一塊只載一次', (t) async {
    final loaded = Completer<void>();
    var times = 0;
    final part = LaterPart(() {
      times++;
      return loaded.future;
    });
    await open(t, part);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    unawaited(part.load());
    loaded.complete();
    await t.pump();
    await t.pump();
    expect(find.text('那一頁'), findsOneWidget);
    expect((times, part.ready), (1, true));
  });

  testWidgets('連不上：說清楚，按「再試一次」就好', (t) async {
    globalContext['ycCheckUpdate'] = (() => Future.value(false.toJS).toJS).toJS;
    var ok = false;
    await open(t, LaterPart(() async => ok ? null : throw Exception('斷線')));
    await settle(t);
    expect(find.text('這一頁沒有載入成功，請檢查網路後再試一次'), findsOneWidget);
    ok = true;
    await t.tap(find.text('再試一次'));
    await settle(t);
    expect(find.text('那一頁'), findsOneWidget);
  });

  testWidgets('連不上：網路回來自己載入，不用按', (t) async {
    globalContext['ycCheckUpdate'] = (() => Future.value(false.toJS).toJS).toJS;
    var ok = false;
    NetBack.reset(probe: () async => ok);
    await open(t, LaterPart(() async => ok ? null : throw Exception('斷線')));
    await settle(t);
    await t.pump(const Duration(seconds: 20));
    expect(find.text('再試一次'), findsOneWidget);
    ok = true;
    await t.pump(const Duration(seconds: 15));
    await settle(t);
    expect(find.text('那一頁'), findsOneWidget);
  });

  testWidgets('上了新版：按「換成新版」才重新載入', (t) async {
    var reloads = 0;
    globalContext['ycCheckUpdate'] = (() => Future.value(true.toJS).toJS).toJS;
    globalContext['ycReload'] = (() => reloads++).toJS;
    await open(t, LaterPart(() async => throw Exception('檔案不在了')));
    await settle(t);
    expect(find.text('App 有新版，換成新版就能打開這一頁'), findsOneWidget);
    NetBack.one.now();
    await t.pump(const Duration(seconds: 30));
    expect(reloads, 0);
    await t.tap(find.text('換成新版'));
    expect(reloads, 1);
  });
}
