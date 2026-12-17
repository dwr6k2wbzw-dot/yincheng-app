/// 總覽「本月損益」月底前的提醒（實測 1210 #6，老闆 2026-12-11 選「加月中參考提示」，不攤）：
/// 月初營收、進貨才記幾天，租金、人事卻是整個月的，損益會看起來虧很多。
/// 看的是營業日的這個月、而且還沒到最後一天才回一句；看別的月份、月底那天回 null
String? midMonthNote(DateTime month, DateTime bizToday) {
  if (month.year != bizToday.year || month.month != bizToday.month) return null;
  final last = DateTime(bizToday.year, bizToday.month + 1, 0).day;
  if (bizToday.day >= last) return null;
  return '月中參考：營收、進貨算到今天（${bizToday.month}/${bizToday.day}），租金、人事是整個月的，月底才是完整損益';
}

/// 公版（老闆 2026-12-17）：同一件事拆成兩行短句。租金還沒填時不寫「租金按整月計」——
/// 上面已經寫還沒扣租金，兩句會打架（GPT 第二輪 R2-02）。不是月中回 null
List<String>? midMonthLines(DateTime month, DateTime bizToday, {required bool rentMissing}) {
  if (midMonthNote(month, bizToday) == null) return null;
  return ['營收、進貨算到 ${bizToday.month}/${bizToday.day}', rentMissing ? '人事按整月計，尚未扣除租金' : '租金、人事按整月計'];
}
