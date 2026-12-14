import '../config.dart';
import 'models.dart';

/// 員工設定簡化（ops 0252，老闆 2026-12-12「邀請、對應帳號、加入排班這些設定改成簡單易懂」）。
/// 一個入口「新增員工」：名字、正職兼職、排不排班、要不要 App 帳號，
/// 一次建立好每家店的人、連成同一個人、產生一組各店通用的打卡密碼、要的話產生邀請碼（他加入就自動對上）。

/// 這家店對這個人：排班／不排班（老闆 2026-12-12 晚上：只分這兩種）。
/// 不排班＝資料庫的 support_only（能打卡、可以手動排，自動排班不排他）；以前停用（active＝false）的也算不排班。
/// 「不排班」的短標籤：公版改叫「只手動排班」，不然看起來像完全不能排（GPT63D-06）；兩家店照舊
String get noAutoShiftLabel => AppConfig.selfSignup ? '只手動排班' : '不排班';

String staffShiftMode(ShiftPerson p) => p.active && !p.supportOnly ? 'on' : 'off';

String staffShiftModeNote(String mode) => mode == 'off' ? '能打卡、你可以手動排他；自動排班不排他' : '能打卡，自動排班會排他';

/// 排班人員頁切排班／不排班要存的樣子：排班＝回到名單、自動排班排他；不排班＝只來支援（停用的人維持停用）
ShiftPerson withShiftMode(ShiftPerson p, bool on) => on ? p.asActive().withSupportOnly(false) : p.withSupportOnly(true);

/// 新增員工的結果：每家店是哪一個人、打卡密碼（只有這一次看得到）、邀請碼
class StaffCreateResult {
  final Map<String, String> people; // 店的 id → 班表上的人
  final String? pin;
  final String? code;
  const StaffCreateResult({required this.people, this.pin, this.code});

  factory StaffCreateResult.fromJson(Map<String, dynamic> j) => StaffCreateResult(
        people: {
          for (final e in (j['people'] as List? ?? const []))
            (e as Map)['store_id'] as String: e['person_id'] as String,
        },
        pin: j['pin'] as String?,
        code: j['code'] as String?,
      );
}

/// 新增員工時一家店的選擇
enum StaffStoreMode { none, schedule, support }

/// 送出前檢查：回錯誤訊息（null＝可以送）
String? staffAddProblem({required String name, required Map<String, StaffStoreMode> stores, Iterable<String> taken = const []}) {
  if (name.trim().isEmpty) return '請填名字';
  final n = name.trim();
  // GPT63B-14：同名的兩個人在班表上分不出來（打卡、薪資也容易對錯人）
  if (taken.any((t) => t.trim() == n)) return staffNameTaken(n);
  if (!stores.values.any((m) => m != StaffStoreMode.none)) return '請至少選一家店';
  return null;
}

/// 新增員工的名字跟這家店已經有的人一樣時說的話
String staffNameTaken(String name) => '已經有一位「$name」了，同名的請在名字後面加上區別（例如：${name}B）';

/// 員工卡的三項：App 帳號、打卡密碼、薪資（null＝這個人不用、或我看不到）
class StaffCheck {
  final String label;
  final bool done;
  final String hint; // 還沒好的時候：點了會做什麼
  const StaffCheck(this.label, this.done, this.hint);
}

List<StaffCheck> staffChecks({
  required ShiftPerson p,
  required bool hasAccount,
  required bool invited,
  bool? hasPin, // null＝不用打卡或讀不到
  bool? hasPay, // null＝看不到薪資
}) =>
    [
      StaffCheck('App 帳號', hasAccount, invited ? '已發邀請，等他加入' : '點這裡邀請他'),
      if (hasPin != null) StaffCheck('打卡密碼', hasPin, '點這裡產生'),
      if (hasPay != null) StaffCheck('薪資', hasPay, '點這裡填'),
    ];
