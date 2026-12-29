import 'dart:convert';

import '../config.dart';
import 'models.dart' show isSameBizDay;
import 'biz_cutoff.dart';

/// 訂位（0050）：客人在公開訂位頁訂、員工在 App 管理
class ReservationSettings {
  final String storeId;
  final String slug;
  final bool enabled;
  final String displayName;
  final String firstSlot; // HH:mm
  final String lastSlot;
  final int slotMinutes;
  final int maxGuestsPerSlot;
  final int maxParty;
  final int daysAhead;
  final String sameDayCutoff; // HH:mm
  final String? contactNote;
  // 0052 每天名額（null＝不限）、大桌、每週公休、未到幾次擋線上訂位
  final int? maxGroupsPerDay;
  final int? maxGuestsPerDay;
  final int largePartySize;
  final int? maxLargePerDay;
  final List<int> closedWeekdays; // 1＝週一 … 7＝週日
  final int noshowBlockCount; // 0＝不擋
  // 0054 自訂時段清單（空的＝照第一～最後每 N 分鐘）、地址、電話
  final List<String> slotTimes;
  final String? address;
  final String? phone;
  // 0063 依星期另設時段（1＝週一…7＝週日；沒設的照 slots）
  final Map<int, List<String>> weekdaySlotTimes;
  // ops 0151：10 分鐘內最多幾筆網路訂位（防止被灌爆；資料庫還沒有這一欄時是 null，畫面不顯示、存檔不送）
  final int? webBurstLimit;
  // ops 0173：「其他店家資訊」的英文、日文（沒填＝訂位頁、確認信顯示中文）；資料庫還沒有這一欄時是 null（畫面不顯示、存檔不送）
  final Map<String, String>? contactNoteI18n;
  // ops 0219（掌櫃功能測試 2026-12-08）：每個時段最多幾組（null＝不限）、公版超過幾分鐘沒到自動標未到（null＝不自動）。
  // 資料庫還沒有這兩欄時 *Supported 是 false：畫面不顯示、存檔不送
  final int? maxGroupsPerSlot;
  final bool slotLimitSupported;
  final int? autoNoshowMinutes;
  final bool autoNoshowSupported;
  // ops 0364（第 5 批 B-24）：老闆按了「今天先不收網路訂位」的那個營業日；過了那天自動恢復
  final DateTime? webOffOn;
  final bool todayOffSupported;
  // ops 0365（第 6 批 B-26）：線上訂位至少要提早幾分鐘（null＝不限）。[selfServiceSupported]＝資料庫已經更新到 0365：
  // 店長也能停收今天、特殊日期可以只關幾個時段、客人自己改時間
  final int? webNoticeMinutes;
  final bool selfServiceSupported;
  final String? updatedAtRaw; // 讀到的時候是哪一版；存的時候帶著，別人剛改過就不會蓋掉（B-15）
  const ReservationSettings({
    required this.storeId,
    required this.slug,
    required this.enabled,
    required this.displayName,
    required this.firstSlot,
    required this.lastSlot,
    required this.slotMinutes,
    required this.maxGuestsPerSlot,
    required this.maxParty,
    required this.daysAhead,
    required this.sameDayCutoff,
    this.contactNote,
    this.maxGroupsPerDay,
    this.maxGuestsPerDay,
    this.largePartySize = 4,
    this.maxLargePerDay,
    this.closedWeekdays = const [],
    this.noshowBlockCount = 2,
    this.slotTimes = const [],
    this.address,
    this.phone,
    this.weekdaySlotTimes = const {},
    this.webBurstLimit,
    this.contactNoteI18n,
    this.maxGroupsPerSlot,
    this.slotLimitSupported = false,
    this.autoNoshowMinutes,
    this.autoNoshowSupported = false,
    this.webOffOn,
    this.todayOffSupported = false,
    this.webNoticeMinutes,
    this.selfServiceSupported = false,
    this.updatedAtRaw,
  });
  factory ReservationSettings.fromRow(Map<String, dynamic> r) => ReservationSettings(
        updatedAtRaw: r['updated_at'] as String?,
        storeId: r['store_id'] as String,
        slug: r['slug'] as String,
        enabled: r['enabled'] as bool? ?? true,
        displayName: r['display_name'] as String? ?? '',
        firstSlot: hm(r['first_slot']),
        lastSlot: hm(r['last_slot']),
        slotMinutes: (r['slot_minutes'] as num?)?.toInt() ?? 30,
        maxGuestsPerSlot: (r['max_guests_per_slot'] as num?)?.toInt() ?? 20,
        maxParty: (r['max_party'] as num?)?.toInt() ?? 6,
        daysAhead: (r['days_ahead'] as num?)?.toInt() ?? 7,
        sameDayCutoff: hm(r['same_day_cutoff']),
        contactNote: r['contact_note'] as String?,
        maxGroupsPerDay: (r['max_groups_per_day'] as num?)?.toInt(),
        maxGuestsPerDay: (r['max_guests_per_day'] as num?)?.toInt(),
        largePartySize: (r['large_party_size'] as num?)?.toInt() ?? 4,
        maxLargePerDay: (r['max_large_groups_per_day'] as num?)?.toInt(),
        closedWeekdays: [for (final x in (r['closed_weekdays'] as List? ?? const [])) (x as num).toInt()],
        noshowBlockCount: (r['noshow_block_count'] as num?)?.toInt() ?? 2,
        slotTimes: [for (final x in (r['slot_times'] as List? ?? const [])) hm(x)],
        address: r['address'] as String?,
        phone: r['phone'] as String?,
        weekdaySlotTimes: {
          for (final e in ((r['weekday_slot_times'] as Map?) ?? const {}).entries)
            if (int.tryParse('${e.key}') != null && e.value is List && (e.value as List).isNotEmpty)
              int.parse('${e.key}'): sortSlots([for (final x in e.value as List) hm(x)]),
        },
        webBurstLimit: (r['web_burst_limit'] as num?)?.toInt(),
        contactNoteI18n: r.containsKey('contact_note_i18n')
            ? {
                for (final e in ((r['contact_note_i18n'] as Map?) ?? const {}).entries)
                  if (contactNoteLangs.contains(e.key) && e.value is String && (e.value as String).isNotEmpty) e.key as String: e.value as String,
              }
            : null,
        maxGroupsPerSlot: (r['max_groups_per_slot'] as num?)?.toInt(),
        slotLimitSupported: r.containsKey('max_groups_per_slot'),
        autoNoshowMinutes: (r['auto_noshow_minutes'] as num?)?.toInt(),
        autoNoshowSupported: r.containsKey('auto_noshow_minutes'),
        webOffOn: r['web_off_on'] == null ? null : DateTime.parse(r['web_off_on'] as String),
        todayOffSupported: r.containsKey('web_off_on'),
        webNoticeMinutes: (r['web_notice_minutes'] as num?)?.toInt(),
        selfServiceSupported: r.containsKey('web_notice_minutes'),
      );

