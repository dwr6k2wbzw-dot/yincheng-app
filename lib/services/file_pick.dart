import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'pick_error.dart';

/// 選一個檔案（訂位搬家，ops 0148；JS ycPickFile 在 tool/patch_index.py）。取消回 null；太大、讀不到丟 [PickError]（中文）
@JS('ycPickFile')
external JSPromise<JSAny?> _ycPickFile(JSString accept, JSNumber maxMb);

class PickedFile {
  final String name;
  final Uint8List bytes;
  const PickedFile(this.name, this.bytes);
}

/// maxMb：最多幾 MB（預設 5；文件庫 20，ops 0176）
Future<PickedFile?> pickFile(String accept, {int maxMb = 5}) async {
  final JSAny? r;
  try {
    r = await _ycPickFile(accept.toJS, maxMb.toJS).toDart;
  } catch (e) {
    throw PickError(e, '檔案讀取失敗，請再選一次');
  }
  if (r == null) return null;
  final j = jsonDecode((r as JSString).toDart) as Map<String, dynamic>;
  final data = j['data'] as String;
  return PickedFile(j['name'] as String, base64Decode(data.substring(data.indexOf(',') + 1)));
}
