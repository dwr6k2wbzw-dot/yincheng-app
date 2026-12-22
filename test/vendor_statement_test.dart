import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/vendor_check.dart';
import 'package:yincheng_ops/data/vendor_statement.dart';
import 'package:yincheng_ops/data/vendor_ticks.dart';

final _month = DateTime(2026, 11);
const _name = '範例商行';
const _store = '測試店';
final _current = VendorCheck(
  vendor: _name, month: _month, snapshot: 'v1',
  rows: [
    VendorCheckRow(id: '1', day: _month, slip: '0001', cents: 12003, stamp: 'a'),
    VendorCheckRow(id: '2', day: _month, slip: '0002', cents: -2002, stamp: 'b'),
  ],
);

Map<String, dynamic> _line(int index, [Map<String, dynamic> fields = const {}]) => {
  'page': index, 'date': '2026-11-01', 'number': '000$index',
  'cents': index == 1 ? 12003 : -2002, 'uncertain': false, ...fields,
};

VendorStatement _read([Map<String, dynamic> fields = const {}]) => VendorStatement.fromJson({
  'ok': true, 'mode': 'scan', 'pages': 2, 'vendor': _name, 'store': _store, 'month': '2026-11-01',
  'total': 10001, 'count': 2, 'complete': true, 'warnings': <String>[],
  'lines': [_line(1), _line(2)], ...fields,
}, filename: '對帳單.pdf', fingerprint: 'a' * 64);

StatementPreview _view(VendorStatement doc, {
  VendorCheck? current, int? manualTotal, Map<int, StatementItem> edits = const {},
}) => doc.preview(current: current ?? _current, storeName: _store, period: _month,
    manualTotal: manualTotal, edits: edits);

