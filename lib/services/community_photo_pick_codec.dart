import 'dart:typed_data';

const _bad = FormatException('無法讀取照片，請改用 JPG、PNG 或 WebP。');
const communityPhotoMaxBytes = 384 * 1024;

bool _marker(Uint8List bytes, int at, String name) {
  if (bytes.length < at + name.length) return false;
  for (int i = 0; i < name.length; i++) {
    if (bytes[at + i] != name.codeUnitAt(i)) return false;
  }
  return true;
}

/// 只收瀏覽器可解碼的點陣圖。先讀標頭限制像素，避免直接展開異常大的相片。
/// 不信任檔名或 MIME，尤其不能把 SVG 或網址當作圖片載入。
void validateCommunityPhoto(Uint8List bytes) {
  if (bytes.length < 24) throw _bad;
  final data = ByteData.sublistView(bytes);
  void check(int width, int height) {
    if (width < 1 || height < 1) throw _bad;
    if (width > 16384 || height > 16384 || width * height > 50000000) {
      throw const FormatException('照片尺寸太大，請先縮小至 5,000 萬像素以下。');
    }
  }

  if (data.getUint32(0) == 0x89504e47 && data.getUint32(4) == 0x0d0a1a0a && _marker(bytes, 12, 'IHDR')) {
    check(data.getUint32(16), data.getUint32(20));
    return;
  }
  if (bytes.length >= 30 && _marker(bytes, 0, 'RIFF') && _marker(bytes, 8, 'WEBP')) {
    if (_marker(bytes, 12, 'VP8 ')) {
      check(data.getUint16(26, Endian.little) & 0x3fff, data.getUint16(28, Endian.little) & 0x3fff);
      return;
    }
    if (_marker(bytes, 12, 'VP8L')) {
      final bits = data.getUint32(21, Endian.little);
      check((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1);
      return;
    }
    if (_marker(bytes, 12, 'VP8X')) {
      if (bytes[20] & 2 != 0) throw const FormatException('請選擇靜態照片。');
      int dimension(int at) => 1 + bytes[at] + 256 * bytes[at + 1] + 65536 * bytes[at + 2];
      check(dimension(24), dimension(27));
      return;
    }
  }
  if (data.getUint16(0) == 0xffd8) {
    int i = 2;
    while (i + 9 <= bytes.length && bytes[i] == 0xff) {
      if (bytes[i + 1] == 0xff) {
        i++;
        continue;
      }
      final marker = bytes[i + 1];
      final length = data.getUint16(i + 2);
      if (length < 2 || i + length + 2 > bytes.length || marker == 0xda) break;
      if (marker == 0xc0 || marker == 0xc1 || marker == 0xc2) {
        if (length < 8) throw _bad;
        check(data.getUint16(i + 7), data.getUint16(i + 5));
        return;
      }
      i += length + 2;
    }
  }
  throw _bad;
}

/// 僅處理 canvas 已重繪的 JPEG。再去除瀏覽器可能寫入的註解及 APP 資訊。
Uint8List cleanCommunityJpeg(Uint8List bytes) {
  if (bytes.length < 12 || bytes[0] != 0xff || bytes[1] != 0xd8 || bytes[bytes.length - 2] != 0xff || bytes.last != 0xd9) {
    throw _bad;
  }
  final out = BytesBuilder(copy: false)..add(Uint8List.sublistView(bytes, 0, 2));
  final data = ByteData.sublistView(bytes);
  int i = 2;
  while (i + 4 <= bytes.length && bytes[i] == 0xff) {
    final marker = bytes[i + 1];
    final length = data.getUint16(i + 2);
    final end = i + 2 + length;
    if (length < 2 || end > bytes.length) throw _bad;
    if (marker == 0xda) {
      out.add(Uint8List.sublistView(bytes, i));
      return out.takeBytes();
    }
    if (marker != 0xfe && (marker < 0xe0 || marker > 0xef)) {
      out.add(Uint8List.sublistView(bytes, i, end));
    }
    i = end;
  }
  throw _bad;
}
