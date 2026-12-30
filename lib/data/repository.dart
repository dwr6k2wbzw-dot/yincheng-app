import '../config.dart';
import 'ai_connect.dart';
import 'shift_off_rules.dart';
import 'dart:typed_data';

import 'attendance_models.dart';
import 'attendance_settings.dart';
import 'attendance_setup.dart';
import 'kiosk_pair.dart';
import 'change_request_models.dart';
import 'booking_profile.dart';
import 'home_icon_settings.dart';
import 'pos.dart';
import 'pos_menu_photo.dart';
import 'pos_preset.dart';
import 'pos_wait.dart' show posNoNetwork;
import 'booking_assist.dart';
import 'booking_import.dart';
import 'line_bind.dart';
import 'line_group_money.dart';
import 'models.dart';
import 'month_lock.dart';
import 'push_open.dart' show PushPref;
import 'role_defaults.dart';
import 'staff_add.dart';
import 'schedule_publish.dart';
import 'store_hours.dart';
import 'account_delete.dart';
import 'sales_tax.dart';
import 'subscription.dart';
import 'vendor_rules.dart';
import 'pl_template.dart';
import 'onboarding.dart';
import 'payroll.dart';
import 'payables.dart';
import 'employer_ins.dart';
import 'guest_deposit.dart';
import 'cloud_links.dart';
import 'product_import.dart';
import 'platform_wish.dart';
import 'purchase_export.dart';
import 'purchase_items_math.dart';
import 'stock_receive_history.dart';
import 'reservation_models.dart';
import 'revenue_import.dart';
import 'shift_links.dart';
import '../widgets/format.dart' show ntd;
import 'shift_planner.dart';
import 'staff_import.dart';
import 'staff_leave_todo.dart';
import 'store_ai.dart';
import 'store_line.dart';
import 'store_docs.dart';
import 'store_owner.dart';
export 'attendance_models.dart';
export 'attendance_settings.dart';
export 'kiosk_pair.dart';
export 'booking_assist.dart';
export 'change_request_models.dart';
export 'line_bind.dart';
export 'payroll.dart';
export 'line_group_money.dart';
export 'payables.dart';
export 'employer_ins.dart';
export 'guest_deposit.dart';
export 'cloud_links.dart';
export 'platform_wish.dart';
export 'role_defaults.dart';
export 'reservation_models.dart';
export 'revenue_import.dart';
export 'shift_planner.dart';
export 'store_ai.dart';
export 'store_line.dart';

