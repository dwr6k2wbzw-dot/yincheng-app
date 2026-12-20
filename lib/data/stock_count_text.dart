import 'models.dart';

// 盤點畫面「數量沒變」那顆按鈕的字，和下面說明的字用同一個來源（GPT63U #12：
// 按鈕寫「同現在」、說明卻叫你按「同上次」，沒盤過的品項也找不到「同上次」）。
// 只用到 dart 本身和 models.dart，VM 上的單元測試可以直接 import。

/// 照上次盤的量
const countKeepLast = '同上次';

/// 上次盤點後有入庫：照現在的量（公版，0203）
const countKeepNow = '同現在';

/// 沒盤過：照畫面上的數字
const countKeepNew = '確認';

/// 一個品項的按鈕寫什麼
String countKeepLabel({required bool hasNow, required bool hasLast, String? amount}) =>
    hasNow ? (amount == null ? countKeepNow : '照 $amount') : (hasLast ? countKeepLast : countKeepNew);

/// 盤點頁最下面的說明：只講這次清單裡真的會出現的按鈕
String countHelpText(Iterable<String> labels, {bool hasBottles = true}) {
  final set = labels.toSet();
  final current = set.where((label) => label.startsWith('照 ')).firstOrNull;
  final parts = [
    if (set.contains(countKeepLast)) '「$countKeepLast」照上次盤的量',
    if (set.contains(countKeepNow)) '「$countKeepNow」照入庫後現在的量',
    if (current != null) '「$current」這類按鈕採用入庫後的估計庫存',
    if (set.contains(countKeepNew)) '沒盤過的按「$countKeepNew」照畫面上的數字',
  ];
  final keep = parts.isEmpty ? '' : '數量沒變按右邊的按鈕：${parts.join('、')}。';
  final bottle = hasBottles ? '瓶裝可選剩幾成（例如 3 瓶又剩 4 成＝3.4）。' : '';
  return '點數字可直接輸入，最多兩位小數。$bottle$keep';
}


/// 盤點紀錄列表的第二行：「23:05 盤・3 項」；同一天有好幾次再加「當天第 2 次」（GPT63D-11）
String stockCountSubtitle(StockCount c, List<StockCount> all) {
  bool same(StockCount x) => x.bizDate == c.bizDate;
  final sameDay = all.where(same).toList()
    ..sort((a, b) => (a.countedAt ?? DateTime(0)).compareTo(b.countedAt ?? DateTime(0)));
  final t = c.countedAt;
  return [
    if (t != null) '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} 盤',
    '${c.lineCount} 項',
    if (sameDay.length > 1) '當天第 ${sameDay.indexOf(c) + 1} 次',
  ].join('・');
}
