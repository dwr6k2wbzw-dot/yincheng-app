import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/repository.dart';
import '../data/subscription.dart' show isReadOnlyMessage;

import '../theme.dart';
import 'retry_online.dart';

export 'format.dart';


/// 圖示下面加一行小字的按鈕（公版：只有圖示的按鈕加字，修改清單 #31）。標題列右上角用；至少 52×48 好按。
/// [semanticLabel]：讀螢幕軟體念的（例：「通知，3 則未讀」）；沒給就念 [label]。
class LabeledIconButton extends StatelessWidget {
  const LabeledIconButton(
      {super.key, required this.icon, required this.label, required this.onPressed, this.color, this.semanticLabel});
  final Widget icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: onPressed != null,
        label: semanticLabel ?? label,
        // 裡面的點擊動作被 excludeSemantics 拿掉了，這裡補回來：讀螢幕軟體才按得下去（Codex P2）
        onTap: onPressed,
        excludeSemantics: true,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 52, minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
                IconTheme.merge(data: IconThemeData(size: 22, color: color), child: icon),
                const SizedBox(height: 2),
                // 很窄的手機（320）一排五個：放不下就縮一點，不切掉最後一個字
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(fontSize: AppType.caption, height: 1.15, color: color ?? AppColors.muted)),
                ),
              ]),
            ),
          ),
        ),
      );
}

/// 標題列右邊的按鈕：公版圖示旁邊加字（修改清單 #31），兩家店照舊只有圖示（滑過顯示 [tooltip]）。
/// [stacked]：公版標題列有兩顆以上時用上圖下字，左邊的標題和「設定 → …」才放得下（操作驗收 2026-12-22）
Widget appBarAction(
        {Key? key,
        required IconData icon,
        required String label,
        String? tooltip,
        required VoidCallback? onPressed,
        bool labeled = AppConfig.selfSignup,
        bool stacked = false}) =>
    AppConfig.selfSignup && stacked
        ? LabeledIconButton(key: key, icon: Icon(icon), label: label, color: AppColors.primary, onPressed: onPressed)
        : labeled
        ? (tooltip == null || tooltip == label
            ? TextButton.icon(key: key, onPressed: onPressed, icon: Icon(icon, size: 20), label: Text(label))
            : Tooltip(
                message: tooltip,
                child: TextButton.icon(key: key, onPressed: onPressed, icon: Icon(icon, size: 20), label: Text(label)),
              ))
        : IconButton(key: key, tooltip: tooltip ?? label, icon: Icon(icon), onPressed: onPressed);

/// 公版總覽（老闆 2026-12-17「不要看起來像 AI 做的」）：包在這裡面的 [SectionCard] 不畫底色和外框，
/// 區塊之間由頁面自己用細線分。只有公版的總覽包這一層，其他頁、兩家店照舊。
class FlatSections extends InheritedWidget {
  const FlatSections({super.key, required super.child});
  static bool of(BuildContext context) => context.getInheritedWidgetOfExactType<FlatSections>() != null;
  @override
  bool updateShouldNotify(FlatSections oldWidget) => false;
}

class SectionCard extends StatelessWidget {
  const SectionCard({super.key, required this.child, this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => FlatSections.of(context)
      ? Container(
          width: double.infinity,
          padding: padding == EdgeInsets.zero ? padding : const EdgeInsets.symmetric(horizontal: 4, vertical: 18),
          child: child,
        )
      : Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          // 黑金版：卡片加一條細邊框
          border: AppColors.p.style == DashboardStyle.gold ? Border.all(color: AppColors.line) : null,
        ),
        child: child,
      );
}

/// 欄位下面的紅字提示（必填沒填、填錯）：跟輸入框的錯誤字同一種樣子，用在不是輸入框的地方（選項、照片、一組欄位）。
/// 公版試用報告 2026-12-02：提示一律寫在那一欄下面、一次列出全部，不用底部提示條。
class FieldNote extends StatelessWidget {
  const FieldNote(this.message, {super.key});
  final String message;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 6, left: 4),
        child: Semantics(
          liveRegion: true,
          // 淺色時小字太淡（第五份報告 U34）：中等粗細
          child: Text(message, style: TextStyle(color: AppColors.bad, fontSize: AppType.small, height: 1.4, fontWeight: FontWeight.w500)),
        ),
      );
}

