/// POS 報表上傳（老闆 2026-12-17「先做報表上傳」）：Eats365、肚肚，以及其他 POS 下載的
/// 交易明細（一筆訂單一列）或每日報表（一天一列），照營業日加總成每天一列，交給資料庫的 revenue_import
/// 預覽、匯入（跟營收搬家同一條路：同一天已經有營收就略過，不會重複算）。
/// iCHEF 的小結／關帳報表照舊用 revenue_import.dart 的 readIchefCloseReport。
///
/// 欄名是照各家公開的說明文件和常見寫法整理的（Eats365 說明中心；肚肚的說明網站讀不到），
/// 還沒有用真的檔案核對過：讀不懂時畫面會帶去「自己對應欄位」。
library;

import 'booking_import.dart' show ImportIssue;
import 'biz_cutoff.dart';
import 'pay_method_map.dart';
import 'revenue_import.dart';
import 'revenue_lines.dart';

/// 報表從哪一家 POS 來
enum PosSource { auto, ichef, eats365, dudoo, other }

extension PosSourceText on PosSource {
  String get label => switch (this) {
        PosSource.auto => '自動辨識',
        PosSource.ichef => 'iCHEF',
        PosSource.eats365 => 'Eats365',
        PosSource.dudoo => '肚肚',
        PosSource.other => '其他',
      };

  /// 去哪裡下載（給人看的）
  String get howTo => switch (this) {
        PosSource.auto =>
          '直接選 POS 下載的 Excel 或 CSV，App 會自己認是哪一家的報表。認不出來可以自己對應欄位。',
        PosSource.ichef =>
          'iCHEF 後台「報表 → 小結／關帳」，選日期區間後下載 Excel。每天的現金、刷卡照關帳帶進來。',
        PosSource.eats365 =>
          'Eats365 後台「報表 → 交易報表」，選日期區間後匯出 Excel。作廢、退款的訂單不算，凌晨換日前的訂單算前一天。',
        PosSource.dudoo => '肚肚店家後台的「報表」，下載交易紀錄或每日營業報表（Excel 或 CSV）。作廢、退款的訂單不算。',
        PosSource.other => '任何 POS 下載的交易明細或每日報表都可以試試；欄名認不得的話，選完檔案可以自己對應欄位。',
      };
}

/// 認哪一家：iCHEF 看表頭；Eats365、肚肚看檔名和前幾列有沒有寫到；都不是回 null
PosSource? detectPos(List<List<String>> cells, {String? fileName}) {
  if (isIchefCloseReport(cells)) return PosSource.ichef;
  final top = [fileName ?? '', for (final r in cells.take(8)) r.join(' ')]
      .join(' ')
      .toLowerCase();
  if (top.contains('eats365')) return PosSource.eats365;
  if (top.contains('肚肚') || top.contains('dudoo')) return PosSource.dudoo;
  return null;
}

/// 表頭：去掉空白、括號裡的單位（「淨銷售額 (NT$)」→「淨銷售額」）、標點，英文小寫
String _key(String s) => s
    .replaceAll(RegExp(r'[（(][^）)]*[）)]'), '')
    .replaceAll(RegExp(r'[\s_\-.:：/／#*]+'), '')
    .toLowerCase();

// ---- 每一欄認得的寫法（越前面越優先）----

/// 營業日（POS 已經照營業日算好）：不再照換日時間往前推
const _bizDateNames = [
  '營業日',
  '營業日期',
  '帳務日',
  '帳務日期',
  '營業日別',
  'businessdate',
  'businessday',
  'tradingdate',
  'accountingdate'
];

/// 結帳／付款時間（優先）、下單時間、一般的日期時間
const _timeNames = [
  '結帳時間',
  '付款時間',
  '支付時間',
  '交易時間',
  '完成時間',
  '關帳時間',
  '結單時間',
  'checkouttime',
  'paymenttime',
  'paidtime',
  'paidat',
  'closedtime',
  'closetime',
  'settledtime',
  'completedtime',
  'transactiontime',
  '下單時間',
  '點餐時間',
  '開單時間',
  '建立時間',
  '訂單時間',
  '消費時間',
  '來店時間',
  'ordertime',
  'ordereddate',
  'createdtime',
  'createdat',
  'createtime',
  'orderdatetime',
  '日期時間',
  '交易日期',
  '訂單日期',
  '結帳日期',
  '消費日期',
  '日期',
  '時間',
  'datetime',
  'transactiondate',
  'orderdate',
  'date',
  'time',
];

