// 印今晚的訂位表（第 6 批 B-29）：時間、桌號、姓名、人數、電話末三碼、過敏和熟客標籤、備註、打勾格；下面留幾列空白給現場加的。
// 另開一頁用這台裝置自己的列印（跟杯貼同一種做法）。電話預設只印末三碼，上面可以改成全部，記在這台。
import 'dart:convert';

import 'biz_time.dart' show bizMinute;
import 'reservation_models.dart';
import 'store_hours.dart' show weekdayName;

/// 表上最後留幾列空白
const sheetBlankRows = 6;

/// 要印的訂位：還有效的、不是現場客，照店裡的一天排（過半夜的排最後）
List<Reservation> sheetReservations(List<Reservation> list) => [for (final r in list) if (r.active && !r.walkIn) r]
  ..sort((a, b) {
    final t = bizMinute(minutesOf(a.time)).compareTo(bizMinute(minutesOf(b.time)));
    return t != 0 ? t : a.createdAt.compareTo(b.createdAt);
  });

/// 末三碼「…678」；沒留電話、不到三個數字的回空字串
String sheetPhoneTail(String phone) {
  final (d, _) = phoneParts(phone); // 分機不算在末三碼
  return d.length < 3 ? '' : '…${d.substring(d.length - 3)}';
}

/// [fullPhone]＝false（前台公用帳號）：整支電話不放進去，也不能改成印全部
String reservationSheetHtml({
  required String storeName,
  required DateTime day,
  required List<Reservation> list,
  required List<ReservationTable> tables,
  Map<String, GuestStats> guests = const {},
  bool fullPhone = true,
  required DateTime printedAt,
}) {
  String e(String s) => const HtmlEscape().convert(s);
  String two(int n) => n.toString().padLeft(2, '0');
  final rows = sheetReservations(list);
  final guestsN = rows.fold<int>(0, (t, r) => t + r.party);
  final title = '${day.month}/${day.day}（${weekdayName(day.weekday).substring(1)}）訂位表';
  final names = {for (final t in tables) t.id: t.name};
  final body = StringBuffer();
  String? last;
  for (final r in rows) {
    final g = guests[phoneDigitsOf(r.phone)];
    final tags = [...?g?.profile?.tags, if ((g?.profile?.note ?? '').isNotEmpty) g!.profile!.note!];
    final note = [
      if ((r.note ?? '').isNotEmpty) r.note!,
      if (r.partyPending) '客人想改 ${r.requestedParty} 位，還沒回',
      if (r.lang == 'en') '英文客人',
      if (r.lang == 'ja') '日文客人',
    ].join('・');
    final seat = r.tableIds.map((id) => names[id]).whereType<String>().join('、');
    final late = afterMidnightTag(day, r.time);
    body.write('<tr${r.time == last ? '' : ' class="t"'}><td class="time">${e(r.time)}${late == null ? '' : '<small>${e(late)}</small>'}</td>'
        '<td class="seat">${e(seat)}</td><td class="name">${e(r.name)}</td><td class="n">${r.party}</td>'
        '<td class="tel"><span class="pt">${e(sheetPhoneTail(r.phone))}</span>${fullPhone ? '<span class="pf">${e(phoneLabel(r.phone))}</span>' : ''}</td>'
        '<td class="tag">${[for (final t in tags) isFoodAlert(t) ? '<b class="al">${e(t)}</b>' : e(t)].join('・')}</td>'
        '<td class="note">${note.contains('過敏') ? '<b>${e(note)}</b>' : e(note)}</td><td class="ck">${r.status == 'arrived' ? '已到' : '<i></i>'}</td></tr>');
    last = r.time;
  }
  for (var i = 0; i < sheetBlankRows; i++) {
    body.write('<tr class="b"><td></td><td></td><td></td><td></td><td></td><td></td><td></td><td class="ck"><i></i></td></tr>');
  }
  return '<!doctype html><html lang="zh-Hant"><head><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width, initial-scale=1"><title>${e(storeName)} $title</title>'
      '<style>body{margin:0;background:#eee;color:#000;font-family:system-ui,"PingFang TC","Noto Sans TC",sans-serif}'
      '.bar{display:flex;flex-wrap:wrap;gap:12px;align-items:center;padding:12px 16px;background:#fff;border-bottom:1px solid #ccc;font-size:16px}'
      '.bar select,.bar button{font:inherit;min-height:44px;padding:0 14px}'
      '.wrap{overflow-x:auto}.sheet{box-sizing:border-box;min-width:680px;max-width:210mm;margin:16px auto;padding:10mm;background:#fff}'
      'h1{margin:0;font-size:18pt;line-height:1.3}.sum{margin:2pt 0 10pt;font-size:11pt}'
      'table{width:100%;border-collapse:collapse;font-size:11.5pt;line-height:1.35}thead{display:table-header-group}'
      'th{font-size:9.5pt;font-weight:600;text-align:left;padding:4pt 5pt;border-bottom:1.5pt solid #000;white-space:nowrap}'
      'td{padding:6pt 5pt;border-bottom:.5pt solid #aaa;vertical-align:top;overflow-wrap:anywhere}tr{break-inside:avoid}tr.t td{border-top:1.5pt solid #000}'
      '.time{font-weight:700;font-size:13pt;white-space:nowrap}.time small{display:block;font-size:8.5pt;font-weight:400}'
      '.seat{font-weight:700;min-width:34pt}.name{min-width:62pt}.n{font-weight:700;font-size:13pt;text-align:right;padding-right:10pt}.tel{white-space:nowrap}'
      '.tag{width:17%}.note{width:27%}.al{border:1pt solid #000;padding:0 3pt;white-space:nowrap}.ck{white-space:nowrap;text-align:center}.ck i{display:inline-block;width:13pt;height:13pt;border:1pt solid #000}'
      '.b td{height:16pt}.foot{margin:8pt 0 0;font-size:9pt}.pf{display:none}.full .pf{display:inline}.full .pt{display:none}'
      '@page{size:A4;margin:11mm}@media print{body{background:#fff}.bar{display:none}.wrap{overflow:visible}.sheet{min-width:0;max-width:none;margin:0;padding:0}}</style></head><body>'
      '<div class="bar">${fullPhone ? '<label>電話 <select id="s"><option value="tail">只印末三碼</option><option value="full">印全部</option></select></label>' : ''}<button id="p">列印</button></div>'
      '<div class="wrap"><div class="sheet"><h1>${e(storeName)}　$title</h1>'
      '<p class="sum">${rows.length} 組・$guestsN 位　（${printedAt.month}/${printedAt.day} ${two(printedAt.hour)}:${two(printedAt.minute)} 印）</p>'
      '<table><thead><tr><th>時間</th><th>桌號</th><th>姓名</th><th>人數</th><th>電話</th><th>過敏・熟客</th><th>備註</th><th>到了</th></tr></thead><tbody>$body</tbody></table>'
      '<p class="foot">表上有客人的資料，用完請收好，不要隨手丟。</p></div></div>'
      "<script>(function(){var s=document.getElementById('s'),K='res_sheet_phone';"
      "function use(){document.body.className=s&&s.value==='full'?'full':''}"
      "try{if(s&&localStorage.getItem(K)==='full')s.value='full'}catch(e){}"
      "if(s)s.onchange=function(){use();try{localStorage.setItem(K,s.value)}catch(e){}};use();"
      "document.getElementById('p').onclick=function(){window.print()};})()</script></body></html>";
}
