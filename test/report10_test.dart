// 掌櫃全 10 情境重測（2026-12-08）：試用結束只能看、正職看到老闆的薪資單、店長員工頁標錯「（你）」、
// 新手待辦排班人力一開始就打勾、問題數兩邊不一樣、名冊狀態。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/attendance_models.dart' show StaffEntry;
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/onboarding.dart';
import 'package:yincheng_ops/data/start_todo.dart';
import 'package:yincheng_ops/data/store_features.dart';
import 'package:yincheng_ops/data/subscription.dart';
import 'package:yincheng_ops/data/schedule_health.dart' show issuesTitle;
import 'package:yincheng_ops/services/staff_xlsx.dart' show rosterStatus;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => DemoRepository.debugReadOnly = null);

  Future<DemoRepository> signIn(String email) async {
    final repo = DemoRepository(paidMonth: true); // 跟打開示範版一樣
    await repo.signIn(email, 'x');
    return repo;
  }

  group('P0 #1 只能看', () {
    test('資料庫擋下來的三種訊息認得出來，其他錯誤不算', () {
      expect(isReadOnlyMessage('試用已經結束或還沒付款，現在只能看、不能新增或修改。到「方案與付款」付款後馬上恢復。'), isTrue);
      expect(isReadOnlyMessage('這家店的帳號已經停用，資料只能看、不能新增或修改。'), isTrue);
      expect(isReadOnlyMessage('這家店已經申請刪除，現在只能看、匯出。要繼續用，老闆可以到「方案與付款」恢復。'), isTrue);
      expect(isReadOnlyMessage('沒有權限'), isFalse);
      expect(isReadOnlyMessage('請選擇進貨類別'), isFalse);
    });

    test('示範版只能看：新增、修改、刪除照正式版擋下（READONLY）', () async {
      final repo = await signIn('owner@demo');
      DemoRepository.debugReadOnly = true;
      for (final write in <Future<void> Function()>[
        () => repo.saveShiftDeadline('yc', 20),
        () => repo.deleteReminder('r1'),
        () => repo.setShift('yc', 'f0', DateTime(2026, 12, 6), 'V'),
        () => repo.publishPayroll('yc', DateTime(2026, 11, 1)),
      ]) {
        await expectLater(write(), throwsA(predicate((e) => '$e'.contains('READONLY：試用已經結束'))));
      }
    });

    test('示範版只能看：填指休被擋下後，示範資料也沒被改（畫面先改的是複本）', () async {
      final repo = await signIn('owner@demo');
      DemoRepository.debugReadOnly = true;
      final month = DateTime(2027, 1);
      final setup = await repo.shiftPlanSetup('yc', month);
      setup.requests.putIfAbsent('f0', () => {})[5] = 'off'; // 跟畫面一樣先改自己拿到的那份
      await expectLater(repo.setShiftRequest('yc', 'f0', DateTime(2027, 1, 5), 'off'),
          throwsA(predicate((e) => '$e'.contains('READONLY：'))));
      expect((await repo.shiftPlanSetup('yc', month)).requests['f0']?[5], isNull);
      await expectLater(repo.createLineGroupBindCode('yc'), throwsA(predicate((e) => '$e'.contains('READONLY：'))));
    });

    test('示範版只能看：需求單、小鈴鐺已讀照常（正式版也放行）', () async {
      final repo = await signIn('owner@demo');
      DemoRepository.debugReadOnly = true;
      await repo.markNotificationsSeen('yc');
      expect(await repo.createSupportTicket('yc', kind: 'feature', title: '想要年繳', body: '可以開年繳嗎'), isNotEmpty);
    });

    test('不是只能看：照常寫得進去', () async {
      final repo = await signIn('owner@demo');
      DemoRepository.debugReadOnly = false;
      await repo.saveShiftDeadline('yc', 20);
    });
  });

  group('P0 #2、P2 #5 登入的是誰', () {
    test('三種身分各是自己的帳號（員工頁的「（你）」照這個標）', () async {
      expect((await signIn('owner@demo')).currentUserId, 'demo-user');
      expect((await signIn('manager@demo')).currentUserId, 'u2');
      expect((await signIn('staff@demo')).currentUserId, 'u3');
    });

    test('打卡卡片：正職是阿哲、店長是阿凱、老闆是阿明，不會抓到別人', () async {
      expect((await (await signIn('staff@demo')).attendanceMe('yc'))!.personId, 'f2');
      expect((await (await signIn('manager@demo')).attendanceMe('yc'))!.personId, 'p1');
      expect((await (await signIn('owner@demo')).attendanceMe('yc'))!.personId, 'f0');
    });

    test('我的薪資單：只有自己的，不會是老闆林志明的', () async {
      final staff = await (await signIn('staff@demo')).myPayslips('yc');
      expect(staff, hasLength(1));
      expect(staff.single.personName, contains('張哲瑋'));
      expect(staff.single.payType, 'monthly');
      final mgr = await (await signIn('manager@demo')).myPayslips('yc');
      expect(mgr.single.personName, contains('王凱文'));
      expect(mgr.single.payType, 'hourly');
      for (final s in [...staff, ...mgr]) {
        expect(s.personName, isNot(contains('林志明')));
        // 收入合計 − 支出合計＝實發（不用進位調整）
        expect(s.lines().where((l) => l.label == '進位調整'), isEmpty);
        expect(s.incomeTotal - s.deductionTotal, s.gross);
      }
    });

    test('範例咖啡館（示範帳號沒對應到班表上的人）：沒有薪資單', () async {
      expect(await (await signIn('staff@demo')).myPayslips('xc'), isEmpty);
    });

    test('正職在員工資料只看得到自己那一列', () async {
      final dir = await (await signIn('staff@demo')).staffDirectory('yc');
      expect([for (final e in dir) e.personId], ['f2']);
    });

    test('店長的薪資清單：藏起來的是自己（阿凱），不是老闆', () async {
      final est = await (await signIn('manager@demo')).payrollEstimate('yc', DateTime(2026, 11, 1));
      expect([for (final r in est.rows) if (r.hidden) r.personId], ['p1']);
    });
  });

  group('P2 #6 新手待辦、自動排班', () {
    const store = '新手小館';
    final owner = Membership(storeId: 's1', storeName: store, role: Role.owner, displayName: 'x');
    setUp(() => StoreFeatures.remember('s1', store, const StoreFeatures(schedule: true)));
    tearDown(() => StoreFeatures.remember('s1', store, null));

    StartTodo sched({required bool confirmed}) => buildStartTodos(
          m: owner,
          s: const OnboardingStatus(staffing: true),
          revenue: false,
          purchases: false,
          staffingDone: confirmed,
        ).firstWhere((t) => t.id == 'schedule');

    test('範本先放了人數：老闆還沒存過排班條件就不打勾', () {
      expect(sched(confirmed: false).done, isFalse);
      expect(sched(confirmed: true).done, isTrue);
    });

    test('存過排班條件之後記在這支手機', () async {
      await markStaffingConfirmed('s1');
      expect((await SharedPreferences.getInstance()).getBool(startStaffingOkKey('s1')), isTrue);
    });

    test('問題、提醒分開數：問題清單的數字跟公布前「還有幾個問題」一樣', () {
      expect(issuesTitle(40, 3), '問題清單（40）・提醒（3）');
      expect(issuesTitle(40, 0), '問題清單（40）');
      expect(issuesTitle(0, 2), '提醒（2）');
    });
  });

  group('P3 #2 名冊的狀態', () {
    final today = DateTime(2026, 12, 8);
    final p = ShiftPerson(id: 'a', name: '阿明');
    test('班表上停用＝停用；填了離職日而且過了＝離職；其他＝在職', () {
      expect(rosterStatus(p, null, today: today), '在職');
      expect(rosterStatus(ShiftPerson(id: 'a', name: '阿明', active: false), null, today: today), '停用');
      expect(
          rosterStatus(p, StaffEntry(personId: 'a', name: '阿明', kind: 'full', active: true, leaveDate: DateTime(2026, 10, 31)),
              today: today),
          '離職');
      expect(
          rosterStatus(p, StaffEntry(personId: 'a', name: '阿明', kind: 'full', active: true, leaveDate: DateTime(2027, 1, 31)),
              today: today),
          '在職');
    });
  });
}