/// 重設、修改登入密碼失敗的原因（已經是給人看的中文）
/// 刪除帳號失敗（ops 0190）：訊息直接給使用者看（雲端程式、資料庫回的中文）
class AccountDeleteError implements Exception {
  const AccountDeleteError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 再寄一次確認信失敗（必修 #3）：message 是給使用者看的中文
class SignupMailError implements Exception {
  const SignupMailError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 存營收時發現這天在打開之後被別人改過、新增過或刪掉了（收費前報告 資料準確性 8）：
/// 畫面跳「剛剛有人改過，要看最新的嗎」，不蓋掉別人的數字
/// 打開之後被別人改過、這次沒有存（資料庫回 40001、訊息開頭 *_STALE：／RESERVATION_CHANGED：；GPT 第 5 批）
/// 新增訂位時資料庫算到名額滿了（剛剛有客人在網路上訂走；ops 0308）：[message] 寫超過了什麼
class ReservationFull implements Exception {
  const ReservationFull(this.message);
  final String message;
  @override
  String toString() => message;
}

class StaleWrite implements Exception {
  const StaleWrite(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 時薪的人特休一天給幾小時：打開之後別支手機改過了（ops 0369）
StaleWrite leaveHoursStale(double? now) => StaleWrite(now == null
    ? '剛剛有人改過這個時數，這次沒有存'
    : '剛剛有人改成一天 ${now == now.roundToDouble() ? now.toInt() : now} 小時，這次沒有存');

/// 到職日：畫面打開之後別人改過了（蓋掉的話，薪資、排班會照錯的日子算；Codex P1）
StaleWrite hireDateStale(DateTime? now) =>
    StaleWrite(now == null ? '剛剛有人把到職日清掉了，這次沒有存' : '剛剛有人改成 ${now.year} 年 ${now.month} 月 ${now.day} 日開始上班，這次沒有存');

/// 廠商資料打開之後，別支手機改過、刪掉了（結帳日也在這裡，蓋掉會讓貨款算錯月份；Codex P1）
const vendorStaleText = '你打開之後，這家廠商的資料被改過了。為了不蓋掉，這次沒有存';
const vendorGoneText = '你打開之後，這家廠商的資料被刪掉了，這次沒有存';

/// 記訂金斷線、改了內容又再按一次：上次其實存進去了。內容一樣就當作存好，不一樣要講清楚，不能默默留著舊的（Codex P2）
void checkDepositRetry(GuestDeposit saved, GuestDeposit now) {
  if (saved.same(now)) return;
  throw StaleWrite('剛剛那一次其實存進去了（${saved.customer} ${ntd(saved.amount)}），跟現在填的不一樣，這次沒有存');
}

/// 每月固定支出改金額時，那一筆剛被別台改過、刪掉
const recurringStaleText = '這筆每月固定支出的金額剛剛被改過';
const recurringGoneText = '這筆每月固定支出剛剛被刪掉了';
const recurringInvoiceStaleText = '這筆每月固定支出的進項發票剛剛被改過';
/// 補拍單據時，那一筆剛被別台改過、或已經掛了照片
const purchasePhotoStaleText = '這筆進貨剛剛被改過，或已經有照片了。這張照片沒有存，請看一下再補拍';

/// 資料庫擋下「打開之後被改過」的寫入：換成 [StaleWrite]；其他錯誤回 null
StaleWrite? staleWriteOf(Object e) {
  final s = e.toString();
  final m = RegExp(r'(?:[A-Z_]+_STALE|RESERVATION_CHANGED)：([^,\n]+)').firstMatch(s);
  return m == null ? null : StaleWrite(m.group(1)!.trim());
}

/// 空班表的 monthVersion 為空字串，null 則代表讀取失敗，不能套用。
class ShiftPhotoPreview {
  const ShiftPhotoPreview(this.current, this.draft, this.monthVersion, this.notesVersion);
  final ShiftMonth current;
  final ShiftDraft draft;
  final String monthVersion;
  final String notesVersion;

  factory ShiftPhotoPreview.fromRow(DateTime month, String draftId, Map<String, dynamic> row) {
    final mv = row['month_version'], nv = row['notes_version'];
    if (mv is! String || nv is! String || nv.isEmpty || row['draft'] is! Map) {
      throw const StaleWrite('班表版本不完整，請重讀後再試。');
    }
    final draft = ShiftDraft.fromRow((row['draft'] as Map).cast<String, dynamic>());
    if (draft.id != draftId || !draft.isReady || draft.processedAtRaw == null) {
      throw const StaleWrite('照片草稿已變更，請重讀後再試。');
    }
    final people = [for (final p in row['people'] as List) ShiftPerson.fromRow((p as Map).cast<String, dynamic>())];
    final marks = <String, Map<int, String>>{};
    for (final e in row['entries'] as List) {
      (marks[e[0] as String] ??= {})[e[1] as int] = e[2] as String;
    }
    final notes = {for (final e in (row['notes'] as Map).entries) int.parse(e.key as String): e.value as String};
    final stats = {for (final e in (row['stats'] as Map).entries) e.key as String: ShiftStats.fromRow(e.value as Map)};
    final photos = [for (final p in row['photos'] as List) ShiftPhoto(p[0] as String, p[1] as String, null)];
    return ShiftPhotoPreview(ShiftMonth(month, people, marks, notes, stats, photos, draft), draft, mv, nv);
  }
}

enum RevenueConflictKind { changed, added, deleted }

class RevenueConflict implements Exception {
  const RevenueConflict(this.kind);
  final RevenueConflictKind kind;
  String get message => switch (kind) {
        RevenueConflictKind.changed => '你打開這天之後，有人改過這天的營收。',
        RevenueConflictKind.added => '你打開這天之後，有人已經登記了這天的營收。',
        RevenueConflictKind.deleted => '你打開這天之後，這天的營收被刪掉了。',
      };
  @override
  String toString() => message;
}

class PasswordResetError implements Exception {
  const PasswordResetError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// App 與資料來源之間的介面。正式使用 SupabaseRepository；示範模式使用 DemoRepository。
/// 打平、目標營業額（ops 0206；每家店一組，每個月都用同一組）
typedef BreakevenLines = ({double? breakeven, double? target});

/// 排班卡片只需要名單，不重讀下個月整份班表及設定。available 代表有登記「可以上」。
typedef ShiftRequestIds = ({Set<String> available, Set<String> departed});

abstract class Repository {
  /// 示範版內建虛構資料的範例店（畫面標「範例」）；正式版一律 false（公版試用報告 2026-12-02）
  bool isSampleStore(String storeId);

  // 帳號
  Stream<bool> get signedInChanges;
  bool get isSignedIn;
  String? get currentUserId;
  String? get currentUserEmail;
  Future<void> signIn(String email, String password, {String? captchaToken});
  Future<void> signOut();

  /// 建立帳號。回傳 true：已直接登入；false：需要先到信箱點確認連結。
  /// 公版（必修 #4，2026-12-17）：[inviteCode] 有給＝用邀請碼加入，邀請碼跟著帳號存起來（帳號資料），
  /// 在別的手機、瀏覽器點確認信再登入也會自動加入；沒給＝自己開店。兩家店那一份不存
  /// [terms]＝勾同意時畫面上的條款版本（TermsDoc.tag），第一次登入照這個記同意（測試報告 A-02）
  Future<bool> signUp(String email, String password, {String? captchaToken, String? inviteCode, List<String> terms = const []});

  /// 註冊時同意過的條款版本（帳號上記的）；沒有＝空的
  Set<String> get signupTerms => const {};

  /// 再寄一次註冊確認信（公版，必修 #3）。失敗丟 [SignupMailError]（中文原因，含寄太多次）
  Future<void> resendSignupEmail(String email, {String? captchaToken});

  /// 建立帳號時記在帳號上的（必修 #4）：邀請碼（還沒用掉的）、是不是自己開店（null＝不知道，例如舊帳號）
  ({String? inviteCode, bool? own}) get signupIntent;

  /// 帳號上的邀請碼用過了（成功或不能用都算）：拿掉，之後不會再自動用一次
  Future<void> clearSignupInviteCode();

  // 登入密碼（ops 0172，老闆 2026-11-29）
  /// 這個帳號被老闆重設過密碼、還沒自己設新的：登入後要先設新密碼
  bool get mustResetPassword;
  /// 從「忘記密碼」信裡的連結回來（公版）：登入後要先設新密碼（[mustResetPassword] 也會是 true）
  bool get recoveringPassword;
  /// 忘記密碼（公版，試用報告 2026-12-02）：寄一封重設密碼的信，點信裡的連結回到 App 設新密碼。
  /// 帳號不存在也一樣回成功（不透露哪個 Email 有註冊）。失敗丟 PasswordResetError（中文原因）
  Future<void> sendPasswordReset(String email, {String? captchaToken});
  /// 改自己的登入密碼（同時清掉「要先設新密碼」）。失敗丟 PasswordResetError（中文原因）
  Future<void> changeMyPassword(String password);
  /// 老闆幫成員重設登入密碼：回一組臨時密碼，只顯示這一次。失敗丟 PasswordResetError（中文原因）
  Future<String> resetLoginPassword(String storeId, String userId);

  // 店家
  Future<List<Membership>> myMemberships();

  // 上次讀到的資料（打開 App 先顯示、背景再更新；老闆 2026-10-16）。沒有存過就是 null。
  List<Membership>? peekMemberships();
  MonthlySummary? peekMonthlySummary(String storeId, DateTime month);
  List<DailyRevenue>? peekDailyRevenueBetween(String storeId, DateTime from, DateTime to, {bool withEvents = false});
  FixedCosts? peekFixedCosts(String storeId, DateTime month);
  List<ExpenseItem>? peekExpenseItems(String storeId, DateTime month);
  List<RecurringExpenseItem>? peekRecurringExpenseItems(String storeId);
  double? peekCardFeeRate(String storeId);
  /// 租金基底照酒吧營收自動算的設定（ops 0173）：外層 null＝沒存過；存過但沒設＝(null,)
  ((double, DateTime)?,)? peekRentBarRate(String storeId);
  /// 零用金結餘：外層 null＝沒存過；存過但沒有資料＝(null)
  (double?,)? peekPettyCashBalance(String storeId);

  // 成員管理（產生邀請碼、成員清單只有老闆；資料庫函式也會檢查）
  /// 用邀請碼加入店家。回傳加入的店家數；-1＝邀請碼無效、已用過或已過期
  Future<int> claimInvite(String code);
  /// 自助註冊（ops 0119，只有公版環境開放）：建立「組織＋第一家店」，自己是老闆。回傳店的 id
  /// [kind]：店的類型（ops 0152 排班範本 bar／cafe／restaurant／other），給了就照範本帶入排班的起手設定
  Future<String> signupCreateStore(String storeName, String displayName, {String? kind});
  /// 新增分店（ops 0189，只有公版、只有那家店的老闆）：同一個組織再開一家，自己是老闆。回傳新店的 id。
  /// [kind] 沒給就跟原本那家店一樣
  /// [copy]：照原店抄哪幾種設定（ops 0372，[branchCopyChoices]）；沒給的照店型的範本
  Future<String> addBranchStore(String fromStoreId, String storeName, {String? kind, List<String> copy = const []});

  /// 改店型（ops 0372，公版的老闆）：先看會跟著變什麼，看過再改；中間有人記了帳＝40001，要重看
  Future<StoreKindPlan> storeKindPlan(String storeId, String kind);
  Future<void> changeStoreKind(String storeId, StoreKindPlan seen);

  /// 老闆與移交（ops 0372，公版）。資料庫還沒更新、不是老闆＝null
  Future<OwnerState?> ownerState(String storeId);
  Future<OwnerState> offerOwner(String storeId, String userId, {required bool transfer});
  /// [offerId]＝畫面上看到的那一張；別台剛取消、又送了新的，就說有結果了、不動新的
  Future<OwnerState> cancelOwnerOffer(String storeId, String offerId);

  /// 有人想加我當老闆、把店交給我（哪一家店都算）；讀不到＝空的
  Future<List<OwnerInvite>> myOwnerInvites();
  Future<void> answerOwnerInvite(String id, bool accept);

  /// 自己改成店長（還有別的老闆才行）／開帳號的老闆把另一位老闆改回店長
  Future<void> stepDownOwner(String storeId);
  Future<OwnerState> removeOwner(String storeId, String userId);
  /// 改店名（ops 0202，只有公版、只有那家店的老闆；30 天內最多 3 次）。回傳存好的店名（前後空白拿掉）
  Future<String> renameStore(String storeId, String name);
  /// 營業日幾點換日（ops 0273，只有老闆；分鐘 0～360、整點或半點）
  Future<void> setStoreDayCutoff(String storeId, int minutes);
  /// 排班的業態範本（ops 0152，只有老闆、只有全新的店）：帶入每天要幾人、班別與上班時間、排班設定
  Future<void> applyShiftTemplate(String storeId, String kind);
  Future<String> createInvite(List<String> storeIds, Role role, String name);
  /// 邀請時一起決定班表（ops 0204，修改清單 #30）：mode＝new 加入後新增到班表（預設）／person 對到班表上
  /// 已經有、還沒對應帳號的 [personId]（只能一家店）／none 不排班。用碼加入就自動對應、直接生效
  /// [managerPayroll]：邀請店長時老闆選的「看得到大家的薪水」（ops 0363，只有老闆能帶）；null＝照這家店的預設
  /// [perms]：老闆替這個人單獨調的開關（ops 0377，只有老闆能帶）；沒給的那幾塊、null＝照這家店這個身分的預設
  Future<String> createStaffInvite(List<String> storeIds, Role role, String name,
      {String mode = 'new', String? personId, bool? managerPayroll, Perms? perms});

  /// 新增員工一次搞定（ops 0252）：每家店建立一個人（排班／只來支援）、連成同一個人、
  /// 產生一組各店通用的打卡密碼（pin: true）、要 App 帳號（role 有給）就產生邀請碼（他加入自動對上）
  Future<StaffCreateResult> staffCreate(
      {required String fullName,
      required String kind,
      required List<String> stores,
      List<String> support = const [],
      Role? role,
      bool pin = true,
      bool? managerPayroll,
      Perms? perms});
  Future<List<MemberInfo>> storeMembers(String storeId);

  /// 每個身分的預設權限（ops 0377，老闆、店長看得到）：兼職、正職、店長。null＝資料庫還沒更新
  Future<List<RoleDefault>?> roleDefaults(String storeId);

  /// 改一個身分的預設（只有老闆）：[perms] 沒給的那幾塊不動；[everyone]＝現在這個身分的人、還沒加入的邀請一起改
  /// （單獨調過的那幾塊不動）；[expect]＝打開畫面時看到的，中間被別台改過就丟 [StaleWrite]。
  /// 回傳新的預設（11 塊），和營收、帳務沒有跟著變的人
  Future<SavedRoleDefault> setRoleDefault(String storeId, Role role, Perms perms, {required bool everyone, Perms? expect});

  /// 調一位成員的權限開關（ops 0275，只有老闆）：[perms] 給 11 塊裡要調的，沒給的＝這個身分原本的樣子；
  /// null＝恢復成這家店這個身分的預設（ops 0377）；[label] 稱呼（例如「會計」），null＝不用稱呼。回傳 11 塊現在開著還是關著
  /// [expect]＝打開畫面時讀到的開關（資料庫只存跟原本不一樣的）；中間被別台改過就不存（ops 0304，GPT CR-DB-04）
  Future<Map<String, bool>> setMemberPerms(String storeId, String userId, Perms? perms, {String? label, Perms? expect});

  /// 自訂成員的邀請碼（ops 0275，只有老闆）：身分是兼職，看得到什麼照 [perms]；[label] 必填（最多 12 個字）
  Future<String> createCustomInvite(List<String> storeIds, String name, String label, Perms perms,
      {String mode = 'none', String? personId});
  Future<List<MemberInvite>> openInvites(String storeId);
  Future<void> revokeInvite(String inviteId);

  /// 重發邀請碼（ops 0377）：同一張邀請換一組新的碼，舊的馬上不能用；開關、稱呼、班表上的誰都照原本那張。
  /// 只有老闆，或發出這張的店長可以
  Future<String> reissueInvite(String inviteId);
  Future<void> updateMember(String storeId, String userId, {Role? role, bool? active});

  /// 改身分（ops 0363，只有老闆）：改成店長時 [payroll]「看得到大家的薪水」一起存好，中間不會有一段時間看得到。
  /// [payroll] null＝不動薪資那個開關；[expect]＝打開畫面時的身分，中間被別台改過就不改
  Future<void> setMemberRole(String storeId, String userId, Role role, {bool? payroll, Role? expect});

  /// 離職就等於 App 停權（ops 0279，老闆、店長）：最後工作日已經過了的人連到的帳號停權；回停了幾個
  Future<int> stopDepartedAccounts(String storeId);

  // 營運總覽（老闆／店長）
  Future<MonthlySummary> monthlySummary(String storeId, DateTime month);
  /// 一次查好幾個月（總覽要本月＋前 3 個月：原本每個月各查兩次、一共 8 個請求，改成 2 個；2026-11-30 健檢）。
  /// 回傳的順序跟 [months] 一樣；那個月沒有資料也會有一筆（數字都是 0）
  Future<List<MonthlySummary>> monthlySummaries(String storeId, List<DateTime> months);
  Future<List<DailyRevenue>> recentDailyRevenue(String storeId, int days);
  /// 指定期間的每日營收（kind=daily），總覽趨勢線用
  /// withEvents：連活動收入一起（每月營收總額的口徑，總覽累計線用）；預設只有每日營收
  Future<List<DailyRevenue>> dailyRevenueBetween(String storeId, DateTime from, DateTime to, {bool withEvents = false});
  Future<List<Issue>> consistencyIssues(String storeId);
  Future<double?> pettyCashBalance(String storeId);

  // 每日營收（老闆／店長）
  Future<List<RevenueEntry>> revenueEntries(String storeId, {int limit = 60});
  /// 指定期間（含頭尾）的每日營收，新到舊；營收頁換月份用
  Future<List<RevenueEntry>> revenueEntriesBetween(String storeId, DateTime from, DateTime to);
  /// 標了「差額待核對」的營業日（ops 0197；公版總覽的提醒條，新到舊、最多 62 天）。兩家店回空的
  Future<List<DateTime>> revenueGapPendingDays(String storeId);
  /// 最早一筆每日營收的營業日；還沒有任何紀錄回 null（營收頁月份最早切到哪）
  Future<DateTime?> firstRevenueDate(String storeId);
  /// 從哪個月開始有帳（營收、進貨、支出、房租最早的那一筆）；都沒有＝null。
  /// 年度報表、匯出從這個月列起：沿用的房租、每月固定支出、照到職日估的薪資，開始用 App 以前的月份也算得出來
  Future<DateTime?> firstBooksMonth(String storeId);
  Future<RevenueEntry?> revenueEntryFor(String storeId, DateTime bizDate);
  Future<void> saveRevenueEntry(String storeId, RevenueEntry e);
  /// 刪掉一天的營收（公版，試用報告 2026-12-02）。權限照資料庫：老闆、店長都能刪；正職只能刪自己手動登記的
  /// [updatedAt]：打開時的修改時間，打開之後被改過就丟 [RevenueConflict]、不刪（GPT CR-AC-03）
  Future<void> deleteRevenueEntry(String storeId, String id, {String? updatedAt});
  Future<DateTime?> lastExcelSync(String storeId);
  /// 有 iCHEF 資料的營業日（0096）：這些天的來客、酒水、餐食、現金、刷卡以 iCHEF 為準
  /// 給 [from]／[to] 只查那段期間（不限筆數）
  Future<Set<DateTime>> ichefDays(String storeId, {int limit = 120, DateTime? from, DateTime? to});
  /// 某營業日的 iCHEF；那天還沒有 iCHEF 資料回 null。
  /// 小城外有 iCHEF 的日子，現金＝iCHEF 現金＋咖啡＋拉麵；iCHEF 已經含咖啡的日子（[StoreFeatures.ichefHasCoffee]）
  /// 不再加咖啡，改從酒水扣掉（資料庫 0096、0388 每次寫入都這樣重算）
  Future<IchefDay?> ichefDay(String storeId, DateTime bizDate);
  /// 某營業日的 iCHEF 品項銷售，金額（含服務費）由大到小
  Future<List<ItemSale>> itemSales(String storeId, DateTime bizDate);
  /// 當月銷售品項累計（ops 0102）：只算有 iCHEF 資料的日子，金額含服務費、由大到小；舊資料庫回空清單
  Future<List<ItemSale>> monthItemSales(String storeId, DateTime month);

  // 租金／人事成本（只有老闆；資料庫 RLS 也只允許老闆）
  Future<FixedCosts> fixedCosts(String storeId, DateTime month);
  Future<void> saveFixedCost(String storeId, DateTime month, String category, double amount);
  /// 清掉手動填的租金／人事基底（人事清掉後改用薪資預估；ops 0129）
  Future<void> clearFixedCost(String storeId, DateTime month, String category);
  // 損益手動支出明細（只有老闆；資料庫 0037 RLS 也只允許老闆）
  Future<List<ExpenseItem>> expenseItems(String storeId, DateTime month);
  /// 資料庫有沒有「打平怎麼算」（ops 0207）：讀過支出之後才準；沒有時不給選、不自動算打平（審查 P2：選了會不見）
  bool get breakevenKindReady;
  /// 資料庫有沒有「列入待匯款」（ops 0262）：讀過支出之後才準；沒有時表單不給選（選了會存不進去）
  bool get payableKindReady;
  /// 資料庫有沒有其他支出的「匯款日」（ops 0263）：讀過支出之後才準；沒有時表單不放這一欄
  bool get payableDayReady;
  /// 資料庫有沒有「同一個月就要付」（ops 0364）：沒有時匯款日只能選下個月
  bool get payableMonthReady;
  /// 資料庫有沒有支出的「有進項發票」（ops 0366）：讀過支出之後才準；沒有時表單不放這一格
  bool get expenseInvoiceReady => false;
  /// [withKind]：表單上有出現「打平怎麼算」才寫這一欄；沒出現就不動資料庫裡原本的標記。
  /// [withPayable]：表單上有出現「列入待匯款」才寫 payable_kind（ops 0262）
  /// [withPayableDay]：表單上有出現「匯款日」而且改了才寫 payable_day（ops 0263）
  /// [withInvoice]：表單上有出現「有進項發票」才寫 input_invoice（ops 0366）
  Future<void> saveExpenseItem(String storeId, DateTime month, ExpenseItem item,
      {bool isNew = false, bool withKind = true, bool withPayable = false, bool withPayableDay = false, bool withInvoice = false});
  Future<void> deleteExpenseItem(String itemId);
  // 0039：刷卡手續費率（預設 0.02）＋每月固定支出
  Future<double> cardFeeRate(String storeId);
  /// ops 0195：營業稅怎麼課（公版；沒設定、資料庫還沒更新回 null）
  Future<SalesTaxMode?> salesTaxMode(String storeId);
  Future<void> saveSalesTaxMode(String storeId, SalesTaxMode? mode);
  /// ops 0288（公版）：每個月損益用的刷卡費率、課稅方式、進項（老闆）。資料庫還沒有 0288 或讀不到回 null＝照現在的設定算
  Future<Map<DateTime, PlMonthSettings>?> plMonthSettings(String storeId, List<DateTime> months) async => null;
  /// 上次讀到的這個月設定（離線先畫用）；沒讀過＝null
  PlMonthSettings? peekPlMonthSettings(String storeId, DateTime month) => null;
  /// ops 0288（公版、老闆）：刷卡費率從 [from] 那個月起改成 [rate]（null＝全部月份都用這個）
  Future<void> setCardFeeRateFrom(String storeId, double rate, DateTime? from) => saveCardFeeRate(storeId, rate);
  /// ops 0288（公版、老闆）：課稅方式從 [from] 那個月起改（null＝全部月份）
  Future<void> setSalesTaxModeFrom(String storeId, SalesTaxMode? mode, DateTime? from) => saveSalesTaxMode(storeId, mode);
  /// ops 0288：這筆進貨有沒有勾「有進項發票」（讀不到回 null）
  Future<bool?> purchaseInputInvoice(String purchaseId) async => null;
  /// ops 0288：每個廠商最近一筆進貨有沒有勾進項發票（新增時預設帶入）；key＝廠商名稱
  Future<Map<String, bool>> inputInvoiceByVendor(String storeId) async => const {};

  // ---------------- 現金進貨的錢從哪裡來（ops 0361 收銀機、0366 零用金和員工先墊；只有公版） ----------------
  /// 這筆進貨（新增的給 null）的錢從哪裡來；回 null＝讀不到（資料庫還沒更新、兩家店），畫面就不放這一格、
  /// 進貨照原本的存（Codex P1：資料庫沒有的功能不能讓現金進貨存不進去）
  Future<CashSource?> purchaseCashSource(String? purchaseId) async => null;

  /// 資料庫有沒有零用金、員工先墊（ops 0366）；沒有就只能選收銀機、其他。讀過 [purchaseCashSource] 才準
  bool get cashSourcesReady => false;

  /// 這幾筆現金進貨是零用金、還是員工先墊的（清單上寫在後面；都不是的不列）。null＝讀不到，原本寫的先留著
  Future<Map<String, CashSource>?> purchaseCashSources(String storeId, List<String> purchaseIds) async => const {};

  /// 員工代墊（老闆、店長）：還沒還的全部，加上最近兩個月還過的。null＝資料庫還沒更新、兩家店
  Future<List<StaffAdvance>?> staffAdvances(String storeId) async => null;

  /// 還了：[rows]＝畫面上看到的那幾筆；有一筆被改過（換了人、改金額、已經還了）就丟 [StaleWrite]、都不記
  Future<void> repayAdvances(String storeId, List<StaffAdvance> rows, CashFrom from) async {}
  /// 改回還沒還：[seen]＝畫面上看到的那一筆。別人改回去又重新記過就丟 [StaleWrite]、不動新的那次
  Future<void> reopenAdvance(StaffAdvance seen) async {}

  /// 零用金（老闆、店長）：現在應該剩多少、最近三個月的進出。null＝資料庫還沒更新、兩家店
  Future<PettyCash?> pettyCash(String storeId, {DateTime? from}) async => null;

  /// 放進去（負的＝拿出來）；[requestId] 擋重送
  Future<void> addPettyCash(String storeId, String requestId, DateTime day, double amount, {bool fromDrawer = false, String? note}) async {}

  /// 數一數：[expect]＝畫面上寫應該剩多少（別人剛記過一筆就丟 [StaleWrite]）
  Future<void> countPettyCash(String storeId, String requestId, double counted, double expect, {String? note}) async {}
  Future<void> deletePettyRow(String storeId, String id) async {}

  /// 每天從收銀機拿走多少現金（只有拿過的日子）；打烊點現金的應有現金扣掉它。讀不到會丟錯
  Future<Map<DateTime, DrawerOut>> drawerCashDays(String storeId, DateTime from, DateTime to) async => const {};
  Future<void> setPurchaseInputInvoice(String purchaseId, bool on) async {}
  /// 租金基底照酒吧營收自動算（ops 0173）：(比例, 起算月)；沒設＝null（照手填）
  Future<(double, DateTime)?> rentBarRate(String storeId);
  /// 最近填的租金（損益設定的每月金額）：[month] 那個月或之前最晚的一筆 (金額, 月份)；都沒填＝null（老闆 2026-12-13：沿用到改為止）
  Future<(double, DateTime)?> latestRent(String storeId, DateTime month);

  /// 手機裡存的上次結果：null＝沒讀過；`(null,)`＝讀過，沒有填過租金
  ((double, DateTime)?,)? peekLatestRent(String storeId, DateTime month) => null;
  /// ops 0206：總覽本月營收圖的打平、營業額目標（每月，元；空白＝不畫）。老闆、店長讀得到，打平只回給老闆；資料庫還沒更新回 null
  Future<BreakevenLines?> breakevenLines(String storeId);
  BreakevenLines? peekBreakevenLines(String storeId) => null;
  /// 兩個一起存：只有老闆
  Future<void> saveBreakevenLines(String storeId, BreakevenLines lines);
  /// 只存營業額目標，打平不碰（老闆、店長）。老闆存的目標不比資料庫當下的打平高會被擋（「營業額目標要比打平營業額高」）
  Future<void> saveBreakevenTarget(String storeId, double? target);
  /// 損益表的會計科目（ops 0142，只有老闆）。資料庫還沒更新回空的（匯出用舊格式）
  Future<List<PlAccount>> plAccounts(String storeId);
  /// 損益表抬頭用的店名（ops 0142 store_settings.pl_title；沒設回 null＝用店名）
  Future<String?> plTitle(String storeId);
  /// 損益設定（ops 0169，只有公版、只有老闆）：業態範本清單、套範本（回寫入幾個科目）、新增／修改科目、損益表抬頭
  Future<List<PlTemplate>> plTemplates();
  Future<int> applyPlTemplate(String storeId, String kind);
  Future<void> savePlAccount(String storeId, PlAccount account, {bool isNew = false});
  Future<void> savePlTitle(String storeId, String? title);
  Future<void> saveCardFeeRate(String storeId, double rate);
  Future<List<RecurringExpenseItem>> recurringExpenseItems(String storeId);
  /// 新增時給 [fromMonth]：從那個月起才算（第四份報告 #13：12 月新增的每月固定支出，11 月的損益也被扣）。
  /// 做法是基本金額 0、從那個月起改成填的金額（0090 的逐月金額），不用改資料庫。
  Future<void> saveRecurringExpenseItem(String storeId, RecurringExpenseItem item, {bool isNew = false, DateTime? fromMonth});
  Future<void> deleteRecurringExpenseItem(String itemId);
  /// 0090：固定支出從某月起改成多少錢（過去月份不變）。
  /// [was]＝打開畫面時那個月的金額：現在已經不是這個數字（別台剛改過）就不蓋，丟 [StaleWrite]
  Future<void> setRecurringAmountFrom(String itemId, DateTime month, double amount, {double? was});
  /// ops 0262（只有老闆）：每月固定支出從 [month] 這個月的帳起列入待匯款（[kind] rent 租金／salary 薪資／misc 雜項），
  /// null＝從這個月起不列（之前的月份照舊）。新增時的列入待匯款照 [RecurringExpenseItem.payableKind] 一起存
  Future<void> setRecurringPayable(String storeId, String itemId, String? kind, DateTime month);
  /// ops 0263（只有老闆）：每月固定支出列入待匯款時每個月幾號匯；null＝照待匯款設定。新增時照 [RecurringExpenseItem.payableDay] 一起存
  Future<void> setRecurringPayableDay(String itemId, int? day);
  /// 每月固定的那一筆從 [month] 起有（沒有）進項發票，以前的月份照舊（ops 0366，只有公版老闆）。
  /// [seen]＝畫面上看到的那一筆：別台剛改過它的發票月份就不存，丟 [StaleWrite]
  Future<void> setRecurringInvoice(String storeId, RecurringExpenseItem seen, bool on, DateTime month) async {}

  // ---------------- 這個月做完了，鎖起來（ops 0366，第 6 批 C-15） ----------------
  /// 鎖起來的月份（key＝月初）；null＝資料庫還沒更新，或這個身分看不到帳：畫面上什麼都不放
  Future<Map<DateTime, MonthLock>?> monthLocks(String storeId) async => null;
  /// 上次讀到的（先畫出來，背景再讀）；沒讀過＝null
  Map<DateTime, MonthLock>? peekMonthLocks(String storeId) => null;
  /// 鎖（老闆、店長；過去的月份）／解鎖（只有老闆）。解鎖要帶畫面上看到的那一次 [seen]：
  /// 別台解鎖、改完又重新鎖起來的就不解，丟 [StaleWrite]
  Future<void> setMonthLock(String storeId, DateTime month, bool on, {MonthLock? seen}) async {}

  // 廠商資料（0076：只有老闆、店長；資料庫 RLS 也只允許這兩種角色）
  Future<List<VendorContact>> vendorContacts(String storeId);
  /// 回存進去的那一份（編號、修改時間）。打開之後別支手機改過、刪掉了就不存，丟 [StaleWrite]
  Future<VendorContact> saveVendorContact(String storeId, VendorContact v);
  Future<void> deleteVendorContact(VendorContact v);

  // 廠商名稱設定（0166）：看得到進貨的人讀得到；只有老闆、店長能新增、修改、刪除（資料庫 RLS 也是這樣）
  Future<List<VendorRule>> vendorRules(String storeId);
  Future<void> saveVendorRule(String storeId, VendorRule rule);
  Future<void> deleteVendorRule(String id);

  // 進貨
  Future<DateTime> businessDate(String storeId);
  Future<List<CostCategory>> costCategories();
  /// 公版：新增或修改這家店的進貨類別（ops 0165，只有老闆；用過的類別不能改算在哪一類）。回傳類別代碼
  Future<String> saveCostCategory(String storeId,
      {String? code, required String name, required String costGroup, required bool inMiscRate, bool selectable = true});
  /// 公版：一次帶入預設的 酒水／餐食／雜項（已經有類別就不動）。回傳新增幾個
  Future<int> seedCostCategories(String storeId);

  // 營收分類與收款方式（ops 0185，公版）：每家店自己的；沒有（隱城、小城外、0185 之前的店）＝空的，用原本的固定欄位
  Future<RevenueLineSet> revenueLines(String storeId);
  /// 外送抽成照現在的抽成 % 重算這幾天（ops 0297，BIZ-1218 #01；老闆、店長）。收款金額不動；回幾天、重算前後的合計
  Future<({int days, double before, double after})> revenueFeeRecalc(String storeId, List<DateTime> days);
  /// 手機裡存的上次資料（總覽先顯示用）；沒有＝null
  RevenueLineSet? peekRevenueLines(String storeId);
  /// 新增（[id] 空白）或修改一個；回傳 id。只有老闆；已經有營收用到的不能改算在哪一格
  Future<String> saveRevenueLine(String storeId,
      {String? id, required String kind, required String name, required String bucket, bool active = true, double? feeRate});
  /// 刪掉一個（只有沒有營收用到的；用到的請停用）
  Future<void> deleteRevenueLine(String id);

  /// 客人先付的訂金（ops 0370，公版）：還留著的全部＋最近一年用掉、退掉的，已經排好。
  /// 沒有權限、資料庫還沒更新＝null
  Future<List<GuestDeposit>?> guestDeposits(String storeId);

  /// 新增（id 空的，[requestId] 同一次重按不會多記一筆）或修改；打開之後被別人改過丟 [StaleWrite]
  Future<void> saveGuestDeposit(String storeId, GuestDeposit d, {String? requestId});
  Future<void> deleteGuestDeposit(GuestDeposit d);
  /// 公版「不記來客數」（ops 0285）：只有老闆；兩家店不能改。呼叫的畫面再用 StoreFeatures.setNoGuests 記下來
  Future<void> setGuestsOff(String storeId, bool off);
  /// 排順序：同一種（收款方式或營收分類）的 id，照 [ids] 的順序
  Future<void> reorderRevenueLines(String storeId, List<String> ids);
  /// 早就在收刷卡、收款方式卻沒有「刷卡」：加一格（停用過的就打開），回那一格現在叫什麼（ops 0361，只有老闆）
  Future<String> addPosCardLine(String storeId);
  /// 0185 之前建好、還沒有任何營收的公版店：換成自己的分類（照店型帶入）。回傳新增幾個
  Future<int> seedRevenueLines(String storeId, {String? kind});
  Future<List<Supplier>> suppliers(String storeId);
  /// 各進貨類別常用的廠商（依日報表匯入的近半年進貨統計，最多 4 家）
  Future<VendorHints> vendorHints(String storeId);
  /// 日報表的月結廠商名稱（近 6 個月，依次數排序）
  Future<List<String>> excelVendorNames(String storeId);
  /// 同店成員名字（填表人／請款人選單用；含兼職）
  Future<List<String>> memberNames(String storeId);
  Future<List<Purchase>> recentPurchases(String storeId, {int limit = 30});
  Future<List<Purchase>> monthPurchases(String storeId, DateTime month);

  /// 要付給廠商的：這個月的帳有哪幾筆進貨。平常就是這個月進的；設了「每月結到幾號」的廠商（公版、ops 0370），
  /// 上個月結帳日之後進的算這個月、這個月結帳日之後進的不算。帳務、待匯款、月結對帳用這個，成本用 [monthPurchases]
  Future<List<Purchase>> billPurchases(String storeId, DateTime month);
  /// 匯出、報稅用：進貨日期 [from]～[to]（不給＝到最新）的每一筆，一頁一頁讀到完（Codex P2）；
  /// 帶有沒有進項發票、成本算在哪個月、現金從哪裡來。讀不到進項發票就丟錯，不會給一份少勾的（第 6 批 C-14）
  Future<PurchaseExport> purchaseExport(String storeId, DateTime from, {DateTime? to});
  /// 每個人的到職日、離職日（ops 0338；只有能排班的人讀得到，只有日期，沒有電話、薪資）：排班不排還沒到職、已經離職的人
  Future<Map<String, ({DateTime? hire, DateTime? leave})>> shiftPeopleDates(String storeId);

  /// 校對過的月份，哪幾筆進貨的廠商名字跟現在的設定不一樣（ops 0336；進貨 id → 校對當時的名字）
  Future<Map<String, String>> reviewedVendorNames(String storeId, DateTime month) async => const {};

  /// 這筆進貨的成本算到下個月／改回原本的月份（ops 0187）
  Future<void> setPurchaseNextMonth(String purchaseId, bool on);
  /// 上個月進貨、成本算到這個月的合計（ops 0187；讀不到算 0）
  Future<double> purchasesShiftedIn(String storeId, DateTime month);
  /// 拍照辨識送貨單（0087，Claude 讀圖；每店每天有次數上限）。image＝JPEG data URL
  Future<SlipReading> readSlip(String storeId, String image);
  /// 進貨報價用：最近一年進貨的品項明細，帶進貨日期、廠商、類別（退貨的數量是負數）
  Future<List<QuoteLine>> purchaseQuoteLines(String storeId);
  /// 開始問「要不要放進報價」之前就買過、但已經超過一年（上面讀不到）的品項：只拿來知道不是第一次進
  Future<List<QuoteLine>> purchaseQuotePast(String storeId);
  /// 手動改過的進貨報價（0105；資料庫還沒更新時回傳空清單）
  Future<List<QuoteEdit>> purchaseQuoteEdits(String storeId);
  /// 改報價（品名、單位、單價）、拿掉（hidden）、同一樣；只有老闆、店長。gone＝這幾列不要了（反悔、刪掉手動加的）。
  /// seen＝每一列讀到時的版本（沒有那一列就不用帶）：有一列剛被別台改過就整批不存（[StaleWrite]）。回傳存好之後的版本
  Future<Map<String, String>> savePurchaseQuoteEdits(String storeId, List<QuoteEdit> edits,
      {Map<String, String?> seen = const {}, List<String> gone = const []});
  /// 進貨的品項明細（0087；畫面不再顯示，存檔時在背後一起存，用來更新進貨報價）
  Future<List<PurchaseItem>> purchaseItems(String purchaseId);
  /// 新增或修改進貨主檔＋品項明細，一次存完，全部成功才算（0089 修復：原本分兩次存，中途斷線會變成
  /// 帳改了、庫存沒改）。purchaseId＝null 表示新增（日報表匯入的進貨不能改：以日報表為準，資料庫 0035）；
  /// items＝null 表示不動明細（例如改進貨時原品項讀不到）；negate＝退貨（庫存數量用負數）。
  /// 新增時用 purchase.clientRequestId 擋網路重送：同一張表單重送會接續存好既有那筆，不會被擋住（0089 修復）。
  /// 回傳進貨 id。
  /// [expectedUpdatedAt]：打開這筆時的修改時間（[purchaseUpdatedAt]），之後被改過就丟 [StaleWrite]、不存（GPT CR-AC-04）
  /// [cash]：現金進貨的錢從哪裡來（ops 0361、0366，只有公版），跟進貨一起存：分兩次送，舊畫面選的會套到別人剛改過的金額上（Codex P1）。
  /// null＝不動
  Future<String> savePurchaseWithItems(
      {String? purchaseId, required NewPurchase purchase, List<PurchaseItem>? items, bool negate = false, String? expectedUpdatedAt, CashSource? cash});
  /// 回改好之後的那一筆（內容和版本同一次讀的，之後修改照這個比；Codex P2）；示範版回 null
  Future<Purchase?> setReconciled(String purchaseId, bool reconciled);
  Future<void> deletePurchase(String purchaseId);
  /// 存好之後補拍的單據照片（第 6 批 C-27）：[seen] 畫面上看到的那一筆，拍照時別台改過（或已經有照片了）就不掛、丟 [StaleWrite]。
  /// [slipDraft]＝有銷貨單分頁的店，順便建立銷貨單草稿
  Future<void> addPurchasePhoto(String storeId, Purchase seen, Uint8List jpeg, {bool slipDraft = false}) async {}
  /// 進貨待確認清單（0104，只有老闆、店長；資料庫還沒更新或沒權限時回傳空清單）
  Future<List<PurchaseMatch>> purchaseMatchQueue(String storeId);
  /// 確認「是同一筆」（可以一次好幾筆）
  Future<void> confirmPurchaseMatches(List<String> appIds);
  /// 「不是同一筆」：後台幾分鐘內拆開、重新比對
  Future<void> rejectPurchaseMatch(String appId);
  /// 日報表沒有這一筆：「知道了」（那筆仍然不計入，只是從清單拿掉）
  Future<void> dismissUnmatchedPurchase(String appId);

  // 廠商銷貨單明細（小城外）
  Future<List<VendorSlip>> vendorSlips(String storeId, DateTime month);

  // 班表（同店成員可看；老闆／店長可改）
  Future<ShiftMonth> shiftMonth(String storeId, DateTime month);
  /// mark 為 null＝清除這一格
  Future<void> setShift(String storeId, String personId, DateTime date, String? mark, {bool compare = false, String? expected});
  /// 換班（ops 0200）：兩格一次對調；[aExpected]／[bExpected]＝畫面上看到的記號，別人剛改過就整筆不換（SHIFT_CHANGED）
  Future<void> swapShift(String storeId, String aPerson, DateTime aDate, String bPerson, DateTime bDate,
      String? aExpected, String? bExpected);
  Future<void> setShiftNote(String storeId, DateTime date, String? note);
  Future<void> saveShiftPerson(String storeId, ShiftPerson p, {bool isNew = false});
  Future<void> saveShiftStats(String storeId, String personId, DateTime month, ShiftStats s);
  /// 上個月底每個人的未休／補休（老闆 2026-12-02 自動累計，算法見 comp_leave.dart）。沒有任何資料的人不在裡面
  Future<Map<String, double>> compLeaveCarry(String storeId, DateTime month);
  Future<void> uploadShiftPhoto(String storeId, DateTime month, Uint8List jpeg);
  /// 班表照片辨識的方式（ops 0153）：subscription＝每小時同步（隱城、小城外）／api＝上傳完直接辨識（公版）。
  /// 只有老闆、店長讀得到；讀不到（舊資料庫、沒權限）一律當 subscription
  Future<String> shiftPhotoAiMode(String storeId);
  /// api 模式：叫後臺立刻辨識這個月的照片（成功回讀到幾格；照片途中有變動回 null，請再按一次）
  Future<int?> readShiftPhotos(String storeId, DateTime month);
  Future<void> deleteShiftPhoto(String photoId); // 0070：一個月多張，刪掉其中一張
  /// 照片、正式班表、備註、統計與版本必須一起讀，缺一不可。
  Future<ShiftPhotoPreview> shiftPhotoPreview(String storeId, DateTime month, String draftId);
  /// 套用照片辨識草稿（0070）：整月換成照片上的班，回傳寫入格數
  /// [monthVersion]、[notesVersion]＝打開預覽時的正式班表、備註版本：不一樣就不套用（GPT CR-HR-12）
  Future<int> applyShiftDraft(ShiftDraft d, {String? monthVersion, String? notesVersion});
  /// 這個月班表備註的版本（ops 0308；資料庫還沒有＝null）
  Future<String?> shiftNotesVersion(String storeId, DateTime month);
  Future<void> dismissShiftDraft(String draftId);
  Future<String> shiftPhotoUrl(String path);
  /// 班別與上班時間清單（0075）：id 空白＝新增
  Future<void> saveShiftMarkOption(String storeId, ShiftMarkOption o);
  Future<void> deleteShiftMarkOption(String id);
  /// 0113：停用／恢復班別（排過的班別不能刪、不能改時段）
  Future<void> setShiftMarkOptionHidden(String id, bool hidden);
  /// 0113：這個月班表的修改紀錄（老闆店長）、整批還原一次修改
  Future<List<ShiftChange>> shiftChangeHistory(String storeId, DateTime month);
  Future<int> undoShiftChange(String storeId, String changeId);
  /// 0113：老闆直接替班表人員指定 App 帳號（＝確認）；userId null＝解除
  Future<void> assignShiftAccount(String personId, String? userId);
  Future<List<ShiftAccountCandidate>> shiftAccountCandidates(String storeId);
  /// 兩家店同一個人（0098）：我也是老闆、同一個組織的其他店，和那幾家店班表上的人（不是這家店的老闆＝空的）
  Future<List<ShiftLinkStore>> shiftLinkStores(String storeId);
  /// 連結兩家店的兩個人（shift_link_people；只有兩家都是老闆的人）
  Future<void> linkShiftPeople(String personId, String otherPersonId);
  /// 解除這個人的連結（shift_unlink_person；只剩一個人的連結資料庫會一起清掉）
  Future<void> unlinkShiftPerson(String personId);

  // 自動排班（0073）
  /// 這個月的排班設定：每日人力、特別日子、截止日、排班條件（員工只讀得到自己的）、大家填的想休／可上
  Future<ShiftPlanSetup> shiftPlanSetup(String storeId, DateTime month);
  Future<ShiftRequestIds> shiftRequestIds(String storeId, DateTime month);
  /// 新手排班待辦。有加入排班、非支援、這個月以前還沒離職的人才算。
  Future<bool> hasScheduleStaff(String storeId, DateTime month);
  /// kind：off 想休／on 可以上／null 清掉
  Future<void> setShiftRequest(String storeId, String personId, DateTime date, String? kind);
  /// 這個月哪幾天已經有正職指休（日 → 人員 id；ops 0137）。null＝資料庫還沒更新，App 自己算
  Future<Map<int, Set<String>>?> shiftOffTaken(String storeId, DateTime month);
  /// 這個月每位正職的特休（ops 0138）。null＝資料庫還沒更新，照舊手動填
  Future<Map<String, SpecialLeave>?> specialLeaveStatus(String storeId, DateTime month);
  /// 還沒設定特休的正職（ops 0363）：到職滿半年、App 卻是後來才開始算的。null＝資料庫還沒更新
  Future<List<SpecialLeaveHint>?> specialLeaveHints(String storeId);
  /// 填「這一年已經用了 [used] 天」，回今天剩幾天。[days]＝畫面上寫的這一年天數，跟資料庫算的不一樣就不存
  Future<double> beginSpecialLeave(String personId, double used, {required double days});
  /// 我在這家店看不看得到薪資頁（ops 0139：小城外的店長看不到）。資料庫還沒更新回 true
  Future<bool> payrollAccess(String storeId);
  /// 把某人 month 那個月月底的特休改成剩 balance 天（老闆；店長不能改自己的）。
  /// 只影響那個月和之後（餘額往後帶），之前的月份不變（ops 0175）
  Future<void> setSpecialLeave(String personId, double balance, {required DateTime month, String? note});
  Future<void> saveShiftRule(String storeId, ShiftRule r);
  Future<void> saveShiftStaffing(String storeId, Map<int, StaffingNeed> staffing);
  /// need 為 null＝取消這天的特別人力
  Future<void> setShiftStaffingDay(String storeId, DateTime day, int? need);
  Future<void> saveShiftDeadline(String storeId, int day);
  /// 自訂規則：kind apart（不能同一天上班）／with（a 上班時 b 也要上）
  Future<void> addShiftPairRule(String storeId, String a, String b, String kind);
  Future<void> deleteShiftPairRule(String id);
  /// 套用自動排班：列出的人這個月整個換成 plan，回傳寫入格數
  /// expected：畫面載入時的班表版本（shiftMonthVersion）；有帶就會檢查班表有沒有被別人改過，並在成功後清掉草稿（0098）
  /// [draftCheck]＝帶打開時看到的草稿修改時間 [draftAt]（null＝那時沒有草稿）：一樣才刪草稿（GPT CR-HR-11）
  Future<int> applyShiftPlan(String storeId, DateTime month, Map<String, Map<int, String>> plan,
      {String? expected, bool draftCheck = false, String? draftAt});
  // 0098：班表版本、排班草稿（只有老闆店長）、盡量不連上幾天、LINE 指休提醒
  Future<String> shiftMonthVersion(String storeId, DateTime month);

  /// 班表公布狀態（ops 0247）；資料庫還沒更新回 null（畫面不顯示）
  Future<ShiftMonthStatus?> shiftMonthStatus(String storeId, DateTime month);

  /// 公布這個月的班表：發小鈴鐺、手機通知（ops 0247，老闆、店長）
  Future<void> publishShiftMonth(String storeId, DateTime month);
  Future<ShiftPlanDraft?> shiftPlanDraft(String storeId, DateTime month);
  /// [check]＝帶打開時看到的草稿修改時間 [expectedAt]（null＝那時沒有草稿）：別人存過新的就不存、丟 [StaleWrite]。
  /// 回新的修改時間（下一次存的時候帶）
  Future<String?> saveShiftPlanDraft(String storeId, DateTime month, Map<String, Map<int, String>> plan, Map<String, Set<int>> locked,
      {bool check = false, String? expectedAt});
  Future<void> deleteShiftPlanDraft(String storeId, DateTime month, {bool check = false, String? expectedAt});
  Future<void> saveShiftPreferRun(String storeId, int? days);
  /// 0150 指休規則：同一天最多幾位正職、每人每月最多幾天（null＝不限）；只有老闆店長
  /// 兼職的預設上班時段（0174；星期 1～7 → 時段，空的＝不設）
  Future<void> saveShiftPartWeekdayMarks(String storeId, Map<int, String> marks);
  Future<void> saveShiftOffLimits(String storeId, int? perDay, int? monthMax);
  Future<String> remindShiftRequests(String storeId, DateTime month);

  // 交接事項與工作提醒（同店成員可看、可寫交接、可打勾；提醒只有老闆／店長能建立）
  Future<HandoverBoard> handoverBoard(String storeId, {bool withSchedule = false});
  /// ops 0358：交接・提醒有沒有變。回一串代號，內容變了代號才會變；標題列每 2 分鐘先問這個，沒變就不重抓整份。
  /// null＝不知道（示範版、資料庫還沒更新），照舊整份重抓
  Future<String?> handoverStamp(String storeId);
  Future<void> addHandover(String storeId, String body, List<String> items, Uint8List? jpeg,
      {bool important = false, HandoverFor target = HandoverFor.none}); // 0060：可帶打勾清單；0079：重要→發 LINE；0199：給誰、哪一班
  Future<void> setHandoverResolved(String noteId, bool resolved);
  Future<void> markHandoverRead(String storeId, List<String> noteIds);
  Future<void> deleteHandover(String noteId);
  Future<void> updateHandover(String noteId, String body, List<String> items,
      {bool? important, HandoverFor? target}); // 0044／0060：任何成員都能改內容與清單；0079：null＝不改重要；0199：target null＝不改給誰
  Future<bool> lineNotifyEnabled(String storeId); // 0079：這家店重要交接發不發 LINE（只有老闆讀得到，其他人回 true）
  Future<void> saveLineNotifyEnabled(String storeId, bool on); // 0079：只有老闆
  Future<LineGroupMoney> lineGroupMoney(String storeId); // ops 0383：公版的 LINE 群組裡問不問得到營業額、進貨（只有老闆讀得到）
  /// ops 0383：帶讀到時的版本；別台剛改過就丟 [StaleWrite]、不存
  Future<LineGroupMoney> saveLineGroupMoney(String storeId, bool on, {required String? version});
  Future<Set<String>> lineNotifyEvents(String storeId); // 0162：這家店哪些通知發到 LINE 群組（只有老闆讀得到；讀不到回預設＝只有重要交接）
  Future<void> saveLineNotifyEvents(String storeId, Set<String> events); // 0162：只有老闆
  Future<int> lineOwnerLinks(); // 0081：我綁了幾個 LINE 私訊
  Future<void> linkLineOwner(String code); // 0081：老闆輸入 LINE 私訊給的代碼
  Future<void> unlinkLineOwner(); // 0081：解除自己的 LINE 私訊綁定
  Future<bool> lineOwnerLinkedVia(String storeId); // 0161：我有沒有透過這家店自己的 LINE 官方帳號綁私訊
  Future<void> unlinkLineOwnerVia(String storeId); // 0161：只解除透過這家店官方帳號的私訊綁定（平台的不動）
  /// 0161：輸入私訊給的代碼綁定；回傳綁好之後是不是透過這家店的官方帳號（代碼是平台機器人給的就會是 false）
  Future<bool> linkLineOwnerVia(String storeId, String code);
  Future<bool> lineGroupBound(String storeId); // 0156：這家店綁了 LINE 群組沒（只有老闆讀得到）
  /// ops 0350：這家店綁了 LINE 群組沒（老闆、店長都能問；跟通知有沒有開無關）。資料庫還沒更新回 null
  Future<bool?> lineGroupOn(String storeId);
  /// ops 0194：公版內建 AI 這個月用了幾次（兩家店、資料庫還沒更新回 null）
  Future<AiMonthUsage?> aiMonthUsage(String storeId);
  /// ops 0192：這家店的重要交接真的會發到 LINE 群組嗎（同店成員都能問；資料庫還沒更新回 null）
  Future<bool?> handoverLineOn(String storeId);
  Future<LineBindCode> createLineGroupBindCode(String storeId); // 0156：老闆產生群組綁定代碼（10 分鐘、一次性）
  Future<void> setHandoverItemDone(String itemId, bool done); // 0060：清單打勾
  Future<void> saveReminder(String storeId, WorkReminder r, {bool isNew = false});
  Future<void> deleteReminder(String reminderId);
  Future<void> setReminderDone(String storeId, String reminderId, DateTime occurrence, bool done);
  /// 提醒內容改過、這一次是做完改之前的內容（ops 0265，驗收報告 GPT63C 02）：
  /// [keep]＝false 照新內容做完（記成我）；true 這次不用重做（只有老闆、店長、建立者）
  Future<void> refreshReminderDone(String reminderId, DateTime occurrence, {required bool keep});

  // App 內通知（小鈴鐺，0042）：最近 30 天、最多 50 則，不含自己做的事
  Future<NotificationFeed> notifications(String storeId);
  Future<String?> notificationStamp(String storeId); // ops 0358：小鈴鐺有沒有變，用法同 handoverStamp
  Future<List<AppNotification>> reservationEvents(String storeId); // 0062：新訂位、取消、改人數（「今日訂位」卡片用）
  Future<void> markNotificationsSeen(String storeId);

  /// 點開某一則通知：只記那一則（ops 0246）
  Future<void> markNotificationRead(int id);

  // 盤點
  Future<List<Product>> products(String storeId);
  Future<List<StockCount>> stockCounts(String storeId);
  Future<String> createStockCount(String storeId, String? note);
  Future<List<CountLine>> countLines(String countId);
  Future<void> upsertCountLine(String countId, String productId, double qty);
  Future<void> setCountStatus(String countId, CountStatus status, {String? voidReason});
  /// 每個品項目前的庫存：最近一次盤點（草稿、作廢、退回不算）＋之後進貨明細加進來的（0087）
  Future<Map<String, StockLevel>> latestStock(String storeId);
  // ---------------- 進貨加進庫存、叫貨單（0203，只在公版） ----------------
  /// 一筆進貨的品項，加進庫存用（「其他差額」那一行、0087 時代已經對應好的不列）
  Future<List<StockReceiveLine>> stockReceiveLines(String purchaseId);
  /// 同一家店、同一廠商，以前確認過的入庫品項。
  Future<StockReceiveHistory> stockReceiveHistory(String storeId, String purchaseId);
  /// 店員逐行確認：哪幾行加進哪個庫存品項、加幾個，哪幾行不入庫存；回傳處理了幾行
  Future<int> receiveStock(String purchaseId, List<StockReceiveDecision> lines);
  /// 待入庫：since 以後的進貨裡，還有品項沒決定要不要加進庫存的（資料庫還沒更新、沒權限時回傳空清單）
  Future<List<PendingStockPurchase>> pendingStockPurchases(String storeId, DateTime since);
  /// 叫貨單分廠商：每個庫存品項最近一次是跟哪家廠商進的（品項 id → 廠商名稱；沒有就空的）
  Future<Map<String, String>> stockOrderVendors(String storeId);
  /// 每個品項最後一次盤點的數量、哪天、誰盤的（0104：庫存只看最後盤點量）
  Future<Map<String, LastCount>> stockLastCounts(String storeId);
  /// 盤點一次存完（0104）：建立＋每一項＋送出同一個交易；requestId 相同的重送不會存兩張。
  /// seenAt＝開始盤時看到的最新一次盤點時間（之後別人也盤過的品項會回報）
  Future<StockSubmitResult> submitStockCount(String storeId, Map<String, double> lines,
      {required String requestId, DateTime? seenAt});
  /// 新增或修改品項（老闆／店長）；id 為空字串＝新增
  /// 回傳品項 id。setCycle＝true 才會寫入「多久盤一次」（只有老闆、店長能改，0104）
  Future<String> saveProduct(String storeId, Product p, {bool setCycle = false});
  /// 停用品項（不刪除，歷史盤點照常顯示）
  Future<void> deactivateProduct(String productId);

  // ---------------- 功能許願（0069，只有老闆／店長） ----------------
  Future<List<ChangeRequest>> changeRequests(String storeId);
  Future<List<ChangeMessage>> changeMessages(String requestId);
  Future<ChangeQuota> changeQuota(String storeId);
  /// photos：附的照片（JPEG data URL，最多 5 張；0071）
  Future<String> createChangeRequest(String storeId, String body, {List<String> photos = const []});
  /// 再改一次（看了預覽想調整、失敗重試、老闆退回後再改）
  Future<void> followupChangeRequest(String requestId, String body, {List<String> photos = const []});
  /// 附的照片（只有老闆／店長看得到）
  Future<Uint8List> changePhoto(String photoId);
  Future<void> submitChangeRequest(String requestId); // 店長送審
  Future<void> approveChangeRequest(String requestId); // 老闆核准上線
  Future<void> returnChangeRequest(String requestId, String reason); // 老闆退回
  Future<void> cancelChangeRequest(String requestId);
  /// 請 Edge Function 處理排隊中的工作（派工給 Claude、合併、關閉）；失敗不影響畫面
  Future<void> kickChangeRequests();

  // ---------------- 訂位（0050） ----------------
  Future<ReservationSettings?> reservationSettings(String storeId);
  /// [expectUpdatedAt]：讀到的那一版；之後別人存過就丟 [StaleWrite]、這次沒有存（B-15）
  Future<void> saveReservationSettings(String storeId, Map<String, dynamic> values, {String? expectUpdatedAt});
  /// 今天先不收網路訂位（ops 0364；0365 起店長也可以，按了通知老闆）；[off]＝false 恢復。過了這個營業日自動恢復。
  /// 回傳通知了幾則（老闆自己按的、舊資料庫是 0）
  Future<int> setTodayWebOff(String storeId, bool off);
  // 訂位頁的樣子（ops 0135／0145；老闆、店長能改，0374）
  /// 這家店的訂位頁資料；還沒建立過＝null
  Future<BookingProfile?> bookingProfile(String storeId);

  Uint8List? localBookingAsset(String? path);
  Future<HomeIconSettings> homeIconSettings(String storeId);
  Future<HomeIconSettings> saveHomeIcon(String storeId, {String? logoUrl, String? background, required String? version});
  // 開店精靈（ops 0155，公版）：新店建第一份訂位設定、看開店設定做到哪
  Future<OnboardingStatus> onboardingStatus(String storeId);
  /// 建好回訂位網址代號；這家店已經有訂位設定、代號有人用了、格式不對都會丟錯（訊息開頭 ONBOARD_…）
  Future<String> setupOnlineBooking(String storeId,
      {required String slug,
      required String displayName,
      String? address,
      String? phone,
      required List<String> slotTimes,
      List<int> closedWeekdays = const [],
      int? maxGroups,
      int? maxGuests,
      String? sameDayCutoff,
      int? maxParty,
      int? daysAhead});
  /// 訂位網址改一次（ops 0286，公版、只有老闆）：現在的代號、能不能改、改過的舊代號
  Future<BookingSlugInfo> bookingSlugInfo(String storeId);
  /// 改訂位網址（只能一次，舊網址自動轉到新的）；回新的代號。錯誤訊息開頭 SLUG_… 或 ONBOARD_SLUG_…
  Future<String> changeBookingSlug(String storeId, String slug);
  /// 新手待辦在資料庫記的那一份（ops 0364，只有老闆）；資料庫還沒更新＝null（照這支手機記的）
  Future<StartTodoRemote?> startTodoState(String storeId) async => null;
  /// 改新手待辦的狀態：只送有變的（focus、skip、hidden、staffing_ok、shift_times、first_plan、page_ok）
  Future<void> setStartTodoState(String storeId, Map<String, dynamic> patch) async {}
  /// 店是什麼時候開的（stores.created_at；新店前 7 天小掌櫃換開場問題、總覽放卡片）。讀不到回 null
  Future<DateTime?> storeCreatedAt(String storeId);
  /// 新增或更新（老闆）
  Future<void> saveBookingProfile(String storeId, BookingProfile p);
  /// 上傳 logo／封面照到公開檔案區，回傳路徑（{店的 id}/{kind}-xxxx.{ext}）。kind＝logo／hero
  Future<String> uploadBookingAsset(String storeId, String kind, Uint8List bytes, String contentType);
  /// 刪掉沒在用的舊圖（失敗不影響畫面；訂位頁正在用的資料庫會擋）
  Future<void> deleteBookingAsset(String path);
  // 訂位的 AI 設定助理（ops 0147；老闆、店長，0374）：AI 只提出建議，按確認才套用、可以整筆改回去
  /// 問 AI（Edge Function booking-assistant）；[history] 是前面幾則對話（最多 6 則）
  Future<AssistReply> askBookingAssistant(String storeId, String message, List<AssistTurn> history);
  /// 套用 AI 的建議（老闆自己的身分；問完之後設定被改過會整筆不套用）
  Future<void> applyBookingAssist(String storeId, String request, List<AssistChange> changes);
  /// 最近用 AI 改過的紀錄
  Future<List<AssistRecord>> bookingAssistHistory(String storeId);
  /// 整筆改回去（之後又被改過的不能改回去）
  /// 回傳要跟老闆說的話（過去的日子沒辦法改回，CR-AI-25）；都改回了回 null
  Future<String?> undoBookingAssist(String id);
  // 排班的 AI 設定助理（ops 0154；老闆、店長；只有公版有入口）：同上，改的是每日人力、排班設定、個人排班條件
  Future<AssistReply> askShiftAssistant(String storeId, String message, List<AssistTurn> history);
  Future<void> applyShiftAssist(String storeId, String request, List<AssistChange> changes);
  Future<List<AssistRecord>> shiftAssistHistory(String storeId);
  Future<String?> undoShiftAssist(String id);
  // 掌櫃客服修正（ops 0269；只有老闆）：客服列出改前改後，老闆按「確認修正」才改支出、科目的大項；24 小時內可以整筆改回去
  Future<void> applySupportFix(String storeId, String request, List<AssistChange> changes);
  Future<List<AssistRecord>> supportFixHistory(String storeId);
  Future<void> undoSupportFix(String id);
  // 訂位搬家（ops 0148；老闆、店長）：先預覽（資料庫檢查每一列、不寫入），沒問題再匯入；每一批可以整批復原
  Future<ImportResult> previewReservationImport(String storeId, List<ImportRow> rows);
  /// [requestId]：同一個檔案按兩次只匯一次
  Future<ImportResult> importReservations(String storeId, List<ImportRow> rows, String? fileName, String requestId);
  Future<List<ImportBatch>> reservationImports(String storeId);
  /// 回取消了幾筆（已經到店、未到、過去的不動）
  Future<int> undoReservationImport(String batchId);
  /// 匯出用：這家店全部的訂位（含已取消、隱藏的）
  Future<List<Reservation>> allReservations(String storeId);
  // 盤點品項搬家（ops 0167，公版；老闆、店長）：先預覽（資料庫檢查每一列、不寫入），沒問題再匯入；每一批可以整批復原（停用，不刪）
  Future<ImportResult> previewProductImport(String storeId, List<ProductImportRow> rows);
  /// [requestId]：同一個檔案按兩次只匯一次
  Future<ImportResult> importProducts(String storeId, List<ProductImportRow> rows, String? fileName, String requestId);
  Future<List<ImportBatch>> productImports(String storeId);
  /// 回停用了幾個（之前就停用的不算）
  Future<int> undoProductImport(String batchId);
  /// 成本價（v_product_costs，只有老闆、店長讀得到；App 只在老闆匯出時用）：品項 id → 成本價
  Future<Map<String, double?>> productCosts(String storeId);
  // 營收搬家（ops 0168，公版；老闆、店長）：過去的每日營收先預覽（資料庫檢查每一列、不寫入），沒問題再匯入；每一批可以整批復原
  /// [replace]（ops 0193）：同一天已經有 App 手記的營收，用檔案取代（整批復原時放回去）
  /// [replaceImported]（ops 0285）：之前用檔案匯入過的日子也用這個檔案取代（日報表、點單帶入的照樣不蓋；整批復原時放回去）
  Future<RevenueImportResult> previewRevenueImport(String storeId, List<RevenueImportRow> rows,
      {bool replace = false, bool replaceImported = false});
  /// [requestId]：同一個檔案按兩次只匯一次
  Future<RevenueImportResult> importRevenue(String storeId, List<RevenueImportRow> rows, String? fileName, String requestId,
      {bool replace = false, bool replaceImported = false, Map<String, dynamic>? expect});
  Future<List<RevenueImportBatch>> revenueImports(String storeId);
  /// 匯入 POS 報表時付款方式記在哪個收款方式（ops 0282，用自己分類的店；老闆、店長）：
  /// payMethodKey（去空白、小寫的寫法）→ 收款方式 id
  Future<Map<String, String>> revenuePayMap(String storeId);
  /// 存老闆選的（lineId 是 null＝不記了）；回存好之後的全部
  Future<Map<String, String>> saveRevenuePayMap(String storeId, List<({String key, String name, String? lineId})> picks);
  /// 回（刪掉幾天、留下幾天）：匯入之後改過的、鎖帳月份的留著
  /// 回（刪掉幾天、留著幾天、放回原本手記的幾天）
  Future<(int, int, int)> undoRevenueImport(String batchId);
  /// 匯出用：這家店全部的每日營收（舊到新）
  Future<List<RevenueEntry>> allRevenueEntries(String storeId);
  // 員工名冊搬家（ops 0170；老闆、店長；只有公版有入口）：先預覽（資料庫檢查每一列、不寫入），沒問題再匯入；每一批可以整批復原
  Future<StaffImportResult> previewStaffImport(String storeId, List<StaffImportRow> rows);
  /// [requestId]：同一個檔案按兩次只匯一次
  Future<StaffImportResult> importStaff(String storeId, List<StaffImportRow> rows, String? fileName, String requestId);
  Future<List<StaffImportBatch>> staffImports(String storeId);
  /// 停用這一批匯入的人（不刪除）；已經有打卡或薪資的人留著
  Future<StaffImportUndo> undoStaffImport(String batchId);
  /// 這家店送過的需求單和平台的回覆（ops 0149、0267，公版；只有老闆、店長；新的在前）
  Future<List<PlatformWish>> platformWishes(String storeId);
  // 店家接自己的 AI（ops 0157，公版；只有老闆）：金鑰存進加密保管庫，App 只拿得到末 4 碼
  /// 這家店目前的設定；null＝用平台內建的 AI
  Future<StoreAiSetting?> storeAiSetting(String storeId);
  /// 先用這把金鑰實際打一次 AI，成功才存
  Future<StoreAiResult> saveStoreAi(String storeId, StoreAiProvider provider, String model, String key);
  /// 用已存的金鑰再測一次
  Future<StoreAiResult> testStoreAi(String storeId);
  /// 清除，改回用平台內建的 AI
  Future<void> clearStoreAi(String storeId);
  // 店家接自己的 LINE 官方帳號（ops 0160，公版；只有老闆）：金鑰存進加密保管庫，App 只拿得到末 4 碼
  /// 目前的狀態（還沒接上回 StoreLineStatus.none）
  Future<StoreLineStatus> storeLineStatus(String storeId);
  /// 先用 access token 打 LINE 確認能用才存，再試著設好 Webhook、請 LINE 測試
  Future<StoreLineResult> saveStoreLine(String storeId, String secret, String token);
  /// 用已存的金鑰再驗證一次
  Future<StoreLineResult> testStoreLine(String storeId);
  /// 清除（透過這個帳號綁的群組一起拿掉）
  Future<void> clearStoreLine(String storeId);
  /// 正職看不看得到全店營收、進貨成本率、進貨單價（ops 0209，第四份報告 Q09）：兩家店一律 true；
  /// 公版的店預設 false，老闆把正職的預設改成營收、進貨都看得到就是 true（[setRoleDefault]）。資料庫還沒更新時回 true（照舊）
  Future<bool> staffMoneyVisible(String storeId);

  /// 營業時間與公休（ops 0215，公版）：同店成員都看得到；null＝資料庫還沒有 0215（畫面不顯示）
  Future<StoreHours?> storeHours(String storeId);

  /// 改營業時間與公休（老闆、店長，ops 0374）；公休會一起改到訂位設定的每週公休
  /// [days]：每天不同（ops 0339，只在公版送）；null＝每天一樣，照 [open]、[close]
  Future<StoreHours> setStoreHours(String storeId,
      {required List<int> closed, String? open, String? close, Map<int, List<HoursPart>>? days});
  // 手機推播（修改清單 #56、ops 0212；只在公版）：班表公布、自己的班被別人改了
  /// VAPID 公開金鑰；這個環境還沒開推播（或資料庫還沒 0212）回 null，App 顯示「準備中」
  Future<String?> pushPublicKey();
  /// 這支手機開通知：訂閱一律綁到現在登入的帳號
  Future<void> pushSubscribe({required String endpoint, required String p256dh, required String auth, String? device});
  /// 這支手機關通知（只刪得掉自己的）
  Future<void> pushUnsubscribe(String endpoint);
  /// 這支手機的訂閱是不是綁在現在登入的帳號（同一支手機換過帳號登入時不算）
  Future<bool> pushRegistered(String endpoint);
  /// 這個帳號收得到哪幾種通知、各自開著沒（ops 0292；跟著帳號，不分手機）。資料庫還沒 0292 或沒開推播回空清單
  Future<List<PushPref>> pushPrefs();
  /// 開、關自己的某一種通知（ops 0292）
  Future<void> pushPrefSet(String kind, bool on);
  // 打卡設定（ops 0163）：每家店自己設打卡開關、寬限、起算日、補登上限、店長看薪資；老闆、店長讀，只有老闆能改
  Future<AttendanceSettings> attendanceSettings(String storeId);
  /// 只送有改的項目（AttendanceSettings.changesFrom）
  Future<void> saveAttendanceSettings(String storeId, Map<String, Object?> changes);
  Future<List<Reservation>> reservations(String storeId, DateTime from, DateTime to);
  /// 搜尋客人（第 5 批 B-23）：姓名的一部分，或電話的 3 個數字以上；新的在前面，最多 [reservationSearchMax] 筆
  Future<List<Reservation>> searchReservations(String storeId, String query);
  /// [walkIn]：從新增訂位選「現場客」（不佔網路訂位名額；GPT CR-BK-07）
  /// 資料庫鎖住後再算一次名額（ops 0308，GPT CR-BK-08）：超過了而且 [allowOver] 是 false 就丟 [ReservationFull]
  Future<void> addReservation(String storeId,
      {required DateTime date, required String time, required int party, required String name, required String phone, String? email, String? note, List<String> tableIds = const [], bool walkIn = false, bool allowOver = false});
  Future<void> updateReservation(String id, Map<String, dynamic> values, {String? expectUpdatedAt, bool? restoreAllowOver});
  /// 店家取消訂位，一筆或整批（ops 0362）。[notify]＝寄信通知客人；[sorry]＝店家沒辦法接待（信上道歉）；
  /// [note]＝想跟客人說的話。畫面打開之後被別人改過的不動，結果寫 changed
  Future<List<StaffCancelRow>> cancelReservations(String storeId, List<Reservation> list, {bool notify = false, bool sorry = false, String? note});
  /// 改好日期、時間、人數之後寄信告訴客人（ops 0362）；[before]＝改之前的樣子。
  /// 回 queued 信交出去了／no_email／same 沒有變／failed 寄不出去／off 不用寄
  Future<String> mailReservationChange(Reservation before, {String? note});
  // 0061 時間軸：桌位、現場客
  Future<List<ReservationTable>> reservationTables(String storeId);
  Future<void> saveReservationTable(String storeId, ReservationTable t);
  /// 刪除桌位（ops 0132；老闆、店長）：今天以後還有訂位排在這張桌就不能刪
  Future<void> deleteReservationTable(String tableId);
  /// 某張桌某一天不開（ops 0133；老闆、店長）：那天已經有訂位排在這張桌就不能設
  Future<List<TableDayOff>> tableDaysOff(String storeId, DateTime from, DateTime to);
  Future<void> setTableDayOff(String tableId, DateTime date, bool off);
  /// 座位圖排版（老闆 2026-11-01）：只存每張桌的位置與大小
  Future<void> saveTableLayout(String storeId, List<ReservationTable> tables);
  Future<void> addWalkIn(String storeId,
      {required DateTime date, required String time, required int party, required String name, required List<String> tableIds});
  /// 0055 客人申請改人數：同意（人數改成申請的）或不同意
  Future<void> decidePartyRequest(String id, bool approve, int expectedParty);
  // 0052 特殊日期、熟客
  Future<List<ReservationSpecialDay>> specialDays(String storeId, DateTime from, DateTime to);
  Future<void> saveSpecialDay(String storeId, ReservationSpecialDay d);
  Future<void> deleteSpecialDay(String storeId, DateTime day, {String? expectUpdatedAt});
  /// 這些電話（只取數字）在這家店的紀錄：來過幾次、未到幾次（解除那天以後）、標籤備註
  Future<Map<String, GuestStats>> guestStats(String storeId, Set<String> phoneDigits);
  Future<void> saveGuestProfile(String storeId, GuestProfile g, {bool resetNoshow = false});

  // ---------------- 打卡、員工資料（ops 0109，目前只開隱城） ----------------
  /// 我在這家店的打卡狀態；資料庫還沒更新時回 null（畫面就不顯示打卡）
  Future<AttendanceMe?> attendanceMe(String storeId);
  /// 掃碼打卡（時間＝伺服器現在；上班／下班由伺服器判斷）
  Future<PunchResult> punch(PunchLink link);
  /// 我的打卡與補登（跨店都列；營業日 from～to）
  Future<List<MyAttendanceRecord>> myAttendance(String storeId, DateTime from, DateTime to);
  /// 補登申請（本人，或店長替店裡的人）；核准後才算數。fromSchedule＝時間是從班表帶入的
  Future<String> requestAmendment(String storeId, String personId, String punchType, DateTime at, String reason,
      {bool fromSchedule = false});
  Future<void> cancelAmendment(String id);
  /// 老闆、店長替別人補登並直接核准（ops 0298，CR-HR-30）。回 true＝已核准算數；
  /// false＝送出了但沒辦法直接核准（例如這個人這個月補登太多次，要老闆核准），留在待審
  Future<bool> amendFor(String storeId, String personId, String punchType, DateTime at, String reason,
      {bool fromSchedule = false, String? requestId});
  /// 店長、老闆核准或退回（退回要寫原因）
  Future<void> decideAmendment(String id, bool approve, {String? note});
  /// 待確認的打卡：確認或不採用（要原因，可以再改）
  Future<void> reviewPunch(String punchId, bool confirm, String reason);

  /// 店長更正上下班（ops 0254）：[type] 'in'／'out'；原始打卡不動，算的時候照更正的
  Future<void> correctPunchType(String punchId, String type, String reason);
  /// 一筆打卡的完整歷程（老闆、店長）：補登、每一次確認／不採用
  Future<List<PunchHistoryEntry>> punchHistory(String punchId);
  /// 補登可以選的人（老闆、店長）：這家店的人＋期間前後 31 天內來支援過的別家店員工
  Future<List<AttendancePerson>> attendancePeople(String storeId, DateTime from, DateTime to);
  /// 待處理（ops 0386；老闆、店長）：漏打、重複、待確認、待審補登、跟班表不一樣，一個人一天一筆；確認過的、申請過加班的不列
  Future<List<AttendanceTodo>> attendanceTodo(String storeId, DateTime from, DateTime to);
  /// 一次確認正常。照畫面上看到的那幾項送；回做不了的那幾筆和原因（其他的都好了）
  Future<List<TodoFailure>> confirmTodos(String storeId, List<AttendanceTodo> items);
  /// 按過確認正常的（可以改回）
  Future<List<AttendanceConfirmed>> attendanceConfirmed(String storeId, DateTime from, DateTime to);
  /// 改回。[seen]＝畫面上看到的那一次確認：後來有人重新確認過就丟 [StaleWrite]，不把新的撤掉
  Future<void> unconfirmTodo(String storeId, AttendanceConfirmed seen);
  Future<List<AttendanceSession>> attendanceSessions(String storeId, DateTime from, DateTime to);
  Future<List<AttendanceExportRow>> attendanceExport(String storeId, DateTime from, DateTime to);
  /// 打卡跟班表比對（ops 0127；老闆、店長）：早到、遲到、早退、晚走超過 30 分鐘、沒排班有打卡、有排班沒打卡
  Future<List<ScheduleCheckRow>> scheduleCheck(String storeId, DateTime from, DateTime to);
  /// 加班申請：老闆、店長看全店（待審的不管日期都列）；其他人只有自己的
  Future<List<OvertimeRequest>> overtimeList(String storeId, DateTime from, DateTime to);
  /// 申請加班（本人，或老闆、店長替店裡的人）；以營業日為單位、0.5 小時為一格、一定要寫原因
  Future<String> requestOvertime(String storeId, String personId, DateTime day, double hours, String reason);
  /// 核准（可以改時數）或退回（要寫原因）
  Future<void> decideOvertime(String id, bool approve, {double? hours, String? note});
  Future<void> cancelOvertime(String id);
  /// 還有幾筆補登、加班等我核准（ops 0367；店長不能核准自己的，不算）。[month] 有給＝只看那個月的。
  /// null＝資料庫還沒更新，或這個身分不能核准
  Future<AttendancePending?> attendancePending(String storeId, {DateTime? month}) async => null;
  /// 隱城 V、O 的時間（平常＋照星期另設）；資料庫還沒更新回空的
  Future<List<ShiftMarkTime>> shiftMarkTimes(String storeId);
  Future<void> saveShiftMarkTime(String storeId, ShiftMarkTime t);
  Future<void> deleteShiftMarkTime(String storeId, String mark, int weekday);
  // 打卡機（老闆、店長設定；打卡機畫面本身不登入）
  Future<List<KioskInfo>> kiosks(String storeId);
  /// 回傳打卡機 id 與密鑰（密鑰只有這次拿得到，存在那台裝置上）
  Future<({String id, String secret})> registerKiosk(String storeId, String name);
  Future<void> disableKiosk(String kioskId);
  Future<KioskCode> kioskCode(String kioskId, String secret);
  /// 老闆：可以設成打卡用帳號的人（ops 0112）
  Future<List<KioskAccountCandidate>> kioskAccountCandidates(String storeId);
  /// 老闆：把這個帳號設成這家店的打卡用帳號（權限照舊，第一頁多一個密碼打卡）
  Future<void> setKioskAccount(String storeId, String userId);
  /// 公版：打卡設定進度（ops 0164；老闆、店長）
  Future<AttendanceSetupStatus> attendanceSetupStatus(String storeId);
  /// 公版：老闆打開這家店的打卡
  Future<void> attendanceSetupEnable(String storeId);
  /// 公版：老闆產生「打卡用帳號」的邀請碼（14 天、一家店同時只有一組）；店裡的平板用新帳號輸入就直接成為打卡用帳號
  Future<String> attendanceKioskInvite(String storeId);
  /// 登入的帳號是打卡用帳號就回它的店；不是（或資料庫還沒更新）回 null
  Future<KioskMine?> kioskMine();
  /// 公版：老闆產生店裡平板的配對碼（ops 0290；10 分鐘、只能用一次、一家店同時一組）。
  /// [use] 這台做什麼用（ops 0384）；[name] 平板的名字，不填由資料庫編號
  Future<KioskPairCode> kioskPairCreate(String storeId, {TabletUse use = TabletUse.punch, String? name});
  /// 老闆的配對視窗等平板：waiting／done／expired／revoked／failed
  Future<String> kioskPairState(String pairingId);
  /// 老闆關掉配對視窗：還沒用的碼作廢
  Future<void> kioskPairCancel(String pairingId);
  /// 平板輸入配對碼（不用登入）：成功就直接登入成這家店的平板，回店名；失敗丟 [KioskPairError]
  Future<String?> kioskPairClaim(String code);
  /// 登入的帳號是不是配對出來的平板、還能不能用、做什麼用（資料庫還沒更新回 [KioskPairMe.none]）
  Future<KioskPairMe> kioskPairMe();

  /// 這次登入的帳號是不是配對出來的平板（看登入狀態本身，不用連線；Supabase 版看 app_metadata）。
  /// 連不上、還沒確認完時 App 用這個先擋在「連線中」，不會先顯示一般畫面
  bool get isPairedKioskAccount;
  /// 上面那種裡面，「店裡共用」的（ops 0384，app_metadata 的 zg_tablet）；false＝只打卡
  bool get isSharedTablet;
  /// 這家店配對的平板各做什麼用（打卡機 id → 用途；老闆、店長；資料庫還沒更新回空的）
  Future<Map<String, TabletUse>> kioskPairedUses(String storeId);
  /// 老闆改平板的名字：清單、交接和訂位上寫的名字一起換。
  /// [seen]＝打開改名視窗時清單上寫的名字：別支手機剛改過就不存，丟 [StaleWrite]
  Future<void> renameKiosk(String kioskId, String name, {required String seen});
  /// 這家店設過平板退出密碼沒（老闆、店長）
  Future<bool> kioskExitPinStatus(String storeId);
  /// 老闆設（或換）平板退出密碼：4 位數，不能太好猜
  Future<void> kioskExitPinSet(String storeId, String pin);
  /// 配對的平板按「退出」：輸入老闆的退出密碼；ok＝這台已解除，接著登出
  Future<KioskExitResult> kioskPairExit(String pin);
  /// 打卡用帳號：輸入自己的 4 位數密碼打卡（ops 0131：靠密碼認人，時間是伺服器時間）
  /// [type] 'in'／'out'＝員工自己按的（ops 0254）；null＝照舊讓系統判斷
  Future<PinPunchResult> pinPunch(String pin, {String? type});

  /// 只核對密碼（ops 0254）：回名字和系統猜的上班／下班，不記打卡；資料庫還沒有這個功能回 null
  Future<PinPunchResult?> pinCheck(String pin);
  /// 打卡密碼有沒有設定（看不到密碼本身）；資料庫還沒更新回 null
  Future<List<PinStatus>?> pinStatus(String storeId);
  /// 設定／重設打卡密碼；pin 是 null＝隨機產生（只在回傳這次看得到）
  Future<PinSetResult> pinSet(String personId, String? pin);
  /// 老闆、店長：清除打卡密碼
  Future<void> pinClear(String personId);
  /// 員工資料一覽：老闆全部；店長身分證、帳號遮罩，看得到別人的薪率（ops 0110）、看不到可改自己的；其他人只有自己
  Future<List<StaffEntry>> staffDirectory(String storeId);
  /// 不用打卡的人（ops 0134；老闆、店長讀得到）：待處理、打卡比對不列，薪資仍照班表帶入
  Future<Set<String>> punchExemptIds(String storeId);
  /// 設定／取消不用打卡（只有老闆）
  Future<void> setPunchExempt(String storeId, String personId, bool exempt);
  /// 老闆確認（或取消確認）班表名字綁定的 App 帳號；userId＝畫面上看到的那個帳號，對不上就失敗
  Future<void> verifyBinding(String personId, String userId, {bool verify = true});
  /// 聯絡資料（老闆、店長）；payType 老闆、店長（不是自己）能改，傳 null＝不動。
  /// [only]＝只寫這幾欄（'phone'、'ec'、'ep'、'leave'），沒列的照資料庫現在的值（GPT CR-HR-10：
  /// 改電話不會把別人剛設的離職日清掉）；null＝全部寫
  Future<void> saveStaffHr(String storeId, String personId,
      {String? phone, String? emergencyContact, String? emergencyPhone, DateTime? leaveDate, String? payType, Set<String>? only});
  /// 到職日（班表人員 shift_people.hire_date；老闆、店長能改，ops 0028）；null＝清掉
  /// [seen]＝畫面上看到的那一天：別人先改過就不存、丟 [StaleWrite]，不會蓋掉他改的
  Future<void> saveHireDate(String storeId, String personId, DateTime? hireDate, {({DateTime? date})? seen});
  Future<List<PayRate>> payRates(String personId);
  /// 這家店每個人的薪率歷史（人員 id → 新到舊）；公版勞健保試算照薪資月份挑投保級距用（只有看得到薪率的人讀得到）
  Future<Map<String, List<PayRate>>> storePayRates(String storeId);
  /// 新增薪率（老闆；店長只能替別人，ops 0110）。ops 0123 起生效日不用晚於既有的，同一個生效日只能一筆
  Future<void> addPayRate(String storeId, String personId, PayRate r);
  /// 修改一筆薪率的生效日、計薪方式、金額、投保級距、勞退自提（ops 0123；用 r.id 認）
  Future<void> updatePayRate(PayRate r);
  /// 刪除一筆薪率（ops 0123 起已生效的也可以刪）
  Future<void> deletePayRate(String id);
  /// 身分證、匯款帳號（只有老闆）
  Future<void> saveStaffIdentity(String storeId, String personId, {String? nationalId, String? bankCode, String? bankAccount});

  /// 離職要處理的事（ops 0369）：最後工作日在四個月內、或還沒到的人。沒有權限、資料庫還沒更新＝null
  Future<List<StaffLeaveTodo>?> staffLeaveTodo(String storeId);

  /// 打勾／取消。[item]：insurance 退保、leave 沒休完的特休、pay 最後的薪水
  Future<void> setStaffLeaveCheck(String personId, String item, bool done);

  /// 時薪的人特休一天給幾小時（ops 0369）：{人: 幾小時（還沒填＝null）}；資料庫還沒更新＝null
  Future<Map<String, double?>?> leaveDayHours(String storeId);

  /// [was]＝打開時看到的時數：別支手機剛改過就不存，丟 [StaleWrite]
  Future<void> setLeaveDayHours(String storeId, String personId, double? hours, {required double? was});

  // ---------------- 薪資（ops 0110）：老闆、店長算；員工看自己已發布的薪資單 ----------------
  Future<PayrollSettings> payrollSettings(String storeId);
  /// 加班費算法（只有老闆）：fixed 固定時薪／lsa 依勞基法
  Future<void> setPayrollOvertime(String storeId, String mode, double rate);
  /// 國定假日上班（只有老闆，ops 0360）：double 加倍發／none 不加發；月薪一個、時薪日薪一個。
  /// [seen]：打開視窗時看到的設定；別台先改過 → 丟 [StaleWrite]，不存
  Future<void> setPayrollHoliday(String storeId, String monthly, String hourly, {PayrollSettings? seen});
  /// 建立或重新帶入這個月（薪率、班表時數與天數；不動手動填的）；回傳幾個人
  Future<int> preparePayroll(String storeId, DateTime month);
  Future<List<PayrollRow>> payrollMonth(String storeId, DateTime month);
  Future<PayrollReport> payrollReport(String storeId, DateTime month);
  /// 薪資預估（ops 0129）：每個人照薪率×班表算應發；老闆、店長（店長看不到自己那列）
  Future<PayrollEstimate> payrollEstimate(String storeId, DateTime month);
  /// 上次讀到的薪資預估（總覽先顯示用；沒有＝null）
  PayrollEstimate? peekPayrollEstimate(String storeId, DateTime month) => null;
  /// 存一個人的薪資；days／hours 傳 null＝用原本自動帶入的值。回傳實發金額。
  /// extras（ops 0126）：全勤、勞保、健保、眷屬健保、所得稅、領現、自訂項目；傳 null＝不動
  /// lsa（ops 0283）：時薪、日薪在依勞基法的店的平日加班、休息日、國定假日時數；傳 null＝不動
  /// adjust（ops 0360）：在職天數、勞退自提、國定假日怎麼算；傳 null＝不動
  Future<double?> savePayrollEntry(String storeId, String personId, DateTime month,
      {double? days, double? hours, double otHours = 0, double otHours2 = 0, double bonus = 0, double insurance = 0,
      double deduction = 0, PayExtras? extras, LsaHours? lsa, PayrollAdjust? adjust, String? note, String? reason,
      String? expectUpdatedAt});
  /// 設公司登記全名（薪資單抬頭，ops 0126；只有老闆）。空白＝清掉，抬頭回到店名
  Future<void> setPayrollCompany(String storeId, String name);
  /// [seen]＝確認框上的人數、總額：資料庫比對，不一樣就不發布、丟 [StaleWrite]（GPT CR-HR-17）
  Future<void> publishPayroll(String storeId, DateTime month, {PayrollReport? seen});
  /// 重新開啟已發布的月份（只有老闆，要寫原因）
  Future<void> reopenPayroll(String storeId, DateTime month, String reason);
  /// 不計薪（只有老闆）：不領薪的人（例如老闆自己）從應計薪名單拿掉；有修改紀錄
  Future<void> setPayrollExempt(String storeId, String personId, bool exempt);
  /// 我的薪資單（已發布、綁定經老闆確認）
  Future<List<PayrollSlip>> myPayslips(String storeId);

  // ---------------- 勞健保・勞退公司負擔（ops 0287，只在公版、只有老闆）----------------
  /// 那個月每個人的公司負擔＋要不要自動算；資料庫還沒 0287 或讀不到＝null（總覽照舊不加）
  Future<EmployerInsMonth?> employerInsMonth(String storeId, DateTime month);
  /// 上次讀到的（總覽先顯示用；沒有＝null）
  EmployerInsMonth? peekEmployerInsMonth(String storeId, DateTime month) => null;
  /// 自動算打開／關掉（關掉＝老闆自己在其他支出記，總覽、待匯款都不另外加）
  Future<void> setEmployerInsAuto(String storeId, bool on);

  // ---------------- 整月待匯款（ops 0224，只有老闆）----------------
  /// [month]＝損益的那個月（1 號）；那個月的帳下個月付
  Future<List<PayableItem>> payablesMonth(String storeId, DateTime month);
  /// 匯出用：[from]～[to] 每個月的待匯款和匯過的紀錄（只有老闆，最多 36 個月）
  Future<List<(DateTime, PayableItem)>> payablesExport(String storeId, DateTime from, DateTime to) async => [
        for (var m = DateTime(from.year, from.month); !m.isAfter(to); m = DateTime(m.year, m.month + 1))
          for (final i in await payablesMonth(storeId, m)) (m, i),
      ];
  /// [seen]＝畫面上看到的那一筆：資料庫比對金額、合併的廠商，不一樣就不勾、丟 [StaleWrite]（GPT CR-AC-16）
  Future<void> payableMark(String storeId, DateTime month, String key, bool paid, {PayableItem? seen});
  Future<PayableSettings> payableSettings(String storeId);
  Future<void> savePayableSettings(String storeId, PayableSettings s);
  /// 租金、固定支出的收款人、銀行、帳號；三個都空白＝清掉
  Future<void> savePayablePayee(String storeId, String key, {String? payee, String? bank, String? account});
  /// 手動加的（ops 0226，只有老闆）：全部（每月都有的、只有某個月的）
  Future<List<PayableManual>> payableManuals(String storeId);
  /// 新增（[m].id 空白，從 [month] 那個月的帳開始）或修改；回 id
  /// [requestId]＝這次新增的代號：同一個代號再送一次＝改剛剛那一筆（GPT CR-AC-18）
  /// [resume]：停在 [month] 的那一筆，把「每個月都有」重新打開（ops 0361）
  Future<String> savePayableManual(String storeId, DateTime month, PayableManual m, {String? requestId, bool resume = false});
  /// 拿掉：只有這個月的＝刪掉；每個月都有的＝從 [month] 起不再出現。回 'deleted' 或 'stopped'
  Future<String> stopPayableManual(String storeId, String id, DateTime month);
  /// 那個月哪些已經校對完（ops 0227，老闆、店長）：看 'salary'；月結廠商改成逐家打勾（ops 0342）
  Future<Set<String>> payableConfirms(String storeId, DateTime month);
  /// 打開／關掉「X 月薪資已校對完」；打開之後那個月的才帶進待匯款
  Future<void> setPayableConfirm(String storeId, DateTime month, String kind, bool on);
  /// 同一個收款人的不同廠商合併成一筆匯款（ops 0231，只有老闆）：全部的合併設定
  Future<List<PayableVendorMerge>> payableVendorMerges(String storeId);
  /// 從 [month] 那個月的帳起，[name] 併到 [target] 一起匯
  Future<void> setPayableVendorMerge(String storeId, DateTime month, String name, String target);
  /// 拆開（取消合併）
  Future<void> clearPayableVendorMerge(String storeId, String name);
  /// 手動加的那幾筆附的原信件連結（ops 0248，只有老闆）：[month] 那個月的帳 → {'man:<id>': 網址}。
  /// 目前只有兩家店的世代現金匯回由每天的例行檢查寫入；資料庫還沒 0248 時丟錯，畫面當沒有
  Future<Map<String, String>> payableLinks(String storeId, DateTime month);

  // ---------------- 接到我的 AI（ops 0238，兩家店和公版）----------------
  /// 這家店有沒有打開（老闆、店長讀得到）；null＝資料庫還沒更新
  Future<bool?> aiConnectEnabled(String storeId);
  /// 打開／關掉（只有老闆）
  Future<void> setAiConnectEnabled(String storeId, bool enabled);
  /// 最近外面的 AI 用了什麼（只有老闆）
  Future<List<AiConnectLog>> aiConnectLog(String storeId);
  /// 某一次 AI 改了哪幾列（ops 0250，只有老闆）
  Future<List<AiCallChange>> aiCallChanges(int callId);
  /// 把某一次 AI 的修改改回去（ops 0250，只有老闆）：回改回幾列、幾列沒動
  Future<({int done, int skipped})> undoAiCall(int callId);
  /// 這個帳號允許過的 AI
  Future<List<AiGrant>> aiGrants();
  /// 中斷一個 AI（之後要重新允許才能用）
  Future<void> revokeAiGrant(String clientId);
  /// 同意頁：外面的 AI 要什麼
  Future<AiAuthRequest> aiAuthRequest(String authorizationId);
  /// 同意頁：允許／拒絕，回要轉回去的網址
  Future<String> aiAuthDecide(String authorizationId, bool approve);

  // ---------------- 信箱與雲端（ops 0225，只有老闆）----------------
  Future<List<CloudLink>> cloudLinks(String storeId);
  /// 這個環境設好了哪些服務（連不上＝都還沒開）
  Future<CloudProviders> cloudProviders();
  /// 拿一次性代號，回要打開的網址（轉去 Google／Dropbox 的同意畫面）
  Future<String> cloudLinkStartUrl(String storeId, String provider, String returnTo);
  Future<void> cloudUnlink(String storeId, String provider);
  Future<void> cloudBackupNow(String storeId, String provider);

  // ---------------- 文件庫（ops 0176）----------------
  /// 我看得到的文件（新到舊）
  Future<List<StoreDoc>> storeDocs(String storeId);
  Future<List<DocDate>> storeDocDates(String storeId);
  Future<List<DocQuoteItem>> storeDocQuoteItems(String storeId);
  /// 上傳：傳檔案 → 建立文件 → 請 AI 讀（背景）。回 (文件 id, AI 沒能開始讀的原因)
  Future<(String, String?)> uploadStoreDoc(String storeId,
      {required String fileName, required Uint8List bytes, String? title, required String kind, required String visibility});
  /// 重新讀一次；回 AI 沒能開始讀的原因（null＝開始讀了）
  Future<String?> readStoreDoc(String docId);
  Future<void> updateStoreDoc(String docId, Map<String, dynamic> patch);
  Future<void> saveStoreDocDates(String docId, List<DocDate> dates);
  Future<void> saveStoreDocItems(String docId, List<DocQuoteItem> items);
  Future<void> deleteStoreDoc(String docId);
  /// 原始檔案的暫時網址（10 分鐘）
  Future<String> storeDocUrl(String storagePath);
  /// 問文件（history：前幾題的問與答）
  Future<DocAnswer> askStoreDocs(String storeId, String question, List<(String, String)> history, {String? docId});

  // 公版的試用與帳號狀態、條款（ops 0188）
  /// 這家店的訂閱狀態（兩家店、資料庫還沒更新 → SubscriptionStatus.none）
  Future<SubscriptionStatus> subscriptionStatus(String storeId);
  /// 我還沒同意的條款（環境沒設定版本、資料庫還沒更新 → 空的）
  Future<List<TermsDoc>> termsPending();
  /// 現在的條款版本（還沒登入也讀得到，註冊頁用；ops 0364）。資料庫還沒更新＝空的
  Future<List<TermsDoc>> termsCurrent() async => const [];
  /// 同意這幾份，回傳同意之後還剩哪些沒同意。條款剛改版 → 丟 TERMS_STALE
  Future<List<TermsDoc>> termsAccept(List<TermsDoc> docs);

  // 公版：刪除店家、刪除帳號（ops 0190）
  /// 申請刪除整個帳號底下的店（含分店；要打完整店名確認），回傳哪天以後真的刪
  Future<DateTime> closeOrg(String storeId, String confirmName);
  /// 保留期間內恢復成申請前的狀態
  Future<void> undoCloseOrg(String storeId);
  /// 只關閉這一家分店（ops 0240；要打完整店名確認）：只能看、月費不算這一家
  Future<void> closeBranch(String storeId, String confirmName);
  /// 重新打開關閉的分店（ops 0240）
  Future<void> reopenBranch(String storeId);
  /// 能不能刪除自己的帳號、擋在哪裡（兩家店那一份、資料庫還沒更新 → allowed＝false）
  Future<AccountDeleteCheck> accountDeleteCheck();
  /// 刪除自己的帳號（雲端程式 delete-account）；成功之後要登出。失敗丟 AccountDeleteError
  Future<void> deleteMyAccount();

  /// AI 助理（ops 0180）：老闆、店長問店裡的任何資料（用自己的身分查，只看得到自己在 App 看得到的），
  /// 或當一般 AI 用。來源 kind：data（查了哪些資料）、doc（用到哪份文件）
  /// 公版（老闆 2026-12-08）：[routes]＝可以轉去改的設定（booking、shift），要改的話回 [DocAnswer.proposal]；
  /// [help]＝說明的內容，問「怎麼用 App」照說明回答；[screen]＝從哪個分頁打開客服（第 1 輪 B）。兩家店不帶
  /// 掌櫃客服第 3 輪：[tickets]＝客服可以寫需求單（回 [DocAnswer.ticket]）；[images]＝附的圖
  /// （{media_type, data}，data 是不含 data: 開頭的 base64，見 support_ticket.dart 的 assistantImage）。兩家店不帶
  Future<DocAnswer> askAssistant(String storeId, String question, List<(String, String)> history,
      {List<String> routes = const [],
      String? help,
      String? screen,
      bool tickets = false,
      List<Map<String, String>> images = const [],
      String? docId});

  /// 送出客服寫的需求單（rpc support_ticket_create，存進 platform_wishes），回傳新的 id。
  /// 每家店每個月最多 20 張（P0001）；只有老闆、店長（42501）
  Future<String> createSupportTicket(String storeId, {required String kind, required String title, required String body, String? screen});

  /// 送出需求單之後通知平台（Edge Function assistant 的 ticket_notify）；失敗不丟錯
  Future<void> notifyTicket(String storeId, String ticketId);

  // ---------------- 早餐店、小吃店的點單（ops 0274、0278） ----------------
  /// 下方分頁放點單（pos）還是訂位（booking）；資料庫還沒 0278、讀不到＝booking
  Future<String> storeOrderMode(String storeId);
  /// 整份菜單＋點單設定
  Future<PosMenu> posMenu(String storeId);
  /// 新增（[id] 空白）或修改分類；回傳 id（老闆、店長）
  Future<String> savePosCategory(String storeId,
      {String? id, required String name, int sortOrder = 0, bool active = true, String? revenueLineId});
  /// 刪分類（還有品項的刪不掉，請先停用）
  Future<void> deletePosCategory(String id);
  /// 新增或修改品項（含用哪些選項群組）；回傳 id。
  /// [sizes]＝大小杯各多少錢（ops 0343；空的＝只有一個價錢，null＝不動）、[description]＝客人點餐頁的說明（null＝不動）
  Future<String> savePosItem(String storeId,
      {String? id, required String name, required int price, String? categoryId, int sortOrder = 0, bool active = true, List<String> groupIds = const [], bool? featured,
      List<(String, int)>? sizes, String? description});
  Future<void> deletePosItem(String id);
  /// 「常用」的順序（老闆、店長；[itemIds] 照排好的順序）
  Future<void> savePosFeaturedOrder(String storeId, List<String> itemIds);
  /// 排菜單的順序（ops 0364）：[kind]＝category（分類）或 item（一個分類裡的餐點），照 [ids] 的先後。
  /// [seen]＝打開時看到的先後：別台剛排過就不存，丟 [StaleWrite]
  Future<void> sortPosMenu(String storeId, String kind, List<String> ids, {required List<String> seen});
  /// 新增或修改選項群組。傳回原本的 [expectedGroup]，若已變動就不儲存。
  /// [kind]：normal 一般、ask 每次都要問（ops 0343；null＝不動）。
  /// 一個交易存好（ops 0308）；[removedIds]＝畫面上按了刪的選項（只刪這些，別台剛加的留著，GPT CR-POS-12）
  Future<String> savePosGroup(String storeId,
      {String? id, required String name, required int min, required int max, bool active = true, required List<PosOption> options,
      List<String> removedIds = const [], PosOptionGroup? expectedGroup, String? kind});
  /// 同一類都用一樣的選項：只換這幾樣餐點的選項連結，名字、價格不動（GPT CR-POS-11）
  Future<void> setPosItemsGroups(String storeId, List<String> itemIds, List<String> groupIds);
  Future<void> deletePosGroup(String id);
  /// 標賣完／恢復（成員都可以；[kind] item／option）。標的是今天賣完，隔一個營業日自動恢復（ops 0343）
  Future<void> setPosSoldOut(String kind, String id, bool soldOut);
  /// 改點單設定（老闆、店長）：accept_online、require_confirm、pause_minutes、max_open_orders、max_items、burst_limit
  Future<void> setPosSettings(String storeId, Map<String, dynamic> settings);

  /// 櫃檯設定（ops 0278 簡化）：pay_first、swipe_pay、pay_methods、default_dine、staff_discount（ops 0344）、
  /// auto_done（收好錢就算完成，ops 0363）；老闆、店長
  Future<void> setPosCounter(String storeId, Map<String, dynamic> settings);

  /// 開店範本菜單（western／chinese／noodle／bento／tea／juice；空菜單才能套），回放了幾樣。
  /// [replace]＝選錯範本，現在的菜單整份換掉（還沒點過單才行；ops 0371）
  /// [replacing]＝畫面上看到的菜單：整份換掉。別台剛改過就不換，丟 [StaleWrite]
  Future<int> posMenuTemplate(String storeId, String template, {PosMenu? replacing});

  /// 一頁改價：[{id, name?, price?, active?, featured?, sizes?: [[名稱, 價錢]…], was?: 打開時看到的（[posQuickWas]）}]。
  /// 有一樣別台先改過就整次都不存，丟 [StaleWrite]（POS_MENU_STALE）
  Future<void> posMenuQuickSave(String storeId, List<Map<String, dynamic>> items);
  /// 看板用：還沒結束的單（不分哪一天）＋這個營業日的全部
  Future<List<PosOrder>> posOrders(String storeId, DateTime bizToday);

  /// 某個時間之後有改過的單（點單分頁每 10 秒只抓這些；一次最多 500 張，超過就整批重抓）
  Future<List<PosOrder>> posOrdersChanged(String storeId, DateTime since);
  /// 櫃檯、電話點單（送出就接單）；[clientKey] 防重送。回傳取餐號
  Future<({String id, int number})> posCreateOrder(String storeId,
      {required String clientKey,
      required String source,
      required String dine,
      required List<PosDraftLine> lines,
      String? note,
      String? guestName,
      String? phoneTail,
      String? parentId,
      DateTime? pickupAt,
      int? expectedTotal,
      PosDiscount? discount});
  /// 改還沒付款、還沒出餐的單（整張的品項換成 [lines]）
  /// 一鍵結帳：建單＋收款同一個交易（[pay] null＝先做後收，只建單）；同一個 [clientKey] 重送只回同一張單、不會再收一次
  /// [expectedTotal]＝畫面上的合計（ops 0302）：跟資料庫照現在的價錢算的不一樣就丟 POS_PRICE、不建單。
  /// 回 [again]＝這個代號之前就送出過了（照那張單原本的樣子回，不會再收款）；[paid]＝那張單現在是不是已收款
  Future<PosCheckoutResult> posCheckout(String storeId,
      {required String clientKey,
      required String dine,
      required List<PosDraftLine> lines,
      String? pay,
      int? received,
      String source = 'counter',
      String? note,
      String? guestName,
      String? phoneTail,
      DateTime? pickupAt,
      String? tableId,
      int? expectedTotal,
      PosDiscount? discount,
      List<PosPart> pays = const []});

  /// 用櫃檯送出時的訂單代號找那張單（斷線重開時先查有沒有送到；找不到回 null）
  Future<PosOrder?> posOrderByClientKey(String storeId, String clientKey);

  /// 斷網時先記著的單不要了、放回去改（ops 0371）：已經成立的回那張單；還沒成立就把代號作廢，
  /// 路上晚到的那一次不會變成一張沒人要的單。資料庫還沒更新＝只查有沒有成立
  Future<PosOrder?> posVoidKey(String storeId, String clientKey);

  /// 某一天的單（建單那天或收款那天是這一天），日結「看這天的訂單」用（跨日退款；GPT CR-POS-16）
  Future<List<PosOrder>> posOrdersOfDay(String storeId, DateTime date);

  /// [expectUpdatedAt]：打開這張單時的版本，別台改過就丟 [StaleWrite]（ops 0308，GPT CR-POS-06）
  /// 回存好之後這張單的版本（下一次改、付款失敗重試時帶；Codex P2）
  /// [setDiscount]＝這次也改折扣（[discount] null＝拿掉）；沒給照原本的折扣重算（ops 0344）
  /// [expectedTotal]＝畫面上的合計（ops 0371；[posKeepPrices] 算的）：價錢又被改過就丟 POS_PRICE、不存
  Future<String?> posEditOrder(String orderId, List<PosDraftLine> lines,
      {String? note, String? expectUpdatedAt, bool setDiscount = false, PosDiscount? discount, int? expectedTotal});

  /// 還沒收錢的單打折／拿掉折扣（ops 0344）；回改好的那張單的應收、折掉多少、新的版本
  Future<({int total, int discount, String? version})> posDiscountOrder(String orderId, PosDiscount? discount, {String? expectUpdatedAt});

  /// 看單上的一樣做好了／其實還沒（ops 0274）。[part]＝套餐裡的哪一份（main 主餐、選項的代號；ops 0371）；null＝整行
  Future<void> posItemDone(String lineId, bool done, {String? part});

  /// 熟客的老樣子（ops 0344；成員都可以存、改、刪）
  Future<List<PosPreset>> posPresets(String storeId);

  /// [expectUpdatedAt]＝打開時的版本（[PosPreset.updatedAtRaw]）：別台剛改過就丟 [StaleWrite]，不蓋掉、不刪
  Future<String> savePosPreset(String storeId, {String? id, required String name, required List<PosDraftLine> lines, String? expectUpdatedAt});
  Future<void> deletePosPreset(String id, {String? expectUpdatedAt});
  Future<void> usePosPreset(String id);
  Future<void> posAcceptOrder(String orderId);
  /// 製作進度：todo／doing／done／served
  Future<void> posMakeOrder(String orderId, String make);
  /// 一次改好幾張的進度（「全部完成」和它的復原；ops 0363）。別台剛動過、還沒接單的跳過。
  /// 回真的改到的那幾張：復原只帶這些，不會把別人做好的單也改回去。資料庫還沒更新：請他晚點再試
  Future<List<PosMade>> posMakeMany(String storeId, List<PosMakeItem> items);
  /// 收款；現金給 [received]（算找零）。[expectedTotal]＝畫面上的應收（ops 0302：被別台改過就丟 POS_PRICE、不收）；
  /// [expectUnpaid]＝從待收款按的：另一台已經收好了就回 already、不改付款方式
  /// [pays]＝分開付款的每一筆（[method] 給 split，[received] 是現金那幾筆收了多少；ops 0368）
  Future<PosPayResult> posPayOrder(String orderId, String method,
      {int? received, int? expectedTotal, bool? expectUnpaid, List<PosPart> pays = const []});
  /// 收錯了，改付款方式（ops 0363）：老闆、店長隨時可以，其他人只能改自己 10 分鐘內收的。
  /// [expect]＝畫面上現在那一種，中間被別台改過就不改。那天的營收跟著改。資料庫還沒更新：請他晚點再試
  /// [pays]＝改成分開付的每一筆；[expectPays]＝畫面上現在分的那幾筆（ops 0368）
  Future<void> posChangePay(String orderId, String method,
      {required String? expect, List<PosPart> pays = const [], List<PosPart> expectPays = const []});
  /// 剛按的「收現」按錯了：回到還沒收錢，那天的營收也拿掉（ops 0364；2 分鐘內、自己收的，或老闆、店長）
  Future<void> posUndoPay(String orderId);

  /// 收一份（ops 0375）：一個人付的錢，可以一次付好幾張單（同一桌），也可以只付其中幾樣。
  /// [key] 這一份的代號：網路不確定時重送用同一個，不會收兩次
  Future<PosCollected> posCollect(String key, String method, List<PosShare> shares, {int? received});

  /// 退回剛收的那一份：按錯了、客人改用別的付。已經退過就什麼都不做
  Future<void> posCollectUndo(String key, List<String> orderIds);

  /// 清桌：內用的客人走了（還有單沒做好、沒收錢的會擋下來）
  Future<void> posTableClear(String tableId);

  /// 拍菜單（ops 0376）：讀出分類、品名、價格、大小杯。只讀不存；[image] 是照片的 data URL
  Future<PosMenuReading> readMenuPhoto(String storeId, String image);

  /// 對過的餐點一次加進菜單。只新增；同一類已經有同名的跳過，回加了幾樣、跳過哪幾樣
  Future<({int added, List<String> skipped})> importPosMenu(String storeId, List<PosMenuDraft> items);
  /// 取消（已付款＝退款，只有老闆、店長）。[expectPaid]＝打開視窗時是不是已收款（ops 0302：中間被收款就丟錯、不默默退款）。
  /// 回 true＝已經有人取消、退款過了，這次沒做事
  Future<bool> posCancelOrder(String orderId, String reason, {bool? expectPaid});
  /// 等接單的不接（ops 0371；可以一次好幾張）：別台剛接了、剛改過單、客人自己取消了的不動（[seen]＝打開時看到的那幾張，
  /// 帶每張的版本）。回真的不接的那幾張
  Future<List<String>> posRejectOrders(String storeId, List<PosOrder> seen, String reason);
  /// 退款（ops 0368；老闆、店長）：[items] 選幾樣幾份，null＝剩下的全部退（整張）。[from] null＝照原本付的方式退、cash＝拿現金退。
  /// [seenRefunded]＝畫面上看到已經退了多少：別台剛退過就不退；同一個 [requestId] 重送不會退兩次
  Future<PosRefundResult> posRefundOrder(String orderId,
      {List<PosRefundItem>? items, required String reason, String? from, required int seenRefunded, required String requestId});
  /// 改幾點來拿、稱呼、內用外帶、桌號（ops 0368）：收過錢的也可以，取餐號不變。[seen]＝打開時的樣子，別台改過就丟 [StaleWrite]
  Future<void> posOrderInfo(PosOrder seen, {DateTime? pickupAt, String? guestName, String? phoneTail, required String dine, String? tableId});
  /// 交班點錢（ops 0368）：[counted] 抽屜裡全部的現金（含找零金）；[take]＝點完收走，只留找零金。看不到營收的人只存、不回差多少
  Future<PosCashCounted> posCashCountAdd(String storeId, {required String requestId, required double counted, bool take = false, String? note});
  /// 那天交班點過幾次（看得到那天營收的人）；資料庫還沒 0368＝空的
  Future<List<PosCashCount>> posCashCounts(String storeId, DateTime day);
  Future<void> posCashCountVoid(String id);
  /// 打烊點現金：找零金、那天交班收走多少；null＝這家店沒有用點單，或資料庫還沒 0368（照舊自己扣找零金）
  Future<PosDrawerSetup?> posDrawerSetup(String storeId, DateTime day);
  /// 誰打折、誰退款、誰取消（ops 0368；老闆、店長）
  Future<PosDayEvents> posDayEvents(String storeId, DateTime day);
  /// 菜單照另一家店的（ops 0368；同一個老闆的店）：[apply] false＝只看會改什麼
  /// [expect]＝剛剛看到的 [PosMenuCopy.sig]；真的改（[apply]）一定要帶，中間有人改過菜單就不改
  Future<PosMenuCopy> posMenuCopy(String fromStoreId, String toStoreId, {bool apply = false, String? expect});
  /// 匯出用：收款那天或下單那天在 [from]～[to] 的單
  Future<List<PosOrder>> posOrdersBetween(String storeId, DateTime from, DateTime to);
  /// 當天收款彙總（老闆、店長、正職）
  Future<PosDaySummary> posDaySummary(String storeId, DateTime date);
  /// 銷售分析（ops 0285；老闆、店長、正職）：[from]～[to] 收到錢的單，餐點排行、選項排行、每小時幾張單
  Future<PosSalesReport> posSalesReport(String storeId, DateTime from, DateTime to);
  /// 換餐點照片（老闆、店長；ops 0285）：[bytes] 空的＝拿掉照片。先傳新的、換好再刪舊的；回新的路徑
  Future<String?> setPosItemImage(String storeId, String itemId, {Uint8List? bytes, String? contentType, String? oldPath});
  /// 桌子（客人掃桌上的 QR）
  Future<List<PosTable>> posTables(String storeId);
  /// 新增（[id] 空白）或修改桌子（老闆、店長）；QR 的代號資料庫產生、改不了
  /// 新增一張（[id] 是 null）；改的時候只送有給的欄位，別台剛停用、剛改名的不會被舊畫面蓋回去（GPT CR-POS-28）
  Future<void> savePosTable(String storeId, {String? id, String? name, int? sortOrder, bool? active});
}

extension RevenueDays on Repository {
  /// 那幾天的營收（含頭尾，新到舊），帶上每天從收銀機拿走的現金（付貨款、還代墊、放零用金）：短收溢收要跟修改畫面、總覽的合計同一個數字，
  /// 就要用這個（第三份報告 2026-12-30：同一天清單寫短收 78、修改畫面溢收 3,439）
  Future<List<RevenueEntry>> revenueDays(String storeId, DateTime from, DateTime to) async {
    final (rows, out) = await (revenueEntriesBetween(storeId, from, to), drawerCashDays(storeId, from, to)).wait;
    return [
      for (final e in rows)
        if (out[DateTime(e.bizDate.year, e.bizDate.month, e.bizDate.day)] case final o?) e.withDrawer(o) else e
    ];
  }
}

/// 登入系統查到這組密碼在別的網站外洩過（公版打開「外洩過的密碼不能用」之後；資安檢查 2026-12-22）
bool isLeakedPassword(String error) => error.contains('known to be weak') || error.contains('pwned');
const leakedPasswordText = '這組密碼在別的網站外洩過，別人猜得到，請換一組。';

/// 把資料庫的錯誤訊息轉成店員看得懂的話（資料庫守衛的訊息本來就是中文）
/// 新手待辦在資料庫記的那一份，和這家店記過營收幾天（最多數到 7，ops 0364）
typedef StartTodoRemote = ({Map<String, dynamic> state, int revenueDays});

/// 斷網、伺服器沒回應：瀏覽器給的是一句英文加網址，畫面上一律寫這句（老闆 2026-12-29）。
/// 不寫「再試一次」：有的提示是「進貨存好了，但發票沒存到：…」，照做會重複新增
const noNetworkText = '連不上，請檢查網路';

/// 登入憑證過期、又換不到新的（平常 lib/data/expired_login.dart 會自己換好再讀一次）
const expiredLoginText = '登入時間過了，請重新打開 App';

String friendlyError(Object e) {
  final s = e.toString();
  if (posNoNetwork(e) || s.startsWith('DeferredLoadException')) return noNetworkText; // 後面那個：晚一點才載入的畫面沒下載到（lib/later.dart）
  if (s.toLowerCase().contains('jwt expired')) return expiredLoginText;
  final m = RegExp(r'message: ([^,]+)').firstMatch(s);
  // 0113：資料庫擋下來的訊息前面有代碼（給 App 判斷用），顯示時拿掉
  final msg = (m?.group(1) ?? s).replaceFirst(RegExp(r'^(SHIFT_BLOCKED|SHIFT_CHANGED|SHIFT_CODE_USED|SHIFT_UNDO_CONFLICT|SIGNUP_[A-Z]+|BRANCH_[A-Z]+|RENAME_[A-Z]+|CLOSE_[A-Z]+|ACCOUNT_[A-Z]+|CATEGORY_[A-Z]+|BOOKING_ASSIST_STALE|GUEST_MAIL_[A-Z]+|STAFF_CANCEL|SHIFT_ASSIST_STALE|WISH_STALE|READONLY|TERMS_[A-Z]+|ONBOARD_[A-Z_]+|PL_TEMPLATE_[A-Z_]+|REVENUE_LINES?_[A-Z_]+|STORE_HOURS_[A-Z_]+|PAYABLE_[A-Z_]+|DRAWER_[A-Z_]+|POS_[A-Z_]+|MEMBER_[A-Z_]+|OWNER_[A-Z]+|STORE_KIND(?:_[A-Z]+)?|RESERVATION_RETIRED|INVITE_[A-Z_]+|[A-Z_]+_STALE|RESERVATION_CHANGED|COMMUNITY_[A-Z_]+|DAY_CUTOFF|MONTH_LOCK|CASH_SOURCE|ADVANCE_REPAID|ADVANCE|PETTY|INPUT_INVOICE)：'), '');
  // 鎖起來的月份（ops 0366）：資料庫各處寫法不一樣，換成同一句、說清楚去哪裡解鎖
  if (RegExp(r'^(?:該月|(\d{4})-(\d{2}) )已月結鎖帳').firstMatch(msg) case final m?) {
    return '${m.group(2) == null ? '這個月' : '${int.parse(m.group(2)!)} 月'}的帳已經鎖起來，不能改。要改請老闆到「帳務」解鎖。';
  }
  // 線上付款還沒開放：資料庫寫的「付款後馬上恢復」換成按得到的做法（ZG-01）
  if (!selfPayOpen && msg.contains('到「方案與付款」付款後馬上恢復')) {
    return msg.replaceFirst('到「方案與付款」付款後馬上恢復', '到「方案與付款」聯絡我們開通');
  }
  // 雲端程式還寫「AI 設定」：那一頁 2026-12-11 合進「AI」頁（老闆）
  if (msg.contains('「AI 設定」')) return msg.replaceAll('「AI 設定」', '「${AppConfig.selfSignup ? 'AI 營運長' : 'AI'} → App 用我的金鑰」');
  if (msg.contains('duplicate key') && msg.contains('client_request')) return '這筆已經送出過了，不會重複新增。';
  if (msg.contains('row-level security') || msg.startsWith('permission denied')) return '沒有權限執行這個動作。';
  if (msg.contains('function public.payroll_')) return '資料庫還沒更新到薪資版本，請等老闆核准上線。';
  if (msg.contains('daily_revenue_one_per_day')) return '這一天已經有營收紀錄了，請從列表點進去修改。';
  if (msg.contains('Invalid login credentials')) return '帳號或密碼錯誤。';
  if (msg.contains('vendor_slips_store_id_vendor_slip_no_key')) return '這個廠商已經有相同單號的單據了。';
  if (msg.contains('reservation_tables_store_name_')) return '已經有同樣桌號的桌了，換一個桌號。';
  if (msg.contains('Email not confirmed')) return '這個 Email 還沒確認，請先到信箱點確認連結。';
  if (msg.contains('User already registered') || msg.contains('already been registered')) return '這個 Email 已經有帳號了，請直接登入。';
  if (msg.contains('rate limit')) return '操作太頻繁，請稍後再試。';
  // 公版登入／註冊的機器人驗證（Supabase Auth 回 captcha protection／captcha verification…）
  if (msg.toLowerCase().contains('captcha')) return '機器人驗證沒有通過，請再試一次。';
  if (msg.contains('Signups not allowed') || msg.contains('signups are disabled')) return '目前沒有開放建立帳號，請聯絡老闆。';
  if (msg.contains('Password should be')) return '密碼太短，請至少 8 個字。';
  if (isLeakedPassword(s)) return leakedPasswordText;
  if (msg.contains('change_requests_title_check')) return '第一行請寫個簡短的標題。';
  if (msg.contains('staff_pay_rates_person_id_effective_from_key')) return '這個生效日已經有一筆薪資了，請直接點那一筆修改。';
  // ops 0169 損益設定：科目名稱重複、自動帶入指定兩次、自動帶入跟大項對不上
  if (msg.contains('pl_accounts_store_id_name_key')) return '這個科目名稱已經有了，請換一個名字。';
  if (msg.contains('pl_accounts_store_auto')) return '這種自動帶入已經指定給別的科目了，請先把那個科目改成「不自動帶入」。';
  if (msg.contains('pl_accounts_auto_category')) return '自動帶入跟大項對不上（人事每月金額放人事、房租每月金額放租金、刷卡手續費和進貨雜項放雜項）。';
  return msg.replaceAll('薪率', '薪資'); // 畫面上一律叫「薪資」（2026-11-15 老闆）；資料庫守衛的訊息還寫「薪率」（ops 0109、0110）
}
