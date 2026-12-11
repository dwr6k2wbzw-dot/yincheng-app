// 待匯款手動那一筆的原信件連結（ops 0248，老闆 2026-12-11：世代現金匯回每一筆都要附原信件連結，
// 畫面在那一筆下面放「看原信件」）。示範版：上個月的帳有兩筆世代現金匯回、都附連結；放在隱城，
// 因為示範的老闆帳號在小城外是正職，看不到待匯款。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';

void main() {
  test('上個月的帳：世代那兩筆在租金分頁、都有連結；老闆自己加的沒有；下個月的帳沒有', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'x');
    final m = (await repo.myMemberships()).firstWhere((x) => x.storeId == 'yc');
    final b = bizMonth();
    final last = DateTime(b.year, b.month - 1);
    final id = await repo.savePayableManual(
        m.storeId, last, const PayableManual(name: '倉庫租金', amount: 3000, payDay: 10, category: 'rent'));

    final rent = (await repo.payablesMonth(m.storeId, last)).where((i) => i.kind == 'rent').toList();
    final sedai = rent.where((i) => i.name.startsWith('世代現金匯回')).toList();
    expect(sedai.length, 2);
    expect(sedai.every((i) => i.dueDate.day == 10), isTrue, reason: '到期日一律次月 10 號');

    final links = await repo.payableLinks(m.storeId, last);
    expect(links.keys.toSet(), {for (final i in sedai) i.key});
    expect(links.values.every((u) => u.startsWith('https://mail.google.com/')), isTrue);
    expect(links.containsKey('man:$id'), isFalse, reason: '沒附連結的不回');

    expect(await repo.payableLinks(m.storeId, b), isEmpty, reason: '那兩筆只有上個月');
  });

  test('小城外沒有世代那兩筆（示範老闆在那裡是正職，待匯款整頁擋下）', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'x');
    final m = (await repo.myMemberships()).firstWhere((x) => x.storeId == 'xc');
    final b = bizMonth();
    await expectLater(repo.payableLinks(m.storeId, DateTime(b.year, b.month - 1)), throwsException);
  });
}
