// 第 5 批「更好懂」（測試報告 2026-12-23）：示範資料庫照正式的規則走一遍（資料庫那邊是 ops tests/364_easier.sql）
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/community.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/insurance.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/payroll_insurance_save.dart';
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/start_state.dart';
import 'package:yincheng_ops/data/start_todo.dart';
import 'package:yincheng_ops/data/store_hours.dart';

const _store = 'demo-new';

Future<DemoRepository> _shop({String kind = 'other', String name = '巷口早餐'}) async {
  final repo = DemoRepository();
  await repo.signIn('new@demo', 'x');
  await repo.signupCreateStore(name, '阿闆', kind: kind);
  return repo;
}

class _OldDatabase extends DemoRepository {
  @override
  Future<StartTodoRemote?> startTodoState(String storeId) async => null;
}

class _Offline extends DemoRepository {
  bool down = true;

  /// 送出去了，一直沒有回音
  bool hang = false;
  @override
  Future<void> setStartTodoState(String storeId, Map<String, dynamic> patch) => hang
      ? Completer<void>().future
      : down
          ? Future.error(Exception('沒有網路'))
          : super.setStartTodoState(storeId, patch);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('點單', () {
    Future<(DemoRepository, PosItem)> pos() async {
      final repo = await _shop();
      await repo.posMenuTemplate(_store, 'western');
      final id = await repo.savePosItem(_store, name: '測試蛋餅', price: 60);
      return (repo, (await repo.posMenu(_store)).items.firstWhere((i) => i.id == id));
    }

    Future<PosOrder> order(DemoRepository repo, String id) async => (await repo.posOrders(_store, await repo.businessDate(_store))).firstWhere((o) => o.id == id);
    List<PosDraftLine> one(PosItem i) => [PosDraftLine(itemId: i.id, name: i.name, unitPrice: i.price)];

    test('收現按錯：5 秒內按復原，單回到待收款；按兩次沒事（E-31；營收跟著退在 easier_saas_test）', () async {
      final (repo, tea) = await pos();
      final r = await repo.posCheckout(_store, clientKey: 'a', dine: 'out', lines: one(tea));
      await repo.posPayOrder(r.id, 'cash', received: 100);
      expect((await order(repo, r.id)).isPaid, isTrue);
      await repo.posUndoPay(r.id);
      final o = await order(repo, r.id);
      expect([o.payStatus, o.payMethod, o.cashReceived, o.status, o.makeStatus], ['unpaid', null, null, 'open', 'todo']);
      await repo.posUndoPay(r.id);
      expect((await order(repo, r.id)).payStatus, 'unpaid');
    });

    test('退款的單不能復原', () async {
      final (repo, tea) = await pos();
      final r = await repo.posCheckout(_store, clientKey: 'b', dine: 'out', lines: one(tea), pay: 'cash');
      await repo.posCancelOrder(r.id, '退');
      await expectLater(repo.posUndoPay(r.id), throwsA(isA<Exception>()));
    });

    test('菜單排順序：分類、餐點都照排好的先後（E-17）；別台剛排過就擋下來（Codex P1）', () async {
      final (repo, _) = await pos();
      Future<List<String>> cats() async => [
            for (final c in [...(await repo.posMenu(_store)).categories]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder))) c.id
          ];
      final first = await cats(), mine = first.reversed.toList(), other = [first[1], first[0], ...first.skip(2)];
      await repo.sortPosMenu(_store, 'category', mine, seen: first);
      expect(await cats(), mine);
      // 另一台也是看到原本的順序打開的：不蓋掉剛排好的，看過最新的才能排
      await expectLater(repo.sortPosMenu(_store, 'category', other, seen: first), throwsA(isA<StaleWrite>()));
      expect(await cats(), mine);
      await repo.sortPosMenu(_store, 'category', other, seen: mine);
      expect(await cats(), other);

      final m = await repo.posMenu(_store);
      final inCat = [for (final i in [...m.items]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder))) if (i.categoryId == other.first) i.id];
      await repo.sortPosMenu(_store, 'item', inCat.reversed.toList(), seen: inCat);
      final items = [for (final i in (await repo.posMenu(_store)).items) if (i.categoryId == other.first) i]
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      expect([for (final i in items) i.id], inCat.reversed);
      await expectLater(repo.sortPosMenu(_store, 'item', inCat, seen: inCat), throwsA(isA<StaleWrite>()));
    });
    test('排順序：順序一樣大的（還沒排過）、剛刪掉的不算別台改過', () {
      expect(menuOrderMoved(['a', 'b', 'c'], {'a': 0, 'b': 0, 'c': 0}), isFalse);
      expect(menuOrderMoved(['a', 'b', 'c'], {'a': 1, 'c': 3, 'd': 2}), isFalse);
      expect(menuOrderMoved(['a', 'b', 'c'], {'a': 2, 'b': 1, 'c': 3}), isTrue);
    });

    test('一次改價錢：打開之後別台先改過的不蓋掉；換成最新的，其他改的留著再存一次（Codex P1）', () async {
      final repo = await _shop(kind: 'drink');
      await repo.posMenuTemplate(_store, 'tea');
      final seen = await repo.posMenu(_store); // 兩台都是這時候打開的
      PosItem of(PosMenu m, String name) => m.items.firstWhere((i) => i.name == name);
      List<(String, int)> cups(PosMenu m, String id) => [for (final z in m.sizesOf(m.items.firstWhere((i) => i.id == id))) (z.option.name, z.price)];
      List<Map<String, dynamic>> rows(PosMenu m, Map<String, Map<String, dynamic>> edits) =>
          [for (final MapEntry(key: id, value: e) in edits.entries) {...e, 'was': posQuickWas(m, m.items.firstWhere((i) => i.id == id), e.keys)}];
      final black = of(seen, '紅茶').id, green = of(seen, '綠茶').id, bag = of(seen, '提袋').id, milk = of(seen, '奶茶').id;

      // 別台先存好：紅茶的兩種價錢、提袋的價錢、奶茶不賣了
      await repo.posMenuQuickSave(_store, rows(seen, {
        black: {'id': black, 'sizes': [['中杯', 32], ['大杯', 42]]},
        bag: {'id': bag, 'price': 2},
        milk: {'id': milk, 'active': false},
      }));

      final edits = <String, Map<String, dynamic>>{
        black: {'id': black, 'name': '古早味紅茶', 'sizes': [['中杯', 35], ['大杯', 45]]},
        green: {'id': green, 'sizes': [['中杯', 33], ['大杯', 43]]},
        bag: {'id': bag, 'price': 3, 'featured': true},
        milk: {'id': milk, 'name': '厚奶茶'}, // 別台改的是別的欄位：照存
      };
      await expectLater(repo.posMenuQuickSave(_store, rows(seen, edits)), throwsA(isA<StaleWrite>()));
      final now = await repo.posMenu(_store);
      expect(cups(now, green), [('中杯', 30), ('大杯', 35)], reason: '有一樣被擋，整次都不存');

      final moved = dropStaleEdits(edits, seen, now);
      expect([for (final i in moved) i.id], [black, bag]);
      expect(edits, {
        black: {'id': black, 'name': '古早味紅茶'},
        green: {'id': green, 'sizes': [['中杯', 33], ['大杯', 43]]},
        bag: {'id': bag, 'featured': true},
        milk: {'id': milk, 'name': '厚奶茶'},
      });
      await repo.posMenuQuickSave(_store, rows(now, edits));
      final done = await repo.posMenu(_store);
      expect(cups(done, black), [('中杯', 32), ('大杯', 42)], reason: '別台的價錢還在');
      expect(cups(done, green), [('中杯', 33), ('大杯', 43)]);
      expect((of(done, '古早味紅茶').id, of(done, '提袋').price, of(done, '提袋').featured, of(done, '厚奶茶').active), (black, 2, true, false));

      // 別台刪掉的：不再送、告訴他；全部都是別台改過的就沒有東西要存
      final gone = PosMenu(categories: done.categories, items: [for (final i in done.items) if (i.id != bag) i], groups: done.groups);
      final left = <String, Map<String, dynamic>>{bag: {'id': bag, 'price': 5}};
      expect([for (final i in dropStaleEdits(left, done, gone)) i.name], ['提袋']);
      expect(left, isEmpty);
      expect(dropStaleEdits({green: {'id': green, 'price': 40}}, done, done), isEmpty);
    });
  });

  group('新手待辦存在資料庫（A-27）', () {
    test('換一支手機：選過的、略過的、收起來的都照樣', () async {
      final repo = await _shop();
      await saveStartFocus(repo, _store, 'walkin');
      await saveStartSkip(repo, _store, 'purchases', true);
      await saveStartHidden(repo, _store, true);
      SharedPreferences.setMockInitialValues({}); // 新手機
      final prefs = await SharedPreferences.getInstance();
      expect(await syncStartState(repo, _store, prefs), 0);
      expect(prefs.getString(startFocusKey(_store)), 'walkin');
      expect(prefs.getStringList(startSkipKey(_store)), containsAll(['purchases', ...walkinSkips]));
      expect(prefs.getBool(startHiddenKey(_store)), isTrue);
    });
    test('舊版只記在手機的：第一次對的時候補上去，不會不見', () async {
      final repo = await _shop();
      SharedPreferences.setMockInitialValues({
        startFocusKey(_store): 'money', startSkipKey(_store): ['page'], startHiddenKey(_store): true, startStaffingOkKey(_store): true,
      });
      final prefs = await SharedPreferences.getInstance();
      await syncStartState(repo, _store, prefs);
      final s = (await repo.startTodoState(_store))!.state;
      expect([s['focus'], s['skip'], s['hidden'], s['staffing_ok']], ['money', ['page'], true, true]);
      expect(prefs.getString(startFocusKey(_store)), 'money');
    });
    test('沒網路時改的：下次有網路補上去，不會被資料庫的舊資料蓋掉', () async {
      final repo = _Offline();
      await repo.signupCreateStore('巷口早餐', '阿闆', kind: 'other');
      repo.down = false;
      await saveStartFocus(repo, _store, 'money');
      repo.down = true;
      await saveStartFocus(repo, _store, 'schedule');
      expect((await repo.startTodoState(_store))!.state['focus'], 'money');
      repo.down = false;
      final prefs = await SharedPreferences.getInstance();
      await syncStartState(repo, _store, prefs);
      expect(prefs.getString(startFocusKey(_store)), 'schedule');
      expect((await repo.startTodoState(_store))!.state['focus'], 'schedule');
    });
    test('沒網路時改了兩樣，連上線先做別的事：之前那兩樣一起補上去，不會不見（Codex P2）', () async {
      final repo = _Offline();
      await repo.signupCreateStore('巷口早餐', '阿闆', kind: 'other');
      repo.down = false;
      await saveStartFocus(repo, _store, 'money');
      repo.down = true;
      await saveStartFocus(repo, _store, 'schedule');
      await saveStartSkip(repo, _store, 'purchases', true);
      repo.down = false;
      await saveStartHidden(repo, _store, true);
      final s = (await repo.startTodoState(_store))!.state;
      expect([s['focus'], s['skip'], s['hidden']], ['schedule', ['purchases'], true]);
      final prefs = await SharedPreferences.getInstance();
      await syncStartState(repo, _store, prefs);
      expect([prefs.getString(startFocusKey(_store)), prefs.getStringList(startSkipKey(_store)), prefs.getBool(startHiddenKey(_store))],
          ['schedule', ['purchases'], true]);

      // 都補好了：之後在別台改的，照資料庫的
      await repo.setStartTodoState(_store, {'focus': 'booking', 'hidden': false});
      await syncStartState(repo, _store, prefs);
      expect(prefs.getString(startFocusKey(_store)), 'booking');
      expect(prefs.getBool(startHiddenKey(_store)) ?? false, isFalse);
    });
    test('沒網路時改了一樣，別台這時改了另一樣：各照各的', () async {
      final repo = _Offline();
      await repo.signupCreateStore('巷口早餐', '阿闆', kind: 'other');
      repo.down = false;
      await saveStartFocus(repo, _store, 'money');
      repo.down = true;
      await saveStartHidden(repo, _store, true);
      repo.down = false;
      await repo.setStartTodoState(_store, {'focus': 'schedule'}); // 別台改的
      final prefs = await SharedPreferences.getInstance();
      await syncStartState(repo, _store, prefs);
      expect(prefs.getString(startFocusKey(_store)), 'schedule');
      expect((await repo.startTodoState(_store))!.state['hidden'], isTrue);
    });
    test('存到一半就把 App 關掉：下次打開照手機的補上去，不會被舊的蓋回來', () async {
      final repo = _Offline();
      await repo.signupCreateStore('巷口早餐', '阿闆', kind: 'other');
      repo.down = false;
      await saveStartFocus(repo, _store, 'money');
      repo.hang = true;
      unawaited(saveStartFocus(repo, _store, 'schedule'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      repo.hang = false; // 重新打開
      final prefs = await SharedPreferences.getInstance();
      await syncStartState(repo, _store, prefs);
      expect(prefs.getString(startFocusKey(_store)), 'schedule');
      expect((await repo.startTodoState(_store))!.state['focus'], 'schedule');
    });
    test('資料庫還沒更新：照這支手機的，不擋', () async {
      final repo = _OldDatabase();
      SharedPreferences.setMockInitialValues({startFocusKey('s'): 'money'});
      final prefs = await SharedPreferences.getInstance();
      expect(await syncStartState(repo, 's', prefs), isNull);
      expect(prefs.getString(startFocusKey('s')), 'money');
    });
  });

  group('訂位', () {
    test('今天先不收網路訂位：只影響今天，可以收回來（B-24）', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final today = bizToday();
      await repo.setTodayWebOff('yc', true);
      final on = (await repo.reservationSettings('yc'))!;
      expect(on.todayOffSupported, isTrue);
      expect(on.webOffOn, DateTime(today.year, today.month, today.day));
      await repo.setTodayWebOff('yc', false);
      expect((await repo.reservationSettings('yc'))!.webOffOn, isNull);
    });
    test('找客人：姓名中間有沒有空白都找得到；電話打幾個數字就好（B-23）', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      // 示範的訂位照手機的時間擺：手機時區不在台灣時會差一天，前後都看
      final all = await repo.reservations('yc', bizToday().subtract(const Duration(days: 1)), bizToday().add(const Duration(days: 6)));
      final r = all.firstWhere((x) => x.name.replaceAll(' ', '').length >= 3 && x.phone.replaceAll(RegExp(r'\D'), '').length >= 8);
      final bare = r.name.replaceAll(' ', '');
      for (final q in [bare, '${bare[0]} ${bare.substring(1)}', bare[0]]) {
        expect((await repo.searchReservations('yc', q)).map((x) => x.id), contains(r.id), reason: q);
      }
      final digits = r.phone.replaceAll(RegExp(r'\D'), '');
      expect((await repo.searchReservations('yc', digits.substring(digits.length - 4))).map((x) => x.id), contains(r.id));
      expect(await repo.searchReservations('yc', '12'), isEmpty, reason: '兩個數字不找');
      expect(await repo.searchReservations('yc', '  '), isEmpty);
    });
    test('公休從哪天到哪天：一天一天列、連在一起的收成一行（A-10）', () {
      expect([for (final d in daysInRange(DateTime(2027, 1, 30), DateTime(2027, 2, 2))) '${d.month}/${d.day}'], ['1/30', '1/31', '2/1', '2/2']);
      expect(dayRunsText([DateTime(2027, 2, 6), DateTime(2027, 2, 5), DateTime(2027, 2, 7), DateTime(2027, 2, 10)]), '2/5（五）～2/7（日）、2/10（三）');
      ReservationSpecialDay x(int d, [String? note]) => ReservationSpecialDay(day: DateTime(2027, 2, d), closed: true, note: note);
      expect([for (final r in closedRuns([x(5, '過年'), x(6, '過年'), x(7), x(9)])) r.length], [2, 1, 1]);
    });
  });

  group('待匯款', () {
    test('營業稅 11 月記：11/15 付，排在 11 月的付款清單；改回下個月就換地方（C-22）', () async {
      expect(salesTaxDue(DateTime(2026, 11, 1)), (day: 15, thisMonth: true));
      expect(salesTaxDue(DateTime(2026, 12, 1)), (day: 15, thisMonth: false));
      expect(payableDateOf(DateTime(2026, 11, 1), thisMonth: true, day: 15, fallback: 10), DateTime(2026, 11, 15));
      expect(payableDateOf(DateTime(2027, 1, 1), thisMonth: false, day: 31, fallback: 10), DateTime(2027, 2, 28));
      expect(payableDateOf(DateTime(2026, 12, 1), thisMonth: false, fallback: 10), DateTime(2027, 1, 10));

      final repo = await _shop(kind: 'bar', name: '巷口小館');
      final nov = DateTime(2026, 11, 1), oct = DateTime(2026, 10, 1);
      await repo.saveExpenseItem(_store, nov,
          ExpenseItem(id: '', name: '營業稅', category: 'misc', amount: 12000, payableKind: 'misc', payableDay: 15, payableThisMonth: true),
          isNew: true, withPayable: true, withPayableDay: true);
      List<String> tax(List<PayableItem> l) => [for (final p in l) if (p.name == '營業稅') '${p.dueDate.month}/${p.dueDate.day} ${p.amount.round()}'];
      expect(tax(await repo.payablesMonth(_store, oct)), ['11/15 12000']);
      expect(tax(await repo.payablesMonth(_store, nov)), isEmpty);
      final e = (await repo.expenseItems(_store, nov)).firstWhere((x) => x.name == '營業稅');
      await repo.saveExpenseItem(_store, nov,
          ExpenseItem(id: e.id, updatedAt: e.updatedAt, name: e.name, category: e.category, amount: e.amount, payableKind: 'misc', payableDay: 15),
          withPayable: true, withPayableDay: true);
      expect(tax(await repo.payablesMonth(_store, oct)), isEmpty);
      expect(tax(await repo.payablesMonth(_store, nov)), ['12/15 12000']);
    });
  });

  test('勞健保照試算帶入：只改勞保、健保、眷屬，其他數字不動；中間被改過就不存（F-16）', () async {
    final repo = DemoRepository(), month = DateTime(2027, 3);
    await repo.preparePayroll('s', month);
    Future<PayrollRow> read() async => (await repo.payrollMonth('s', month)).firstWhere((r) => r.payType == 'monthly');
    final row = await read();
    final c = calcInsurance(month, 38200, fullTime: true)!;
    await savePayrollInsurance(repo, 's', month, row, c);
    final now = await read();
    expect([now.extras.laborIns, now.extras.healthIns], [c.labor.toDouble(), c.healthPerPerson.toDouble()]);
    expect([now.bonus, now.deduction, now.extras.attendanceBonus, now.otHours], [row.bonus, row.deduction, row.extras.attendanceBonus, row.otHours]);
    await expectLater(savePayrollInsurance(repo, 's', month, row, c), throwsA(isA<StaleWrite>()), reason: '用舊的那一份再存一次');
    expect(insuranceLine(738, 458, 0), '勞保 738・健保 458');
    expect(insuranceLine(738, 458, 916), '勞保 738・健保 458・眷屬 916');
  });

  test('商圈：平台移除的貼文說已經移除，不說還在等（F-09）', () {
    CommunityPost p(Map<String, dynamic> j) => CommunityPost.fromJson({
          'id': 'p1', 'category': 'used', 'title': '賣冰箱', 'body': '自取', 'status': 'open', 'created_at': '2026-12-24T03:00:00Z',
          'mine': true, 'store': {'cid': 'c1', 'name': '示範店', 'area': '台北市大同區', 'kind': 'bar'}, 'comments': 0, 'new_comments': 0, ...j,
        });
    expect(communityHiddenText(p({'hidden': true})), contains('平台看過後會恢復或移除'));
    expect(communityHiddenText(p({'hidden': true, 'removed': true})), '平台看過檢舉，這篇已經移除了，別家店看不到。');
    expect(p({'hidden': true}).removed, isFalse, reason: '舊資料庫沒有這一欄');
  });
}
