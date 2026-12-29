// 連不上網路時，畫面一律寫中文，不要把瀏覽器給的英文和網址直接給人看（老闆 2026-12-29）
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/services/pick_error.dart';

void main() {
  const uri = 'uri=https://example.supabase.co/rest/v1/reservation_settings?select=%2A';
  for (final (who, text) in [
    ('Safari', 'ClientException: Load failed, $uri'),
    ('Chrome', 'ClientException: Failed to fetch, $uri'),
    ('Firefox', 'ClientException: NetworkError when attempting to fetch resource., $uri'),
    ('登入、換新的登入憑證', 'AuthRetryableFetchException(message: ClientException: Failed to fetch, $uri, statusCode: null)'),
    ('一次讀好幾樣', 'ParallelWaitError(4 errors): ClientException: Load failed, $uri'),
  ]) {
    test('$who：連不上寫中文', () => expect(friendlyError(Exception(text)), noNetworkText));
  }

  test('等太久沒回應也算連不上', () async {
    final e = await Completer<void>().future.timeout(const Duration(milliseconds: 1)).then<Object?>((_) => null, onError: (Object e) => e);
    expect(friendlyError(e!), noNetworkText);
  });

  test('一次讀好幾樣、真的一起失敗的樣子', () async {
    Future<int> fail() async => throw Exception('ClientException: Load failed, $uri');
    final e = await (fail(), fail()).wait.then<Object?>((_) => null, onError: (Object e) => e);
    expect(e, isA<ParallelWaitError<Object?, Object?>>());
    expect(friendlyError(e!), noNetworkText);
  });

  test('晚一點才載入的畫面沒下載到，也寫連不上', () {
    expect(friendlyError(DeferredLoadException('Loading main.dart.js_4.part.js failed')), noNetworkText);
  });

  test('資料庫擋下來的照舊寫原因', () {
    expect(friendlyError(Exception('PostgrestException(message: PAYROLL_STALE：薪資剛剛被改過, code: 40001)')), '薪資剛剛被改過');
    expect(friendlyError(Exception('PostgrestException(message: new row violates row-level security policy, code: 42501)')), '沒有權限執行這個動作。');
    for (final what in ['table daily_revenue', 'function payroll_month', 'schema app']) {
      expect(friendlyError(Exception('PostgrestException(message: permission denied for $what, code: 42501, details: null, hint: null)')),
          '沒有權限執行這個動作。');
    }
  });

  test('選照片、選檔案讀不到：中文原因照寫，瀏覽器的英文換成一句中文', () {
    String text(String e) => friendlyError(PickError(e, '照片讀取失敗，請再選一次'));
    expect(text('Error: 檔案太大了（最多 5MB）'), '檔案太大了（最多 5MB）');
    expect(text('Error: 照片讀取失敗（手機記憶體不足，請重拍或從相簿選）'), '照片讀取失敗（手機記憶體不足，請重拍或從相簿選）');
    for (final e in [
      'NotReadableError: The I/O read operation failed.',
      'TypeError: Load failed',
      'EncodingError: The source image cannot be decoded.',
      '[object Object]',
    ]) {
      expect(text(e), '照片讀取失敗，請再選一次', reason: e);
    }
  });
}
