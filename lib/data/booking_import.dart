/// 訂位搬家（ops 0148）：把舊系統的未來訂位從 Excel／CSV 讀進來，交給資料庫檢查、匯入。
/// 這裡只管「看懂檔案」：找出每一欄是什麼、把日期時間整理成資料庫看得懂的樣子；
/// 對不對（日期過了沒、電話格式…）一律由資料庫的 reservation_import 檢查，App 不重複判斷。
library;

import 'dart:convert';
import 'dart:typed_data';

import '../services/clock.dart' show taipeiNow;
import 'biz_cutoff.dart';
import 'reservation_models.dart' show ReservationSettings, ReservationSpecialDay;

/// 範本的欄位（順序就是範本的順序）
const importColumns = ['日期', '時間', '人數', '姓名', '電話', 'Email', '備註', '語言'];

/// 每一欄認得的表頭寫法（不分大小寫、去掉空白）
const _headerAliases = <String, List<String>>{
  'date': ['日期', '訂位日期', '用餐日期', 'date'],
  'time': ['時間', '訂位時間', '用餐時間', '時段', 'time'],
  'party': ['人數', '總人數', '用餐人數', '訂位人數', '位數', '人', 'party', 'guests', 'pax', 'size'],
  // 大人、小孩分兩欄的：加起來才是要幾個位子（測試報告 B-18：原本小孩那欄整個不見，2 大 2 小變 2 位）
  'adult': ['大人', '大人數', '成人', '成人數', 'adult', 'adults'],
  'child': ['小孩', '小孩數', '兒童', '兒童數', '孩童', '小朋友', 'kid', 'kids', 'child', 'children'],
  'name': ['姓名', '名字', '訂位人', '客人', '聯絡人', 'name', 'guest'],
  'phone': ['電話', '手機', '聯絡電話', 'phone', 'mobile', 'tel'],
  'email': ['email', 'e-mail', '信箱', '電子郵件'],
  'note': ['備註', '需求', '特殊需求', 'note', 'notes', 'memo', 'remark'],
  'lang': ['語言', 'lang', 'language'],
  'status': ['狀態', '訂位狀態', 'status', 'state'],
  // 自己 App 匯出的檔案才有：有這一欄就知道「日期」是哪一晚，凌晨的不用再問
  'arrival': [arrivalColumn],
};

/// 匯出檔多的一欄：客人真的到店的那一天（凌晨的訂位是「日期」的隔天；B-16）
const arrivalColumn = '實際到店日期';

/// 狀態欄：這些算「有效訂位」→ 匯入（空白也是）
const _activeStatus = {
  '已確認', '確認', '已成立', '成立', '有效', '預約', '已預約', '訂位成功', '待到店', '未到店', '保留',
  '未確認', '待確認', '待回覆', // 還沒回覆的也是要來的客人（第 5 批 B-20）
  'confirmed', 'confirm', 'booked', 'reserved', 'active', 'ok', 'pending', 'upcoming',
};

/// 狀態欄：這些不是有效訂位 → 那一列略過（自己 App 匯出的「已取消、未到、已到店」也在這裡）
const _inactiveStatus = {
  '已取消', '取消', '客人取消', '店家取消', '未到', '沒來', '放鳥', '已到店', '到店', '已入座', '入座', '已完成', '完成', '已結帳',
  'cancelled', 'canceled', 'cancel', 'noshow', 'no_show', 'no-show', 'arrived', 'seated', 'completed', 'done', 'finished',
};

String _norm(String s) => s.replaceAll(RegExp(r'\s+'), '').toLowerCase();

/// 範本裡的範例列（第 5 批 B-34：忘了刪，範例的「王 先生」變成真的訂位）。名字後面有這個記號的不匯入；
/// 舊範本沒有記號，照那兩封範例 Email 認
const importSampleMark = '（範例）';
bool isImportSample(String name, String email) =>
    name.contains(importSampleMark) || const {'wang@example.com', 'emily@example.com'}.contains(email.trim().toLowerCase());

