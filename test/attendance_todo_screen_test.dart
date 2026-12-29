// 出勤管理「待處理」的畫面（ops 0386，老闆 2026-12-29）：異常和比對班表合成一頁，一個人一天一筆；勾起來一次確認正常。
// 人名都是示範資料（虛構）。要用瀏覽器跑：
//   flutter test --platform chrome test/attendance_todo_screen_test.dart
@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/subscription.dart';
import 'package:yincheng_ops/screens/attendance_manage_screen.dart';
import 'package:yincheng_ops/screens/attendance_settings_screen.dart';
import 'package:yincheng_ops/theme.dart';

final _now = DateTime.now();
final _today = DateTime(_now.year, _now.month, _now.day);
DateTime _day(int ago) => DateTime(_today.year, _today.month, _today.day - ago);
// 台北的幾點幾分（測試機器在哪個時區都一樣）
DateTime _tp(DateTime d, int h, int m) => DateTime.utc(d.year, d.month, d.day, h, m).subtract(const Duration(hours: 8));

TodoIssue _i(String kind, {int? m, String? punch, String? amend, String? type, DateTime? at, String? detail}) => TodoIssue(
    key: '$kind${m != null ? ':$m' : punch != null || amend != null ? ':${punch ?? amend}' : ''}',
    kind: kind, minutes: m, punchId: punch, amendmentId: amend, punchType: type, at: at, detail: detail);

AttendanceTodo _t(String person, String name, int ago, List<TodoIssue> issues,
    {String? mark = 'V', List<TodoPiece>? pieces, bool mine = false, bool otPending = false}) {
  final d = _day(ago);
  return AttendanceTodo(
      businessDate: d,
      personId: person,
      personName: name,
      mark: mark,
      planStart: mark == null ? null : _tp(d, 18, 0),
      planEnd: mark == null ? null : _tp(d, 24, 30),
      pieces: pieces ?? [(inAt: _tp(d, 18, 45), outAt: _tp(d, 24, 32), early: false)],
      issues: issues,
      mine: mine,
      otPending: otPending);
}

/// 待處理照指定的來；確認過的真的會不見、改回會回來
class _Repo extends DemoRepository {
  List<AttendanceTodo> list = [];
  final confirmed = <AttendanceConfirmed>[];
  final _gone = <String>{}; // 重複、待確認、補登：處理掉就沒了，不會列在「已確認」（資料庫也是這樣）
  final sent = <List<String>>[];
  Map<String, String> refuse = {}; // 人 → 做不了的原因
  Object? fail;
  Completer<void>? slow; // 下一次讀先卡住，等這個放行
  int reviews = 0;

  @override
  Future<List<AttendanceTodo>> attendanceTodo(String storeId, DateTime from, DateTime to) async {
    final now = [
      for (final t in list)
        if (!_gone.contains(t.id) && !confirmed.any((c) => c.personId == t.personId && c.businessDate == t.businessDate)) t
    ];
    final wait = slow;
    slow = null;
    if (wait != null) await wait.future;
    return now;
  }

  @override
  Future<void> reviewPunch(String punchId, bool confirm, String note) async {
    reviews++;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    list = [for (final t in list) if (!t.issues.any((i) => i.punchId == punchId)) t];
  }

  @override
  Future<List<TodoFailure>> confirmTodos(String storeId, List<AttendanceTodo> items) async {
    if (fail != null) throw fail!;
    sent.add([for (final t in items) '${t.personId}:${t.content}']);
    for (final t in items) {
      if (refuse[t.personId] != null) continue;
      final keys = [for (final i in t.issues) if (!const {'pending', 'duplicate', 'amendment'}.contains(i.kind)) i.key];
      if (keys.isEmpty) {
        _gone.add(t.id);
        continue;
      }
      confirmed.add(AttendanceConfirmed(
          businessDate: t.businessDate, personId: t.personId, personName: t.personName, keys: keys,
          confirmedBy: '示範老闆', confirmedAt: DateTime.now()));
    }
    return [for (final t in items) if (refuse[t.personId] case final r?) (personId: t.personId, businessDate: t.businessDate, reason: r)];
  }

