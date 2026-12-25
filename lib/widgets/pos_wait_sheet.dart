// 斷網時先記著的單（第 7 批之 2，測試報告 E-16）：要做什麼、收了多少，網路好了自己送。
// 送不出去的（賣完了、換了價錢…）、昨天留下來的，在這裡再送一次、放回點單，或不要了。
import 'package:flutter/material.dart';

import '../data/pos.dart';
import '../data/pos_wait.dart';
import '../theme.dart';
import 'common.dart';

enum PosWaitDo { send, back, drop, open }

typedef PosWaitPick = ({PosWaiting item, PosWaitDo what});

/// [full]＝這台存不下了，還沒送過的先不送（不能叫人清瀏覽器的資料：先記著的單就存在那裡）
Future<PosWaitPick?> showPosWaitSheet(BuildContext context, PosWaitBox box, {required DateTime bizDay, required bool offline, bool full = false}) =>
    showModalBottomSheet<PosWaitPick>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SheetTitle('等網路的單 ${box.list.length} 張'),
          Text(
              offline
                  ? '先照這裡做，叫離線幾號。網路好了會自己送出、換成正式的取餐號，不會重複收錢。'
                  : full
                      ? '這台裝置的儲存空間滿了，怕重複收錢先不送。刪掉一些照片或檔案，空出來就會自己送。不要清除瀏覽器的資料，這幾張會不見。'
                      : '送出後會換成正式的取餐號，不會重複收錢。',
              style: TextStyle(color: AppColors.muted, height: 1.45)),
          for (final w in box.list) _WaitCard(w: w, today: w.day == PosWaitBox.dayText(bizDay)),
        ]),
      ),
    );

class _WaitCard extends StatelessWidget {
  const _WaitCard({required this.w, required this.today});
  final PosWaiting w;

  /// 今天這個營業日點的
  final bool today;

  @override
  Widget build(BuildContext context) {
    void pick(PosWaitDo what) => Navigator.pop<PosWaitPick>(context, (item: w, what: what));
    final stuck = !w.dropped && (w.error != null || !today);
    final note = (w.cart['note'] as String? ?? '').trim();
    return Container(
      key: Key('pos-wait-${w.no}'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: w.error != null ? AppColors.bad : AppColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(w.title, style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
              Text(['${posWhenText(w.at)} 點的', w.dine == 'in' ? '內用' : '外帶'].join('・'),
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(ntd(w.total), style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.figure, fontFeatures: tabular)),
            Text(w.payText, style: TextStyle(color: w.pay == null ? AppColors.warn : AppColors.good, fontSize: AppType.small)),
          ]),
        ]),
        const SizedBox(height: 6),
        for (final l in w.lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text.rich(TextSpan(children: [
              TextSpan(text: '${l.qty} × ${l.name}', style: const TextStyle(fontWeight: AppFont.label)),
              if (l.optionNames.isNotEmpty || (l.note ?? '').isNotEmpty)
                TextSpan(
                    text: '　${[if (l.optionNames.isNotEmpty) l.optionText, if ((l.note ?? '').isNotEmpty) l.note!].join('・')}',
                    style: TextStyle(color: AppColors.warn, fontWeight: AppFont.heading)),
            ])),
          ),
        if (note.isNotEmpty) Text('備註：$note', style: TextStyle(color: AppColors.warn)),
        if (stuck || w.dropped) ...[
          const SizedBox(height: 6),
          Text(w.error ?? (w.dropped ? '不要了，不會再送。剛剛可能已經送到，網路好了會自己確認' : '這張不是今天點的，現在送出會算進今天的營收'),
              style: TextStyle(color: w.dropped && w.error == null ? AppColors.warn : AppColors.bad, height: 1.4)),
        ],
        Wrap(alignment: WrapAlignment.end, spacing: 4, children: [
          if (!w.dropped)
            TextButton(
                key: Key('pos-wait-drop-${w.no}'),
                style: TextButton.styleFrom(foregroundColor: AppColors.bad),
                onPressed: () => pick(PosWaitDo.drop),
                child: const Text('不要了'))
          else if (w.error != null)
            FilledButton(key: Key('pos-wait-open-${w.no}'), onPressed: () => pick(PosWaitDo.open), child: const Text('處理這張')),
          if (stuck) ...[
            TextButton(key: Key('pos-wait-back-${w.no}'), onPressed: () => pick(PosWaitDo.back), child: const Text('放回點單改')),
            FilledButton(key: Key('pos-wait-send-${w.no}'), onPressed: () => pick(PosWaitDo.send), child: Text(w.error == null ? '送出' : '再送一次')),
          ],
        ]),
      ]),
    );
  }
}
