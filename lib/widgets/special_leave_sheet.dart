import 'package:flutter/material.dart';

import '../data/repository.dart';
import '../data/shift_off_rules.dart';
import '../theme.dart';
import 'common.dart';
import 'number_field.dart';

/// 填好到職日、匯入名冊之後：到職滿半年的正職，問這一年的特休已經用了幾天
/// （測試報告 2026-12-23 D-07，ops 0363）。[only]＝只問這幾個人。
/// 沒有人要問、資料庫還沒更新、沒有權限、讀不到：什麼都不做。回傳有沒有存進去
Future<bool> askSpecialLeave(BuildContext context, Repository repo, String storeId, {Set<String>? only}) async {
  List<SpecialLeaveHint>? all;
  try {
    all = await repo.specialLeaveHints(storeId);
  } catch (_) {
    return false; // 到職日已經存好了，這一步讀不到就算了（班表的月統計還會提醒）
  }
  final list = [
    for (final h in all ?? const <SpecialLeaveHint>[])
      if (only == null || only.contains(h.personId)) h
  ];
  if (list.isEmpty || !context.mounted) return false;
  return showSpecialLeaveSheet(context, repo, list);
}

/// 一次把還沒設定的人都列出來，每位一欄「已經用了幾天」；空白的先跳過
Future<bool> showSpecialLeaveSheet(BuildContext context, Repository repo, List<SpecialLeaveHint> list) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.card,
      builder: (_) => _SpecialLeaveSheet(repo: repo, list: list),
    ) ??
    false;

class _SpecialLeaveSheet extends StatefulWidget {
  const _SpecialLeaveSheet({required this.repo, required this.list});
  final Repository repo;
  final List<SpecialLeaveHint> list;
  @override
  State<_SpecialLeaveSheet> createState() => _SpecialLeaveSheetState();
}

class _SpecialLeaveSheetState extends State<_SpecialLeaveSheet> {
  // 班表上劃過的先帶進來；沒劃過的留空白，要自己填（不能猜成 0 天，會多給）
  late final _ctrl = {
    for (final h in widget.list) h.personId: TextEditingController(text: h.marked > 0 && h.marked <= h.days ? '${h.marked}' : ''),
  };
  late final _left = [...widget.list];
  final _errs = <String, String>{};
  bool _busy = false, _saved = false;

  @override
  void dispose() {
    for (final c in _ctrl.values) {
      c.dispose();
    }
    super.dispose();
  }

  double? _used(SpecialLeaveHint h) => specialLeaveUsed(_ctrl[h.personId]!.text, h.days).used;

  Future<void> _save() async {
    final errs = {
      for (final h in _left)
        if (specialLeaveUsed(_ctrl[h.personId]!.text, h.days).error case final e?) h.personId: e
    };
    setState(() {
      _errs
        ..clear()
        ..addAll(errs);
    });
    if (errs.isNotEmpty) return;
    setState(() => _busy = true);
    for (final h in [..._left]) {
      final used = _used(h);
      if (used == null) continue;
      try {
        await widget.repo.beginSpecialLeave(h.personId, used, days: h.days);
        _saved = true;
        _left.remove(h);
      } catch (e) {
        _errs[h.personId] = friendlyError(e);
      }
    }
    if (!mounted) return;
    if (_errs.isEmpty) {
      Navigator.pop(context, true);
    } else {
      setState(() => _busy = false); // 存好的已經拿掉，只剩沒存成功的
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_busy) Navigator.pop(context, _saved);
        },
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            SheetTitle(_left.length == 1 ? '${_left.first.name} 的特休已經用了幾天？' : '特休已經用了幾天？'),
            const SizedBox(height: 4),
            Text('這一年有幾天，照到職日算好了。填已經用掉的，剩幾天之後會自動算。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
            for (final h in _left) _person(h),
            const SizedBox(height: 12),
            Text(_left.length == 1 ? '不確定就先不設定，之後到「班表」下面的月統計再填。' : '不確定的先留空白，之後到「班表」下面的月統計再填。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 12),
            FilledButton(
              key: const Key('leave-begin-save'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: _busy || _left.every((h) => _ctrl[h.personId]!.text.trim().isEmpty) ? null : _save,
              child: _busy
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('儲存'),
            ),
            TextButton(
              key: const Key('leave-begin-skip'),
              onPressed: _busy ? null : () => Navigator.pop(context, _saved),
              child: const Text('先不設定'),
            ),
          ]),
        ),
      );

  Widget _person(SpecialLeaveHint h) {
    final used = _used(h);
    return Padding(
      key: Key('leave-begin-${h.personId}'),
      padding: const EdgeInsets.only(top: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_left.length > 1)
          Text(h.name, style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
        Text(h.yearText, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        const SizedBox(height: 6),
        NumberField(
          key: Key('leave-used-${h.personId}'),
          controller: _ctrl[h.personId],
          decimals: true,
          maxDigits: 3,
          grouping: false,
          enabled: !_busy,
          onChanged: (_) => setState(() => _errs.remove(h.personId)),
          decoration: InputDecoration(
            labelText: '已經用了',
            suffixText: '天',
            errorText: _errs[h.personId],
            errorMaxLines: 3,
            helperText: [
              if (h.marked > 0) '班表上劃了 ${h.marked} 天',
              if (used != null) '還剩 ${dayText(h.days - used)} 天',
            ].join('，'),
          ),
        ),
      ]),
    );
  }
}
