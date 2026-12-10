/// 班表公布狀態（ops 0247，實測 1210 #9，老闆 2026-12-11 選「頂部顯示狀態＋公布鈕」）。
/// 班表格子本來就是改了就看得到；「公布」是告訴大家這個月排好了（小鈴鐺＋手機通知）。
/// 自動排班公布也算（資料庫照修改紀錄找）
class ShiftMonthStatus {
  const ShiftMonthStatus({this.publishedAt, this.by = '', this.changedAfter = 0});
  final DateTime? publishedAt;
  final String by;

  /// 公布以後又手動改了幾格
  final int changedAfter;

  bool get published => publishedAt != null;

  factory ShiftMonthStatus.fromJson(Map<String, dynamic> j) => ShiftMonthStatus(
        publishedAt: j['published_at'] == null ? null : DateTime.parse(j['published_at'] as String).toLocal(),
        by: (j['by'] as String?) ?? '',
        changedAfter: (j['changed_after'] as num?)?.toInt() ?? 0,
      );
}

/// 班表頂部那一句
String shiftPublishText(ShiftMonthStatus s, int month) {
  final t = s.publishedAt;
  if (t == null) return '$month 月班表還沒公布';
  final when = '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  return '$month 月班表已公布（$when${s.by.isEmpty ? '' : '・${s.by}'}）'
      '${s.changedAfter > 0 ? '，之後改了 ${s.changedAfter} 格' : ''}';
}
