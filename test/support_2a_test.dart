// 掌櫃客服第 2 輪 A（老闆 2026-12-15「開始下一輪」）：客服列出支出、科目大項的改前改後，老闆按「確認修正」才改，24 小時內可以改回去
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/booking_assist.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/help_topics.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/store_docs.dart';
import 'package:yincheng_ops/services/clock.dart';

void main() {
  test('改前改後怎麼顯示：哪一筆、哪個月、大項用租金人事雜項', () {
    const item = AssistChange({
      'op': 'item_category', 'table': 'expense_items', 'id': 'e1', 'name': '勞保', 'month': '2026-12',
      'amount': 10113, 'before': 'misc', 'after': 'payroll',
    });
    expect(item.label, '勞保（2026 年 12 月）');
    expect(item.beforeText, '雜項');
    expect(item.afterText, '人事');
    const fixed = AssistChange({
      'op': 'item_category', 'table': 'recurring_expense_items', 'id': 'r1', 'name': '清潔費', 'month': null,
      'amount': 3000, 'before': 'misc', 'after': 'rent',
    });
    expect(fixed.label, '清潔費（每月固定）');
    expect(fixed.afterText, '租金');
    const acct = AssistChange({'op': 'account_category', 'id': 'a1', 'name': '勞健保', 'before': 'misc', 'after': 'payroll'});
    expect(acct.label, '科目「勞健保」預設大項');
  });

  test('雲端回 kind fix：當成要確認的修正', () {
    final a = assistantAnswerFromJson({
      'ok': true,
      'kind': 'fix',
      'answer': '勞保改成人事，請按「確認修正」。',
      'changes': [
        {'op': 'item_category', 'table': 'expense_items', 'id': 'e1', 'name': '勞保', 'month': '2026-12', 'amount': 1, 'before': 'misc', 'after': 'payroll'},
      ],
      'skipped': ['E7：找不到這一筆'],
    })!;
    expect(a.target, 'fix');
    expect(a.answer, contains('確認修正'));
    expect(a.proposal!.changes.single.label, '勞保（2026 年 12 月）');
    expect(a.proposal!.skipped, ['E7：找不到這一筆']);
  });

  group('示範版', () {
    test('勞健保改成雜項：列出 → 確認修正 → 帳務看得到 → 改回去', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final a = await repo.askAssistant('yc', '上個月的勞健保改成雜項', const [], routes: const ['booking', 'shift', 'fix']);
      expect(a.target, 'fix');
      final changes = a.proposal!.changes;
      expect(changes, isNotEmpty);
      expect(changes.every((c) => c.beforeText == '人事' && c.afterText == '雜項'), isTrue);
      // 只改上個月的（Codex P2：不能連前一個月一起改）
      final now = taipeiNow();
      final last = DateTime(now.year, now.month - 1);
      final lastKey = '${last.year}-${last.month.toString().padLeft(2, '0')}';
      expect(changes.every((c) => c.raw['month'] == lastKey), isTrue);
      await repo.applySupportFix('yc', '上個月的勞健保改成雜項', changes);
      final id = changes.first.raw['id'];
      final m = changes.first.raw['month'] as String;
      final month = DateTime(int.parse(m.substring(0, 4)), int.parse(m.substring(5, 7)));
      expect((await repo.expenseItems('yc', month)).firstWhere((e) => e.id == id).category, 'misc');
      // 同一句再問：已經是雜項，不再列
      final again = await repo.askAssistant('yc', '上個月的勞健保改成雜項', const [], routes: const ['fix']);
      expect(again.target, isNot('fix'));
      final h = await repo.supportFixHistory('yc');
      expect(h.single.request, '上個月的勞健保改成雜項');
      await repo.undoSupportFix(h.single.id);
      expect((await repo.expenseItems('yc', month)).firstWhere((e) => e.id == id).category, 'payroll');
      await expectLater(repo.undoSupportFix(h.single.id), throwsA(predicate((e) => '$e'.contains('已經改回去了'))));
    });

    test('問完到確認之間被改過：整筆不改', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final a = await repo.askAssistant('yc', '全部的勞健保改成房租', const [], routes: const ['fix']);
      final changes = a.proposal!.changes;
      expect(changes.length, greaterThan(1));
      // 第二筆先被別人改掉
      final m = changes.last.raw['month'] as String;
      final month = DateTime(int.parse(m.substring(0, 4)), int.parse(m.substring(5, 7)));
      final x = (await repo.expenseItems('yc', month)).firstWhere((e) => e.id == changes.last.raw['id']);
      await repo.saveExpenseItem('yc', month, ExpenseItem(id: x.id, name: x.name, category: 'misc', amount: x.amount));
      await expectLater(repo.applySupportFix('yc', 'x', changes), throwsA(predicate((e) => '$e'.contains('SUPPORT_FIX_STALE'))));
      final m0 = changes.first.raw['month'] as String;
      final month0 = DateTime(int.parse(m0.substring(0, 4)), int.parse(m0.substring(5, 7)));
      expect((await repo.expenseItems('yc', month0)).firstWhere((e) => e.id == changes.first.raw['id']).category, 'payroll',
          reason: '前一筆也不能寫進去');
    });

    test('店長、沒帶 fix（兩家店）：不會列修正', () async {
      final mgr = DemoRepository();
      await mgr.signIn('manager@demo', 'x');
      expect((await mgr.askAssistant('yc', '勞健保改成雜項', const [], routes: const ['booking', 'shift', 'fix'])).target, isNot('fix'));
      final owner = DemoRepository();
      await owner.signIn('owner@demo', 'x');
      expect((await owner.askAssistant('yc', '勞健保改成雜項', const [], routes: const ['booking', 'shift'])).target, isNot('fix'));
    });
  });

  test('說明寫了客服可以改支出的大項、24 小時內可以改回去；送給客服的說明沒超過字數', () {
    final f = searchFaq('客服').firstWhere((f) => f.$1 == '右上角的「小燈」（AI 客服）可以問什麼？');
    expect(f.$2, contains('會計科目算在哪個大項'));
    expect(f.$2, contains('24 小時內'));
    for (final pos in [false, true]) {
      expect(helpForAi(pos: pos).length, lessThan(8000), reason: '只送這種店用得到的，pos=$pos');
    }
  });
}
