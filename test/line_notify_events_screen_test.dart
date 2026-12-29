// 哪些通知發到 LINE 群組（ops 0162，公版）：沒改不能存、存好按鈕變「已存好」、改回預設、存失敗不會當作存好。
// App 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/line_notify_events_screen_test.dart
@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/line_notify_events_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/common.dart';

class _Repo extends DemoRepository {
  Set<String> stored = {'handover_important'};
  bool fail = false;
  int saves = 0;
  List<Completer<bool>>? asked; // 有給就先扣著：true＝讀到、false＝沒讀到
  @override
  Future<Set<String>> lineNotifyEvents(String storeId) async {
    if (asked case final list?) {
      list.add(Completer<bool>());
      if (!await list.last.future) throw Exception('ClientException: Load failed, uri=https://x');
    }
    return {...stored};
  }

  @override
  Future<void> saveLineNotifyEvents(String storeId, Set<String> events) async {
    saves++;
    if (fail) throw Exception('Failed to fetch');
    stored = {...events};
  }
}

Future<_Repo> _open(WidgetTester tester,
    {bool fail = false, Set<String>? stored, List<Completer<bool>>? asked}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390 * 3, 1600 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = _Repo()
    ..fail = fail
    ..asked = asked;
  if (stored != null) repo.stored = stored;
  final m = Membership(
      storeId: 's1', storeName: '示範小館', role: Role.owner, displayName: '示範');
  await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: LineNotifyEventsScreen(membership: m))));
  asked == null ? await tester.pumpAndSettle() : await tester.pump();
  return repo;
}

FilledButton _button(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byType(FilledButton));
bool _checked(WidgetTester tester, String key) =>
    tester
        .widget<CheckboxListTile>(find.byKey(ValueKey('line-event-$key')))
        .value ??
    false;

void main() {
  // 設定頁都照這個寫法：打卡設定、損益設定、點單設定、AI 設定
  testWidgets('同時讀了兩次、先送的晚回來：不蓋掉已經在改的（GPT 複查 SP30）', (tester) async {
    final asked = <Completer<bool>>[];
    await _open(tester, asked: asked);
    asked[0].complete(false);
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      tester.widget<ErrorView>(find.byType(ErrorView)).onRetry!();
    }
    await tester.pump();
    expect(asked, hasLength(3));
    asked[2].complete(true);
    await tester.pumpAndSettle();
    expect(_checked(tester, 'handover_important'), isTrue);
    await tester.tap(find.byKey(const ValueKey('line-event-handover_important')));
    await tester.pumpAndSettle();
    asked[1].complete(true);
    await tester.pumpAndSettle();
    expect(_checked(tester, 'handover_important'), isFalse, reason: '剛拿掉的勾不能又回來');
  });

  testWidgets('一開始只勾重要交接，沒改不能存', (tester) async {
    await _open(tester);
    expect(_checked(tester, 'handover_important'), isTrue);
    expect(_checked(tester, 'reminder'), isFalse);
    expect(_button(tester).onPressed, isNull);
    expect(find.text('已存好'), findsOneWidget);
  });

  testWidgets('勾新提醒 → 存檔 → 存進去、按鈕變已存好', (tester) async {
    final repo = await _open(tester);
    await tester.tap(find.byKey(const ValueKey('line-event-reminder')));
    await tester.pump();
    expect(find.text('存檔'), findsOneWidget);
    await tester.tap(find.text('存檔'));
    await tester.pumpAndSettle();
    expect(repo.stored, {'handover_important', 'reminder'});
    expect(find.text('已存好'), findsOneWidget);
  });

  testWidgets('改回預設只剩重要交接', (tester) async {
    await _open(tester, stored: {'reminder'});
    expect(_checked(tester, 'handover_important'), isFalse);
    await tester.tap(find.text('改回預設（只發重要交接）'));
    await tester.pump();
    expect(_checked(tester, 'handover_important'), isTrue);
    expect(_checked(tester, 'reminder'), isFalse);
  });

  testWidgets('存失敗：勾選沒存進去、按鈕還能再按（不當作存好）', (tester) async {
    final repo = await _open(tester, fail: true);
    await tester.tap(find.byKey(const ValueKey('line-event-schedule')));
    await tester.pump();
    await tester.tap(find.text('存檔'));
    await tester.pumpAndSettle();
    expect(repo.saves, 1);
    expect(repo.stored, {'handover_important'});
    expect(find.text('存檔'), findsOneWidget);
    expect(_button(tester).onPressed, isNotNull);
  });
}
