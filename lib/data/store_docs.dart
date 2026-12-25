// 店裡的文件庫（ops 0176，老闆 2026-11-30）：合約、報價單、保固、保險、證照…
// 純資料與計算（不依賴畫面）：文件、提醒日期、報價品項、比價、問答的回答。
import 'package:yincheng_ops/zg_now.dart';
import 'booking_assist.dart';
import 'purchase_items_math.dart' show QuoteLine;
import 'support_ticket.dart';

const docKinds = [
  'contract',
  'quote',
  'warranty',
  'insurance',
  'license',
  'other'
];
const docKindLabel = {
  'contract': '合約',
  'quote': '報價單',
  'warranty': '保固',
  'insurance': '保險',
  'license': '證照',
  'statement': '對帳單',
  'other': '其他',
};

/// 清單上能篩的種類：上傳時能選的（docKinds）加上信箱自動存進來的對帳單（ops 0249，老闆 2026-12-11）
/// 對帳單只從信件來，上傳和修改不能選，所以不放進 docKinds（公版的上傳畫面不變）
const docListKinds = [
  'contract',
  'quote',
  'warranty',
  'insurance',
  'license',
  'statement',
  'other'
];

/// 誰看得到（資料庫 visibility）
const docVisibilities = ['owner', 'manager', 'staff', 'all'];
const docVisibilityLabel = {
  'owner': '只有老闆',
  'manager': '老闆、店長',
  'staff': '正職以上',
  'all': '所有成員',
};
const docVisibilityHint = {
  'owner': '合約、保險、租金這類',
  'manager': '店長也要看的',
  'staff': '正職、調酒師也看得到（報價單）',
  'all': '含兼職（保固、操作說明）',
};

/// 依種類預設誰看得到；店長不能選「只有老闆」（選了自己也看不到）
String defaultDocVisibility(String kind, {required bool isOwner}) {
  final v = switch (kind) {
    'contract' || 'insurance' => 'owner',
    'quote' => 'staff',
    'warranty' => 'all',
    _ => 'manager',
  };
  return v == 'owner' && !isOwner ? 'manager' : v;
}

/// 可以上傳的檔案（跟資料庫檔案區 store-docs 允許的一樣）
const docFileTypes = {
  'pdf': 'application/pdf',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'webp': 'image/webp',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'xls': 'application/vnd.ms-excel',
  'docx':
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'csv': 'text/csv',
  'txt': 'text/plain',
};
const docPickAccept =
    '.pdf,.xlsx,.xls,.docx,.csv,.txt,image/jpeg,image/png,image/webp';
const docMaxBytes = 20 * 1024 * 1024;

/// 檔名的副檔名（小寫）；不支援回 null
String? docExtOf(String fileName) {
  final i = fileName.lastIndexOf('.');
  if (i < 0 || i == fileName.length - 1) return null;
  final e = fileName.substring(i + 1).toLowerCase();
  return docFileTypes.containsKey(e) ? e : null;
}

DateTime? _date(Object? v) => v == null ? null : DateTime.tryParse(v as String);

class StoreDoc {
  StoreDoc({
    required this.id,
    required this.storeId,
    required this.title,
    required this.kind,
    required this.visibility,
    required this.storagePath,
    this.fileName,
    this.mime,
    this.bytes,
    this.source = 'app',
    required this.status,
    this.error,
    this.summary,
    this.keyPoints = const [],
    this.vendorName,
    this.validUntil,
    this.pageCount,
    this.uploadedBy,
    required this.createdAt,
    this.queuedAt,
    this.period,
    this.sourceLink,
  });
  final String id;
  final String storeId;
  final String title;
  final String kind;
  final String visibility;
  final String storagePath;
  final String? fileName;
  final String? mime;
  final int? bytes;
  final String source;
  final String status; // pending／reading／ready／failed
  final String? error;
  final String? summary;
  final List<String> keyPoints;
  final String? vendorName;
  final DateTime? validUntil;
  final int? pageCount;
  final String? uploadedBy;
  final DateTime createdAt;

  /// 實際入庫時間（ops 0316）。信件的 createdAt 是收信時間，可能比這次匯入早好幾年。
  final DateTime? queuedAt;

