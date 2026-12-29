import 'package:flutter/foundation.dart';

/// 有人在 App 裡改了會影響總覽數字的資料（營收、進貨）：總覽下次出現在畫面上時重讀一次。
/// 只有真的改過才重讀，平常切分頁不多讀（2026-11-30 健檢：請求太多資料庫要排隊）。
/// 試用報告 2026-12-02：「自己登記的營收沒進總覽」。
final ValueNotifier<int> overviewDataChanged = ValueNotifier<int>(0);

/// 營收、進貨存好、刪掉、匯入之後呼叫。
void markOverviewDataChanged() => overviewDataChanged.value++;

/// 公版：切回總覽時捲回最上面（修改清單 #39：切回來停在下面，看不到今天的數字）。兩家店照舊留在原本的位置。
final ValueNotifier<int> overviewScrollTop = ValueNotifier<int>(0);

/// 公版「更多 → 設定」裡改了設定（班別、排班條件、訂位設定、營收分類、進貨類別、廠商名稱…）回來之後：
/// 已經打開過、留在下方分頁裡的班表、訂位、營收、進貨重讀一次（原本從各頁自己的入口改，回來那一頁會重讀；
/// 修改清單 #31，Codex P2）。
final ValueNotifier<int> settingsChanged = ValueNotifier<int>(0);

void markSettingsChanged() => settingsChanged.value++;

/// 下方分頁現在是哪一頁（HomeShell 切分頁時設）；null＝還不知道。
/// 訂位頁切回來時輕量重讀、不在畫面上時不自動重讀（收尾清單 #1，2026-12-07）。
final ValueNotifier<String?> shownTab = ValueNotifier<String?>(null);

/// 通知鈴鐺讀到新的訂位通知（新訂位、取消、改人數）：訂位頁馬上重讀（收尾清單 #1）。
final ValueNotifier<int> reservationsChanged = ValueNotifier<int>(0);

/// 要「帳務」分頁切到哪個月（點了「月結廠商請重新核對」的通知，ops 0342）：帳務收到就切過去、清成 null
final ValueNotifier<DateTime?> ledgerMonthRequest = ValueNotifier<DateTime?>(null);

/// 從總覽點「其他支出明細」過來的那個月：帳務那一段讀好、看得到的時候捲過去、清成 null（實測 2026-12-30）
final ValueNotifier<DateTime?> ledgerExpensesRequest = ValueNotifier<DateTime?>(null);

/// 點單的菜單改了（ops 0278）：菜單頁存檔、標賣完後 +1，點單分頁看到就重讀菜單
final ValueNotifier<int> posMenuChanged = ValueNotifier<int>(0);
void markPosMenuChanged() => posMenuChanged.value++;

/// 點單收錢、退款、取消了（資料庫自動改了每日營收，ops 0278）：營收頁、總覽重讀。
/// 營收頁看得到就馬上重讀，看不到就等切回營收（GPT 第二輪 P0：營收 $504、點單 $534 對不起來）
final ValueNotifier<int> posRevenueChanged = ValueNotifier<int>(0);
void markPosRevenueChanged() {
  posRevenueChanged.value++;
  markOverviewDataChanged();
}
