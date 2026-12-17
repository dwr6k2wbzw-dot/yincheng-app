import 'package:flutter/material.dart' show IconData, Icons;

import 'models.dart';
import 'store_features.dart';

/// 開店設定做完之後的「接下來」：每天會用到的幾件事，點了直接過去
/// （公版試用報告 2026-12-02 A：開店設定走完，不知道接著要做什麼）。開店設定的完成頁、總覽的「開始使用」卡片共用。
class StartAction {
  const StartAction(this.id, this.icon, this.title, this.desc, {this.tab, this.open});
  final String id;
  final IconData icon;
  final String title;
  final String desc;

  /// 切到主畫面的哪個分頁（分頁名稱）；null＝開另一個畫面（打卡）
  final String? tab;

  /// 切過去之後直接打開的畫面（見 AppState.actionRequest）；null＝只切分頁
  final String? open;
}

/// 這個身分看得到的那幾件（跟主畫面的分頁一樣：營收只給看得到營收的人、兼職沒有進貨）
List<StartAction> startActionsFor(Membership m) => [
      if (m.canSeeRevenue)
        const StartAction('revenue', Icons.point_of_sale_outlined, '登記營收',
            '打烊後記今天收了多少',
            tab: '營收', open: 'revenue.new'),
      if (!m.isPartTime)
        const StartAction('purchases', Icons.receipt_long_outlined, '記進貨',
            '拍送貨單，成本率自動算',
            tab: '進貨', open: 'purchases.new'),
      if (StoreFeatures.ofStore(m.storeId).schedule)
        const StartAction(
            'schedule', Icons.calendar_month_outlined, '排班', '設好人數，按自動排班',
            tab: '班表'),
      if (m.role == Role.owner || m.role == Role.manager)
        const StartAction(
            'attendance', Icons.fingerprint, '打卡', '放一台平板，員工用密碼打卡'),
    ];