  /// 對帳單是哪個月的（每月 1 號；ops 0249）。一般文件是 null
  final DateTime? period;

  /// 從信件存進來的原信件連結（Gmail；ops 0249）
  final String? sourceLink;

  bool get reading => status == 'reading' || status == 'pending';

  /// 上傳超過 3 分鐘還沒開始讀（AI 次數用完、讀的請求沒送到）：不要一直轉圈，給「重新讀」（CR-AI-21）
  bool stalled([DateTime? now]) =>
      status == 'pending' && (now ?? zgNow()).difference(queuedAt ?? createdAt) > const Duration(minutes: 3);
  bool get failed => status == 'failed';
  bool get isImage => (mime ?? '').startsWith('image/');
  bool get isStatement => kind == 'statement';
  bool get fromEmail => source == 'email';

  /// 原信件連結只認 Gmail 網址（資料庫也只收這種）
  String? get mailLink =>
      sourceLink != null && sourceLink!.startsWith('https://mail.google.com/')
          ? sourceLink
          : null;
  String get kindLabel => docKindLabel[kind] ?? '其他';
  String get visibilityLabel => docVisibilityLabel[visibility] ?? visibility;

  factory StoreDoc.fromJson(Map<String, dynamic> r) => StoreDoc(
        id: r['id'] as String,
        storeId: r['store_id'] as String,
        title: r['title'] as String,
        kind: r['kind'] as String? ?? 'other',
        visibility: r['visibility'] as String,
        storagePath: r['storage_path'] as String,
        fileName: r['file_name'] as String?,
        mime: r['mime'] as String?,
        bytes: (r['bytes'] as num?)?.toInt(),
        source: r['source'] as String? ?? 'app',
        status: r['status'] as String? ?? 'pending',
        error: r['error'] as String?,
        summary: r['summary'] as String?,
        keyPoints: [
          for (final x in (r['key_points'] as List? ?? const [])) x as String
        ],
        vendorName: r['vendor_name'] as String?,
        validUntil: _date(r['valid_until']),
        pageCount: (r['page_count'] as num?)?.toInt(),
        uploadedBy: r['uploaded_by'] as String?,
        createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
        queuedAt: _date(r['queued_at'])?.toLocal(),
        period: _date(r['period']),
        sourceLink: r['source_link'] as String?,
      );
}

/// 對帳單的排序：月份新的在上面；同一個月照存進來的時間
int compareStatements(StoreDoc a, StoreDoc b) {
  final pa = a.period ?? DateTime(a.createdAt.year, a.createdAt.month);
  final pb = b.period ?? DateTime(b.createdAt.year, b.createdAt.month);
  final c = pb.compareTo(pa);
  return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
}

/// 對帳單的月份文字：2026年11月
String statementMonthText(StoreDoc d) {
  final p = d.period ?? DateTime(d.createdAt.year, d.createdAt.month);
  return '${p.year}年${p.month}月';
}

/// 全部清單裡對帳單收成一列：份數、最新那份（沒有對帳單回 null）
({int count, StoreDoc latest})? statementGroup(List<StoreDoc> docs) {
  final s = [for (final d in docs) if (d.isStatement) d]..sort(compareStatements);
  return s.isEmpty ? null : (count: s.length, latest: s.first);
}

class DocDate {
  DocDate(
      {this.id,
      required this.docId,
      required this.label,
      required this.dueDate,
      this.remindDays = 30,
      this.done = false,
      this.source = 'manual'});
  final int? id;
  final String docId;
  final String label;
  final DateTime dueDate;
  final int remindDays;
  final bool done;
  final String source;

  factory DocDate.fromJson(Map<String, dynamic> r) => DocDate(
        id: (r['id'] as num?)?.toInt(),
        docId: r['doc_id'] as String,
        label: r['label'] as String,
        dueDate: DateTime.parse(r['due_date'] as String),
        remindDays: (r['remind_days'] as num?)?.toInt() ?? 30,
        done: r['done_at'] != null,
        source: r['source'] as String? ?? 'manual',
      );