/// 營業額：淨額優先（扣掉折扣），沒有才用訂單金額、總計
const _saleNames = [
  '淨銷售額',
  '銷售淨額',
  '營業淨額',
  '淨營業額',
  '淨額',
  '實收金額',
  '實收',
  '實際收款',
  '銷售額',
  '營業額',
  '營收',
  'netsales',
  'netamount',
  'netrevenue',
  'net',
  'sales',
  'revenue',
  '結帳金額',
  '訂單金額',
  '訂單總額',
  '應收金額',
  '消費金額',
  '總金額',
  '總計',
  '合計',
  '金額',
  '總額',
  'ordertotal',
  'grandtotal',
  'totalamount',
  'total',
  'amount',
];

/// 付款金額（一張訂單分兩種付款時，每一列是一種付款的金額）
const _payAmountNames = [
  '付款金額',
  '支付金額',
  '收款金額',
  '實付金額',
  'paymentamount',
  'paidamount',
  'tenderamount',
  'amountpaid'
];

/// 付款方式（一筆訂單一列的報表）
const _payMethodNames = [
  '付款方式',
  '支付方式',
  '結帳方式',
  '收款方式',
  '付款類型',
  '支付類型',
  '付款別',
  'paymentmethod',
  'paymenttype',
  'tender',
  'tendertype',
  'payment'
];

const _statusNames = [
  '訂單狀態',
  '交易狀態',
  '結帳狀態',
  '付款狀態',
  '狀態',
  'orderstatus',
  'transactionstatus',
  'paymentstatus',
  'status'
];

const _orderNames = [
  '訂單編號',
  '訂單號碼',
  '訂單號',
  '單號',
  '交易編號',
  '交易序號',
  '帳單編號',
  '結帳單號',
  'ordernumber',
  'orderno',
  'orderid',
  'order',
  'checknumber',
  'billnumber',
  'receiptnumber',
  'transactionid'
];

const _guestNames = [
  '來客數',
  '用餐人數',
  '人數',
  '客數',
  '來客',
  '顧客人數',
  '客人數',
  'numberofcustomers',
  'customers',
  'noofguests',
  'guests',
  'guestcount',
  'pax',
  'covers'
];

/// 這些狀態的訂單不算（作廢、取消、退款、還沒結帳）
final _excludedStatus = RegExp(
    r'(void|cancel|refund|delete|unpaid|not\s*paid|pending|作廢|取消|退款|退貨|退單|註銷|刪除|未結|未付|未收|未完成|待付|待結)',
    caseSensitive: false);

/// 一天一列的報表裡，一欄一種付款方式（「現金」「信用卡」「LINE Pay」）：欄名認得出來就算付款欄。
/// [more]：用自己分類的店（ops 0282）另外認外送平台（Uber Eats、foodpanda…），記在自己的收款方式；
/// 固定欄位的店照舊不認（外送那一欄不當付款欄）。
/// [own]：店自己的收款方式、之前選過的付款方式（儲值金、員工餐券…），欄名一樣就是付款欄；
/// 原本只認固定名單，自己取的名字整欄被略過、收款對不上（GPT CR-AC-12，2026-12-22）
String? _payColumnKind(String header, {bool more = false, Set<String> own = const {}}) {
  final k = _key(header);
  if (k.isEmpty) return null;
  // 手續費、筆數、折扣、退款不是收到的錢（「信用卡手續費」「信用卡（手續費）」「現金筆數」；
  // 看原本的表頭，括號裡寫的也算；Codex P2）；「現金差額」「現金盤點」也不是
  if (RegExp(r'(手續費|費用|fee|筆數|次數|count|折扣|discount|退款|refund|找零|change|tip|小費|差額|短收|溢收|短溢|盤點|實點|支出|結餘|餘額|零用金|週轉金|周轉金)')
      .hasMatch(header.toLowerCase())) return null;
  // 外送平台的抽成、佣金也不是收到的錢
  if (more &&
      RegExp(r'(抽成|佣金|commission|服務費)').hasMatch(header.toLowerCase())) {
    return null;
  }
  if (more &&
      RegExp(r'^(ubereats|foodpanda|熊貓外送|熊貓|lalamove|grabfood|外送平台|外送金額|外送收入|外送營收)')
          .hasMatch(k)) {
    return 'delivery';
  }
  if (RegExp(r'^(ae|amex|美國運通|運通|americanexpress)').hasMatch(k)) return 'amex';
  if (RegExp(r'^(信用卡|刷卡|creditcard|card|visa|master|jcb|銀聯|unionpay)')
      .hasMatch(k)) return 'card';
  if (RegExp(
          r'^(現金|cash|linepay|街口|jkopay|applepay|googlepay|samsungpay|悠遊|easycard|一卡通|ipass|台灣pay|twpay|pxpay|全支付|全盈|悠遊付|icashpay|電子支付|行動支付|禮券|餐券|其他付款|其他支付)')
      .hasMatch(k)) {
    return 'cash';
  }
  if (own.contains(payMethodKey(_payColName(header)))) return 'cash';
  return null;
}

