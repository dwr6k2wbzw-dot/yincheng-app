// flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/staff_pay_ux_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/attendance_manage_screen.dart';
import 'package:yincheng_ops/screens/staff_import_screen.dart';
import 'package:yincheng_ops/screens/staff_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _Repo extends DemoRepository {
  int reads = 0;
  @override
  Future<List<PayRate>> payRates(String personId) {
    reads++;
    return super.payRates(personId);
  }
}

Future<(_Repo, Membership)> _prepare(WidgetTester t, {bool restricted = false, double width = 390}) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = Size(width, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final repo = _Repo();
  final store = (await t.runAsync(() async {
    await repo.signUp('new@demo', 'password123');
    return repo.signupCreateStore('範例咖啡', '店主');
  }))!;
  return (
    repo,
    Membership(
        storeId: store,
        storeName: '範例咖啡',
        displayName: '店主',
        role: restricted ? Role.manager : Role.owner,
        perms: restricted ? const {'payroll': false} : const {})
  );
}

Future<void> _open(WidgetTester t, _Repo repo, Membership m, {Widget? detail}) async {
  final app = AppState(repo)
    ..memberships = [m]
    ..current = m
    ..rolesConfirmed = true;
  await t.pumpWidget(AppScope(
      state: app,
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: detail == null
              ? StaffScreen(membership: m)
              : Builder(
                  builder: (c) => Scaffold(
                      body: TextButton(
                    onPressed: () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => detail)),
                    child: const Text('開啟'),
                  )),
                ))));
  await t.pumpAndSettle();
  if (detail != null) {
    await t.tap(find.text('開啟'));
    await t.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester t, String key) async {
  final f = find.byKey(Key(key));
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> _add(WidgetTester t) async {
  await _tap(t, 'staff-add');
  await t.enterText(find.byKey(const Key('staff-add-name')), '範例新人');
  await _tap(t, 'staff-add-go');
  expect(find.byKey(const Key('staff-add-copy')), findsOneWidget);
}

void main() {
  if (!AppConfig.selfSignup) return;
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('新店先看到新增與匯入，新增後可設薪資，保留一次性的邀請資訊', (t) async {
    final (repo, m) = await _prepare(t, width: 320);
    await _open(t, repo, m);
    expect(find.byKey(const Key('staff-money-switch')), findsNothing);
    expect(find.byKey(const Key('staff-leave-note')), findsNothing);
    await _tap(t, 'staff-empty-import');
    expect(find.byType(StaffImportScreen), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    await _add(t);
    expect(find.text('稍後再設'), findsOneWidget);
    await _tap(t, 'staff-add-pay');
    expect(find.text('時薪'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, '金額'), '100');
    await t.pumpAndSettle();
    expect(find.textContaining('最低工資'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, '金額'), '225');
    await _tap(t, 'staff-rate-save');
    expect(find.text('薪資已儲存'), findsOneWidget);
    expect(find.byKey(const Key('staff-add-pin')), findsOneWidget);
    expect(find.byKey(const Key('staff-add-code')), findsOneWidget);
    await _tap(t, 'staff-add-done');
    final person = (await repo.staffDirectory(m.storeId)).single;
    expect((person.rateAmount, person.ratePayType, person.insuredSalary), (225, 'hourly', null));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('新增員工跳過薪資，回到名單可以繼續排班', (t) async {
    final (repo, m) = await _prepare(t);
    await _open(t, repo, m);
    await _add(t);
    await _tap(t, 'staff-add-done');
    final person = (await repo.staffDirectory(m.storeId)).single;
    expect((person.active, person.rateAmount), (true, null));
    expect(find.byKey(Key('staff-person-${person.personId}')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('五個相同提醒只出現一次，未來的薪資另列，展開可直接進同仁薪資', (t) async {
    final (repo, m) = await _prepare(t);
    final ids = <String>[];
    await t.runAsync(() async {
      for (var i = 0; i < 6; i++) {
        final r = await repo.staffCreate(fullName: '同事$i', kind: 'part', stores: [m.storeId]);
        final id = r.people[m.storeId]!;
        ids.add(id);
        await repo.addPayRate(
            m.storeId,
            id,
            PayRate(
                id: '',
                payType: 'hourly',
                amount: 100,
                effectiveFrom: i == 5 ? DateTime(bizToday().year + 1) : DateTime(2025 + i % 2)));
      }
    });
    await _open(t, repo, m);
    expect(find.text('5 位薪資偏低'), findsOneWidget);
    expect(find.text('1 位需留意調薪'), findsOneWidget);
    expect(find.textContaining('最低工資'), findsNWidgets(2));
    await t.tap(find.text('5 位薪資偏低'));
    await t.pumpAndSettle();
    for (final id in ids.take(5)) {
      expect(find.byKey(Key('staff-wage-person-$id')), findsOneWidget);
    }
    await _tap(t, 'staff-wage-person-${ids.first}');
    expect(find.byType(StaffEditScreen), findsOneWidget);
    expect(find.text('薪資紀錄'), findsOneWidget);
    expect(find.text('計薪方式'), findsNothing);
    expect(find.byKey(const Key('staff-leave')), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('員工權限與薪資權限分開，無薪資權限時不提示、不讀薪率、不提供設定入口', (t) async {
    final (repo, m) = await _prepare(t, restricted: true);
    await _open(t, repo, m);
    await _add(t);
    expect(find.byKey(const Key('staff-add-pay')), findsNothing);
    await _tap(t, 'staff-add-done');
    final entry = (await repo.staffDirectory(m.storeId)).single;
    await repo.addPayRate(
        m.storeId, entry.personId, PayRate(id: '', payType: 'hourly', amount: 100, effectiveFrom: DateTime(2026)));
    await t.pumpWidget(const SizedBox());
    await _open(t, repo, m);
    expect(find.textContaining('最低工資'), findsNothing);
    await _tap(t, 'staff-person-${entry.personId}');
    await _tap(t, 'staff-sheet-hr');
    expect(find.byKey(const Key('staff-rate-add')), findsNothing);
    expect(find.textContaining('薪資紀錄'), findsNothing);
    expect(repo.reads, 0);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('從薪資草稿新增採指定月，改聯絡資料後放棄不會取消已存的薪率', (t) async {
    final (repo, m) = await _prepare(t);
    final who = await repo.staffCreate(fullName: '範例正職', kind: 'full', stores: [m.storeId]);
    final id = who.people[m.storeId]!;
    final person = (await repo.staffDirectory(m.storeId)).single;
    var changed = 0;
    await _open(t, repo, m,
        detail: StaffEditScreen(
            membership: m, entry: person, payMonth: DateTime(2027, 1, 22), onRatesChanged: () => changed++));
    expect(find.text('2027 年 1 月薪資'), findsOneWidget);
    expect(find.text('這個月還沒有適用的薪資'), findsOneWidget);
    await _tap(t, 'staff-rate-add');
    expect(find.text('生效日 2027/1/1'), findsOneWidget);
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(changed, 0);
    await _tap(t, 'staff-rate-add');
    await t.tap(find.text('時薪'));
    await t.enterText(find.widgetWithText(TextField, '金額'), '200');
    await t.pumpAndSettle();
    expect(find.textContaining('時薪 205 元'), findsOneWidget);
    await _tap(t, 'staff-rate-save');
    // 低於最低工資：存之前先問一次（第三份報告 2026-12-30）
    expect(find.byKey(const Key('wage-low')), findsOneWidget);
    expect(changed, 0, reason: '還沒存');
    await _tap(t, 'wage-low-go');
    expect(changed, 1);
    expect(find.textContaining('1 月適用'), findsOneWidget);
    expect(find.textContaining('薪資已儲存，其他資料請另存'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, '電話'), '0900000000');
    await t.pageBack();
    await t.pumpAndSettle();
    await _tap(t, 'unsaved-leave');
    expect((await repo.staffDirectory(m.storeId)).single.phone, isNull);
    final rate = (await repo.payRates(id)).single;
    expect((rate.amount, rate.payType, rate.effectiveFrom), (200, 'hourly', DateTime(2027)));
    await t.pumpWidget(const SizedBox());
  });
}
