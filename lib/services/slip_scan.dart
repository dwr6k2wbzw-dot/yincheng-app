import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'pick_error.dart';

/// 選照片／拍照（JS ycPickImage）；讀單據由雲端的 slip-read 做
@JS('ycPickImage')
external JSPromise<JSAny?> _ycPickImage(JSBoolean fromLibrary);

/// 選照片（或拍照）。取消時回傳 null；讀不到丟 [PickError]（中文）。回傳壓縮後的 JPEG data URL。
/// fromLibrary＝true 直接開手機相簿（不開相機），例：班表照片
Future<String?> pickSlipImage({bool fromLibrary = false}) async {
  try {
    return (await _ycPickImage(fromLibrary.toJS).toDart as JSString?)?.toDart;
  } catch (e) {
    throw PickError(e, '照片讀取失敗，請再選一次');
  }
}

Uint8List dataUrlBytes(String dataUrl) => base64Decode(dataUrl.substring(dataUrl.indexOf(',') + 1));
