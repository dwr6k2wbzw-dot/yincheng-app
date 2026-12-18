/// 掌櫃客服第 3 輪（老闆 2026-12-15，只在公版）：附照片、截圖問客服；客服幫你寫需求單，你看過按「送出」。
/// 純資料：送給 Edge Function assistant 的內容、回答裡的需求單、送出前檢查、帶給下一題的對話紀錄。
library;

import 'platform_wish.dart';

/// 一題最多附幾張圖
const supportImageMax = 3;

/// 需求單的標題、內容最多幾個字（跟許願單同一張表、同一套數字）
const supportTicketTitleMax = platformWishTitleMax;
const supportTicketBodyMax = platformWishBodyMax;

/// 客服寫好的需求單（雲端回 kind＝ticket 時附的）
class SupportTicket {
  const SupportTicket({required this.kind, required this.title, required this.body, this.screen});

  /// feature＝功能、bug＝問題
  final String kind;
  final String title;
  final String body;

  /// 在哪個分頁遇到的（總覽、營收…）；null＝跟分頁無關
  final String? screen;

  /// 讀不懂（沒有標題也沒有內容）回 null
  static SupportTicket? fromJson(Object? j) {
    if (j is! Map) return null;
    final title = j['title'] is String ? (j['title'] as String).trim() : '';
    final body = j['body'] is String ? (j['body'] as String).trim() : '';
    if (title.isEmpty && body.isEmpty) return null;
    final screen = j['screen'] is String ? (j['screen'] as String).trim() : '';
    return SupportTicket(
      kind: j['kind'] == wishKindBug ? wishKindBug : wishKindFeature,
      title: _clip(title, supportTicketTitleMax),
      body: _clip(body, supportTicketBodyMax),
      screen: screen.isEmpty ? null : screen,
    );
  }
}

String _clip(String s, int max) => s.length > max ? s.substring(0, max) : s;

/// 送出前檢查（資料庫 support_ticket_create 也擋同一套）；沒問題回 (null, null)
(String?, String?) validateSupportTicket(String title, String body) {
  final t = title.trim(), b = body.trim();
  return (
    t.isEmpty
        ? '請寫一個標題'
        : t.length > supportTicketTitleMax
            ? '標題最多 $supportTicketTitleMax 個字'
            : null,
    b.isEmpty
        ? '請寫內容'
        : b.length > supportTicketBodyMax
            ? '內容最多 $supportTicketBodyMax 個字'
            : null,
  );
}

/// 帶給下一題的對話紀錄裡，這一則寫了需求單、送了沒（sent：true 已送出、false 沒有送、null 還沒送）
String supportTicketHistoryNote(String title, bool? sent) =>
    '（寫了需求單：${title.trim()}，${switch (sent) {
      true => '已送出',
      false => '沒有送',
      null => '還沒送',
    }}）';

/// 附的圖：選圖回來的 data URL（data:image/jpeg;base64,...）→ 送給雲端的 {media_type, data}
Map<String, String> assistantImage(String dataUrl) {
  final comma = dataUrl.indexOf(',');
  final head = comma < 0 ? '' : dataUrl.substring(0, comma);
  final type = RegExp(r'^data:(image/[a-z+.-]+)').firstMatch(head)?.group(1) ?? 'image/jpeg';
  return {'media_type': type, 'data': dataUrl.substring(comma + 1)};
}

/// 有附圖的那一題：帶給下一題時寫附了幾張（圖不再送一次）
String questionWithImageNote(String q, int images) =>
    images == 0 ? q : '（附了 $images 張圖片）$q';

/// 只附圖、沒打字時送給雲端的問題
const imageOnlyQuestion = '請看我附的圖片';

/// 問 Edge Function assistant 的內容。新的欄位有設才放，兩家店送的跟以前一模一樣
Map<String, dynamic> assistantRequestBody({
  required String storeId,
  required String question,
  required List<(String, String)> history,
  List<String> routes = const [],
  String? help,
  String? screen,
  bool tickets = false,
  List<Map<String, String>> images = const [],
  String? docId,
}) =>
    {
      'store_id': storeId,
      'question': question,
      'history': [for (final h in history) {'q': h.$1, 'a': h.$2}],
      if (routes.isNotEmpty) 'routes': routes,
      if (help != null) 'help': help,
      if (screen != null) 'screen': screen,
      if (tickets) 'tickets': true,
      if (images.isNotEmpty) 'images': images,
      // 「問這份」的文件（CR-AI-22）
      if (docId != null) 'doc_id': docId,
    };
