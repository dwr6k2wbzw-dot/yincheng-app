// 印杯貼（內容在 data/pos_label.dart）：另開一頁，用這台裝置自己的列印。
import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/pos.dart';
import '../data/pos_label.dart';
import '../services/open_external.dart';
import '../services/pl_export.dart';
import 'common.dart';

/// 另開一頁印；開不了（被瀏覽器擋住）就存成網頁檔
Future<void> printCupLabels(BuildContext context, PosOrder o, String storeName) async {
  final html = posCupLabelHtml(o, storeName);
  if (openHtml(html)) return;
  final name = '${o.number}號杯貼.html';
  await saveFile(utf8.encode(html), name, 'text/html');
  if (context.mounted) showMessage(context, '已經存成「$name」，打開後列印');
}
