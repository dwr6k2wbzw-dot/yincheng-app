import 'package:flutter/material.dart';
import 'config.dart';
import 'data/store_features.dart';

/// 每家店一套配色（老闆 2026-10-14 選定）：
///   小城外＝A「沉穩黑金」：黑底、金色重點
///   隱城＝C「品牌色系」：墨綠底、香檳金重點（顏色取自兩店 logo，老闆 2026-10-14 提供）
class StorePalette {
  const StorePalette({
    required this.style,
    required this.bg,
    required this.card,
    required this.cardHigh,
    required this.line,
    required this.primary,
    required this.onPrimary,
    required this.good,
    required this.warn,
    required this.bad,
    required this.muted,
    required this.text,
    required this.nav,
    required this.hero,
    required this.heroTrack,
    required this.heroMuted,
    this.brightness = Brightness.dark,
  });
  final DashboardStyle style;
  final Brightness brightness;
  final Color bg, card, cardHigh, line, primary, onPrimary, good, warn, bad, muted, text, nav;
  // C 版營收大色塊
  final Color hero, heroTrack, heroMuted;

  // 小城外 logo：純黑底、金色（取自 logo）
  static const gold = StorePalette(
    style: DashboardStyle.gold,
    bg: Color(0xFF0A0A09),
    card: Color(0xFF161512),
    cardHigh: Color(0xFF211E19),
    line: Color(0xFF2B2822),
    primary: Color(0xFFD3B16E),
    onPrimary: Color(0xFF0A0A09),
    good: Color(0xFF7FC8A0),
    warn: Color(0xFFF0A35E),
    bad: Color(0xFFE58A7A),
    muted: Color(0xFF9C968A),
    text: Color(0xFFF2EEE6),
    nav: Color(0xFF100F0D),
    hero: Color(0xFF161512),
    heroTrack: Color(0xFF2B2822),
    heroMuted: Color(0xFF9C968A),
  );

  // 隱城 logo：墨綠底、香檳金線條（取自 logo）
  static const brand = StorePalette(
    style: DashboardStyle.brand,
    bg: Color(0xFF111A16),
    card: Color(0xFF19251F),
    cardHigh: Color(0xFF21302A),
    line: Color(0xFF2A3A33),
    primary: Color(0xFFCDBF98),
    onPrimary: Color(0xFF111A16),
    good: Color(0xFF8CCBA6),
    warn: Color(0xFFE9A866),
    bad: Color(0xFFEE8D80),
    muted: Color(0xFF98A69E),
    text: Color(0xFFEEF0EA),
    nav: Color(0xFF16211C),
    hero: Color(0xFF1D2A23),
    heroTrack: Color(0xFF131D18),
    heroMuted: Color(0xFFBDB9A4),
  );

  // 公版淺色（修改清單 #54，老闆 2026-12-07：跟手機設定自動切，也能自己選）：米白紙感底、古銅金重點。
  // 字的對比都過 WCAG AA（4.5:1）：主色、警示色在底色、卡片、輸入框上都 ≥ 4.5
  static const light = StorePalette(
    style: DashboardStyle.gold,
    brightness: Brightness.light,
    bg: Color(0xFFF4EFE6),
    card: Color(0xFFFCF9F3),
    cardHigh: Color(0xFFECE5D8),
    line: Color(0xFFDDD4C4),
    primary: Color(0xFF7D5E24),
    onPrimary: Color(0xFFFCF9F3),
    good: Color(0xFF2A6B4A),
    warn: Color(0xFF99500F),
    bad: Color(0xFFA93A2F),
    muted: Color(0xFF655E52),
    text: Color(0xFF1E1B16),
    nav: Color(0xFFF9F5EE),
    hero: Color(0xFFFCF9F3),
    heroTrack: Color(0xFFDDD4C4),
    heroMuted: Color(0xFF655E52),
  );

    /// 老闆 2026-10-14 晚上：隱城也改成黑金（brand 配色保留備用）
  static StorePalette forStore(String? storeName) => gold;
}