/// 從下面滑上來的選單的標題：右邊一個「關閉」（第四份報告 Q25：選人的清單只能往下滑或點外面才關得掉）
class SheetTitle extends StatelessWidget {
  const SheetTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(text, style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w700)),
          ),
        ),
        IconButton(
            key: const Key('sheet-close'),
            tooltip: '關閉',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.close)),
      ]);
}

/// 一行狀態＋ⓘ（老闆 2026-10-29：說明文字不要每次佔半個畫面）。
/// 平常只顯示一行（例：「每小時從日報表同步・最後 10/29 11:25」），點 ⓘ 才展開完整說明。
class InfoLine extends StatefulWidget {
  const InfoLine({super.key, required this.text, this.detail, this.icon = Icons.sync, this.padding = const EdgeInsets.fromLTRB(4, 2, 0, 6)});
  final String text;
  final String? detail;
  final IconData? icon;
  final EdgeInsets padding;
  @override
  State<InfoLine> createState() => _InfoLineState();
}

class _InfoLineState extends State<InfoLine> {
  bool _open = false;
  @override
  Widget build(BuildContext context) {
    final st = TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.5);
    final hasDetail = widget.detail != null && widget.detail!.isNotEmpty;
    return Padding(
      padding: widget.padding,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          onTap: hasDetail ? () => setState(() => _open = !_open) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              if (widget.icon != null) ...[Icon(widget.icon, size: 14, color: AppColors.muted), const SizedBox(width: 6)],
              Expanded(child: Text(widget.text, style: st, maxLines: 1, overflow: TextOverflow.ellipsis)),
              if (hasDetail)
                Icon(_open ? Icons.expand_less : Icons.info_outline, size: 16, color: AppColors.muted),
            ]),
          ),
        ),
        AnimatedSize(
          duration: AppMotion.fast,
          curve: AppMotion.curve,
          alignment: Alignment.topLeft,
          child: _open && hasDetail
              ? Padding(padding: const EdgeInsets.only(top: 2, right: 8), child: Text(widget.detail!, style: st))
              : const SizedBox(width: double.infinity),
        ),
      ]),
    );
  }
}

/// 紅色的小數字（小鈴鐺、「等你核准」）：0 不放。公版朱紅白字，兩家店照舊
class CountBadge extends StatelessWidget {
  const CountBadge(this.n, {super.key, this.child});
  final int n;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Badge(
      isLabelVisible: n > 0,
      backgroundColor: AppConfig.selfSignup ? AppColors.seal : AppColors.bad,
      textColor: AppConfig.selfSignup ? Colors.white : null,
      label: Text(n > 9 ? '9+' : '$n'),
      child: child);
}

