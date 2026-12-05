// 修改清單 #39：存好的提示放在標題列下面（不蓋住清單裡剛存的那一筆），3 秒後消失；回到別頁也照樣看得到。
// common.dart 會載入網頁專用的程式，要用瀏覽器跑：flutter test --platform chrome test/top_toast_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/widgets/common.dart';

void main() {
  testWidgets('存好後回上一頁：提示在上面、3 秒後消失、不擋點按', (t) async {
    var tapped = 0;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: const Text('清單')),
        body: Center(child: TextButton(onPressed: () => tapped++, child: const Text('清單上的按鈕'))),
        bottomNavigationBar: const SizedBox(height: 80),
      ),
    ));
    final nav = t.state<NavigatorState>(find.byType(Navigator));
    nav.push(MaterialPageRoute<void>(
      builder: (c) => Scaffold(
        body: TextButton(
          onPressed: () {
            showMessage(c, '已登記', top: true);
            Navigator.pop(c);
          },
          child: const Text('儲存'),
        ),
      ),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('儲存'));
    await t.pumpAndSettle();
    expect(find.text('已登記'), findsOneWidget);
    // 在標題列下面，不是在畫面下面
    expect(t.getTopLeft(find.text('已登記')).dy, lessThan(200));
    expect(find.byType(SnackBar), findsNothing);
    await t.tap(find.text('清單上的按鈕'));
    expect(tapped, 1);
    await t.pump(const Duration(seconds: 3));
    await t.pump();
    expect(find.text('已登記'), findsNothing);
  });

  testWidgets('錯誤訊息照舊用下面的提示條', (t) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (c) => TextButton(onPressed: () => showMessage(c, '存不進去', error: true, top: true), child: const Text('存')),
        ),
      ),
    ));
    await t.tap(find.text('存'));
    await t.pump();
    expect(find.byType(SnackBar), findsOneWidget);
  });
}