/// 外觀（修改清單 #54）：跟手機設定、固定深色、固定淺色。記在這支手機上
/// 沒選過＝深色（公版原本跟手機，老闆 2026-12-08 改成預設深色；兩家店照舊黑金），自己選了才換
enum ThemeChoice { system, dark, light }

/// 這次要用哪一套配色：照「外觀」的選擇，選「跟手機」就看手機現在是深色還是淺色
StorePalette paletteFor({required ThemeChoice choice, required Brightness platform}) {
  final light = choice == ThemeChoice.light || (choice == ThemeChoice.system && platform == Brightness.light);
  return light ? StorePalette.light : StorePalette.gold;
}

enum DashboardStyle { gold, brand }

/// 店家 logo（老闆 2026-10-14 提供，去背成透明 PNG）
/// 哪家店用哪個 logo 由資料庫的功能開關決定（0116 store_features.logo）
String? storeLogo(String? storeId) => AppConfig.selfSignup
    ? null // 公版那一份不帶兩家店的 logo（建置時也不打包，見 tool/build_demo.sh）
    : switch (StoreFeatures.ofStore(storeId).logo) {
        // 隱城的 logo 是香檳金細線，放在淺色底上看不到：淺色時換古銅色那一張（小城外的金色圓牌淺色底上看得清楚，不換）
        'yincheng' => AppColors.p.brightness == Brightness.light
            ? 'assets/logos/yincheng_light.png'
            : 'assets/logos/yincheng.png',
        'xcw' => 'assets/logos/xcw.png',
        _ => null,
      };

/// 全 App 的顏色；切換店家時由 main.dart 換成該店的配色
class AppColors {
  static StorePalette p = StorePalette.gold;
  static Color get bg => p.bg;
  static Color get card => p.card;
  static Color get cardHigh => p.cardHigh;
  static Color get line => p.line;
  static Color get primary => p.primary;
  static Color get onPrimary => p.onPrimary;
  static Color get good => p.good;
  static Color get warn => p.warn;
  static Color get bad => p.bad;
  static Color get muted => p.muted;
  static Color get text => p.text;

  /// 朱紅（取自掌櫃 logo 上那顆紅點，老闆 2026-12-17）：只標「等你處理」的小圓點和待辦數字，不當一般的強調色
  static Color get seal => p.brightness == Brightness.light ? const Color(0xFFB8372B) : const Color(0xFFC7402D);
}

/// 字級（2026-10-29 統一）：全 App 只用這幾種大小，畫面才整齊
/// micro 只給月曆格、時間軸這種很擠的格子用；一般文字最小 caption。
class AppType {
  static const double micro = 12; // 2026-11-12：10 在昏暗的吧台看不清楚，提高到最小可讀的 12（UI UX Pro Max 健檢）
  static const double caption = 12; // 補充說明、標籤
  static const double small = 14; // 次要文字、清單副標（2026-11-10：13 在昏暗的吧台偏小，放大一級）
  static const double body = 15; // 內文
  static const double title = 17; // 卡片標題、按鈕
  static const double heading = 20; // 區塊大標、重要數字
  static const double display = 26; // 統計數字
  static const double hero = 44; // 總覽最大的營收數字
}

/// 字體（老闆 2026-10-29：現代黑體、粗細對比）：英數用 Geist，中文用內建思源黑體（Noto Sans TC）。
/// 大數字用細體、標籤用中等粗細，靠粗細差拉出層次，不靠拉字距或加顏色。
class AppFont {
  static const family = 'Geist';
  static const cjk = 'NotoSansTC'; // 內建中文黑體（只含介面用字）
  static const hero = FontWeight.w300; // 營收大數字
  static const figure = FontWeight.w400; // 統計數字
  static const label = FontWeight.w500; // 小標籤、按鈕
  static const heading = FontWeight.w600; // 卡片標題

  /// 按鈕、標籤的 `textStyle` 會整個換掉預設樣式，沒寫字體就不是內建字型：
  /// 要等瀏覽器從網路補字，網路慢時按鈕只有外框、沒有字（操作驗收 2026-12-22）。用這個當底再 copyWith
  static const base = TextStyle(fontFamily: family, fontFamilyFallback: [cjk]);
}

