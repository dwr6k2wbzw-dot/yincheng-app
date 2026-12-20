part of 'vendor_check_screen.dart';

// 保留角分，不能把一分的差額四捨五入成「金額相同」。
String _cash(int cents) => ntdExact(cents / 100);
String _slipNo(String? value) => value == null || value.trim().isEmpty ? '無單號' : value;
String _monthName(DateTime month) => '${month.year} 年 ${month.month} 月';

const _heading = TextStyle(fontWeight: AppFont.heading, fontSize: AppType.title);
const _digits = TextStyle(fontFeatures: tabular, fontWeight: AppFont.heading);
const _gap = SizedBox(height: 12);

Widget _hint(String text, {Color? color}) =>
    Text(text, style: TextStyle(color: color ?? AppColors.muted, fontSize: AppType.small, height: 1.45));

Widget _tag(String text, Color color, {IconData? icon}) => DecoratedBox(
      decoration: BoxDecoration(color: color.withValues(alpha: .11), borderRadius: BorderRadius.circular(AppRadius.sm)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 15, color: color), const SizedBox(width: 5)],
          Flexible(child: Text(text, style: TextStyle(color: color, fontSize: AppType.small, fontWeight: AppFont.heading))),
        ]),
      ),
    );

Widget _amount(int cents, {Color? color, double size = AppType.heading}) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(_cash(cents), maxLines: 1,
          style: _digits.copyWith(fontSize: size, color: color, height: 1.22, letterSpacing: -.4)),
    );

Widget _pair(String label, String value, {Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Flexible(flex: 4, child: SizedBox(width: double.infinity, child: _hint(label))),
        const SizedBox(width: 8),
        Expanded(flex: 6, child: Text(value, textAlign: TextAlign.end, style: _digits.copyWith(color: color))),
      ]),
    );

Widget _totals(String leftLabel, int left, String rightLabel, int? right) {
  Widget side(String label, int? value) => Expanded(
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _hint(label),
      const SizedBox(height: 4),
      if (value != null) _amount(value) else const Text('未提供', style: _heading),
    ]),
  );
  return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    side(leftLabel, left),
    Container(width: 1, height: 48, margin: const EdgeInsets.symmetric(horizontal: 14), color: AppColors.line),
    side(rightLabel, right),
  ]);
}

Widget _progress(int done, int total, {String? label, bool clear = true}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: LinearProgressIndicator(
        value: total > 0 ? (done / total).clamp(0.0, 1.0).toDouble() : 0,
        semanticsLabel: label ?? '已相符 $done，共 $total',
        color: clear && done == total && total > 0 ? AppColors.good : AppColors.primary,
        backgroundColor: AppColors.line,
        minHeight: 6,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
    );

// 金額另佔一欄，日期、完整單號與說明可折行，避免窄螢幕擠掉單號末碼。
Widget _slipRow({
  required DateTime date,
  required String? number,
  required int cents,
  required String caption,
  Color? color,
  VoidCallback? onTap,
  Key? key,
}) => InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
        child: Row(children: [
          Expanded(flex: 6, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_slipNo(number), style: _digits),
            const SizedBox(height: 3),
            _hint('${dateText(date)}・$caption', color: color),
          ])),
          const SizedBox(width: 10),
          Flexible(flex: 4, child: Align(alignment: Alignment.centerRight, child: _amount(cents, size: AppType.title))),
          if (onTap != null) Icon(Icons.chevron_right, size: 20, color: AppColors.muted),
        ]),
      ),
    );

Widget _photo(BuildContext context, String? path) {
  if (path == null || path.trim().isEmpty) {
    return _hint('這筆沒有照片，可以直接核對手上的單據。');
  }
  return Row(children: [
    PhotoThumb(key: ValueKey(path), path: path, size: 62),
    const SizedBox(width: 10),
    Flexible(child: TextButton.icon(
      onPressed: () => showStoragePhoto(context, path),
      icon: const Icon(Icons.zoom_in, size: 21),
      label: const Text('放大看原照'),
    )),
  ]);
}

Widget _button(String title, VoidCallback? onTap, {Key? key, bool primary = true, IconData? icon}) {
  final inner = Row(mainAxisAlignment: MainAxisAlignment.center, children: [
    if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 6)],
    Flexible(child: Text(title, textAlign: TextAlign.center)),
  ]);
  final style = FilledButton.styleFrom(
    minimumSize: const Size(0, 50),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
    textStyle: const TextStyle(fontSize: AppType.body, fontWeight: AppFont.heading),
  );
  return SizedBox(
    width: double.infinity,
    child: primary
        ? FilledButton(key: key, onPressed: onTap, style: style, child: inner)
        : OutlinedButton(key: key, onPressed: onTap, style: style, child: inner),
  );
}

Future<T?> _sheet<T>(BuildContext context, String title, List<Widget> Function(BuildContext) body) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(18, 0, 18, 12 + MediaQuery.viewInsetsOf(sheet).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(child: Text(title, style: _heading.copyWith(fontSize: AppType.heading))),
              IconButton(onPressed: () => Navigator.pop(sheet), tooltip: '關閉', icon: const Icon(Icons.close)),
            ]),
            Flexible(child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_gap, ...body(sheet), _gap]),
            )),
          ]),
        ),
      ),
    );
