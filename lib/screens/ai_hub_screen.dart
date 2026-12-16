import 'package:flutter/material.dart';

import '../config.dart';

import '../data/models.dart';
import 'ai_connect_screen.dart';
import 'store_ai_screen.dart';

/// 右上角 ⋯ →「AI」（老闆 2026-12-11：「AI 設定」「接到我的 AI」名字太像，合成一頁）。
/// - 在我的 Claude／ChatGPT 裡用：原本的「接到我的 AI」（老闆、店長）
/// - App 用我的金鑰：原本的「AI 設定」（只有老闆）
/// 店長只有第一塊，不顯示分頁。
/// 公版拿掉「App 用我的金鑰」（老闆 2026-12-16；拿掉時公版 0 家店存了自己的金鑰），老闆也只有第一塊；兩家店照舊兩個分頁
/// 公版右上角 ⋯ 叫「AI 營運長」（老闆 2026-12-15），頁面標題跟著；兩家店照舊叫「AI」
const aiHubTitle = AppConfig.selfSignup ? 'AI 營運長' : 'AI';

class AiHubScreen extends StatelessWidget {
  const AiHubScreen(
      {super.key, required this.membership, this.initialTab = 0, this.withKeyTab = !AppConfig.selfSignup});
  final Membership membership;

  /// 老闆有沒有「App 用我的金鑰」分頁（公版沒有；測試可以換）
  final bool withKeyTab;

  /// 0＝在我的 Claude／ChatGPT 裡用、1＝App 用我的金鑰
  final int initialTab;

  static const connectTab = '在我的 Claude／ChatGPT 裡用';
  static const keyTab = 'App 用我的金鑰';

  @override
  Widget build(BuildContext context) {
    final owner = membership.role == Role.owner;
    if (!owner || !withKeyTab) {
      return Scaffold(
        appBar: AppBar(title: const Text(aiHubTitle)),
        body: AiConnectScreen(membership: membership, embedded: true),
      );
    }
    return DefaultTabController(
      length: 2,
      initialIndex: initialTab.clamp(0, 1),
      child: Scaffold(
        appBar: AppBar(
          title: const Text(aiHubTitle),
          bottom: const TabBar(tabs: [
            Tab(key: Key('ai-tab-connect'), text: connectTab),
            Tab(key: Key('ai-tab-key'), text: keyTab),
          ]),
        ),
        body: TabBarView(children: [
          AiConnectScreen(membership: membership, embedded: true),
          StoreAiScreen(membership: membership, embedded: true),
        ]),
      ),
    );
  }
}
