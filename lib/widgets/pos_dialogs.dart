// 點單用的小視窗（老闆 2026-12-22，早餐店、飲料店最佳化）：打份數、一樣的備註、折扣、老樣子的名字。
import 'package:flutter/material.dart';

import '../data/pos.dart';
import '../data/pos_park.dart';
import '../services/clock.dart';
import '../theme.dart';
import 'common.dart';
import 'number_field.dart';

/// 直接打份數（公司訂 20 杯不用按 20 下）；null＝不改
Future<int?> askPosQty(BuildContext context, String name, int now) {
  final ctl = TextEditingController(text: '$now');
  String? err;
  return showDialog<int>(
    context: context,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      void ok() {
        final n = int.tryParse(ctl.text.trim());
        if (n == null || n < 1 || n > 99) return set(() => err = '請填 1～99');
        Navigator.pop(c, n);
      }

      return AlertDialog(
        title: Text('$name 幾份？'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          NumberField(
            key: const Key('pos-qty-input'),
            controller: ctl,
            autofocus: true,
            grouping: false,
            maxDigits: 2,
            tooLong: '一樣最多 99 份',
            decoration: InputDecoration(errorText: err),
            onChanged: (_) => set(() => err = null),
            onSubmitted: (_) => ok(),
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final n in const [2, 3, 5, 10, 20])
              SelectChip(
                  key: Key('pos-qty-$n'), large: true, label: Text('$n'), selected: false, onSelected: (_) => Navigator.pop(c, n)),
          ]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(key: const Key('pos-qty-ok'), onPressed: ok, child: const Text('好')),
        ],
      );
    }),
  );
}

/// 這一樣的備註、老樣子的名字這種一行字；null＝不改，空字串＝清掉（[required] 時不能空）
Future<String?> askPosText(BuildContext context,
    {required String title, String? hint, String? help, String initial = '', int max = 60, bool required = false, String ok = '好'}) {
  final ctl = TextEditingController(text: initial);
  String? err;
  return showDialog<String>(
    context: context,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      void go() {
        final v = ctl.text.trim();
        if (required && v.isEmpty) return set(() => err = '請填名字');
        Navigator.pop(c, v);
      }

      return AlertDialog(
        title: Text(title),
        content: TextField(
          key: const Key('pos-text-input'),
          controller: ctl,
          autofocus: true,
          maxLength: max,
          decoration: InputDecoration(hintText: hint, helperText: help, helperMaxLines: 2, errorText: err),
          onChanged: (_) => err == null ? null : set(() => err = null),
          onSubmitted: (_) => go(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(key: const Key('pos-text-ok'), onPressed: go, child: Text(ok)),
        ],
      );
    }),
  );
}

/// 收銀機平常放多少找零金；null＝不改，空白＝0
Future<int?> askPosFloat(BuildContext context, int now) {
  final ctl = TextEditingController(text: now == 0 ? '' : '$now');
  return showDialog<int>(
    context: context,
    builder: (c) {
      void ok() => Navigator.pop(c, int.tryParse(ctl.text.replaceAll(',', '').trim()) ?? 0);
      return AlertDialog(
        title: const Text('找零金'),
        content: NumberField(
          key: const Key('pos-float-input'),
          controller: ctl,
          autofocus: true,
          maxDigits: 6,
          decoration: const InputDecoration(prefixText: '\$ ', hintText: '例如 3,000'),
          onSubmitted: (_) => ok(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(key: const Key('pos-float-ok'), onPressed: ok, child: const Text('儲存')),
        ],
      );
    },
  );
}

/// 菜單沒有的東西（ops 0368，測試報告 E-29）：直接打名稱、多少錢、幾份；null＝不加
Future<PosDraftLine?> askPosCustom(BuildContext context) {
  final name = TextEditingController(), price = TextEditingController(), qty = TextEditingController(text: '1');
  String? nameErr, priceErr;
  return showDialog<PosDraftLine>(
    context: context,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      void go() {
        final n = name.text.trim(), p = int.tryParse(price.text.trim()) ?? 0, q = int.tryParse(qty.text.trim()) ?? 1;
        if (n.isEmpty || p < 1) {
          return set(() {
            nameErr = n.isEmpty ? '請填名稱' : null;
            priceErr = p < 1 ? '請填多少錢' : null;
          });
        }
        Navigator.pop(c, PosDraftLine.custom(name: n, unitPrice: p, qty: q.clamp(1, 99)));
      }

      return AlertDialog(
        scrollable: true,
        title: const Text('菜單沒有的'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            key: const Key('pos-custom-name'),
            controller: name,
            autofocus: true,
            maxLength: 30,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(labelText: '名稱', hintText: '例如 外送費、加購醬料', errorText: nameErr, counterText: ''),
            onChanged: (_) => nameErr == null ? null : set(() => nameErr = null),
          ),
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              flex: 3,
              child: NumberField(
                key: const Key('pos-custom-price'),
                controller: price,
                grouping: false,
                maxDigits: 5,
                decoration: InputDecoration(labelText: '一份多少錢', prefixText: '\$ ', errorText: priceErr),
                onChanged: (_) => priceErr == null ? null : set(() => priceErr = null),
                onSubmitted: (_) => go(),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: NumberField(
                key: const Key('pos-custom-qty'),
                controller: qty,
                grouping: false,
                maxDigits: 2,
                decoration: const InputDecoration(labelText: '幾份'),
                onSubmitted: (_) => go(),
              ),
            ),
          ]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(key: const Key('pos-custom-ok'), onPressed: go, child: const Text('加進來')),
        ],
      );
    }),
  );
}