/// 篩選／選擇用的小按鈕（2026-10-29 取代 Flutter 內建 ChoiceChip／FilterChip）。
/// 內建元件在網頁版會把中文字寬量錯、字被切掉，所以自己畫；參數名稱跟內建的一樣，方便替換。
class SelectChip extends StatelessWidget {
  const SelectChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
    this.avatar,
    this.tooltip,
    this.selectedColor,
    this.visualDensity,
    this.showCheckmark,
    this.large = false,
    this.expand = false,
  });
  final Widget label;
  /// 收銀台這種要快、要準的地方：外觀就是 44 點高、字大一點（點單 GPT 第四輪 P2-16）
  final bool large;
  /// 撐滿那一格、字放中間（一排平均分的時候用，點單手機版的甜度、冰塊）
  final bool expand;
  final bool selected;
  final ValueChanged<bool>? onSelected;
  final Widget? avatar;
  final String? tooltip;
  final Color? selectedColor;
  final VisualDensity? visualDensity; // 保留參數相容，不影響外觀
  final bool? showCheckmark; // 同上：選到的一律靠底色與金色字區分

  @override
  Widget build(BuildContext context) {
    final enabled = onSelected != null;
    final accent = AppColors.primary;
    final fill = selected ? (selectedColor ?? accent.withValues(alpha: 0.16)) : Colors.transparent;
    final fg = selected ? accent : AppColors.text;
    Widget chip = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: enabled ? () => onSelected!(!selected) : null,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.curve,
          constraints: BoxConstraints(minHeight: large ? 44 : 34),
          alignment: expand ? Alignment.center : null,
          padding: EdgeInsets.symmetric(horizontal: expand ? 2 : (large ? 14 : 12), vertical: large ? 10 : 6),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            border: Border.all(color: selected ? accent.withValues(alpha: 0.55) : AppColors.line),
          ),
          child: IconTheme.merge(
            data: IconThemeData(size: 16, color: fg),
            child: DefaultTextStyle.merge(
              style: TextStyle(fontSize: large ? AppType.body : AppType.small, color: fg, fontWeight: selected ? AppFont.label : FontWeight.w400, height: 1.2),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (avatar != null) ...[avatar!, const SizedBox(width: 6)],
                label,
              ]),
            ),
          ),
        ),
      ),
    );
    // 外觀維持 34 點高，但上下各多 5 點也點得到：按得到的範圍 44 點，手指不容易點偏（2026-11-12 UI UX Pro Max 健檢）
    chip = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? () => onSelected!(!selected) : null,
      child: Padding(padding: EdgeInsets.symmetric(vertical: large ? 0 : 5), child: chip),
    );
    if (!enabled) chip = Opacity(opacity: 0.45, child: chip);
    if (tooltip != null) chip = Tooltip(message: tooltip!, child: chip);
    return Semantics(button: true, selected: selected, enabled: enabled, child: chip);
  }
}

class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.label, required this.value, this.sub, this.subColor, this.trailing, this.unit});
  final String label;
  final String value;
  final String? sub;
  final Color? subColor;
  /// 大數字下面的小字（例：總覽來客數的上月／近 3 月平均）。
  /// 原本放在大數字右邊，數字位數一多就被擠小，並排的兩格大小不一（2026-11-10）
  final Widget? trailing;
  /// 大數字後面的小字單位（例：人、元）
  final String? unit;
  @override
  Widget build(BuildContext context) => SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(TextSpan(children: [
              TextSpan(text: value),
              if (unit != null)
                TextSpan(text: ' $unit', style: TextStyle(fontSize: AppType.small, fontWeight: FontWeight.w400, color: AppColors.muted)),
            ]), style: const TextStyle(fontSize: AppType.display, fontWeight: AppFont.figure, fontFeatures: tabular)),
          ),
          if (trailing != null) ...[const SizedBox(height: 4), trailing!],
          if (sub != null) ...[
            const SizedBox(height: 4),
            Text(sub!, style: TextStyle(color: subColor ?? AppColors.muted, fontSize: AppType.small)),
          ],
        ]),
      );
}

class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.message, this.onRetry});
  final String message;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => RetryOnline.on(
        message, // 連不上的：網路回來自己重讀
        retry: onRetry,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.error_outline, color: AppColors.bad, size: 40),
              const SizedBox(height: 12),
              Text(message, textAlign: TextAlign.center),
              if (onRetry != null) ...[
                const SizedBox(height: 12),
                FilledButton(onPressed: onRetry, child: const Text('重試')),
              ],
            ]),
          ),
        ),
      );
}

