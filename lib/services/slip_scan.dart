import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

/// 選照片／拍照（JS ycPickImage）；讀單據由雲端的 slip-read 做
@JS('ycPickImage')
external JSPromise<JSAny?> _ycPickImage(JSBoolean fromLibrary);

/// 選照片（或拍照）。取消時回傳 null。回傳壓縮後的 JPEG data URL。
/// fromLibrary＝true 直接開手機相簿（不開相機），例：班表照片
Future<String?> pickSlipImage({bool fromLibrary = false}) async {
  final r = await _ycPickImage(fromLibrary.toJS).toDart;
  if (r == null) return null;
  return (r as JSString).toDart;
}

Uint8List dataUrlBytes(String dataUrl) => base64Decode(dataUrl.substring(dataUrl.indexOf(',') + 1));
