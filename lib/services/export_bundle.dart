import 'package:yincheng_ops/zg_now.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:intl/intl.dart';

/// 匯出資料頁的「全部打包下載」（修改清單 #12，2026-12-06）：每一種匯出各一個檔，放進一個 zip。
const exportZipMime = 'application/zip';

String exportZipName(String storeName, {DateTime? now}) =>
    '${storeName}_全部資料_${DateFormat('yyyyMMdd').format(now ?? zgNow())}.zip';

/// 打包說明：放了哪些、哪些沒放（沒資料或讀取失敗）、另外在哪一頁匯出
String exportZipReadme({
  required String storeName,
  required List<String> included,
  required List<String> skipped,
  required List<String> elsewhere,
  DateTime? now,
}) {
  final b = StringBuffer()
    ..writeln('$storeName 全部資料')
    ..writeln(
        '匯出時間：${DateFormat('yyyy/M/d HH:mm').format(now ?? zgNow())}')
    ..writeln()
    ..writeln('這個壓縮檔裡有：');
  for (final f in included) {
    b.writeln('・$f');
  }
  if (skipped.isNotEmpty) {
    b
      ..writeln()
      ..writeln('沒有放進來的：');
    for (final s in skipped) {
      b.writeln('・$s');
    }
  }
  if (elsewhere.isNotEmpty) {
    b
      ..writeln()
      ..writeln('要在各自那一頁匯出的：');
    for (final s in elsewhere) {
      b.writeln('・$s');
    }
  }
  return b.toString();
}

/// [files]：檔名 → 內容（照放進來的順序）。說明檔用 UTF-8 加 BOM，Windows 的記事本打開不會亂碼。
Uint8List buildExportZip(Map<String, Uint8List> files,
    {required String readme}) {
  final a = Archive();
  final text = Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(readme)]);
  a.addFile(ArchiveFile('說明.txt', text.length, text));
  files.forEach(
      (name, bytes) => a.addFile(ArchiveFile(name, bytes.length, bytes)));
  return Uint8List.fromList(ZipEncoder().encode(a)!);
}
