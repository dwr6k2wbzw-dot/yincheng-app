// 由 payable_manual_note_test.dart 的瀏覽器測試入口註冊。全部用虛構進貨，不連線。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/vendor_check_service.dart';
import 'package:yincheng_ops/screens/vendor_check_screen.dart';
import 'package:yincheng_ops/theme.dart';

const _vendor = '試算食材行';
final _month = DateTime(2026, 11);

class _CheckRepo extends DemoRepository {
  _CheckRepo(this.count);

  final int count;
  int reads = 0;

  @override
  String get currentUserId => 'test-user';

  @override
  Future<List<Purchase>> monthPurchases(String storeId, DateTime month) async {
    reads++;
    expect(storeId, 'test-store');
    expect(month, _month);
    // 刻意倒序送回。原單保留前導零、角分，第二張是退貨。
    return [
      for (var i = count; i > 0; i--)
        Purchase(
          id: 'test-$i',
          purchaseDate: DateTime(2026, 11, i),
          categoryCode: 'food',
          supplierName: _vendor,
          vendorSlipNo: '000$i',
          amount: i == 1 ? 120.75 : -20.25,
          paidBy: 'vendor',
          reconciled: false,
          source: 'app',
        ),
    ];
  }
}

/// 兩家廠商、各一張整數金額：測一鍵帶入和「下一家」
class _TwoVendors extends _CheckRepo {
  _TwoVendors() : super(2);

  @override
  Future<List<Purchase>> monthPurchases(String storeId, DateTime month) async => [
    for (final (i, amount) in const [(1, 1200.0), (2, 800.0)])
      Purchase(
        id: 'two-$i', purchaseDate: DateTime(2026, 11, i), categoryCode: 'food',
        supplierName: '試算$i號行', vendorSlipNo: '010$i', amount: amount,
        paidBy: 'vendor', reconciled: false, source: 'app',
      ),
  ];
}

Membership _member(Role role) => Membership(
  storeId: 'test-store', storeName: '測試店', role: role, displayName: '測試者',
);

Finder _button(String id) => find.byKey(Key('vendor-check-$id'));

Future<void> _tap(WidgetTester tester, String id, {bool scroll = false}) async {
  final target = _button(id);
  expect(target, findsOneWidget, reason: '應能找到 $id');
  if (scroll) {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
  }
  await tester.tap(target);
  // 首次啟用的確認框底下會持續顯示儲存進度，不能等進度動畫停下才按確認。
  // 兩次刻意操作隔開，另外測連點時不跳過下一張。
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 550));
  await tester.pump();
  if (find.byType(AlertDialog).evaluate().isEmpty) await tester.pumpAndSettle();
  expect(tester.takeException(), isNull, reason: '操作 $id 不應溢出或丟出例外');
}

