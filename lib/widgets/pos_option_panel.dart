// 點單畫面：正在點的那一樣下面的選項（老闆 2026-12-22，早餐店、飲料店最佳化）。
//   每一組一排、前面寫這一組是什麼（甜度、冰塊、加料…），不再全部混成一排。
//   每次都要問的（大小、甜度、冰塊）還沒選時，那一組的名字換成提醒色；飲料多一顆「跟上一杯一樣」，一下就把甜度冰塊帶過來。
//   手機（[compact]）：要問的各一排，放得下就平均分開、一眼看完不用滑；其他的（加料、杯子、備註）合成一排左右滑，菜單才不會被擠掉。
//   手機的「跟上一杯一樣」放在餐點名字那一格（畫面在 pos_screen），不多佔一排。
//   長按選項＝今天賣完／改回有貨（珍珠賣完了，每一杯都選不到）。
import 'package:flutter/material.dart';

import '../data/pos.dart';
import '../theme.dart';
import 'common.dart';
import 'slide_hint.dart';

class PosOptionPanel extends StatelessWidget {
  const PosOptionPanel({
    super.key,
    required this.index,
    required this.line,
    required this.groups,
    required this.onToggle,
    required this.onSoldOut,
    required this.onNote,
    this.same,
    this.onSame,
    this.compact = false,
  });

  /// 第幾行（按鈕的 key 用）
  final int index;
  final PosDraftLine line;
  final List<PosOptionGroup> groups;
  final void Function(PosOptionGroup g, PosOption o) onToggle;
  final void Function(PosOption o) onSoldOut;
  final VoidCallback onNote;

  /// 「跟上一杯一樣」要帶過來的字（半糖・少冰）；沒有就不出現
  final String? same;
  final VoidCallback? onSame;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final missing = {for (final g in unasked(line, groups)) g.id};
    return compact ? _compact(missing) : _wide(missing);
  }

  static String _text(PosOption o) => '${o.name}${optionPriceText(o.priceDelta)}${o.soldOut ? '（賣完）' : ''}';

  Widget _chip(PosOptionGroup g, PosOption o, {bool expand = false}) => GestureDetector(
        // 大小杯不單獨標賣完：今天不賣就長按餐點那一格，整樣標
        onLongPress: g.isSize ? null : () => onSoldOut(o),
        child: SelectChip(
          key: Key('pos-opt-$index-${o.id}'),
          large: true,
          expand: expand,
          label: Text(_text(o), maxLines: 1, softWrap: false),
          selected: line.optionIds.contains(o.id),
          onSelected: o.soldOut ? null : (_) => onToggle(g, o),
        ),
      );

  Widget get _note => SelectChip(
        key: Key('pos-note-$index'),
        large: true,
        avatar: const Icon(Icons.edit_note),
        label: Text((line.note ?? '').isEmpty ? '備註' : line.note!),
        selected: (line.note ?? '').isNotEmpty,
        onSelected: (_) => onNote(),
      );

  Widget _label(PosOptionGroup g, bool todo) => Semantics(
        label: todo ? '${g.name}，還沒選' : g.name,
        excludeSemantics: true,
        child: Text(g.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: AppType.small,
                height: 1.2,
                color: todo ? AppColors.warn : AppColors.muted,
                fontWeight: todo ? AppFont.heading : AppFont.label)),
      );

  Widget _sameButton() => OutlinedButton.icon(
        key: Key('pos-same-$index'),
        onPressed: onSame,
        icon: const Icon(Icons.replay, size: 18),
        label: Text('套用上一杯：$same', maxLines: 1, overflow: TextOverflow.ellipsis),
      );

  Widget _wide(Set<String> missing) {
    final live = [for (final g in groups) if (g.liveOptions.isNotEmpty) g];
    // 備註接在最後一組後面，不另外佔一排（最後一組是要問的就自己一排）
    final noteAt = live.isNotEmpty && !live.last.mustAsk ? live.last.id : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 2, 6, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (same != null) ...[_sameButton(), const SizedBox(height: 6)],
        for (final g in live)
          Padding(
            key: Key('pos-group-$index-${g.id}'),
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 40,
                child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Align(alignment: Alignment.centerLeft, child: _label(g, missing.contains(g.id)))),
              ),
              Expanded(
                child: g.mustAsk
                    ? _askRow(g, () => _wrap([for (final o in g.liveOptions) _chip(g, o)]))
                    : _wrap([for (final o in g.liveOptions) _chip(g, o), if (g.id == noteAt) _note]),
              ),
            ]),
          ),
        if (noteAt == null) Align(alignment: Alignment.centerLeft, child: _note),
      ]),
    );
  }

  Widget _wrap(List<Widget> children) => Wrap(spacing: 6, runSpacing: 6, children: children);

  Widget _slide(List<Widget> children, {Key? key}) => SizedBox(
        key: key,
        height: 48,
        child: SlideHint(
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
            children: [
              for (final w in children) Padding(padding: const EdgeInsets.only(right: 6), child: w),
            ],
          ),
        ),
      );

  /// 甜度、冰塊五、六個選項一排放得下就平均分（字多的寬一點），一眼看完；放不下才用 [fallback]（手機左右滑、平板換行）
  Widget _askRow(PosOptionGroup g, Widget Function() fallback) => LayoutBuilder(builder: (c, box) {
        final opts = g.liveOptions;
        final style = DefaultTextStyle.of(c).style.merge(const TextStyle(fontSize: AppType.body, fontWeight: AppFont.label));
        final widths = [
          for (final o in opts)
            () {
              final p = TextPainter(
                  text: TextSpan(text: _text(o), style: style),
                  textDirection: TextDirection.ltr,
                  textScaler: MediaQuery.textScalerOf(c),
                  maxLines: 1)
                ..layout();
              final w = p.width;
              p.dispose();
              return w + 12;
            }()
        ];
        final need = widths.fold<double>(0, (s, w) => s + w) + 4 * (opts.length - 1) + 8;
        if (need > box.maxWidth) return fallback();
        return SizedBox(
          height: compact ? 48 : 44,
          child: Padding(
            padding: compact ? const EdgeInsets.fromLTRB(2, 0, 6, 4) : EdgeInsets.zero,
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (i, o) in opts.indexed) ...[
                if (i > 0) const SizedBox(width: 4),
                Expanded(flex: widths[i].round(), child: _chip(g, o, expand: true)),
              ],
            ]),
          ),
        );
      });

  Widget _compact(Set<String> missing) {
    final ask = [for (final g in groups) if (g.mustAsk && g.liveOptions.isNotEmpty) g];
    final rest = [for (final g in groups) if (!g.mustAsk && g.liveOptions.isNotEmpty) g];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final g in ask)
        // 大小在餐點格上就選好了：手機上選過就收起來，要改點明細
        if (!g.isSize || missing.contains(g.id))
          Row(key: Key('pos-group-$index-${g.id}'), children: [
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: SizedBox(width: 34, child: _label(g, missing.contains(g.id))),
            ),
            Expanded(child: _askRow(g, () => _slide([for (final o in g.liveOptions) _chip(g, o)]))),
          ]),
      _slide([
        for (final (i, g) in rest.indexed) ...[
          if (i > 0) SizedBox(height: 44, child: VerticalDivider(width: 8, color: AppColors.line)),
          for (final o in g.liveOptions) _chip(g, o),
        ],
        _note,
      ], key: Key('pos-rest-$index')),
    ]);
  }
}
