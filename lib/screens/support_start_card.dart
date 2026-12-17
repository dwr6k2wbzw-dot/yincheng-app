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
/// 只有公版、只有新店前 7 天（照店的建立時間）；按「不用了」就不再出現（記在這支手機、每家店各自）。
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
      if (prefs.getBool(supportCardHiddenKey(_store)) == true) return;
      final at = await repo.storeCreatedAt(_store);
      if (mounted && isNewStore(at)) setState(() => _show = true);
    } catch (_) {/* 讀不到就不放，不擋總覽 */}
  }

  Future<void> _hide() async {
    setState(() => _show = false);
    try {
      await (await SharedPreferences.getInstance()).setBool(supportCardHiddenKey(_store), true);
    } catch (_) {}
  }

  void _open() => Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => StoreDocAskScreen(membership: widget.membership, assistant: true, screen: '總覽')));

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
              const Text('有問題問小掌櫃', style: TextStyle(fontSize: AppType.body, fontWeight: AppFont.heading)),
              const SizedBox(height: 4),
              Text(
                  staff
                      ? 'App 哪裡不會用，直接問：去哪裡看班表、怎麼寫交接都可以。之後在右上角的對話圖示也找得到。'
                      : '剛開店不知道從哪裡開始？直接問：怎麼排班、怎麼記第一天的營收、怎麼邀員工。之後在右上角的對話圖示也找得到。',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 4, children: [
                FilledButton.icon(
                  key: const Key('support-start-open'),
                  onPressed: _open,
                  icon: const Icon(Icons.forum_outlined, size: 18),
                  label: const Text('問小掌櫃'),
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
