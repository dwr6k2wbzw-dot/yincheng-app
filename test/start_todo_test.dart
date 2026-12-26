// 新手待辦（修改清單 #29）：總覽「開始使用」、開店設定、打卡開始使用合成一份；先問最想先解決什麼、可以略過。
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/attendance_setup.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/onboarding.dart';
import 'package:yincheng_ops/data/start_todo.dart';
import 'package:yincheng_ops/data/store_features.dart';

void main() {
  const store = '新手小館';
  final owner = Membership(
      storeId: 's1', storeName: store, role: Role.owner, displayName: 'x');
  setUp(
      () => StoreFeatures.remember('s1', store, const StoreFeatures(schedule: true)));
  tearDown(() => StoreFeatures.remember('s1', store, null));

  List<StartTodo> todos({
    OnboardingStatus s = const OnboardingStatus(),
    AttendanceSetupStatus? att,
    bool revenue = false,
    bool purchases = false,
    String? focus,
    Set<String> skipped = const {},
  }) =>
      buildStartTodos(
          m: owner,
          s: s,
          att: att,
          revenue: revenue,
          purchases: purchases,
          focus: focus,
          skipped: skipped);
  List<String> ids(List<StartTodo> l) => [for (final t in l) t.id];

  test('三份清單合成一份：訂位兩件、邀請同事、營收、進貨、排班、打卡', () {
    expect(ids(todos()), [
      'booking',
      'page',
      'members',
      'revenue',
      'purchases',
      'schedule',
      'attendance'
    ]);
    expect(todos().where((t) => t.done), isEmpty);
  });

  test('早餐店、小吃店（other）沒選想先做什麼：營收、進貨先，訂位放最後（GPT 驗收 2026-12-16）', () {
    List<String> b({String? focus}) => ids(buildStartTodos(
        m: owner, s: const OnboardingStatus(), revenue: false, purchases: false, focus: focus, storeKind: 'other'));
    expect(b(), ['revenue', 'purchases', 'members', 'schedule', 'attendance', 'booking', 'page']);
    expect(b(focus: 'all'), ['revenue', 'purchases', 'members', 'schedule', 'attendance', 'booking', 'page'],
        reason: '「都想先看看」也一樣');
    expect(b(focus: 'money'), ['revenue', 'purchases', 'members', 'schedule', 'attendance', 'booking', 'page']);
    expect(b(focus: 'schedule'), ['members', 'schedule', 'revenue', 'purchases', 'attendance', 'booking', 'page'],
        reason: '選了別的也不把訂位排在前面');
    expect(b(focus: 'booking').take(2), ['booking', 'page'], reason: '自己選了訂位就照選的');
    expect(ids(buildStartTodos(
        m: owner, s: const OnboardingStatus(), revenue: false, purchases: false, storeKind: 'bar')), ids(todos()));
  });

  test('照「最想先解決什麼」排：選的那幾件排最前面，其餘照原本順序', () {
    // BIZ-1218 #18：選了別的事先做，訂位那兩件放最後（原本記帳完下一步又是兩件訂位）
    expect(ids(todos(focus: 'money')), [
      'revenue',
      'purchases',
      'members',
      'schedule',
      'attendance',
      'booking',
      'page',
    ]);
    expect(ids(todos(focus: 'attendance')).take(2), ['members', 'attendance']);
    expect(ids(todos(focus: 'schedule')).take(2), ['members', 'schedule']);
    expect(ids(todos(focus: 'all')), ids(todos()));
    for (final (id, _) in startFocusChoices) {
      expect(todos(focus: id).length, 7, reason: id);
    }
  });

  test('店家已有圖片或選過先用店名，還沒設訂位時精靈和新手待辦都不勾訂位頁', () {
    for (final s in [
      OnboardingStatus.fromJson({'booking': false, 'page': true}),
      const OnboardingStatus().withPageDone(),
    ]) {
      expect(s.taskDone, [false, false, false]);
      expect(s.done, 0);
      expect(todos(s: s).singleWhere((t) => t.id == 'page').done, isFalse);
    }
    const ready = OnboardingStatus(booking: true, page: true);
    expect(ready.done, 2);
    expect(todos(s: ready).singleWhere((t) => t.id == 'page').done, isTrue);
  });

  test('做完的打勾；略過的不算在進度裡，做完的就不算略過', () {
    final l = todos(
      s: const OnboardingStatus(
          booking: true, page: true, members: true, staffing: true),
      revenue: true,
      skipped: {'purchases', 'booking'},
    );
    expect([
      for (final t in l)
        if (t.done) t.id
    ], [
      'booking',
      'page',
      'members',
      'revenue',
      'schedule'
    ]);
    expect([
      for (final t in l)
        if (t.skipped) t.id
    ], [
      'purchases'
    ]);
    expect(startTodoProgress(l), (5, 6));
    expect(ids(startTodoOpen(l)), ['attendance']);
  });

  group('先排第一張班表', () {
    List<StartTodo> steps({
      String focus = 'schedule',
      bool? staff = false,
      bool members = false,
      bool times = false,
      bool need = false,
      bool draft = false,
      bool? menu,
      Set<String> skipped = const {},
    }) =>
        buildStartTodos(
          m: owner,
          s: OnboardingStatus(members: members, staffing: true),
          revenue: false,
          purchases: false,
          focus: focus,
          staffingDone: need,
          posMenu: menu,
          skipped: skipped,
          scheduleProgress: (hasStaff: staff, timesConfirmed: times, firstPlan: draft),
        );

    test('先建立名單、核對時間和人數，再產生草稿。點單的店選排班也不用先建菜單', () {
      for (final menu in [null, false]) {
        final tasks = startTodoOpen(steps(menu: menu));
        expect(ids(tasks).take(4), ['roster', 'shiftTimes', 'schedule', 'firstPlan']);
        expect(tasks.take(4).map((t) => t.scheduleStep), [1, 2, 3, 4]);
        expect(tasks[2].action, isNull, reason: '直接開排班條件');
        expect(tasks.singleWhere((t) => t.id == 'members').title, contains('選做'));
      }
    });

    test('已邀請不等於有排班人員，名單讀不到也不宣稱是空的', () {
      expect(startTodoOpen(steps(members: true)).first.id, 'roster');
      expect(startTodoOpen(steps(members: true, staff: null)).first.title, '確認排班人員');
      expect(startTodoOpen(steps(staff: true)).first.id, 'shiftTimes');
      expect(startTodoOpen(steps(staff: true, times: true)).first.id, 'schedule');
      expect(startTodoOpen(steps(staff: true, times: true, need: true)).first.id, 'firstPlan');
      expect(startTodoOpen(steps(staff: true, times: true, need: true, draft: true))
          .where((t) => t.scheduleStep != null), isEmpty);
    });

    test('略過和放回保留原順序，切換優先項目或沒開班表的店不多列排班步驟', () {
      expect(startTodoOpen(steps(staff: true, skipped: {'shiftTimes'})).first.scheduleStep, 3);
      expect(startTodoOpen(steps(staff: true)).first.scheduleStep, 2);
      expect(ids(steps(focus: 'money')), ids(todos(focus: 'money')));
      StoreFeatures.remember('s1', store, const StoreFeatures());
      expect(steps().where((t) => t.scheduleStep != null), isEmpty);
    });
  });

  test('打卡那件寫還差幾步，五步做完才算好', () {
    const fresh = AttendanceSetupStatus(
        canOwner: true,
        enabled: false,
        people: 0,
        shiftCodes: false,
        hasTime: false);
    expect(todos(att: fresh).last.desc, contains('平板'));
    const half = AttendanceSetupStatus(
        canOwner: true,
        enabled: true,
        kioskName: '平板',
        people: 1,
        shiftCodes: false,
        hasTime: true);
    final t = todos(att: half).last;
    expect(t.done, isFalse);
    expect(t.desc, '還差 1 步（共 5 步）');
  });

  test('沒開班表的店不列排班；訂位還沒設好時，訂位頁那件先叫人設訂位', () {
    StoreFeatures.remember('s1', store, const StoreFeatures());
    expect(ids(todos()), isNot(contains('schedule')));
    expect(todos().firstWhere((t) => t.id == 'page').desc, contains('先設好線上訂位'));
  });

  test('每月固定支出（收費前該做：操作便利性 2）：老闆才列、排在進貨後面；填了房租或任一筆就打勾', () {
    List<StartTodo> f(bool? fixed) => buildStartTodos(
        m: owner, s: const OnboardingStatus(), revenue: false, purchases: false, fixedCosts: fixed);
    expect(ids(f(null)), ids(todos()), reason: '沒給（不是老闆、兩家店）就不列，其他照舊');
    expect(ids(f(false)), ['booking', 'page', 'members', 'revenue', 'purchases', 'fixed', 'schedule', 'attendance']);
    final t = f(false).firstWhere((t) => t.id == 'fixed');
    expect(t.title, '填每月固定支出（2 分鐘）');
    expect(t.done, isFalse);
    expect(t.action, isNull, reason: '點了開每月固定支出頁，不是切分頁');
    expect(f(true).firstWhere((t) => t.id == 'fixed').done, isTrue);
  });
}
