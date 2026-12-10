/// 新增班別沒填代碼：自動取一個（實測 1210 #21，老闆 2026-12-11）。
/// 照上班時間：中午前 M（早）、下午 4 點前 D（午）、之後 N（晚）；撞到就加數字 M2、M3…；
/// 不用 V、O（看天數的店的記號）。時段格式不對時用 S
String autoShiftCode(Iterable<String> taken, String timeRange) {
  final used = {for (final t in taken) t.toUpperCase(), 'V', 'O'};
  final h = int.tryParse(RegExp(r'^(\d{1,2}):').firstMatch(timeRange.trim())?.group(1) ?? '');
  final base = h == null ? 'S' : (h >= 6 && h < 12 ? 'M' : (h >= 12 && h < 16 ? 'D' : 'N'));
  if (!used.contains(base)) return base;
  for (var i = 2; i < 1000; i++) {
    if (!used.contains('$base$i')) return '$base$i';
  }
  return base;
}
