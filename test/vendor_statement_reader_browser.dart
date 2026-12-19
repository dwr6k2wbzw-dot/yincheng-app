import 'dart:convert';
import 'dart:typed_data';
import 'package:yincheng_ops/services/file_pick.dart';
import 'package:yincheng_ops/services/vendor_statement_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/vendor_check.dart';
import 'package:yincheng_ops/data/vendor_check_service.dart';

class _Repo implements Repository {
  @override
  String? currentUserId = 'test-owner';
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('不應呼叫其他進貨或匯款功能');
}

Membership _member(Role role, [Map<String, bool> perms = const {}]) => Membership(
  storeId: 'test-store', storeName: '測試店', role: role, displayName: '核對人', perms: perms,
);

class _Demo extends _Repo implements VendorCheckDemoSource {}

void registerVendorStatementReaderBrowserTests() {
  final month = DateTime(2026, 11);
  final current = VendorCheck(vendor: '測試商行', month: month, snapshot: 'v1', rows: const []);
  VendorCheckService service(Repository repo, [Role role = Role.owner]) => VendorCheckService(
    membership: _member(role), month: month, repo: repo,
  );
  final pdf = PickedFile('不外傳的檔名.PDF', Uint8List.fromList('%PDF-1.4\n%%EOF'.codeUnits));

  test('只送帳單與範圍，保留原始位元組，不送檔名或進貨', () async {
    final entries = {
      'pdf': ('%PDF-1.4\n%%EOF', 'application/pdf'),
      'jpg': ('\xff\xd8\xff0123456789', 'image/jpeg'),
      'png': ('\x89PNG\r\n\x1a\n0000', 'image/png'),
      'webp': ('RIFF0000WEBP', 'image/webp'),
    };
    for (final entry in entries.entries) {
      final input = PickedFile('其他.' + entry.key, Uint8List.fromList(entry.value.$1.codeUnits));
      var calls = 0;
      final read = vendorStatementReader(service(_Repo()), current, canContinue: () => true, invoke: (body) async {
        calls++;
        expect(body, {
          'mode': 'vendor_statement', 'consent': true, 'store_id': 'test-store',
          'vendor': current.vendor, 'month': '2026-11-01', 'mime': entry.value.$2,
          'file': base64Encode(input.bytes),
        });
        return {'ok': true, 'mode': entry.key == 'pdf' ? 'scan' : 'image'};
      });
      expect((await read(input))['ok'], true);
      expect(calls, 1);
    }
  });

  test('示範店、一般員工、切店、偽副檔名或超量時不發送', () async {
    var calls = 0;
    Future<Object?> unexpected(Map<String, dynamic> _) async { calls++; return null; }
    for (final s in [service(_Demo()), service(_Repo(), Role.staff)]) {
      final read = vendorStatementReader(s, current, canContinue: () => true, invoke: unexpected);
      await expectLater(read(pdf), throwsFormatException);
    }
    var valid = true;
    final read = vendorStatementReader(service(_Repo()), current, canContinue: () => valid, invoke: unexpected);
    await expectLater(read(PickedFile('冒名.png', pdf.bytes)), throwsFormatException);
    await expectLater(read(PickedFile('太大.pdf', Uint8List(4194305)..setAll(0, pdf.bytes))), throwsFormatException);
    valid = false;
    await expectLater(read(pdf), throwsFormatException);
    expect(calls, 0);
  });

  test('辨識期間切換帳號，不顯示上個人的結果', () async {
    final repo = _Repo();
    final read = vendorStatementReader(service(repo), current, canContinue: () => true, invoke: (_) async {
      repo.currentUserId = 'next';
      return {'ok': true, 'mode': 'text'};
    });
    await expectLater(read(pdf), throwsFormatException);
  });

  test('重新開啟保留來源頁與前導零，試算表沿用列號', () {
    final data = <String, dynamic>{
      'filename': '測試.pdf', 'fingerprint': 'a' * 64, 'pages': 2, 'source': 'scan',
      'total': 1530, 'count': 1, 'reviewed': true, 'page_kinds': ['cover', 'details'],
      'lines': [{'row': 2, 'page': 2, 'date': '2026-11-01', 'number': '001', 'cents': 1530}],
    };
    final file = VendorCheckStatement.fromJson(data);
    expect(file.toJson(), data);
    expect(file.lines.single.sourceLabel, '第 2 頁・明細第 1 筆');
    expect(VendorCheckLine(row: 9, date: month, number: '001', cents: 1530).sourceLabel, '第 9 列');
  });
}
