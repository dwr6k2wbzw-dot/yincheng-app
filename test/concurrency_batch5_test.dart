// 程式碼檢查第 5 批：多人同時操作（ops 0308）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/revenue_import.dart';
import 'package:yincheng_ops/data/shift_planner.dart';

void main() {
  test('資料庫擋下來的「被改過」訊息換成 StaleWrite，拿掉代碼', () {
    final s = staleWriteOf(Exception('PostgrestException(message: PAYABLE_STALE：這一筆剛剛變了，現在是 32000 元。請看一下再勾, code: 40001)'));
    expect(s?.message, '這一筆剛剛變了，現在是 32000 元。請看一下再勾');
    expect(staleWriteOf(Exception('message: 別的錯誤, code: 22023')), isNull);
    expect(friendlyError(Exception('message: PAYROLL_STALE：薪資剛剛被改過, code: 40001')), '薪資剛剛被改過');
  });

  test('待匯款合併的廠商從說明最後的「含 A、B」讀出來（GPT CR-AC-16）', () {
    PayableItem it(String detail) =>
        PayableItem(key: 'v:x', kind: 'vendor', name: 'x', detail: detail, amount: 1, dueDate: DateTime(2026, 1, 10));
    expect(it('3 筆進貨・含 阿明、阿華').mergedMembers, '阿明、阿華');
    expect(it('3 筆進貨').mergedMembers, isNull);
  });

  test('營收匯入預覽帶回每一天的樣子，正式匯入原樣送回（GPT CR-AC-07）', () {
    final r = RevenueImportResult.fromJson({
      'ready': 2,
      'expect': {'2032-06-20': null, '2032-06-21': '2032-06-01T10:00:00.123456+00:00'},
    }, const []);
    expect(r.expect, {'2032-06-20': null, '2032-06-21': '2032-06-01T10:00:00.123456+00:00'});
    expect(r.withLocal(const []).expect, r.expect);
    expect(RevenueImportResult.fromJson({'ready': 1}, const []).expect, isNull);
  });

  test('排班草稿記資料庫的修改時間原字串（GPT CR-HR-11）', () {
    final d = ShiftPlanDraft.fromRow({'plan': {}, 'locked': {}, 'updated_at': '2026-12-19T01:02:03.456789+00:00'});
    expect(d.updatedAtRaw, '2026-12-19T01:02:03.456789+00:00');
  });

  test('示範版：打開時的草稿被別人換掉就不存、公布不刪別人的草稿', () async {
    final repo = DemoRepository();
    final m = DateTime(2031, 5);
    final a = await repo.saveShiftPlanDraft('s', m, {'p': {1: 'V'}}, {}, check: true, expectedAt: null);
    expect(a, isNotNull);
    // 舊畫面以為沒有草稿
    await expectLater(repo.saveShiftPlanDraft('s', m, {'p': {2: 'V'}}, {}, check: true, expectedAt: null),
        throwsA(isA<StaleWrite>()));
    // 公布時帶的是別的版本：草稿留著
    await repo.applyShiftPlan('s', m, {'p': {1: 'V'}}, draftCheck: true, draftAt: 'old');
    expect(await repo.shiftPlanDraft('s', m), isNotNull);
    // 帶的是同一份：丟掉
    await repo.applyShiftPlan('s', m, {'p': {1: 'V'}}, draftCheck: true, draftAt: a);
    expect(await repo.shiftPlanDraft('s', m), isNull);
    // 丟掉草稿：打開時沒有、現在別人存了一份 → 不丟、說清楚（Codex P2）
    final b = await repo.saveShiftPlanDraft('s', m, {'p': {3: 'V'}}, {}, check: true, expectedAt: null);
    await expectLater(repo.deleteShiftPlanDraft('s', m, check: true, expectedAt: null), throwsA(isA<StaleWrite>()));
    expect(await repo.shiftPlanDraft('s', m), isNotNull);
    await repo.deleteShiftPlanDraft('s', m, check: true, expectedAt: b);
    expect(await repo.shiftPlanDraft('s', m), isNull);
  });
}
