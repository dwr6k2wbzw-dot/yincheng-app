// 由 payable_manual_note_test.dart 的瀏覽器測試入口註冊。全部用虛構進貨，不連線。
// 帳務點進一家月結廠商：填請款金額、看差額、一張一張核對、確認（老闆 2026-12-22 月結對帳簡化，ops 0342）
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/vendor_check_service.dart';
import 'package:yincheng_ops/data/vendor_ticks.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/screens/vendor_bill_screen.dart';
import 'package:yincheng_ops/theme.dart';

const _vendor = '試算食材行';
final _month = DateTime(2026, 11);

class _BillRepo extends DemoRepository {
  _BillRepo([List<(int, double, String?)> slips = const [(3, 1200, '0001'), (9, 800, '0002')], this.vendor = _vendor]) {
    for (final (i, (day, amount, no)) in slips.indexed) {
      rows.add(_buy('test-${i + 1}', day, amount, no));
    }
  }
  final String vendor;
  final rows = <Purchase>[];
  bool offline = false;

  Purchase _buy(String id, int day, double amount, String? no) => Purchase(
    id: id, purchaseDate: DateTime(2026, 11, day), categoryCode: 'food', supplierName: vendor,
    vendorSlipNo: no, amount: amount, paidBy: 'vendor', reconciled: false, source: 'app',
  );

  @override
  String get currentUserId => 'test-user';

  @override
  Future<List<Purchase>> monthPurchases(String storeId, DateTime month) async {
    if (offline) throw Exception('連不上');
    return month == _month ? List.of(rows) : [];
  }
}

Finder _key(String id) => find.byKey(ValueKey('bill-$id'));
bool _seen(WidgetTester t, String id) => t.widget<Checkbox>(_key('slip-tick-$id')).value!;
String _text(WidgetTester t, String id) => t.widget<Text>(_key(id)).data!;