  /// 這一天老闆按了「今天先不收網路訂位」
  bool webOffOnDay(DateTime day) => webOffOn != null && sameDay(webOffOn!, day);

  /// 這一天的時段：那個星期有另外設定就用它，否則照平常的時段（0063）
  List<String> slotsFor(DateTime day) => switch (weekdaySlotTimes[day.weekday]) { final own? => sortSlots(own), _ => slots };

  /// 這一天的上限（特殊日期優先；每週公休＝不開放線上訂位）
  DayLimits limitsFor(DateTime day, ReservationSpecialDay? sp) => DayLimits(
        closed: sp != null ? sp.closed : closedWeekdays.contains(day.weekday),
        note: sp?.note,
        maxGroups: sp?.maxGroups ?? maxGroupsPerDay,
        maxGuests: sp?.maxGuests ?? maxGuestsPerDay,
        maxLarge: sp?.maxLarge ?? maxLargePerDay,
        largeSize: largePartySize,
      );

  /// 所有時段（例：19:00、19:30 … 23:00）
  List<String> get slots {
    if (slotTimes.isNotEmpty) return sortSlots(slotTimes);
    final out = <String>[];
    var m = minutesOf(firstSlot);
    final end = minutesOf(lastSlot);
    while (m <= end && out.length < 200) {
      out.add('${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}');
      m += slotMinutes;
    }
    return out;
  }
}

/// 時段照店裡的一天排（第 5 批 B-01）：換日時間（預設凌晨 6 點）前的是當天晚上之後的半夜，接在最後面。
/// 原本照字排，開到半夜的店 00:00、00:30 跑到 19:00 前面
List<String> sortSlots(Iterable<String> slots) {
  int key(String t) {
    final m = minutesOf(t);
    return beforeBizCutoff(m) ? m + 1440 : m;
  }

  return [...slots]..sort((a, b) => key(a).compareTo(key(b)));
}

/// 同一天裡排先後用的字：半夜的排在晚上後面（25:30 這樣算）
String slotSortKey(String t) {
  final m = minutesOf(t);
  return '${beforeBizCutoff(m) ? m + 1440 : m}'.padLeft(4, '0');
}

/// 搜尋客人（第 5 批 B-23）：最多列幾筆
const reservationSearchMax = 60;

/// 打的是電話（只有數字和 - ( ) + 空白，至少 3 個數字）就回數字，不是回 null
String? reservationSearchDigits(String q) {
  final v = q.trim();
  final d = phoneDigitsOf(v);
  if (d.length < 3 || !RegExp(r'^[0-9\s\-+()]+$').hasMatch(v)) return null;
  return v.startsWith('+') ? d.replaceFirst(RegExp(r'^8860?'), '0') : d; // 「+886 912」打到一半也找得到 0912
}

/// 找姓名用的 LIKE 樣式：「王先生」也找得到「王 先生」（中間的空白不管）；% _ \\ 是客人名字裡的字，不能當萬用字元
String reservationNamePattern(String q) {
  final chars = q.trim().replaceAll(RegExp(r'\s+'), '').runes.map((r) {
    final c = String.fromCharCode(r);
    return c == '%' || c == '_' || c == r'\' ? '\\$c' : c;
  });
  return '%${chars.join('%')}%';
}

/// 夠不夠找：有一個字的姓名就能找；純數字要 3 個以上（不然整個月都是）
bool canSearchReservations(String q) {
  final v = q.trim();
  if (v.isEmpty) return false;
  return reservationSearchDigits(v) != null || !RegExp(r'^[0-9\s\-+()]+$').hasMatch(v);
}

/// 時段按鈕上的字：半夜的寫「00:30 凌晨」（B-01）
String slotChipText(String t) => beforeBizCutoff(minutesOf(t)) ? '$t 凌晨' : t;

/// 訂位設定要不要顯示「10 分鐘內最多幾筆網路訂位」（ops 0151）：只在公版（自助註冊那一份 App）顯示，
/// 而且資料庫要已經有這一欄。不顯示時存檔也不送這個欄位。
/// 「其他店家資訊」可以另外填的語言（ops 0173；中文就是 contact_note）
const contactNoteLangs = ['en', 'ja'];

/// 存進資料庫的英日文：去掉前後空白、空的不存（資料庫只收 en／ja，各 300 字以內）
Map<String, String> contactNoteI18nRow(Map<String, String> texts) => {
      for (final l in contactNoteLangs)
        if ((texts[l] ?? '').trim().isNotEmpty) l: texts[l]!.trim(),
    };

/// 超過 300 字的語言（沒有就 null）。資料庫照 Unicode 碼位算字數（char_length），跟輸入框的計數不一定一樣
/// （例：分開打的「か＋゛」畫面算 1 字、資料庫算 2 字），存檔前用同一套算法先擋
String? contactNoteI18nTooLong(Map<String, String> texts) {
  for (final e in contactNoteI18nRow(texts).entries) {
    if (e.value.runes.length > 300) return e.key;
  }
  return null;
}

/// 「訂位設定」那一頁能改的每一欄，存進資料庫的樣子。
/// 公休不在這裡：只在「營業時間與公休」改，一起送會把另一支手機剛設好的公休改回去（B-15）
Map<String, Object?> bookingSettingsRow(ReservationSettings s) => {
      'enabled': s.enabled,
      'slot_times': s.slots,
      'weekday_slot_times': weekdaySlotsRow(s.weekdaySlotTimes),
      'same_day_cutoff': s.sameDayCutoff,
      'web_notice_minutes': s.webNoticeMinutes,
      'max_groups_per_day': s.maxGroupsPerDay,
      'max_guests_per_day': s.maxGuestsPerDay,
      'large_party_size': s.largePartySize,
      'max_large_groups_per_day': s.maxLargePerDay,
      'max_groups_per_slot': s.maxGroupsPerSlot,
      'auto_noshow_minutes': s.autoNoshowMinutes,
      'noshow_block_count': s.noshowBlockCount,
      'web_burst_limit': s.webBurstLimit,
      'max_party': s.maxParty,
      'days_ahead': s.daysAhead,
      'contact_note': (s.contactNote ?? '').trim().isEmpty ? null : s.contactNote!.trim(),
      'contact_note_i18n': contactNoteI18nRow(s.contactNoteI18n ?? const {}),
    };

