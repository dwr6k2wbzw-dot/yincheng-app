import 'vendor_check.dart';

enum VendorCameraAction { hold, blocked, review, auto, already }

/// 只有 review（先經使用者確認）和 auto 可以提交。僅限本次取樣，
/// 供使用者看原進貨和 OCR 結果，文字及版型不進資料庫。
class VendorCameraDecision {
  final VendorCameraAction action;
  final String message;
  final VendorCheckRow? row;
  final String? number;
  final String? _layout;
  bool get canTrust => _layout != null;

  const VendorCameraDecision._(this.action, this.message, {this.row, this.number, String? layout})
      : _layout = layout;
}

typedef _Slip = ({DateTime date, int cents, String number, String layout});

const _fields = {
  'store': ['店名', '店別', '門市', '門市名稱', '分店', '店家名稱', '買方', '買受人', '客戶', '客戶名稱', '送貨對象'],
  'vendor': ['廠商', '廠商名稱', '供應商', '供應商名稱', '賣方', '銷貨廠商'],
  'date': ['日期', '交易日期', '銷貨日期', '出貨日期', '送貨日期', '單據日期', '開單日期'],
  'number': ['單號', '銷貨單號', '送貨單號', '出貨單號', '單據編號', '單據號碼', '銷貨單編號'],
  'total': ['總計', '合計', '總金額', '總額', '總價', '應付總額', '本張金額', '本單合計',
    '含稅總額', '含稅合計', '含稅金額', '應付金額', '實付金額'],
};

final _labels = {for (final e in _fields.entries) for (final label in e.value) label: e.key};
final _fieldLine = RegExp(r'^([^:：]+?)\s*[:：]\s*(.*)$');
final _spaces = RegExp(r'\s+');
final _invalid = RegExp(r'作廢|取消單|註銷|手寫|塗改|重印|補印|本頁合計|上期餘額|預付|已付|折讓|下頁續|承上頁|接下頁|\ufffd');
final _date = RegExp(r'^(民國)?([0-9]{3,4})([-./年])([0-9]{1,2})([-./月])([0-9]{1,2})(日?)$');
final _number = RegExp(r'^[a-zA-Z0-9]+(?:[-./_][a-zA-Z0-9]+)*$');

DateTime? _parseDate(String value) {
  final m = _date.firstMatch(value);
  if (m == null) return null;
  final roc = m[2]!.length == 3;
  if ((!roc && m[1] != null) ||
      (m[3] == '年' ? m[5] != '月' || m[7] != '日' : m[3] != m[5] || m[7] != '')) {
    return null;
  }
  final year = int.parse(m[2]!) + (roc ? 1911 : 0);
  final month = int.parse(m[4]!);
  final day = int.parse(m[6]!);
  final date = DateTime.utc(year, month, day);
  return date.year == year && date.month == month && date.day == day ? date : null;
}

