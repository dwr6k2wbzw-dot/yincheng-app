import 'reservation_models.dart' show phoneDigitsOf;

/// 離職要處理的三件事（ops 0369，測試報告 D-16）：退保、沒休完的特休、最後一個月的薪水。
/// 只是清單，做完打勾；不會自己加錢、扣錢
class StaffLeaveTodo {
  final String personId, name;
  final DateTime leaveDate;

  /// 最後工作日那天還剩幾天特休（沒設定過特休＝null，不知道剩幾天）、折現大約多少（看不到薪資、時薪還沒填一天幾小時＝null）
  final double? specialLeft, specialAmount;

  /// 最後一個月，和那個月的薪資：none 還沒建立、draft 草稿、published 已發布
  final DateTime payMonth;
  final String payStatus;

  /// 打勾的時間和誰打的（沒打勾＝null）
  final StaffLeaveTick? insurance, leave, pay;
  const StaffLeaveTodo({
    required this.personId,
    required this.name,
    required this.leaveDate,
    this.specialLeft = 0,
    this.specialAmount,
    required this.payMonth,
    this.payStatus = 'none',
    this.insurance,
    this.leave,
    this.pay,
  });
  factory StaffLeaveTodo.fromRow(Map<String, dynamic> r) => StaffLeaveTodo(
        personId: r['person_id'] as String,
        name: r['name'] as String? ?? '',
        leaveDate: DateTime.parse(r['leave_date'] as String),
        specialLeft: (r['special_left'] as num?)?.toDouble(),
        specialAmount: (r['special_amount'] as num?)?.toDouble(),
        payMonth: DateTime.parse(r['pay_month'] as String),
        payStatus: r['pay_status'] as String? ?? 'none',
        insurance: StaffLeaveTick.of(r['insurance_at'], r['insurance_by']),
        leave: StaffLeaveTick.of(r['leave_at'], r['leave_by']),
        pay: StaffLeaveTick.of(r['pay_at'], r['pay_by']),
      );

  StaffLeaveTick? tick(String item) => switch (item) { 'insurance' => insurance, 'leave' => leave, _ => pay };

  /// 打勾、取消之後的樣子（畫面先變，不用整份重讀）
  StaffLeaveTodo withTick(String item, StaffLeaveTick? t) => StaffLeaveTodo(
        personId: personId,
        name: name,
        leaveDate: leaveDate,
        specialLeft: specialLeft,
        specialAmount: specialAmount,
        payMonth: payMonth,
        payStatus: payStatus,
        insurance: item == 'insurance' ? t : insurance,
        leave: item == 'leave' ? t : leave,
        pay: item == 'pay' ? t : pay,
      );

  bool get hasLeave => specialLeft == null || specialLeft! > 0;

  /// 還沒處理的（特休沒有剩就不用列）
  List<String> get open => [
        if (insurance == null) '退保',
        if (hasLeave && leave == null) '沒休完的特休',
        if (pay == null) '最後的薪水',
      ];

  /// 名單上要不要提醒：離職一個半月以上的不提醒（以前離職、早就辦好的人不會突然全部跳出來），清單照樣打得開
  bool remind(DateTime today) => open.isNotEmpty && today.difference(leaveDate).inDays <= 45;
}

class StaffLeaveTick {
  final DateTime at;
  final String by;
  const StaffLeaveTick(this.at, this.by);
  static StaffLeaveTick? of(Object? at, Object? by) => at == null ? null : StaffLeaveTick(DateTime.parse(at as String).toLocal(), by as String? ?? '');
}

/// 身分證字號（含居留證號）打錯的提醒（D-18）：只提醒、不擋存檔。看起來對、空白＝null。
/// 台灣身分證、新式居留證：1 個英文字＋9 個數字；舊式居留證：2 個英文字＋8 個數字。最後一碼是檢查碼
String? nationalIdHint(String text) {
  final t = text.trim().toUpperCase();
  if (t.isEmpty) return null;
  if (!RegExp(r'^[A-Z][A-D1289]\d{8}$').hasMatch(t)) return '好像打錯了：要 1 個英文字加 9 個數字';
  // 英文字換成的數字：A＝10 … I＝34、O＝35、W＝32、Z＝33
  const letters = 'ABCDEFGHJKLMNPQRSTUVXYWZIO';
  int code(String c) => 10 + letters.indexOf(c);
  final first = code(t[0]);
  final second = int.tryParse(t[1]) ?? code(t[1]) % 10;
  var sum = first ~/ 10 + first % 10 * 9 + second * 8;
  for (var i = 2; i < 9; i++) {
    sum += int.parse(t[i]) * (9 - i);
  }
  sum += int.parse(t[9]);
  return sum % 10 == 0 ? null : '好像打錯了，請再對一次';
}

/// 手機少一碼、少最前面的 0 的提醒（D-18）：只提醒、不擋存檔。市話、國外號碼、一格寫兩支的不看
String? staffPhoneHint(String text) {
  if (text.trim().startsWith('+')) return null;
  final d = phoneDigitsOf(text);
  if (d.length == 9 && d.startsWith('9')) return '好像少了最前面的 0';
  if (d.startsWith('09') && d.length != 10 && d.length < 13) return '手機是 10 個數字，現在是 ${d.length} 個';
  return null;
}