Map<String, List<String>> weekdaySlotsRow(Map<int, List<String>> m) => {for (final k in m.keys.toList()..sort()) '$k': m[k]!};

/// 那一頁的欄位叫什麼（別人也改了同一欄時，要說得出是哪一欄）
const bookingSettingsNames = {
  'enabled': '開放線上訂位',
  'slot_times': '訂位時段',
  'weekday_slot_times': '依星期另設的時段',
  'same_day_cutoff': '當天訂位截止',
  'web_notice_minutes': '至少要多久前訂',
  'max_groups_per_day': '每天最多幾組',
  'max_guests_per_day': '每天最多幾位',
  'large_party_size': '幾位以上算大桌',
  'max_large_groups_per_day': '大桌每天幾組',
  'max_groups_per_slot': '每個時段最多幾組',
  'auto_noshow_minutes': '座位保留幾分鐘',
  'noshow_block_count': '未到幾次不能訂',
  'web_burst_limit': '10 分鐘內最多幾筆',
  'max_party': '一組最多幾位',
  'days_ahead': '可以訂幾天內',
  'contact_note': '其他店家資訊',
  'contact_note_i18n': '其他店家資訊（外語）',
};

/// 兩支手機都開著設定（B-15）：[was] 打開那時、[mine] 現在畫面上、[now] 資料庫現在存的。
/// 只存自己改過的欄位；同一欄別人也改了、改的不一樣＝撞到，回那幾欄
({Map<String, Object?> save, List<String> clash}) mergeSettings(
    Map<String, Object?> was, Map<String, Object?> mine, Map<String, Object?> now) {
  bool same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);
  final save = {for (final e in mine.entries) if (!same(e.value, was[e.key])) e.key: e.value};
  return (save: save, clash: [for (final k in save.keys) if (!same(now[k], was[k]) && !same(now[k], save[k])) k]);
}

bool showBurstLimitField(ReservationSettings s, {required bool selfSignup}) => selfSignup && s.webBurstLimit != null;

class Reservation {
  final String id;
  final DateTime date;
  final String time; // HH:mm
  final int party;
  final String name;
  final String phone;
  final String? email;
  final String? note;
  final String status; // confirmed / cancelled / arrived / no_show
  final String source; // web / app
  /// 讀到時的修改時間（資料庫原字串）；改訂位時帶著比，打開之後被改過就不存（GPT CR-BK-01）
  final String? updatedAtRaw;
  final String? ref; // 0091 網路訂位：客人從哪裡點進來（google／ig／fb…，沒有＝不知道）
  final String? emailError;
  final DateTime createdAt;
  // 0055 客人申請改人數（pending 待確認／approved／rejected）
  final int? requestedParty;
  final String? partyRequestStatus;
  final int? partyRequestCount; // 0055 改人數申請序號，舊版未讀取時為 null
  final String lang; // 0058 客人訂位時選的語言 zh／en／ja
  // 0061 時間軸：排到哪幾張桌（併桌＝多張）、入座／清桌時間、現場客
  final List<String> tableIds;
  final DateTime? seatedAt;
  final DateTime? clearedAt;
  final bool walkIn;
  final DateTime? hiddenAt; // 0064 已取消的訂位被滑掉隱藏（大家都看不到，資料還在）
  final String? importBatchId; // 0148 從舊系統匯入的是哪一批（只有匯出時讀）
  final bool autoNoshow; // ops 0219（公版）：超過保留時間系統自動標的未到（不算進未到次數）
  /// ops 0244（公版）：過了訂位時間還沒入座，等店家確認來了還是沒來（狀態照舊是已確認）
  final bool noshowCheck;
  /// ops 0362 店家取消、更改時寄給客人的信：cancel／change（沒有＝null）；[guestMailSent]＝已經寄出去
  final String? guestMail;
  final bool guestMailSent;
  const Reservation({
    required this.id,
    required this.date,
    required this.time,
    required this.party,
    required this.name,
    required this.phone,
    this.email,
    this.note,
    required this.status,
    required this.source,
    this.ref,
    this.updatedAtRaw,
    this.emailError,
    required this.createdAt,
    this.requestedParty,
    this.partyRequestStatus,
    this.partyRequestCount,
    this.lang = 'zh',
    this.tableIds = const [],
    this.seatedAt,
    this.clearedAt,
    this.walkIn = false,
    this.hiddenAt,
    this.importBatchId,
    this.autoNoshow = false,
    this.noshowCheck = false,
    this.guestMail,
    this.guestMailSent = false,
  });
  factory Reservation.fromRow(Map<String, dynamic> r) => Reservation(
        id: r['id'] as String,
        date: DateTime.parse(r['slot_date'] as String),
        time: hm(r['slot_time']),
        party: (r['party_size'] as num).toInt(),
        name: r['guest_name'] as String,
        phone: r['phone'] as String? ?? '', // 0057 電話訂位可以不留電話（空字串）
        email: r['email'] as String?,
        note: r['note'] as String?,
        status: r['status'] as String,
        source: r['source'] as String,
        ref: r['ref'] as String?,
        updatedAtRaw: r['updated_at'] as String?,
        emailError: r['email_error'] as String?,
        createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
        requestedParty: (r['requested_party'] as num?)?.toInt(),
        partyRequestStatus: r['party_request_status'] as String?,
        partyRequestCount: (r['party_request_count'] as num?)?.toInt(),
        lang: r['lang'] as String? ?? 'zh',
        tableIds: [for (final x in (r['table_ids'] as List? ?? const [])) x as String],
        seatedAt: r['seated_at'] == null ? null : DateTime.parse(r['seated_at'] as String).toLocal(),
        clearedAt: r['cleared_at'] == null ? null : DateTime.parse(r['cleared_at'] as String).toLocal(),
        walkIn: r['walk_in'] as bool? ?? false,
        hiddenAt: r['hidden_at'] == null ? null : DateTime.parse(r['hidden_at'] as String).toLocal(),
        importBatchId: r['import_batch_id'] as String?,
        autoNoshow: r['auto_noshow'] as bool? ?? false,
        noshowCheck: r['noshow_check'] as bool? ?? false,
        guestMail: (r['guest_mail'] as Map?)?['kind'] as String?,
        guestMailSent: r['guest_mail_sent_at'] != null,
      );