void main() {
  test('辨識不是寫入。核對後才匯入，保留頁次、前導零、退貨及角分，不重算總額', () {
    final view = _view(_read());
    expect(view.ready, isTrue);
    expect(view.sum, 10001);
    expect(VendorBillMatch.of(view.trial!).matched, {'1', '2'});
    expect(view.total, _current.bookCents);
    expect(() => view.submit(confirmed: false), throwsFormatException);
    final data = view.submit(confirmed: true);
    expect(data['lines'], [
      {'row': 2, 'page': 1, 'date': '2026-11-01', 'number': '0001', 'cents': 12003},
      {'row': 3, 'page': 2, 'date': '2026-11-01', 'number': '0002', 'cents': -2002},
    ]);
    expect(data['reviewed'], isTrue);
    expect(data['source'], 'scan');
    final duplicate = _view(_read(), current: view.trial);
    expect(duplicate.unchanged, isTrue);
    expect(duplicate.ready, isFalse);
    expect(() => duplicate.submit(confirmed: true), throwsFormatException);
    expect(_current.statement, isNull);
  });

  test('文字 PDF 封面與頁尾總計不重算，只有明細頁產生列號', () {
    final view = _view(_read({
      'mode': 'text', 'pages': 4, 'page_kinds': ['cover', 'details', 'details', 'summary'],
      'lines': [_line(1, {'page': 2}), _line(2, {'page': 3})],
    }));
    final data = view.submit(confirmed: true);
    expect(data['source'], 'text');
    expect(data['page_kinds'], ['cover', 'details', 'details', 'summary']);
    expect((data['lines'] as List).map((l) => l['page']), [2, 3]);
  });

  test('照片不讀出總額時，不能猜測明細合計，人工照原件補填後逐分核對', () {
    final doc = _read({
      'mode': 'image', 'pages': 1, 'total': null, 'count': null, 'store': null,
      'lines': [_line(1), _line(2, {'page': 1})],
    });
    expect(_view(doc).ready, isFalse);
    expect(_view(doc, manualTotal: 10000).ready, isFalse);
    expect(_view(doc, manualTotal: 10001).submit(confirmed: true)['total'], 10001);
    expect(_view(_read({'total': 10002}), manualTotal: 10001).ready, isFalse,
        reason: '已有列印總額不得拿手填數字覆蓋');
  });

  test('不確定、日期無效或金額缺少的每一列都要獨立核對，改完重新比對', () {
    final doc = _read({
      'lines': [
        _line(1, {'uncertain': true}),
        _line(2, {'date': '2026-11-31', 'cents': null}),
      ],
    });
    final before = _view(doc);
    expect(before.sum, isNull);
    expect(before.pending.keys, [2, 3]);
    expect(() => before.submit(confirmed: true), throwsFormatException);
    final first = doc.items.first.confirm(_month, day: _month, slip: '0001', amount: 12003);
    final second = doc.items.last;
    expect(_view(doc, edits: {2: first}).pending.keys, [3]);
    expect(() => second.confirm(_month, day: DateTime(2026, 10, 31), slip: '0002', amount: -2002),
        throwsFormatException);
    final corrected = second.confirm(_month, day: _month, slip: '0002', amount: -2002);
    expect(_view(doc, edits: {2: first, 3: corrected}).ready, isTrue);
    expect(doc.items.last.date, isNull);
    expect(doc.items.last.cents, isNull);
  });

  test('重號每筆都需確認，不能自動消掉或配對。同額無號也要求逐張確認', () {
    final doc = _read({'lines': [_line(1), _line(2, {'number': '0001'})]});
    expect(_view(doc).pending.keys, [2, 3]);
    final reviewed = _view(doc, edits: {
      for (final row in doc.items)
        row.row: row.confirm(_month, day: row.date, slip: row.number, amount: row.cents!),
    });
    expect(reviewed.items, hasLength(2));
    expect(evaluateVendorCheck(reviewed.trial!).matched, isEmpty);
    final missing = _read({'lines': [_line(1, {'number': ''}), _line(2)]});
    expect(_view(missing).pending.keys, [2]);
  });

  test('拒絕跨店、跨廠商、跨月、缺頁、張數與總額錯誤、調整項目及不完整辨識', () {
    for (final fields in <Map<String, dynamic>>[
      {'vendor': '另一家'}, {'store': '另一店'}, {'month': '2025-11-01'},
      {'lines': [_line(1, {'date': '2026-10-31'}), _line(2)]},
      {'count': 3}, {'total': 10000}, {'complete': false}, {'warnings': ['上期餘額']},
      {'pages': 3}, {'pages': 3, 'page_kinds': ['details', 'details', 'cover']},
      {'page_kinds': ['cover', 'details']},
      {'pages': 3, 'lines': [_line(1), _line(2, {'page': 3})]},
      for (final number in ['上期餘款', '折讓', '運費', '預付', '小計', '本期總額', 'Total', '=SUM(A1)'])
        {'lines': [_line(1, {'number': number}), _line(2)]},
    ]) {
      final view = _view(_read(fields));
      expect(view.ready, isFalse, reason: '$fields');
      expect(() => view.submit(confirmed: true), throwsFormatException);
    }
  });

  test('只有總額時只帶進請款金額，不冒充明細、不動原有帳單', () {
    final doc = _read({'lines': [], 'count': null, 'pages': 1, 'page_kinds': ['summary']});
    final view = _view(doc);
    expect(view.sum, isNull);
    expect(view.submit(confirmed: true), {'paper_only': true, 'total': 10001});
    expect(view.trial, isNull);
    final withBill = _view(_read()).trial!;
    expect(_view(doc, current: withBill).submit(confirmed: true), {'paper_only': true, 'total': 10001});
    expect(withBill.statement!.lines, hasLength(2));
    final done = VendorCheck(vendor: _name, month: _month, snapshot: 'v', rows: _current.rows, done: true);
    expect(_view(doc, current: done).ready, isFalse, reason: '已核對的要先取消');
    final blank = _read({'pages': 1, 'lines': [], 'total': null, 'count': null});
    expect(_view(blank, manualTotal: 10001).ready, isFalse);
  });

  test('不接受有歧義的金額或換算時被截斷的資料', () {
    expect(statementEditCents('1,120.03', credit: true), -112003);
    expect(statementEditCents('0.01', credit: false), 1);
    for (final text in ['-1.00', '1.000', '1,23', '1.2.3', '1e3', '10000000000', '', '(1)']) {
      expect(() => statementEditCents(text, credit: false), throwsFormatException, reason: text);
    }
    for (final fields in <Map<String, dynamic>>[
      {'ok': false}, {'mode': 'image'}, {'mode': 'unknown'}, {'pages': 9},
      {'page_kinds': ['details']}, {'month': '2026-11-31'}, {'total': '10001'},
      {'lines': [_line(2), _line(1)]}, {'lines': [_line(1, {'page': 0})]},
      {'lines': [_line(1, {'cents': 100.01})]}, {'lines': [_line(1, {'number': 1})]},
      {'lines': [_line(1, {'uncertain': null})]}, {'lines': List.filled(151, _line(1))},
    ]) {
      expect(() => _read(fields), throwsFormatException);
    }
  });
}