/// 圓角（2026-10-29 統一）：xs 小色塊／進度條、sm 標籤／小按鈕、md 輸入框／按鈕、lg 卡片／面板
class AppRadius {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
}

/// 動態時間：狀態切換一律 180ms、減速曲線，安靜不搶戲
class AppMotion {
  static const Duration fast = Duration(milliseconds: 180);
  static const Curve curve = Curves.easeOutCubic;
}

/// 數字用等寬數字，上下對齊
const tabular = [FontFeature.tabularFigures()];

ThemeData buildTheme(StorePalette p) {
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: AppFont.family,
    fontFamilyFallback: const [AppFont.cjk],
    brightness: p.brightness,
    colorScheme: ColorScheme.fromSeed(seedColor: p.primary, brightness: p.brightness).copyWith(
      primary: p.primary,
      onPrimary: p.onPrimary,
      secondary: p.primary,
      surface: p.card,
      onSurface: p.text,
      error: p.bad,
      outlineVariant: p.line,
    ),
    scaffoldBackgroundColor: p.bg,
    dividerColor: p.line,
  );
  final minButton = AppConfig.selfSignup ? const Size(64, 44) : null;
  return base.copyWith(
    appBarTheme: AppBarTheme(backgroundColor: p.bg, surfaceTintColor: Colors.transparent, elevation: 0, centerTitle: false),
    dividerTheme: DividerThemeData(color: p.line),
    cardTheme: CardThemeData(
      // 公版：卡片跟上下的按鈕、文字切齊（Flutter 預設四邊各留 4，方案、匯出那幾頁左右都差一點；驗收 2026-12-22）
      margin: AppConfig.selfSignup ? EdgeInsets.zero : null,
      color: p.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg), side: BorderSide(color: p.line)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.cardHigh,
      // 用「底線型」邊框（線本身不畫）：有內容時標籤會留在框裡面。
      // 原本用外框型，標籤會浮到上緣、一半跑出框外（2026-11-10）
      border: const UnderlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)), borderSide: BorderSide.none),
      // 前後圖示固定 48：電腦上 Flutter 會縮成 40，搜尋欄的字就往下掉 4，跟放大鏡對不齊（手機本來就是 48；驗收 2026-12-22）
      prefixIconConstraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      suffixIconConstraints: const BoxConstraints(minWidth: 48, minHeight: 48),
    ),
    // 按鈕外形統一成圓角 md，跟右下角主按鈕、篩選鈕同一套（原本是 Material 預設的膠囊形，2026-11-10）
    // 公版：按鈕至少 44 高、手指點得到（修改清單 #40；兩家店照舊）
    materialTapTargetSize: AppConfig.selfSignup ? MaterialTapTargetSize.padded : null,
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(shape: _buttonShape, minimumSize: minButton)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(shape: _buttonShape, minimumSize: minButton)),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(shape: _buttonShape, minimumSize: minButton)),
    // 分段切換（列表／時間軸／座位圖…）：選到的用金色淡底＋金色字，跟篩選鈕一樣
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: const WidgetStatePropertyAll(_buttonShape),
        side: WidgetStatePropertyAll(BorderSide(color: p.line)),
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled)
            ? null
            : s.contains(WidgetState.selected)
                ? p.primary.withValues(alpha: 0.16)
                : Colors.transparent),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled)
            ? null
            : s.contains(WidgetState.selected)
                ? p.primary
                : p.text),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.nav,
      surfaceTintColor: Colors.transparent,
      // 公版（老闆 2026-12-17）：選到的那一頁不畫膠囊底色，改在最上面畫一條短金線；兩家店照舊
      indicatorColor: AppConfig.selfSignup ? Colors.transparent : p.primary.withValues(alpha: 0.16),
      indicatorShape: AppConfig.selfSignup ? _NavTopLine(p.primary) : null,
      iconTheme: WidgetStateProperty.resolveWith((s) =>
          IconThemeData(color: s.contains(WidgetState.selected) ? p.primary : p.muted)),
      labelTextStyle: WidgetStateProperty.resolveWith((s) => AppFont.base.copyWith(
          fontSize: AppType.caption,
          color: s.contains(WidgetState.selected) ? p.primary : p.muted,
          fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w400)),
    ),
    // 篩選按鈕不顯示打勾（選到的靠底色區分），寬度才不會被勾勾吃掉
    chipTheme: ChipThemeData(
      showCheckmark: false,
      backgroundColor: p.card,
      selectedColor: p.primary.withValues(alpha: 0.18),
      side: BorderSide(color: p.line),
      labelStyle: AppFont.base.copyWith(fontSize: AppType.small, color: p.text, fontWeight: AppFont.label),
      secondaryLabelStyle: AppFont.base.copyWith(fontSize: AppType.small, color: p.primary, fontWeight: AppFont.label),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm)),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: p.primary,
      foregroundColor: p.onPrimary,
      elevation: 2,
      highlightElevation: 4,
      extendedTextStyle: AppFont.base.copyWith(fontSize: AppType.body, fontWeight: AppFont.heading),
      extendedPadding: const EdgeInsets.symmetric(horizontal: 18),
      extendedSizeConstraints: const BoxConstraints.tightFor(height: 48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
    ),
    dialogTheme: DialogThemeData(backgroundColor: p.card, surfaceTintColor: Colors.transparent),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: p.card, surfaceTintColor: Colors.transparent),
    // 公版：選單、提示條跟卡片同一套圓角、底色（原本是 Material 預設的小直角、米白底；驗收 2026-12-22）；兩家店照舊
    popupMenuTheme: PopupMenuThemeData(
      color: p.cardHigh,
      surfaceTintColor: Colors.transparent,
      shape: AppConfig.selfSignup ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md), side: BorderSide(color: p.line)) : null,
    ),
    snackBarTheme: AppConfig.selfSignup
        ? SnackBarThemeData(
            backgroundColor: p.cardHigh,
            contentTextStyle: AppFont.base.copyWith(color: p.text, fontSize: AppType.body, height: 1.4),
            actionTextColor: p.primary,
            closeIconColor: p.muted,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md), side: BorderSide(color: p.line)),
          )
        : null,
    // 換頁：淡入＋微微上移（取代預設的放大縮小），手機上比較安靜
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: _FadeRiseTransitions(),
      TargetPlatform.iOS: _FadeRiseTransitions(),
      TargetPlatform.macOS: _FadeRiseTransitions(),
      TargetPlatform.windows: _FadeRiseTransitions(),
      TargetPlatform.linux: _FadeRiseTransitions(),
      TargetPlatform.fuchsia: _FadeRiseTransitions(),
    }),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: p.cardHigh, borderRadius: BorderRadius.circular(AppRadius.sm), border: Border.all(color: p.line)),
      textStyle: AppFont.base.copyWith(color: p.text, fontSize: AppType.caption),
      waitDuration: const Duration(milliseconds: 400),
    ),
  );
}