  /// 0091 來源顯示名稱（網路訂位才有；null＝不知道從哪裡來）
  String? get refLabel {
    if (ref == null) return null;
    const names = {
      'google': 'Google', 'ig': 'IG', 'fb': 'FB', 'line': 'LINE', 'threads': 'Threads',
      'site': '官網', 'qr': '店裡的 QR',
      // 兩家店互推的來源（公版沒有；公版建置出來的程式裡也不留這兩個名字）
      if (!AppConfig.selfSignup) ...{'from-xcw': '小城外訂位頁', 'from-yc': '隱城訂位頁'},
    };
    return names[ref] ?? ref;
  }

  /// 示範模式用：改幾個欄位
  Reservation copyWith({String? status, String? note, bool clearNote = false, List<String>? tableIds, DateTime? seatedAt,
          bool clearSeated = false, DateTime? clearedAt, bool clearCleared = false, int? party, String? partyRequestStatus, DateTime? hiddenAt, bool clearHidden = false,
          int? requestedParty, bool clearPartyRequest = false,
          DateTime? date, String? time, String? name, String? phone, String? email, bool clearEmail = false, String? guestMail, bool? guestMailSent}) =>
      Reservation(
        id: id, date: date ?? this.date, time: time ?? this.time, party: party ?? this.party, name: name ?? this.name,
        phone: phone ?? this.phone, email: clearEmail ? null : (email ?? this.email),
        note: clearNote ? null : (note ?? this.note), status: status ?? this.status, source: source, ref: ref, emailError: emailError,
        createdAt: createdAt,
        requestedParty: clearPartyRequest ? null : (requestedParty ?? this.requestedParty),
        partyRequestStatus: clearPartyRequest ? null : (partyRequestStatus ?? this.partyRequestStatus),
        partyRequestCount: partyRequestCount,
        lang: lang, tableIds: tableIds ?? this.tableIds, seatedAt: clearSeated ? null : (seatedAt ?? this.seatedAt),
        clearedAt: clearCleared ? null : (clearedAt ?? this.clearedAt), walkIn: walkIn,
        hiddenAt: clearHidden ? null : (hiddenAt ?? this.hiddenAt),
        importBatchId: importBatchId,
        // 改了狀態就不算自動標的（同資料庫 0219 的觸發器）
        autoNoshow: status != null && status != this.status ? false : autoNoshow,
        // 改了狀態、按入座就不用再確認（同資料庫 0244 的觸發器）
        noshowCheck: (status != null && status != this.status) || (seatedAt != null && this.seatedAt == null) ? false : noshowCheck,
        guestMail: guestMail ?? this.guestMail, guestMailSent: guestMailSent ?? this.guestMailSent,
      );
  bool get partyPending => partyRequestStatus == 'pending' && requestedParty != null && status == 'confirmed';
  bool get active => status == 'confirmed' || status == 'arrived';

  /// 待確認：過了時間還沒入座、店家還沒說來了還是沒來（ops 0244）
  bool get needsCheck => noshowCheck && status == 'confirmed' && seatedAt == null;

  /// 可以寄信通知（取消、改時間）：還沒到的訂位、不是現場客、有留 Email（ops 0362，跟資料庫同一套）
  bool canMail(DateTime taipeiWallNow) =>
      status == 'confirmed' && !walkIn && (email ?? '').isNotEmpty && (reservationAt(this)?.isAfter(taipeiWallNow) ?? false);

  /// 寄信出了什麼問題（清單上那一行小字）；沒有問題回 null
  String? get mailProblem => emailError == null
      ? null
      : guestMail != null && !guestMailSent
          ? '${guestMail == 'cancel' ? '取消通知信沒寄出去' : '更改通知信沒寄出去'}，${phone.trim().isEmpty ? tellGuestText('') : '請打電話'}'
          : '確認信寄送失敗';
}

/// 信寄不到的時候，店家怎麼告訴客人：沒留電話的不要叫人打電話（全店實測 2026-12-30 C10）
String tellGuestText(String phone) => phone.trim().isEmpty ? '請用原本聯絡的方式告訴客人' : '請打電話告訴客人';

/// 店家取消訂位的結果（ops 0362），一筆一個。
/// [result]：cancelled 取消了／already 本來就取消了／changed 剛剛被別人改過、沒有動／gone 找不到。
/// [mail]：queued 信交出去了／no_email 沒有 Email／failed 寄不出去／off 不用寄
class StaffCancelRow {
  const StaffCancelRow(this.id, this.result, this.mail);
  final String id, result, mail;
  factory StaffCancelRow.fromRow(Map<String, dynamic> r) => StaffCancelRow(r['id'] as String, r['result'] as String, r['mail'] as String);
}

const reservationStatusLabel = {'confirmed': '已確認', 'arrived': '已入座', 'no_show': '未到', 'cancelled': '已取消'};

/// 狀態的字：系統自動標的未到寫「未到（自動）」（ops 0219，公版）
String reservationStatusText(Reservation r) => r.needsCheck
    ? '待確認'
    : r.status == 'no_show' && r.autoNoshow
        ? '未到（自動）'
        : (reservationStatusLabel[r.status] ?? r.status);

/// 還沒到時間就按入座：差超過這麼多分鐘先問一句（第三輪實測：23:30 的訂位 21:39 按入座，直接變已入座）
const seatEarlyAskMinutes = 60;

/// 新版通知由資料庫保留各次結果。尚待確認的通知若能核對同一次申請，顯示剛讀到的結果。
/// 舊通知沒有序號，訂位若已有多次申請，不能憑相同人數推測結果。
String? reservationNoticeBody(String title, String? body, Reservation? r, {int? requestSeq}) {
  if (body == null || r == null || title == '通知信沒寄出去') return body;
  const pending = '，待確認';
  final waiting = body.endsWith(pending);
  final text = waiting ? body.substring(0, body.length - pending.length) : body;
  if (title == '改人數申請') {
    if (!waiting) return body;
    final count = r.partyRequestCount;
    if (requestSeq != null && requestSeq != count) {
      return count != null && requestSeq < count ? '$text，之後又改了申請' : body;
    }
    if (r.status == 'cancelled') return '$text，已取消';
    final m = RegExp(r'(\d+) → (\d+) 位').firstMatch(body);
    if (m != null && r.requestedParty != null && int.parse(m.group(2)!) != r.requestedParty) {
      return '$text，之後又改了申請';
    }
    if (requestSeq == null && count != null && count > 1) return text;
    return switch (r.partyRequestStatus) {
      'approved' => '$text，已核准',
      'rejected' => '$text，已婉拒',
      null when r.status == 'confirmed' => '$text，客人已撤回',
      _ => body,
    };
  }
  if (r.status != 'cancelled') return body;
  return waiting ? '$text，已取消' : '$body（已取消）';
}

