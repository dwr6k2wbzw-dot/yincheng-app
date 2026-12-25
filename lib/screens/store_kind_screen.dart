import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/onboarding.dart';
import '../data/repository.dart';
import '../data/revenue_lines.dart';
import '../data/shift_templates.dart';
import '../data/store_features.dart';
import '../data/store_owner.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'shift_template_picker.dart';

/// 改店的類型（公版，ops 0372；只有老闆，測試報告 A-17：開店時選錯就改不回來）。
/// 點另一種 → 先列出會跟著變的、照舊的 → 按下去才改。還有訂位、還有單沒做完的先處理完。
class StoreKindScreen extends StatefulWidget {
  const StoreKindScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<StoreKindScreen> createState() => _StoreKindScreenState();
}

class _StoreKindScreenState extends State<StoreKindScreen> {
  String get _store => widget.membership.storeId;
  late String _picked = StoreFeatures.ofStore(_store).storeKind ?? '';
  bool _busy = false;

  Future<void> _tap(String kind) async {
    final now = StoreFeatures.ofStore(_store).storeKind ?? '';
    if (_busy || kind == now) return;
    final state = AppScope.of(context), nav = Navigator.of(context);
    void stop() {
      if (mounted) {
        setState(() {
          _busy = false;
          _picked = now;
        });
      }
    }

    setState(() {
      _busy = true;
      _picked = kind;
    });
    final StoreKindPlan plan;
    try {
      plan = await state.repo.storeKindPlan(_store, kind);
    } catch (e) {
      stop();
      if (mounted) showMessage(context, friendlyError(e), error: true);
      return;
    }
    if (!mounted) return;
    final name = storeKindLabel(kind);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('改成「$name」？'),
        scrollable: true,
        content: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (plan.blocked != null)
            Text(plan.blocked!, key: const Key('kind-blocked'), style: TextStyle(color: AppColors.warn, height: 1.5))
          else
            for (final l in plan.lines) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(l, style: const TextStyle(height: 1.5))),
        ]),
        actions: plan.blocked != null
            ? [FilledButton(onPressed: () => Navigator.pop(c, false), child: const Text('知道了'))]
            : [
                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
                FilledButton(key: const Key('kind-confirm'), onPressed: () => Navigator.pop(c, true), child: Text('改成$name')),
              ],
      ),
    );
    if (ok != true) return stop();
    try {
      await state.repo.changeStoreKind(_store, plan);
      try {
        (await SharedPreferences.getInstance()).setString(storeKindPrefKey(_store), kind);
      } catch (_) {}
      // 店型、換日、下面那一格（訂位／點單）都跟著換；已經打開過的分頁重讀
      await state.reloadMembershipsKeep().then<void>((_) {}, onError: (_) {});
      await state.loadOrderMode();
      markSettingsChanged();
      markOverviewDataChanged();
      if (!mounted) return;
      showMessage(context, '改成「$name」了', top: true);
      nav.pop();
    } catch (e) {
      stop();
      if (!mounted) return;
      showMessage(context, friendlyError(e), error: true);
      if ('$e'.contains('STORE_KIND_STALE')) await _tap(kind); // 剛剛有人記了帳：把新的樣子再列一次
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(pageTitle('店的類型', widget.membership.storeName))),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
          Text('點另一種，會先列出跟著變的，看過再決定。', style: TextStyle(color: AppColors.muted, height: 1.5)),
          const SizedBox(height: 12),
          if (_busy) const LinearProgressIndicator(minHeight: 2) else const SizedBox(height: 2),
          const SizedBox(height: 10),
          ShiftTemplatePicker(selected: _picked, enabled: !_busy, onChanged: _tap),
          if (shiftTemplates.every((t) => t.kind != _picked))
            Text('這家店還沒選類型', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ]),
      );
}
