// AI 助理（ops 0180，老闆 2026-12-01）：誰能用、示範版的回答與來源
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/store_docs.dart';
import 'package:yincheng_ops/data/assistant.dart';

Membership _m(Role r) => Membership(storeId: 'yc', storeName: '示範', role: r, displayName: 'x');

void main() {
  test('只有老闆、店長能用 AI 助理', () {
    expect(canUseAssistant(_m(Role.owner)), isTrue);
    expect(canUseAssistant(_m(Role.manager)), isTrue);
    for (final r in [Role.staff, Role.parttime, Role.bartender]) {
      expect(canUseAssistant(_m(r)), isFalse, reason: '$r');
    }
  });

  test('示範版：問店裡的資料會告訴你查了哪些；正職不能用', () async {
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'x');
    final a = await repo.askAssistant('yc', '每週三平均營業額多少', const []);
    expect(a.answer, contains('週三'));
    expect(a.sources.single.kind, 'data');
    expect(a.sources.single.docId, isNull);
    final g = await repo.askAssistant('yc', '幫我寫一段 IG 文案', const []);
    expect(g.sources, isEmpty, reason: '一般問題不用查資料');

    final staff = DemoRepository();
    await staff.signIn('staff@demo', 'x');
    expect(() => staff.askAssistant('yc', '營業額', const []), throwsA(isA<DocAskError>()));
  });
}
