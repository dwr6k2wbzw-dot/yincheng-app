// 僅用 --target 載入。獨立預覽不連資料庫、不啟動登入。
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:web/web.dart' as web;
import 'package:yincheng_ops/data/open_api.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/open_api_screen.dart';
import 'package:yincheng_ops/theme.dart';

void main() {
  final palette = Uri.base.queryParameters['theme'] == 'light' ? StorePalette.light : StorePalette.gold;
  AppColors.p = palette;
  final embedded = web.window.parent != web.window;
  final m = Membership(storeId: 'preview-open-api', storeName: '漫步咖啡', role: Role.owner, displayName: '老闆');
  const locale = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant', countryCode: 'TW');
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    title: '掌燈開放平台・老闆示範版',
    locale: locale,
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: const [locale],
    theme: buildTheme(palette),
    // 只有嵌入式預覽器會浮出提問框。讓操作按鈕和提示都能捲到提問框上方。
    builder: (context, child) {
      if (!embedded) return child!;
      final size = MediaQuery.sizeOf(context);
      final inset = size.width < 600 ? 166.0 : 86.0;
      return ColoredBox(
        color: palette.bg,
        child: Padding(
          padding: EdgeInsets.only(bottom: inset.clamp(0.0, size.height * .35).toDouble()),
          child: child,
        ),
      );
    },
    home: OpenApiScreen(membership: m, client: OpenApiClient.demo(m.storeId)),
  ));
}
