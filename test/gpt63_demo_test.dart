// ChatGPT 驗收 GPT63（2026-12-12）：示範版跟正式版一樣。人名都是示範資料（虛構）。要用瀏覽器跑：
//   flutter test --platform chrome test/gpt63_demo_test.dart
@TestOn('browser')
library;

import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';

void main() {
  test('GPT63-02：打卡平板 10 分鐘內再按同一種＝重複，等店長確認、不計入；異常列出來', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    await repo.signIn('kiosk@x', 'x');
    final a = await repo.pinPunch('2580', type: 'in');
    expect(a.status, 'ok');
    final chk = (await repo.pinCheck('2580'))!;
    expect(chk.message, contains('分鐘前打過上班卡'));
    final b = await repo.pinPunch('2580', type: 'in');
    expect(b.status, 'pending');
    expect(b.flags, ['duplicate']);
    expect(b.message, contains('等店長確認'));
    // 反方向（下班）不算重複
    final c = await repo.pinPunch('2580', type: 'out');
    expect(c.status, 'ok');

    await repo.signIn('owner@x', 'x');
    final now = zgNow();
    final rows = await repo.attendanceExport('yc', now.subtract(const Duration(days: 2)), now);
    final pins = rows.where((r) => r.source == 'pin').toList();
    expect(pins.map((r) => r.counted), [true, false, true]);
    final dup = (await repo.attendanceAnomalies('yc', now.subtract(const Duration(days: 2)), now))
        .where((x) => x.kind == 'duplicate')
        .single;
    expect(dup.punchId, pins[1].punchId);
    // 店長按「算數」：計入、不再列
    await repo.reviewPunch(dup.punchId!, true, '算數');
    final rows2 = await repo.attendanceExport('yc', now.subtract(const Duration(days: 2)), now);
    expect(rows2.where((r) => r.punchId == dup.punchId).single.counted, isTrue);
    expect((await repo.attendanceAnomalies('yc', now.subtract(const Duration(days: 2)), now)).where((x) => x.kind == 'duplicate'),
        isEmpty);
  });

  test('GPT63-04：正職新增的進貨記下建立者（自己能改、刪）；核銷不會把它弄丟', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    await repo.signIn('staff@x', 'x');
    final id = await repo.savePurchaseWithItems(
        purchase: NewPurchase(
            storeId: 'yc',
            purchaseDate: bizToday(),
            categoryCode: 'yc_food',
            amount: 360,
            paidBy: 'petty',
            noReceipt: true,
            clientRequestId: 'gpt63-04'));
    final me = repo.currentUserId;
    expect(me, isNotNull);
    Future<Purchase> mine() async => (await repo.recentPurchases('yc', limit: 200)).firstWhere((p) => p.id == id);
    expect((await mine()).createdBy, me);
    await repo.signIn('owner@x', 'x');
    await repo.setReconciled(id, true);
    expect((await mine()).createdBy, me);
    expect((await mine()).noReceipt, isTrue);
  });
}
