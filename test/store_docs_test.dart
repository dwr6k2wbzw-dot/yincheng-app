import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/purchase_items_math.dart';
import 'package:yincheng_ops/data/store_docs.dart';

StoreDoc doc(String id,
        {String kind = 'quote', String? vendor, String vis = 'staff'}) =>
    StoreDoc(
        id: id,
        storeId: 's',
        title: '文件$id',
        kind: kind,
        visibility: vis,
        storagePath: 's/$id.pdf',
        status: 'ready',
        vendorName: vendor,
        createdAt: DateTime(2026, 11, 1));

void main() {
  group('文件庫（ops 0176）', () {
    test('預設誰看得到：合約、保險只有老闆；店長選不到只有老闆', () {
      expect(defaultDocVisibility('contract', isOwner: true), 'owner');
      expect(defaultDocVisibility('contract', isOwner: false), 'manager');
      expect(defaultDocVisibility('quote', isOwner: false), 'staff');
      expect(defaultDocVisibility('warranty', isOwner: true), 'all');
      expect(defaultDocVisibility('other', isOwner: true), 'manager');
    });

    test('副檔名：只收資料庫允許的', () {
      expect(docExtOf('報價單.PDF'), 'pdf');
      expect(docExtOf('a.jpeg'), 'jpeg');
      expect(docExtOf('a.heic'), isNull);
      expect(docExtOf('沒有副檔名'), isNull);
      expect(docExtOf('a.'), isNull);
    });

    test('提醒日期：存檔格式、還有幾天', () {
      final d = DocDate(
          docId: 'a',
          label: '續約',
          dueDate: DateTime(2026, 12, 31),
          remindDays: 30);
      expect(d.toSave(), {
        'label': '續約',
        'due_date': '2026-12-31',
        'remind_days': 30,
        'done': false
      });
      expect(d.daysLeft(DateTime(2026, 12, 1, 23)), 30);
      expect(daysLeftText(0), '今天');
      expect(daysLeftText(-3), '已經過了 3 天');
    });

    test('快到期：60 天內或提醒範圍內，過期 30 天內，完成的不列', () {
      final docs = [doc('a'), doc('b')];
      final today = DateTime(2026, 11, 30);
      final dates = [
        DocDate(docId: 'a', label: '近', dueDate: DateTime(2026, 12, 10)),
        DocDate(
            docId: 'a',
            label: '遠但提醒 120 天',
            dueDate: DateTime(2027, 3, 1),
            remindDays: 120),
        DocDate(docId: 'a', label: '太遠', dueDate: DateTime(2027, 6, 1)),
        DocDate(docId: 'b', label: '過期 10 天', dueDate: DateTime(2026, 11, 20)),
        DocDate(docId: 'b', label: '過期太久', dueDate: DateTime(2026, 9, 1)),
        DocDate(
            docId: 'b',
            label: '完成了',
            dueDate: DateTime(2026, 12, 5),
            done: true),
        DocDate(docId: 'x', label: '看不到的文件', dueDate: DateTime(2026, 12, 5)),
      ];
      expect([for (final e in upcomingDocDates(dates, docs, today)) e.$1.label],
          ['過期 10 天', '近', '遠但提醒 120 天']);
    });

    test('品名比對：容量、符號、大小寫不同也算同一樣；太短不亂配', () {
      expect(sameItem("Hendrick's Gin 700ml", 'hendricks gin'), isTrue);
      expect(sameItem('通寧水 330ml', '通寧水'), isTrue);
      expect(sameItem('高登琴酒', '高登琴酒 750ML'), isTrue);
      expect(sameItem('琴酒', '高登琴酒'), isFalse); // 兩個字太短
      expect(sameItem('Campari', 'Bombay'), isFalse);
      expect(sameItem('Campari 700ml', 'Campari 1000ml'), isFalse); // 容量不同
      expect(sameItem('Campari 700ml', 'campari 0.7L'), isTrue);
      expect(sameItem('Campari 700ml', 'Campari'), isTrue); // 一邊沒寫容量
      expect(itemCapacity('琴酒 70cl'), '700ml');
      expect(itemCapacity('檸檬 2斤'), '1200g');
    });

    test('比價：同一家只留最便宜、對上最近一次進貨、進貨貴的排前面', () {
      final docs = [doc('qa', vendor: '酒商A'), doc('qb', vendor: '酒商B')];
      final items = [
        DocQuoteItem(
            docId: 'qa',
            itemName: "Hendrick's Gin 700ml",
            unit: '瓶',
            unitPrice: 990),
        DocQuoteItem(
            docId: 'qb',
            itemName: "Hendrick's Gin",
            unit: '瓶',
            unitPrice: 1030),
        DocQuoteItem(
            docId: 'qb',
            itemName: "hendricks gin",
            unit: '瓶',
            unitPrice: 1010), // 同一家兩個價：留 1010
        DocQuoteItem(docId: 'qa', itemName: 'Campari', unitPrice: 575),
        DocQuoteItem(docId: 'qb', itemName: 'Campari', unitPrice: 555),
        DocQuoteItem(docId: 'qa', itemName: '沒單價', unitPrice: null),
      ];
      QuoteLine l(String n, double p, int day) => QuoteLine(
          name: n,
          unitPrice: p,
          qty: 1,
          date: DateTime(2026, 11, day),
          vendor: '酒商A',
          categoryCode: 'yc_drink');
      final purchases = [
        l("Hendrick's Gin 700ml", 1050, 1),
        l("Hendrick's Gin 700ml", 1080, 20),
        l('Campari', 560, 5)
      ];
      final r = compareQuotes(items, docs, purchases);
      expect(r.map((x) => x.name), ["Hendrick's Gin 700ml", 'Campari']);
      final gin = r.first;
      expect([for (final o in gin.offers) o.price], [990, 1010, 1080]);
      expect(gin.offers.last.fromPurchase, isTrue);
      expect(gin.overpay, 90);
      final campari = r[1];
      expect(campari.cheapest.price, 555);
      expect(campari.overpay, 5);
    });

    test('比價：單位不一樣的不放一起比（一瓶跟一箱）', () {
      final docs = [doc('qa', vendor: 'A'), doc('qb', vendor: 'B')];
      final r = compareQuotes([
        DocQuoteItem(docId: 'qa', itemName: '通寧水', unit: '瓶', unitPrice: 40),
        DocQuoteItem(docId: 'qb', itemName: '通寧水', unit: '箱', unitPrice: 460),
      ], docs, [
        QuoteLine(name: '通寧水', unit: '箱', unitPrice: 480, qty: 1, date: DateTime(2026, 11, 3), vendor: 'B', categoryCode: 'yc_drink'),
      ]);
      expect(r.length, 2);
      final box = r.firstWhere((x) => x.offers.any((o) => o.unit == '箱' && !o.fromPurchase));
      expect([for (final o in box.offers) o.price], [460, 480]);
      expect(box.overpay, 20);
      final bottle = r.firstWhere((x) => x.offers.any((o) => o.unit == '瓶'));
      expect(bottle.offers.length, 1); // 一箱的進貨不拿來跟一瓶的報價比
    });

    test('比價：同一天進兩次看登記時間', () {
      QuoteLine l(double p, int h) => QuoteLine(
          name: 'Campari', unitPrice: p, qty: 1, date: DateTime(2026, 11, 3), at: DateTime(2026, 11, 3, h), vendor: 'A', categoryCode: 'yc_drink');
      final r = compareQuotes([DocQuoteItem(docId: 'q', itemName: 'Campari', unitPrice: 555)], [doc('q', vendor: 'A')], [l(600, 18), l(570, 10)]);
      expect(r.single.offers.last.price, 600);
    });

    test('比價：沒有進貨紀錄時只比報價單', () {
      final r = compareQuotes(
          [DocQuoteItem(docId: 'q', itemName: '通寧水', unitPrice: 460)],
          [doc('q', vendor: 'A')],
          const []);
      expect(r.single.overpay, 0);
      expect(r.single.offers.single.vendor, 'A');
    });

    test('讀資料庫的一列', () {
      final d = StoreDoc.fromJson({
        'id': 'x',
        'store_id': 's',
        'title': '租約',
        'kind': 'contract',
        'visibility': 'owner',
        'storage_path': 's/x.pdf',
        'file_name': '租約.pdf',
        'mime': 'application/pdf',
        'bytes': 2048,
        'source': 'line',
        'status': 'reading',
        'key_points': ['押金 2 個月'],
        'valid_until': '2027-03-31',
        'created_at': '2026-11-30T02:00:00Z',
      });
      expect(d.reading, isTrue);
      expect(d.kindLabel, '合約');
      expect(d.visibilityLabel, '只有老闆');
      expect(d.validUntil, DateTime(2027, 3, 31));
      expect(fileSizeText(d.bytes), '2 KB');
      final s = DocSource.fromJson(
          {'kind': 'doc', 'doc_id': 'x', 'title': '租約', 'page': 4});
      expect(s.label, '租約 第 4 頁');
    });
  });

  group('對帳單（ops 0248）', () {
    StoreDoc st(String id, String? period, {DateTime? at, String? link}) =>
        StoreDoc.fromJson({
          'id': id,
          'store_id': 's',
          'title': '世代 對帳單',
          'kind': 'statement',
          'visibility': 'owner',
          'storage_path': 's/$id.pdf',
          'source': 'email',
          'status': 'ready',
          'created_at': (at ?? DateTime.utc(2026, 12, 2, 7)).toIso8601String(),
          'period': period,
          'source_link': link,
        });

    test('讀進月份、原信件；只認 Gmail 網址', () {
      final a = st('a', '2026-11-01',
          link: 'https://mail.google.com/mail/?authuser=x#all/abc');
      expect(a.isStatement, isTrue);
      expect(a.fromEmail, isTrue);
      expect(a.period, DateTime(2026, 11, 1));
      expect(statementMonthText(a), '2026年11月');
      expect(a.mailLink, startsWith('https://mail.google.com/'));
      expect(st('b', '2026-10-01', link: 'https://evil.example/x').mailLink,
          isNull);
      // 舊資料庫沒有這兩欄：照樣讀得出來
      final old = StoreDoc.fromJson({
        'id': 'o', 'store_id': 's', 'title': 't', 'kind': 'quote',
        'visibility': 'staff', 'storage_path': 's/o.pdf',
        'created_at': '2026-11-01T00:00:00Z',
      });
      expect(old.period, isNull);
      expect(old.mailLink, isNull);
      expect(old.isStatement, isFalse);
    });

    test('排序：月份新的在上面，不管哪天存進來', () {
      final list = [
        st('dec', '2025-12-01', at: DateTime.utc(2026, 12, 11)),
        st('nov', '2026-11-01', at: DateTime.utc(2026, 12, 2)),
        st('jun', '2026-06-01', at: DateTime.utc(2026, 12, 11)),
      ]..sort(compareStatements);
      expect([for (final d in list) d.id], ['nov', 'jun', 'dec']);
    });

    test('全部清單收成一列：份數、最新那份；沒有對帳單回 null', () {
      final g = statementGroup([
        doc('q'),
        st('a', '2026-10-01'),
        st('b', '2026-11-01'),
      ])!;
      expect(g.count, 2);
      expect(g.latest.id, 'b');
      expect(statementGroup([doc('q')]), isNull);
    });

    test('上傳、修改選不到對帳單；清單篩得到', () {
      expect(docKinds, isNot(contains('statement')));
      expect(docListKinds, contains('statement'));
      expect(docKindLabel['statement'], '對帳單');
      for (final k in docKinds) {
        expect(docListKinds, contains(k));
      }
    });
  });
}
