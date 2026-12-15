/// AI 助理（ops 0180，老闆 2026-12-01）：誰能用——老闆、店長（資料庫的 assistant_claim 也只允許這兩種）。
/// 查資料一律用使用者自己的身分，所以店長只查得到店長在 App 看得到的。
library;

import 'models.dart';

bool canUseAssistant(Membership m) => m.role == Role.owner || m.role == Role.manager;

/// 公版的 AI 客服的名字（兩家店照舊叫 AI 助理）：第 1 輪 B 叫「掌櫃客服」，老闆 2026-12-15 改叫「小掌櫃」
const supportTitle = '小掌櫃';

/// 掌櫃客服開場的四個問題：目前在哪個分頁，就把跟那一頁有關的放第一個。
/// 店長看不到損益、人事、支出（資料庫也擋），所以店長換成看得到的。
List<String> supportQuestions({String? screen, required bool owner}) {
  const button = '為什麼按鈕變成「修改今天的營收」？';
  final base = owner
      ? const ['這個月人事怎麼算的？', button, '這個月賺多少？跟上個月比起來如何？', '電費、勞健保要記在哪裡？']
      : const [button, '每週三平均營業額多少？', '這週誰上班？', '怎麼邀請同事？'];
  final first = switch (screen) {
    '總覽' => owner ? '這個月賺多少？跟上個月比起來如何？' : null,
    '營收' => button,
    '帳務' => owner ? '這個月人事怎麼算的？' : null,
    '進貨與庫存' => '這個月哪家廠商進貨最多？',
    '訂位' => owner ? '這週六包場，不開放線上訂位' : '明天有幾組訂位？',
    '班表' => '週五週六要 5 個人',
    _ => null,
  };
  return [if (first != null) first, ...base.where((q) => q != first)].take(4).toList();
}
