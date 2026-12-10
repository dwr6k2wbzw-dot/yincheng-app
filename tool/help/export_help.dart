// 接到我的 AI（ops 0238）：把 App 的說明寫成 help.json（{"text": ...}），部署時放在網站上，
// 雲端程式 mcp 的 app_help 讀這一份回答「怎麼用 App」。說明（lib/data/help_topics.dart）改了，這份跟著換。
// 用法：dart run tool/help/export_help.dart <輸出檔>
import 'dart:convert';
import 'dart:io';

import 'package:yincheng_ops/data/help_topics.dart';

void main(List<String> args) {
  final text = helpForAi();
  if (text.trim().isEmpty) {
    stderr.writeln('說明是空的');
    exit(1);
  }
  File(args.single).writeAsStringSync(jsonEncode({'text': text}));
}
