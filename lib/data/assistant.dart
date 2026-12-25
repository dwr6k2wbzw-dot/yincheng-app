/// AI 助理（ops 0180，老闆 2026-12-01）：誰能用——老闆、店長（資料庫的 assistant_claim 也只允許這兩種）。
/// 查資料一律用使用者自己的身分，所以店長只查得到店長在 App 看得到的。
library;

import 'package:yincheng_ops/zg_now.dart';
import '../config.dart';
import 'models.dart';

/// 誰能用：老闆、店長；公版（掌櫃）的正職、兼職也能用，但只能問 App 怎麼用（ops 0286，收費前第 1 批）
bool canUseAssistant(Membership m, {bool saas = AppConfig.selfSignup}) =>
    m.role == Role.owner || m.role == Role.manager || (saas && supportHelpOnly(m, saas: saas));

/// 公版的正職、兼職：小掌櫃只回答 App 怎麼用（不查資料、不改設定、不寫需求單、不附圖；後台也擋）
bool supportHelpOnly(Membership m, {bool saas = AppConfig.selfSignup}) =>
    saas && (m.role == Role.staff || m.role == Role.parttime);

/// 新店：開店 7 天內（用店的建立時間判斷；讀不到就當不是新店）
const supportNewStoreDays = 7;
bool isNewStore(DateTime? createdAt, {DateTime? now}) =>
    createdAt != null && (now ?? zgNow()).difference(createdAt) < const Duration(days: supportNewStoreDays);

/// 總覽「有問題問小掌櫃」卡片關掉了沒（記在這支手機、每家店各自）
String supportCardHiddenKey(String storeId) => 'support_card_hidden:$storeId';

/// 那張卡第一次出現是哪一天（YYYY-MM-DD，記在這支手機、每家店各自）
String supportCardDayKey(String storeId) => 'support_card_day:$storeId';

/// 那張卡只出現一天（第 5 批，測試報告 F-14：連放 7 天，總覽第一個畫面都是卡片，營收要往下滑才看得到）。
/// 右上角一直都有小燈，標題列找得到
bool supportCardDue({required bool hidden, required String? firstDay, required String today}) =>
    !hidden && (firstDay == null || firstDay == today);

/// 公版的 AI 客服的名字（兩家店照舊叫 AI 助理）：第 1 輪 B 叫「掌櫃客服」，老闆 2026-12-15 改叫「小掌櫃」
const supportTitle = '小燈';

/// 掌櫃客服開場的四個問題：目前在哪個分頁，就把跟那一頁有關的放第一個。
/// 店長看不到損益、人事、支出（資料庫也擋），所以店長換成看得到的。
/// 新店前 7 天（[isNew]）換成「怎麼開始」系列；正職、兼職（[role]）一律是操作題（ops 0286）
/// 早餐店、飲料店（[pos]）沒有訂位，換成點單的（老闆 2026-12-22）
List<String> supportQuestions({String? screen, required bool owner, bool isNew = false, Role? role, bool pos = false}) {
  if (pos && role == Role.parttime) {
    return const ['怎麼點單、收錢？', '賣完了怎麼標？', '我要去哪裡看我的班？', '盤點要怎麼做？'];
  }
  if (pos && role == Role.staff) {
    return const ['怎麼點單、收錢？', '怎麼打折、招待？', '我要去哪裡看我的班？', '進貨單要怎麼記？'];
  }
  if (role == Role.parttime) {
    return const ['我要去哪裡看我的班？', '怎麼寫交接、打勾提醒？', '怎麼看今天有幾組訂位？', '盤點要怎麼做？'];
  }
  if (role == Role.staff) {
    return const ['我要去哪裡看我的班？', '怎麼記今天的日結？', '進貨單要怎麼記？', '怎麼寫交接、打勾提醒？'];
  }
  if (isNew && pos) {
    return owner
        ? const ['第一天要先設定什麼？', '怎麼開始點單、收錢？', '甜度、冰塊、加料怎麼設？', '怎麼邀請員工加入？']
        : const ['第一天要先做什麼？', '怎麼開始點單、收錢？', '怎麼排班？', '怎麼邀請同事加入？'];
  }
  if (isNew) {
    return owner
        ? const ['第一天要先設定什麼？', '怎麼排班？', '怎麼記第一天的營收？', '怎麼邀請員工加入？']
        : const ['第一天要先做什麼？', '怎麼排班？', '怎麼記今天的營收？', '怎麼邀請同事加入？'];
  }
  final button = pos ? '打烊要怎麼點現金？' : '為什麼按鈕變成「修改今天的營收」？';
  final base = owner
      ? ['這個月人事怎麼算的？', button, '這個月賺多少？跟上個月比起來如何？', '電費、勞健保要記在哪裡？']
      : [button, '每週三平均營業額多少？', '這週誰上班？', '怎麼邀請同事？'];
  final first = switch (screen) {
    '總覽' => owner ? '這個月賺多少？跟上個月比起來如何？' : null,
    '營收' => button,
    '帳務' => owner ? '這個月人事怎麼算的？' : null,
    '進貨與庫存' => '這個月哪家廠商進貨最多？',
    '點單' => '怎麼打折、招待？',
    '訂位' => owner ? '這週六包場，不開放線上訂位' : '明天有幾組訂位？',
    '班表' => '週五週六要 5 個人',
    _ => null,
  };
  return [if (first != null) first, ...base.where((q) => q != first)].take(4).toList();
}
