import 'package:flutter/material.dart';

import '../data/models.dart';
import 'ai_connect_screen.dart';
import 'store_ai_screen.dart';

/// 右上角 ⋯ →「AI」（老闆 2026-12-11：「AI 設定」「接到我的 AI」名字太像，合成一頁）。
/// - 在我的 Claude／ChatGPT 裡用：原本的「接到我的 AI」（老闆、店長）
/// - App 用我的金鑰：原本的「AI 設定」（只有老闆）
/// 店長只有第一塊，不顯示分頁。
class AiHubScreen extends StatelessWidget {
  const AiHubScreen({super.key, required this.membership, this.initialTab = 0});
  final Membership membership;

  /// 0＝在我的 Claude／ChatGPT 裡用、1＝App 用我的金鑰
  final int initialTab;

  static const connectTab = '在我的 Claude／ChatGPT 裡用';
  static const keyTab = 'App 用我的金鑰';

  @override
  Widget build(BuildContext context) {
    final owner = membership.role == Role.owner;
    if (!owner) {
      return Scaffold(
        appBar: AppBar(title: const Text('AI')),
        body: AiConnectScreen(membership: membership, embedded: true),
      );
    }
    return DefaultTabController(
      length: 2,
      initialIndex: initialTab.clamp(0, 1),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('AI'),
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
