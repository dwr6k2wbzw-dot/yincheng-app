// 由 payable_manual_note_test.dart 註冊。示範資料只存在這個 Repository，沒有對外連線。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart' show PayableItem, StaleWrite;
import 'package:yincheng_ops/data/vendor_check.dart';
import 'package:yincheng_ops/data/vendor_check_service.dart';

final _month = DateTime(2032, 2);

class _Demo extends DemoRepository {
  final seed = <Purchase>[];

  @override
  String get currentUserId => 'test-user';

  @override
  Future<List<Purchase>> monthPurchases(String storeId, DateTime month) async =>
      month == _month ? seed : [];
}

Purchase _buy(String vendor, String id, double amount) => Purchase(
  id: id, purchaseDate: _month, categoryCode: 'food', supplierName: vendor,
  amount: amount, paidBy: 'vendor', reconciled: false, source: 'app',
);

void registerVendorQuickPayablesBrowserTests() {
  group('示範月結總額與待匯款', () {
    late _Demo repo;
    late VendorCheckService service;
    late String store;
    late int serial;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      repo = _Demo();
      final owner = (await repo.myMemberships()).first;
      store = owner.storeId;
      service = VendorCheckService(repo: repo, membership: owner, month: _month);
      serial = 0;
    });

    Future<VendorCheck> save(String vendor, String action, [int? cents]) async =>
        service.save(await service.load(vendor), action, {if (cents != null) 'cents': cents},
            requestId: 'req-${++serial}');
    Future<List<PayableItem>> items() async =>
        (await repo.payablesMonth(store, _month)).where((v) => v.kind == 'vendor').toList();
    Future<void> pay(PayableItem shown) =>
        repo.payableMark(store, _month, shown.key, true, seen: shown);

    test('只採用核定總額，重送不重複，付款後進貨變動仍保留原付款與提醒', () async {
      repo.seed.add(_buy('甲商行', 'one', 100));
      final start = await service.load('甲商行');
      final approved = await service.save(start, 'quick', {'cents': 10300}, requestId: 'once');
      final retry = await service.save(start, 'quick', {'cents': 10300}, requestId: 'once');
      expect(retry.revision, approved.revision);
      await expectLater(service.save(start, 'quick', {'cents': 10400}, requestId: 'once'),
          throwsA(isA<VendorCheckException>()));
      final item = (await items()).single;
      expect(item.amount, 103);
      expect(item.detail, contains('比進貨多 3 元'));
      expect(item.paid, isFalse);
      expect(repo.seed.single.amount, 100);
      expect(repo.seed.single.reconciled, isFalse);
      await pay(item);
      await expectLater(pay(item), throwsA(isA<StaleWrite>()));
      await expectLater(save('甲商行', 'reopen'), throwsA(isA<VendorCheckException>()));
      repo.seed[0] = _buy('甲商行', 'changed', 110);
      final review = (await items()).single;
      expect(review.paid, isTrue);
      expect(review.paidAmount, 103);
      expect(review.amount, 103);
      expect(review.detail, startsWith('已匯款，請再核對'));
      expect(review.detail, contains('比進貨少 7 元'));
      await expectLater(save('甲商行', 'quick', 11000), throwsA(isA<VendorCheckException>()));
      await repo.payableMark(store, _month, review.key, false, seen: review);
      expect(await items(), isEmpty);
      await save('甲商行', 'quick', 11000);
      expect((await items()).single.amount, 110);
    });

    test('無進貨可確認，後來補登大小寫不同的同名進貨時阻擋重算，清除後只列一次', () async {
      await save('ABC', 'quick', 5000);
      expect(repo.seed, isEmpty);
      expect((await items()).single.detail, contains('尚未登錄進貨'));
      await expectLater(save('abc', 'quick', 5000), throwsA(isA<VendorCheckException>()));
      await expectLater(save('ABC（分店）', 'quick_draft', 5000), throwsA(isA<VendorCheckException>()));
      repo.seed.add(_buy('abc', 'one', 50));
      expect((await service.load('ABC')).done, isFalse);
      expect((await service.vendors()).firstWhere((v) => v['vendor'] == 'ABC')['status'], 'stale');
      await save('abc', 'quick', 5000);
      expect(await items(), isEmpty);
      await save('ABC', 'quick_clear');
      expect((await items()).single.amount, 50);
    });

    test('暫存及刪除不切換整月，首次確認後保留其他已列廠商，換單即失效', () async {
      repo.seed.addAll([_buy('甲商行', 'a', 100), _buy('乙商行', 'b', 200)]);
      await repo.setPayableConfirm(store, _month, 'vendor', true);
      expect((await service.load('甲商行')).legacyMonth, isTrue);
      await save('乙商行', 'quick_draft', 22000);
      await save('尚無進貨', 'quick_draft', 30000);
      await save('尚無進貨', 'quick_clear');
      expect(await repo.payableConfirms(store, _month), contains('vendor'));
      expect((await items()).map((v) => v.amount), unorderedEquals([100, 200]));
      await save('甲商行', 'quick', 9000);
      expect(await repo.payableConfirms(store, _month), contains('vendor_checks'));
      final previous = await service.load('乙商行');
      expect(previous.legacyConfirmed, isTrue);
      expect(previous.done, isFalse);
      expect(previous.quickDraftCents, 22000);
      expect((await items()).map((v) => v.amount), unorderedEquals([90, 200]));
      repo.seed[1] = _buy('乙商行', 'new', 200);
      expect((await service.load('乙商行')).legacyConfirmed, isFalse);
      expect((await items()).single.amount, 90);
      await expectLater(service.save(previous, 'quick', {'cents': 22000}, requestId: 'stale'),
          throwsA(isA<VendorCheckException>()));
    });

    test('原整月已付款的廠商不能另核總額，換成逐家後仍保留付款狀態', () async {
      repo.seed.addAll([_buy('甲商行', 'a', 100), _buy('乙商行', 'b', 200)]);
      await repo.setPayableConfirm(store, _month, 'vendor', true);
      await pay((await items()).firstWhere((v) => v.name == '乙商行'));
      await expectLater(save('乙商行', 'quick', 22000), throwsA(isA<VendorCheckException>()));
      await save('甲商行', 'quick', 9000);
      final paid = (await items()).firstWhere((v) => v.name == '乙商行');
      expect(paid.paid, isTrue);
      expect(paid.paidAmount, 200);
      expect(paid.detail, contains('沿用整月確認'));
      expect(paid.detail, isNot(contains('請再核對')));
    });

    test('併款等各家核准，無進貨純草稿不改金額，重開後整組暫停，付款後不可拆開', () async {
      repo.seed.addAll([_buy('甲商行', 'a', 100), _buy('乙商行', 'b', 200)]);
      await repo.setPayableVendorMerge(store, _month, '乙商行', '甲商行');
      await repo.setPayableVendorMerge(store, _month, '丙商行', '甲商行');
      await save('乙商行', 'quick', 22000);
      expect(await items(), isEmpty);
      await save('甲商行', 'quick', 9000);
      await save('丙商行', 'quick_draft', 5000);
      final before = (await items()).single;
      expect(before.amount, 310);
      expect(before.mergedMembers, '乙商行');
      expect(before.detail, contains('甲商行 90 元'));
      expect(before.detail, contains('乙商行 220 元'));
      await save('丙商行', 'quick', 5000);
      expect((await items()).single.amount, 360);
      await expectLater(pay(before), throwsA(isA<StaleWrite>()));
      await save('丙商行', 'reopen');
      expect(await items(), isEmpty);
      await save('丙商行', 'quick_clear');
      final fresh = (await items()).single;
      expect(fresh.amount, 310);
      await pay(fresh);
      await expectLater(save('乙商行', 'reopen'), throwsA(isA<VendorCheckException>()));
      await expectLater(repo.clearPayableVendorMerge(store, '乙商行'), throwsException);
    });
  });
}