/// 檔案裡的一列（line＝在檔案裡是第幾列，給人看的）
class ImportRow {
  final int line;
  final String date, time, party, name, phone, email, note, lang;
  /// 有小孩的，預覽寫給老闆看：「大人 2＋小孩 2」「含小孩 1」；沒有＝空的
  final String kids;
  const ImportRow({
    required this.line,
    this.date = '',
    this.time = '',
    this.party = '',
    this.name = '',
    this.phone = '',
    this.email = '',
    this.note = '',
    this.lang = '',
    this.kids = '',
  });

  ImportRow withDate(String date) => ImportRow(
      line: line, date: date, time: time, party: party, name: name, phone: phone, email: email, note: note, lang: lang, kids: kids);

  Map<String, dynamic> toJson() => {
        'date': date,
        'time': time,
        'party': party,
        'name': name,
        'phone': phone,
        'email': email,
        'note': note,
        if (lang.isNotEmpty) 'lang': lang,
      };
}

/// 讀檔的結果：讀到的列，或看不懂的原因（例如找不到「日期」那一欄）
class ImportTable {
  final List<ImportRow> rows;
  final String? problem;
  /// 狀態欄是已取消、未到、已到店的列（不送資料庫）
  final List<ImportIssue> skipped;
  /// 狀態欄看不懂的列（不能匯入）
  final List<ImportIssue> errors;
  /// 檔案有「實際到店日期」那一欄（自己 App 匯出的）：「日期」就是營業日
  final bool bizDates;
  /// 檔案裡有、這裡用不到的欄位（桌號、來源…）：預覽寫出來，不默默丟掉
  final List<String> unused;
  const ImportTable(this.rows, [this.problem, this.skipped = const [], this.errors = const [], this.bizDates = false, this.unused = const []]);
}

/// 預覽裡要老闆看一下的地方（照樣匯入）：時間不在訂位時段（多半是早上、晚上寫錯）、那天公休
String? importTimeNote(ImportRow r, ReservationSettings s, Map<String, ReservationSpecialDay> special) {
  final day = DateTime.tryParse(r.date), at = _minute(r.time);
  if (day == null || at == null) return null;
  if (s.limitsFor(day, special[r.date]).closed) return '那天不開放訂位';
  final slots = s.slotsFor(day);
  if (slots.isEmpty || slots.contains(r.time)) return null;
  // 半夜的排在晚上後面；11:30 開始的店寫 12:10 沒關係，07:30、下午空班的才提醒
  int key(int m) => beforeBizCutoff(m) ? m + 1440 : m;
  final t = key(at), all = [for (final x in slots) key(_minute(x) ?? 0)]..sort();
  final near = all.map((x) => (x - t).abs()).reduce((a, b) => a < b ? a : b);
  return t < all.first || t > all.last || near > 60 ? '不在訂位時段（${slots.first}～${slots.last}）' : null;
}

/// 換日時間前（凌晨）的訂位，檔案的「日期」寫的是哪一種（2026-12-23 測試報告 B-16：原本一律當成營業日，半夜的客人全部晚一天）
enum NightDate {
  /// 客人真的到店那一天：12/28 00:30＝12/27 那晚過了半夜
  calendar,

  /// 營業日：12/28 00:30＝12/28 那晚過了半夜，客人 12/29 凌晨到
  bizDay,
}

/// 凌晨的列（時間早於這家店的換日時間；日期看得懂的才算）
List<ImportRow> nightRows(List<ImportRow> rows) => [
      for (final r in rows)
        if (_minute(r.time) case final m? when beforeBizCutoff(m) && _isDate(r.date)) r,
    ];

/// 真的有這一天（2/30 會被 DateTime 自動算成 3/2，要擋掉，讓預覽說日期不對；Codex P2）
bool _isDate(String s) {
  final d = DateTime.tryParse(s);
  return d != null && s == '${d.year.toString().padLeft(4, '0')}-${_two(d.month)}-${_two(d.day)}';
}

int? _minute(String hhmm) {
  final m = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(hhmm);
  return m == null ? null : int.parse(m[1]!) * 60 + int.parse(m[2]!);
}