/// [above]：畫面最下面自己的按鈕列（例如開店設定的「下一步」、訂位頁樣子的「儲存」）。
/// 有給的話提示條浮在它上面，不蓋住按鈕（公版試用報告 2026-12-02）。
/// [top]：存好之後的提示放在上面（標題列下面），不要蓋住清單裡剛存的那一筆（修改清單 #39）。
/// 存好之後馬上回到上一頁，下面那頁有沒有分頁列不一定：所以不用提示條，直接疊在畫面最上層（Codex P2）。
void showMessage(BuildContext context, String msg, {bool error = false, GlobalKey? above, bool top = false}) {
  if (top && !error && _showTopToast(context, msg)) return;
  // 公版「只能看」擋下來（掌櫃全 10 情境重測 P0 #1）：老闆直接點去付款（主畫面掛上 openPlanFromMessage 才有）
  final plan = error && AppConfig.selfSignup && isReadOnlyMessage(msg) ? openPlanFromMessage : null;
  final open = plan?.call(context);
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: AppConfig.selfSignup ? _ToastText(msg, error: error) : Text(msg),
    // 公版：錯誤不用整片紅底，左邊紅色圖示＋紅框（跟卡片同一套，字也比較清楚；驗收 2026-12-22）
    backgroundColor: error && !AppConfig.selfSignup ? AppColors.bad : null,
    shape: error && AppConfig.selfSignup
        ? RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md), side: BorderSide(color: AppColors.bad.withValues(alpha: 0.6)))
        : null,
    behavior: SnackBarBehavior.floating,
    margin: above == null ? null : snackBarMarginAbove(context, above),
    duration: open == null ? const Duration(milliseconds: 4000) : const Duration(seconds: 8),
    persist: false, // 有按鈕的提示預設會一直留著（Flutter 3.38 起）
    // 字色跟提示的字一樣（紅底上看得清楚）
    action: open == null
        ? null
        : SnackBarAction(
            label: '方案與付款',
            textColor: Theme.of(context).snackBarTheme.contentTextStyle?.color ?? Colors.white,
            onPressed: open),
  ));
}

/// 「只能看」的提示條上那顆「方案與付款」：回傳要做的事；這個人不是老闆（看不到方案頁）就回 null。
/// 主畫面（home_shell）掛上；widgets 不直接 import 畫面
VoidCallback? Function(BuildContext context)? openPlanFromMessage;

/// 標題列下面的提示，直接放在 [overlay]（自動更新在整個畫面最外面，拿不到頁面的 context）
void showTopToastIn(OverlayState overlay, String msg) => _showTopToast(overlay.context, msg, overlay: overlay);

