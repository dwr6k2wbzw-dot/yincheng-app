import 'package:flutter/material.dart';

import '../theme.dart';

/// LINE 官方帳號一步一步的小圖（老闆 2026-12-10「說明改圖解」）：畫一個簡化的畫面，
/// 要點的那一格用金色框起來、旁邊寫「點這裡」。只用文字和框線畫，不放 LINE 的圖示和截圖。
/// 每一步畫什麼在 [lineStepPictures]（照 storeLineSteps 的順序；第 5 步是 App 自己的表單，不畫）。
enum LinePicKind { menu, button, field, toggle, chat }

class LinePicRow {
  const LinePicRow(this.label, this.kind, {this.hit = false, this.value});
  final String label;
  final LinePicKind kind;

  /// 要點的那一格
  final bool hit;

  /// 開關畫成開（true）還是關（false）；欄位旁邊的字
  final Object? value;
}

class LinePic {
  const LinePic(this.site, this.path, this.rows, {this.hint});

  /// 上面那條寫的網站、App（例「LINE Official Account Manager」）
  final String site;

  /// 走到這一頁的路（例「設定 › Messaging API」）
  final String path;
  final List<LinePicRow> rows;

  /// 「點這裡」換成別的字（例「打開」「關掉」）
  final String? hint;
}

const lineStepPictures = <int, LinePic>{
  0: LinePic('LINE Official Account Manager', '帳號一覽', [
    LinePicRow('我的官方帳號', LinePicKind.menu),
    LinePicRow('建立新帳號', LinePicKind.button, hit: true),
  ]),
  1: LinePic('LINE Official Account Manager', '右上角「設定」', [
    LinePicRow('帳號設定', LinePicKind.menu),
    LinePicRow('回應設定', LinePicKind.menu),
    LinePicRow('Messaging API', LinePicKind.menu, hit: true),
    LinePicRow('啟用 Messaging API', LinePicKind.button, hit: true),
  ]),
  2: LinePic(
      'LINE Developers',
      '你的 channel › Basic settings',
      [
        LinePicRow('Basic settings', LinePicKind.menu, hit: true),
        LinePicRow('Channel ID', LinePicKind.field, value: '1234567890'),
        LinePicRow('Channel secret', LinePicKind.field,
            hit: true, value: '•••• 複製'),
      ],
      hint: '複製'),
  3: LinePic('LINE Developers', '你的 channel › Messaging API（捲到最下面）', [
    LinePicRow('Messaging API', LinePicKind.menu, hit: true),
    LinePicRow('Webhook URL', LinePicKind.field, value: 'https://…'),
    LinePicRow('Channel access token (long-lived)', LinePicKind.field),
    LinePicRow('Issue', LinePicKind.button, hit: true),
  ]),
  5: LinePic(
      'LINE Developers ＋ Official Account Manager',
      '三個開關',
      [
        LinePicRow('Use webhook', LinePicKind.toggle, hit: true, value: true),
        LinePicRow('自動回應訊息', LinePicKind.toggle, hit: true, value: false),
        LinePicRow('允許加入群組或多人聊天室', LinePicKind.toggle, hit: true, value: true),
      ],
      hint: '照這樣設'),
  6: LinePic(
      'LINE 工作群組',
      '把官方帳號邀請進群組之後',
      [
        LinePicRow('綁定 店名 123456', LinePicKind.chat, hit: true),
        LinePicRow('已綁定，之後的通知會發到這個群組', LinePicKind.chat, value: 'bot'),
      ],
      hint: '在群組打'),
};

class LineStepPicture extends StatelessWidget {
  const LineStepPicture(this.pic, {super.key});
  final LinePic pic;

  @override
  Widget build(BuildContext context) {
    final hint = pic.hint ?? '點這裡';
    return Semantics(
      label: '示意圖：${pic.site}，${pic.path}，${[
        for (final r in pic.rows)
          if (r.hit) r.label
      ].join('、')}',
      excludeSemantics: true,
      child: Container(
        margin: const EdgeInsets.only(top: 8, bottom: 4),
        decoration: BoxDecoration(
          color: AppColors.bg,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // 上面那條：像瀏覽器分頁，寫在哪個網站、哪一頁
          Container(
            padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
            color: AppColors.cardHigh,
            child: Row(children: [
              for (var i = 0; i < 3; i++)
                Container(
                  width: 6,
                  height: 6,
                  margin: const EdgeInsets.only(right: 4),
                  decoration: BoxDecoration(
                      shape: BoxShape.circle, color: AppColors.line),
                ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(pic.site,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: AppType.caption, color: AppColors.muted)),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Text(pic.path,
                style: TextStyle(
                    fontSize: AppType.caption, color: AppColors.muted)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final r in pic.rows) _row(r, hint),
                ]),
          ),
        ]),
      ),
    );
  }

  Widget _row(LinePicRow r, String hint) {
    final gold = AppColors.primary;
    final body = switch (r.kind) {
      LinePicKind.menu => Text(r.label,
          style: TextStyle(
              fontSize: AppType.small,
              fontWeight: r.hit ? FontWeight.w600 : null)),
      LinePicKind.button => Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: r.hit ? gold.withValues(alpha: 0.16) : AppColors.card,
              borderRadius: BorderRadius.circular(AppRadius.xs),
              border: Border.all(color: AppColors.line),
            ),
            child: Text(r.label,
                style: TextStyle(
                    fontSize: AppType.small, fontWeight: FontWeight.w600)),
          ),
        ),
      LinePicKind.field => Row(children: [
          Expanded(
              child: Text(r.label,
                  style: const TextStyle(fontSize: AppType.small))),
          if (r.value != null)
            Text('${r.value}',
                style: TextStyle(
                    fontSize: AppType.caption, color: AppColors.muted)),
        ]),
      LinePicKind.toggle => Row(children: [
          Expanded(
              child: Text(r.label,
                  style: const TextStyle(fontSize: AppType.small))),
          _MiniSwitch(on: r.value == true),
        ]),
      LinePicKind.chat => Align(
          alignment:
              r.value == 'bot' ? Alignment.centerLeft : Alignment.centerRight,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: r.value == 'bot'
                  ? AppColors.card
                  : gold.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child:
                Text(r.label, style: const TextStyle(fontSize: AppType.small)),
          ),
        ),
    };
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.xs),
        border:
            Border.all(color: r.hit ? gold : Colors.transparent, width: 1.5),
      ),
      child: Row(children: [
        Expanded(child: body),
        if (r.hit) ...[
          const SizedBox(width: 8),
          Icon(Icons.touch_app_outlined, size: 16, color: gold),
          const SizedBox(width: 2),
          Text(hint,
              style: TextStyle(
                  fontSize: AppType.caption,
                  color: gold,
                  fontWeight: FontWeight.w600)),
        ],
      ]),
    );
  }
}

class _MiniSwitch extends StatelessWidget {
  const _MiniSwitch({required this.on});
  final bool on;
  @override
  Widget build(BuildContext context) => Container(
        width: 30,
        height: 16,
        padding: const EdgeInsets.all(2),
        alignment: on ? Alignment.centerRight : Alignment.centerLeft,
        decoration: BoxDecoration(
          color: on ? AppColors.good : AppColors.line,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Container(
            width: 12,
            height: 12,
            decoration: const BoxDecoration(
                shape: BoxShape.circle, color: Colors.white)),
      );
}
