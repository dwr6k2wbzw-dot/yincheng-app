import 'package:flutter/material.dart';

import '../theme.dart';

/// 改刷卡費率、課稅方式時選「從哪個月開始」（ops 0288，收費前 資料準確性 6，只有公版）。
/// [month] 是預設的起算月（總覽看的那個月、或這個月）。
/// 回傳：取消＝null；`FromMonth(null)`＝全部月份都用新的；`FromMonth(月)`＝那個月起用新的，之前的月份照舊。
class FromMonth {
  const FromMonth(this.month);
  final DateTime? month;
}

String _ym(DateTime m) => '${m.year} 年 ${m.month} 月';

Future<FromMonth?> askFromMonth(BuildContext context, DateTime month, {required String what}) async {
  final m0 = DateTime(month.year, month.month, 1);
  final pick = await showDialog<Object>(
    context: context,
    builder: (c) => SimpleDialog(
      title: Text('$what從哪個月開始用？'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text('之前的月份照原本的算，損益、Excel、打平都照每個月自己的設定。',
              style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
        ),
        SimpleDialogOption(
          key: const Key('from-this-month'),
          onPressed: () => Navigator.pop(c, m0),
          child: Text('從 ${_ym(m0)} 開始'),
        ),
        SimpleDialogOption(
          key: const Key('from-other-month'),
          onPressed: () => Navigator.pop(c, 'other'),
          child: const Text('選別的月份…'),
        ),
        SimpleDialogOption(
          key: const Key('from-all-months'),
          onPressed: () => Navigator.pop(c, 'all'),
          child: Text('全部月份都用這個（以前的損益也會跟著變）', style: TextStyle(color: AppColors.warn)),
        ),
      ],
    ),
  );
  if (pick == null || !context.mounted) return null;
  if (pick == 'all') return const FromMonth(null);
  if (pick is DateTime) return FromMonth(pick);
  // 選別的月份：前 12 個月到後 2 個月
  final months = [for (var i = -12; i <= 2; i++) DateTime(m0.year, m0.month + i, 1)].reversed.toList();
  final other = await showDialog<DateTime>(
    context: context,
    builder: (c) => SimpleDialog(
      title: const Text('從哪個月開始'),
      children: [
        for (final m in months)
          SimpleDialogOption(
            key: Key('from-${m.year}-${m.month}'),
            onPressed: () => Navigator.pop(c, m),
            child: Text(_ym(m), style: TextStyle(fontWeight: m == m0 ? FontWeight.w600 : null)),
          ),
      ],
    ),
  );
  return other == null ? null : FromMonth(other);
}
