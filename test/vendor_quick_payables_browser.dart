// 由 payable_manual_note_test.dart 註冊。示範資料只存在這個 Repository，沒有對外連線。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart' show PayableItem, StaleWrite;
import 'package:yincheng_ops/data/vendor_check.dart';
import 'package:yincheng_ops/data/vendor_check_service.dart';
import 'package:yincheng_ops/data/vendor_ticks.dart';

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
  group('示範版：核對與待匯款', () {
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
    Future<void> tick(String vendor, [bool on = true]) async => service.tick([VendorTick.of(await service.load(vendor))], on);
    Future<List<PayableItem>> items() async =>
        (await repo.payablesMonth(store, _month)).where((v) => v.kind == 'vendor').toList();
    Future<void> pay(PayableItem shown) =>
        repo.payableMark(store, _month, shown.key, true, seen: shown);

    test('照請款付，重送不重複；付款後進貨變動仍保留原付款與提醒，重新核對後照新的', () async {
      repo.seed.add(_buy('甲商行', 'one', 100));
      final start = await service.load('甲商行');
      final approved = await service.save(start, 'quick', {'cents': 10300}, requestId: 'once');
      final retry = await service.save(start, 'quick', {'cents': 10300}, requestId: 'once');
      expect(retry.revision, approved.revision);
      await expectLater(service.save(start, 'quick', {'cents': 10400}, requestId: 'once'),
          throwsA(isA<VendorCheckException>()));
      final item = (await items()).single;
      expect(item.amount, 103);
      expect(item.detail, '1 筆進貨・照請款 103 元付，進貨 100 元');
      expect(item.paid, isFalse);
      expect(repo.seed.single.amount, 100);
      expect(repo.seed.single.reconciled, isFalse);
      await pay(item);
      await expectLater(pay(item), throwsA(isA<StaleWrite>()));
      await expectLater(tick('甲商行', false), throwsA(isA<VendorCheckException>()), reason: '匯過的先取消已匯款');
      repo.seed[0] = _buy('甲商行', 'changed', 110);
      final review = (await items()).single;
      expect(review.paid, isTrue);
      expect(review.paidAmount, 103);
      expect(review.amount, 103);
      expect(review.detail, startsWith('已匯款，請再核對・進貨後來變了，請到帳務重新核對'));
      expect((await service.vendors()).single.changed, isTrue);
      await save('甲商行', 'quick', 11000);
      final again = (await items()).single;
      expect([again.amount, again.paidAmount, again.owed], [110, 103, 7], reason: '差多少看得到');
      // 補匯 7 元再勾一次：記成 110，不用先取消（ops 0361）；進貨後來變了的要先重新核對
      await expectLater(repo.payableMark(store, _month, review.key, true, seen: review), throwsA(isA<StaleWrite>()));
      await repo.payableMark(store, _month, again.key, true, seen: again);
      final done = (await items()).single;
      expect([done.paidAmount, done.owed, done.settled], [110, 0, true]);
      await expectLater(repo.payableMark(store, _month, done.key, true, seen: done), throwsA(isA<StaleWrite>()), reason: '金額沒變不用再勾');
      await repo.payableMark(store, _month, done.key, false, seen: done);
      expect((await items()).single.paid, isFalse);
    });

    test('沒有進貨也能照請款付；後來補登大小寫不同的同名進貨要重看，清掉後只列一次', () async {
      await save('ABC', 'quick', 5000);
      expect(repo.seed, isEmpty);
      expect((await items()).single.detail, contains('還沒登記進貨'));
      await expectLater(save('abc', 'quick', 5000), throwsA(isA<VendorCheckException>()));
      await expectLater(save('ABC（分店）', 'quick_draft', 5000), throwsA(isA<VendorCheckException>()));
      repo.seed.add(_buy('abc', 'one', 50));
      expect((await service.load('ABC')).done, isFalse);
      expect((await service.vendors()).firstWhere((v) => v.vendor == 'ABC').changed, isTrue);
      await save('abc', 'quick', 5000);
      expect(await items(), isEmpty);
      await save('ABC', 'quick_clear');
      expect((await items()).single.amount, 50);
    });

    test('只填請款金額不會列款；打勾照進貨付並寫請款多少；進貨變了自己移出，別家不受影響', () async {
      repo.seed.addAll([_buy('甲商行', 'a', 100), _buy('乙商行', 'b', 200)]);
      await save('乙商行', 'quick_draft', 22000);
      await save('尚無進貨', 'quick_draft', 30000);
      expect(await items(), isEmpty);
      expect((await service.vendors()).map((v) => (v.vendor, v.count, v.billCents)),
          unorderedEquals([('甲商行', 1, null), ('乙商行', 1, 22000), ('尚無進貨', 0, 30000)]));
      await save('尚無進貨', 'quick_clear');
      expect((await service.vendors()).map((v) => v.vendor), unorderedEquals(['甲商行', '乙商行']));
      await tick('甲商行');
      await tick('乙商行');
      final listed = await items();
      expect(listed.map((v) => v.amount), unorderedEquals([100, 200]));
      expect(listed.firstWhere((v) => v.name == '乙商行').detail, '1 筆進貨・請款 220 元，照進貨付');
      final previous = await service.load('乙商行');
      await expectLater(service.save(previous, 'mark', {'id': 'b', 'status': 'ok'}, requestId: 'done'),
          throwsA(isA<FormatException>()), reason: '核對好的先取消才能改');
      repo.seed[1] = _buy('乙商行', 'new', 250);
      expect((await items()).single.name, '甲商行');
      expect((await service.vendors()).firstWhere((v) => v.vendor == '乙商行').fromCents, 20000);
      await expectLater(service.save(previous, 'quick', {'cents': 22000}, requestId: 'stale'),
          throwsA(isA<VendorCheckException>()));
    });

    test('一起匯的整組都核對好才列；有一家還在填就先等；付款後不可拆開、不可取消勾', () async {
      repo.seed.addAll([_buy('甲商行', 'a', 100), _buy('乙商行', 'b', 200)]);
      await repo.setPayableVendorMerge(store, _month, '乙商行', '甲商行');
      await repo.setPayableVendorMerge(store, _month, '丙商行', '甲商行');
      await save('乙商行', 'quick', 22000);
      expect(await items(), isEmpty);
      expect(VendorTicks(await service.vendors()).partnersOf(VendorTick.of(await service.load('乙商行'))), isEmpty,
          reason: '廠商頁讀回來的沒有收款人，要用清單上的');
      final list = VendorTicks(await service.vendors());
      expect(list.partnersOf(list['乙商行']!), ['甲商行']);
      await save('甲商行', 'quick', 9000);
      final before = (await items()).single;
      expect(before.amount, 310);
      expect(before.mergedMembers, '乙商行');
      expect(before.detail, contains('甲商行 90 元'));
      expect(before.detail, contains('乙商行 220 元'));
      await save('丙商行', 'quick_draft', 5000);
      expect(await items(), isEmpty, reason: '丙的請款還沒處理完，整組先等');
      await save('丙商行', 'quick', 5000);
      expect((await items()).single.amount, 360);
      await expectLater(pay(before), throwsA(isA<StaleWrite>()));
      await tick('丙商行', false);
      expect(await items(), isEmpty);
      await save('丙商行', 'quick_clear');
      final fresh = (await items()).single;
      expect(fresh.amount, 310);
      await pay(fresh);
      await expectLater(tick('乙商行', false), throwsA(isA<VendorCheckException>()));
      await expectLater(repo.clearPayableVendorMerge(store, '乙商行'), throwsException);
    });
  });
}