/// 照 [as] 把凌晨那幾列的日期換成營業日（資料庫存營業日）。換完發現時間已經過了的（今天剛過的半夜）分出來略過
({List<ImportRow> rows, List<ImportIssue> passed}) applyNightDate(List<ImportRow> rows, NightDate as, DateTime taipeiWallNow) {
  if (as == NightDate.bizDay) return (rows: rows, passed: const []);
  final night = {for (final r in nightRows(rows)) r.line};
  final out = <ImportRow>[], passed = <ImportIssue>[];
  for (final r in rows) {
    if (!night.contains(r.line)) {
      out.add(r);
      continue;
    }
    final d = DateTime.parse(r.date), m = _minute(r.time)!;
    // 只略過「今天剛過的半夜」；更早的照舊讓資料庫說日期已經過了
    final at = DateTime.utc(d.year, d.month, d.day, m ~/ 60, m % 60);
    final today = d.year == taipeiWallNow.year && d.month == taipeiWallNow.month && d.day == taipeiWallNow.day;
    if (today && at.isBefore(taipeiWallNow)) {
      passed.add(ImportIssue(r.line, '${d.month}/${d.day} ${r.time} 已經過了'));
      continue;
    }
    final b = DateTime(d.year, d.month, d.day - 1);
    out.add(r.withDate('${b.year}-${_two(b.month)}-${_two(b.day)}'));
  }
  return (rows: out, passed: passed);
}

/// 第一個有「日期」「姓名」的列當表頭（前面幾列可以是標題、說明）；表頭之後的空白列跳過。
/// cells：每一列每一格的文字（Excel 的日期、時間格已經換成 2026-12-24、19:30）。
/// [today]：台北的今天（沒寫年份的日期照這天推算；測試用，平常不用給）
ImportTable readImportTable(List<List<String>> cells, {DateTime? today}) {
  final day = today ?? taipeiNow();
  int? head;
  final col = <String, int>{};
  for (var i = 0; i < cells.length && i < 20; i++) {
    final found = <String, int>{};
    for (var c = 0; c < cells[i].length; c++) {
      final h = _norm(cells[i][c]);
      if (h.isEmpty) continue;
      for (final e in _headerAliases.entries) {
        if (!found.containsKey(e.key) && e.value.any((a) => _norm(a) == h)) {
          found[e.key] = c;
        }
      }
    }
    if (found.containsKey('date') && found.containsKey('name')) {
      head = i;
      col.addAll(found);
      break;
    }
  }
  if (head == null) {
    return const ImportTable(
        [], '找不到「日期」和「姓名」這兩欄。請用範本，或把第一列改成：日期、時間、人數、姓名、電話、Email、備註');
  }
  final missing = [
    if (!col.containsKey('time')) '時間',
    if (!col.containsKey('party') && !col.containsKey('adult')) '人數',
  ];
  if (missing.isNotEmpty) {
    return ImportTable(const [], '找不到「${missing.join('」「')}」這一欄');
  }

  String at(List<String> r, String k) {
    final c = col[k];
    return c == null || c >= r.length ? '' : r[c].trim();
  }

  final rows = <ImportRow>[];
  final skipped = <ImportIssue>[], errors = <ImportIssue>[];
  for (var i = head + 1; i < cells.length; i++) {
    final r = cells[i];
    if (r.every((v) => v.trim().isEmpty)) continue;
    if (isImportSample(at(r, 'name'), at(r, 'email'))) {
      skipped.add(ImportIssue(i + 1, '範本裡的範例'));
      continue;
    }
    final status = at(r, 'status'), st = _norm(status);
    if (st.isNotEmpty && !_activeStatus.contains(st)) {
      if (_inactiveStatus.contains(st)) {
        skipped.add(ImportIssue(i + 1, '狀態是$status'));
      } else {
        errors.add(ImportIssue(i + 1, '看不懂的狀態「$status」（有效的寫已確認或空白；已取消、未到、已到店的會略過）'));
      }
      continue;
    }
    final (phone, extra) = splitPhone(at(r, 'phone'));
    final p = col.containsKey('party')
        ? partyOf(at(r, 'party'), at(r, 'child'))
        : partyOf(at(r, 'adult'), at(r, 'child'), adults: true);
    rows.add(ImportRow(
      line: i + 1,
      date: normBookingDate(at(r, 'date'), day),
      time: normTime(at(r, 'time')),
      party: p.party,
      name: at(r, 'name'),
      phone: phone,
      email: at(r, 'email'),
      // 小孩幾位、分機、第二支電話放進備註，不會不見
      note: [at(r, 'note'), p.note, extra].where((x) => x.isNotEmpty).join('・'),
      lang: normLang(at(r, 'lang')),
      kids: p.kids,
    ));
  }
  if (rows.isEmpty && skipped.isEmpty && errors.isEmpty) {
    return const ImportTable([], '表頭下面沒有任何訂位');
  }
  final used = col.values.toSet();
  return ImportTable(rows, null, skipped, errors, col.containsKey('arrival'), [
    for (final (i, h) in cells[head].indexed)
      if (h.trim().isNotEmpty && !used.contains(i)) h.trim(),
  ]);
}