/// 先放著的單：選一張拿回來，或整張不要了
typedef PosParkedPick = ({PosParked parked, bool drop});
Future<PosParkedPick?> showPosParkedSheet(BuildContext context, List<PosParked> list, {bool swap = false}) => showModalBottomSheet<PosParkedPick>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 8, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          const SheetTitle('先放著的單'),
          Text(swap ? '選一張拿回來，現在點到一半的會換過去放著。' : '選一張拿回來繼續點。只有這台看得到。', style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 6),
          for (final (i, p) in list.indexed)
            Row(children: [
              Expanded(
                child: InkWell(
                  key: Key('pos-parked-$i'),
                  onTap: () => Navigator.pop(c, (parked: p, drop: false)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(p.title, style: const TextStyle(fontWeight: AppFont.heading)),
                          Text('${posWhenText(p.at)}・${[for (final l in p.lines) l.qty > 1 ? '${l.name} ×${l.qty}' : l.name].join('、')}',
                              maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                        ]),
                      ),
                      const SizedBox(width: 8),
                      Text(ntd(p.total), style: const TextStyle(fontWeight: AppFont.figure, fontFeatures: tabular)),
                    ]),
                  ),
                ),
              ),
              IconButton(key: Key('pos-parked-drop-$i'), tooltip: '不要了', onPressed: () => Navigator.pop(c, (parked: p, drop: true)), icon: const Icon(Icons.delete_outline)),
            ]),
        ]),
      ),
    );

/// 客人的點餐頁會寫出來的原因（ops 0364 pos_order_view 同一份）；其他的只寫「店家取消了」
const posToldReasons = ['賣完了', '要打烊了', '重複點單'];

/// 等接單的不接（測試報告 E-19）：按一下原因就好，不用再確認；回原因，null＝沒有要不接
Future<String?> askPosReject(BuildContext context, List<PosOrder> list) => showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(c).bottom),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SheetTitle(list.length == 1 ? '第 ${list.first.number} 號不接' : '等接單的 ${list.length} 張都不接'),
          if (list.length == 1)
            Text('${list.first.whoText}・${[for (final l in list.first.lines) l.qty > 1 ? '${l.name} ×${l.qty}' : l.name].join('、')}・${ntd(list.first.total)}',
                style: TextStyle(color: AppColors.muted))
          else
            Text('第 ${[for (final o in list.take(12)) o.number].join('、')}${list.length > 12 ? '…' : ''} 號。只會動還在等接單的。',
                style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 10),
          const Text('為什麼不接？按一下就好', style: TextStyle(fontWeight: AppFont.heading)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final r in const [...posToldReasons, '亂點的'])
              SelectChip(key: Key('pos-reject-$r'), large: true, label: Text(r), selected: false, onSelected: (_) => Navigator.pop(c, r)),
            SelectChip(
                key: const Key('pos-reject-other'),
                large: true,
                label: const Text('其他原因'),
                selected: false,
                onSelected: (_) async {
                  final t = await askPosText(c, title: '為什麼不接？', required: true, ok: '不接');
                  if (t != null && c.mounted) Navigator.pop(c, t);
                }),
          ]),
          const SizedBox(height: 10),
          Text('賣完了、要打烊了、重複點單會寫在客人的點餐頁上，其他的只寫「店家取消了」。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.4)),
        ]),
      ),
    );

/// 選好幾點之後，哪一天來拿（測試報告 E-21：原本只有今天、過了的自動當明天，後天的單記不進來）。
/// 7 天內的都列出來，按一下就換；那天那個時間已經過了的不能按
class PosPickupDays extends StatelessWidget {
  const PosPickupDays({super.key, required this.value, required this.onChanged, this.now});
  final DateTime value;
  final ValueChanged<DateTime> onChanged;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final n = now ?? DateTime.now(), t = toTaipei(value);
    final at = calendarDaysBetween(toTaipei(n), t);
    return Wrap(spacing: 6, runSpacing: 6, children: [
      for (var i = 0; i < posPickupDays; i++)
        if (posPickupOn(n, i, t.hour, t.minute) case final d)
          SelectChip(
            key: Key('pos-pickup-day-$i'),
            label: Text(posPickupDayText(n, i)),
            selected: i == at,
            onSelected: posPickupPast(n, d) ? null : (_) => onChanged(d),
          ),
    ]);
  }
}