  @override
  Future<List<AttendanceConfirmed>> attendanceConfirmed(String storeId, DateTime from, DateTime to) async => List.of(confirmed);
  @override
  Future<void> unconfirmTodo(String storeId, AttendanceConfirmed seen) async {
    if (!confirmed.contains(seen)) throw const StaleWrite('這一筆剛剛有人重新確認過，這次沒有改回');
    confirmed.remove(seen);
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

Future<void> _open(WidgetTester tester, DemoRepository repo, {String email = 'owner@x', Role role = Role.owner, Size size = const Size(390, 1500), int tab = 0, bool readOnly = false}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.runAsync(() => repo.signIn(email, 'x'));
  final sm = (await tester.runAsync(() => repo.shiftMonth('yc', bizMonth())))!;
  final state = AppState(repo);
  if (readOnly) state.sub = const SubscriptionStatus(managed: true, access: 'readonly');
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: AttendanceManageScreen(
              membership: Membership(storeId: 'yc', storeName: '隱城', role: role, displayName: '示範'),
              data: sm, codeTimes: const {}, initialTab: tab))));
  await _settle(tester);
}

String _id(String person, int ago) => '$person-${_day(ago).year}-${_day(ago).month}-${_day(ago).day}';
Finder _pick(String person, int ago) => find.byKey(Key('todo-pick-${_id(person, ago)}'));
bool _enabled(WidgetTester tester, String key) => tester.widget<ButtonStyleButton>(find.byKey(Key(key))).onPressed != null;

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('分頁剩五個：待處理、加班、出勤、原始紀錄、打卡機；待處理旁邊的數字＝有幾筆', (tester) async {
    final repo = _Repo()
      ..list = [_t('f1', '小安', 2, [_i('late_in', m: 45)]), _t('f2', '阿哲', 3, [_i('no_punch')], pieces: const [])];
    await _open(tester, repo);
    for (final t in ['待處理', '加班', '出勤', '原始紀錄', AppConfig.selfSignup ? '平板' : '打卡機']) {
      expect(find.widgetWithText(Tab, t), findsOneWidget, reason: t);
    }
    expect(find.byType(Tab), findsNWidgets(5));
    expect(find.descendant(of: find.widgetWithText(Tab, '待處理'), matching: find.text('2')), findsOneWidget);
  });

  testWidgets('一個人一天一筆：班表、每一段打卡、所有問題都在同一張；早班另外寫', (tester) async {
    final d = _day(2);
    final repo = _Repo()
      ..list = [
        _t('f1', '小安', 2, [
          _i('missing_out', punch: 'u1', type: 'in', at: _tp(d, 17, 2)),
          _i('late_out', m: 43),
        ], pieces: [
          (inAt: _tp(d, 12, 54), outAt: _tp(d, 17, 1), early: true),
          (inAt: _tp(d, 17, 2), outAt: null, early: false),
          (inAt: _tp(d, 17, 24), outAt: _tp(d, 26, 13), early: false),
        ]),
      ];
    await _open(tester, repo);
    expect(find.text('小安'), findsOneWidget);
    expect(find.textContaining('班表 18:00–00:30', findRichText: true), findsOneWidget);
    expect(find.textContaining('早班 12:54–17:01', findRichText: true), findsOneWidget);
    expect(find.textContaining('打卡 17:02–沒下班、17:24–02:13', findRichText: true), findsOneWidget);
    expect(find.text('漏打下班'), findsOneWidget);
    expect(find.text('晚走 43 分'), findsOneWidget);
    // 漏打的那一筆照樣能一鍵處理；那天有好幾段打卡，寫清楚是哪一筆
    expect(find.text('17:02 上班之後沒有打下班'), findsOneWidget);
    expect(find.text('補下班時間'), findsOneWidget);
    expect(find.text('其實是下班'), findsOneWidget);
    expect(find.text('多按的，不算'), findsOneWidget);
  });

  testWidgets('那天只有一段打卡：漏打不用再寫一次是哪一筆', (tester) async {
    final d = _day(2);
    final repo = _Repo()
      ..list = [
        _t('f1', '小安', 2, [_i('missing_out', punch: 'u1', type: 'in', at: _tp(d, 18, 0))], pieces: [(inAt: _tp(d, 18, 0), outAt: null, early: false)]),
      ];
    await _open(tester, repo);
    expect(find.textContaining('打卡 18:00–沒下班', findRichText: true), findsOneWidget);
    expect(find.text('漏打下班'), findsOneWidget);
    expect(find.textContaining('沒有打下班'), findsNothing);
    expect(find.text('補下班時間'), findsOneWidget);
  });

  testWidgets('同一筆打卡又是待確認、又漏打下班：「不算」只放一顆', (tester) async {
    final d = _day(1);
    final repo = _Repo()
      ..list = [
        _t('f1', '小安', 1, [
          _i('pending', punch: 'u1', type: 'in', at: _tp(d, 19, 2), detail: 'QR 碼過期'),
          _i('missing_out', punch: 'u1', type: 'in', at: _tp(d, 19, 2)),
        ], mark: null, pieces: [(inAt: _tp(d, 19, 2), outAt: null, early: false)]),
      ];
    await _open(tester, repo);
    expect(find.text('不採用'), findsOneWidget);
    expect(find.text('多按的，不算'), findsNothing);
    expect(find.text('補下班時間'), findsOneWidget);
    expect(find.text('其實是下班'), findsOneWidget);
  });

  testWidgets('勾兩筆、按一次「確認正常」：不用再問，兩筆都收起來；最下面看得到、可以改回', (tester) async {
    final repo = _Repo()
      ..list = [_t('f1', '小安', 2, [_i('late_in', m: 45)]), _t('f2', '阿哲', 2, [_i('early_in', m: 60)]), _t('p1', '阿凱', 3, [_i('late_out', m: 35)])];
    await _open(tester, repo);
    expect(_enabled(tester, 'todo-confirm'), isFalse, reason: '還沒勾');
    await tester.tap(_pick('f1', 2));
    await tester.tap(find.text('阿哲')); // 點卡片也算勾
    await _settle(tester);
    expect(find.text('確認正常（2 筆）'), findsOneWidget);
    await tester.tap(find.byKey(const Key('todo-confirm')));
    await _settle(tester);
    expect(find.byType(AlertDialog), findsNothing, reason: '只有早到遲到，不用再問');
    expect(repo.sent, [['f1:late_in:45', 'f2:early_in:60']], reason: '一次送');
    expect(find.text('已確認 2 筆，要改回在最下面的「已確認」'), findsOneWidget);
    expect(find.text('小安'), findsNothing);
    expect(find.text('阿哲'), findsNothing);
    expect(find.text('阿凱'), findsOneWidget);
    expect(find.descendant(of: find.widgetWithText(Tab, '待處理'), matching: find.text('1')), findsOneWidget);
    expect(_enabled(tester, 'todo-confirm'), isFalse, reason: '確認完就沒有勾著的');
    // 已確認的收在最下面
    await tester.tap(find.text('已確認（2）'));
    await _settle(tester);
    expect(find.textContaining('遲到 45 分'), findsOneWidget);
    await tester.tap(find.byKey(Key('todo-undo-${_id('f1', 2)}')));
    await _settle(tester);
    expect(find.text('已確認（1）'), findsOneWidget);
    expect(_pick('f1', 2), findsOneWidget, reason: '改回就又列出來');
  });

  testWidgets('改回的時候別人剛重新確認過：說沒有改回，換成最新的', (tester) async {
    AttendanceConfirmed done(String by) => AttendanceConfirmed(
        businessDate: _day(2), personId: 'f1', personName: '小安', keys: const ['late_in:45'], confirmedBy: by, confirmedAt: DateTime.now());
    final repo = _Repo()
      ..list = [_t('f1', '小安', 2, [_i('late_in', m: 45)])]
      ..confirmed.add(done('店長甲'));
    await _open(tester, repo);
    await tester.tap(find.text('已確認（1）'));
    await _settle(tester);
    expect(find.textContaining('店長甲'), findsOneWidget);
    repo.confirmed
      ..clear()
      ..add(done('店長乙')); // 別台：改回、又重新確認
    await tester.tap(find.byKey(Key('todo-undo-${_id('f1', 2)}')));
    await _settle(tester);
    expect(find.text('這一筆剛剛有人重新確認過，這次沒有改回'), findsOneWidget);
    expect(find.textContaining('店長乙'), findsOneWidget, reason: '換成最新的');
    expect(repo.confirmed, hasLength(1), reason: '新的那次還在');
  });

  testWidgets('全選這個月；有補登、重複按、沒打卡、漏打的先說會怎樣，取消就什麼都不動', (tester) async {
    final d = _day(1);
    final repo = _Repo()
      ..list = [
        _t('f1', '小安', 1, [_i('amendment', amend: 'a1', type: 'out', at: _tp(d, 24, 30), detail: '忘了打')]),
        _t('f2', '阿哲', 1, [_i('duplicate', punch: 'u2', type: 'in', at: _tp(d, 18, 5), detail: '10 分鐘內重複按')]),
        _t('p1', '阿凱', 1, [_i('no_punch')], pieces: const []),
        _t('p0', '小魚', 1, [_i('missing_out', punch: 'u3', type: 'in', at: _tp(d, 18, 0))]),
      ];
    await _open(tester, repo);
    expect(find.textContaining('有來上班就補打卡'), findsOneWidget, reason: '沒打卡的怎麼處理寫一次就好');
    await tester.tap(find.byKey(Key('todo-all-${d.year}-${d.month}')));
    await _settle(tester);
    expect(find.text('確認正常（4 筆）'), findsOneWidget);
    await tester.tap(find.byKey(const Key('todo-confirm')));
    await _settle(tester);
    final box = find.byType(AlertDialog);
    for (final s in ['補登 1 筆會核准', '重複按的 1 筆不算', '薪水照班表算', '那一段還是沒有工時']) {
      expect(find.descendant(of: box, matching: find.textContaining(s)), findsOneWidget, reason: s);
    }
    await tester.tap(find.descendant(of: box, matching: find.text('取消')));
    await _settle(tester);
    expect(repo.sent, isEmpty);
    expect(find.text('確認正常（4 筆）'), findsOneWidget, reason: '勾著的還在');
    await tester.tap(find.byKey(const Key('todo-confirm')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('todo-confirm-go')));
    await _settle(tester);
    expect(repo.sent.single, hasLength(4));
    expect(find.text('已確認 4 筆，其中 2 筆可以在最下面的「已確認」改回'), findsOneWidget, reason: '補登、重複的不在那裡');
    expect(find.text('沒有要處理的'), findsOneWidget);
  });

  testWidgets('重複按、待確認、補登的處理完不會列在「已確認」：提示不叫人去那裡改回', (tester) async {
    final d = _day(1);
    final repo = _Repo()
      ..list = [_t('f2', '阿哲', 1, [_i('duplicate', punch: 'u2', type: 'in', at: _tp(d, 18, 5), detail: '10 分鐘內重複按')])];
    await _open(tester, repo);
    await tester.tap(_pick('f2', 1));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('todo-confirm')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('todo-confirm-go')));
    await _settle(tester);
    expect(find.text('沒有要處理的'), findsOneWidget);
    expect(find.text('已確認 1 筆'), findsOneWidget);
    expect(find.textContaining('要改回'), findsNothing);
  });

  testWidgets('全選按第二次＝都不勾；跨月的每個月一個全選', (tester) async {
    final a = _day(0), b = DateTime(_today.year, _today.month, 0); // 這個月、上個月最後一天
    final ago = _today.difference(b).inDays;
    final repo = _Repo()
      ..list = [_t('f1', '小安', 0, [_i('late_in', m: 45)]), _t('f2', '阿哲', ago, [_i('late_in', m: 40)])];
    await _open(tester, repo);
    expect(find.byKey(Key('todo-all-${a.year}-${a.month}')), findsOneWidget);
    await tester.tap(find.byKey(Key('todo-all-${b.year}-${b.month}')));
    await _settle(tester);
    expect(find.text('確認正常（1 筆）'), findsOneWidget, reason: '只勾上個月的');
    await tester.tap(find.byKey(Key('todo-all-${b.year}-${b.month}')));
    await _settle(tester);
    expect(_enabled(tester, 'todo-confirm'), isFalse);
  });

  testWidgets('有的做不了：說是誰、為什麼，別筆照過；連不上時勾著的都還在', (tester) async {
    final repo = _Repo()
      ..list = [_t('f1', '小安', 1, [_i('late_in', m: 45)]), _t('f2', '阿哲', 1, [_i('late_in', m: 50)])]
      ..fail = Exception('message: 連不上,');
    await _open(tester, repo);
    await tester.tap(_pick('f1', 1));
    await tester.tap(_pick('f2', 1));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('todo-confirm')));
    await _settle(tester);
    expect(find.text('確認正常（2 筆）'), findsOneWidget, reason: '沒送出去，不用重勾');
    repo
      ..fail = null
      ..refuse = {'f2': '這家店的補登都要老闆核准'};
    await tester.tap(find.byKey(const Key('todo-confirm')));
    await _settle(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('阿哲'), findsWidgets);
    expect(find.textContaining('這家店的補登都要老闆核准'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await _settle(tester);
    expect(_pick('f1', 1), findsNothing);
    expect(_pick('f2', 1), findsOneWidget);
  });

  testWidgets('店長自己的不能勾，說要請老闆；全選也不會勾到', (tester) async {
    final repo = _Repo()
      ..list = [_t('p1', '阿凱', 1, [_i('late_in', m: 45)], mine: true), _t('f2', '阿哲', 1, [_i('late_in', m: 50)])];
    await _open(tester, repo, email: 'manager@x', role: Role.manager);
    expect(_pick('p1', 1), findsNothing);
    expect(find.text('自己的，請老闆或另一位店長確認'), findsOneWidget);
    await tester.tap(find.byKey(Key('todo-all-${_day(1).year}-${_day(1).month}')));
    await _settle(tester);
    expect(find.text('確認正常（1 筆）'), findsOneWidget);
  });

  testWidgets('店長只剩自己那一筆：沒有東西可以勾，不放「全選」和「確認正常」', (tester) async {
    final repo = _Repo()..list = [_t('p1', '阿凱', 1, [_i('late_in', m: 45)], mine: true)];
    await _open(tester, repo, email: 'manager@x', role: Role.manager);
    expect(find.textContaining('全選'), findsNothing);
    expect(find.byKey(const Key('todo-confirm')), findsNothing);
    expect(find.text('${_day(1).month} 月'), findsOneWidget, reason: '哪個月、幾筆照樣寫');
    expect(find.text('1 筆'), findsOneWidget);
    expect(find.text('自己的，請老闆或另一位店長確認'), findsOneWidget);
  });

  testWidgets('筆數多才放分類；換分類就把勾的清掉，全選只選看得到的', (tester) async {
    final repo = _Repo()
      ..list = [
        for (var k = 0; k < 5; k++) _t('f$k', '甲$k', 1, [_i('late_out', m: 31 + k)]),
        for (var k = 0; k < 4; k++) _t('g$k', '乙$k', 1, [_i('no_punch')], pieces: const []),
      ];
    await _open(tester, repo, size: const Size(390, 2200));
    await tester.tap(find.text('沒打卡 4'));
    await _settle(tester);
    expect(find.text('甲0'), findsNothing);
    expect(find.text('乙0'), findsOneWidget);
    await tester.tap(find.byKey(Key('todo-all-${_day(1).year}-${_day(1).month}')));
    await _settle(tester);
    expect(find.text('確認正常（4 筆）'), findsOneWidget);
    await tester.tap(find.text('全部 9'));
    await _settle(tester);
    expect(_enabled(tester, 'todo-confirm'), isFalse, reason: '看不到的不會被默默勾著');
  });

  testWidgets('照分類一批一批處理：還沒處理完，分類不會自己不見；那一類處理完，別的馬上看得到', (tester) async {
    final repo = _Repo()
      ..list = [
        for (var k = 0; k < 5; k++) _t('f$k', '甲$k', 1, [_i('late_out', m: 31 + k)]),
        for (var k = 0; k < 4; k++) _t('g$k', '乙$k', 1, [_i('no_schedule', punch: 'u$k')], mark: null),
      ];
    await _open(tester, repo, size: const Size(390, 2200));
    await tester.tap(find.text('沒排班 4'));
    await _settle(tester);
    await tester.tap(_pick('g0', 1));
    await tester.tap(_pick('g1', 1));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('todo-confirm')));
    await _settle(tester);
    expect(find.text('沒排班 2'), findsOneWidget, reason: '剩 7 筆，正在用的分類還在');
    expect(find.text('甲0'), findsNothing);
    expect(find.text('乙2'), findsOneWidget);
    await tester.tap(find.byKey(Key('todo-all-${_day(1).year}-${_day(1).month}')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('todo-confirm')));
    await _settle(tester);
    expect(find.text('甲0'), findsOneWidget, reason: '這一類沒了，回到全部');
    expect(find.text('甲4'), findsOneWidget);
  });

  testWidgets('連按兩下只送一次', (tester) async {
    final d = _day(1);
    final repo = _Repo()
      ..list = [_t('f2', '阿哲', 1, [_i('pending', punch: 'u2', type: 'in', at: _tp(d, 18, 5), detail: 'QR 碼過期')])];
    await _open(tester, repo);
    await tester.tap(find.byKey(const Key('anomaly-keep-u2')));
    await tester.tap(find.byKey(const Key('anomaly-keep-u2')));
    await _settle(tester);
    expect(repo.reviews, 1);
    expect(find.text('沒有要處理的'), findsOneWidget);
  });

  testWidgets('先送出去的那次讀比較晚回來：不會把畫面蓋回舊的', (tester) async {
    final d = _day(1);
    final repo = _Repo()
      ..list = [
        _t('p1', '阿凱', 1, [_i('pending', punch: 'u1', type: 'in', at: _tp(d, 18, 5), detail: 'QR 碼過期')]),
        _t('f1', '小安', 1, [_i('late_in', m: 45)]),
        _t('f2', '阿哲', 1, [_i('late_in', m: 40)]),
      ];
    await _open(tester, repo);
    final slow = repo.slow = Completer<void>();
    await tester.tap(find.byKey(const Key('anomaly-keep-u1'))); // 處理完重讀，這一次讀卡住
    await _settle(tester);
    await tester.tap(_pick('f1', 1));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('todo-confirm'))); // 確認完又重讀，這次先回來
    await _settle(tester);
    expect(find.text('小安'), findsNothing);
    slow.complete();
    await _settle(tester);
    expect(find.descendant(of: find.widgetWithText(Tab, '待處理'), matching: find.text('1')), findsOneWidget);
    await tester.tap(_pick('f2', 1)); // 畫面動一下
    await _settle(tester);
    expect(find.text('小安'), findsNothing, reason: '卡住的那一份還有小安');
    expect(find.text('確認正常（1 筆）'), findsOneWidget);
  });

  testWidgets('重讀之後內容變了的那一筆，不算勾過', (tester) async {
    final repo = _Repo()..list = [_t('f1', '小安', 1, [_i('early_out', m: 90)]), _t('f2', '阿哲', 1, [_i('late_in', m: 40)])];
    await _open(tester, repo);
    await tester.tap(_pick('f1', 1));
    await tester.tap(_pick('f2', 1));
    await _settle(tester);
    repo.list = [_t('f1', '小安', 1, [_i('early_out', m: 150)]), repo.list[1]]; // 別台把班表改了
    await tester.fling(find.text('小安'), const Offset(0, 500), 1500);
    await _settle(tester);
    expect(find.text('早退 2 小時 30 分'), findsOneWidget);
    expect(find.text('確認正常（1 筆）'), findsOneWidget);
  });

  testWidgets('申請過加班的那天只剩別的問題時，說晚走的部分在加班', (tester) async {
    final repo = _Repo()..list = [_t('f1', '小安', 1, [_i('late_in', m: 45)], otPending: true)];
    await _open(tester, repo);
    expect(find.textContaining('已申請加班'), findsOneWidget);
  });

  testWidgets('資料庫還沒更新、不知道班表的那一筆：不寫「沒排班」「沒有打卡」，寫清楚是哪一筆打卡', (tester) async {
    final d = _day(1);
    final repo = _Repo()
      ..list = [
        AttendanceTodo(
            businessDate: d, personId: 'f1', personName: '小安', planKnown: false,
            issues: [_i('missing_out', punch: 'u1', type: 'in', at: _tp(d, 18, 0))]),
      ];
    await _open(tester, repo);
    expect(find.textContaining('沒排班', findRichText: true), findsNothing);
    expect(find.textContaining('沒有打卡', findRichText: true), findsNothing);
    expect(find.text('18:00 上班之後沒有打下班'), findsOneWidget);
    expect(find.text('補下班時間'), findsOneWidget);
  });

  testWidgets('只能看的店（試用結束）：按鈕看得到，點了說原因，什麼都沒送', (tester) async {
    final d = _day(1);
    final repo = _Repo()
      ..list = [
        _t('f1', '小安', 1, [_i('pending', punch: 'u1', type: 'in', at: _tp(d, 18, 5), detail: 'QR 碼過期')]),
        _t('f2', '阿哲', 1, [_i('missing_out', punch: 'u2', type: 'in', at: _tp(d, 18, 0))]),
      ];
    await _open(tester, repo, readOnly: true);
    for (final label in ['算數', '補下班時間']) {
      await tester.tap(find.text(label), warnIfMissed: false);
      await _settle(tester);
      expect(find.byType(SnackBar), findsOneWidget, reason: '$label：說只能看');
      expect(find.text('補登・阿哲'), findsNothing);
    }
    expect(repo.reviews, 0);
  });

  testWidgets('匯出：打卡紀錄、跟班表比對都在「出勤」的匯出裡', (tester) async {
    await _open(tester, _Repo());
    await tester.tap(find.widgetWithText(Tab, '出勤'));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('attendance-export')));
    await _settle(tester);
    expect(find.text('打卡紀錄'), findsOneWidget);
    expect(find.text('跟班表比對'), findsOneWidget);
  });

  testWidgets('從通知、班表頁打開加班：第二個分頁', (tester) async {
    await _open(tester, _Repo(), tab: 1);
    expect(find.textContaining('請事先申請加班'), findsOneWidget);
  });

  group('早班不排在班表上（打卡設定 → 規則）', () {
    Future<DemoRepository> open(WidgetTester tester, {Role role = Role.owner}) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 1500);
      addTearDown(tester.view.reset);
      final repo = DemoRepository();
      await tester.runAsync(() => repo.signIn(role == Role.owner ? 'owner@x' : 'manager@x', 'x'));
      await tester.pumpWidget(AppScope(
          state: AppState(repo),
          child: MaterialApp(
              theme: buildTheme(StorePalette.gold),
              home: AttendanceSettingsScreen(membership: Membership(storeId: 'yc', storeName: '隱城', role: role, displayName: '示範')))));
      await _settle(tester);
      return repo;
    }

    testWidgets('關掉、打開、存好；打開先帶 16:00', (tester) async {
      final repo = await open(tester);
      expect(find.textContaining('16:00 以前上班'), findsOneWidget);
      await tester.tap(find.byKey(const Key('att-early')));
      await _settle(tester);
      expect(find.textContaining('以前上班'), findsNothing);
      await tester.tap(find.text('儲存'));
      await _settle(tester);
      expect((await tester.runAsync(() => repo.attendanceSettings('yc')))!.earlyBefore, isNull);
      await tester.tap(find.byKey(const Key('att-early')));
      await _settle(tester);
      expect(find.textContaining('16:00 以前上班'), findsOneWidget);
      await tester.tap(find.text('儲存'));
      await _settle(tester);
      expect((await tester.runAsync(() => repo.attendanceSettings('yc')))!.earlyBefore, '16:00');
    });

    testWidgets('店長看得到、改不了', (tester) async {
      await open(tester, role: Role.manager);
      expect(find.textContaining('16:00 以前上班'), findsOneWidget);
      expect(tester.widget<SwitchListTile>(find.byKey(const Key('att-early'))).onChanged, isNull);
      expect(find.byKey(const Key('att-early-time')), findsNothing);
    });
  });
}
