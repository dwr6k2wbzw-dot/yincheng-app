import 'package:flutter/material.dart' show IconData, Icons;
import 'package:shared_preferences/shared_preferences.dart';

import 'attendance_setup.dart';
import 'models.dart';
import 'onboarding.dart';
import 'revenue_lines.dart';
import 'start_actions.dart';

/// 新手待辦（修改清單 #29）：原本總覽「開始使用」、開店設定、打卡開始使用三份清單，合成一份。
/// 先問「最想先解決什麼」，照答案排順序；每一件可以略過、略過的可以放回來；收起來之後從 ⋯ 再打開。
/// 這裡只有不用連資料庫的部分，畫面在 lib/screens/start_todo.dart。
class StartTodo {
  const StartTodo(this.id, this.icon, this.title, this.desc,
      {required this.done, this.skipped = false, this.action, this.scheduleStep});
  final String id;
  final IconData icon;
  final String title;
  final String desc;
  final bool done;
  final bool skipped;
  final int? scheduleStep;

  /// 切到主畫面某個分頁的那幾件（營收、進貨、排班）；null＝開另一個畫面
  final StartAction? action;
}

/// 「最想先解決什麼」的選項：(代號, 按鈕上的字)
const startFocusChoices = [
  ('booking', '讓客人線上訂位'),
  ('money', '每天記帳、看成本'),
  ('schedule', '排班'),
  ('attendance', '打卡算工時'),
  // BIZ-1218 #18：咖啡廳、外帶為主的店，訂位那兩件先收起來（之後在「略過的」放回來）
  ('walkin', '現場、外帶為主，先不開訂位'),
  ('all', '都想先看看'),
];

/// 點單的店（ops 0278）：第一個選項換成點單；這種店本來就沒有訂位分頁，「先不開訂位」不列（驗收 2026-12-22）
List<(String, String)> startFocusChoicesFor({bool pos = false}) => [
      for (final c in startFocusChoices)
        if (!pos || c.$1 != 'walkin') c.$1 == 'booking' && pos ? ('booking', '櫃檯點單、收錢') : c,
    ];

/// 選「現場、外帶為主」時一起記成略過的（畫面選的當下寫進略過清單，之後可以一件一件放回來）
const walkinSkips = ['booking', 'page'];

/// 選了之後排到最前面的幾件（其餘照原本的順序）
const _focusFirst = {
  'booking': ['booking', 'page'],
  'money': ['revenue', 'purchases'],
  'schedule': ['members', 'schedule'],
  'attendance': ['members', 'attendance'],
  'walkin': ['revenue', 'purchases'],
};

/// 記過幾天營收就當成已經在用的店：總覽的卡片收成一條（測試報告 F-14）
const startEstablishedDays = 7;

/// 這支手機記的：選了什麼、略過哪幾件、總覽的卡片收起來了沒（ops 0364 起資料庫也有一份，見 start_state.dart）
String startFocusKey(String storeId) => 'start_focus_$storeId';
String startSkipKey(String storeId) => 'start_skip_$storeId';
String startHiddenKey(String storeId) => 'start_todo_hidden_$storeId';
String startShiftTimesKey(String storeId) => 'start_shift_times_$storeId';
String startFirstPlanKey(String storeId) => 'start_first_plan_$storeId';

/// 排班名單和 App 成員是兩件事。讀不到名單時保留檢查入口，不把邀請狀態當人數。
typedef StartScheduleProgress = ({bool? hasStaff, bool timesConfirmed, bool firstPlan});
const _scheduleSteps = ['roster', 'shiftTimes', 'schedule', 'firstPlan'];

/// 「設好排班人力」：建店時店型範本已經先放了人數（ops 0152），資料庫一開始就「有」，
/// 要老闆自己存過排班條件、套過範本或用 AI 改過才打勾（掌櫃全 10 情境重測 P2 #6-2）。跟其他幾件一樣記在這支手機
String startStaffingOkKey(String storeId) => 'start_staffing_ok_$storeId';
Future<void> markStaffingConfirmed(String storeId) async {
  try {
    await (await SharedPreferences.getInstance()).setBool(startStaffingOkKey(storeId), true);
  } catch (_) {}
}

