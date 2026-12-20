import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'community_photo_pick_codec.dart';

/// 由點擊直接呼叫，維持手機瀏覽器要求的使用者操作上下文。
Future<List<Uint8List>> pickCommunityPhotos(int remaining, {Future<void>? cancel}) async {
  if (remaining < 1 || remaining > 3) return const [];
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = 'image/jpeg,image/png,image/webp'
    ..multiple = remaining > 1
    ..hidden = true.toJS;
  final picked = Completer<void>();
  void done(web.Event _) {
    if (!picked.isCompleted) picked.complete();
  }

  var cancelled = false;
  cancel?.then((_) {
    cancelled = true;
    if (!picked.isCompleted) picked.complete();
  });
  final finish = done.toJS;
  input.addEventListener('change', finish);
  input.addEventListener('cancel', finish);
  // 有些瀏覽器（較舊的 iOS Safari、部分 Android）按「取消」不會發 cancel 事件，
  // 畫面會一直停在「處理照片中」。選檔視窗關掉、頁面拿回焦點後等一下，還是沒有檔案就當成取消（12/20 實測）。
  Timer? focusWait;
  void regained(web.Event _) {
    focusWait?.cancel();
    focusWait = Timer(const Duration(milliseconds: 1500), () {
      final files = input.files;
      if (!picked.isCompleted && (files == null || files.length == 0)) picked.complete();
    });
  }

  final onFocus = regained.toJS;
  web.document.body!.append(input);
  try {
    input.click();
    // 等選檔視窗真的打開後才開始聽，避免點下去的那一刻就被當成取消
    Timer(const Duration(milliseconds: 600), () {
      if (!picked.isCompleted) web.window.addEventListener('focus', onFocus);
    });
    await picked.future.timeout(const Duration(minutes: 4), onTimeout: () => throw const FormatException('選取照片逾時，請再選一次。'));
    if (cancelled) return const [];
    final files = input.files;
    if (files == null || files.length == 0) return const [];
    if (files.length > remaining) {
      throw FormatException('每篇最多 3 張，這次還能再選 $remaining 張。');
    }
    final photos = <Uint8List>[];
    // 依序解碼，避免手機同時保留多張原始相片的像素。
    for (int i = 0; i < files.length; i++) {
      final file = files.item(i)!;
      if (file.size > 20 * 1024 * 1024) throw const FormatException('單張照片請選擇 20 MB 以下。');
      if (file.size == 0) throw const FormatException('照片是空的，請重新選擇。');
      final source = (await file.arrayBuffer().toDart).toDart.asUint8List();
      if (cancelled) return const [];
      validateCommunityPhoto(source);
      photos.add(await _compress(file));
      if (cancelled) return const [];
    }
    return photos;
  } finally {
    focusWait?.cancel();
    web.window.removeEventListener('focus', onFocus);
    input.removeEventListener('change', finish);
    input.removeEventListener('cancel', finish);
    input.remove();
  }
}

Future<Uint8List> _compress(web.File file) async {
  final url = web.URL.createObjectURL(file);
  final image = web.HTMLImageElement();
  final canvas = web.HTMLCanvasElement();
  try {
    image.src = url;
    await image.decode().toDart.timeout(const Duration(seconds: 25));
    final w = image.naturalWidth, h = image.naturalHeight;
    if (w <= 0 || h <= 0 || w > 16384 || h > 16384 || w * h > 50000000) {
      throw const FormatException('這張照片尺寸不適合，請縮小或換一張。');
    }
    final longest = w > h ? w : h;
    for (final limit in [1600, 1280, 960, 720]) {
      final ratio = longest > limit ? limit / longest : 1.0;
      canvas.width = (w * ratio).round().clamp(1, limit);
      canvas.height = (h * ratio).round().clamp(1, limit);
      final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D;
      ctx
        ..imageSmoothingQuality = 'high'
        ..fillStyle = '#ffffff'.toJS
        ..fillRect(0, 0, canvas.width, canvas.height)
        ..drawImage(image, 0, 0, canvas.width, canvas.height);
      for (final quality in [0.86, 0.72, 0.59]) {
        final data = canvas.toDataURL('image/jpeg', quality.toJS);
        const prefix = 'data:image/jpeg;base64,';
        if (!data.startsWith(prefix)) throw const FormatException('此瀏覽器無法轉換照片，請換一個瀏覽器重試。');
        if (data.length - prefix.length > communityPhotoMaxBytes * 4 ~/ 3) continue;
        final jpeg = cleanCommunityJpeg(base64Decode(data.substring(prefix.length)));
        if (jpeg.length <= communityPhotoMaxBytes) return jpeg;
      }
    }
    throw const FormatException('壓縮後仍超過 384 KB，請先縮小照片。');
  } finally {
    web.URL.revokeObjectURL(url);
    image.removeAttribute('src');
    canvas.width = canvas.height = 0;
  }
}