/// 下方分頁選到的記號（公版）：圖示上方、分頁列最上緣的一條短線
class _NavTopLine extends ShapeBorder {
  const _NavTopLine(this.color);
  final Color color;
  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;
  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => Path()..addRect(rect);
  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => Path()..addRect(rect);
  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    final line = Rect.fromCenter(center: Offset(rect.center.dx, rect.top - 11), width: 28, height: 2);
    canvas.drawRRect(RRect.fromRectAndRadius(line, const Radius.circular(1)), Paint()..color = color);
  }

  @override
  ShapeBorder scale(double t) => this;
}

const _buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)));

/// 每一頁外面要不要再包一層（公版：電腦上另外開的頁面置中一欄；main.dart 設定）
typedef PageWrap = Widget Function(BuildContext context, PageRoute<dynamic> route, Widget child);
PageWrap? pageWrap;

class _FadeRiseTransitions extends PageTransitionsBuilder {
  const _FadeRiseTransitions();
  @override
  Duration get transitionDuration => const Duration(milliseconds: 220);
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 180);
  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    final wrap = pageWrap;
    if (wrap != null) child = wrap(context, route, child);
    final a = CurvedAnimation(parent: animation, curve: AppMotion.curve, reverseCurve: Curves.easeInCubic);
    return FadeTransition(
      opacity: a,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.02), end: Offset.zero).animate(a),
        child: child,
      ),
    );
  }
}
