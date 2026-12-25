// 舊員工的特休（測試報告 2026-12-23 D-07，ops 0363）：到職滿半年、App 卻是後來才開始算的正職，
// 這一年的特休沒算進去、一直顯示 0。填好到職日就問「已經用了幾天」；跳過的，班表月統計下面提醒。
// 人名都是示範資料（虛構）。畫面會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/special_leave_hint_screen_test.dart
@TestOn('browser')
library;

import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/shift_off_rules.dart';
import 'package:yincheng_ops/screens/attendance_manage_screen.dart';
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/special_leave_sheet.dart';

SpecialLeaveHint _hint(String id, String name, {double days = 3, int marked = 0}) => SpecialLeaveHint(
    personId: id,
    name: name,
    hireDate: DateTime(2026, 5, 1),
    from: DateTime(2026, 11, 1),
    to: DateTime(2027, 4, 30),
    days: days,
    marked: marked);

class _Repo extends DemoRepository {
  _Repo(this.hints);
  List<SpecialLeaveHint>? hints;
  int asked = 0;
  final begun = <(String, double, double)>[];
  final fail = <String>{};

  @override
  Future<List<SpecialLeaveHint>?> specialLeaveHints(String storeId) async {
    asked++;
    return hints == null ? null : [...hints!];
  }

  @override
  Future<double> beginSpecialLeave(String personId, double used, {required double days}) async {
    if (fail.contains(personId)) throw Exception('message: 這一年的特休天數剛剛變了（現在是 7 天）,');
    begun.add((personId, used, days));
    hints?.removeWhere((h) => h.personId == personId);
    return days - used;
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  group('怎麼算、怎麼寫', () {
    test('資料庫那一列', () {
      final h = SpecialLeaveHint.fromRow({
        'person_id': 'p1', 'name': '小安', 'full_name': '陳小安', 'hire_date': '2026-05-01',
        'year_from': '2026-11-01', 'year_to': '2027-04-30', 'days': 3, 'marked': 1, 'balance': -1,
      });
      expect((h.name, h.days, h.marked), ('陳小安', 3.0, 1));
      expect(h.yearText, '2026/11/1～2027/4/30 有 3 天');
      expect(SpecialLeaveHint.fromRow({
        'person_id': 'p1', 'name': '小安', 'full_name': null, 'hire_date': '2026-05-01',
        'year_from': '2026-11-01', 'year_to': '2027-04-30', 'days': 10.5, 'marked': 0, 'balance': 0,
      }).yearText, '2026/11/1～2027/4/30 有 10.5 天');
    });

    test('已經用了幾天：可以半天，不能超過這一年的天數；空白＝這位先跳過', () {
      expect(specialLeaveUsed('0', 3), (used: 0.0, error: null));
      expect(specialLeaveUsed('2.5', 3), (used: 2.5, error: null));
      expect(specialLeaveUsed(' ３ ', 3), (used: 3.0, error: null), reason: '全形也收');
      expect(specialLeaveUsed('', 3), (used: null, error: null));
      for (final bad in ['3.5', '1.2', '-1', '很多']) {
        expect(specialLeaveUsed(bad, 3).error, '請填 0～3，可以有半天（0.5）', reason: bad);
      }
    });

    test('月統計下面那一行', () {
      final l = [for (final n in ['甲', '乙', '丙', '丁']) _hint(n, n)];
      expect(specialLeaveHintText([l.first]), '甲 的特休還沒設定');
      expect(specialLeaveHintText(l.take(3).toList()), '3 位的特休還沒設定（甲、乙、丙）');
      expect(specialLeaveHintText(l), '4 位的特休還沒設定（甲、乙、丙…）');
    });
  });

  Future<void> pump(WidgetTester tester, _Repo repo, Widget home, {String email = 'owner@x', Size size = const Size(390, 844)}) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final orig = FlutterError.onError;
    FlutterError.onError = (d) {
      if (d.exceptionAsString().contains('A RenderFlex overflowed by')) return; // 班表週格子在測試字型下高 1px，main 上就有
      orig?.call(d);
    };
    addTearDown(() => FlutterError.onError = orig);
    await tester.runAsync(() => repo.signIn(email, 'x'));
    await tester.pumpWidget(AppScope(
        state: AppState(repo), child: MaterialApp(theme: buildTheme(StorePalette.gold), home: Scaffold(body: home))));
    await tester.pumpAndSettle();
  }

  FilledButton save(WidgetTester tester) => tester.widget<FilledButton>(find.byKey(const Key('leave-begin-save')));