/// 打開廠商頁。回：同一份資料的服務、關掉時回傳的那句話
Future<(VendorCheckService, List<String?>)> _open(WidgetTester tester, _BillRepo repo, {
  Role role = Role.owner, String? vendor, List<String> partners = const [], Size size = const Size(390, 844),
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final member = Membership(storeId: 'test-store', storeName: '測試店', role: role, displayName: '測試者');
  final said = <String?>[];
  await tester.pumpWidget(AppScope(
    state: AppState(repo)..memberships = [member],
    child: MaterialApp(
      theme: buildTheme(StorePalette.gold),
      home: Builder(builder: (context) => Scaffold(body: TextButton(
        onPressed: () async => said.add(await Navigator.of(context).push(MaterialPageRoute<String>(
          builder: (_) => VendorBillScreen(membership: member, month: _month, vendor: vendor ?? repo.vendor, partners: partners),
        ))),
        child: const Text('打開'),
      ))),
    ),
  ));
  await _again(tester);
  return (VendorCheckService(membership: member, month: _month, repo: repo), said);
}

Future<void> _again(WidgetTester tester) async {
  await tester.tap(find.text('打開'));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _tap(WidgetTester tester, String id) async {
  final target = _key(id);
  expect(target, findsOneWidget, reason: id);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull, reason: id);
}

/// 打字後等自動存（0.9 秒）
Future<void> _bill(WidgetTester tester, String value) async {
  await tester.enterText(_key('amount'), value);
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _back(WidgetTester tester) async {
  await tester.pageBack();
  await tester.pumpAndSettle();
  expect(find.byType(VendorBillScreen), findsNothing);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpWidget(const SizedBox());
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void registerVendorBillBrowserTests() {
  group('帳務點進一家月結廠商', () {
    testWidgets('填請款金額自動存、馬上看到差多少，重開還在；清空就拿掉', (tester) async {
      final repo = _BillRepo();
      final (service, said) = await _open(tester, repo);
      expect(_text(tester, 'book'), r'$2,000');
      expect(find.descendant(of: _key('confirm'), matching: find.text(r'已核對，列入待匯款 $2,000')), findsOneWidget);
      expect(_key('gap'), findsNothing);
      await tester.enterText(_key('amount'), '2800');
      await tester.pump();
      expect(_text(tester, 'gap'), r'請款多 $800', reason: '不用等存好');
      expect(_text(tester, 'hint'), contains('11/9'), reason: '差額剛好是那一張');
      expect(_key('confirm'), findsNothing);
      expect(_key('by-book'), findsOneWidget);
      expect(_key('by-bill'), findsOneWidget);
      expect((await service.load(_vendor)).quickDraftCents, isNull);
      await _back(tester); // 還沒等到自動存就返回：離開前先存好
      expect(said, [null]);
      expect((await service.load(_vendor)).quickDraftCents, 280000);
      expect((await service.vendors()).single.needsLook, isTrue);
      await _again(tester);
      expect(tester.widget<TextField>(find.descendant(of: _key('amount'), matching: find.byType(TextField))).controller!.text, '2800');
      await _bill(tester, '1900');
      expect(_text(tester, 'gap'), r'請款少 $100');
      await _bill(tester, '2000');
      expect(_text(tester, 'gap'), '一樣');
      expect(_key('confirm'), findsOneWidget);
      await _bill(tester, '');
      expect(_key('gap'), findsNothing);
      expect((await service.load(_vendor)).quickDraftCents, isNull);
      await _close(tester);
    });

    testWidgets('照請款付只有老闆能按，按了回帳務說一句；店長不能取消老闆照請款確認的', (tester) async {
      final repo = _BillRepo();
      final (service, _) = await _open(tester, repo, role: Role.manager);
      await _bill(tester, '2800');
      expect(_key('by-bill'), findsNothing);
      expect(find.textContaining('請老闆來按'), findsOneWidget);
      expect(find.descendant(of: _key('by-book'), matching: find.text(r'照進貨付 $2,000')), findsOneWidget, reason: '只有一顆不分兩行');
      await _close(tester);

      final (_, said) = await _open(tester, repo);
      await _tap(tester, 'by-bill');
      expect(said, [r'「試算食材行」已核對，列入待匯款 $2,800']);
      final done = await service.load(_vendor);
      expect([done.done, done.quickCents, done.bookCents], [true, 280000, 200000], reason: '進貨成本不動');
      await _close(tester);

      await _open(tester, repo, role: Role.manager);
      expect(find.descendant(of: _key('done'), matching: find.textContaining(r'已核對，列入待匯款 $2,800')), findsOneWidget);
      expect(_key('amount'), findsNothing, reason: '核對好只看，不留空格子');
      expect([_text(tester, 'billed'), _text(tester, 'gap'), _text(tester, 'seen')], [r'$2,800', r'請款多 $800', '2 張']);
      expect(tester.widget<OutlinedButton>(_key('undo')).onPressed, isNull);
      expect(find.text('老闆照請款付的，請老闆取消'), findsOneWidget);
      await _close(tester);

      await _open(tester, repo);
      expect(_key('confirm'), findsNothing);
      await _tap(tester, 'undo');
      expect(_key('done'), findsNothing);
      final undone = await service.load(_vendor);
      expect([undone.done, undone.quickCents, undone.quickDraftCents], [false, null, 280000], reason: '填過的請款金額留著');
      expect(_key('by-bill'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('一張一張打勾：畫面先變，連點照順序存；點錯可以拿掉；確認後才列入', (tester) async {
      final repo = _BillRepo();
      final (service, said) = await _open(tester, repo, role: Role.manager);
      expect(_text(tester, 'seen'), '已對 0／2 張');
      await tester.tap(_key('slip-tick-test-1'));
      await tester.pump();
      expect(_seen(tester, 'test-1'), isTrue);
      await tester.tap(_key('slip-tick-test-2'));
      await tester.pumpAndSettle();
      expect(_text(tester, 'seen'), '已對 2／2 張');
      expect((await service.load(_vendor)).marks.keys, {'test-1', 'test-2'});
      await _tap(tester, 'slip-tick-test-1');
      expect((await service.load(_vendor)).marks.keys, {'test-2'});
      final list = (await service.vendors()).single;
      expect([list.seen, list.done], [1, false], reason: '逐張對過不等於已核對');
      await _tap(tester, 'confirm');
      expect(said, [r'「試算食材行」已核對，列入待匯款 $2,000']);
      expect((await service.vendors()).single.done, isTrue);
      expect(repo.rows.every((p) => !p.reconciled), isTrue, reason: '不核銷進貨');
      await _again(tester);
      expect([_text(tester, 'seen'), find.byIcon(Icons.check).evaluate().length], ['已對 1／2 張', 1], reason: '對過的那張還看得到');
      expect(find.byType(Checkbox), findsNothing);
      await _close(tester);
    });

    testWidgets('勾好之後進貨變了：寫從多少變多少，重新確認才又列入；逐張的勾只有改過的那張要重看', (tester) async {
      final repo = _BillRepo();
      final (service, _) = await _open(tester, repo);
      await _tap(tester, 'slip-tick-test-1');
      await _tap(tester, 'slip-tick-test-2');
      await _tap(tester, 'confirm');
      repo.rows[1] = repo._buy('test-2', 9, 1100, '0002');
      final stale = (await service.vendors()).single;
      expect([stale.done, stale.changed, stale.fromCents], [false, true, 200000]);
      await _again(tester);
      expect(find.descendant(of: _key('changed'), matching: find.text(r'進貨從 $2,000 變成 $2,300，請重新核對')), findsOneWidget);
      expect([_seen(tester, 'test-1'), _seen(tester, 'test-2')], [true, false]);
      await _tap(tester, 'confirm');
      expect((await service.vendors()).single.done, isTrue);
      await _close(tester);
    });

    testWidgets('電子帳單：對上的自己打勾，金額不同、帳單上才有的標出來；移除後自己打的勾還在', (tester) async {
      final repo = _BillRepo(const [(3, 1200, '0001'), (9, 800, '0002'), (12, 500, null)]);
      final (service, _) = await _open(tester, repo);
      await _tap(tester, 'slip-tick-test-3');
      await _back(tester);
      await service.save(await service.load(_vendor), 'import', {
        'filename': '測試帳單.csv', 'fingerprint': 'a' * 64,
        'lines': [
          {'row': 2, 'date': '2026-11-03', 'number': '0001', 'cents': 120000},
          {'row': 3, 'date': '2026-11-09', 'number': '0002', 'cents': 90000},
          {'row': 4, 'date': '2026-11-20', 'number': '0009', 'cents': 30000},
        ],
      }, requestId: 'import');
      // 舊畫面標過「等廠商回覆」的，這一頁沒有這個狀態：照樣移除得掉
      await service.save(await service.load(_vendor), 'wait', {'row': 4, 'waiting': true}, requestId: 'wait');
      await _again(tester);
      expect([_seen(tester, 'test-1'), _seen(tester, 'test-2'), _seen(tester, 'test-3')], [true, false, true]);
      expect(find.text(r'帳單上是 $900'), findsOneWidget);
      expect(_text(tester, 'missing'), '帳單上有、這裡沒有（1 筆）');
      expect(_key('add-4'), findsOneWidget);
      await _tap(tester, 'slip-tick-test-1'); // 自動打的勾也拿得掉
      expect(_seen(tester, 'test-1'), isFalse);
      await _tap(tester, 'more');
      await _tap(tester, 'remove-statement');
      await _tap(tester, 'remove-statement-go');
      final after = await service.load(_vendor);
      expect(after.statement, isNull);
      expect(after.markFor(after.rows.last)?.status, 'ok');
      expect(_key('missing'), findsNothing);
      await _close(tester);
    });

    testWidgets('存的時候斷線：說原因、金額留著，再按一次會重送；不把人關在這一頁', (tester) async {
      final repo = _BillRepo();
      final (service, said) = await _open(tester, repo);
      repo.offline = true;
      await tester.enterText(_key('amount'), '2800');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(VendorBillScreen), findsOneWidget);
      await tester.tap(find.byKey(const Key('unsaved-stay')));
      await tester.pumpAndSettle();
      expect(_text(tester, 'gap'), r'請款多 $800');
      repo.offline = false;
      await _back(tester);
      expect(said, [null]);
      expect((await service.load(_vendor)).quickDraftCents, 280000);
      await _close(tester);
    });

    testWidgets('沒有登記進貨：填了請款金額，老闆才能照請款付', (tester) async {
      final repo = _BillRepo(const []);
      await _open(tester, repo, role: Role.manager);
      expect(find.textContaining('11 月沒有登記這家的進貨'), findsOneWidget);
      expect(_key('confirm'), findsNothing);
      await _bill(tester, '500');
      expect(_key('by-book'), findsNothing);
      expect(_key('by-bill'), findsNothing);
      expect(find.text('還沒登記進貨。要照請款付，請老闆來按。'), findsOneWidget);
      expect(find.text('不用付，拿掉這家'), findsOneWidget);
      await _close(tester);
      final (service, said) = await _open(tester, repo);
      expect(_key('by-book'), findsNothing);
      expect(find.text('還沒登記進貨，要照請款付嗎？'), findsOneWidget);
      await _tap(tester, 'by-bill');
      expect(said.single, contains(r'已核對，列入待匯款 $500'));
      expect((await service.vendors()).single.done, isTrue);
      await _close(tester);
    });

    testWidgets('沒有登記進貨、也不用付：拿掉這家，帳務清單上就沒有了；只打了字還沒存也一樣', (tester) async {
      final repo = _BillRepo(const []);
      final (service, said) = await _open(tester, repo, size: const Size(320, 568));
      expect(_key('drop'), findsNothing);
      await _bill(tester, '500');
      expect((await service.vendors()).single.billCents, 50000);
      await _tap(tester, 'drop');
      expect(said, ['「試算食材行」從 11 月的清單拿掉了']);
      expect(await service.vendors(), isEmpty);
      await _again(tester);
      await tester.enterText(_key('amount'), '500');
      await tester.pump();
      await _tap(tester, 'drop');
      expect(said.length, 2);
      expect(await service.vendors(), isEmpty);
      await _close(tester);
    });

    testWidgets('跟別家一起匯、那邊還沒核對：不說已經列入', (tester) async {
      final (service, said) = await _open(tester, _BillRepo(), partners: const ['乙商行']);
      expect(find.descendant(of: _key('confirm'), matching: find.text(r'已核對 $2,000')), findsOneWidget);
      await _tap(tester, 'confirm');
      expect(said.single, contains('跟「乙商行」一起匯，那邊也核對好才會列入待匯款'));
      expect((await service.vendors()).single.done, isTrue);
      await _close(tester);
    });

    testWidgets('少一張就從這裡補：進貨表單先帶好廠商和那個月', (tester) async {
      await _open(tester, _BillRepo());
      await _tap(tester, 'add-purchase');
      final form = tester.widget<PurchaseFormScreen>(find.byType(PurchaseFormScreen));
      expect(form.forVendor, (_vendor, _month));
      expect(find.text(_vendor), findsWidgets);
      expect(find.textContaining('2026/11/30'), findsOneWidget, reason: '今天不在那個月就先放月底');
      await _close(tester);
    }, skip: bizMonth() == _month);

    testWidgets('打開相機說明就返回，不打勾', (tester) async {
      final (service, _) = await _open(tester, _BillRepo());
      await _tap(tester, 'more');
      await _tap(tester, 'camera');
      expect(find.text('開啟相機'), findsOneWidget);
      await tester.tap(find.byKey(const Key('vendor-camera-back')));
      await tester.pumpAndSettle();
      expect(find.byType(VendorBillScreen), findsOneWidget);
      expect((await service.load(_vendor)).marks, isEmpty);
      await _close(tester);
    });

    testWidgets('320 寬、長廠商名、大金額、退貨都放得下', (tester) async {
      final repo = _BillRepo(const [(3, 87654321, 'TW20261103-0001234567'), (9, -1200.5, null)], '範例生鮮食材進口貿易股份有限公司北區營業處');
      await _open(tester, repo, size: const Size(320, 568));
      await _bill(tester, '99999999'); // 金額最多 8 位數
      expect(_key('by-bill'), findsOneWidget);
      await tester.scrollUntilVisible(find.text(r'−$1,200.50'), 150, scrollable: find.byType(Scrollable).first);
      await _close(tester);
    });

    test('示範店也照正式版擋：別人剛改過、金額剛變，都不勾', () async {
      SharedPreferences.setMockInitialValues({});
      final repo = _BillRepo();
      final member = Membership(storeId: 'test-store', storeName: '測試店', role: Role.owner, displayName: '測試者');
      final service = VendorCheckService(membership: member, month: _month, repo: repo);
      final shown = (await service.vendors()).single;
      repo.rows.add(repo._buy('new', 15, 100, null));
      await expectLater(service.tick([shown], true), throwsA(isA<VendorCheckException>()
          .having((e) => e.message, 'message', contains('現在是 2,100 元'))));
      expect((await service.vendors()).single.done, isFalse);
      expect((await service.tick([VendorTick.of(await service.load(_vendor))], true)).single.done, isTrue);
    });
  });
}