/// 限定一行一欄、有冒號的印刷欄名。允許 OCR 在中文間插入空格；
/// 名稱仍需全名相符，單號的空格、標點、前導零與可疑字元不修補。
_Slip _read(String text, String store, String vendor) {
  if (text.length > 16000 || _invalid.hasMatch(text.replaceAll(_spaces, ''))) {
    throw const FormatException('單據不完整或有更正、重印，請手動核對');
  }
  final fields = <String, String>{};
  final labels = <String>[];
  for (final raw in text.split(RegExp(r'[\r\n]'))) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (line.length > 512) throw const FormatException('單據欄位不清楚，請手動核對');
    final m = _fieldLine.firstMatch(line);
    final label = m?[1]?.replaceAll(_spaces, '');
    final key = _labels[label];
    if (m == null || key == null) {
      final compact = line.replaceAll(_spaces, '');
      if (RegExp(r'^[-+./_,\dA-Za-z]+$').hasMatch(compact) ||
          _labels.keys.any((l) => compact.startsWith(l) || compact.contains('$l:') || compact.contains('$l：'))) {
        throw const FormatException('欄位或單據不清楚，請一次放一張');
      }
      continue;
    }
    if (fields.containsKey(key)) throw const FormatException('欄位重複，請一次放一張並手動核對');
    labels.add(label!);
    fields[key] = m[2]!;
  }
  bool sameName(String? name, String expected) =>
      expected.trim().isNotEmpty && (name == expected ||
        (RegExp(r'^[\u3400-\u9fff]+$').hasMatch(expected) && name?.replaceAll(_spaces, '') == expected));
  if (!sameName(fields['store'], store)) throw const FormatException('店名不符或沒讀到，請確認店別');
  if (!sameName(fields['vendor'], vendor)) throw const FormatException('廠商不符或沒讀到，請確認廠商');
  final dateText = (fields['date'] ?? '').replaceAllMapped(
      RegExp(r'\s*([年/月日.-])\s*'), (m) => m[1]!);
  final date = _parseDate(dateText);
  if (date == null) throw const FormatException('日期不清楚，請確認年、月、日');
  final total = fields['total'] ?? '';
  final cents = parseVendorCents(total);
  if (cents == null || cents.abs() > 999999999999) {
    throw const FormatException('總金額不清楚，請手動核對');
  }
  final number = normalizeVendorNumber(fields['number']);
  if (number.length > 100 || (number.isNotEmpty && (!_number.hasMatch(number) || !RegExp(r'\d').hasMatch(number)))) {
    throw const FormatException('單號不完整，請手動核對');
  }
  // 欄名、欄序、日期寫法、單號結構、幣別與小數格式變動後要重新確認。
  final shape = [
    ...labels,
    dateText.replaceAll(RegExp(r'[0-9]'), '#'),
    number.replaceAll(RegExp(r'[0-9]'), '#').replaceAll(RegExp('[A-Z]'), 'A'),
    total.replaceFirst(RegExp(r'[0-9０-９,，]+'), '#').replaceAll(RegExp(r'[0-9０-９]'), '#'),
  ].join('|');
  return (date: date, cents: cents, number: number, layout: shape);
}

bool _sameDate(DateTime left, DateTime right) =>
    left.year == right.year && left.month == right.month && left.day == right.day;

// 只用於排除疑似重號，不能拿來配對。
String _lookalike(String number) =>
    number.replaceAll('O', '0').replaceAll(RegExp('[IL]'), '1').replaceAll('S', '5').replaceAll('B', '8');

/// 每次啟動一個新實例，限定於開啟時的單店快照。影像端先排除晃動、
/// 反光及翻頁中的影格，只有不同穩定影格可各送一次 sample。
class VendorCameraCheck {
  final String storeName;
  VendorCheck _check;
  VendorCameraCheck({required this.storeName, required VendorCheck check}) : _check = check;

  int _lastFrame = -1;
  bool _paused = false;
  bool _awaitingLeave = false;
  _Slip? _first;
  VendorCameraDecision? _pending;
  String? _trustedLayout;

  void interrupt() {
    _first = null;
    _pending = null;
  }

  void pageLeft() {
    interrupt();
    _awaitingLeave = false;
  }

  void pause() {
    interrupt();
    _trustedLayout = null;
    _paused = true;
  }

  VendorCameraDecision _stop(String message) {
    interrupt();
    _trustedLayout = null;
    return VendorCameraDecision._(VendorCameraAction.blocked, message);
  }

  VendorCameraDecision sample({required int frameId, required String text, required num confidence}) {
    if (_paused) return _stop('已暫停，請重新啟動相機');
    if (frameId <= _lastFrame) {
      return const VendorCameraDecision._(VendorCameraAction.hold, '請保持不動，等待下一張影像');
    }
    _lastFrame = frameId;
    if (_awaitingLeave || _pending != null) {
      return const VendorCameraDecision._(VendorCameraAction.hold, '請先完成這張並移出畫面');
    }
    final month = _check.month;
    if (_check.done || _check.locked || month == null || _check.vendor == '未填廠商') {
      return _stop('請回核對頁確認目前的廠商與月份');
    }
    if (!confidence.isFinite || confidence < 90 || confidence > 100) {
      return _stop('辨識把握不足，請避開反光或手動核對');
    }
    final _Slip slip;
    try {
      slip = _read(text, storeName, _check.vendor);
    } on FormatException catch (error) {
      return _stop(error.message);
    }
    // 設了結帳日的廠商，這一期從上個月結帳日的隔天算起（ops 0370）：跟手動核對、Excel 對帳同一套（原本只收這個月的，12/26 的單子放不進 1 月的帳）
    final from = _check.from;
    if (from == null ? slip.date.year != month.year || slip.date.month != month.month : !inBillPeriod(slip.date, month, from)) {
      return _stop('日期不在這個帳期，請確認月份');
    }
    if (_first == null) {
      _first = slip;
      return const VendorCameraDecision._(VendorCameraAction.hold, '請保持不動，再讀一次');
    }
    if (_first != slip) return _stop('兩次讀到的內容不一樣，請重新擺好單據');
    _first = null;
    return _match(slip);
  }

