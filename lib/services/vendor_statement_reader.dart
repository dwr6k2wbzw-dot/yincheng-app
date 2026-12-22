import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException, Supabase;

import '../config.dart';
import '../data/vendor_check.dart';
import '../data/vendor_check_service.dart';
import 'file_pick.dart';

typedef StatementReader = Future<Map<String, dynamic>> Function(PickedFile file);
typedef StatementInvoke = Future<Object?> Function(Map<String, dynamic> body);

const _failed = '這次沒有取得完整的辨識結果。請確認連線後重試，或改用紙本核對。';

String? _mime(PickedFile file) {
  final b = file.bytes;
  if (b.length < 12) return null;
  final ext = file.name.toLowerCase().split('.').last;
  String at(int start, int length) => String.fromCharCodes(b, start, start + length);
  if (ext == 'pdf' && at(0, 5) == '%PDF-') return 'application/pdf';
  if ((ext == 'jpg' || ext == 'jpeg') && b[0] == 255 && b[1] == 216 && b[2] == 255) return 'image/jpeg';
  if (ext == 'png' && at(0, 8) == '\x89PNG\r\n\x1a\n') return 'image/png';
  if (ext == 'webp' && at(0, 4) == 'RIFF' && at(8, 4) == 'WEBP') return 'image/webp';
  return null;
}

Future<Object?> _invoke(Map<String, dynamic> body) async =>
    (await Supabase.instance.client.functions.invoke('slip-read', body: body)).data;

String _reason(Object? details) {
  final error = details is Map ? details['error'] : null;
  if (error is String && error.length <= 140 &&
      RegExp(r'^[\u4e00-\u9fffA-Za-z0-9 ，。；：、（）／，～〜「」\-]+$').hasMatch(error) &&
      RegExp(r'[\u4e00-\u9fff]').hasMatch(error)) {
    return error;
  }
  return _failed;
}

/// 由覆核頁的單次同意按鈕觸發。只傳選定的一份帳單，不傳原進貨清單、檔名或照片網址。
StatementReader vendorStatementReader(VendorCheckService service, VendorCheck check, {
  required bool Function() canContinue,
  StatementInvoke? invoke,
}) {
  final user = service.repo.currentUserId;
  void verify() {
    if (AppConfig.demo || service.repo is VendorCheckDemoSource) {
      throw const FormatException('示範店不會上傳帳單，請改用試算表，或自己填請款金額。');
    }
    if (!canContinue() || user == null || service.repo.currentUserId != user ||
        !canCheckVendors(service.membership) || check.done || check.locked || check.month != service.month) {
      throw const FormatException('店別、帳期或權限有異動，請重新開啟這一頁。');
    }
  }
  return (file) async {
    verify();
    if (file.bytes.length > 4 * 1024 * 1024) throw const FormatException('檔案過大，請選擇 4 MB 以內的帳單。');
    final mime = _mime(file);
    if (mime == null) throw const FormatException('檔案內容和格式不符，請選擇 PDF、JPG、PNG 或 WebP。');
    final Object? response;
    try {
      response = await (invoke ?? _invoke)({
        'mode': 'vendor_statement',
        'consent': true,
        'store_id': service.membership.storeId,
        'vendor': check.vendor,
        'month': service.month.toIso8601String().substring(0, 10),
        'mime': mime,
        'file': base64Encode(file.bytes),
      }).timeout(const Duration(seconds: 100));
    } on FunctionException catch (e) {
      throw FormatException(_reason(e.details));
    } catch (_) {
      throw const FormatException(_failed);
    }
    verify();
    if (response is! Map || response['ok'] != true) throw FormatException(_reason(response));
    final mode = response['mode'];
    if (mime == 'application/pdf' ? mode != 'scan' && mode != 'text' : mode != 'image') {
      throw const FormatException(_failed);
    }
    return Map<String, dynamic>.from(response);
  };
}