/// 標題列下面的提示，3 秒後自己消失、不擋點按；找不到最上層就回 false（照一般提示條）
bool _showTopToast(BuildContext context, String msg, {OverlayState? overlay}) {
  overlay ??= Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return false;
  final theme = Theme.of(context);
  // 標題列下面常常還有一排子分頁（帳務的營收／進貨／庫存，高約 56）：放在它下面，不蓋住子分頁（第四份報告 Q28）
  final top = MediaQuery.of(context).viewPadding.top + kToolbarHeight + 56 + 8;
  final bg = theme.snackBarTheme.backgroundColor ?? theme.colorScheme.inverseSurface;
  final fg = theme.snackBarTheme.contentTextStyle?.color ?? theme.colorScheme.onInverseSurface;
  // 公版電腦版面（修改清單 #55）：寬螢幕上置中、最寬 520，不要從左拉到右
  final w = MediaQuery.sizeOf(overlay.context).width; // 最上層的寬度（另外開的頁面在電腦上只有中間一欄）
  final side = AppConfig.selfSignup && w > 560 ? (w - 520) / 2 : 15.0;
  // 從真的畫上畫面那一刻才開始算 3 秒（老闆 2026-12-08「已更新到最新版」一直不消失）：
  // 原本插進去就開始算，自動更新剛載入、畫面還沒畫出來時 3 秒就到了，那時判斷「不在畫面上」不拿掉，之後畫出來就永遠留著
  late final OverlayEntry entry;
  var gone = false;
  void dismiss() {
    if (gone) return;
    gone = true;
    try {
      entry.remove();
    } catch (_) {} // 整層已經換掉了（例如重新登入），提示跟著不見
  }

  entry = OverlayEntry(
    builder: (_) => _DismissAfter(
      after: const Duration(seconds: 3),
      onDone: dismiss,
      child: Positioned(
        top: top,
        left: side,
        right: side,
        child: IgnorePointer(
          child: Semantics(
            liveRegion: true,
            child: Material(
              color: bg,
              elevation: 6,
              shape: AppConfig.selfSignup ? theme.snackBarTheme.shape : null,
              borderRadius: AppConfig.selfSignup ? null : BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: DefaultTextStyle.merge(
                  style: TextStyle(color: fg, fontSize: AppType.body),
                  child: AppConfig.selfSignup ? _ToastText(msg) : Text(msg),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  return true;
}

/// 公版的提示內容：做好了（「已…」「…好了」）＝綠色勾、錯誤＝紅色驚嘆號，後面是字；一般說明只有字
class _ToastText extends StatelessWidget {
  const _ToastText(this.msg, {this.error = false});
  final String msg;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final done = msg.startsWith('已') || msg.contains('好了');
    if (!error && !done) return Text(msg);
    return Row(children: [
      Icon(error ? Icons.error_outline : Icons.check_circle_outline,
          size: 20, color: error ? AppColors.bad : AppColors.good),
      const SizedBox(width: 10),
      Expanded(child: Text(msg)),
    ]);
  }
}

/// 第一次畫上畫面後過 [after] 叫 [onDone]（上面提示用）
class _DismissAfter extends StatefulWidget {
  const _DismissAfter({required this.after, required this.onDone, required this.child});
  final Duration after;
  final VoidCallback onDone;
  final Widget child;

  @override
  State<_DismissAfter> createState() => _DismissAfterState();
}

class _DismissAfterState extends State<_DismissAfter> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.after, widget.onDone);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 提示條要往上抬多少，才會在 [key] 那一塊的上面；那一塊不在畫面下半部（捲走了、還沒畫出來）就照預設位置（null）。
/// 提示條的底是從畫面最下面算（鍵盤打開時從鍵盤上緣算），跟 Scaffold 放浮動提示條的方式一樣。
EdgeInsets? snackBarMarginAbove(BuildContext context, GlobalKey key) {
  final box = key.currentContext?.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return null;
  final mq = MediaQuery.of(context);
  final base = mq.size.height - (mq.viewInsets.bottom > mq.viewPadding.bottom ? mq.viewInsets.bottom : mq.viewPadding.bottom);
  final gap = base - box.localToGlobal(Offset.zero).dy;
  if (gap <= 0 || gap > mq.size.height / 2) return null;
  return EdgeInsets.fromLTRB(15, 5, 15, gap + 8);
}


/// 照片自動清理（老闆 2026-10-11）：上傳超過 2 個月的照片會被刪掉
const photoExpiredMessage = '這張照片已超過保存期限（上傳後 2 個月）自動刪除，資料本身還在';

/// 顯示 Storage 裡的照片（送貨單、交接、班表；路徑 receipts/{店家}/...）
/// 照片已被自動清理時，顯示「已超過保存期限」而不是錯誤訊息
Future<void> showStoragePhoto(BuildContext context, String path) async {
  try {
    final url = await AppScope.of(context).repo.shiftPhotoUrl(path);
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => Dialog(
        insetPadding: const EdgeInsets.all(8),
        child: InteractiveViewer(
          maxScale: 6,
          child: Image.network(
            url,
            fit: BoxFit.contain,
            // 圖片下載失敗（網路不穩、暫時錯誤…）不一定是過期，訊息不要說死
            errorBuilder: (_, __, ___) => const Padding(
              padding: EdgeInsets.all(24),
              child: Text('照片載入失敗，請檢查網路後再試一次', textAlign: TextAlign.center),
            ),
          ),
        ),
      ),
    );
  } catch (e) {
    if (!context.mounted) return;
    final missing = RegExp(r'not.?found|404|does not exist', caseSensitive: false).hasMatch(e.toString());
    showMessage(context, missing ? photoExpiredMessage : friendlyError(e), error: !missing);
  }
}

/// 同一頁重讀中（剛改完、刪完回來）：舊的內容先變淡、不能點，上面一條進度線（GPT63U #01、#02）。
/// 免得還沒更新的數字被當成新的，或點進去拿到改之前的資料。
class UpdatingCover extends StatelessWidget {
  const UpdatingCover({super.key, required this.updating, required this.child});
  final bool updating;
  final Widget child;
  @override
  Widget build(BuildContext context) => Stack(children: [
        IgnorePointer(
          ignoring: updating,
          child: AnimatedOpacity(
            opacity: updating ? 0.45 : 1,
            duration: const Duration(milliseconds: 150),
            child: child,
          ),
        ),
        if (updating)
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(minHeight: 2, semanticsLabel: '正在更新'),
          ),
      ]);
}