/// 這一欄的欄名是不是一種付款方式（「LINE Pay」「街口」「Uber Eats」、店自己的收款方式）：
/// 用自己分類的店照範本讀檔時，沒有同名收款方式的付款欄也帶得進來（ops 0361）
bool isPayColumn(String header, {Set<String> own = const {}}) => _payColumnKind(header, more: true, own: own) != null;

/// 店自己的收款方式（使用中）、之前選過的付款方式的名字（[payMap] 的鍵本來就是比對用的寫法）
Set<String> ownPayNames(RevenueLineSet lines, Map<String, String> payMap) => {
      if (lines.inUse) ...[
        for (final l in lines.pay)
          if (l.active) payMethodKey(l.name),
        ...payMap.keys,
      ],
    };

/// 付款方式這一格寫的是哪一種：card 刷卡、amex、其他（現金、行動支付都算一般收款）
String _payKind(String text) {
  // 悠遊卡、一卡通、icash 這類儲值卡跟一天一列的付款欄一樣算一般收款，要先認，免得被「card」當成刷卡（Codex P2）
  if (RegExp(
          r'(悠遊|easy\s*card|一卡通|ipass|icash|有錢卡|happycash|禮物卡|gift\s*card|儲值)',
          caseSensitive: false)
      .hasMatch(text)) return 'cash';
  if (RegExp(r'(\bAE\b|AMEX|美國運通|American\s*Express)', caseSensitive: false)
      .hasMatch(text)) return 'amex';
  if (RegExp(r'(信用卡|刷卡|credit|card|visa|master|jcb|銀聯|union\s*pay)',
          caseSensitive: false)
      .hasMatch(text)) return 'card';
  return 'cash';
}

/// 找到的欄位
class _Cols {
  final int date;
  final bool bizDate;
  final int sale;
  final int? payAmount, payMethod, order, guests;

  /// 訂單狀態、付款狀態都要看：訂單「完成」但「未付款」的也不算（GPT CR-AC-11）
  final List<int> status;
  final List<(int, String)> payCols;

  /// 日期、時間分兩欄的報表：時間那一欄
  final int? time;
  const _Cols(
      this.date,
      this.bizDate,
      this.sale,
      this.payAmount,
      this.payMethod,
      this.status,
      this.order,
      this.guests,
      this.payCols,
      this.time);
}

/// 只有幾點幾分、沒有日期的一格（「19:30」「19:30:05」）
final _timeOnly = RegExp(
    r'^(上午|下午|早上|晚上|凌晨|中午)?\s*\d{1,2}[:：]\d{2}([:：]\d{2})?\s*(am|pm|上午|下午)?$',
    caseSensitive: false);

/// 只有時間的一格（「19:30:00」「上午 02:10:00」「2:10 AM」）→ (時, 分, 秒)；看不懂回 null
(int, int, int)? _clock(String raw) {
  final v = raw.trim().replaceAll('：', ':');
  if (!_timeOnly.hasMatch(v)) return null;
  final m = RegExp(r'(\d{1,2}):(\d{2})(?::(\d{2}))?').firstMatch(v)!;
  var hh = int.parse(m[1]!);
  final mi = int.parse(m[2]!), ss = int.parse(m[3] ?? '0');
  final pm = RegExp(r'(pm|下午|晚上)', caseSensitive: false).hasMatch(v);
  final am = RegExp(r'(am|上午|早上|凌晨)', caseSensitive: false).hasMatch(v);
  if (pm || am) {
    if (hh < 1 || hh > 12) return null;
    if (pm && hh != 12) hh += 12;
    if (am && hh == 12) hh = 0;
  } else if (RegExp('中午').hasMatch(v) && hh < 12) {
    hh += 12;
  }
  if (hh > 23 || mi > 59 || ss > 59) return null;
  return (hh, mi, ss);
}

