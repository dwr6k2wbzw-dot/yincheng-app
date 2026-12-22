// 公版：客人訂位網址要放到哪裡（操作驗收 2026-12-22）。
// 原本只給一個網址，沒說放哪裡；訂位頁上面卻會分「網路訂位來源」。這裡每個地方各給一個網址（多帶 ?ref=…），
// 放上去之後就分得出客人從哪裡來；最下面是 QR，可以存成圖片印在店裡、名片上。
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../data/repository.dart' show friendlyError;
import '../data/reservation_models.dart';
import '../services/open_external.dart';
import '../services/pl_export.dart' as pl;
import '../theme.dart';
import 'common.dart';
import 'copy_button.dart';

/// 訂位網址常放的地方。[ref] 是訂位頁認得的來源代號（跟 `Reservation.refLabel`、訂位頁的 YC_REF_KNOWN 同一組）
const bookingPlaces =
    <({String ref, String name, String where, IconData icon})>[
  (
    ref: 'google',
    name: 'Google 商家',
    where: '商家檔案的訂位連結',
    icon: Icons.place_outlined
  ),
  (
    ref: 'ig',
    name: 'Instagram',
    where: '個人檔案的連結',
    icon: Icons.photo_camera_outlined
  ),
  (
    ref: 'line',
    name: 'LINE 官方帳號',
    where: '圖文選單、加好友的歡迎訊息',
    icon: Icons.chat_bubble_outline
  ),
  (
    ref: 'fb',
    name: 'Facebook',
    where: '粉絲專頁的按鈕',
    icon: Icons.thumb_up_outlined
  ),
];

/// 帶來源的訂位網址；[ref] 給 null＝不帶來源
String bookingUrlFor(String slug, [String? ref]) {
  final url = reservationPageUrl(slug);
  if (ref == null) return url;
  return '$url${url.contains('?') ? '&' : '?'}ref=$ref';
}

Future<void> showBookingLinkSheet(BuildContext context, String slug) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (c) => _BookingLinkSheet(slug: slug),
    );

class _BookingLinkSheet extends StatelessWidget {
  const _BookingLinkSheet({required this.slug});
  final String slug;

  Future<void> _saveQr(BuildContext context) async {
    try {
      final png = await QrPainter(
              data: bookingUrlFor(slug, 'qr'),
              version: QrVersions.auto,
              gapless: true,
              color: Colors.black,
              emptyColor: Colors.white)
          .toImageData(900);
      if (png == null) throw Exception('QR 做不出來，請再試一次');
      final r =
          await pl.saveFile(png.buffer.asUint8List(), '訂位QR.png', 'image/png');
      if (context.mounted && r == 'downloaded')
        showMessage(context, '已下載「訂位QR.png」');
    } catch (e) {
      if (context.mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = bookingUrlFor(slug);
    final muted =
        TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SheetTitle('客人訂位頁'),
        const SizedBox(height: 8),
        SelectableText(url, style: TextStyle(color: AppColors.primary)),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
              child: CopyButton(
                  key: const Key('book-copy'),
                  text: url,
                  label: '複製網址',
                  filled: true)),
          const SizedBox(width: 12),
          Expanded(
            child: OutlinedButton.icon(
              key: const Key('book-open'),
              onPressed: () => openExternal(url),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('打開看看'),
            ),
          ),
        ]),
        const SizedBox(height: 24),
        const Text('放到這些地方', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text('每個地方用自己的網址，就看得出客人從哪裡訂的。', style: muted),
        const SizedBox(height: 4),
        for (final (i, p) in bookingPlaces.indexed) ...[
          if (i > 0) Divider(height: 1, color: AppColors.line),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              Icon(p.icon, size: 22, color: AppColors.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.name),
                      Text(p.where, style: muted),
                    ]),
              ),
              CopyButton(
                  key: Key('book-copy-${p.ref}'),
                  text: bookingUrlFor(slug, p.ref),
                  label: '複製'),
            ]),
          ),
        ],
        const SizedBox(height: 16),
        const Text('店裡放 QR', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text('印在門口、名片或菜單上，客人掃了就能訂位。', style: muted),
        const SizedBox(height: 12),
        Row(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.all(8),
              child: QrImageView(
                  data: bookingUrlFor(slug, 'qr'),
                  size: 116,
                  padding: EdgeInsets.zero,
                  backgroundColor: Colors.white),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: OutlinedButton.icon(
              key: const Key('book-qr-save'),
              onPressed: () => _saveQr(context),
              icon: const Icon(Icons.download_outlined, size: 18),
              label: const Text('存成圖片'),
            ),
          ),
        ]),
      ]),
    );
  }
}
