import 'package:flutter/foundation.dart';

/// 有人在 App 裡改了會影響總覽數字的資料（營收、進貨）：總覽下次出現在畫面上時重讀一次。
/// 只有真的改過才重讀，平常切分頁不多讀（2026-11-30 健檢：請求太多資料庫要排隊）。
/// 試用報告 2026-12-02：「自己登記的營收沒進總覽」。
final ValueNotifier<int> overviewDataChanged = ValueNotifier<int>(0);

/// 營收、進貨存好、刪掉、匯入之後呼叫。
void markOverviewDataChanged() => overviewDataChanged.value++;
