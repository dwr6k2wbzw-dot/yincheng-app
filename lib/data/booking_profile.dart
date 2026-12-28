import 'package:yincheng_ops/zg_now.dart';
/// 低消說明在編輯畫面上的寫法：存的是 {amount}，老闆看到、打的是〔金額〕（第四批驗收 2026-12-03：看不懂 {amount}）
const minAmountMark = '〔金額〕';
String minTextForEdit(String stored) => stored.replaceAll('{amount}', minAmountMark);
/// 存檔時把〔金額〕換回 {amount}；自己打的【金額】[金額]（金額）這類長得像的括號也認得（BIZ-1218 #21：手打了【金額】，客人頁照字顯示）
String minTextForSave(String edited) =>
    edited.replaceAll(RegExp(r'[〔【\[［{｛(（「『〈《]\s*金額\s*[〕】\]］}｝)）」』〉》]'), '{amount}');

/// 訂位頁上每家店自己的樣子（ops 0135 booking_profiles；0145 起 logo、封面照可以自己上傳）。
/// 老闆、店長能改（ops 0374）；客人看到的是訂位頁讀資料庫的這一份。
class BookingProfile {
  static const langsAll = ['zh', 'en', 'ja'];
  static const langNames = {'zh': '中文', 'en': 'English', 'ja': '日本語'};
  // 訂位頁配色（ops 0214，修改清單 #54）：dark＝黑金（原本的樣子）
  static const themes = ['dark', 'light', 'forest', 'wine'];
  static const themeNames = {'dark': '黑金', 'light': '米白', 'forest': '墨綠', 'wine': '酒紅'};

  final List<String> langs; // 一定有 zh
  final Map<String, String> title; // 大標（沒填＝訂位設定的店名）
  final Map<String, String> shortName; // 簡稱（姊妹店卡片用）
  final Map<String, String> intro; // 一句話介紹
  final Map<String, String> address; // 外語地址（中文用訂位設定的地址）
  final Map<String, String> directions; // 外語交通說明
  final int? minSpend;
  final Map<String, String> minSpendText; // {amount} 會換成「每人 800 元」
  final List<BookingInfoRow> infoRows;
  final String? logoUrl; // 內建檔名（logo-xcw.png）或上傳的路徑（{店的 id}/logo-xxxx.png）
  final String? heroUrl;
  final String? heroPos; // 封面照取景，例「22% 45%」
  final String? sisterStoreId;

  /// 訂位頁配色（ops 0214）。null＝資料庫還沒有這一欄：畫面不顯示配色、存檔也不送
  final String? theme;

  const BookingProfile({
    this.langs = const ['zh'],
    this.title = const {},
    this.shortName = const {},
    this.intro = const {},
    this.address = const {},
    this.directions = const {},
    this.minSpend,
    this.minSpendText = const {},
    this.infoRows = const [],
    this.logoUrl,
    this.heroUrl,
    this.heroPos,
    this.sisterStoreId,
    this.theme,
  });

  /// 中文簡稱換成 [zh]（空白＝拿掉）；其他欄位照舊。掌櫃的簡稱改在「店家資料」（老闆 2026-12-15：店名只在一個地方改）
  BookingProfile withZhShortName(String zh) => BookingProfile(
        langs: langs,
        title: title,
        shortName: {...shortName}..remove('zh')..addAll({if (zh.trim().isNotEmpty) 'zh': zh.trim()}),
        intro: intro,
        address: address,
        directions: directions,
        minSpend: minSpend,
        minSpendText: minSpendText,
        infoRows: infoRows,
        logoUrl: logoUrl,
        heroUrl: heroUrl,
        heroPos: heroPos,
        sisterStoreId: sisterStoreId,
        theme: theme,
      );

  static Map<String, String> _texts(Object? v) => {
        if (v is Map)
          for (final e in v.entries)
            if (e.value is String && (e.value as String).isNotEmpty) e.key as String: e.value as String,
      };

  factory BookingProfile.fromRow(Map<String, dynamic> r) => BookingProfile(
        langs: [for (final l in (r['langs'] as List? ?? const ['zh'])) l as String],
        title: _texts(r['title']),
        shortName: _texts(r['short_name']),
        intro: _texts(r['intro']),
        address: _texts(r['address_i18n']),
        directions: _texts(r['directions_i18n']),
        minSpend: (r['min_spend'] as num?)?.toInt(),
        minSpendText: _texts(r['min_spend_text']),
        infoRows: [
          for (final x in (r['info_rows'] as List? ?? const []))
            if (x is Map) BookingInfoRow(label: _texts(x['label']), text: _texts(x['text'])),
        ],
        logoUrl: r['logo_url'] as String?,
        heroUrl: r['hero_url'] as String?,
        heroPos: r['hero_pos'] as String?,
        sisterStoreId: r['sister_store_id'] as String?,
        theme: r.containsKey('theme') ? (themes.contains(r['theme']) ? r['theme'] as String : 'dark') : null,
      );

