/// 換日時間 [cutoff]（0 點起的分鐘）會不會把營業中、上班中的時間切成兩天
/// （測試報告 A-16：換日 2 點、打烊 3 點，直接存好沒提醒）。[ranges]：營業時間、每個班的時段（「18:00-03:00」）。
/// 打烊、下班比換日晚＝之後收的錢、打的卡算隔天；開門、上班比換日早＝換日前的算前一天。沒有切到回 null
String? cutoffSplits(int cutoff, Iterable<String> ranges) {
  int? late, early; // 最晚收工、最早開始（換日落在中間才算）
  for (final s in ranges) {
    final p = RegExp(r'^(\d{1,2}):(\d{2})-(\d{1,2}):(\d{2})$').firstMatch(s);
    if (p == null) continue;
    final o = int.parse(p[1]!) * 60 + int.parse(p[2]!), c = int.parse(p[3]!) * 60 + int.parse(p[4]!);
    if (c == o) continue; // 24 小時營業：幾點換日都會切到，不用問
    final overnight = c < o;
    if (overnight && c > cutoff && o >= cutoff && (late == null || c > late)) late = c;
    if (o < cutoff && (overnight || c > cutoff) && (early == null || o < early)) early = o;
  }
  String t(int m) => '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}';
  if (late != null) return '你們最晚到凌晨 ${t(late)} 才收工。換日設在 ${t(cutoff)}，${t(cutoff)} 之後收的錢、打的卡會算到隔天。';
  if (early != null) return '你們最早 ${t(early)} 就開始。換日設在 ${t(cutoff)}，${t(cutoff)} 以前收的錢、打的卡會算到前一天。';
  return null;
}
