import 'models.dart';

/// 員工設定簡化（ops 0252，老闆 2026-12-12「邀請、對應帳號、加入排班這些設定改成簡單易懂」）。
/// 一個入口「新增員工」：名字、正職兼職、在哪幾家店（排班／只來支援）、要不要 App 帳號，
/// 一次建立好每家店的人、連成同一個人、產生一組各店通用的打卡密碼、要的話產生邀請碼（他加入就自動對上）。

/// 這家店對這個人：排班／只來支援／不排班
String staffShiftMode(ShiftPerson p) => !p.active ? 'off' : (p.supportOnly ? 'support' : 'on');

String staffShiftModeNote(String mode) => switch (mode) {
      'support' => '能在這家店打卡，你可以手動排他；自動排班不排他',
      'off' => '不在班表上、不能打卡（已經排好的月份照樣顯示）',
      _ => '出現在班表、能打卡，自動排班會排他',
    };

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
String? staffAddProblem({required String name, required Map<String, StaffStoreMode> stores}) {
  if (name.trim().isEmpty) return '請填名字';
  if (!stores.values.any((m) => m != StaffStoreMode.none)) return '請至少選一家店';
  return null;
}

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

/// 新增員工可以一起加的店：店長只有目前這家；老闆是自己當老闆的所有店（同一間公司才能連成同一個人，
/// 資料庫 staff_create 也會擋）。目前這家一定排第一。
List<Membership> staffAddStores(Membership current, List<Membership> all) {
  if (current.role != Role.owner) return [current];
  final owned = all.where((m) => m.role == Role.owner && m.storeId != current.storeId).toList();
  return [current, ...owned];
}