/// 折扣那一排：常用的幾種一下就選好，其他的自己打。再按一次選著的＝不打折
class PosDiscountRow extends StatelessWidget {
  const PosDiscountRow({super.key, required this.value, required this.sum, required this.onChanged});
  final PosDiscount? value;

  /// 折扣前多少錢：折得比它多就擋下
  final int sum;
  final ValueChanged<PosDiscount?> onChanged;

  @override
  Widget build(BuildContext context) {
    final custom = value != null && !posQuickDiscounts.contains(value);
    return Wrap(spacing: 6, runSpacing: 6, children: [
      for (final d in posQuickDiscounts)
        SelectChip(
          key: Key('pos-disc-${d.isPct ? 'pct' : 'off'}-${d.value}'),
          large: true,
          label: Text(d.label),
          selected: value == d,
          onSelected: value != d && d.tooMuchFor(sum) ? null : (_) => onChanged(value == d ? null : d),
        ),
      SelectChip(
        key: const Key('pos-disc-custom'),
        large: true,
        label: Text(custom ? value!.label : '自己打'),
        selected: custom,
        onSelected: (_) async {
          final d = await askPosDiscount(context, custom ? value : null, sum: sum);
          if (d != null) onChanged(d);
        },
      ),
      if (value != null)
        TextButton(key: const Key('pos-disc-clear'), onPressed: () => onChanged(null), child: const Text('不打折')),
    ]);
  }
}

/// 自己打折扣：折多少元，或打幾折（打 9＝9 折、85＝85 折）。[sum]＝折扣前多少錢，折得比它多不收
Future<PosDiscount?> askPosDiscount(BuildContext context, PosDiscount? now, {required int sum}) {
  var pct = now?.isPct ?? false;
  final ctl = TextEditingController(text: now == null ? '' : (now.isPct ? '${100 - now.value}' : '${now.value}'));
  String? err;
  return showDialog<PosDiscount>(
    context: context,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      void ok() {
        final n = int.tryParse(ctl.text.trim());
        if (pct) {
          // 9 和 90 都是 9 折、85 是 85 折
          final left = n == null ? null : (n < 10 ? n * 10 : n);
          if (left == null || left < 1 || left > 99) return set(() => err = '打 9 折填 9，85 折填 85');
          return Navigator.pop(c, PosDiscount.pct(100 - left));
        }
        if (n == null || n < 1 || n > 99999) return set(() => err = '請填要折多少元');
        final d = PosDiscount.off(n);
        if (d.tooMuchFor(sum)) return set(() => err = posDiscountLimitText(sum));
        Navigator.pop(c, d);
      }

      return AlertDialog(
        title: const Text('折扣'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('折多少元')),
              ButtonSegment(value: true, label: Text('打幾折')),
            ],
            selected: {pct},
            showSelectedIcon: false,
            onSelectionChanged: (v) => set(() {
              pct = v.first;
              err = null;
              ctl.clear();
            }),
          ),
          const SizedBox(height: 12),
          NumberField(
            key: const Key('pos-disc-input'),
            controller: ctl,
            autofocus: true,
            grouping: false,
            maxDigits: pct ? 2 : 5,
            decoration: InputDecoration(
                prefixText: pct ? null : '\$', suffixText: pct ? '折' : null, errorText: err, errorMaxLines: 2, helperText: pct ? '9 折填 9，85 折填 85' : ' '),
            onChanged: (_) => set(() => err = null),
            onSubmitted: (_) => ok(),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(key: const Key('pos-disc-ok'), onPressed: ok, child: const Text('好')),
        ],
      );
    }),
  );
}

/// 「這台只看」：選這台平板要看哪幾類。null＝不改；空的＝全部
Future<Set<String>?> askPosStation(BuildContext context, List<PosCategory> cats, Set<String> now) {
  final picked = {...now.where((id) => cats.any((c) => c.id == id))};
  return showDialog<Set<String>>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: const Text('這台只看哪幾類？'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('兩個地方各放一台平板時用，例如煎台、飲料。做好的點一下，別台也看得到。', style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            SelectChip(
                key: const Key('pos-station-all'),
                large: true,
                label: const Text('全部'),
                selected: picked.isEmpty,
                onSelected: (_) => set(picked.clear)),
            for (final x in cats)
              SelectChip(
                key: Key('pos-station-${x.id}'),
                large: true,
                label: Text(x.name),
                selected: picked.contains(x.id),
                onSelected: (_) => set(() => picked.contains(x.id) ? picked.remove(x.id) : picked.add(x.id)),
              ),
          ]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(
              key: const Key('pos-station-ok'),
              // 每一類都選了＝全部
              onPressed: () => Navigator.pop(c, picked.length == cats.length ? <String>{} : picked),
              child: const Text('好')),
        ],
      ),
    ),
  );
}
