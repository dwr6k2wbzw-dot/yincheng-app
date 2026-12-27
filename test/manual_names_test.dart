// 小燈的說明書、App 裡的說明寫到的按鈕和頁面名稱，畫面上真的有（測試報告 2026-12-23 F-02：說明書 8 個地方是舊的，
// 會教店家按已經搬走的按鈕）。改了畫面上的字，這裡會擋下來：
//   * 小燈的說明書在另一個 repo（ops supabase/functions/assistant/knowledge.ts）：改好它，再跑 tool/manual_names.py 更新名單
//   * App 的說明在 lib/data/help_topics.dart
@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/help_topics.dart';

/// 不是畫面上的字：舊名字、舉例、信的主旨、資料庫寫的通知
const _notOnScreen = {
  '掌櫃', '小掌櫃', '好店', '好店成員', '3/4', // 改名、舉例
  '更改人數申請（待店家確認）', '已改為 n 位', '無法更改人數，維持 n 位', // 信的主旨（ops 的雲端程式）
  '今天不開放，還有 N 組訂位', // 資料庫寫的通知
  '訂位座位保留 N 分鐘，晚到請先來電；超過時間店家會跟您確認', // 信上的意思，不是原句
  'App 用我的金鑰', // 說明書寫「沒有這個」
  // App 說明裡舉的例子、客人會問的話
  '本店 12 月客單價怎麼算', '飲品成本率怎麼算', '為什麼畫面會這樣', '功能', '問題', '09:15 取', '請直接聯絡店家',
};

/// 會照店裡的資料變的字：程式裡是拼出來的，只比固定的那一段
const _composed = {
  '離線 1 號': '離線 ',
  '這家的品項不放進進貨單價表': '這家的品項不放進進貨報價', // 掌燈換字
  '收 100': r'收 $v',
  '收 100／500／1000': r'收 $v',
  '昨天還沒完成 N 張': '還沒完成',
  '取消通知信沒寄出去': '通知信沒寄出去，請打電話',
  '更改通知信沒寄出去': '通知信沒寄出去，請打電話',
  '取消這幾組，寄信通知': '，寄信通知',
  '複製網址，打開 Claude': '複製網址，打開 ',
  '有客數 N/M 天': '有客數 ',
  '過了半夜・○月○日凌晨': '過了半夜・',
  '一般收款、算刷卡手續費、外送平台（填抽成 %）': '算刷卡手續費',
};

String _clean(String s) => s.replaceAll('\u2060', '').replaceAll(r'\u2060', '');

/// 程式裡的字（註解不算：畫面改了，註解常常還留著舊名字）
String _source() {
  final out = StringBuffer();
  for (final dir in ['lib', 'tool/book', 'tool/order', 'tool/call']) {
    if (!Directory(dir).existsSync()) continue;
    for (final f in Directory(dir).listSync(recursive: true).whereType<File>()) {
      if (!RegExp(r'\.(dart|html|js)$').hasMatch(f.path) || f.path.endsWith('help_topics.dart')) continue;
      for (final line in f.readAsLinesSync()) {
        if (!line.trimLeft().startsWith('//')) out.writeln(line);
      }
    }
  }
  return _clean(out.toString());
}

/// 「建立 ○ 月薪資」「收現 $X」這種有會變的字：中間那幾個字不比；「上個月／下個月」「餐點、分類、選項」拆開一個一個找
bool _found(String name, String src) {
  final n = _clean(name);
  if (src.contains(_composed[n] ?? n)) return true;
  final parts = n
      .split(RegExp(r'[／・、，；：（）〔〕]|○+|\$X|\bN\b|\bn\b|\bX\b|\bY\b|…|』|『'))
      .map((p) => p.trim())
      .where((p) => p.length >= 2)
      .toList();
  return parts.isNotEmpty && parts.every(src.contains);
}

void main() {
  final src = _source();
  final titles = {for (final g in helpGuides) g.title, for (final f in helpFaq) f.$1};

  test('小燈說明書寫的按鈕、頁面，App 裡都找得到', () {
    final names = File('test/fixtures/manual_names.txt').readAsLinesSync().where((l) => l.isNotEmpty).toList();
    expect(names.length, greaterThan(250), reason: '名單是空的？重跑 tool/manual_names.py');
    final gone = [for (final n in names) if (!_notOnScreen.contains(n) && !titles.contains(n) && !_found(n, src)) n];
    expect(gone, isEmpty, reason: '畫面上沒有這些字了。改 ops 的 knowledge.ts，再跑 tool/manual_names.py：$gone');
  });

  test('App 的說明寫的按鈕、頁面，畫面上都找得到', () {
    final text = [
      for (final g in helpGuides) ...[g.summary, for (final (a, b) in g.steps) '$a\n$b'],
      for (final (_, a) in helpFaq) a,
    ].join('\n');
    final names = {
      for (final m in RegExp('「([^「」\n]{1,60})」').allMatches(text))
        for (final p in m[1]!.split(RegExp(r'\s*→\s*'))) p.trim(),
    };
    final gone = [for (final n in names) if (!_notOnScreen.contains(n) && !titles.contains(n) && !_found(n, src)) n];
    expect(gone, isEmpty, reason: '畫面上沒有這些字了，改 lib/data/help_topics.dart：$gone');
  });
}
