// 提醒改內容、交接被改寫（驗收報告 GPT63C 02／03，ops 0265）。人名都是示範資料（虛構）。
@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/screens/handover_screen.dart';
import 'package:yincheng_ops/services/net_back.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/lazy_indexed_stack.dart';

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  WorkReminder daily(String title, [String? detail]) =>
      WorkReminder(id: 'r1', title: title, detail: detail, repeat: 'daily', startDate: DateTime(2026, 1, 1));
  ReminderDone done(DateTime occ, {String? title, String? detail, String? kept}) =>
      ReminderDone('r1', occ, 'u1', '陳小安', DateTime(2026, 12, 14, 18), doneTitle: title, doneDetail: detail, keptName: kept);

  group('ReminderDone.changedFrom', () {
    final occ = DateTime(2026, 12, 14);
    test('打勾時的內容跟現在一樣＝還算做完（前後空白不算改）', () {
      expect(done(occ, title: '補冰塊', detail: '').changedFrom(daily(' 補冰塊 ')), isFalse);
    });
    test('標題或說明改了＝做的是舊內容', () {
      expect(done(occ, title: '補冰塊').changedFrom(daily('補冰塊和檸檬')), isTrue);
      expect(done(occ, title: '補冰塊', detail: '兩包').changedFrom(daily('補冰塊', '三包')), isTrue);
    });
    test('舊資料庫沒有快照（null）＝當作一樣，不會整批變回沒做', () {
      expect(done(occ).changedFrom(daily('完全不同')), isFalse);
    });
  });

  test('今天的提醒：內容改過的那筆算還沒做（排前面、數量要算）', () {
    final today = DateTime(2026, 12, 14);
    HandoverBoard board(ReminderDone d) =>
        HandoverBoard(const [], [daily('補冰塊和檸檬')], {ReminderDone.keyOf('r1', today): d}, const [], const {});
    expect(board(done(today, title: '補冰塊')).pendingCount(today), 1);
    expect(board(done(today, title: '補冰塊和檸檬')).pendingCount(today), 0);
    expect(board(done(today, title: '補冰塊和檸檬', kept: '王店長')).pendingCount(today), 0);
  });

  test('過了那天：內容改過、還沒照新內容做的提醒要留著（Codex P2）', () {
    final due = DateTime(2026, 12, 10);
    final today = DateTime(2026, 12, 14);
    final once = WorkReminder(id: 'r1', title: '換新酒單', repeat: 'once', dueDate: due, startDate: DateTime(2026, 1, 1));
    HandoverBoard board(ReminderDone d) =>
        HandoverBoard(const [], [once], {ReminderDone.keyOf('r1', due): d}, const [], const {});
    expect(board(done(due, title: '印酒單')).pendingCount(today), 1);
    expect(board(done(due, title: '換新酒單')).pendingCount(today), 0);
    expect(board(done(due, title: '換新酒單')).todayItems(today), isEmpty);
  });

  test('交接改寫紀錄照時間排、舊內容讀得到', () {
    final n = HandoverNote.fromRow({
      'id': 'n1',
      'body': '新的',
      'author_id': 'u1',
      'author_name': '王店長',
      'created_at': '2026-12-14T10:00:00Z',
      'edited_at': '2026-12-14T12:00:00Z',
      'edited_name': '林調酒師',
      'handover_revisions': [
        {'old_body': '第二版', 'edited_name': '林調酒師', 'edited_at': '2026-12-14T12:00:00Z'},
        {'old_body': '第一版', 'edited_name': '王店長', 'edited_at': '2026-12-14T11:00:00Z'},
      ],
    });
    expect([for (final v in n.revisions) v.oldBody], ['第一版', '第二版']);
    expect(n.revisions.last.editedName, '林調酒師');
  });

  test('只改清單：修改紀錄有改之前的清單，最後修改人看修改紀錄（Codex P2）', () {
    final n = HandoverNote.fromRow({
      'id': 'n2',
      'body': '',
      'author_id': 'u1',
      'author_name': '王店長',
      'created_at': '2026-12-14T10:00:00Z',
      'handover_revisions': [
        {'old_body': '', 'old_items': ['冰塊兩包', '檸檬一袋'], 'edited_name': '林調酒師', 'edited_at': '2026-12-14T12:00:00Z'},
      ],
    });
    expect(n.revisions.single.oldItems, ['冰塊兩包', '檸檬一袋']);
    expect(n.editedAt, isNull);
    expect(n.lastEditedName, '林調酒師');
    expect(n.lastEditedAt, DateTime.parse('2026-12-14T12:00:00Z').toLocal());
  });

  Future<(DemoRepository, Membership)> signIn(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    final ms = await tester.runAsync(() async {
      await repo.signIn('owner@demo', 'x');
      return repo.myMemberships();
    });
    return (repo, ms!.firstWhere((m) => m.role == Role.owner));
  }

  Future<void> pump(WidgetTester tester, DemoRepository repo, Membership m) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: HandoverScreen(membership: m))));
    await tester.pumpAndSettle();
  }

  testWidgets('提醒打勾後被改內容：這次變回沒做、寫出做的是舊內容；點一下照新內容做完', (tester) async {
    final (repo, m) = await signIn(tester);
    final today = bizToday();
    late WorkReminder r;
    await tester.runAsync(() async {
      await repo.saveReminder(m.storeId, WorkReminder(id: '', title: '補冰塊', repeat: 'daily', startDate: today), isNew: true);
      r = (await repo.handoverBoard(m.storeId)).reminders.firstWhere((x) => x.title == '補冰塊');
      await repo.setReminderDone(m.storeId, r.id, today, true);
      await repo.saveReminder(
          m.storeId,
          WorkReminder(id: r.id, title: '補冰塊和檸檬', repeat: 'daily', startDate: r.startDate, createdBy: r.createdBy));
    });
    await pump(tester, repo, m);
    await tester.tap(find.byType(Tab).at(1)); // 第二個分頁：提醒
    await tester.pumpAndSettle();
    expect(find.textContaining('做完的是改之前的「補冰塊」'), findsOneWidget);

    await tester.tap(find.text('補冰塊和檸檬').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('做完的是改之前的'), findsNothing);
    final d = (await tester.runAsync(() => repo.handoverBoard(m.storeId)))!.done[ReminderDone.keyOf(r.id, today)]!;
    expect(d.doneTitle, '補冰塊和檸檬');
  });

  testWidgets('只改字、這次不用重做：完成照算，寫出是誰說不用重做', (tester) async {
    final (repo, m) = await signIn(tester);
    final today = bizToday();
    await tester.runAsync(() async {
      await repo.saveReminder(m.storeId, WorkReminder(id: '', title: '補冰塊', repeat: 'daily', startDate: today), isNew: true);
      final r = (await repo.handoverBoard(m.storeId)).reminders.firstWhere((x) => x.title == '補冰塊');
      await repo.setReminderDone(m.storeId, r.id, today, true);
      await repo.saveReminder(m.storeId,
          WorkReminder(id: r.id, title: '補冰塊（兩包）', repeat: 'daily', startDate: r.startDate, createdBy: r.createdBy));
      await repo.refreshReminderDone(r.id, today, keep: true);
    });
    await pump(tester, repo, m);
    await tester.tap(find.byType(Tab).at(1)); // 第二個分頁：提醒
    await tester.pumpAndSettle();
    expect(find.textContaining('做完的是改之前的'), findsNothing);
    expect(find.textContaining('說這次不用重做'), findsOneWidget);
  });

  testWidgets('上一次（昨天）做完的每週提醒改錯字：照樣問要不要重做，選只改字就照算（Codex P2）', (tester) async {
    final (repo, m) = await signIn(tester);
    final today = bizToday();
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    late WorkReminder r;
    await tester.runAsync(() async {
      await repo.saveReminder(
          m.storeId,
          WorkReminder(
              id: '', title: '擦酒櫃', repeat: 'weekly', weekday: yesterday.weekday % 7,
              startDate: DateTime(today.year, today.month, today.day - 14)),
          isNew: true);
      final r0 = (await repo.handoverBoard(m.storeId)).reminders.firstWhere((x) => x.title == '擦酒櫃');
      // 示範資料新增時開始日是今天：改回兩週前開始的舊提醒
      await repo.saveReminder(
          m.storeId,
          WorkReminder(
              id: r0.id, title: r0.title, repeat: 'weekly', weekday: r0.weekday,
              startDate: DateTime(today.year, today.month, today.day - 14), createdBy: r0.createdBy));
      r = (await repo.handoverBoard(m.storeId)).reminders.firstWhere((x) => x.title == '擦酒櫃');
      await repo.setReminderDone(m.storeId, r.id, yesterday, true);
    });
    await pump(tester, repo, m);
    await tester.tap(find.byType(Tab).at(1)); // 第二個分頁：提醒
    await tester.pumpAndSettle();
    await tester.tap(find.text('擦酒櫃').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '要做什麼'), '擦酒櫃和吧台');
    await tester.tap(find.text('儲存').last);
    await tester.pumpAndSettle();
    expect(find.text('這次要照新內容重做嗎？'), findsOneWidget);
    await tester.tap(find.text('只改字，不用重做'));
    await tester.pumpAndSettle();
    final d = (await tester.runAsync(() => repo.handoverBoard(m.storeId)))!.done[ReminderDone.keyOf(r.id, yesterday)]!;
    expect(d.doneTitle, '擦酒櫃和吧台');
    expect(d.keptName, isNotNull);
  });

  testWidgets('交接只改清單：一樣留修改紀錄，點開看得到改之前的清單（Codex P2）', (tester) async {
    final (repo, m) = await signIn(tester);
    late String id;
    await tester.runAsync(() async {
      await repo.addHandover(m.storeId, '', const ['冰塊兩包', '檸檬一袋'], null);
      id = (await repo.handoverBoard(m.storeId)).notes.firstWhere((n) => n.items.any((i) => i.body == '檸檬一袋')).id;
      await repo.updateHandover(id, '', const ['冰塊兩包', '萊姆一袋']);
      await repo.updateHandover(id, '', const ['萊姆一袋', '冰塊兩包']); // 只換順序不算
    });
    await pump(tester, repo, m);
    expect(find.text('修改紀錄（1）'), findsOneWidget);
    await tester.tap(find.byKey(Key('handover-revisions-$id')));
    await tester.pumpAndSettle();
    expect(find.text('・檸檬一袋'), findsOneWidget);
  });

  testWidgets('交接改寫：留下修改紀錄，點開看得到改之前的內容', (tester) async {
    final (repo, m) = await signIn(tester);
    late String id;
    await tester.runAsync(() async {
      await repo.addHandover(m.storeId, '冰箱溫度偏高，明天叫人來修', const [], null);
      id = (await repo.handoverBoard(m.storeId)).notes.firstWhere((n) => n.body.startsWith('冰箱溫度')).id;
      await repo.updateHandover(id, '冰箱已經修好了', const []);
    });
    await pump(tester, repo, m);
    expect(find.byKey(Key('handover-revisions-$id')), findsOneWidget);
    await tester.tap(find.byKey(Key('handover-revisions-$id')));
    await tester.pumpAndSettle();
    expect(find.text('冰箱溫度偏高，明天叫人來修'), findsOneWidget);
  });

  testWidgets('斷網時打開交接、切到班表：網路回來不會把沒看到的交接標成已讀，切回交接才算（GPT 複驗 SP30）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = _Offline();
    final m = (await tester.runAsync(() async {
      await repo.signIn('owner@demo', 'x');
      return repo.myMemberships();
    }))!
        .firstWhere((m) => m.role == Role.owner);
    NetBack.reset(probe: () async => !repo.offline);
    addTearDown(NetBack.reset);
    final state = AppState(repo);
    // 公版兼職的下方分頁：交接、班表
    Future<void> tab(int i) async {
      await tester.pumpWidget(AppScope(
          state: state,
          child: MaterialApp(
              theme: buildTheme(StorePalette.gold),
              home: Scaffold(
                  body: LazyIndexedStack(
                      index: i,
                      ids: const ['交接', '班表'],
                      scope: m.storeId,
                      children: [HandoverScreen(membership: m, embedded: true), const Text('班表頁')])))));
      await tester.pumpAndSettle();
    }

    await tab(0);
    expect(find.text(noNetworkText), findsOneWidget);
    await tab(1);
    repo.offline = false;
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(repo.marked, isEmpty, reason: '人在看班表，沒看到新的交接');
    await tab(0);
    expect(find.text(noNetworkText), findsNothing, reason: '切回來馬上重讀');
    expect(repo.marked.single, isNotEmpty);
  });

  testWidgets('交接還在讀、資料回來前就切到班表：沒看到的不算讀過，切回來才算（GPT 複查 SP30）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = _Offline()..offline = false;
    final m = (await tester.runAsync(() async {
      await repo.signIn('owner@demo', 'x');
      return repo.myMemberships();
    }))!
        .firstWhere((m) => m.role == Role.owner);
    final state = AppState(repo);
    Future<void> tab(int i) => tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
            theme: buildTheme(StorePalette.gold),
            home: Scaffold(
                body: LazyIndexedStack(
                    index: i,
                    ids: const ['交接', '班表'],
                    scope: m.storeId,
                    children: [HandoverScreen(membership: m, embedded: true), const Text('班表頁')])))));

    repo.slow = Completer<void>();
    await tab(0);
    await tester.pump();
    await tab(1);
    repo.slow!.complete();
    await tester.pumpAndSettle();
    expect(repo.marked, isEmpty, reason: '資料回來的時候人在看班表');
    await tab(0);
    await tester.pumpAndSettle();
    expect(repo.reads, 2, reason: '切回來重讀一次：同事可能剛改寫，看到的要是最新的');
    expect(repo.marked.single, isNotEmpty, reason: '切回來看到了');
    await tab(1);
    await tab(0);
    await tester.pumpAndSettle();
    expect(repo.reads, 2, reason: '看過的不用每次切回來都重讀');
  });
}

class _Offline extends DemoRepository {
  bool offline = true;
  Completer<void>? slow;
  int reads = 0;
  final marked = <List<String>>[]; // 每一次標成已讀的是哪幾則

  @override
  Future<HandoverBoard> handoverBoard(String storeId, {bool withSchedule = false}) async {
    reads++;
    await slow?.future;
    if (offline) throw Exception('ClientException: Load failed, uri=https://x');
    return super.handoverBoard(storeId, withSchedule: withSchedule);
  }

  @override
  Future<void> markHandoverRead(String storeId, List<String> noteIds) {
    marked.add(noteIds);
    return super.markHandoverRead(storeId, noteIds);
  }
}