/// [sample]＝表頭下面的幾列資料：用來分辨「有日期的欄」和「只有幾點的欄」
/// （例如「日期」「結帳時間」分兩欄：結帳時間名字比較優先，但它只有幾點，不能拿來當日期；Codex P2）
_Cols? _findCols(List<String> h,
    {List<List<String>> sample = const [], bool more = false, Set<String> own = const {}}) {
  final keys = [for (final c in h) _key(c)];
  List<int> all(List<String> names, {Set<int> not = const {}}) => [
        for (final n in names)
          for (var c = 0; c < keys.length; c++)
            if (!not.contains(c) && keys[c] == n) c,
      ];
  int? pick(List<String> names, {Set<int> not = const {}}) {
    final a = all(names, not: not);
    return a.isEmpty ? null : a.first;
  }

  String cell(List<String> r, int c) => c < r.length ? r[c].trim() : '';
  bool hasDates(int c) => sample.any((r) => posCellTime(cell(r, c)) != null);
  bool onlyTimes(int c) {
    final v = [for (final r in sample) cell(r, c)].where((x) => x.isNotEmpty);
    return v.isNotEmpty && v.every(_timeOnly.hasMatch);
  }

  final biz = pick(_bizDateNames);
  final timeCols = all(_timeNames);
  final int? date;
  if (biz != null) {
    date = biz;
  } else if (sample.isEmpty || timeCols.isEmpty) {
    date = timeCols.isEmpty ? null : timeCols.first;
  } else {
    date = timeCols.firstWhere(hasDates,
        orElse: () => timeCols.firstWhere((c) => !onlyTimes(c),
            orElse: () => timeCols.first));
  }
  if (date == null) return null;
  final payCols = <(int, String)>[
    for (var c = 0; c < h.length; c++)
      if (c != date && _payColumnKind(h[c], more: more, own: own) != null)
        (c, _payColumnKind(h[c], more: more, own: own)!),
  ];
  final payColSet = {for (final p in payCols) p.$1};
  final payAmount = pick(_payAmountNames, not: {date});
  final sale = pick(_saleNames, not: {date, ...payColSet}) ?? payAmount;
  if (sale == null && payCols.isEmpty) return null;
  return _Cols(
    date,
    biz != null,
    sale ?? -1,
    payAmount == sale ? null : payAmount,
    pick(_payMethodNames, not: {date}),
    all(_statusNames, not: {date}),
    pick(_orderNames, not: {date}),
    pick(_guestNames, not: {date}),
    payCols,
    biz != null
        ? null
        : sample.isEmpty
            ? pick(const [
                '時間',
                'time',
                '結帳時間',
                '下單時間',
                'checkouttime',
                'ordertime'
              ], not: {
                date
              })
            : [
                for (final c
                    in all(const ['時間', 'time'], not: {date}) + timeCols)
                  if (c != date) c
              ]
                .cast<int?>()
                .firstWhere((c) => onlyTimes(c!), orElse: () => null),
  );
}

/// POS 報表的表頭在第幾列（前 20 列裡，同時有日期和金額的那一列）；看不出來回 null。
/// [more]：用自己分類的店（ops 0282），外送平台的欄（Uber Eats、foodpanda）也算金額欄（Codex P2：
/// 只有外送欄的報表不然會被當成看不懂）
int? posReportHeader(List<List<String>> cells, {bool more = false, Set<String> own = const {}}) {
  for (var i = 0; i < cells.length && i < 20; i++) {
    if (_findCols(cells[i], more: more, own: own) != null) return i;
  }
  return null;
}

