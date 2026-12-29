// 選照片、選檔案沒讀到，網頁那一段丟回來的錯誤：畫面上一律是中文（掛在 later_screen_test.dart 一起跑）
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/services/file_pick.dart';
import 'package:yincheng_ops/services/slip_scan.dart';

@JS('Promise.reject')
external JSPromise<JSAny?> _reject(JSAny? why);
@JS('Promise.resolve')
external JSPromise<JSAny?> _resolve(JSAny? value);
@JS('Error')
extension type _Error._(JSObject _) implements JSObject {
  external _Error(String message);
}
@JS('DOMException')
extension type _DomException._(JSObject _) implements JSObject {
  external _DomException(String message, String name);
}

void main() {
  void picker(JSPromise<JSAny?> Function() answer) {
    globalContext['ycPickImage'] = ((JSAny? _) => answer()).toJS;
    globalContext['ycPickFile'] = ((JSAny? _, JSAny? __) => answer()).toJS;
  }

  Future<String> said(Future<Object?> Function() pick) => pick().then((_) => '沒有錯', onError: (Object e) => friendlyError(e));

  test('網頁給的中文原因照寫', () async {
    picker(() => _reject(_Error('檔案太大了（最多 5MB）')));
    expect(await said(() => pickFile('*')), '檔案太大了（最多 5MB）');
    expect(await said(pickSlipImage), '檔案太大了（最多 5MB）');
  });

  test('瀏覽器自己的英文錯誤換成中文', () async {
    picker(() => _reject(_DomException('The I/O read operation failed.', 'NotReadableError')));
    expect(await said(() => pickFile('*')), '檔案讀取失敗，請再選一次');
    expect(await said(pickSlipImage), '照片讀取失敗，請再選一次');
  });

  test('取消、選好了照舊', () async {
    picker(() => _resolve(null));
    expect(await pickFile('*'), null);
    expect(await pickSlipImage(), null);
    picker(() => _resolve('{"name":"a.txt","data":"data:text/plain;base64,YQ=="}'.toJS));
    expect((await pickFile('*'))?.name, 'a.txt');
    expect(await pickSlipImage(), startsWith('{'));
  });
}
