import 'package:flutter/material.dart';

import '../config.dart';
import '../theme.dart';

/// 電腦、平板上內容置中、最寬 [maxWidth]，不要拉滿整個螢幕（2026-11-10）。
/// 包在整個 App 外面（MaterialApp.builder），每一頁、對話框都在這一欄裡；手機寬度不受影響。
class ContentWidthLimit extends StatelessWidget {
  const ContentWidthLimit({super.key, required this.child, this.maxWidth = 640});
  final Widget child;
  final double maxWidth;
  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    if (mq.size.width <= maxWidth) return child;
    return ColoredBox(
      color: AppColors.bg,
      child: Center(
        child: Container(
          width: maxWidth,
          // 兩側一條細線，看得出這一欄是 App 的範圍
          foregroundDecoration: BoxDecoration(border: Border.symmetric(vertical: BorderSide(color: AppColors.line))),
          // 畫面寬度也跟著改，裡面照寬度排版的元件才會算對
          child: MediaQuery(data: mq.copyWith(size: Size(maxWidth, mq.size.height)), child: child),
        ),
      ),
    );
  }
}

/// 公版電腦版面（修改清單 #55）：螢幕至少這麼寬，主畫面改成左側導覽、寬版面
const desktopMinWidth = 1024.0;

/// 公版、而且螢幕夠寬（打卡平板不算：平板照舊滿版）。[saas] 給測試用（主畫面的 saasNav）
bool isDesktop(BuildContext context, {bool saas = AppConfig.selfSignup}) =>
    saas && MediaQuery.sizeOf(context).width >= desktopMinWidth;

/// 公版一般頁面的寬度（原本整個 App 外面的那一欄）
const saasColumnWidth = 880.0;

/// 公版另外開的頁面（表單、設定…）：電腦上照舊置中一欄；主畫面（'/'）、打卡機自己決定
Widget pageWidthLimit(PageRoute<dynamic> route, Widget child) {
  final name = route.settings.name;
  if (name == '/' || name == '/kiosk') return child;
  // 掌櫃商圈電腦上分左右兩欄，自己決定寬度（12/20 實測：880 一欄兩側都空著）。
  // 用 arguments 認，不用 name：網頁版會把 name 寫進網址，重新整理就找不到這一頁
  if (route.settings.arguments == communityRouteName) return ContentWidthLimit(maxWidth: communityWideWidth, child: child);
  return ContentWidthLimit(maxWidth: saasColumnWidth, child: child);
}

/// 掌櫃商圈頁面的記號（放在 RouteSettings.arguments，[pageWidthLimit] 認這個放寬）
const communityRouteName = 'community-wide';

/// 掌櫃商圈在電腦上最寬多少（左邊動態、右邊訊息）
const communityWideWidth = 1240.0;
