// 菜單照另一家店的（ops 0368，測試報告 E-03）：開第二家店不用一樣一樣重打；漲價改一家，另一家照著改。
// 先看會加什麼、改什麼，按了才真的改。這家自己多的餐點、賣完、照片都不動。
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../data/repository.dart';
import '../theme.dart';
import 'common.dart';
import 'read_only.dart';

/// 有好幾家店：先問別家店是不是點單的（App 剛打開只知道現在這一家），問到了按鈕自己出現
void askPosMenuCopySources(BuildContext context, Membership m) {
  final state = AppScope.of(context);
  if (m.isManager && state.memberships.any((x) => x.storeId != m.storeId && x.isManager)) state.loadAllOrderModes().ignore();
}

/// 可以照哪幾家：自己也是老闆、店長，而且有用點單的其他店
List<Membership> posMenuCopySources(BuildContext context, Membership m) {
  if (!m.isManager) return const [];
  final state = AppScope.of(context);
  return [for (final x in state.memberships) if (x.storeId != m.storeId && x.isManager && state.isPosMode(x.storeId)) x];
}

/// 回 true＝菜單有變，要重讀（改好了，或看完之後別人改過）
Future<bool> copyPosMenu(BuildContext context, Membership m) async {
  if (storeReadOnly(context)) {
    showReadOnlyNotice(context);
    return false;
  }
  final stores = posMenuCopySources(context, m), repo = AppScope.of(context).repo;
  if (stores.isEmpty) return false;
  final from = stores.length == 1
      ? stores.first
      : await showModalBottomSheet<Membership>(
          context: context,
          useSafeArea: true,
          builder: (c) => SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: SheetTitle('照哪一家店的菜單？')),
              for (final s in stores) ListTile(key: Key('pos-copy-from-${s.storeId}'), title: Text(s.storeName), onTap: () => Navigator.pop(c, s)),
            ]),
          ),
        );
  if (from == null || !context.mounted) return false;
  try {
    final p = await repo.posMenuCopy(from.storeId, m.storeId);
    if (!context.mounted) return false;
    if (p.nothing) {
      showMessage(context, '跟「${from.storeName}」的菜單已經一樣了，不用改', top: true);
      return false;
    }
    if (await showDialog<bool>(context: context, builder: (_) => PosMenuCopyDialog(store: from.storeName, plan: p)) != true || !context.mounted) return false;
    final r = await repo.posMenuCopy(from.storeId, m.storeId, apply: true, expect: p.sig);
    markPosMenuChanged();
    if (context.mounted) {
      final did = [if (r.adds.isNotEmpty) '加了 ${r.adds.length} 樣', if (r.changes.isNotEmpty) '改了 ${r.changes.length} 樣'].join('、');
      showMessage(context, r.nothing ? '別人剛剛照過了，兩家的菜單已經一樣' : '菜單改好了：$did', top: true);
    }
    return true;
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return '$e'.contains('POS_STALE');
  }
}

/// 先看會改什麼
class PosMenuCopyDialog extends StatelessWidget {
  const PosMenuCopyDialog({super.key, required this.store, required this.plan});
  final String store;
  final PosMenuCopy plan;

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: AppColors.muted, height: 1.5);
    Widget part(String title, Iterable<String> rows) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontWeight: AppFont.heading)),
            const SizedBox(height: 4),
            for (final r in rows) Text(r, style: muted),
          ]),
        );
    return AlertDialog(
      scrollable: true,
      title: Text('照「$store」的菜單'),
      content: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (plan.adds.isNotEmpty) part('會加 ${plan.adds.length} 樣', [for (final a in plan.adds) '${a.name}　${ntd(a.price)}']),
        if (plan.changes.isNotEmpty)
          part('會改 ${plan.changes.length} 樣', [
            for (final c in plan.changes) c.from == c.to ? '${c.name}　大小或選項' : '${c.name}　${ntd(c.from)} → ${ntd(c.to)}'
          ]),
        Text(
            [
              if (plan.same > 0) '${plan.same} 樣本來就一樣。',
              if (plan.extra > 0) '這家自己多的 ${plan.extra} 樣不動。',
              if (plan.changes.isNotEmpty || plan.same > 0) '這家的照片、今天賣完的不動。',
              if (plan.adds.isNotEmpty) '新加的沒有照片，要另外放。',
            ].join(),
            style: muted),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
        FilledButton(key: const Key('pos-copy-go'), onPressed: () => Navigator.pop(context, true), child: const Text('照這樣改')),
      ],
    );
  }
}
