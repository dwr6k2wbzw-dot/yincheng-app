import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/vendor_check.dart';
import 'package:yincheng_ops/data/vendor_check_groups.dart';

final month = DateTime(2026, 11);

VendorCheckRow book(String id, String? no, [int cents = 12345, int day = 1, String stamp = 'v1']) =>
    VendorCheckRow(id: id, slip: no, cents: cents, day: DateTime(2026, 11, day), stamp: stamp);
VendorCheckLine line(int row, String no, [int cents = 12345, int day = 1]) =>
    VendorCheckLine(row: row, number: no, date: DateTime(2026, 11, day), cents: cents);
VendorCheckStatement bill(List<VendorCheckLine> rows, [String code = 'a']) =>
    VendorCheckStatement(filename: '單據.csv', fingerprint: code.padRight(64, '0'), lines: rows);
VendorCheck check(List<VendorCheckRow> rows, [List<VendorCheckLine>? lines]) => VendorCheck(
  vendor: '測試廠商', month: month, snapshot: 'original', rows: rows, statement: lines == null ? null : bill(lines),
);
VendorCheck reload(VendorCheck v) => VendorCheck.fromJson(jsonDecode(jsonEncode(v.toJson())) as Map, month: month);
VendorCheck mark(VendorCheck v, String id, String status) =>
    applyVendorCheckDemo(v, 'mark', {'id': id, 'status': status, 'note': '核對原始銷貨單'});
VendorCheck link(VendorCheck v, String id, int row) =>
    applyVendorCheckDemo(v, 'link', {'id': id, 'row': row, 'note': '已確認這張單號'});
VendorCheck finish(VendorCheck v, {bool allSeen = false}) =>
    applyVendorCheckDemo(v, 'finish', {'all_seen': allSeen}, completedName: '核對人');

