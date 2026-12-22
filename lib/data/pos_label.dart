// 杯貼（老闆 2026-12-22，飲料店）：一杯一張——取餐號、第幾杯、品名大小、甜度冰塊加料、這杯是誰的。
// 另開一頁用這台裝置自己的列印：標籤機要先在這台裝好（Windows、Mac 的驅動程式，或支援 AirPrint 的機型）。
// 標籤大小在那一頁上面選，記在這台；印出來只有標籤，沒有上面那一列。
// 字太多（加很多料、有備註）時整張縮小字，不會切掉「這杯是誰的」。
import 'dart:convert';

import '../services/clock.dart';
import 'pos.dart';
import 'pos_kitchen.dart';

/// 標籤紙大小（公釐）：寬、高
const posLabelSizes = [(40, 30), (50, 30), (57, 40)];

String posCupLabelHtml(PosOrder o, String storeName) {
  String e(String s) => const HtmlEscape().convert(s);
  // 預訂的寫幾點來拿，其他寫點單時間
  final at = toTaipei(o.pickupAt ?? o.createdAt);
  String two(int n) => n.toString().padLeft(2, '0');
  final foot = '${e(storeName)}　${at.month}/${at.day} ${two(at.hour)}:${two(at.minute)}${o.pickupAt == null ? '' : ' 取'}';
  final who = e(o.guestName ?? '');
  final cells = StringBuffer();
  for (final c in posCupLabels(o)) {
    cells.write('<section class="l"><div class="top"><b class="no">${c.number}</b><span class="who">$who</span><span>${c.index}/${c.count}</span></div>'
        '<div class="name">${e(c.name)}${c.size.isEmpty ? '' : ' <i>${e(c.size)}</i>'}</div>'
        '${c.options.isEmpty ? '' : '<div class="opt">${c.options.map((x) => '<i>${e(x)}</i>').join('・')}</div>'}'
        '${(c.note ?? '').isEmpty ? '' : '<div class="note">${e(c.note!)}</div>'}'
        '<div class="foot">$foot</div></section>');
  }
  final sizes = [
    for (final (w, h) in posLabelSizes) '<option value="$w,$h">$w × $h mm</option>',
  ].join();
  return '<!doctype html><html lang="zh-Hant"><head><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width, initial-scale=1"><title>${o.number} 號杯貼</title>'
      '<style>body{margin:0;background:#eee;color:#000;font-family:system-ui,"PingFang TC","Noto Sans TC",sans-serif}'
      '.bar{display:flex;gap:12px;align-items:center;padding:12px 16px;background:#fff;border-bottom:1px solid #ccc;font-size:16px}'
      '.bar select,.bar button{font:inherit;min-height:44px;padding:0 14px}'
      '.l{box-sizing:border-box;width:var(--w);height:var(--h);margin:4mm;padding:1.5mm 2mm;background:#fff;overflow:hidden;display:flex;flex-direction:column;line-height:1.2}'
      '.l>*{flex:none}.l i{font-style:normal;white-space:nowrap}'
      '.top{display:flex;gap:1.5mm;align-items:baseline;font-size:calc(9pt*var(--k,1))}.no{font-size:calc(15pt*var(--k,1));line-height:1}'
      '.who{flex:1;min-width:0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}'
      '.name{font-size:calc(11pt*var(--k,1));font-weight:700;margin-top:.5mm}.opt{font-size:calc(10pt*var(--k,1));font-weight:700}'
      '.note{font-size:calc(9pt*var(--k,1))}.foot{margin-top:auto;font-size:calc(6.5pt*var(--k,1));white-space:nowrap;overflow:hidden}'
      '@media print{body{background:#fff}.bar{display:none}.l{margin:0;break-after:page}.l:last-of-type{break-after:auto}}</style>'
      '<style id="pg"></style></head><body>'
      '<div class="bar"><label>標籤大小 <select id="s">$sizes</select></label><button id="p">列印</button></div>$cells'
      "<script>(function(){var s=document.getElementById('s'),K='pos_label_size';"
      "function use(){var a=s.value.split(','),r=document.documentElement.style;r.setProperty('--w',a[0]+'mm');r.setProperty('--h',a[1]+'mm');"
      "document.getElementById('pg').textContent='@page{size:'+a[0]+'mm '+a[1]+'mm;margin:0}';"
      "[].forEach.call(document.querySelectorAll('.l'),function(x){var k=1;x.style.setProperty('--k',k);"
      "while(k>.5&&x.scrollHeight>x.clientHeight){k-=.05;x.style.setProperty('--k',k)}});}"
      "try{var v=localStorage.getItem(K);if(v&&[].some.call(s.options,function(o){return o.value===v}))s.value=v}catch(e){}"
      "s.onchange=function(){use();try{localStorage.setItem(K,s.value)}catch(e){}};"
      "document.getElementById('p').onclick=function(){window.print()};use();"
      'window.onload=function(){setTimeout(function(){window.print()},300)};})()</script></body></html>';
}
