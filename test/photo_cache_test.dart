// 看過的進貨、交接、班表照片存在手機裡（tool/sw.js，老闆 2027-01-02）：登出、沒有人登入的時候，一張都不留。
//   flutter test --platform chrome test/photo_cache_test.dart
@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web/web.dart' as web;
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/main.dart';

/// tool/sw.js 存照片的那一格
Future<void> _savePhotos(WidgetTester t) => t.runAsync(() => web.window.caches.open('yc-photos').toDart);
Future<bool> _hasPhotos(WidgetTester t) async =>
    (await t.runAsync(() async => (await web.window.caches.has('yc-photos').toDart).toDart))!;

void main() {
  testWidgets('登入的時候照片留著；登出、換人登入、打開時沒有人登入，都清掉', (t) async {
    SharedPreferences.setMockInitialValues({});
    await _savePhotos(t);
    final repo = DemoRepository();
    await t.pumpWidget(YinchengApp(state: AppState(repo)));
    await t.pump();
    expect(await _hasPhotos(t), isFalse, reason: '打開時停在登入頁');

    await _savePhotos(t);
    await t.runAsync(() => repo.signIn('owner@demo.tw', 'x'));
    await t.pump();
    expect(await _hasPhotos(t), isFalse, reason: '換人登入：上一個人的不留給他');
    await _savePhotos(t);
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(await _hasPhotos(t), isTrue, reason: '還在用，留著');

    await t.runAsync(() => repo.signOut());
    await t.pump();
    expect(await _hasPhotos(t), isFalse, reason: '登出了');

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 40)); // 「加到手機桌面」那幾秒過去
  });
}