Future<void> _show(WidgetTester tester, _CheckRepo repo, Membership member, {bool overview = false}) async {
  await tester.pumpWidget(AppScope(
    state: AppState(repo),
    child: MaterialApp(
      theme: buildTheme(StorePalette.gold),
      home: VendorCheckScreen(membership: member, month: _month, vendor: overview ? null : _vendor),
    ),
  ));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void _phone(WidgetTester tester, {double width = 360, double height = 640}) {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = Size(width * 3, height * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpWidget(const SizedBox());
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void registerVendorCheckBrowserTests() {
  group('月結對帳手機畫面', () {
    testWidgets('360×640 紙本兩張，取消首次啟用不寫入，核對、撤回、續核、完成及重開', (tester) async {
      _phone(tester);
      final repo = _CheckRepo(2);
      final member = _member(Role.owner);
      final service = VendorCheckService(membership: member, month: _month, repo: repo);
      await _show(tester, repo, member, overview: true);
      await tester.tap(find.text(_vendor));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      if (AppConfig.selfSignup) {
        expect(_button('ok'), findsNothing);
        expect(find.textContaining('才列入待匯款'), findsOneWidget);
        await _tap(tester, 'paper');
      }
      expect(find.text('0001'), findsOneWidget);
      expect(_button('finish'), findsNothing);
      await _tap(tester, 'skip');
      expect(find.text('0002'), findsOneWidget);
      await _tap(tester, 'ok');
      expect(find.text('啟用本月逐家對帳？'), findsOneWidget);
      expect(find.textContaining('本月 1 家廠商'), findsOneWidget);
      expect(find.textContaining('合併匯款要整組完成'), findsOneWidget);
      await tester.tap(find.text('回上一步'));
      await tester.pumpAndSettle();
      final canceled = await service.load(_vendor);
      expect(canceled.enabled, isFalse);
      expect(canceled.marks, isEmpty);
      expect(find.text('0002'), findsOneWidget);

      await _tap(tester, 'ok');
      await _tap(tester, 'confirm');
      expect((await service.load(_vendor)).marks.keys, ['test-2']);
      expect(find.text('0001'), findsOneWidget);
      await _tap(tester, 'undo');
      expect(find.text('0002'), findsOneWidget);
      expect((await service.load(_vendor)).marks, isEmpty);
      await _tap(tester, 'ok');
      expect(_button('confirm'), findsNothing, reason: '已啟用的月份不應重複詢問');
      await _close(tester);
      await _show(tester, repo, member);
      expect(find.text('0001'), findsOneWidget, reason: '重開應回到未核對的單據');
      await _tap(tester, 'ok');
      await _tap(tester, 'finish');
      expect(find.text('已全部翻完，確認完成'), findsOneWidget);
      expect(find.text('未提供'), findsWidgets, reason: '沒有總表，不得把進貨加總寫成廠商總額');
      expect((await service.load(_vendor)).done, isFalse);
      await _tap(tester, 'confirm');
      final completed = await service.load(_vendor);
      expect(completed.done, isTrue);
      expect(completed.total, isNull);
      expect(completed.marks, hasLength(2));
      expect(_button('ok'), findsNothing);
      await _tap(tester, 'reopen');
      await _tap(tester, 'confirm');
      expect(_button('finish'), findsOneWidget);
      final reopened = await service.load(_vendor);
      expect(reopened.done, isFalse);
      expect(reopened.marks, hasLength(2));
      await _close(tester);
    });

    testWidgets('320×568 一張沒照片也能記差異、標待回覆，未釐清不能完成', (tester) async {
      _phone(tester, width: 320, height: 568);
      final repo = _CheckRepo(1);
      final member = _member(Role.manager);
      final service = VendorCheckService(membership: member, month: _month, repo: repo);
      await _show(tester, repo, member);
      if (AppConfig.selfSignup) await _tap(tester, 'paper');
      expect(find.textContaining('沒有照片'), findsOneWidget);
      await _tap(tester, 'issue');
      await _tap(tester, 'submit', scroll: true);
      await _tap(tester, 'confirm');
      expect((await service.load(_vendor)).marks['test-1']?.status, 'issue');
      expect(find.text('已看 1 / 1 張'), findsOneWidget);
      expect(find.text('相符 0・差異 1・未看 0'), findsOneWidget);
      expect(find.text('找單號或金額'), findsOneWidget);
      expect(find.textContaining('還有 1 筆待確認'), findsNothing);
      await _tap(tester, 'next');
      await _tap(tester, 'review-waitBook', scroll: true);
      expect(_button('finish'), findsNothing);
      expect((await service.load(_vendor)).marks['test-1']?.status, 'waiting');
      await _tap(tester, 'next');
      await _tap(tester, 'review-waitBook', scroll: true);
      expect((await service.load(_vendor)).marks['test-1']?.status, 'issue');
      expect(_button('finish'), findsNothing);
      await _close(tester);
    });

    testWidgets('電子帳單的主要操作緊接格式說明，仍能改填請款金額', (tester) async {
      _phone(tester, width: 320, height: 568);
      await _show(tester, _CheckRepo(1), _member(Role.owner));
      await _tap(tester, 'electronic');
      expect(tester.widget(_button('quick')), isA<TextButton>());
      expect(tester.widget(_button('import')), isA<FilledButton>());
      final instructions = tester.getRect(find.textContaining('檔案上限 4 MB'));
      final action = tester.getRect(_button('import'));
      expect(action.top - instructions.bottom, inInclusiveRange(0, 32));
      await _close(tester);
    });

    testWidgets('同日不同額先看原進貨，再決定是否補登，全程不代為連結或新增', (tester) async {
      _phone(tester, width: 320, height: 568);
      final repo = _CheckRepo(1);
      final member = _member(Role.owner);
      final service = VendorCheckService(membership: member, month: _month, repo: repo);
      final original = await service.save(await service.load(_vendor), 'import', {
        'filename': '測試帳單.csv', 'fingerprint': List.filled(64, 'b').join(),
        'lines': [
          {'row': 2, 'date': '2026-11-01', 'number': '', 'cents': 11975},
        ],
      }, requestId: '00000000-0000-4000-8000-000000000007');
      await _show(tester, repo, member);
      expect(find.textContaining('1 組同日金額不同'), findsOneWidget);
      expect(_button('finish'), findsNothing);
      await _tap(tester, 'next');
      expect(find.text('同日進貨，請先比對'), findsOneWidget);
      expect(find.textContaining(r'掌櫃進貨・廠商少列 $1'), findsOneWidget);
      expect(_button('review-link'), findsNothing);
      await _tap(tester, 'compare-test-1', scroll: true);
      expect(_button('review-edit'), findsOneWidget);
      expect(_button('review-add'), findsNothing);
      final after = await service.load(_vendor);
      expect(after.revision, original.revision);
      expect(after.rows, hasLength(1));
      expect(after.links, isEmpty);
      await _close(tester);
    });

    testWidgets('同額帳單仍逐筆比對，紙本相符不能消掉電子差額，連按只核一張', (tester) async {
      _phone(tester);
      final repo = _CheckRepo(2);
      final member = _member(Role.owner);
      final service = VendorCheckService(membership: member, month: _month, repo: repo);
      final original = await service.load(_vendor);
      await service.save(original, 'import', {
        'filename': '測試帳單.csv',
        'fingerprint': List.filled(64, 'a').join(),
        'lines': [
          {'row': 2, 'date': '2026-11-01', 'number': '0001', 'cents': 12076},
          {'row': 3, 'date': '2026-11-02', 'number': '0002', 'cents': -2026},
        ],
      }, requestId: '00000000-0000-4000-8000-000000000003');
      await _show(tester, repo, member);
      expect(find.text('兩邊金額相同'), findsOneWidget);
      expect(find.textContaining('待確認 2 筆'), findsOneWidget);
      expect(_button('finish'), findsNothing);
      await _tap(tester, 'paper');
      await tester.tap(_button('ok'));
      await tester.pump();
      await tester.tap(_button('ok'));
      await tester.pumpAndSettle();
      expect((await service.load(_vendor)).marks.keys, ['test-1']);
      expect(_button('row-test-2'), findsOneWidget);
      expect(find.text('相符 0・待釐清 1・未看 1'), findsOneWidget);
      await _tap(tester, 'electronic');
      expect(find.textContaining('待確認 2 筆'), findsOneWidget);
      expect(_button('finish'), findsNothing);
      await _close(tester);
    });

    testWidgets('撤回選錯的帳單需原因和確認，取消不變更，確認後紙本進度保留', (tester) async {
      _phone(tester, width: 390, height: 844);
      final repo = _CheckRepo(2);
      final member = _member(Role.owner);
      final service = VendorCheckService(membership: member, month: _month, repo: repo);
      final marked = await service.save(await service.load(_vendor), 'mark', {
        'id': 'test-1', 'status': 'ok', 'note': '',
      }, requestId: '00000000-0000-4000-8000-000000000005');
      final original = await service.save(marked, 'import', {
        'filename': '誤掛帳單.csv', 'fingerprint': List.filled(64, 'c').join(),
        'lines': [
          {'row': 2, 'date': '2026-11-01', 'number': 'A99', 'cents': 500},
        ],
      }, requestId: '00000000-0000-4000-8000-000000000006');
      await _show(tester, repo, member);
      await _tap(tester, 'withdraw', scroll: true);
      await _tap(tester, 'submit', scroll: true);
      expect(find.textContaining('請填寫撤回原因'), findsOneWidget);
      await tester.enterText(_button('note'), '選錯廠商');
      await _tap(tester, 'submit', scroll: true);
      expect(find.text('確定撤回這份帳單？'), findsOneWidget);
      expect(find.text('選錯廠商'), findsOneWidget);
      await tester.tap(find.text('回上一步'));
      await tester.pumpAndSettle();
      expect((await service.load(_vendor)).revision, original.revision);
      await _tap(tester, 'withdraw', scroll: true);
      await tester.enterText(_button('note'), '選錯廠商');
      await _tap(tester, 'submit', scroll: true);
      await _tap(tester, 'confirm');
      final fresh = await service.load(_vendor);
      expect(fresh.statement, isNull);
      expect(fresh.marks.keys, ['test-1']);
      expect(fresh.revision, original.revision + 1);
      expect(_button('row-test-2'), findsOneWidget);
      expect(_button('withdraw'), findsNothing);
      await _close(tester);
    });

    testWidgets('從紙本打開翻單說明，沒開相機就回去不啟用也不寫入', (tester) async {
      _phone(tester);
      final repo = _CheckRepo(2);
      final member = _member(Role.owner);
      final service = VendorCheckService(membership: member, month: _month, repo: repo);
      await _show(tester, repo, member);
      if (AppConfig.selfSignup) await _tap(tester, 'paper');
      await _tap(tester, 'camera', scroll: true);
      await _tap(tester, 'confirm');
      expect(find.text('開啟相機'), findsOneWidget);
      await tester.tap(find.byKey(const Key('vendor-camera-back')));
      await tester.pumpAndSettle();
      expect((await service.load(_vendor)).enabled, isFalse);
      expect(find.text('0001'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('請款跟進貨一樣：點一下帶入金額，確認完直接接下一家（兩家店也有，老闆 2026-12-22）', (tester) async {
      _phone(tester, width: 390, height: 844);
      final repo = _TwoVendors();
      final member = _member(Role.owner);
      Finder quick(String id) => find.byKey(Key('vendor-quick-$id'));
      String amount() => tester.widget<TextField>(find.descendant(of: quick('amount'), matching: find.byType(TextField))).controller!.text;
      await _show(tester, repo, member, overview: true);
      await tester.tap(find.byKey(const ValueKey('vendor-check-fill-試算1號行')));
      await tester.pumpAndSettle();
      expect(amount(), isEmpty);
      expect(find.text(r'跟進貨合計一樣：$1,200'), findsOneWidget);
      await tester.tap(quick('use-book'));
      await tester.pumpAndSettle();
      expect(amount(), '1200');
      expect(quick('use-book'), findsNothing, reason: '已經一樣了，不用再出現');
      await tester.tap(quick('approve'));
      await tester.pumpAndSettle();
      await tester.tap(quick('confirm'));
      await tester.pumpAndSettle();
      final service = VendorCheckService(membership: member, month: _month, repo: repo);
      expect((await service.load('試算1號行')).quickCents, 120000);
      expect(find.text('下一家：試算2號行'), findsOneWidget);
      await _tap(tester, 'next');
      await tester.pumpAndSettle();
      expect(find.text(r'跟進貨合計一樣：$800'), findsOneWidget);
      await tester.tap(quick('use-book'));
      await tester.pumpAndSettle();
      await tester.tap(quick('approve'));
      await tester.pumpAndSettle();
      if (quick('confirm').evaluate().isNotEmpty) await tester.tap(quick('confirm'));
      await tester.pumpAndSettle();
      expect((await service.load('試算2號行')).quickCents, 80000);
      expect(find.textContaining('下一家：'), findsNothing, reason: '都確認完了');
      await _close(tester);
    });

    testWidgets('沒有主管身分，直接開指定廠商也不讀取進貨', (tester) async {
      _phone(tester);
      final repo = _CheckRepo(1);
      await _show(tester, repo, _member(Role.staff));
      expect(repo.reads, 0);
      expect(find.textContaining('只有能管理進貨'), findsOneWidget);
      expect(_button('ok'), findsNothing);
      expect(_button('import'), findsNothing);
      await _close(tester);
    });
  });
}