/// 前台工作台（公版店裡的公用帳號）上客人電話預設遮住（ChatGPT 驗收 ZG-08，老闆 2026-12-11 選「前台工作台」）：
/// 店家新增／改訂位時電話哪裡不對（GPT63B-13：後台可以存 0000000000，客人訂位頁會擋）：
/// 不到 8 個數字、整串同一個數字。沒填回 null（電話可以不填）；跟原本一樣（舊資料）不擋。
String? reservationPhoneProblem(String phone, {String? original}) {
  final p = phone.trim();
  if (p.isEmpty || p == (original ?? '').trim()) return null;
  final digits = p.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.length < 8) return '電話看起來不完整';
  if (RegExp(r'^(\d)\1*$').hasMatch(digits)) return '電話看起來不對（整串同一個數字）';
  return null;
}

/// 「0912-345-678」→「0912-***-678」；按「打電話」照樣撥得出去
String maskPhone(String phone) {
  final d = phoneParts(phone).$1;
  if (d.length < 7) return d.isEmpty ? phone : '***';
  return '${d.substring(0, 4)}-***-${d.substring(d.length - 3)}';
}

/// 只留末 3 碼（GPT63D-16：公版兼職帳號看已取消的訂位）
String phoneTail(String phone) {
  final d = phoneParts(phone).$1;
  return d.length < 3 ? '電話已隱藏' : '電話尾號 ${d.substring(d.length - 3)}';
}

/// 離訂位時間還有幾分鐘（同一個營業日才算；別天、時間格式不對回 null）。傳台北牆上時鐘的現在（taipeiNow()）
int? minutesBeforeSlot(Reservation r, DateTime taipeiWallNow) {
  final at = reservationAt(r);
  if (at == null || !isSameBizDay(r.date, taipeiWallNow)) return null;
  final now = DateTime.utc(taipeiWallNow.year, taipeiWallNow.month, taipeiWallNow.day, taipeiWallNow.hour, taipeiWallNow.minute);
  return at.difference(now).inMinutes;
}

/// 店家新增／改訂位時先問一句的事（實測 1210 #22：選昨天直接建立成功、人數 999 直接套用）：
/// 時間已經過了（補登）、一組超過 [bigParty] 位。[slotTime] 是「HH:mm」，換日時間（預設凌晨 6 點）前算營業日的隔天凌晨
const bigParty = 50;
List<String> reservationEntryWarnings(DateTime date, String slotTime, int party, DateTime taipeiWallNow) {
  final out = <String>[];
  final p = slotTime.split(':');
  final h = p.isEmpty ? null : int.tryParse(p[0]);
  final m = p.length < 2 ? null : int.tryParse(p[1]);
  if (h != null && m != null) {
    var at = DateTime.utc(date.year, date.month, date.day, h, m);
    if (beforeBizCutoff(h * 60 + m)) at = at.add(const Duration(days: 1));
    final now = DateTime.utc(taipeiWallNow.year, taipeiWallNow.month, taipeiWallNow.day, taipeiWallNow.hour, taipeiWallNow.minute);
    if (at.isBefore(now)) out.add('${date.month}/${date.day} $slotTime 已經過了，這筆是補登過去的訂位');
  }
  if (party > bigParty) out.add('一組 $party 位，比平常多很多，確認沒有打錯');
  return out;
}

/// 換日時間（預設凌晨 6 點）前的時段是這個營業日晚上之後的凌晨（BIZ-1218 #04）：
/// 「00:30」寫成「00:30（12/19 凌晨）」，客人、員工才不會以為是 12/18 剛過半夜那個 00:30。不是凌晨的回 null
String? afterMidnightTag(DateTime bizDay, String time) {
  final p = time.split(':');
  final h = p.isEmpty ? null : int.tryParse(p[0]);
  final m = p.length < 2 ? null : int.tryParse(p[1]);
  if (h == null || m == null || !beforeBizCutoff(h * 60 + m)) return null;
  final n = DateTime(bizDay.year, bizDay.month, bizDay.day + 1);
  return '${n.month}/${n.day} 凌晨';
}

/// 還沒到訂位時間就要標未到時的提醒（BIZ-1218 #06）：「離 12/18 12:00 還有 11 小時 50 分」；時間已經到了回 null
String? noShowTooEarlyText(Reservation r, DateTime taipeiWallNow) {
  final at = reservationAt(r);
  if (at == null) return null;
  final now = DateTime.utc(taipeiWallNow.year, taipeiWallNow.month, taipeiWallNow.day, taipeiWallNow.hour, taipeiWallNow.minute);
  final left = at.difference(now).inMinutes;
  if (left <= 0) return null;
  final when = '${at.month}/${at.day} ${r.time}';
  if (left >= 24 * 60) return '離 $when 還有 ${left ~/ (24 * 60)} 天';
  final h = left ~/ 60, m = left % 60;
  return '離 $when 還有 ${h > 0 ? '$h 小時${m > 0 ? ' $m 分' : ''}' : '$m 分鐘'}';
}

/// 當天訂位截止的時間：早上 6 點前的算那天晚上之後的凌晨（ops 0295），寫「01:00（半夜）」
String cutoffText(String hhmm) {
  final t = hm(hhmm);
  final p = t.split(':');
  final h = int.tryParse(p.first), m = p.length < 2 ? null : int.tryParse(p[1]);
  return h != null && m != null && h * 60 + m < 360 ? '$t（半夜）' : t;
}

/// 「00:30（12/19 凌晨）」；不是凌晨就照原本的時間
String slotTimeText(DateTime bizDay, String time) {
  final tag = afterMidnightTag(bizDay, time);
  return tag == null ? time : '$time（$tag）';
}

/// 搜尋結果寫的「哪一天幾點」：半夜的寫客人真的到店的那一天
/// （ZD25-02：12/31 那晚的 00:30 原本寫成「12/31 00:30 凌晨」，客人來電問會報錯一天）。
/// 「12/28（一） 19:00」「2027/1/1（五） 00:30 凌晨」；算哪一晚的寫在下面那行（[reservationNightText]）
String reservationWhenText(Reservation r, DateTime today) {
  final at = reservationAt(r);
  final late = at != null && reservationNightText(r) != null;
  final d = late ? DateTime(at.year, at.month, at.day) : r.date;
  return '${d.year == today.year ? '' : '${d.year}/'}${d.month}/${d.day}（${'一二三四五六日'[d.weekday - 1]}） ${r.time}${late ? ' 凌晨' : ''}';
}