/// 排好的整份清單（略過的也在裡面，畫面自己分開顯示）
List<StartTodo> buildStartTodos({
  required Membership m,
  required OnboardingStatus s,
  AttendanceSetupStatus? att,
  required bool revenue,
  required bool purchases,
  String? focus,
  String? storeKind,
  Set<String> skipped = const {},
  bool? staffingDone,
  StartScheduleProgress? scheduleProgress,
  // 點單的店（ops 0278）：有沒有菜單了；null＝不是點單的店（照舊是線上訂位那兩件）
  bool? posMenu,
  // 點單的店：客人掃碼點餐打開了沒
  bool posQr = false,
  // 每月固定支出填了沒（房租或任何一筆每月固定支出；掌櫃收費前該做：操作便利性 2）；null＝不列（不是老闆、讀不到）
  bool? fixedCosts,
}) {
  final acts = {for (final a in startActionsFor(m)) a.id: a};
  final plan = focus == 'schedule' && m.role == Role.owner && acts.containsKey('schedule') ? scheduleProgress : null;
  final attLeft = att == null
      ? null
      : AttendanceSetupStatus.required.length - att.requiredDone;
  final items = <StartTodo>[
    if (posMenu != null) ...[
      StartTodo('menu', Icons.restaurant_menu, '開始點單（3 步）', '選範本、改價錢、選收錢習慣；3 分鐘就能開始收錢', done: posMenu),
      StartTodo('qr', Icons.qr_code_2, '客人掃碼點餐', '打開掃碼點餐，印桌子 QR 或放外帶網址（不用也可以略過）', done: posQr),
    ] else ...[
      StartTodo(
          'booking', Icons.event_available_outlined, '設定線上訂位', '訂位網址、時段、每天收幾組',
          done: s.booking),
      StartTodo('page', Icons.photo_outlined, '訂位頁的樣子',
          s.booking
              ? '放 logo 或封面照、寫一段介紹${storeKind == 'bar' ? '、設每人低消' : ''}；沒有也可以先用店名'
              : '先設好線上訂位，再來弄訂位頁',
          done: s.pageReady),
    ],
    // BIZ-1218 #19：新增員工資料不算，有人用邀請碼加入 App 才打勾
    StartTodo('members', Icons.group_add_outlined, plan == null ? '邀請同事加入 App' : '邀請同事加入 App（選做）',
        plan == null ? '把邀請碼傳給同事，他加入就打勾；之後用自己的手機看班表、填休假' : '要讓同事用手機查看班表時再邀請',
        done: s.members),
    if (acts['revenue'] case final a?)
      StartTodo('revenue', a.icon, '記第一筆營收', a.desc, done: revenue, action: a),
    if (acts['purchases'] case final a?)
      StartTodo('purchases', a.icon, '記第一筆進貨', a.desc,
          done: purchases, action: a),
    if (fixedCosts != null)
      StartTodo('fixed', Icons.event_repeat_outlined, '填每月固定支出（2 分鐘）',
          '房租、水電、網路設一次，勞健保自動算；本月損益才完整',
          done: fixedCosts),
    if (plan != null) ...[
      StartTodo('roster', Icons.group_add_outlined, plan.hasStaff == null ? '確認排班人員' : '新增或匯入員工',
          '可以先排班，薪資和邀請稍後再處理', done: plan.hasStaff == true),
      StartTodo('shiftTimes', Icons.schedule, '確認班別與時段', '', done: plan.timesConfirmed),
      StartTodo('schedule', Icons.tune, '設定每天需要幾人', '', done: staffingDone ?? false),
      StartTodo('firstPlan', Icons.calendar_month_outlined, plan.firstPlan ? '第一張班表草稿' : '產生下月班表草稿',
          plan.firstPlan ? '到班表查看或繼續編輯' : '先檢查缺班，公布後同事才看得到',
          done: plan.firstPlan, action: plan.firstPlan ? acts['schedule'] : null),
    ] else if (acts['schedule'] case final a?)
      StartTodo('schedule', a.icon, '設好排班人力', '每天要幾個人，之後按自動排班',
          done: staffingDone ?? s.staffing, action: a),
    if (acts.containsKey('attendance'))
      StartTodo(
          'attendance',
          Icons.fingerprint,
          '打卡',
          attLeft == null || attLeft == AttendanceSetupStatus.required.length
              ? '放一台平板，員工用自己的密碼打卡'
              : (attLeft == 0
                  ? '設好了'
                  : '還差 $attLeft 步（共 ${AttendanceSetupStatus.required.length} 步）'),
          done: att?.ready ?? false),
  ];
  // 早餐店、小吃店、飲料店（店型 other、drink）：線上訂位一律放最後，除非自己選了「讓客人線上訂位」；
  // 沒選或選「都想先看看」先記營收、進貨（GPT 驗收 2026-12-16：外帶店先看到訂位很怪）
  // 選了別的事先做（記帳、排班、打卡、現場為主）：訂位那兩件也放最後（BIZ-1218 #18：選記帳，下一步又是兩件訂位）
  final breakfast = (isPosKind(storeKind) && focus != 'booking') ||
      (posMenu == null && focus != null && focus != 'booking' && focus != 'all');
  // 點單的店：菜單一定先建（沒有菜單點不了單），選了「櫃檯點單、收錢」也是菜單先
  final first = plan != null
      ? _scheduleSteps
      : posMenu != null
      ? ['menu', ...?_focusFirst[focus == 'booking' ? 'money' : focus], if (focus == null || focus == 'all') ...['revenue', 'purchases']]
      : _focusFirst[focus] ?? (breakfast ? const ['revenue', 'purchases'] : const <String>[]);
  int rank(StartTodo t) {
    final i = first.indexOf(t.id);
    if (i >= 0) return i;
    return breakfast && (t.id == 'booking' || t.id == 'page' || t.id == 'qr') ? first.length + 1 : first.length;
  }

  final order = {for (final (i, t) in items.indexed) t.id: i};
  items.sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    return r != 0 ? r : order[a.id]!.compareTo(order[b.id]!);
  });
  return [
    for (final t in items)
      StartTodo(t.id, t.icon, t.title, t.desc,
          done: t.done,
          skipped: skipped.contains(t.id) && !t.done,
          scheduleStep: plan != null && _scheduleSteps.contains(t.id) ? _scheduleSteps.indexOf(t.id) + 1 : null,
          action: t.action),
  ];
}

/// 進度：做完幾件／要做幾件（略過的不算）
(int, int) startTodoProgress(List<StartTodo> list) {
  final active = list.where((t) => !t.skipped);
  return (active.where((t) => t.done).length, active.length);
}

/// 還沒做、也沒略過的（照順序）
List<StartTodo> startTodoOpen(List<StartTodo> list) => [
      for (final t in list)
        if (!t.done && !t.skipped) t
    ];