  Map<String, dynamic> toSave() => {
        'label': label,
        'due_date':
            '${dueDate.year.toString().padLeft(4, '0')}-${dueDate.month.toString().padLeft(2, '0')}-${dueDate.day.toString().padLeft(2, '0')}',
        'remind_days': remindDays,
        'done': done,
      };

  DocDate copyWith(
          {String? label, DateTime? dueDate, int? remindDays, bool? done}) =>
      DocDate(
          id: id,
          docId: docId,
          label: label ?? this.label,
          dueDate: dueDate ?? this.dueDate,
          remindDays: remindDays ?? this.remindDays,
          done: done ?? this.done,
          source: source);

  /// 還有幾天（今天＝0，過了是負的）
  int daysLeft(DateTime today) =>
      DateTime(dueDate.year, dueDate.month, dueDate.day)
          .difference(DateTime(today.year, today.month, today.day))
          .inDays;
}

class DocQuoteItem {
  DocQuoteItem(
      {required this.docId,
      required this.itemName,
      this.unit,
      this.unitPrice,
      this.note});
  final String docId;
  final String itemName;
  final String? unit;
  final double? unitPrice;
  final String? note;

  factory DocQuoteItem.fromJson(Map<String, dynamic> r) => DocQuoteItem(
        docId: r['doc_id'] as String,
        itemName: r['item_name'] as String,
        unit: r['unit'] as String?,
        unitPrice: r['unit_price'] == null
            ? null
            : (r['unit_price'] as num).toDouble(),
        note: r['note'] as String?,
      );

  Map<String, dynamic> toSave() => {
        'item_name': itemName,
        'unit': unit,
        'unit_price': unitPrice,
        'note': note
      };
}

/// 快到期的日期（沒完成、在提醒範圍內或 [withinDays] 天內、過期 30 天內），近的排前面
List<(DocDate, StoreDoc)> upcomingDocDates(
    List<DocDate> dates, List<StoreDoc> docs, DateTime today,
    {int withinDays = 60}) {
  final byId = {for (final d in docs) d.id: d};
  final out = <(DocDate, StoreDoc)>[];
  for (final x in dates) {
    final doc = byId[x.docId];
    if (doc == null || x.done) continue;
    final left = x.daysLeft(today);
    if (left < -30) continue;
    if (left <= withinDays || left <= x.remindDays) out.add((x, doc));
  }
  out.sort((a, b) => a.$1.dueDate.compareTo(b.$1.dueDate));
  return out;
}

String daysLeftText(int left) => left == 0
    ? '今天'
    : left > 0
        ? '還有 $left 天'
        : '已經過了 ${-left} 天';

// ---------------------------------------------------------------------
// 比價：報價單的品項＋最近的進貨價格，照品名對在一起
// ---------------------------------------------------------------------
String normItemName(String s) => s
    .toLowerCase()
    .replaceAll(
        RegExp(r'\d+(\.\d+)?\s*(ml|cl|l|公升|毫升|入|瓶|箱|g|kg|公斤|斤)(?![a-z])',
            caseSensitive: false),
        '')
    .replaceAll(RegExp(r"[\s\-_.·・()（）\[\]【】/，,'’]"), '');

/// 品名裡寫的容量／重量，換成 ml 或 g（沒寫回 null）。700ml、0.7L、70cl 都是 700ml
String? itemCapacity(String s) {
  final m = RegExp(r'(\d+(?:\.\d+)?)\s*(ml|毫升|cl|l|公升|kg|公斤|g|公克|斤)(?![a-z])', caseSensitive: false).firstMatch(s);
  if (m == null) return null;
  final v = double.parse(m.group(1)!);
  final (n, u) = switch (m.group(2)!.toLowerCase()) {
    'ml' || '毫升' => (v, 'ml'),
    'cl' => (v * 10, 'ml'),
    'l' || '公升' => (v * 1000, 'ml'),
    'kg' || '公斤' => (v * 1000, 'g'),
    '斤' => (v * 600, 'g'),
    _ => (v, 'g'),
  };
  return '${n.round()}$u';
}