/// 半夜的訂位算哪一晚：「12/31 那晚的訂位」；不是半夜的回 null
String? reservationNightText(Reservation r) =>
    afterMidnightTag(r.date, r.time) == null ? null : '${r.date.month}/${r.date.day} 那晚的訂位';

/// 訂位那一刻（台北牆上時鐘；換日時間（預設凌晨 6 點）前的時段算營業日的隔天凌晨）；時間格式不對回 null
DateTime? reservationAt(Reservation r) {
  final p = r.time.split(':');
  final h = p.isEmpty ? null : int.tryParse(p[0]);
  final m = p.length < 2 ? null : int.tryParse(p[1]);
  if (h == null || m == null) return null;
  final at = DateTime.utc(r.date.year, r.date.month, r.date.day, h, m);
  return beforeBizCutoff(h * 60 + m) ? at.add(const Duration(days: 1)) : at;
}

/// 總覽「下一組」（掌櫃功能測試 #3，兩家店也是）：還沒入座、時間還沒到的訂位，照時間排（過半夜的排在後面）
List<Reservation> upcomingReservations(List<Reservation> list, DateTime taipeiWallNow) {
  final out = [
    for (final r in list)
      if (r.status == 'confirmed' && !(reservationAt(r)?.isBefore(taipeiWallNow) ?? true)) r
  ]..sort((a, b) => reservationAt(a)!.compareTo(reservationAt(b)!));
  return out;
}

/// 遲到幾分鐘（第五份報告 U15，老闆 2026-12-07：兩家店也要）：還沒入座的訂位，過了訂位時間 15 分鐘起算；
/// 不到 15 分鐘、已入座／未到／取消、現場客，或晚超過 6 小時（前幾天沒標的）都回 null。
/// 換日時間前的時段算在營業日的隔天凌晨（跟 bizToday 一樣）。
/// [taipeiWallNow]：台北牆上時鐘（`taipeiNow()`，欄位是台北時間的 UTC DateTime）；手機不在台北也算得對。
int? reservationLateMinutes(Reservation r, DateTime taipeiWallNow) {
  if (r.status != 'confirmed' || r.walkIn || r.seatedAt != null) return null;
  final at = reservationAt(r);
  if (at == null) return null;
  final late = taipeiWallNow.difference(at).inMinutes;
  return late >= 15 && late <= 360 ? late : null;
}

/// 「晚 25 分鐘」「晚 1 小時 5 分」；[short]：時間軸的色塊窄，只寫「晚 85 分」
String reservationLateLabel(int minutes, {bool short = false}) => short
    ? '晚 $minutes 分'
    : minutes < 60
        ? '晚 $minutes 分鐘'
        : '晚 ${minutes ~/ 60} 小時${minutes % 60 == 0 ? '' : ' ${minutes % 60} 分'}';

/// 桌位（0061）：桌號、人數、可併桌；老闆／店長在 App 設定
class ReservationTable {
  final String id; // 空字串＝新的
  final String name;
  final int seats;
  final bool combinable;
  final int sort;
  final bool active;
  /// 座位圖（老闆 2026-11-01）：在平面圖上的格子位置與大小（格子為單位）；posX／posY 是 null＝還沒排，照 sort 自動排
  final int? posX;
  final int? posY;
  final int w;
  final int h;
  /// 桌形：round 圓桌（吧台單人座、小圓桌）／square 方桌（照 iCHEF 座位表）
  final String shape;
  bool get isRound => shape != 'square';
  /// 樓層（座位圖分頁，照 iCHEF：1F／2F／3F）
  final String floor;
  /// 已刪除（ops 0132）：桌位設定、座位圖、排桌都不出現；舊訂位照樣看得到桌號
  final bool deleted;
  /// 只有這一天加開的桌（ops 0133）：其他天不出現、不能排；null＝每天都有
  final DateTime? onlyDate;
  /// 這天設了不開（不是存在資料庫的欄位；tablesForDay 算出來給畫面標示）
  final bool dayOff;
  const ReservationTable({
    this.id = '',
    required this.name,
    this.seats = 2,
    this.combinable = false,
    this.sort = 0,
    this.active = true,
    this.posX,
    this.posY,
    this.w = 1,
    this.h = 1,
    this.shape = 'round',
    this.floor = '1F',
    this.deleted = false,
    this.onlyDate,
    this.dayOff = false,
  });
  bool get placed => posX != null && posY != null;
  ReservationTable copyWith({String? id, int? posX, int? posY, int? w, int? h, String? shape, String? floor, bool? active, bool? dayOff, bool clearPos = false}) => ReservationTable(
        id: id ?? this.id,
        name: name,
        seats: seats,
        combinable: combinable,
        sort: sort,
        active: active ?? this.active,
        posX: clearPos ? null : (posX ?? this.posX),
        posY: clearPos ? null : (posY ?? this.posY),
        w: w ?? this.w,
        h: h ?? this.h,
        shape: shape ?? this.shape,
        floor: floor ?? this.floor,
        deleted: deleted,
        onlyDate: onlyDate,
        dayOff: dayOff ?? this.dayOff,
      );
  factory ReservationTable.fromRow(Map<String, dynamic> r) => ReservationTable(
        id: r['id'] as String,
        name: r['name'] as String,
        seats: (r['seats'] as num).toInt(),
        combinable: r['combinable'] as bool? ?? false,
        sort: (r['sort'] as num?)?.toInt() ?? 0,
        active: r['active'] as bool? ?? true,
        posX: (r['pos_x'] as num?)?.toInt(),
        posY: (r['pos_y'] as num?)?.toInt(),
        w: ((r['w'] as num?)?.toInt() ?? 1).clamp(1, 4),
        h: ((r['h'] as num?)?.toInt() ?? 1).clamp(1, 4),
        shape: (r['shape'] as String?) ?? 'round',
        floor: (r['floor'] as String?) ?? '1F',
        deleted: r['deleted_at'] != null,
        onlyDate: r['only_date'] == null ? null : DateTime.parse(r['only_date'] as String),
      );
}

/// 某一天看得到的桌（ops 0133）：只有別天加開的不列；這天設了不開的變成停用（有訂位的時間軸照樣列出來）
List<ReservationTable> tablesForDay(List<ReservationTable> all, DateTime day, Set<String> offIds) => [
      for (final t in all)
        if (t.onlyDate == null || sameDay(t.onlyDate!, day)) offIds.contains(t.id) ? t.copyWith(active: false, dayOff: true) : t,
    ];

bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// 某張桌某一天不開（ops 0133）
class TableDayOff {
  final String tableId;
  final DateTime date;
  const TableDayOff(this.tableId, this.date);
  factory TableDayOff.fromRow(Map<String, dynamic> r) => TableDayOff(r['table_id'] as String, DateTime.parse(r['off_date'] as String));
}

String hm(Object? v) {
  final s = (v ?? '00:00').toString();
  return s.length >= 5 ? s.substring(0, 5) : s;
}

int minutesOf(String hhmm) {
  final p = hhmm.split(':');
  return int.parse(p[0]) * 60 + int.parse(p[1]);
}

/// 部署時有專屬資料夾（book/<代號>/，分享到 LINE／IG 會出現店家照片的預覽卡；老闆 2026-10-18）的店。
/// 新店（公版）沒有專屬資料夾，連到 book/<代號>/ 會是不存在的頁面（Codex P2），一律用 book/?s=<代號>。
const reservationDedicatedSlugs = {'yincheng', 'xcw'};

/// 公開訂位頁網址（訂位管理的分享連結、開店精靈共用這一個）
String reservationPageUrl(String slug) => AppConfig.demo
    // 示範版：同一個網址底下的示範訂位頁（book/，不連資料庫；tool/build_demo.sh）
    ? '${Uri.base.resolve('book/')}?s=${Uri.encodeQueryComponent(slug)}'
    : reservationDedicatedSlugs.contains(slug)
        ? '${AppConfig.bookBase}$slug/'
        : '${AppConfig.bookBase}?s=${Uri.encodeQueryComponent(slug)}';


/// 某一天的線上訂位上限（0052）
class DayLimits {
  final bool closed;
  final String? note;
  final int? maxGroups, maxGuests, maxLarge;
  final int largeSize;
  const DayLimits({required this.closed, this.note, this.maxGroups, this.maxGuests, this.maxLarge, required this.largeSize});

  /// 加上這一組後會超過哪些上限（空的＝沒超過）
  /// 現場客不算進名額（跟資料庫 reservation_day_usage 一樣；健檢 2026-11-01 Bug 2：以前算進去，有現場客的晚上電話訂位會被誤擋）
  List<String> overBy(List<Reservation> others, int party) {
    final act = others.where((r) => r.active && !r.walkIn).toList();
    final groups = act.length + 1;
    final guests = act.fold<int>(0, (t, r) => t + r.party) + party;
    final large = act.where((r) => r.party >= largeSize).length + (party >= largeSize ? 1 : 0);
    return [
      if (closed) '這天不開放線上訂位${note == null ? '' : '（$note）'}',
      if (maxGroups != null && groups > maxGroups!) '一天最多 $maxGroups 組（加上這組是 $groups 組）',
      if (maxGuests != null && guests > maxGuests!) '一天最多 $maxGuests 位（加上這組是 $guests 位）',
      if (party >= largeSize && maxLarge != null && large > maxLarge!) '$largeSize 位以上一天最多 $maxLarge 組（加上這組是 $large 組）',
    ];
  }
}

/// 每個時段最多幾組（0219）：店家自己新增超過時先問一句、可以照樣超收（實測 12/9：第 3 組直接成立）。
/// 跟資料庫一樣：現場客、取消、未到不算
String? slotOverText(int? maxPerSlot, List<Reservation> others, String time) {
  if (maxPerSlot == null) return null;
  final n = others.where((r) => r.active && !r.walkIn && r.time == time).length + 1;
  return n > maxPerSlot ? '$time 這個時段最多 $maxPerSlot 組（加上這組是 $n 組）' : null;
}

/// 特殊日期（0052）：整天不開放、只關幾個時段（ops 0365），或改名額；欄位 null＝照平常
class ReservationSpecialDay {
  final DateTime day;
  final bool closed;
  final int? maxGroups, maxGuests, maxLarge;
  final String? note;
  final bool? closedBeforeHoliday; // null = 舊版未記錄
  final String? updatedAtRaw;
  /// 這天不收網路訂位的時段（HH:mm；第 6 批 B-26：中午包場、提早打烊）。整天不開放的日子只是先記著，取消公休後照舊
  final List<String> closedSlots;
  const ReservationSpecialDay({required this.day, this.closed = false, this.updatedAtRaw, this.closedBeforeHoliday, this.maxGroups, this.maxGuests, this.maxLarge, this.note, this.closedSlots = const []});
  factory ReservationSpecialDay.fromRow(Map<String, dynamic> r) => ReservationSpecialDay(
        day: DateTime.parse(r['day'] as String),
        closed: r['closed'] as bool? ?? false,
        closedBeforeHoliday: r['closed_before_holiday'] as bool?,
        updatedAtRaw: r['updated_at'] as String?,
        maxGroups: (r['max_groups'] as num?)?.toInt(),
        maxGuests: (r['max_guests'] as num?)?.toInt(),
        maxLarge: (r['max_large'] as num?)?.toInt(),
        note: r['note'] as String?,
        closedSlots: [for (final x in (r['closed_slots'] as List? ?? const [])) hm(x)],
      );

  /// 這個時段這天不收網路訂位（店家自己登記的照樣可以）
  bool slotOff(String time) => !closed && closedSlots.contains(time);
}

/// 「12:00～14:30、21:00」：連著的寫成一段，[slots]＝那天本來的時段（已經不在裡面的不寫）
String slotRunsText(Iterable<String> picked, List<String> slots) {
  final on = picked.toSet(), out = <String>[];
  for (var i = 0; i < slots.length; i++) {
    if (!on.contains(slots[i])) continue;
    var j = i;
    while (j + 1 < slots.length && on.contains(slots[j + 1])) {
      j++;
    }
    out.addAll(j - i >= 2 ? ['${slots[i]}～${slots[j]}'] : [for (var k = i; k <= j; k++) slots[k]]);
    i = j;
  }
  return out.join('、');
}

/// 只關幾個時段那一句：「12:00～14:30 不收網路訂位」；沒關回 null。[slots]＝那天本來的時段
String? closedSlotsText(ReservationSpecialDay s, List<String> slots) {
  final t = s.closed ? '' : slotRunsText(s.closedSlots, slots);
  return t.isEmpty ? null : '$t 不收網路訂位';
}

/// 線上訂位至少要提早多久：30 分鐘、2 小時、1 天（跟資料庫 app.reservation_notice_text 同一種寫法）
String noticeText(int minutes) => minutes < 60
    ? '$minutes 分鐘'
    : minutes % 1440 == 0
        ? '${minutes ~/ 1440} 天'
        : '${minutes % 60 == 0 ? minutes ~/ 60 : (minutes / 60).toStringAsFixed(1)} 小時';

