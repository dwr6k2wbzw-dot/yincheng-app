import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'common.dart' show showMessage;

/// 複製文字。手機、瀏覽器不讓網頁複製的時候回 false，不丟錯誤
/// （程式碼檢查 2026-12-25 第 8 件：原本有兩個地方照樣寫「已複製」，其他地方按了沒反應）
Future<bool> copyText(String text) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
    return true;
  } catch (_) {
    return false;
  }
}

/// 複製並說結果：複製好了說 [done]，不讓複製就把內容攤開來給人自己複製
Future<void> copyAndTell(BuildContext context, String text, String done, {GlobalKey? above}) async {
  final ok = await copyText(text);
  if (!context.mounted) return;
  ok ? showMessage(context, done, above: above) : await showCopyByHand(context, text);
}

/// 讀剪貼簿的文字（「貼上」按鈕）。手機、瀏覽器不讓網頁讀、或跳出來問的時候按了不允許：回 null，不丟錯誤
Future<String?> pasteText() async {
  try {
    return (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
  } catch (_) {
    return null;
  }
}

/// 「貼上」讀不到的時候說什麼
const pasteRefusedText = '這台裝置不讓 App 直接貼上：長按欄位，再選「貼上」';

/// 沒複製到：把內容攤開來，長按就能自己複製
Future<void> showCopyByHand(BuildContext context, String text) => showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('copy-by-hand'),
        scrollable: true,
        title: const Text('請長按複製'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('這台裝置不讓 App 直接複製。長按下面的字就能複製，用電腦的話選起來再複製。'),
          const SizedBox(height: 12),
          SelectableText(text),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('關閉'))],
      ),
    );
