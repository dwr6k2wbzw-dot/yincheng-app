import 'package:flutter/material.dart';

import '../config.dart';
import '../theme.dart';

/// 掌櫃每個設定頁標題下面寫它在「設定」的哪裡（老闆 2026-12-15：從班表、訂位這些捷徑打開的，下次知道去哪找）。
/// 名字跟「設定」頁的分組、項目一樣——**改設定頁的分組或名字，這裡一起改**。兩家店照舊只有標題。
const settingsPaths = <String, String>{
  '店家資料': '設定 → 店家',
  '營業時間與公休': '設定 → 店家',
  '訂位設定': '設定 → 訂位',
  '訂位頁的樣子': '設定 → 訂位',
  '桌位': '設定 → 訂位',
  '匯入、匯出訂位': '設定 → 訂位',
  '員工': '設定 → 班表與人事',
  '排班條件': '設定 → 班表與人事',
  '班別與上班時間': '設定 → 班表與人事',
  '薪資設定': '設定 → 班表與人事',
  '打卡': '設定 → 班表與人事',
  '收款方式與營收分類': '設定 → 帳務',
  '進貨類別': '設定 → 帳務',
  '廠商資料': '設定 → 帳務',
  '損益設定': '設定 → 帳務',
  'LINE': '設定 → 通知',
};

/// 標題下面一行小字「設定 → 分組 → 名稱」；不在表上、或是兩家店，就只有標題
@visibleForTesting
String? settingsPathOf(String title) {
  final g = settingsPaths[title];
  return g == null ? null : '$g → $title';
}

Widget settingsTitle(String title) {
  final path = AppConfig.selfSignup ? settingsPathOf(title) : null;
  if (path == null) return Text(title);
  return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
    Text(title),
    Text(path,
        key: const Key('settings-path'),
        style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontWeight: FontWeight.w400)),
  ]);
}
