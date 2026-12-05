import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/start_actions.dart';
import 'attendance_setup_screen.dart';

export '../data/start_actions.dart';

/// 點了：分頁的事回到主畫面再切過去；打卡開「打卡開始使用」（新手待辦用，修改清單 #29）
Future<void> openStartAction(BuildContext context, Membership m, StartAction a) async {
  final state = AppScope.of(context);
  final nav = Navigator.of(context);
  if (a.tab != null) {
    // 開店設定可能是從店家資料、訂位頁打開的：一路關回主畫面，分頁才不會換在別的畫面後面（Codex 審查）
    nav.popUntil((r) => r.isFirst);
    state.actionRequest.value = a.open; // 登記營收、記進貨：切過去直接打開表單（第四批驗收 2026-12-03）
    state.tabRequest.value = a.tab;
    return;
  }
  await nav.push(MaterialPageRoute<void>(builder: (_) => AttendanceSetupScreen(membership: m)));
}
