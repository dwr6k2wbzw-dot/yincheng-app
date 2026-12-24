import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/month_lock.dart';
import '../theme.dart';

/// 營收、進貨、薪資頁：那個月鎖起來了，最上面寫一行（沒鎖、資料庫還沒更新就什麼都沒有）。
/// 要改請老闆到帳務解鎖；真的按下去存，資料庫也會擋。
class MonthLockBar extends StatefulWidget {
  const MonthLockBar({super.key, required this.storeId, required this.month});
  final String storeId;
  final DateTime month;
  @override
  State<MonthLockBar> createState() => _MonthLockBarState();
}

class _MonthLockBarState extends State<MonthLockBar> {
  Map<DateTime, MonthLock>? _locks;
  String? _loaded;

  @override
  void initState() {
    super.initState();
    monthLocksChanged.addListener(_load);
  }

  @override
  void dispose() {
    monthLocksChanged.removeListener(_load);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded != widget.storeId) _load();
  }

  @override
  void didUpdateWidget(covariant MonthLockBar old) {
    super.didUpdateWidget(old);
    if (_loaded != widget.storeId) _load();
  }

  Future<void> _load() async {
    final repo = AppScope.of(context).repo, store = widget.storeId;
    if (_loaded != store) _locks = repo.peekMonthLocks(store);
    _loaded = store;
    try {
      final r = await repo.monthLocks(store);
      if (mounted && store == widget.storeId) setState(() => _locks = r);
    } catch (_) {} // 讀不到就不寫：存的時候資料庫照樣會擋
  }

  @override
  Widget build(BuildContext context) {
    if (_locks?.containsKey(DateTime(widget.month.year, widget.month.month)) != true) return const SizedBox.shrink();
    return MonthLockStrip(monthLockedText(widget.month));
  }
}

/// 鎖頭＋一句話；[action]＝右邊的按鈕（帳務頁老闆的「解鎖」）
class MonthLockStrip extends StatelessWidget {
  const MonthLockStrip(this.text, {super.key, this.sub, this.action});
  final String text;
  final String? sub;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        child: Container(
          key: const Key('month-locked'),
          margin: const EdgeInsets.only(bottom: 12),
          padding: EdgeInsets.fromLTRB(14, action == null ? 12 : 4, action == null ? 14 : 4, action == null ? 12 : 4),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: AppColors.line),
          ),
          child: Row(children: [
            Icon(Icons.lock_outline, size: 18, color: AppColors.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(text, style: const TextStyle(fontSize: AppType.small, height: 1.45)),
                if ((sub ?? '').isNotEmpty) Text(sub!, style: TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.4)),
              ]),
            ),
            if (action != null) action!,
          ]),
        ),
      );
}
