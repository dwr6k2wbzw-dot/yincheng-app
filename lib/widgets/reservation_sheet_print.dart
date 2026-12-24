// 印訂位表（內容在 data/reservation_sheet.dart）：另開一頁，用這台裝置自己的列印。
import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/reservation_models.dart';
import '../data/reservation_sheet.dart';
import '../services/clock.dart';
import '../services/open_external.dart';
import '../services/pl_export.dart';
import 'common.dart';

/// 另開一頁印；開不了（被瀏覽器擋住）就存成網頁檔。[fullPhone]＝false：前台公用帳號，只印末三碼
Future<void> printReservationSheet(BuildContext context,
    {required String storeName,
    required DateTime day,
    required List<Reservation> list,
    required List<ReservationTable> tables,
    Map<String, GuestStats> guests = const {},
    bool fullPhone = true}) async {
  if (sheetReservations(list).isEmpty) return showMessage(context, '這天沒有訂位可以印');
  final html = reservationSheetHtml(
      storeName: storeName, day: day, list: list, tables: tables, guests: guests, fullPhone: fullPhone, printedAt: taipeiNow());
  if (openHtml(html)) return;
  final name = '$storeName ${day.month}-${day.day} 訂位表.html';
  await saveFile(utf8.encode(html), name, 'text/html');
  if (context.mounted) showMessage(context, '已經存成「$name」，打開後列印');
}