/// 兩個品名算不算同一樣東西：去掉容量、符號後一樣，或短的那個（至少 3 個字）整個出現在長的裡面
bool sameItem(String a, String b) {
  // 兩邊都寫了容量、而且不一樣：不同的東西（700ml 跟 1000ml 不能比，Codex P2）
  final ca = itemCapacity(a), cb = itemCapacity(b);
  if (ca != null && cb != null && ca != cb) return false;
  final x = normItemName(a), y = normItemName(b);
  if (x.isEmpty || y.isEmpty) return false;
  if (x == y) return true;
  final (s, l) = x.length <= y.length ? (x, y) : (y, x);
  return s.length >= 3 && l.contains(s);
}

class QuoteOffer {
  QuoteOffer(
      {required this.vendor,
      required this.price,
      this.unit,
      this.docId,
      this.docTitle,
      this.date,
      this.fromPurchase = false});
  final String vendor;
  final double price;
  final String? unit;
  final String? docId; // 報價單
  final String? docTitle;
  final DateTime? date; // 進貨日期
  final bool fromPurchase;
}

class QuoteCompare {
  QuoteCompare(this.name, this.offers);
  final String name;
  final List<QuoteOffer> offers; // 便宜到貴
  QuoteOffer get cheapest => offers.first;
  double get saving =>
      offers.length < 2 ? 0 : offers.last.price - offers.first.price;

  /// 最近一次進貨比最便宜的報價貴多少（沒有進貨或進貨就是最便宜的回 0）
  double get overpay {
    final p = offers.where((o) => o.fromPurchase).toList();
    if (p.isEmpty) return 0;
    final q = offers.where((o) => !o.fromPurchase).toList();
    if (q.isEmpty) return 0;
    final d = p.first.price - q.first.price;
    return d > 0 ? d : 0;
  }

  /// 這個品項的單位（「瓶」「700ml」），各家都沒寫就是 null
  String? get unit {
    for (final o in offers) {
      final u = o.unit?.trim();
      if (u != null && u.isNotEmpty) return u;
    }
    return null;
  }

  /// 「最近一次進貨比最便宜的報價貴 $90／瓶」（試用報告 2026-12-02：只寫「進貨貴 90」看不懂跟誰比、單位是什麼）
  String overpayText(String Function(double) money) =>
      '最近一次進貨比最便宜的報價貴 ${money(overpay)}${unit == null ? '' : '／$unit'}';
}

String _normUnit(String? u) => (u ?? '').trim().toLowerCase();

/// 單位能不能比：一樣，或其中一邊沒寫（Codex P2：一瓶 40 跟一箱 460 不能比）
bool sameUnit(String? a, String? b) {
  final x = _normUnit(a), y = _normUnit(b);
  return x.isEmpty || y.isEmpty || x == y;
}

