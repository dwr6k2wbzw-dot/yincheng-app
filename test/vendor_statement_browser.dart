// 由 payable_manual_note_test.dart 註冊。檔案內容與辨識回覆都是測試樣本，
// 只測手機審閱流程與送回對帳頁的資料，不連線、不呼叫 AI 或實際寫帳。
import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/vendor_check.dart';
import 'package:yincheng_ops/screens/vendor_statement_review.dart';
import 'package:yincheng_ops/services/file_pick.dart';
import 'package:yincheng_ops/theme.dart';

const _store = '測試店';
const _vendor = '測試食材行';
final _month = DateTime(2026, 11);

Map<String, dynamic> _scan() => {
  'ok': true,
  'mode': 'scan',
  'pages': 2,
  'page_kinds': ['details', 'details'],
  'vendor': _vendor,
  'store': _store,
  'month': '2026-11-01',
  'total': 10050,
  'count': 2,
  'complete': true,
  'warnings': <String>[],
  'lines': <Map<String, dynamic>>[
    {'page': 1, 'date': '2026-11-01', 'number': '0001', 'cents': 12075, 'uncertain': false},
    {'page': 2, 'date': '2026-11-02', 'number': '0002', 'cents': -2025, 'uncertain': false},
  ],
};

Finder _control(String name) => find.byKey(Key('statement-$name'));

Future<void> _tap(WidgetTester tester, String name) async {
  final control = _control(name);
  expect(control, findsOneWidget);
  await tester.ensureVisible(control);
  await tester.pumpAndSettle();
  await tester.tap(control);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull, reason: '操作 $name 不應溢出或丟出例外');
}

class _Review {
  _Review(this.read);

  final Future<Map<String, dynamic>> Function() read;
  final file = PickedFile('範例帳單.pdf', Uint8List.fromList('%PDF-1.5\n%%EOF'.codeUnits));
  final calls = <PickedFile>[];
  final returns = <Map<String, dynamic>?>[];

  Future<void> open(WidgetTester tester, {double width = 360, double height = 640, int? paperTotal,
      bool reuse = false, bool quick = false}) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = Size(width * 3, height * 3);
    addTearDown(tester.view.reset);
    final current = VendorCheck(
      vendor: _vendor, month: _month, snapshot: 'test-version', total: paperTotal, quickSupported: quick,
      statement: reuse ? VendorCheckStatement(
        filename: '上次帳單.pdf', fingerprint: sha256.convert(file.bytes).toString(),
        source: 'text', pages: 1, total: 12075, pageKinds: const ['details'],
        lines: [VendorCheckLine(row: 2, page: 1, date: _month, number: '0001', cents: 12075)],
      ) : null,
      rows: [
        VendorCheckRow(id: 'a', day: _month, slip: '0001', cents: 12075, stamp: 'v1'),
        VendorCheckRow(id: 'b', day: DateTime(2026, 11, 2), slip: '0002', cents: -2025, stamp: 'v2'),
      ],
    );
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(StorePalette.gold),
      home: Scaffold(body: Builder(builder: (context) => TextButton(
        onPressed: () async {
          final data = await showVendorStatementReview(
            context,
            file: file,
            storeName: _store,
            current: current,
            month: _month,
            reader: (picked) {
              calls.add(picked);
              return read();
            },
          );
          returns.add(data);
        },
        child: const Text('開啟測試帳單'),
      ))),
    ));
    await tester.tap(find.text('開啟測試帳單'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(_control('consent'), reuse ? findsNothing : findsOneWidget);
    expect(calls, isEmpty, reason: '僅選取檔案不可送出辨識');
    expect(returns, isEmpty);
  }
}