/// 「2026/11/10 23:58:01」「2026-11-10T23:58:01+08:00」「2026/11/10 下午 11:58:01」「11/10/2026 11:58 PM」
/// 「2026/11/10」、Excel 的日期時間序號 → (時間, 有沒有寫到幾點)；看不懂回 null
(DateTime, bool)? posCellTime(String raw) {
  var v = raw.trim().replaceAll('：', ':').replaceAllMapped(RegExp('[０-９]'),
      (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xFF10 + 0x30));
  if (v.isEmpty) return null;
  final pm = RegExp(r'(pm|下午|晚上)', caseSensitive: false).hasMatch(v);
  final am = RegExp(r'(am|上午|早上|凌晨)', caseSensitive: false).hasMatch(v);
  v = v
      .replaceAll(RegExp(r'(am|pm|上午|下午|晚上|早上|凌晨)', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  // 毫秒不管；有寫時區的（Z、+00:00）記下來，最後換成台灣時間（GPT CR-AC-23：原本直接拿掉，
  // 2026-11-30T23:30:00Z 會被當成 11/30 23:30，其實是台灣 12/1 07:30）。沒寫時區的照店家當地時間
  int? offsetMin;
  v = v.replaceFirstMapped(
      RegExp(r'(\d{1,2}:\d{2}(?::\d{2})?)(?:\.\d+)?(Z|[+-]\d{2}:?\d{2})?$'),
      (m) {
    final z = m[2];
    if (z == 'Z') {
      offsetMin = 0;
    } else if (z != null) {
      final digits = z.substring(1).replaceAll(':', '');
      final mins = int.parse(digits.substring(0, 2)) * 60 + int.parse(digits.substring(2));
      offsetMin = z.startsWith('-') ? -mins : mins;
    }
    return m[1]!;
  });
  int? y, mo, d;
  String? rest;
  var m =
      RegExp(r'^(\d{4})\s*[/\-.年]\s*(\d{1,2})\s*[/\-.月]\s*(\d{1,2})\s*日?(.*)$')
          .firstMatch(v);
  if (m != null) {
    y = int.parse(m[1]!);
    mo = int.parse(m[2]!);
    d = int.parse(m[3]!);
    rest = m[4];
  } else {
    m = RegExp(r'^(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{4})(.*)$').firstMatch(v);
    if (m != null) {
      final a = int.parse(m[1]!), b = int.parse(m[2]!);
      y = int.parse(m[3]!);
      // 11/10/2026（月/日）；第一個數字大於 12 才是 日/月
      (mo, d) = a > 12 ? (b, a) : (a, b);
      rest = m[4];
    }
  }
  if (y != null) {
    final t = RegExp(r'^[\sT]*(?:(\d{1,2}):(\d{2})(?::(\d{2}))?)?\s*$')
        .firstMatch(rest ?? '');
    if (t == null) return null;
    final hasTime = t[1] != null;
    var hh = int.parse(t[1] ?? '0');
    final mi = int.parse(t[2] ?? '0'), ss = int.parse(t[3] ?? '0');
    if (pm && hh < 12) hh += 12;
    if (am && hh == 12) hh = 0;
    if (hh > 23 || mi > 59 || ss > 59) return null;
    final dt = DateTime(y, mo!, d!, hh, mi, ss);
    if (dt.year != y || dt.month != mo || dt.day != d)
      return null; // 11/31 這種不存在的不收
    final off = offsetMin;
    if (off != null && hasTime) {
      // 寫了時區：先換回 UTC，再換成台灣時間（+8）
      final tw = DateTime.utc(y, mo, d, hh, mi, ss).subtract(Duration(minutes: off)).add(const Duration(hours: 8));
      return (DateTime(tw.year, tw.month, tw.day, tw.hour, tw.minute, tw.second), true);
    }
    return (dt, hasTime);
  }
  if (RegExp(r'^\d{5}(?:\.\d+)?$').hasMatch(v)) {
    final serial = double.parse(v);
    if (serial < 36526 || serial >= 73051) return null;
    final u = DateTime.utc(1899, 12, 30)
        .add(Duration(seconds: (serial * 86400).round()));
    return (
      DateTime(u.year, u.month, u.day, u.hour, u.minute, u.second),
      serial != serial.floorToDouble()
    );
  }
  return null;
}

String _ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// 現在是哪個營業日（換日時間前算前一天）
String currentBizDate(DateTime now, {int? cutoffMinutes}) {
  final before =
      now.hour * 60 + now.minute < (cutoffMinutes ?? bizCutoffMinutes);
  return _ymd(before ? DateTime(now.year, now.month, now.day - 1) : now);
}

/// 讀 POS 報表的結果：每天一列＋給人看的說明
class PosReport {
  final RevenueImportTable table;

  /// 預覽上面要說的（例如「作廢、退款 3 筆不算」「報表沒有付款方式」）
  final List<String> notes;

  /// 今天（還沒打烊）那一天先不匯入（使用者可以選「今天已經打烊，一起匯入」）
  final String? heldToday;

  /// 一筆訂單一列（true）或一天一列
  final bool perOrder;
  const PosReport(this.table,
      {this.notes = const [], this.heldToday, this.perOrder = false});
}

class _Day {
  int line;
  double cash = 0, card = 0, amex = 0, sale = 0;
  int guests = 0, orders = 0;
  bool hasGuests = false;

  /// 每種付款方式的金額（檔案裡的寫法 → 金額；用自己分類的店對到收款方式用，ops 0282）
  final methods = <String, double>{};
  _Day(this.line);

  void addMethod(String name, double v) => methods[name] = (methods[name] ?? 0) + v;
}

/// 付款欄的名字：「LINE Pay (NT\$)」→「LINE Pay」
String _payColName(String header) {
  final n = header.replaceAll(RegExp(r'[（(][^）)]*[）)]'), '').trim();
  return n.isEmpty ? header.trim() : n;
}

/// 讀 POS 報表（Eats365、肚肚、其他）：照營業日加總。
/// [saleKey]：營業額記在哪一欄（同 readIchefCloseReport）；[now]：現在時間（判斷今天打烊了沒）；
/// [includeToday]：今天已經打烊，今天也一起匯入。
/// [payMap]：用自己分類的店，老闆選過的付款方式 → 收款方式（ops 0282；同 readIchefCloseReport）。
String _cell(List<String> r, int c) =>
    c >= 0 && c < r.length ? r[c].trim() : '';

/// 有寫到幾點幾分（不是 00:00:00）
bool _timed((DateTime, bool)? t) =>
    t != null &&
    t.$2 &&
    (t.$1.hour != 0 || t.$1.minute != 0 || t.$1.second != 0);

// 明確標了時區的交易時間轉到台灣後可能正好是 00:00。和 Excel 自動補的午夜區分。
bool _zoned(String raw) => RegExp(r'[:：][0-9０-９]{2}(?:\.[0-9０-９]+)?(?:Z|[+-][0-9０-９]{2}[:：]?[0-9０-９]{2})$').hasMatch(raw);

bool _rowHasTime(List<String> r, _Cols col) {
  final t = _when(r, col);
  return t != null && t.$2 && (_timed(t) || _zoned(_cell(r, col.date)) ||
      col.time != null && _clock(_cell(r, col.time!)) != null);
}

/// 日期、時間分兩欄：日期那格沒寫幾點就接上時間那一欄
(DateTime, bool)? _when(List<String> r, _Cols col) {
  final t = posCellTime(_cell(r, col.date));
  if (t == null || col.time == null) return t;
  // 有寫幾點就用它；剛好 00:00:00 多半是 Excel 的日期格自己補的，照樣接上時間那一欄（Codex P2）
  if (_timed(t) || _zoned(_cell(r, col.date))) return t;
  final c = _clock(_cell(r, col.time!));
  if (c == null) return t;
  final (hh, mi, ss) = c;
  return (DateTime(t.$1.year, t.$1.month, t.$1.day, hh, mi, ss), true);
}

/// 這是有寫到交易時間的 POS 報表嗎（一筆一列、要照換日時間分營業日）。
/// 範本的讀法會把時間丟掉，這種要走 POS 的讀法（Codex P2）
bool posReportHasTimes(List<List<String>> cells) {
  final head = posReportHeader(cells);
  if (head == null) return false;
  final col = _findCols(cells[head], sample: [
    for (var i = head + 1; i < cells.length && i <= head + 30; i++) cells[i]
  ]);
  if (col == null || col.bizDate) return false;
  for (var i = head + 1; i < cells.length; i++) {
    if (_rowHasTime(cells[i], col)) return true;
  }
  return false;
}

PosReport readPosReport(
  List<List<String>> cells, {
  RevenueLineSet lines = RevenueLineSet.empty,
  required String saleKey,
  required DateTime now,
  int? cutoffMinutes,
  bool includeToday = false,
  String source = 'POS',
  Map<String, String> payMap = const {},
}) {
  final own = ownPayNames(lines, payMap);
  final head = posReportHeader(cells, more: lines.inUse, own: own);
  if (head == null) {
    return const PosReport(
        RevenueImportTable([], '找不到日期和金額的欄位，看不出是哪一種 POS 報表'));
  }
  final h = cells[head];
  final col = _findCols(h, sample: [
    for (var i = head + 1; i < cells.length && i <= head + 30; i++) cells[i]
  ], more: lines.inUse, own: own)!;
  String at(List<String> r, int c) => c >= 0 && c < r.length ? r[c].trim() : '';
  // 空白＝0；有字卻不是數字＝看不懂（null）
  double? money(String s) {
    final n = normMoney(s); // 「-」單獨一格也是 0
    return n.isEmpty ? 0 : double.tryParse(n);
  }

  if (lines.inUse && lines.pay.every((l) => !l.active)) {
    return const PosReport(RevenueImportTable(
        [], '這家店還沒有使用中的收款方式，請先到「收款方式、營收分類」新增，才能讀 POS 的報表'));
  }

  // 日期欄有沒有寫到幾點：有的話照換日時間分營業日；POS 已經給營業日的不再推
  final body = [for (var i = head + 1; i < cells.length; i++) i];
  (DateTime, bool)? when(List<String> r) => _when(r, col);

  // 收款照現金、刷卡…各欄加：沒有付款方式欄，或有付款方式欄卻沒有任何金額欄（只能看各欄；Codex P2）
  final usePayCols = col.payCols.isNotEmpty &&
      (col.payMethod == null || (col.sale < 0 && col.payAmount == null));
  final hasTimes = !col.bizDate && body.any((i) => _rowHasTime(cells[i], col));
  final cutoff = cutoffMinutes ?? bizCutoffMinutes;
  final today = currentBizDate(now, cutoffMinutes: cutoff);

  final days = <String, _Day>{};
  final skipped = <ImportIssue>[];
  final badDays = <String>{};
  var excluded = 0, dupes = 0;
  final seenOrders = <String, String>{}; // 訂單編號 → 第一次看到的「金額|付款方式」
  final countedSale = <String>{}; // 付款金額另外一欄時：訂單金額每張只算一次
  final orderIds = <String>{};
  for (final i in body) {
    final r = cells[i];
    if (r.every((v) => v.trim().isEmpty)) continue;
    final first = [for (final v in r.take(3)) _key(v)];
    if (first.any((v) => const {
          '合計',
          '總計',
          '小計',
          '總和',
          '加總',
          'total',
          'sum',
          'subtotal',
          'grandtotal'
        }.contains(v))) continue;
    final rawDate = at(r, col.date);
    final t = when(r);
    if (t == null) {
      // 日期空白的（例如報表底下的說明）不算一天；有寫東西但看不懂才說
      if (rawDate.isNotEmpty) skipped.add(ImportIssue(i + 1, '日期看不懂：$rawDate'));
      continue;
    }
    if (col.status.any((c) => _excludedStatus.hasMatch(at(r, c)))) {
      excluded++;
      continue;
    }
    final dt = t.$1;
    final biz = hasTimes && t.$2 && dt.hour * 60 + dt.minute < cutoff
        ? DateTime(dt.year, dt.month, dt.day - 1)
        : dt;
    final date = _ymd(biz);

    final orderId = col.order == null ? '' : at(r, col.order!);
    final saleText = col.sale >= 0 ? at(r, col.sale) : '';
    var sale = col.sale >= 0 ? money(saleText) : 0.0;
    String? bad = sale == null ? '金額「$saleText」' : null;
    double? payAmt;
    if (col.payAmount != null) {
      payAmt = money(at(r, col.payAmount!));
      if (payAmt == null) bad ??= '付款金額「${at(r, col.payAmount!)}」';
    }
    var cash = 0.0, card = 0.0, amex = 0.0;
    final rowMethods = <String, double>{};
    if (usePayCols) {
      for (final (c, kind) in col.payCols) {
        final v = money(at(r, c));
        if (v == null) {
          bad ??= '${h[c].trim()}「${at(r, c)}」';
          continue;
        }
        final name = _payColName(h[c]);
        rowMethods[name] = (rowMethods[name] ?? 0) + v;
        if (kind == 'delivery') {
          // 只有用自己分類的店才有這一種（記在自己的收款方式）；營業額另外算的話不重複加
          if (col.sale < 0) sale = sale! + v;
          continue;
        }
        if (kind == 'card') {
          card += v;
        } else if (kind == 'amex') {
          amex += v;
        } else {
          cash += v;
        }
      }
      if (col.sale < 0) sale = cash + card + amex + (sale ?? 0);
    }
    if (bad != null) {
      skipped.add(ImportIssue(i + 1, '$bad 不是金額，$date 這天先不匯入'));
      badDays.add(date);
      continue;
    }

    // 同一張訂單出現兩次：金額、付款方式都一樣＝重複的列，不再算
    final method = col.payMethod == null ? '' : at(r, col.payMethod!);
    // 付款金額另外一欄時把付款金額也算進去：同一張訂單拆兩種付款照樣都算，一模一樣的列才去掉（Codex P2）
    if (orderId.isNotEmpty) {
      final paid = col.payAmount == null ? '' : at(r, col.payAmount!);
      // 收款分好幾欄（現金、刷卡…）也算進去：同一張訂單拆成兩列照樣都算（Codex P2）
      final pays = [for (final (c, _) in col.payCols) at(r, c)].join(',');
      final sig = '$date|$saleText|$method|$paid|$pays';
      if (seenOrders['$orderId|$sig'] != null) {
        dupes++;
        continue;
      }
      seenOrders['$orderId|$sig'] = sig;
    }
    final day = days.putIfAbsent(date, () => _Day(i + 1));
    // 付款金額另外一欄：收款照付款金額加，營業額每張訂單只算一次
    final firstOfOrder = orderId.isEmpty || countedSale.add('$date|$orderId');
    // 收款分好幾欄、另外有訂單金額：同一張訂單拆成幾列付款，營業額也只算一次（Codex P2）
    if (col.payAmount != null || (usePayCols && col.sale >= 0)) {
      if (firstOfOrder) day.sale += sale!;
    } else {
      day.sale += sale!;
    }
    if (!usePayCols) {
      final amt = payAmt ?? sale!;
      day.addMethod(col.payMethod == null ? payMethodBlank : method, amt);
      switch (_payKind(method)) {
        case 'card':
          day.card += amt;
        case 'amex':
          day.amex += amt;
        default:
          day.cash += amt;
      }
    } else {
      day.cash += cash;
      day.card += card;
      day.amex += amex;
      for (final e in rowMethods.entries) {
        day.addMethod(e.key, e.value);
      }
    }
    if (col.guests != null && firstOfOrder) {
      final g = double.tryParse(normGuests(at(r, col.guests!)));
      if (g != null) {
        day.guests += g.round();
        day.hasGuests = true;
      }
    }
    if (firstOfOrder) day.orders++;
    if (orderId.isNotEmpty) orderIds.add(orderId);
  }
  days.removeWhere((k, _) => badDays.contains(k));

  // 有寫到幾點幾分的交易也是逐筆的（只有一筆也算；Codex P2）
  final perOrder = orderIds.isNotEmpty ||
      col.payMethod != null ||
      hasTimes ||
      days.values.any((d) => d.orders > 1);
  String? held;
  if (!includeToday && perOrder && days.containsKey(today)) {
    held = today;
    final d = days.remove(today)!;
    skipped.add(ImportIssue(d.line, '$today 是今天，可能還沒打烊，先不匯入'));
  }
  // 收款一欄一種、另外又有營業額：兩邊加起來對不上，多半是有一欄付款方式沒認出來（例如自己取名的儲值金）
  final gapDays = usePayCols && col.sale >= 0
      ? days.values
          .where((d) => (d.methods.values.fold<double>(0, (a, b) => a + b) - d.sale).abs() > 0.5)
          .length
      : 0;
  final notes = <String>[
    if (excluded > 0) '作廢、取消、退款、還沒付款的 $excluded 筆訂單不算',
    if (dupes > 0) '重複出現的 $dupes 列只算一次',
    if (col.payMethod == null && col.payCols.isEmpty)
      '報表沒有付款方式：收款先全部記在現金，匯入後可以在營收頁改',
    if (hasTimes) '${bizCutoffText(cutoff)}前的訂單算前一天',
    if (col.guests == null) '報表沒有來客數：匯入後到營收頁補，客單價才算得出來',
    if (gapDays > 0)
      '有 $gapDays 天各種收款加起來跟營業額不一樣，報表裡可能有沒認出來的付款欄；'
          '${lines.inUse ? '在「收款方式、營收分類」新增跟欄名一樣的收款方式，再匯入就會算進去' : '匯入後到營收頁核對'}',
  ];
  // 有資料、但沒帶進來的欄：預覽列出來（測試報告 2026-12-23 C-12）
  final used = {
    col.date, col.time, col.sale, col.payAmount, col.payMethod, ...col.status, col.order, col.guests, //
    if (usePayCols) for (final p in col.payCols) p.$1,
  };
  final info = RevenueImportInfo(unused: [
    for (var c = 0; c < h.length; c++)
      if (!used.contains(c) && h[c].trim().isNotEmpty && body.any((i) => at(cells[i], c).isNotEmpty)) h[c].trim(),
  ]);
  if (days.isEmpty) {
    final why = skipped.isNotEmpty
        ? (held != null && skipped.length == 1
            ? '報表裡只有今天的訂單，今天打烊後再匯入，或選「今天已經打烊，一起匯入」'
            : skipped.first.text)
        : excluded > 0
            ? '報表裡的訂單都是作廢、退款或還沒付款的'
            : '表頭下面沒有任何一天的營收';
    return PosReport(RevenueImportTable(const [], why, skipped),
        notes: notes, heldToday: held, perOrder: perOrder);
  }

  // 用自己分類的店：付款方式對到收款方式；有對不到的先請老闆選（ops 0282）
  final mapped = lines.inUse
      ? mapPayMethods(
          {for (final e in days.entries) e.key: e.value.methods}, lines, payMap)
      : null;
  if (mapped != null && unmatchedPay(mapped.uses).isNotEmpty) {
    return PosReport(
        RevenueImportTable(const [], unmatchedPayText(mapped.uses), skipped,
            const [], mapped.uses),
        notes: notes,
        heldToday: held,
        perOrder: perOrder);
  }
  String fmt(double v) =>
      v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(2);
  final keys = days.keys.toList()..sort();
  final rows = <RevenueImportRow>[
    for (final k in keys)
      () {
        final d = days[k]!;
        final note = perOrder ? '$source 報表 ${d.orders} 筆訂單加總' : '';
        return RevenueImportRow(
          line: d.line,
          date: k,
          values: lines.inUse
              ? {
                  if (d.hasGuests) 'guests': '${d.guests}',
                  for (final e in mapped!.byDay[k]!.entries)
                    'pay:${e.key}': fmt(e.value),
                  saleKey: fmt(d.sale),
                  if (note.isNotEmpty) 'note': note,
                }
              : {
                  if (d.hasGuests) 'guests': '${d.guests}',
                  'cash': fmt(d.cash),
                  'credit_card': fmt(d.card),
                  'amex': fmt(d.amex),
                  saleKey: fmt(d.sale),
                  if (note.isNotEmpty) 'note': note,
                },
        );
      }(),
  ];
  return PosReport(
    RevenueImportTable(
        rows,
        null,
        skipped,
        [
          'date',
          ...(lines.inUse
              ? {for (final r in rows) ...r.values.keys}
              : rows.first.values.keys)
        ],
        mapped?.uses ?? const [],
        info),
    notes: notes,
    heldToday: held,
    perOrder: perOrder,
  );
}
