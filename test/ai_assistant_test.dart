// AI 助理（ops 0180，老闆 2026-12-01）：誰能用、示範版的回答與來源
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/help_topics.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/store_docs.dart';
import 'package:yincheng_ops/data/assistant.dart';

Membership _m(Role r) => Membership(storeId: 'yc', storeName: '示範', role: r, displayName: 'x');

/// 只給人看、搜尋用的短題（第 5 批 F-10）：不放進送給 AI 的那一份（最多九千字）；小燈自己的說明書（ops knowledge.ts）都有寫
const _onlyPeople = {
  '員工離職了怎麼辦？', '報稅、給會計師的資料在哪裡？', '可以開發票嗎？', '「打平」是什麼意思？', '可以鎖帳嗎？怕舊的數字被改到', '可以用電腦嗎？換手機要搬資料嗎？',
  '零用金怎麼記？', '員工先墊錢買東西，怎麼記？', '一天上兩段班（兩頭班）、中間有休息，怎麼排？', '員工請病假、事假，怎麼記？',
  '領時薪的人休特休，怎麼算錢？', '先預支薪水給員工，發薪怎麼扣？', '廠商每個月只結到 25 號，怎麼設？', '信用卡、LINE Pay 的手續費不一樣，怎麼設？',
  '提醒可以每週好幾天嗎？', '客人對什麼過敏，怎麼記？',
  '不想讓某個人看到營收，權限怎麼設？', '不想用了，怎麼解約？', '漲價了，怎麼一次改價錢？', '點單怎麼退款？', '取餐叫號的螢幕怎麼開？', '套餐怎麼設？',
  '一張單可以分開付嗎？', '哪一桌還沒收錢，在哪裡看？', '菜單可以用拍的嗎？', '早班、晚班怎麼各自點錢？', '客人改時間來拿、換桌，怎麼改？', '客人還在想，可以先幫下一位點嗎？', '菜單上沒有的東西，怎麼點？', '開第二家店，菜單要重打一次嗎？',
  '店裡沒網路，還能點單嗎？', '有人亂點掃碼單，怎麼辦？', '客人可以先訂明天的嗎？', '開店選錯範本，怎麼換？',
  '怎麼加一位老闆？店頂讓給別人怎麼辦？', '店的類型選錯了，可以改嗎？', '新增分店可以照原店的設定嗎？',
};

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

  test('公版：說要改訂位、排班設定，列出改前改後，店長也可以（ops 0374）；兩家店（沒帶 routes）照舊只回答', () async {
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'x');
    const routes = ['booking', 'shift'];
    final b = await repo.askAssistant('yc', '低消改 700', const [], routes: routes);
    expect(b.target, 'booking');
    expect(b.proposal!.changes.single.afterText, '700 元');
    final s = await repo.askAssistant('yc', '週五要 5 個人', const [], routes: routes);
    expect(s.target, 'shift');
    expect(s.proposal!.changes, isNotEmpty);
    final plain = await repo.askAssistant('yc', '低消改 700', const []);
    expect(plain.proposal, isNull);

    final mgr = DemoRepository();
    await mgr.signIn('manager@demo', 'x');
    expect((await mgr.askAssistant('yc', '低消改 700', const [], routes: routes)).target, 'booking');
    expect((await mgr.askAssistant('yc', '週五要 5 個人', const [], routes: routes)).target, 'shift');
  });

  test('公版：問怎麼用 App 照說明回答；說明整份給 AI，每一段都在、不超過後台的上限', () async {
    // 訂位的店、點單的店各送自己用得到的那一份（老闆 2026-12-22：兩種店合在一起就超過上限了）
    for (final pos in [false, true]) {
      final h = helpForAi(pos: pos);
      for (final g in helpGuidesFor(pos: pos)) {
        expect(h, contains('【${g.title}】'));
      }
      for (final (q, _) in helpFaqFor(pos: pos)) {
        if (q.contains('改名')) continue; // 改名那一題只給人看，雲端程式自己知道舊名字（2026-12-22）
        if (_onlyPeople.contains(q)) continue;
        expect(h, contains(q));
      }
      expect(h.length, lessThan(9000), reason: 'pos=$pos');
    }
    final h = helpForAi(pos: false);
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'x');
    final a = await repo.askAssistant('yc', '怎麼邀請同事？', const [], routes: const ['booking', 'shift'], help: h);
    expect(a.answer, contains('新增員工'));
  });
}
