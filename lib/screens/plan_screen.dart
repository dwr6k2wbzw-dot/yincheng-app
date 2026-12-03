import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/subscription.dart';
import '../services/open_external.dart';
import '../theme.dart';
import '../widgets/format.dart';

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
        _PriceCard(s: s),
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
  const _PriceCard({required this.s});
  final SubscriptionStatus s;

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