  /// 存進資料庫的欄位（只存開著的語言的文字；沒開的語言不留，訂位頁也不會顯示）
  Map<String, dynamic> toRow() {
    Map<String, String> keep(Map<String, String> m) => {
          for (final e in m.entries)
            if (langs.contains(e.key) && e.value.trim().isNotEmpty) e.key: e.value.trim(),
        };
    return {
      'langs': [for (final l in langsAll) if (l == 'zh' || langs.contains(l)) l],
      'title': keep(title),
      'short_name': keep(shortName),
      'intro': keep(intro),
      'address_i18n': keep({...address}..remove('zh')),
      'directions_i18n': keep({...directions}..remove('zh')),
      'min_spend': minSpend,
      'min_spend_text': keep(minSpendText),
      'info_rows': [
        for (final row in infoRows)
          if ((row.label['zh'] ?? '').trim().isNotEmpty) {'label': keep(row.label), 'text': keep(row.text)},
      ],
      'logo_url': logoUrl,
      'hero_url': heroUrl,
      'hero_pos': heroPos,
      'sister_store_id': sisterStoreId,
      if (theme != null) 'theme': theme,
    };
  }
}

class BookingInfoRow {
  final Map<String, String> label; // 標題（中文必填，12 字以內）
  final Map<String, String> text; // 內容（300 字以內）
  const BookingInfoRow({this.label = const {}, this.text = const {}});
}

/// 老闆自己上傳的圖（ops 0145）：{店的 id}/logo-xxxx.png、{店的 id}/hero-xxxx.jpg
final _uploaded = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/(logo|hero)-[a-z0-9]{6,40}\.(png|jpg|jpeg|webp)$');
final _builtin = RegExp(r'^[a-z0-9][a-z0-9-]{0,60}\.(png|jpg|jpeg|webp)$');

bool isUploadedBookingAsset(String? path) => path != null && _uploaded.hasMatch(path);

/// 圖片的網址：上傳的在公開檔案區，內建的在訂位頁那裡；其他（格式不對）＝null
String? bookingAssetUrl(String? path, {required String supabaseUrl, required String bookBase}) {
  if (path == null || path.isEmpty) return null;
  if (_uploaded.hasMatch(path)) return '$supabaseUrl/storage/v1/object/public/booking-assets/$path';
  if (_builtin.hasMatch(path)) return '$bookBase$path';
  return null;
}

/// 新上傳的檔名：{店的 id}/{logo|hero}-{時間＋亂數}.{副檔名}（每次換圖都是新檔名，不覆蓋舊的）
String newBookingAssetPath(String storeId, String kind, String ext, {DateTime? now, int? salt}) {
  final t = (now ?? zgNow()).millisecondsSinceEpoch.toRadixString(36);
  final r = (salt ?? zgNow().microsecond * 7919).toRadixString(36);
  return '$storeId/$kind-$t$r.$ext';
}

/// 封面照取景「22% 45%」⇄ (0.22, 0.45)
(double, double) parseHeroPos(String? s) {
  final m = RegExp(r'^(\d{1,3})% (\d{1,3})%$').firstMatch(s ?? '');
  if (m == null) return (0.5, 0.5);
  return ((int.parse(m[1]!) / 100).clamp(0, 1).toDouble(), (int.parse(m[2]!) / 100).clamp(0, 1).toDouble());
}

String heroPosText(double x, double y) => '${(x * 100).round()}% ${(y * 100).round()}%';

/// 公版加到手機桌面的圖示（老闆 2026-12-08）：只用店家在「訂位頁的樣子」自己上傳的 logo
/// （內建的圖是獨立建置那兩份的，不拿來用）；沒有＝null
String? homeIconLogoUrl(BookingProfile? p, {required String supabaseUrl}) {
  final path = p?.logoUrl;
  if (!isUploadedBookingAsset(path)) return null;
  return bookingAssetUrl(path, supabaseUrl: supabaseUrl, bookBase: '');
}
