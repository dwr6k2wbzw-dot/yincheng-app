// 盤點畫面「數量沒變」那顆按鈕的字，和下面說明的字用同一個來源（GPT63U #12：
// 按鈕寫「同現在」、說明卻叫你按「同上次」，沒盤過的品項也找不到「同上次」）。
// 只用到 dart 本身，VM 上的單元測試可以直接 import。

/// 照上次盤的量
const countKeepLast = '同上次';

/// 上次盤點後有入庫：照現在的量（公版，0203）
const countKeepNow = '同現在';

/// 沒盤過：照畫面上的數字
const countKeepNew = '確認';

/// 一個品項的按鈕寫什麼
String countKeepLabel({required bool hasNow, required bool hasLast}) =>
    hasNow ? countKeepNow : (hasLast ? countKeepLast : countKeepNew);

/// 盤點頁最下面的說明：只講這次清單裡真的會出現的按鈕
String countHelpText(Iterable<String> labels) {
  final set = labels.toSet();
  final parts = [
    if (set.contains(countKeepLast)) '「$countKeepLast」照上次盤的量',
    if (set.contains(countKeepNow)) '「$countKeepNow」照入庫後現在的量',
    if (set.contains(countKeepNew)) '沒盤過的按「$countKeepNew」照畫面上的數字',
  ];
  final keep = parts.isEmpty ? '' : '數量沒變按右邊的按鈕：${parts.join('、')}。';
  return '數量＝整數＋剩幾成（例如 3 瓶又剩 4 成＝3.4）。點數字可以直接打；$keep';
}
