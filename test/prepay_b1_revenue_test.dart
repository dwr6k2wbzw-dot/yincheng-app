// 收費前報告 第 1 批「營收小修」（ops 0285）：一般 flutter test 會跑（不用瀏覽器）。數字都是測試用的假資料。
// - 資料準確性 8：兩個人改同一天的營收，後存的不會蓋掉先存的（存檔時比對打開時的修改時間）
// - 操作便利性 1：公版「不記來客數」開關（兩家店一律照舊記）
// - 資料準確性 9：重新匯入之前匯入過的日子，可以選「取代這幾天」，整批復原放回去
// 畫面（衝突提示）的測試在 test/revenue_conflict_screen_test.dart（瀏覽器）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/store_features.dart';

void main() {
  group('資料準確性 8：存檔時比對修改時間', () {
    test('同一個時間的不同寫法算一樣（PostgREST 的 +00:00、Dart 的 Z）', () {
      expect(sameInstant('2026-12-17T02:03:04.123456+00:00', '2026-12-17T02:03:04.123456+00:00'), isTrue);
      expect(sameInstant('2026-12-17T02:03:04.123+00:00', '2026-12-17T02:03:04.123Z'), isTrue);
      expect(sameInstant('2026-12-17T10:03:04.123+08:00', '2026-12-17T02:03:04.123Z'), isTrue);
      expect(sameInstant('2026-12-17T02:03:04.123+00:00', '2026-12-17T02:03:05.123+00:00'), isFalse);
      expect(sameInstant(null, null), isTrue);
      expect(sameInstant(null, '2026-12-17T02:03:04Z'), isFalse);
    });

    test('讀進來的營收帶著修改時間', () {
      final e = RevenueEntry.fromRow({
        'id': 'r1',
        'biz_date': '2026-01-05',
        'cash': 1000,
        'credit_card': 0,
        'guests': 2,
        'drinks_revenue': 1000,
        'food_revenue': 0,
        'updated_at': '2026-01-05T12:00:00.5+00:00',
      });
      expect(e.updatedAt, '2026-01-05T12:00:00.5+00:00');
    });

    test('示範版：打開之後別人存過，後存的不蓋掉；重新讀過再存就可以', () async {
      final repo = DemoRepository();
      final day = DateTime(2020, 5, 1);
      await repo.saveRevenueEntry(
          'yc', RevenueEntry(id: null, bizDate: day, cash: 1000, creditCard: 0, guests: 2, drinks: 1000, food: 0));
      final opened = (await repo.revenueEntryFor('yc', day))!; // 甲、乙同時打開
      expect(opened.updatedAt, isNotNull);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      // 甲先存
      await repo.saveRevenueEntry(
          'yc',
          RevenueEntry(
              id: opened.id, bizDate: day, cash: 2000, creditCard: 0, guests: 2, drinks: 2000, food: 0, updatedAt: opened.updatedAt));
      // 乙拿打開時的版本存：擋下
      await expectLater(
          repo.saveRevenueEntry(
              'yc',
              RevenueEntry(
                  id: opened.id, bizDate: day, cash: 3000, creditCard: 0, guests: 2, drinks: 3000, food: 0, updatedAt: opened.updatedAt)),
          throwsA(isA<RevenueConflict>().having((c) => c.kind, 'kind', RevenueConflictKind.changed)));
      expect((await repo.revenueEntryFor('yc', day))!.cash, 2000, reason: '甲存的還在');
      // 乙看最新的，再存
      final fresh = (await repo.revenueEntryFor('yc', day))!;
      await repo.saveRevenueEntry(
          'yc',
          RevenueEntry(
              id: fresh.id, bizDate: day, cash: 3000, creditCard: 0, guests: 2, drinks: 3000, food: 0, updatedAt: fresh.updatedAt));
      expect((await repo.revenueEntryFor('yc', day))!.cash, 3000);
    });

    test('衝突的說明', () {
      expect(const RevenueConflict(RevenueConflictKind.changed).message, contains('有人改過'));
      expect(const RevenueConflict(RevenueConflictKind.added).message, contains('已經登記'));
      expect(const RevenueConflict(RevenueConflictKind.deleted).message, contains('刪掉'));
    });
  });

  group('操作便利性 1：不記來客數', () {
    test('讀店家設定；資料庫還沒有 0285 時照舊記', () {
      expect(StoreFeatures.fromRow({'no_guests': true})!.noGuests, isTrue);
      expect(StoreFeatures.fromRow({'schedule': true})!.noGuests, isFalse);
    });

    test('改了開關先記在 App 裡，其他開關不變；兩家店（這一份）一律照舊記', () {
      StoreFeatures.remember('s-test', '測試店', const StoreFeatures(schedule: true, shiftCodes: true, storeKind: 'cafe'));
      StoreFeatures.setNoGuests('s-test', true);
      final f = StoreFeatures.ofStore('s-test');
      expect((f.noGuests, f.schedule, f.shiftCodes, f.storeKind), (true, true, true, 'cafe'));
      expect(StoreFeatures.guestsOff('s-test'), AppConfig.selfSignup);
      StoreFeatures.remember('s-test', '測試店', null);
    });
  });

  group('資料準確性 9：重新匯入之前匯入過的日子', () {
    test('資料庫回的略過清單：之前匯入過的有幾天', () {
      final r = RevenueImportResult.fromJson({
        'ready': 1,
        'skipped': [
          {'row': 1, 'reason': '這天已經有營收資料（不會蓋掉）', 'exists': true, 'imported': true},
          {'row': 2, 'reason': '這天已經有營收資料（不會蓋掉）', 'exists': true},
        ],
      }, const [
        RevenueImportRow(line: 2, date: '2020-01-01', values: {}),
        RevenueImportRow(line: 3, date: '2020-01-02', values: {}),
        RevenueImportRow(line: 4, date: '2020-01-03', values: {}),
      ]);
      expect((r.existing, r.imported), (2, 1));
      expect(r.withLocal(const []).imported, 1);
    });

    test('示範版：選「取代這幾天」才換掉之前匯入的；整批復原放回去，原本那一批還能復原', () async {
      final repo = DemoRepository();
      final first = await repo.importRevenue(
          'yc', const [RevenueImportRow(line: 2, date: '2020-06-01', values: {'cash': '1000'})], 'a.csv', 'req-b1-0');
      const next = [RevenueImportRow(line: 2, date: '2020-06-01', values: {'cash': '5000'})];
      final p0 = await repo.previewRevenueImport('yc', next);
      expect((p0.ready, p0.existing, p0.imported), (0, 1, 1));
      final p1 = await repo.previewRevenueImport('yc', next, replace: true);
      expect((p1.ready, p1.imported), (0, 1), reason: '只選取代手記的：之前匯入的照樣略過');
      final p2 = await repo.previewRevenueImport('yc', next, replaceImported: true);
      expect((p2.ready, p2.replace, p2.imported), (1, 1, 0));
      final r = await repo.importRevenue('yc', next, 'b.csv', 'req-b1-1', replaceImported: true);
      expect((r.inserted, r.replaced), (1, 1));
      // 先復原原本那一批：擋下，要先復原後來取代它的那一批（照順序倒回去）
      await expectLater(repo.undoRevenueImport(first.batchId!),
          throwsA(predicate((e) => '$e'.contains('請先整批復原那一批') && '$e'.contains('b.csv'))));
      var day = (await repo.allRevenueEntries('yc')).singleWhere((e) => e.bizDate == DateTime(2020, 6, 1));
      expect((day.cash, day.fileImportId), (5000, r.batchId));
      final (deleted, kept, restored) = await repo.undoRevenueImport(r.batchId!);
      expect((deleted, kept, restored), (1, 0, 1));
      day = (await repo.allRevenueEntries('yc')).singleWhere((e) => e.bizDate == DateTime(2020, 6, 1));
      expect((day.cash, day.fileImportId), (1000, first.batchId), reason: '放回去的還算原本那一批');
      final (d2, _, _) = await repo.undoRevenueImport(first.batchId!);
      expect(d2, 1);
      expect((await repo.allRevenueEntries('yc')).where((e) => e.bizDate == DateTime(2020, 6, 1)), isEmpty);
    });
  });
}
