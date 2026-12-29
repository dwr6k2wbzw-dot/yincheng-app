import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/repository.dart';
import '../data/subscription.dart';
import '../services/open_external.dart';
import '../theme.dart';
import 'common.dart';
import '../screens/push_settings_screen.dart' show signOutWithCleanup;

/// 條款名稱點了另開那一頁（ops 0188）。docs 空的（資料庫還沒設定版本）就用 App 旁邊的 legal/
List<InlineSpan> termsLinkSpans(List<TermsDoc> docs, {TextStyle? style}) {
  final items = docs.isNotEmpty ? [for (final d in docs) (d.title, d.url)] : termsLinks;
  final link = (style ?? const TextStyle()).copyWith(
      color: AppColors.primary, decoration: TextDecoration.underline, decorationColor: AppColors.primary);
  final out = <InlineSpan>[];
  for (final (i, (title, url)) in items.indexed) {
    if (i > 0) out.add(TextSpan(text: i == items.length - 1 ? '和' : '、'));
    // 每個連結是一整塊、不會在中間換行：讀屏模式下每個連結的範圍只框住自己。
    // 原本是文字裡的連結，換行的那個連結範圍會框住兩行、蓋到隔壁，點《服務條款》開成隱私權政策（健檢 2026-12-04，已重現）
    out.add(WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: Semantics(
        container: true,
        link: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => openExternal(termsUrl(url)),
          child: MouseRegion(cursor: SystemMouseCursors.click, child: Text('《$title》', style: link)),
        ),
      ),
    ));
  }
  return out;
}

/// 建店頁的「我已閱讀並同意…」：一定要勾才能建店
class TermsConsentRow extends StatelessWidget {
  const TermsConsentRow({super.key, required this.checked, required this.onChanged, this.docs = const [],
      this.enabled = true, this.error});
  final bool checked;
  final ValueChanged<bool> onChanged;
  final List<TermsDoc> docs;
  final bool enabled;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: AppType.small, height: 1.55, color: AppColors.text);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // 勾選框本身 48×48，好按
        SizedBox(
          width: 48,
          height: 48,
          child: Checkbox(
            value: checked,
            onChanged: enabled ? (v) => onChanged(v ?? false) : null,
            semanticLabel: '我已閱讀並同意服務條款、隱私權政策和資料處理約定',
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 13),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: enabled ? () => onChanged(!checked) : null,
              child: Text.rich(TextSpan(style: style, children: [
                const TextSpan(text: '我已閱讀並同意'),
                ...termsLinkSpans(docs, style: style),
                const TextSpan(text: '。試用 60 天免費，不用先綁信用卡。'),
              ])),
            ),
          ),
        ),
      ]),
      if (error != null) FieldNote(error!),
    ]);
  }
}

/// 條款改版：已經在用的人下一次打開時先看過（ops 0188）。不同意也能繼續用（條款第 14 條，老闆 2026-12-29）：
/// 「先照原本的用」放行，7 天後再問；要續付時再從「方案與付款」看新版。第一次用、從來沒同意過的一定要同意
class TermsGateView extends StatefulWidget {
  const TermsGateView({super.key, required this.docs});
  final List<TermsDoc> docs;
  @override
  State<TermsGateView> createState() => _TermsGateViewState();
}

class _TermsGateViewState extends State<TermsGateView> {
  bool _checked = false, _busy = false;
  String? _err;

  static String _key(List<TermsDoc> l) => [for (final d in l) '${d.doc}@${d.version}'].join(',');

  @override
  void didUpdateWidget(TermsGateView old) {
    super.didUpdateWidget(old);
    // 條款換了版本：之前的勾選不算，要他對新的再勾一次（Codex P2）
    if (_key(old.docs) != _key(widget.docs)) _checked = false;
  }

  Future<void> _accept() async {
    if (!_checked) {
      setState(() => _err = '請先勾選同意。');
      return;
    }
    final state = AppScope.of(context);
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      await state.acceptTerms(widget.docs);
    } catch (e) {
      if (!mounted) return;
      final stale = e.toString().contains('TERMS_STALE');
      if (stale) await state.loadTerms(); // 剛好又改版：換成最新的再看一次、重新勾
      if (mounted) {
        setState(() {
          if (stale) _checked = false;
          _err = stale ? '條款剛更新，請再看一次並重新勾選。' : friendlyError(e);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final style = TextStyle(fontSize: AppType.body, height: 1.6, color: AppColors.text);
    final canWait = termsCanWait(widget.docs), news = canWait ? legalNewsFor(widget.docs) : const <String>[];
    final owner = widget.docs.any((d) => d.doc == 'terms');
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Icon(Icons.description_outlined, color: AppColors.primary, size: 44),
              const SizedBox(height: 16),
              // 從來沒同意過的人不是「有更新」（測試報告 A-02）
              Text(widget.docs.every((d) => d.first) ? '開始使用前，請先看過條款' : '條款有更新',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
              const SizedBox(height: 10),
              Text.rich(
                TextSpan(style: style, children: [
                  TextSpan(text: widget.docs.every((d) => d.first) ? '請先看過' : '請先看過更新後的'),
                  ...termsLinkSpans(widget.docs, style: style),
                  TextSpan(text: canWait ? '。' : '，同意之後就可以繼續使用。'),
                ]),
                textAlign: TextAlign.center,
              ),
              if (news.isNotEmpty) ...[
                const SizedBox(height: 16),
                SectionCard(
                  key: const Key('terms-news'),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('這次改了什麼', style: TextStyle(fontWeight: AppFont.label)),
                    for (final t in news)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('・', style: TextStyle(height: 1.5, color: AppColors.muted)),
                          Expanded(child: Text(t, style: TextStyle(height: 1.5, color: AppColors.muted))),
                        ]),
                      ),
                  ]),
                ),
              ],
              const SizedBox(height: 16),
              CheckboxListTile(
                value: _checked,
                onChanged: _busy ? null : (v) => setState(() {
                  _checked = v ?? false;
                  _err = null;
                }),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: const Text('我已閱讀並同意'),
              ),
              if (_err != null) FieldNote(_err!),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _accept,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                child: _busy
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('同意並繼續', style: TextStyle(fontSize: AppType.title)),
              ),
              if (canWait) ...[
                const SizedBox(height: 12),
                OutlinedButton(
                  key: const Key('terms-later'),
                  onPressed: _busy ? null : state.waitTerms,
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  child: Text(owner ? '先照原本的用' : '晚點再看'),
                ),
                if (owner) ...[
                  const SizedBox(height: 8),
                  Text('不同意也可以繼續用：照原本的條款，用到付費或試用到期那天。之後要續付，再到「方案與付款」看新版。',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: AppType.small, height: 1.5, color: AppColors.muted)),
                ],
              ],
              const SizedBox(height: 12),
              TextButton(
                onPressed: _busy ? null : () => signOutWithCleanup(state.repo),
                style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48), foregroundColor: AppColors.muted),
                child: const Text('先登出'),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