void registerVendorStatementBrowserTests() {
  group('PDF 與掃描帳單手機審閱', () {
    testWidgets('重新選取相同內容即使改過檔名，也沿用覆核結果不再送 AI', (tester) async {
      final view = _Review(() async => _scan());
      await view.open(tester, reuse: true);
      expect(find.textContaining('沒有重新上傳'), findsOneWidget);
      await tester.tap(find.text('回到對帳'));
      await tester.pumpAndSettle();
      expect(view.calls, isEmpty);
      expect(view.returns.single, isNull);
    });

    testWidgets('320×568 同意前可直接取消，全程不送檔也不回傳帳務', (tester) async {
      final view = _Review(() async => _scan());
      await view.open(tester, width: 320, height: 568);
      expect(find.textContaining(view.file.name), findsWidgets);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(view.calls, isEmpty);
      expect(view.returns, [null]);
    });

    testWidgets('讀取失敗不自行重送，按下重試才重新辨識同一份檔案', (tester) async {
      var first = true;
      final view = _Review(() async {
        if (first) {
          first = false;
          throw const FormatException('這次連線中斷');
        }
        return _scan();
      });
      await view.open(tester);
      await _tap(tester, 'consent');
      await tester.pump(const Duration(seconds: 8));
      expect(view.calls, [view.file]);
      expect(view.returns, isEmpty);
      await _tap(tester, 'retry');
      expect(view.calls, [view.file, view.file]);
      expect(view.returns, isEmpty);
      expect(tester.widget<FilledButton>(_control('review')).onPressed, isNotNull);
    });

    testWidgets('同意後離開，較晚收到的辨識結果不會再開視窗或提交', (tester) async {
      final response = Completer<Map<String, dynamic>>();
      final view = _Review(() => response.future);
      await view.open(tester);
      await tester.tap(_control('consent'));
      await tester.pump();
      expect(view.calls, [view.file]);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(view.returns, [null]);
      response.complete(_scan());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(_control('review'), findsNothing);
      expect(view.returns, [null]);
    });

    testWidgets('連按只送一次，檢視後取消不提交，確認才回傳逐頁明細與原檔指紋', (tester) async {
      final response = Completer<Map<String, dynamic>>();
      final view = _Review(() => response.future);
      await view.open(tester);
      await tester.tap(_control('consent'));
      await tester.tap(_control('consent'));
      await tester.pump();
      expect(view.calls, [view.file]);
      expect(view.returns, isEmpty);
      response.complete(_scan());
      await tester.pumpAndSettle();
      await _tap(tester, 'review');
      expect(view.returns, isEmpty);
      await _tap(tester, 'cancel');
      expect(view.returns, isEmpty);
      await _tap(tester, 'review');
      await _tap(tester, 'import');
      expect(view.calls, hasLength(1));
      final data = view.returns.single!;
      expect(data['filename'], view.file.name);
      expect(data['fingerprint'], sha256.convert(view.file.bytes).toString());
      expect(data['source'], 'scan');
      expect(data['pages'], 2);
      expect(data['total'], 10050);
      expect(data['count'], 2);
      expect(data['reviewed'], isTrue);
      expect(data['lines'], [
        {'row': 2, 'page': 1, 'date': '2026-11-01', 'number': '0001', 'cents': 12075},
        {'row': 3, 'page': 2, 'date': '2026-11-02', 'number': '0002', 'cents': -2025},
      ]);
      expect(data.containsKey('file'), isFalse);
    });

    for (final issue in {
      '明細合計相符但辨識出另一店名': {'store': '另一家測試店'},
      '明細合計相符但少了第三頁': {'pages': 3, 'page_kinds': ['details', 'details', 'details']},
      '總額與張數都吻合，仍有前期餘款警示': {'warnings': ['含上期餘款']},
      '表頭總額與明細差一分': {'total': 10051},
    }.entries) {
      testWidgets('${issue.key}，不能送出', (tester) async {
        final view = _Review(() async => {..._scan(), ...issue.value});
        await view.open(tester);
        await _tap(tester, 'consent');
        expect(view.calls, hasLength(1));
        expect(tester.widget<FilledButton>(_control('review')).onPressed, isNull);
        expect(_control('import'), findsNothing);
        expect(view.returns, isEmpty);
      });
    }

    testWidgets('封面與末頁總計不重算，同時保留明細所在的原始頁碼', (tester) async {
      const kinds = ['cover', 'details', 'details', 'summary'];
      final scan = _scan();
      scan['pages'] = kinds.length;
      scan['page_kinds'] = kinds;
      final rows = scan['lines'] as List<Map<String, dynamic>>;
      rows.first['page'] = 2;
      rows.last['page'] = 3;
      final view = _Review(() async => scan);
      await view.open(tester);
      await _tap(tester, 'consent');
      await _tap(tester, 'review');
      await _tap(tester, 'import');
      final data = view.returns.single!;
      expect(data['page_kinds'], kinds);
      expect(data['total'], 10050);
      expect((data['lines'] as List).map((r) => r['page']), [2, 3]);
    });

    testWidgets('金額讀不清不能照抄帳上數字，需對照原單補正才可送出', (tester) async {
      final scan = _scan();
      (scan['lines'] as List)[0] = {
        'page': 1, 'date': '2026-11-01', 'number': '0001', 'cents': null, 'uncertain': true,
      };
      final view = _Review(() async => scan);
      await view.open(tester, width: 390, height: 844);
      await _tap(tester, 'consent');
      expect(tester.widget<FilledButton>(_control('review')).onPressed, isNull);
      await _tap(tester, 'line-2');
      final amount = find.descendant(of: _control('amount'), matching: find.byType(EditableText));
      expect(tester.widget<EditableText>(amount).controller.text, isEmpty);
      await tester.enterText(amount, '120.75');
      await tester.pumpAndSettle();
      await _tap(tester, 'confirm-line');
      expect(view.returns, isEmpty);
      await _tap(tester, 'review');
      await _tap(tester, 'import');
      expect((view.returns.single!['lines'] as List).first['cents'], 12075);
      expect(view.calls, hasLength(1));
    });

    testWidgets('只有總額時僅帶回紙本核對值，不湊出明細或冒充逐筆相符', (tester) async {
      final view = _Review(() async => {
        ..._scan(), 'mode': 'text', 'pages': 1, 'page_kinds': ['summary'],
        'total': 21020, 'count': null, 'lines': [],
      });
      await view.open(tester);
      await _tap(tester, 'consent');
      await _tap(tester, 'review');
      expect(view.returns, isEmpty);
      await _tap(tester, 'import');
      final data = view.returns.single!;
      expect(data['paper_only'], isTrue);
      expect(data['total'], 21020);
      expect(data['count'], isNull);
      expect(data.containsKey('lines'), isFalse);
    });

    testWidgets('支援填總額時，掃描到整元仍先讓店家選擇，不自動列款', (tester) async {
      final view = _Review(() async => {
        ..._scan(), 'pages': 1, 'page_kinds': ['summary'], 'total': 21000, 'count': null, 'lines': [],
      });
      await view.open(tester, quick: true, width: 320, height: 568);
      await _tap(tester, 'consent');
      await _tap(tester, 'review');
      expect(view.returns, isEmpty);
      expect(_control('import'), findsOneWidget);
      await _tap(tester, 'quick');
      final data = view.returns.single!;
      expect(data['use_quick'], isTrue);
      expect(data['paper_only'], isTrue);
      expect(data['total'], 21000);
      expect(data.containsKey('lines'), isFalse);
      expect(view.calls, hasLength(1));
    });

    testWidgets('掃描到非整元不能截掉小數帶入應付', (tester) async {
      final view = _Review(() async => {
        ..._scan(), 'pages': 1, 'page_kinds': ['summary'], 'total': 21020, 'count': null, 'lines': [],
      });
      await view.open(tester, quick: true);
      await _tap(tester, 'consent');
      await _tap(tester, 'review');
      expect(_control('quick'), findsNothing);
      await _tap(tester, 'import');
      expect(view.returns.single!['total'], 21020);
      expect(view.returns.single!.containsKey('use_quick'), isFalse);
    });

    testWidgets('已登記紙本總額，辨識到另一總額不能直接覆蓋', (tester) async {
      final view = _Review(() async => {
        ..._scan(), 'pages': 1, 'page_kinds': ['summary'], 'total': 21020, 'count': null, 'lines': [],
      });
      await view.open(tester, paperTotal: 10050);
      await _tap(tester, 'consent');
      expect(tester.widget<FilledButton>(_control('review')).onPressed, isNull);
      expect(view.returns, isEmpty);
    });
  });
}