  VendorCameraDecision _match(_Slip slip) {
    final number = slip.number;
    final rows = _check.rows;
    bool sameDayAmount(VendorCheckRow r) => _sameDate(r.day, slip.date) && r.cents == slip.cents;
    final byNumber = number.isEmpty ? <VendorCheckRow>[] : rows.where((r) => r.normalized == number).toList();
    if (byNumber.length > 1) return _stop('進貨有重號，請手動核對');
    final exact = byNumber.isNotEmpty;
    final candidates = exact ? byNumber : rows.where(sameDayAmount).toList();
    if (candidates.length != 1) return _stop('找不到唯一一張進貨，請手動核對');
    final row = candidates.single;
    if (!sameDayAmount(row) || (!exact && number.isNotEmpty && row.normalized.isNotEmpty)) {
      return _stop('單號、日期或金額不符，請手動核對');
    }
    final reference = number.isNotEmpty ? number : row.normalized;
    bool similar(String other) => reference.isNotEmpty && _lookalike(other) == _lookalike(reference);
    if (rows.any((r) => r.id != row.id && (similar(r.normalized) || (r.normalized.isEmpty && sameDayAmount(r)))) ||
        _check.extras.any((e) => similar(normalizeVendorNumber(e.number)) ||
            (_sameDate(e.date, row.day) && e.cents == row.cents))) {
      return _stop('有疑似重號或多出的紙本，請手動核對');
    }
    final mark = _check.markFor(row);
    if ((_check.marks.containsKey(row.id) && mark?.status != 'ok') || _check.links.containsKey(row.id)) {
      return _stop('這張已經有核對紀錄，請回核對頁確認');
    }
    if (_check.statement != null) {
      final matches = evaluateVendorCheck(_check).matched;
      if (!exact || !matches.any((m) => m.book?.id == row.id && m.type == 'exact')) {
        return _stop('電子帳單上這張不一樣，請回核對頁確認');
      }
    }
    if (mark?.status == 'ok' || _check.statement != null) {
      if (!exact) return _stop('同日同額的進貨已核對，請確認是否為另一張');
      _awaitingLeave = true;
      return VendorCameraDecision._(VendorCameraAction.already, '這張已核對，請移出畫面', row: row);
    }
    final auto = exact && _trustedLayout == slip.layout;
    final decision = VendorCameraDecision._(
      auto ? VendorCameraAction.auto : VendorCameraAction.review,
      !exact ? '單號不完整，只有同日同額，請人工確認' :
          auto ? '兩次辨識都相符' : '第一次看到這個版型，請確認單據內容',
      row: row, number: number, layout: exact ? slip.layout : null,
    );
    _pending = decision;
    return decision;
  }

  /// 只認同一份決策、同一範圍與版本的成功回應。未勾選、儲存失敗、
  /// 過期回應或只有同日同額時，不會開啟新一輪的自動核對。
  bool saved(VendorCameraDecision decision, VendorCheck latest, {bool trust = false}) {
    if (_paused || !identical(_pending, decision)) return false;
    final row = decision.row!;
    final current = latest.rows.where((r) => r.id == row.id).firstOrNull;
    if (latest.done || latest.locked || latest.vendor != _check.vendor || latest.month != _check.month ||
        latest.snapshot != _check.snapshot || latest.revision != _check.revision + 1 ||
        current == null || current.stamp != row.stamp || current.normalized != row.normalized ||
        !_sameDate(current.day, row.day) || current.cents != row.cents || latest.markFor(current)?.status != 'ok') {
      pause();
      return false;
    }
    _check = latest;
    if (decision.action == VendorCameraAction.review) {
      _trustedLayout = trust ? decision._layout : null;
    }
    interrupt();
    _awaitingLeave = true;
    return true;
  }
}
