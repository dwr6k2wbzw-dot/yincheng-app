import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/shift_span.dart';
import 'package:yincheng_ops/data/shift_templates.dart';
import 'package:yincheng_ops/screens/shift_template_picker.dart';

void main() {
  group('業態範本（ops 0152）', () {
    test('五種、順序跟資料庫 shift_template_list 一樣（0343 多飲料店），預設早餐店、小吃店', () {
      expect(shiftTemplates.map((t) => t.kind),
          ['bar', 'cafe', 'restaurant', 'other', 'drink']);
      expect(defaultShiftTemplate, 'other');
      expect(shiftTemplates.every((t) => t.staffing.length == 7), isTrue);
    });

    test('班別代碼、時段都符合資料庫的格式', () {
      final code = RegExp(r'^[A-Z][A-Z0-9]{0,3}[+-]?$');
      final range = RegExp(
          r'^([01][0-9]|2[0-3]):[0-5][0-9]-([01][0-9]|2[0-3]):[0-5][0-9]$');
      for (final t in shiftTemplates) {
        for (final c in t.codes) {
          expect(code.hasMatch(c.$1) && !['V', 'O'].contains(c.$1), isTrue,
              reason: c.$1);
          final s = ShiftSpan.parse(c.$2)!;
          expect(range.hasMatch(s.range) && s.code == c.$2, isTrue, reason: c.$2);
        }
        for (final r in t.ranges) {
          expect(range.hasMatch(r), isTrue, reason: r);
        }
        for (final s in t.staffing) {
          expect(s.$2 <= s.$1, isTrue);
        }
      }
    });

    test('一句話摘要', () {
      // 時間中間有不斷行的記號（U+2060），比對時拿掉
      String s(String k) =>
          shiftTemplates.firstWhere((t) => t.kind == k).summary.replaceAll('\u2060', '');
      // 寫幾點到幾點，不寫 B、BL、V 這些代號（試用報告 2026-12-02）
      // 班別有中文名稱（ops 0196，修改清單 #26）就寫在時間前面
      expect(s('bar'), '平日 2 人・週五六 4 人・兩種班 晚班 18:00–01:00、晚班到收 19:00–02:00');
      expect(s('cafe'), '平日 2 人・週六日 3 人・兩種班 早班 08:00–16:00、午班 12:00–20:00');
      expect(s('restaurant'), '平日 4 人・週五六日 5 人・三種班 午班 10:30–15:00、晚班 16:30–22:00、全天 11:00–14:00＋17:00–21:00'); // 0367：全天是兩頭班
      expect(s('other'), '每天 早班 05:30–10:30 2 人、午班 10:30–14:00 1 人'); // 0272 起叫早餐店、小吃店：寫各班幾人
      expect(s('drink'), '平日 4 人・週五六日 5 人・兩種班 早班 10:00–16:00、晚班 16:00–22:00');
      for (final t in shiftTemplates) {
        expect(t.summary, isNot(matches(RegExp(r'\b(B|BL|AM|PM|L|D|F|M|A|V)\b'))));
      }
    });

    test('每一個範本班別都有中文名稱，1～8 個字（同 ops 0196）', () {
      for (final t in shiftTemplates) {
        for (final c in t.codes) {
          final l = t.labels[c.$1];
          expect(l, isNotNull, reason: '${t.kind} ${c.$1}');
          expect(l!.length, inInclusiveRange(1, 8));
        }
        expect(t.labels.keys.toSet(), t.codes.map((c) => c.$1).toSet());
      }
    });

    test('隱城／小城外這一份（沒有 SELF_SIGNUP）看不到套用範本', () {
      expect(
          showApplyTemplate(
              isOwner: true, staffingEmpty: true, optionsEmpty: true),
          isFalse);
    });

    test('示範版：開店選酒吧帶入人力和班別；有資料了不能再套', () async {
      final repo = DemoRepository();
      await repo.signupCreateStore('示範酒吧', '阿酒', kind: 'bar');
      final setup = await repo.shiftPlanSetup('demo-new', DateTime(2027, 1));
      expect([for (var w = 1; w <= 7; w++) setup.staffing[w]!.need],
          [2, 2, 2, 3, 4, 4, 3]);
      expect(setup.preferRun, 5);
      final m = await repo.shiftMonth('demo-new', DateTime(2027, 1));
      expect({for (final x in m.options!.codes) x.mark: x.label}, {'B': '晚班', 'BL': '晚班到收'});
      await expectLater(repo.applyShiftTemplate('demo-new', 'cafe'),
          throwsA(predicate((e) => '$e'.contains('SHIFT_TEMPLATE_USED'))));
      await expectLater(repo.applyShiftTemplate('demo-new', 'zzz'),
          throwsA(predicate((e) => '$e'.contains('SHIFT_TEMPLATE_KIND'))));
    });
  });

  group('選業態的卡片：讀螢幕軟體也點得到（Codex P2）', () {
    Future<void> pump(WidgetTester t, {required bool enabled, required ValueChanged<String> onChanged}) =>
        t.pumpWidget(MaterialApp(
            home: Scaffold(
                body: SingleChildScrollView(
                    child: ShiftTemplatePicker(selected: 'other', onChanged: onChanged, enabled: enabled)))));

    testWidgets('每張卡有點擊動作，用無障礙動作點下去會選到', (t) async {
      final h = t.ensureSemantics();
      String? got;
      await pump(t, enabled: true, onChanged: (k) => got = k);
      final bar = shiftTemplates.firstWhere((x) => x.kind == 'bar');
      final f = find.bySemanticsLabel(RegExp('^${bar.label}，'));
      expect(f, findsOneWidget);
      final node = t.getSemantics(f);
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      node.owner!.performAction(node.id, SemanticsAction.tap);
      await t.pump();
      expect(got, 'bar');
      h.dispose();
    });

    testWidgets('建店頁：店型下面只寫有哪些功能；套用排班範本才寫人數、班別時間（老闆 2026-12-30）', (t) async {
      await pump(t, enabled: true, onChanged: (_) {});
      // 「AI 營運長」中間有不斷行的記號，比對時換掉
      final shown = [for (final x in t.widgetList<Text>(find.byType(Text))) x.data!.replaceAll('\u2060', '').replaceAll('\u00a0', ' ')];
      expect(shown.where((x) => x == '線上訂位、AI 營運長'), hasLength(3)); // 酒吧、咖啡廳、餐廳
      expect(shown, contains('點單、掃碼點餐、取餐叫號、AI 營運長')); // 早餐店、小吃店
      expect(shown, contains('點單、掃碼點餐、取餐叫號、杯貼、AI 營運長')); // 飲料店
      expect(find.text(ShiftTemplate.commonFeatures), findsNWidgets(5));
      expect(find.textContaining(RegExp(r'\d')), findsNothing);
      expect(find.textContaining('營業'), findsNothing);
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: SingleChildScrollView(
                  child: ShiftTemplatePicker(selected: 'other', shifts: true, onChanged: (_) {})))));
      expect(find.textContaining('早班 05:30'), findsOneWidget);
      expect(find.text(ShiftTemplate.commonFeatures), findsNothing);
    });

    testWidgets('停用時沒有點擊動作', (t) async {
      final h = t.ensureSemantics();
      await pump(t, enabled: false, onChanged: (_) {});
      final bar = shiftTemplates.firstWhere((x) => x.kind == 'bar');
      final node = t.getSemantics(find.bySemanticsLabel(RegExp('^${bar.label}，')));
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
      h.dispose();
    });
  });
}
