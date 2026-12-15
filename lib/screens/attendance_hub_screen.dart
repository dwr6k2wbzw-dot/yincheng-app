import 'package:flutter/material.dart';

import '../data/models.dart';
import 'attendance_settings_screen.dart';
import 'attendance_setup_screen.dart';
import '../widgets/settings_path.dart';

/// 打卡（公版，修改清單 #42）：「打卡開始使用」「打卡設定」合成一頁，上面兩個分頁。
/// 開始使用＝一步一步把打卡設好；規則＝寬限時間、比對起算日、補登上限、店長看不看得到薪資（只有老闆能改）。
class AttendanceHubScreen extends StatelessWidget {
  const AttendanceHubScreen(
      {super.key, required this.membership, this.initialTab = 0});
  final Membership membership;

  /// 0＝開始使用、1＝規則
  final int initialTab;

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        initialIndex: initialTab.clamp(0, 1),
        child: Scaffold(
          appBar: AppBar(
            title: settingsTitle('打卡'),
            bottom: const TabBar(tabs: [Tab(text: '開始使用'), Tab(text: '規則')]),
          ),
          // 切分頁時另一頁重新讀：在一頁打開打卡，另一頁看到的就是新的
          body: TabBarView(children: [
            AttendanceSetupScreen(membership: membership, embedded: true),
            AttendanceSettingsScreen(membership: membership, embedded: true),
          ]),
        ),
      );
}