/// CSV 一律用 UTF-8 讀；解不開（多半是 Excel 存的 Big5）就請人另存，不要讀成亂碼
String decodeCsvBytes(Uint8List bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    throw const FormatException('這個 CSV 不是 UTF-8 編碼（可能是 Big5），請在 Excel 另存成「CSV UTF-8」或直接存成 .xlsx 再選一次');
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

/// 日期裡的星期：2026/12/27 (日)、2026-12-27（週日）、12月27日 星期日、12/27 (Sun)（第 5 批 B-20）
final _weekdayText = RegExp(
    r'\s*(?:[（(]\s*(?:週|周|星期|禮拜)?\s*[一二三四五六日天]\s*[)）]|(?:週|周|星期|禮拜)\s*[一二三四五六日天]|[（(]?\s*\b(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*\.?\s*[)）]?)',
    caseSensitive: false);

/// 訂位的日期：[normDate] 看得懂的都可以，另外「12/27」「12月27日」沒寫年份的取離今天最近的那一天
/// （今天 12/24：1/3 是明年 1/3；12/20 是剛過去的 12/20，資料庫會說日期已經過了）。第 5 批 B-20
String normBookingDate(String s, DateTime today) {
  final v = normDate(s);
  final m = RegExp(r'^(\d{1,2})\s*[/\-.月]\s*(\d{1,2})\s*日?(?:[\sT]+\d{1,2}:\d{2}(?::\d{2})?)?$').firstMatch(v);
  if (m == null) return v;
  final mo = int.parse(m[1]!), d = int.parse(m[2]!);
  final base = DateTime.utc(today.year, today.month, today.day);
  final near = [
    for (final y in [today.year - 1, today.year, today.year + 1])
      if (DateTime.utc(y, mo, d) case final x when x.month == mo && x.day == d) x,
  ]..sort((a, b) => a.difference(base).inDays.abs().compareTo(b.difference(base).inDays.abs()));
  if (near.isEmpty) return v;
  final x = near.first;
  return '${x.year}-${_two(x.month)}-${_two(x.day)}';
}

/// 一格裡的電話：全形換半形；有分機、寫了兩支的，只留第一支，其他的回傳成一句話（放進備註）。第 5 批 B-20
(String, String) splitPhone(String s) {
  final v = s
      .replaceAllMapped(RegExp('[０-９]'), (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xFEE0))
      .replaceAll('（', '(').replaceAll('）', ')').replaceAll('－', '-').replaceAll('＃', '#').replaceAll('＋', '+').trim();
  final ext = RegExp(r'^(.*?\d)\s*(?:#|分機|轉|ext\.?)\s*[:：]?\s*(\d{1,6})$', caseSensitive: false).firstMatch(v);
  if (ext != null) return (mobileZero(ext[1]!.trim()), '分機 ${ext[2]}');
  final two = v.split(RegExp(r'\s*[/／、,，;；\n]\s*|\s+或\s*')).where((x) => x.isNotEmpty).toList();
  if (two.length > 1 && two.every((x) => x.replaceAll(RegExp(r'\D'), '').length >= 8)) {
    return (mobileZero(two.first), '另一支電話 ${two.skip(1).map(mobileZero).join('、')}');
  }
  return (mobileZero(v), '');
}

/// 手機少了最前面的 0（Excel 把 0912… 當成數字存）：9 開頭剛好 9 碼的補回去，不然打不通、也對不到熟客（B-18）
String mobileZero(String s) {
  final d = s.replaceAll(RegExp(r'[\s\-().]'), '');
  return RegExp(r'^9\d{8}$').hasMatch(d) ? '0$d' : s;
}

/// 2026/12/24、2026-12-24、2026.12.24、2026年12月24日、2026-12-24 19:30、2026/12/24 (四)、民國 115/12/24 → 2026-12-24；
/// 看不懂的照原樣交給資料庫（會回「日期看不懂」）
String normDate(String s) {
  var v = s.trim();
  final noWeek = v.replaceFirst(_weekdayText, ' ').trim();
  if (noWeek != v && RegExp(r'\d').hasMatch(noWeek)) v = noWeek;
  // 民國年：115/12/24、115年12月24日、民國115.12.24（原本資料庫讀成西元 115 年，說「日期已經過了」）
  final roc = RegExp(r'^(?:民國\s*)?(1\d{2})\s*([/\-.年])').firstMatch(v);
  if (roc != null) v = '${int.parse(roc[1]!) + 1911}${roc[2]}${v.substring(roc.end)}';
  // 日之後只能是結尾，或空白／T 加時間（2026-12-240 不能變成 2026-12-24，照原樣交給資料庫說看不懂）
  final m = RegExp(r'^(\d{4})\s*[/\-.年]\s*(\d{1,2})\s*[/\-.月]\s*(\d{1,2})\s*日?(?:[\sT]+\d{1,2}:\d{2}(?::\d{2}(?:\.\d+)?)?)?$')
      .firstMatch(v);
  if (m != null) return '${m[1]}-${_two(int.parse(m[2]!))}-${_two(int.parse(m[3]!))}';
  // Excel 的日期序號（公式算出來的日期格，檔案裡存的是天數，例 46010）
  final serial = RegExp(r'^\d{5}(?:\.\d+)?$').hasMatch(v) ? double.parse(v) : null;
  if (serial != null && serial >= 36526 && serial < 73051) {
    final d = DateTime.utc(1899, 12, 30).add(Duration(days: serial.floor()));
    return '${d.year}-${_two(d.month)}-${_two(d.day)}';
  }
  return v;
}

/// 19:30、19:30:00、19：30、7:30 PM、晚上 7:30、1930、凌晨1:00、中午12:00、7點半、19點30分、19:30-21:30（取開始）、
/// Excel 的時間（一天的幾分之幾，例 0.8125）→ 19:30；看不懂的照原樣
String normTime(String s) {
  var t = s.trim().replaceAll('：', ':');
  // 一段時間（19:30-21:30、19:30～21:30）：訂位要的是開始的時間（第 5 批 B-20）
  final range = RegExp(r'^(.*?\d{1,2}:\d{2})\s*(?:-|–|—|~|～|到|至)\s*\D*\d{1,2}:\d{2}$').firstMatch(t);
  if (range != null) t = range[1]!;
  // 7點、7點半、19點30分
  t = t.replaceFirstMapped(RegExp(r'(\d{1,2})\s*[點\u65F6時](?:\s*(半|\d{1,2})\s*分?)?\s*$'),
      (m) => '${m[1]}:${m[2] == null ? '00' : m[2] == '半' ? '30' : m[2]!.padLeft(2, '0')}');
  if (RegExp(r'^0?\.\d+$').hasMatch(t)) {
    final mins = (double.parse(t) * 24 * 60).round();
    if (mins < 24 * 60) return '${_two(mins ~/ 60)}:${_two(mins % 60)}';
  }
  final pm = RegExp(r'(pm|下午|晚上|傍晚)', caseSensitive: false).hasMatch(t);
  final am = RegExp(r'(am|上午|早上|凌晨|半夜|深夜)', caseSensitive: false).hasMatch(t);
  final noon = t.contains('中午');
  final evening = t.contains('晚上'); // 晚上 12 點＝半夜 12 點
  t = t
      .replaceAll(RegExp(r'(am|pm|上午|下午|晚上|傍晚|早上|凌晨|半夜|深夜|中午)', caseSensitive: false), '')
      .trim();
  var m = RegExp(r'^(\d{1,2}):(\d{2})(?::\d{2})?$').firstMatch(t);
  m ??= RegExp(r'^(\d{1,2})(\d{2})$').firstMatch(t);
  if (m == null) return s.trim();
  var h = int.parse(m[1]!);
  final mi = int.parse(m[2]!);
  if (pm && h < 12) h += 12;
  if (noon && h < 11) h += 12; // 中午 1:00＝13:00；中午 11:30、12:00 照寫的
  if ((am || evening && pm) && h == 12) h = 0;
  if (h > 23 || mi > 59) return s.trim();
  return '${_two(h)}:${_two(mi)}';
}

/// 「4」「4 位」「4人」「4.0」→ 4；其他照原樣
String normParty(String s) {
  final m = RegExp(r'^(\d+)(?:\.0+)?\s*(位|人|pax)?$', caseSensitive: false)
      .firstMatch(s.trim());
  return m == null ? s.trim() : m[1]!;
}

/// 幾位（要幾個位子）、預覽和備註寫小孩幾位。[adults]：第一格是「大人」那一欄（要加小孩才是全部），
/// 不是的話是全部幾位（已經含小孩）。寫在同一格的「2大2小」「大人2 小孩1」也看得懂
({String party, String kids, String note}) partyOf(String cell, String child, {bool adults = false}) {
  final v = cell.trim().replaceAllMapped(RegExp('[０-９]'), (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xFEE0));
  const big = '(?:大人|成人|大)', small = '(?:小孩|兒童|孩童|小朋友|小)', unit = r'\s*(?:位|個|人)?\s*', gap = r'\s*[+＋、,，/&和]?\s*';
  final mixed = RegExp('^(\\d+)$unit$big$gap(\\d+)$unit$small\$').firstMatch(v) ??
      RegExp('^$big\\s*(\\d+)$unit$gap$small\\s*(\\d+)$unit\$').firstMatch(v);
  if (mixed != null) {
    final a = int.parse(mixed[1]!), b = int.parse(mixed[2]!);
    return b == 0 ? (party: '$a', kids: '', note: '') : (party: '${a + b}', kids: '大人 $a＋小孩 $b', note: '小孩 $b');
  }
  final p = normParty(v), c = normParty(child);
  if (const {'', '0', '-', '—', '無', '沒有', '否', 'no'}.contains(c.toLowerCase())) return (party: p, kids: '', note: '');
  final n = int.tryParse(c), a = int.tryParse(p);
  if (n == null) return (party: p, kids: '小孩那一欄看不懂（$c），沒有加', note: '小孩：$c'); // 「2 位 5 歲」：留在備註，不亂加
  if (!adults || a == null) return (party: p, kids: '含小孩 $n', note: '小孩 $n');
  return (party: '${a + n}', kids: '大人 $a＋小孩 $n', note: '小孩 $n');
}

/// 中文／英文／日文、zh／en／ja → zh／en／ja；空白＝中文；其他照原樣（資料庫會說不認得）
String normLang(String s) {
  final v = _norm(s);
  if (v.isEmpty) return '';
  if (['zh', '中文', '中', 'chinese', 'zh-tw'].contains(v)) return 'zh';
  if (['en', '英文', '英', 'english'].contains(v)) return 'en';
  if (['ja', 'jp', '日文', '日', '日本語', 'japanese'].contains(v)) return 'ja';
  return s.trim();
}

/// CSV（Excel 存的、Google 試算表下載的）：處理引號、BOM、\r\n；引號沒收尾丟 FormatException（中文訊息）
List<List<String>> parseCsv(String text) {
  var s = text.startsWith('﻿') ? text.substring(1) : text;
  // Excel 存成「CSV（分號分隔）」的檔案：第一列沒有逗號、有分號就用分號
  final first = s.split('\n').first;
  final sep = !first.contains(',') && first.contains(';') ? ';' : ',';
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  var quoteRow = 0; // 引號開始的那一列（給人看的列號）
  for (var i = 0; i < s.length; i++) {
    final ch = s[i];
    if (quoted) {
      if (ch == '"') {
        if (i + 1 < s.length && s[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(ch);
      }
    } else if (ch == '"' && cell.isEmpty) {
      quoted = true;
      quoteRow = rows.length + 1;
    } else if (ch == sep) {
      row.add(cell.toString());
      cell.clear();
    } else if (ch == '\n' || ch == '\r') {
      if (ch == '\r' && i + 1 < s.length && s[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      rows.add(row);
      row = <String>[];
    } else {
      cell.write(ch);
    }
  }
  // 引號開了沒收尾：後面所有列都會被吞進同一格、少掉訂位，不能默默匯入（Codex P2）
  if (quoted) {
    throw FormatException('CSV 有一格的引號沒有收尾（大約在第 $quoteRow 列），請檢查後再選一次');
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    rows.add(row);
  }
  return rows;
}

/// 一列的問題或略過原因（line＝檔案裡的列號）
class ImportIssue {
  final int line;
  final String text;
  const ImportIssue(this.line, this.text);
}

/// 資料庫 reservation_import 回的結果（預覽或真的匯入）
class ImportResult {
  final String? batchId;
  final int inserted;
  final int ready; // 預覽：可以匯入幾筆
  final List<ImportIssue> errors;
  final List<ImportIssue> skipped;
  final bool repeat;
  const ImportResult({
    this.batchId,
    this.inserted = 0,
    this.ready = 0,
    this.errors = const [],
    this.skipped = const [],
    this.repeat = false,
  });

  /// 加上 App 讀檔時就略過、看不懂的列（狀態欄），照列號排好
  ImportResult withLocal(List<ImportIssue> localSkipped, List<ImportIssue> localErrors) {
    int byLine(ImportIssue a, ImportIssue b) => a.line.compareTo(b.line);
    return ImportResult(
      batchId: batchId,
      inserted: inserted,
      ready: ready,
      errors: [...localErrors, ...errors]..sort(byLine),
      skipped: [...localSkipped, ...skipped]..sort(byLine),
      repeat: repeat,
    );
  }

  /// rows：送出去的那些列（資料庫回的 row 是第幾個，從 1 開始；換成檔案裡的列號）
  factory ImportResult.fromJson(Map<String, dynamic> j, List<ImportRow> rows) {
    int line(dynamic r) {
      final i = (r as num).toInt() - 1;
      return i >= 0 && i < rows.length ? rows[i].line : i + 1;
    }

    List<ImportIssue> list(String k, String field) => [
          for (final e in (j[k] as List? ?? const []))
            ImportIssue(line((e as Map)['row']), '${e[field] ?? ''}'),
        ];
    return ImportResult(
      batchId: j['batch'] as String?,
      inserted: (j['inserted'] as num?)?.toInt() ?? 0,
      ready: (j['ready'] as num?)?.toInt() ?? 0,
      errors: list('errors', 'message'),
      skipped: list('skipped', 'reason'),
      repeat: j['repeat'] == true,
    );
  }
}

/// 匯入過的一批
class ImportBatch {
  final String id;
  final DateTime createdAt;
  final String? fileName;
  final int total, inserted, skipped;
  final DateTime? undoneAt;
  final int? undoneCount;
  const ImportBatch({
    required this.id,
    required this.createdAt,
    this.fileName,
    required this.total,
    required this.inserted,
    required this.skipped,
    this.undoneAt,
    this.undoneCount,
  });

  factory ImportBatch.fromRow(Map<String, dynamic> r) => ImportBatch(
        id: r['id'] as String,
        createdAt: DateTime.parse(r['created_at'] as String),
        fileName: r['file_name'] as String?,
        total: (r['total_rows'] as num).toInt(),
        inserted: (r['inserted'] as num).toInt(),
        skipped: (r['skipped'] as num).toInt(),
        undoneAt: r['undone_at'] == null
            ? null
            : DateTime.parse(r['undone_at'] as String),
        undoneCount: (r['undone_count'] as num?)?.toInt(),
      );
}
