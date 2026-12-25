import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/assistant.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/xiao_zhanggui.dart';
import 'store_doc_ask_screen.dart';

/// 總覽「有問題問小掌櫃」（收費前第 1 批，老闆 2026-12-17：標題列四個圖示沒字，新店找不到小掌櫃）。
/// 只有公版、只有新店前 7 天（照店的建立時間），而且只出現一天（第 5 批）；按「不用了」或問過就不再出現
/// （記在這支手機、每家店各自）。
/// 選卡片不選「標題列多一顆帶字的按鈕」：手機的標題列已經放了四個圖示，再加字會擠掉店名。
class SupportStartCard extends StatefulWidget {
  const SupportStartCard({super.key, required this.membership});
  final Membership membership;

  /// 總覽要不要放這張（公版、能用小掌櫃的人）
  static bool applies(Membership m) => AppConfig.selfSignup && canUseAssistant(m);

  @override
  State<SupportStartCard> createState() => _SupportStartCardState();
}

class _SupportStartCardState extends State<SupportStartCard> {
  bool _show = false;
  bool _loaded = false;

  String get _store => widget.membership.storeId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    _load();
  }

  Future<void> _load() async {
    try {
      final repo = AppScope.of(context).repo;
      final prefs = await SharedPreferences.getInstance();
      final today = zgNow().toIso8601String().substring(0, 10);
      if (!supportCardDue(
          hidden: prefs.getBool(supportCardHiddenKey(_store)) == true, firstDay: prefs.getString(supportCardDayKey(_store)), today: today)) {
        return;
      }
      final at = await repo.storeCreatedAt(_store);
      if (!mounted || !isNewStore(at)) return;
      setState(() => _show = true);
      await prefs.setString(supportCardDayKey(_store), today);
    } catch (_) {/* 讀不到就不放，不擋總覽 */}
  }

  Future<void> _hide() async {
    setState(() => _show = false);
    try {
      await (await SharedPreferences.getInstance()).setBool(supportCardHiddenKey(_store), true);
    } catch (_) {}
  }

  Future<void> _open() async {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => StoreDocAskScreen(membership: widget.membership, assistant: true, screen: '總覽')));
    if (mounted) await _hide(); // 問過就知道在哪裡了
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    final staff = supportHelpOnly(widget.membership);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SectionCard(
        key: const Key('support-start-card'),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const XiaoZhanggui(width: 56),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('有問題問小燈', style: TextStyle(fontSize: AppType.body, fontWeight: AppFont.heading)),
              const SizedBox(height: 4),
              Text(
                  staff
                      ? '可以問我怎麼查班表、寫交接。'
                      : posStoreOf(context)
                          ? '可以問我怎麼點單、打折、邀請員工。'
                          : '可以問我怎麼排班、記營收、邀請員工。',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 4, children: [
                FilledButton.icon(
                  key: const Key('support-start-open'),
                  onPressed: _open,
                  icon: const Icon(Icons.forum_outlined, size: 18),
                  label: const Text('問小燈'),
                ),
                TextButton(key: const Key('support-start-hide'), onPressed: _hide, child: const Text('不用了')),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}
