import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/subscription.dart';
import '../services/open_external.dart';
import '../theme.dart';
import '../widgets/format.dart';
import 'add_branch_screen.dart';
import 'export_center_screen.dart';

/// 方案與付款（公版，ops 0188；只有老闆）：目前的狀態、每月費用怎麼算、條款。
/// 付款（綠界信用卡定期定額）下一批才接，先講清楚什麼時候會開放。
class PlanScreen extends StatefulWidget {
  const PlanScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppScope.of(context).loadSubscription(); // 進來時重讀一次（試用天數會變）
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context).sub;
    return Scaffold(
      appBar: AppBar(title: Text(pageTitle('方案與付款', widget.membership.storeName))),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        _StatusCard(s: s),
        const SizedBox(height: 16),
        _PriceCard(s: s, membership: widget.membership),
        const SizedBox(height: 16),
        // 訂閱管理（交辦任務 BILLING-01，2026-12-04）：第一次扣款、之後每月多少、怎麼取消、到期後能做什麼、匯出
        _ManageCard(s: s, membership: widget.membership),
        const SizedBox(height: 16),
        const _AiQuotaCard(),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('付款方式', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
              const SizedBox(height: 8),
              Text('信用卡每月自動扣款（綠界代收），每次扣款後開立電子發票。付款功能準備中，試用結束前會在這裡開放。',
                  style: TextStyle(color: AppColors.muted, height: 1.5)),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (final (title, url) in termsLinks)
              ListTile(
                title: Text(title),
                trailing: const Icon(Icons.open_in_new, size: 20),
                minTileHeight: 52,
                onTap: () => openExternal(termsUrl(url)),
              ),
          ]),
        ),
      ]),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.s});
  final SubscriptionStatus s;

  @override
  Widget build(BuildContext context) {
    final (String title, String body, Color color) = switch ((s.status, s.access)) {
      (_, 'suspended') => ('帳號已停用', '資料都還在，只能看、不能新增或修改。付款後馬上恢復。', AppColors.bad),
      ('trial', 'readonly') => ('試用已經結束', '資料都還在，現在只能看、不能新增或修改。付款後馬上恢復。', AppColors.warn),
      ('trial', _) => (
          '免費試用中',
          '${(s.daysLeft ?? 0) <= 0 ? '今天是最後一天' : '還剩 ${s.daysLeft} 天'}'
              '${s.trialEndsAt == null ? '' : '（到 ${dateText(s.trialEndsAt!)}）'}。試用期間所有功能都能用。',
          AppColors.primary
        ),
      ('active', _) => ('使用中', '每月自動扣款。', AppColors.good),
      ('past_due', 'readonly') => ('扣款沒有成功', '超過 7 天沒付款，現在只能看。更新付款方式後馬上恢復。', AppColors.bad),
      ('past_due', _) => ('扣款沒有成功', '請在 7 天內更新付款方式，之後會變成只能看。', AppColors.warn),
      ('cancelled', _) => ('方案已取消', '資料還在，只能看。重新付款就恢復。', AppColors.muted),
      _ => ('照常使用', '', AppColors.good),
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(width: 10, height: 10, margin: const EdgeInsets.only(top: 8, right: 12),
              decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
              if (body.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(body, style: TextStyle(color: AppColors.muted, height: 1.5)),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}

class _PriceCard extends StatelessWidget {
  const _PriceCard({required this.s, required this.membership});
  final SubscriptionStatus s;
  final Membership membership;

  @override
  Widget build(BuildContext context) {
    final first = s.priceFirst ?? 990, extra = s.priceExtra ?? 690;
    final formula = subscriptionFormula(s);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('每月費用', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 12),
          _row('第一家店', '${ntd(first)}／月'),
          _row('每多一家分店', '${ntd(extra)}／月'),
          if (formula != null) ...[
            const Divider(height: 24),
            _row('你有 ${s.storeCount} 家店', formula, strong: true),
          ],
          const SizedBox(height: 8),
          Text('都已含營業稅；所有功能都包含在內。自己接的 AI、LINE 官方帳號，費用直接付給那家公司。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
          // 新增分店（ops 0189，#48）：只能看的時候不能加
          if (s.access == 'full') ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => AddBranchScreen(membership: membership))),
              icon: const Icon(Icons.add_business_outlined, size: 18),
              label: Text('新增分店（每月 +${ntd(extra)}）'),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _row(String k, String v, {bool strong = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(child: Text(k)),
          Text(v, style: TextStyle(fontWeight: strong ? AppFont.heading : AppFont.label,
              fontSize: strong ? AppType.title : AppType.body)),
        ]),
      );
}

/// 一列「名稱：內容」（訂閱管理、AI 次數）
class _KV extends StatelessWidget {
  const _KV(this.k, this.v);
  final String k, v;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 96, child: Text(k, style: TextStyle(color: AppColors.muted))),
          Expanded(child: Text(v, style: const TextStyle(height: 1.45))),
        ]),
      );
}

class _ManageCard extends StatelessWidget {
  const _ManageCard({required this.s, required this.membership});
  final SubscriptionStatus s;
  final Membership membership;

  @override
  Widget build(BuildContext context) {
    final monthly = s.monthlyTotal ?? s.priceFirst ?? 990;
    final first = switch (s.status) {
      'trial' when s.trialEndsAt != null => '${dateText(s.trialEndsAt!)}（試用結束那天）。付款功能開放後綁好信用卡才會扣，沒綁不會扣',
      'active' => '已經開始，每月自動扣款',
      _ => '付款功能開放後，綁好信用卡那天',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('訂閱管理', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 8),
          _KV('第一次扣款', first),
          _KV('之後每月', '${ntd(monthly)}（含稅），每次扣款後開電子發票'),
          _KV('取消', s.status == 'trial' ? '試用期間不用取消，沒綁信用卡就不會扣款' : '付款功能開放後，在這一頁隨時取消；已付的那個月用到月底'),
          const _KV('到期沒付款', '資料都留著；只能看、不能新增或修改，照樣可以匯出。付款後馬上恢復'),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => ExportCenterScreen(membership: membership))),
            icon: const Icon(Icons.download_outlined),
            label: const Text('匯出資料'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
          ),
        ]),
      ),
    );
  }
}

/// 內建 AI 每天的次數（試用報告 2026-12-04：只寫在 AI 設定裡，方案頁沒講，怕店家以為沒有上限）
class _AiQuotaCard extends StatelessWidget {
  const _AiQuotaCard();
  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('內建 AI 的次數', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
            const SizedBox(height: 4),
            Text('包含在月費裡，每家店每天（預設）：', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 4),
            const _KV('AI 助理', '60 次'),
            const _KV('拍單據辨識', '80 張'),
            const _KV('文件庫', '讀重點 40 份、問答 150 次'),
            const _KV('班表照片', '10 次'),
            const _KV('用講的改設定', '訂位 30 次、排班 30 次'),
            const SizedBox(height: 4),
            Text('用完隔天恢復。在「AI 設定」接自己的 AI 就不受這個限制，費用直接付給那家公司。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
          ]),
        ),
      );
}