  Future<bool?> openSheet(WidgetTester tester, _Repo repo) async {
    bool? result;
    await pump(tester, repo, Builder(
        builder: (c) => TextButton(
            onPressed: () async => result = await showSpecialLeaveSheet(c, repo, repo.hints!), child: const Text('開啟'))));
    await tester.tap(find.text('開啟'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('班表月統計：還沒設定的列出來，按「設定」填用了幾天，存好就不見', (tester) async {
    final repo = _Repo([_hint('f1', '小安')]);
    await pump(tester, repo,
        ScheduleScreen(membership: Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範')),
        size: const Size(1440, 4000));
    expect(tester.widget<Text>(find.byKey(const Key('leave-hint'))).data, '小安 的特休還沒設定');
    await tester.tap(find.byKey(const Key('leave-hint-set')));
    await tester.pumpAndSettle();
    expect(find.text('小安 的特休已經用了幾天？'), findsOneWidget);
    expect(find.text('2026/11/1～2027/4/30 有 3 天'), findsOneWidget);
    expect(save(tester).onPressed, isNull, reason: '沒填就不能存，不猜成 0 天');

    await tester.enterText(find.byKey(const Key('leave-used-f1')), '1');
    await tester.pumpAndSettle();
    expect(find.text('還剩 2 天'), findsOneWidget);
    await tester.tap(find.byKey(const Key('leave-begin-save')));
    await tester.pumpAndSettle();
    expect(repo.begun, [('f1', 1.0, 3.0)]);
    expect(find.byKey(const Key('leave-hint')), findsNothing);
  });

  testWidgets('資料庫還沒更新、沒有人要設定：什麼都不寫；員工不會去問', (tester) async {
    final old = _Repo(null);
    await pump(tester, old,
        ScheduleScreen(membership: Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範')),
        size: const Size(1440, 4000));
    expect(old.asked, greaterThan(0));
    expect(find.byKey(const Key('leave-hint')), findsNothing);

    final staff = _Repo([_hint('f1', '小安')]);
    await pump(tester, staff,
        ScheduleScreen(
            key: UniqueKey(), membership: Membership(storeId: 'yc', storeName: '隱城', role: Role.staff, displayName: '示範')),
        email: 'staff@x', size: const Size(1440, 4000));
    expect(staff.asked, 0);
    expect(find.byKey(const Key('leave-hint')), findsNothing);
  });

  testWidgets('一次問好幾位：班表上劃過的先帶進來；空白的跳過；填錯寫在那一位下面', (tester) async {
    final repo = _Repo([_hint('a', '甲', marked: 2), _hint('b', '乙', days: 7), _hint('c', '丙', days: 10)]);
    await openSheet(tester, repo);
    expect(find.text('特休已經用了幾天？'), findsOneWidget);
    expect(tester.widget<TextField>(find.descendant(of: find.byKey(const Key('leave-used-a')), matching: find.byType(TextField))).controller!.text, '2');
    expect(find.text('班表上劃了 2 天，還剩 1 天'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('leave-used-b')), '8');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('leave-begin-save')));
    await tester.tap(find.byKey(const Key('leave-begin-save')));
    await tester.pumpAndSettle();
    expect(find.text('請填 0～7，可以有半天（0.5）'), findsOneWidget);
    expect(repo.begun, isEmpty, reason: '有一位填錯，全部先不存');

    await tester.enterText(find.byKey(const Key('leave-used-b')), '6.5');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('leave-begin-save')));
    await tester.tap(find.byKey(const Key('leave-begin-save')));
    await tester.pumpAndSettle();
    expect(repo.begun, [('a', 2.0, 3.0), ('b', 6.5, 7.0)]);
    expect(find.byKey(const Key('leave-begin-save')), findsNothing, reason: '丙留空白＝先跳過');
  });

  testWidgets('有一位沒存成功：存好的拿掉，只留沒成功的，寫原因', (tester) async {
    final repo = _Repo([_hint('a', '甲', marked: 1), _hint('b', '乙', marked: 1)])..fail.add('b');
    await openSheet(tester, repo);
    await tester.tap(find.byKey(const Key('leave-begin-save')));
    await tester.pumpAndSettle();
    expect(repo.begun, [('a', 1.0, 3.0)]);
    expect(find.byKey(const Key('leave-begin-a')), findsNothing);
    expect(find.textContaining('這一年的特休天數剛剛變了'), findsOneWidget);
    await tester.tap(find.byKey(const Key('leave-begin-skip')));
    await tester.pumpAndSettle();
    expect(find.text('開啟'), findsOneWidget);
  });

  testWidgets('員工資料填好到職日：存好就問這一位；按「先不設定」照樣存好離開', (tester) async {
    final repo = _Repo([_hint('f1', '小安'), _hint('f2', '別人')]);
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      await repo.signIn('owner@x', 'x');
    });
    final e = (await tester.runAsync(() => repo.staffDirectory('yc')))!.firstWhere((s) => s.personId == 'f1');
    final m = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');
    await pump(tester, repo, Builder(
        builder: (c) => TextButton(
            onPressed: () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => StaffEditScreen(membership: m, entry: e))),
            child: const Text('開啟'))), size: const Size(390, 1600));
    await tester.tap(find.text('開啟'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('到職日：未填'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3').last);
    await tester.tap(find.text('OK').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();
    expect(find.text('小安 的特休已經用了幾天？'), findsOneWidget, reason: '只問這一位，不把別人也列出來');
    await tester.tap(find.byKey(const Key('leave-begin-skip')));
    await tester.pumpAndSettle();
    expect(find.text('開啟'), findsOneWidget);
    expect(repo.begun, isEmpty);
    final saved = (await tester.runAsync(() => repo.staffDirectory('yc')))!.firstWhere((s) => s.personId == 'f1');
    expect(saved.hireDate?.day, 3);
  });

  test('示範版：自己新增、到職滿半年的正職才問；填好就不再問', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    await repo.signIn('owner@x', 'x');
    expect(await repo.specialLeaveHints('yc'), isEmpty, reason: '範例店的人起算就有天數');
    final now = zgNow();
    await repo.saveShiftPerson('yc', ShiftPerson(id: '', name: '新來的', hireDate: DateTime(now.year - 2, now.month, 1)), isNew: true);
    await repo.saveShiftPerson('yc', ShiftPerson(id: '', name: '剛到職', hireDate: DateTime(now.year, now.month, 1)), isNew: true);
    final h = (await repo.specialLeaveHints('yc'))!.single;
    expect((h.name, h.days), ('新來的', 10.0));
    expect(await repo.beginSpecialLeave(h.personId, 4, days: h.days), 6);
    expect(await repo.specialLeaveHints('yc'), isEmpty);
    expect((await repo.specialLeaveStatus('yc', DateTime(now.year, now.month)))![h.personId]!.balance, 6);
  });
}