/// 訂位頁上「這天是特殊日期」那一句，寫出這天的名額（實測 1210 #12：原本只寫特殊日期，看不出設了什麼）、關了哪些時段。
/// [slots]＝那天本來的時段
String specialDayText(ReservationSpecialDay s, [List<String> slots = const []]) {
  final caps = [
    if (closedSlotsText(s, slots) case final t?) t,
    if (s.maxGroups != null) '最多 ${s.maxGroups} 組',
    if (s.maxGuests != null) '最多 ${s.maxGuests} 位',
    if (s.maxLarge != null) '大桌最多 ${s.maxLarge} 組',
  ];
  final note = (s.note ?? '').trim();
  return '這天是特殊日期${caps.isEmpty ? '' : '（${caps.join('、')}）'}${note.isEmpty ? '' : '：$note'}';
}

/// 熟客資料（0052）：以電話數字對回
class GuestProfile {
  final String phoneDigits;
  final List<String> tags;
  final String? note;
  final DateTime? noshowResetAt;
  const GuestProfile({required this.phoneDigits, this.tags = const [], this.note, this.noshowResetAt});
  factory GuestProfile.fromRow(Map<String, dynamic> r) => GuestProfile(
        phoneDigits: r['phone_digits'] as String,
        tags: [for (final t in (r['tags'] as List? ?? const [])) t as String],
        note: r['note'] as String?,
        noshowResetAt: r['noshow_reset_at'] == null ? null : DateTime.parse(r['noshow_reset_at'] as String).toLocal(),
      );
}

/// 一位客人在這家店的紀錄（App 端算）：來過幾次、未到幾次（解除那天以後）
class GuestStats {
  final int visits;
  final int noShows;
  final GuestProfile? profile;
  const GuestStats(this.visits, this.noShows, this.profile);
}

/// 電話拆成（號碼, 分機）：都只留數字，台灣國碼 +886 換成 0 開頭；分機寫「#12」「轉 12」「分機 12」「ext 12」都認得。
/// 跟資料庫 app.phone_key（ops 0369）同一套，要改兩邊一起改
(String, String) phoneParts(String phone) {
  final at = phone.indexOf(RegExp('[#＃轉分eE]'));
  String digits(String s) => s.replaceAll(RegExp(r'[^0-9]'), '');
  final base = digits(at < 0 ? phone : phone.substring(0, at));
  return (
    base.replaceFirstMapped(RegExp(r'^8860?([2-9][0-9]{7,8})$'), (m) => '0${m[1]}'),
    at < 0 ? '' : digits(phone.substring(at)),
  );
}

/// 拿來認同一位客人的電話：0912-345-678、+886 912 345 678 都是 0912345678（B-10）
String phoneDigitsOf(String phone) {
  final (d, ext) = phoneParts(phone);
  return '$d$ext';
}

/// 給人看的電話：手機、台北市話加上「-」比較好唸，其他照客人留的
String phoneLabel(String phone) {
  final (d, ext) = phoneParts(phone);
  if (!RegExp(r'^0[29]\d{8}$').hasMatch(d)) return phone.trim();
  final (a, b) = d.startsWith('02') ? (2, 6) : (4, 7);
  return '${d.substring(0, a)}-${d.substring(a, b)}-${d.substring(b)}${ext.isEmpty ? '' : ' #$ext'}';
}

/// 撥號連結：分機用「,」隔開（接通後停一下再按），不要黏在號碼後面；別國的號碼留著 +
String phoneTelUrl(String phone) {
  final (d, ext) = phoneParts(phone);
  return 'tel:${phone.trimLeft().startsWith('+') && !d.startsWith('0') ? '+' : ''}$d${ext.isEmpty ? '' : ',$ext'}';
}

const guestTagPresets = ['VIP', '熟客', '吧台', '生日', '過敏', '素食', '不吃辣'];

/// 上菜前一定要知道的：過敏、吃素、不吃什麼。排第一個、用紅字（B-05）。
/// 訂位頁有英文、日文：備註也可能這樣寫（最後一段是日文的過敏、素食、純素）
bool isFoodAlert(String t) => _foodAlert.hasMatch(t);
final _foodAlert = RegExp(
    r'(?<!無|沒|沒有)過敏|[全純吃奶蛋邊便辛]素|素食|蛋奶|不吃|不能吃|忌口|清真'
    r'|(?<!no |without )allerg|vegetarian|vegan|gluten|halal|kosher'
    r'|\u30A2\u30EC\u30EB\u30AE\u30FC|\u30D9\u30B8\u30BF\u30EA\u30A2\u30F3|\u30F4\u30A3\u30FC\u30AC\u30F3|\u30D3\u30FC\u30AC\u30F3',
    caseSensitive: false);

/// 這位客人的標籤、備註裡跟吃有關的
List<String> foodAlertsOf(GuestProfile? p) =>
    [for (final t in [...?p?.tags, if ((p?.note ?? '').trim().isNotEmpty) p!.note!.trim()]) if (isFoodAlert(t)) t];

/// 這組訂位的：熟客資料裡的，加上客人這次在備註寫的
List<String> bookingFoodAlerts(Reservation r, GuestProfile? p) {
  final note = (r.note ?? '').trim();
  return {...foodAlertsOf(p), if (isFoodAlert(note)) note}.toList();
}

/// 還沒入座、排的桌子坐不下的訂位：id → 那幾張桌一共幾個位子（B-09）。桌子不在清單裡的不猜
Map<String, int> shortSeats(List<Reservation> all, List<ReservationTable> tables) {
  final seats = {for (final t in tables) t.id: t.seats};
  return {
    for (final r in all)
      if (r.active && r.seatedAt == null && r.tableIds.isNotEmpty && r.tableIds.every(seats.containsKey))
        if (r.tableIds.fold<int>(0, (s, id) => s + seats[id]!) case final n when n < r.party) r.id: n,
  };
}


/// 座位圖／時間軸點空白處：今天、點到現在或已經過去的時間（含之後 15 分鐘內）＝登記現場客（跟右下角「現場客」一樣），
/// 之後的時段或別天＝新增訂位。實測 12/10：12:40 點在 12 點多那一格，原本只認前後 15 分鐘，跑去新增訂位、時間變 18:30、存成已確認。
/// [minute]、[nowMinute] 都是營業日的分鐘（凌晨算 24 點以後，bizMinute）
bool tapIsWalkIn({required bool today, required int minute, required int nowMinute}) => today && minute <= nowMinute + 15;
