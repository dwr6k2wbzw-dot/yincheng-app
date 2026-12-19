// 手動指定 --target 才會使用。只有示範資料，不會啟動登入、推播或連到後端。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/community.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/community_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/content_width_limit.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final params = Uri.base.queryParameters;
  final palette = params['theme'] == 'light' ? StorePalette.light : StorePalette.gold;
  AppColors.p = palette;
  final m = Membership(storeId: 'preview-community', storeName: '漫步咖啡', role: Role.owner, displayName: '老闆');
  Uint8List? sample;
  try {
    final bytes = await rootBundle.load('tool/preview/pastry.jpg');
    sample = Uint8List.sublistView(bytes);
  } catch (_) {
    // 若未包含示範圖，仍可正常發文及從裝置選圖。
  }
  final api = DemoCommunityApi.preview(m, Uri.base, samplePhoto: sample);
  if (params['cm'] != 'join') {
    await api.join(m.storeId,
        name: '漫步咖啡', area: '台北市大同區', kind: 'cafe', intro: '老街裡的手沖咖啡與手工甜點', rulesVersion: DemoCommunityApi.rulesVersion);
  }
  runApp(AppScope(
      state: AppState(DemoRepository()),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        title: '掌櫃商圈・示範版',
        locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant', countryCode: 'TW'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant', countryCode: 'TW')],
        theme: buildTheme(palette),
        builder: (_, child) => ContentWidthLimit(maxWidth: saasColumnWidth, child: child!),
        home: CommunityScreen(membership: m, api: api),
      )));
}
