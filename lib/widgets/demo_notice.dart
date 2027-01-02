import 'package:flutter/material.dart';

import '../config.dart';
import '../data/signup_from.dart' show trialUrl;
import '../services/open_external.dart';
import '../theme.dart';

/// 公版示範版（DEMO＋SELF_SIGNUP）一進來就講明（老闆 2026-12-02：資料不留，一進來就講明會重來）。
/// 每次打開網頁只說一次；網址帶 nonotice（截圖檢查用）就不說。
bool _welcomed = false;

bool get _demoPublic => AppConfig.demo && AppConfig.selfSignup;

/// [fresh]：自己開的新店（從空白開始）；false：老闆示範帳號的範例店
void maybeShowDemoWelcome(BuildContext context, {required bool fresh}) {
  if (!_demoPublic || _welcomed || Uri.base.queryParameters.containsKey('nonotice')) return;
  _welcomed = true;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted) return;
    showDialog<void>(context: context, builder: (c) => _DemoWelcome(fresh: fresh));
  });
}

/// 示範版的網址（同一個示範版，換一個帳號）：as＝null 是老闆示範帳號（範例店）
String demoEntryUrl({String? as}) => Uri.base
    .replace(queryParameters: {'auto': '1', if (as != null) 'as': as}, fragment: '')
    .toString()
    .replaceAll(RegExp(r'#$'), '');

class _DemoWelcome extends StatelessWidget {
  const _DemoWelcome({required this.fresh});
  final bool fresh;

  @override
  Widget build(BuildContext context) => AlertDialog(
        icon: Icon(Icons.storefront_outlined, color: AppColors.primary, size: 32),
        title: const Text('這是示範版'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            fresh
                ? '你的店會從空白開始：登記營收、進貨、排班之後，總覽和損益就會照你登記的算。'
                : '這兩家是範例店，裡面的營收、員工、訂位都是虛構的，可以隨意點、隨意改。',
            style: const TextStyle(fontSize: AppType.body, height: 1.6),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.refresh, size: 18, color: AppColors.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text('資料只存在這個分頁裡：重新整理或關掉，就會回到一開始。',
                    style: TextStyle(fontSize: AppType.small, color: AppColors.text, height: 1.5)),
              ),
            ]),
          ),
          const SizedBox(height: 10),
          // 要留資料就用正式試用（交辦任務 ONBOARDING-01，2026-12-04）
          Text('要留下資料、讓同事一起用，請用正式試用：60 天免費，資料存在雲端，換手機也看得到。',
              style: TextStyle(fontSize: AppType.small, color: AppColors.muted, height: 1.5)),
        ]),
        actionsOverflowButtonSpacing: 4,
        actions: [
          // 另開分頁：寫在按鈕上，開了之後這一頁也說一聲（試用報告 2026-12-04：按了像沒反應）
          TextButton(
            onPressed: () => _openInNewTab(
                context, demoEntryUrl(as: fresh ? null : 'new@demo'), fresh ? '已在新分頁打開範例店' : '已在新分頁打開一家空白的店'),
            child: Text(fresh ? '看範例店（另開分頁）' : '自己開一家（另開分頁）'),
          ),
          TextButton(
            onPressed: () => _openInNewTab(context, trialUrl(), '已在新分頁打開正式試用'),
            child: const Text('正式試用（另開分頁）'),
          ),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('先在這裡看看')),
        ],
      );

  static void _openInNewTab(BuildContext context, String url, String done) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    openExternal(url);
    Navigator.pop(context);
    messenger?.showSnackBar(SnackBar(content: Text(done), behavior: SnackBarBehavior.floating));
  }
}

/// 示範版的說明條（AI 回答、拍照辨識是固定的範例）：一行小字＋圖示，不搶畫面
class DemoNote extends StatelessWidget {
  const DemoNote(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.warn.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.science_outlined, size: 18, color: AppColors.warn),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(fontSize: AppType.small, color: AppColors.text, height: 1.5))),
        ]),
      );
}
