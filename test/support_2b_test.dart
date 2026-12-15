// 小掌櫃第 2 輪 B（老闆 2026-12-15「開始下一輪」）：營收記錯日期可以請小掌櫃移、掌櫃的訂位排班改回去限 24 小時、
// 小掌櫃只回答 App 和店裡的事（說明頁寫清楚）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/booking_assist.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/help_topics.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/services/clock.dart';

void main() {
  test('營收改日期怎麼顯示：金額、來客，改前改後是日期', () {
    const c = AssistChange({
      'op': 'revenue_date', 'id': 'd1', 'amount': 32000, 'guests': 45, 'before': '2026-12-12', 'after': '2026-12-13',
    });
    expect(c.label, '營收的日期・32,000 元・來客 45 位');
    expect(c.beforeText, '12/12（週六）');
    expect(c.afterText, '12/13（週日）');
  });

  test('說明頁：營收記錯日期、24 小時、只回答 App 的事', () {
    final f = searchFaq('小掌櫃').firstWhere((f) => f.$1.contains('可以問什麼')).$2;
    expect(f, contains('營收記錯日期'));
    expect(f, contains('24 小時'));
    expect(f, contains('婉拒'));
    expect(f, isNot(contains('房租、人事')));
  });

  group('示範版', () {
    test('營收記錯日期：列出 → 確認修正 → 營收換一天、金額不變 → 改回去；移到有營收的那天不改', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final now = taipeiNow();
      final today = DateTime(now.year, now.month, now.day);
      // 示範資料每天都有匯入的營收：先空出兩天，再手動登記其中一天
      final day = today.subtract(const Duration(days: 5)), to = today.subtract(const Duration(days: 6));
      for (final e in await repo.revenueEntries('yc', limit: 60)) {
        if (e.bizDate == day || e.bizDate == to) await repo.deleteRevenueEntry('yc', e.id!);
      }
      await repo.saveRevenueEntry('yc', RevenueEntry(bizDate: day, cash: 12000, creditCard: 8000, guests: 31));
      final x = (await repo.revenueEntries('yc', limit: 60)).firstWhere((e) => e.bizDate == day);
      final q = '${day.month}/${day.day} 的營收其實是 ${to.month}/${to.day} 的，幫我改';
      final a = await repo.askAssistant('yc', q, const [], routes: const ['booking', 'shift', 'fix']);
      expect(a.target, 'fix');
      final c = a.proposal!.changes.single;
      expect(c.op, 'revenue_date');
      expect(c.label, '營收的日期・20,000 元・來客 31 位');
      await repo.applySupportFix('yc', q, a.proposal!.changes);
      final moved = (await repo.revenueEntries('yc', limit: 60)).firstWhere((e) => e.id == x.id);
      expect(moved.bizDate, to);
      expect(moved.cash + moved.creditCard, 20000);
      final h = await repo.supportFixHistory('yc');
      await repo.undoSupportFix(h.single.id);
      expect((await repo.revenueEntries('yc', limit: 60)).firstWhere((e) => e.id == x.id).bizDate, day);
      // 移到隔天（已經有匯入的營收）：不改
      final busy = AssistChange({
        'op': 'revenue_date', 'id': x.id, 'amount': 20000, 'guests': 31,
        'before': '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}',
        'after': () {
          final d = day.add(const Duration(days: 1));
          return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
        }(),
      });
      await expectLater(repo.applySupportFix('yc', 'x', [busy]), throwsA(predicate((e) => '$e'.contains('已經有營收'))));
    });
  });
}