/// 只列「至少有一份報價單」的品項；品名一樣、單位能比的才放一起；每個品項：各報價單的價格＋最近一次進貨價（同一家廠商只留最便宜的報價）
List<QuoteCompare> compareQuotes(
    List<DocQuoteItem> items, List<StoreDoc> docs, List<QuoteLine> purchases) {
  final docById = {for (final d in docs) d.id: d};
  final groups = <String, List<QuoteOffer>>{};
  final names = <String, String>{};
  final units = <String, String?>{};
  var seq = 0;
  for (final it in items) {
    final price = it.unitPrice;
    final doc = docById[it.docId];
    if (price == null || price <= 0 || doc == null) continue;
    if (normItemName(it.itemName).isEmpty) continue;
    final key = groups.keys.firstWhere((k) => sameItem(names[k]!, it.itemName) && sameUnit(units[k], it.unit),
        orElse: () => '${seq++}');
    names.putIfAbsent(key, () => it.itemName.trim());
    if ((units[key] ?? '').isEmpty) units[key] = it.unit;
    groups.putIfAbsent(key, () => []).add(QuoteOffer(
        vendor: doc.vendorName ?? doc.title,
        price: price,
        unit: it.unit,
        docId: doc.id,
        docTitle: doc.title));
  }
  // 最近一次進貨（同一個品項只看最新那一筆）
  final latest = <String, QuoteLine>{};
  for (final l in purchases) {
    final p = l.unitPrice;
    if (p == null || p <= 0 || l.qty <= 0) continue;
    for (final k in groups.keys) {
      if (!sameItem(names[k]!, l.name) || !sameUnit(units[k], l.unit)) continue;
      final cur = latest[k];
      // 同一天進兩次：看登記時間，後面那一筆才是最近的（Codex P2）
      if (cur == null || l.date.isAfter(cur.date) ||
          (l.date == cur.date && l.at != null && (cur.at == null || l.at!.isAfter(cur.at!)))) {
        latest[k] = l;
      }
    }
  }
  final out = <QuoteCompare>[];
  for (final e in groups.entries) {
    final best = <String, QuoteOffer>{};
    for (final o in e.value) {
      final v = best[o.vendor];
      if (v == null || o.price < v.price) best[o.vendor] = o;
    }
    final offers = [...best.values];
    final l = latest[e.key];
    if (l != null) {
      offers.add(QuoteOffer(
          vendor: l.vendor ?? '最近進貨',
          price: l.unitPrice!,
          unit: l.unit,
          date: l.date,
          fromPurchase: true));
    }
    offers.sort((a, b) => a.price.compareTo(b.price));
    out.add(QuoteCompare(names[e.key]!, offers));
  }
  // 能省最多的排前面，再照品名
  out.sort((a, b) {
    final c = b.overpay.compareTo(a.overpay);
    if (c != 0) return c;
    final s = b.saving.compareTo(a.saving);
    return s != 0 ? s : a.name.compareTo(b.name);
  });
  return out;
}

// ---------------------------------------------------------------------
// 問答
// ---------------------------------------------------------------------
class DocSource {
  DocSource(
      {required this.kind,
      this.docId,
      required this.title,
      this.page,
      this.quote});
  final String kind; // doc／purchases
  final String? docId;
  final String title;
  final int? page;
  final String? quote;
  factory DocSource.fromJson(Map<String, dynamic> r) => DocSource(
        kind: r['kind'] as String? ?? 'doc',
        docId: r['doc_id'] as String?,
        title: r['title'] as String? ?? '',
        page: (r['page'] as num?)?.toInt(),
        quote: r['quote'] as String?,
      );
  String get label => page != null ? '$title 第 $page 頁' : title;
}

class DocAnswer {
  DocAnswer(this.answer, this.sources, {this.demoLabel, this.proposal, this.target, this.ticket});
  final String answer;
  final List<DocSource> sources;
  /// 示範版回答上方的標示（沒給＝「示範回答・數字是範例」；照這家店自己的資料算的另外標）
  final String? demoLabel;

  /// 公版 AI 助理說要改設定（老闆 2026-12-08）：改前 → 改後，按確認才改
  final AssistReply? proposal;

  /// 改哪一種：booking＝訂位設定、shift＝排班設定
  final String? target;

  /// 掌櫃客服寫好的需求單（第 3 輪）：店家看過、按「送出」才寄
  final SupportTicket? ticket;
}

/// Edge Function assistant 的回答 → DocAnswer；不是 ok 回 null（由呼叫的地方丟錯）
DocAnswer? assistantAnswerFromJson(Object? d) {
  if (d is! Map || d['ok'] != true) return null;
  final kind = d['kind'];
  // 要改訂位／排班設定：列出改前 → 改後，按確認才由 App 用自己的身分寫
  if (kind == 'booking' || kind == 'shift' || kind == 'fix') {
    final reply = AssistReply.fromJson({...Map<String, dynamic>.from(d), 'reply': d['answer']});
    return DocAnswer(reply.reply, const [], proposal: reply, target: kind as String);
  }
  final sources = [
    for (final x in (d['sources'] as List? ?? const [])) DocSource.fromJson(Map<String, dynamic>.from(x as Map))
  ];
  return DocAnswer(d['answer'] as String, sources,
      ticket: kind == 'ticket' ? SupportTicket.fromJson(d['ticket']) : null);
}

class DocAskError implements Exception {
  DocAskError(this.message);
  final String message;
  @override
  String toString() => message;
}

String fileSizeText(int? bytes) {
  if (bytes == null) return '';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}