void main() {
  test('四張對四張，三張待確認單號，一組同日不同額，原始差異與結案條件不變', () {
    final v = check([
      book('a', null, 14000, 1),
      book('b', null, 23000, 2),
      book('c', null, 32000, 3),
      book('d', null, 41000, 4),
    ], [
      line(2, 'A', 14000, 1),
      line(3, 'B', 23000, 2),
      line(4, 'C', 32000, 3),
      line(5, 'D', 31000, 4),
    ]);
    final result = evaluateVendorCheck(v);
    final groups = VendorReviewGroups(result);
    expect(groups.pending.map((m) => m.type), ['suggest', 'suggest', 'suggest', 'lineOnly']);
    expect(groups.pairs[5]?.id, 'd');
    expect(groups.candidates(groups.pending.last).single.cents, 41000);
    expect(result.pending, hasLength(5));
    expect(result.gapCents, -10000);
    expect(result.matched, isEmpty);
    expect(v.links, isEmpty);
    expect(() => finish(v), throwsFormatException);
    expect(() => link(v, 'd', 5), throwsFormatException);
  });

  test('同日多筆只提供候選，不隱藏任何一筆。退貨、不同日期、雙方有單號及待回覆不湊對', () {
    VendorReviewGroups group(VendorCheck v) => VendorReviewGroups(evaluateVendorCheck(v));
    final multi = group(check([book('a', null, 300), book('b', null, 400)], [line(2, 'A', 100)]));
    expect(multi.pending, hasLength(3));
    expect(multi.pairs, isEmpty);
    expect(multi.candidates(multi.pending.first).map((b) => b.id), ['a', 'b']);
    for (final v in [
      check([book('a', null, -300)], [line(2, 'A', 100)]),
      check([book('a', null, 300, 2)], [line(2, 'A', 100)]),
      check([book('a', 'B', 300)], [line(2, 'A', 100)]),
      mark(check([book('a', null, 300)], [line(2, 'A', 100)]), 'a', 'waiting'),
      applyVendorCheckDemo(check([book('a', null, 300)], [line(2, 'A', 100)]),
          'wait', {'row': 2, 'waiting': true}),
    ]) {
      final groups = group(v);
      expect(groups.pairs, isEmpty);
      for (final m in groups.pending) {
        expect(groups.candidates(m), isEmpty);
      }
    }
  });

  test('紙本差額保持正負、角分與千分位，備註中的金額不參與比對', () {
    int? paper(String note) => paperAmountCents(VendorCheckMark(status: 'issue', stamp: 's', note: note));
    expect(paper(r'紙本 $1,650・其他備註 $42'), 165000);
    expect(paper(r'紙本 −$1,000.25'), -100025);
    expect(paper(r'其他差異・紙本 $1,000'), isNull);
    expect(paper('找不到紙本'), isNull);
  });

  test('以整數分讀取千分位、貨幣、退貨，格式錯誤不可四捨五入或截尾', () {
    expect(parseVendorCents('1,234.56'), 123456);
    expect(parseVendorCents(r'NT$ -12.3'), -1230);
    expect(parseVendorCents('（１１．０２）元'), -1102);
    expect(parseVendorCents('0.01'), 1);
    expect(parseVendorCents('+0'), 0);
    for (final raw in ['', '1,23', '12.345', '1e2', '2.00a', '--1', '(-1)', '=2+2', '90071992547409.92']) {
      expect(parseVendorCents(raw), isNull, reason: raw);
    }
  });

  test('單號只做約定的轉換，保留前導零、符號及非 ASCII 字元', () {
    expect(normalizeVendorNumber(' a-0001 '), 'A-0001');
    expect(normalizeVendorNumber('a0001'), isNot('A-0001'));
    expect(normalizeVendorNumber('００１'), isNot('001'));
    for (final no in [null, '', ' ', '待補-123', '待補紙本', '無單號', 'n/a', 'NA', '-', '未填', '不詳']) {
      expect(normalizeVendorNumber(no), isEmpty);
    }
  });

  test('進貨 33 張五萬元，帳單多兩張共五千元，沒有自行補登', () {
    final rows = List.generate(33, (i) => book('b$i', '單$i', i == 0 ? 200000 : 150000));
    final lines = [
      for (var i = 0; i < 33; i++) line(i + 2, '單$i', rows[i].cents),
      line(35, '多出甲', 200000, 7),
      line(36, '多出乙', 300000, 21),
    ];
    final v = check(rows, lines);
    final result = evaluateVendorCheck(v);
    expect(result.bookCents, 5000000);
    expect(result.vendorCents, 5500000);
    expect(result.gapCents, 500000);
    expect(result.matched, hasLength(33));
    expect(result.pending.map((m) => m.type), ['lineOnly', 'lineOnly']);
    expect(result.ready, isFalse);
    expect(() => finish(v), throwsFormatException);
    expect(v.rows, hasLength(33));
    final reloaded = check([...rows, book('new', '多出甲', 200000, 7)], lines);
    expect(evaluateVendorCheck(reloaded).gapCents, 300000);
  });

  test('兩筆正負五百互抵只代表合計相同，不能完成或以手動連結蓋掉金額差', () {
    final v = check([book('a', 'A', 60000), book('b', 'B', 80000)], [
      line(2, 'A', 110000), line(3, 'B', 30000),
    ]);
    final result = evaluateVendorCheck(v);
    expect(result.gapCents, 0);
    expect(result.issues.map((e) => e.type), ['different', 'different']);
    expect(result.canFinish, isFalse);
    expect(() => link(v, 'b', 3), throwsFormatException);
  });

  test('先保留同號，即使缺號候選先出現，也不能占用正式單號的進貨', () {
    final v = check([book('a', 'AB-001')], [line(2, ''), line(3, ' ab-001 ')]);
    final r = evaluateVendorCheck(v);
    expect(r.matched.single.line!.row, 3);
    expect(r.issues.single.line!.row, 2);
    expect(r.issues.single.book, isNull);
    expect(r.canFinish, isFalse);
  });

  test('缺號同日同額只建議。同號不同日、同額不同號與跨期不自動配對', () {
    final v = check([book('a', '待補-12')], [line(2, 'B')]);
    expect(evaluateVendorCheck(v).pending.single.type, 'suggest');
    expect(() => finish(mark(v, 'a', 'ok')), throwsFormatException);
    expect(() => applyVendorCheckDemo(v, 'link', {'id': 'a', 'row': 2, 'note': ' '}), throwsFormatException);
    expect(evaluateVendorCheck(link(v, 'a', 2)).canFinish, isTrue);
    final other = check([book('a', '001')], [line(2, '1')]);
    expect(evaluateVendorCheck(other).matched, isEmpty);
    expect(finish(link(other, 'a', 2)).done, isTrue);
    final dateDiff = check([book('a', 'A')], [line(2, 'A', 12345, 2)]);
    expect(evaluateVendorCheck(dateDiff).pending.single.type, 'different');
    expect(finish(link(dateDiff, 'a', 2)).done, isTrue);
    final outside = check([book('a', 'A', 12345, 0)], [line(2, 'A')]);
    expect(evaluateVendorCheck(outside).pending.single.type, 'crossPeriod');
    expect(() => link(outside, 'a', 2), throwsFormatException);
    final noMonth = VendorCheck.fromJson(outside.toJson());
    expect(evaluateVendorCheck(noMonth).pending.single.type, 'crossPeriod');
    expect(() => link(noMonth, 'a', 2), throwsFormatException);
    expect(() => applyVendorCheckDemo(v, 'import', bill([line(2, 'A', 12345, 31)]).toJson()),
        throwsFormatException);
  });

  test('重號及多個同日同額不猜，人工確認一張不會讓另一張自動變唯一', () {
    for (final no in ['A', '']) {
      final v = check([book('a', no), book('b', no)], [line(2, no), line(3, no)]);
      final result = evaluateVendorCheck(v);
      expect(result.matched, isEmpty);
      expect(result.issues.every((m) => m.type == 'ambiguous'), isTrue);
      final first = link(v, 'a', 3);
      expect(evaluateVendorCheck(first).matched, hasLength(1));
      expect(() => link(first, 'a', 2), throwsFormatException);
      expect(() => link(first, 'b', 3), throwsFormatException);
      final both = link(first, 'b', 2);
      expect(finish(both).done, isTrue);
      expect(evaluateVendorCheck(applyVendorCheckDemo(both, 'unlink', {'id': 'a'})).ready, isFalse);
    }
  });

  test('負數退貨保留到分。紙本爭議與電子等待各自保留，不能被匯入蓋過', () {
    final books = [book('a', 'A', -1), book('b', 'B', 29)];
    final data = bill([line(2, 'A', -1), line(3, 'B', 29)]).toJson();
    final paper = mark(mark(check(books), 'a', 'ok'), 'b', 'issue');
    final v = applyVendorCheckDemo(paper, 'import', data);
    final r = evaluateVendorCheck(v);
    expect(r.vendorCents, 28);
    expect(r.bookCents, 28);
    expect(r.matched.single.book!.id, 'a');
    expect(r.issues.single.type, 'conflict');
    final wait = applyVendorCheckDemo(v, 'wait', {'row': 2, 'waiting': true});
    expect(evaluateVendorCheck(wait).waiting.single.line!.row, 2);
    final same = applyVendorCheckDemo(wait, 'import', {...data, 'filename': '改名.csv'});
    expect(same.revision, wait.revision);
    expect(same.waits, {2});
    final ok = mark(same, 'b', 'ok');
    expect(() => finish(ok), throwsFormatException);
    final ready = applyVendorCheckDemo(ok, 'wait', {'row': 2, 'waiting': false});
    expect(finish(ready).done, isTrue);
    expect(applyVendorCheckDemo(finish(ready), 'import', data).done, isTrue);
  });

  test('紙本無總表不推定差額。可撤回並恢復進度，全部核對及人工翻完才完成', () {
    final v = check([book('a', null), book('b', 'B')]);
    final a = reload(mark(v, 'a', 'ok'));
    final review = evaluateVendorCheck(a);
    expect(review.vendorCents, isNull);
    expect(review.gapCents, isNull);
    expect(review.pending.single.book!.id, 'b');
    expect(evaluateVendorCheck(mark(a, 'a', 'clear')).pending, hasLength(2));
    expect(evaluateVendorCheck(mark(a, 'b', 'waiting')).waiting.single.book!.id, 'b');
    final b = mark(a, 'b', 'ok');
    expect(evaluateVendorCheck(b).ready, isTrue);
    expect(evaluateVendorCheck(b).canFinish, isFalse);
    expect(() => finish(b), throwsFormatException);
    final done = reload(finish(b, allSeen: true));
    expect(done.done, isTrue);
    expect(done.completedName, '核對人');
    expect(done.completedAt, isNotNull);
    expect(done.revision, 3);
    expect(() => mark(done, 'a', 'clear'), throwsFormatException);
    final reopened = applyVendorCheckDemo(done, 'reopen', {});
    expect(reopened.done, isFalse);
    expect(reopened.marks, hasLength(2));
    expect(reopened.completedAt, isNull);
    expect(v.marks, isEmpty);
    expect(v.revision, 0);
  });

  test('只核總額不能結案，紙本張數或金額不同也不能完成。額外紙本不灌入合計', () {
    final v = check([book('a', 'A')]);
    final totals = applyVendorCheckDemo(v, 'paper', {'total': 12345, 'count': 1});
    expect(evaluateVendorCheck(totals).gapCents, 0);
    expect(() => finish(totals, allSeen: true), throwsFormatException);
    final ok = mark(totals, 'a', 'ok');
    final extra = applyVendorCheckDemo(ok, 'extra', {
      'id': 'extra', 'date': '2026-11-01', 'number': 'A', 'cents': 12345, 'note': '再確認',
    });
    expect(evaluateVendorCheck(extra).issues.single.extra!.number, 'A');
    expect(evaluateVendorCheck(extra).vendorCents, 12345);
    expect(() => finish(extra, allSeen: true), throwsFormatException);
    final cleared = applyVendorCheckDemo(extra, 'remove_extra', {'id': 'extra'});
    expect(finish(cleared, allSeen: true).done, isTrue);
    for (final data in [{'total': 12344, 'count': 1}, {'total': 12345, 'count': 3}]) {
      final bad = applyVendorCheckDemo(ok, 'paper', data);
      expect(() => finish(bad, allSeen: true), throwsFormatException);
      final digital = applyVendorCheckDemo(bad, 'import', bill([line(2, 'A')]).toJson());
      expect(() => finish(digital), throwsFormatException);
    }
  });

  test('額外紙本能個別標記待回覆，解除後仍須釐清，不影響原始金額或其他單據', () {
    final v = mark(check([book('a', 'A')]), 'a', 'ok');
    final data = {'id': 'x', 'date': '2026-11-01', 'number': 'B', 'cents': 100, 'note': '核對收貨'};
    expect(VendorCheckExtra.fromJson(data).waiting, isFalse);
    final x = applyVendorCheckDemo(v, 'extra', {...data, 'waiting': true});
    expect(x.extras.single.waiting, isFalse);
    final both = applyVendorCheckDemo(x, 'extra', {...data, 'id': 'y', 'number': 'C'});
    final wait = reload(applyVendorCheckDemo(both, 'wait_extra', {'id': 'x', 'waiting': true}));
    final r = evaluateVendorCheck(wait);
    expect(wait.revision, both.revision + 1);
    expect(r.waiting.single.extra!.id, 'x');
    expect(r.pending.single.extra!.id, 'y');
    expect(r.waiting.single.extra!.note, '核對收貨');
    expect(r.bookCents, 12345);
    expect(both.extras.first.waiting, isFalse);
    final onlyX = applyVendorCheckDemo(wait, 'remove_extra', {'id': 'y'});
    expect(() => finish(onlyX, allSeen: true), throwsFormatException);
    expect(() => applyVendorCheckDemo(onlyX, 'wait_extra', {'id': 'y', 'waiting': true}), throwsFormatException);
    expect(() => applyVendorCheckDemo(onlyX, 'wait_extra', {'id': 'x', 'waiting': 0}), throwsFormatException);
    final replied = applyVendorCheckDemo(onlyX, 'wait_extra', {'id': 'x', 'waiting': false});
    expect(evaluateVendorCheck(replied).pending.single.extra!.id, 'x');
    expect(evaluateVendorCheck(replied).waiting, isEmpty);
    expect(() => finish(replied, allSeen: true), throwsFormatException);
    expect(finish(applyVendorCheckDemo(replied, 'remove_extra', {'id': 'x'}), allSeen: true).done, isTrue);
  });

  test('更正版先釐清變動的等待，保留未變動的人工連結及紙本', () {
    final before = [line(2, 'A'), line(3, 'B'), line(4, 'C'), line(5, 'C')];
    final after = [line(2, 'B', 12346), line(3, 'A'), line(4, 'C'), line(6, 'D')];
    expect(vendorCheckDiff(before, after), (added: 1, removed: 1, changed: 1, unchanged: 2));
    final v = mark(check([book('a', null)], before), 'a', 'ok');
    final wait = applyVendorCheckDemo(link(v, 'a', 2), 'wait', {'row': 3, 'waiting': true});
    final savedAs = applyVendorCheckDemo(wait, 'import', bill(before, 'c').toJson());
    expect(savedAs.revision, wait.revision + 1);
    expect(savedAs.waits, {3});
    expect(savedAs.links['a']!.row, 2);
    expect(() => applyVendorCheckDemo(wait, 'import', bill(after, 'b').toJson()), throwsFormatException);
    final resolved = applyVendorCheckDemo(wait, 'wait', {'row': 3, 'waiting': false});
    final next = applyVendorCheckDemo(resolved, 'import', bill(after, 'b').toJson());
    expect(next.waits, isEmpty);
    expect(next.links['a']!.row, 3);
    expect(next.links['a']!.note, wait.links['a']!.note);
    expect(next.markFor(next.rows.first)!.status, 'ok');
    expect(wait.waits, {3});
    expect(wait.links, hasLength(1));
  });

  test('其他單更正時保留待回覆，即使新版合計相符也不能放行', () {
    final before = check([book('a', 'A'), book('b', 'B')], [line(2, 'A'), line(3, '錯號')]);
    final wait = applyVendorCheckDemo(link(before, 'b', 3), 'wait', {'row': 2, 'waiting': true});
    final v = applyVendorCheckDemo(wait, 'import', bill([line(2, 'A'), line(3, 'B')], 'b').toJson());
    expect(v.links, isEmpty);
    expect(v.waits, {2});
    final moved = applyVendorCheckDemo(v, 'import', bill([line(2, 'B'), line(3, 'A')], 'c').toJson());
    expect(moved.waits, {3});
    expect(evaluateVendorCheck(moved).gapCents, 0);
    expect(() => finish(moved), throwsFormatException);
    for (final rows in [[line(2, 'B')], [line(2, 'B'), line(3, 'A'), line(4, 'A')]]) {
      expect(() => applyVendorCheckDemo(moved, 'import', bill(rows, 'd').toJson()), throwsFormatException);
    }
    expect(finish(applyVendorCheckDemo(moved, 'wait', {'row': 3, 'waiting': false})).done, isTrue);
  });

  test('重複的完全相同列僅限整組原位時保留等待', () {
    final before = check([book('a', 'A')], [line(2, 'A'), line(3, 'A')]);
    final wait = applyVendorCheckDemo(before, 'wait', {'row': 2, 'waiting': true});
    final next = applyVendorCheckDemo(wait, 'import', bill([line(2, 'A'), line(3, 'A'), line(4, 'B')], 'b').toJson());
    expect(next.waits, {2});
    expect(() => applyVendorCheckDemo(next, 'import', bill([line(2, 'A'), line(4, 'A')], 'c').toJson()),
        throwsFormatException);
  });

  test('撤回須確認現行檔案、原因及沒有待回覆，只解除電子帳單及連結', () {
    final v = mark(link(check([book('a', 'A')], [line(2, 'A')]), 'a', 2), 'a', 'ok');
    final action = {'fingerprint': v.statement!.fingerprint, 'note': '廠商選錯'};
    expect(() => applyVendorCheckDemo(finish(v), 'withdraw', action), throwsFormatException);
    final wait = applyVendorCheckDemo(v, 'wait', {'row': 2, 'waiting': true});
    expect(() => applyVendorCheckDemo(wait, 'withdraw', action), throwsFormatException);
    expect(() => applyVendorCheckDemo(v, 'withdraw', {...action, 'note': ' '}), throwsFormatException);
    expect(() => applyVendorCheckDemo(v, 'withdraw', {...action, 'fingerprint': '舊檔'}), throwsFormatException);
    final cleared = reload(applyVendorCheckDemo(v, 'withdraw', action));
    expect(cleared.revision, v.revision + 1);
    expect(cleared.statement, isNull);
    expect(cleared.links, isEmpty);
    expect(cleared.markFor(cleared.rows.single)!.status, 'ok');
    expect(evaluateVendorCheck(cleared).vendorCents, isNull);
    expect(() => finish(cleared), throwsFormatException);
    expect(finish(cleared, allSeen: true).done, isTrue);
  });

  test('原單版本變動只重查受影響的紙本及手動配對', () {
    final v = mark(mark(check([book('a', null), book('b', null)]), 'a', 'ok'), 'b', 'ok');
    final changed = [book('a', null, 12345, 1, 'v2'), book('b', null)];
    VendorCheck update(VendorCheck value) => VendorCheck.fromJson({
      ...value.toJson(), 'rows': [for (final b in changed) b.toJson()], 'snapshot': 'new',
    }, month: month);
    expect(evaluateVendorCheck(update(v)).pending.single.book!.id, 'a');
    final d = applyVendorCheckDemo(v, 'import', bill([line(2, ''), line(3, '')]).toJson());
    final both = link(link(d, 'a', 2), 'b', 3);
    final newVersion = update(both);
    expect(newVersion.linkFor(changed.first), isNull);
    expect(evaluateVendorCheck(newVersion).matched.single.book!.id, 'b');
    expect(evaluateVendorCheck(newVersion).canFinish, isFalse);
  });

  test('無進貨、鎖帳、已重複讀入同一筆或資料不完整，不能結案', () {
    expect(() => finish(check([]), allSeen: true), throwsFormatException);
    final v = check([book('a', 'A')], [line(2, 'A')]);
    final locked = VendorCheck.fromJson({...v.toJson(), 'locked': true}, month: month);
    expect(evaluateVendorCheck(locked).ready, isFalse);
    expect(() => finish(locked), throwsFormatException);
    expect(() => VendorCheck.fromJson({
      ...v.toJson(), 'rows': [{...v.rows.single.toJson(), 'vendor': '其他廠商'}],
    }, month: month), throwsFormatException);
    expect(() => check([book('a', 'A'), book('a', 'B')]), throwsFormatException);
    expect(() => bill([line(2, 'A'), line(2, 'A')]), throwsFormatException);
    expect(() => bill([line(1, 'A')]), throwsFormatException);
    expect(() => bill([line(1048577, 'A')]), throwsFormatException);
    expect(() => VendorCheckLine.fromJson({...line(2, 'A').toJson(), 'date': '2026-11-31'}), throwsFormatException);
    expect(() => VendorCheckLine.fromJson({...line(2, 'A').toJson(), 'cents': 12.2}), throwsFormatException);
    expect(() => evaluateVendorCheck(check([book('a', 'A', 9007199254740991), book('b', 'B', 1)])),
        throwsFormatException);
  });

  test('重號、缺號及退貨混排，每筆雙方明細恰好出現一次', () {
    final rng = Random(20261219);
    String number() => ['', '待補-5', 'a', 'A', '001', '1', 'B'][rng.nextInt(7)];
    for (var run = 0; run < 100; run++) {
      final rows = List.generate(15, (i) => book('b$i', number(), rng.nextInt(3) - 1, rng.nextInt(2) + 1));
      final lines = List.generate(20, (i) => line(i + 2, number(), rng.nextInt(3) - 1, rng.nextInt(2) + 1));
      final result = evaluateVendorCheck(check(rows, lines));
      final all = [...result.matched, ...result.issues];
      expect(all.where((e) => e.book != null).map((e) => e.book!.id), unorderedEquals(rows.map((e) => e.id)));
      expect(all.where((e) => e.line != null).map((e) => e.line!.row), unorderedEquals(lines.map((e) => e.row)));
      for (final hit in result.matched) {
        expect(hit.book!.normalized, isNotEmpty);
        expect(hit.book!.normalized, hit.line!.normalized);
        expect(hit.book!.day, hit.line!.date);
        expect(hit.book!.cents, hit.line!.cents);
        expect(rows.where((e) => e.normalized == hit.book!.normalized), hasLength(1));
        expect(lines.where((e) => e.normalized == hit.line!.normalized), hasLength(1));
      }
    }
  });
}
