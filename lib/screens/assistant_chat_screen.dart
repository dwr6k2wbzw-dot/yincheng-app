import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter/material.dart';

import '../config.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/demo_notice.dart';

/// 用講的改設定（AI 設定助理）共用的畫面：訂位（ops 0147）、排班（ops 0154）。
/// AI 只會「提出」要怎麼改（改前 → 改後一項一項列出來），按「確認套用」才會改，改回時會略過已過期的訂位日期。
class AssistantConfig {
  const AssistantConfig({
    required this.title,
    required this.examples,
    required this.canChange,
    required this.hint,
    required this.applied,
    required this.ask,
    required this.apply,
    required this.history,
    required this.undo,
  });
  final String title;
  final List<String> examples;

  /// 「目前能改：…」那一句
  final String canChange;
  final String hint;

  /// 套用成功的提示
  final String applied;
  final Future<AssistReply> Function(String message, List<AssistTurn> history) ask;

  /// 套用；回 false＝套用前問了一題、他按了「回去」，沒有套用
  final Future<Object?> Function(String request, List<AssistChange> changes) apply;
  final Future<List<AssistRecord>> Function() history;
  /// 改回去；回傳字串＝要跟老闆說的話（例如過去的日子沒改回，CR-AI-25），其他（null、void）＝都改回了
  final Future<Object?> Function(String id) undo;
}

class AssistantChatScreen extends StatefulWidget {
  const AssistantChatScreen({super.key, required this.config});
  final AssistantConfig config;
  @override
  State<AssistantChatScreen> createState() => _AssistantChatScreenState();
}

class _AssistantChatScreenState extends State<AssistantChatScreen> {
  AssistantConfig get _cfg => widget.config;
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<AssistTurn> _turns = [];
  bool _asking = false;
  bool _applying = false;
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent,
              duration: AppMotion.fast, curve: AppMotion.curve);
        }
      });

  Future<void> _send([String? text]) async {
    final msg = (text ?? _input.text).trim();
    if (msg.isEmpty || _asking) return;
    final history = [..._turns];
    setState(() {
      _turns.add(AssistTurn.user(msg));
      _input.clear();
      _asking = true;
      _error = null;
      // 還沒決定的建議：問了新的就當作不用（避免用舊的「改前」套用）
      for (final t in _turns) {
        if (t.reply != null && t.reply!.changes.isNotEmpty && t.applied == null) {
          t.applied = false;
        }
      }
    });
    _toBottom();
    try {
      final r = await _cfg.ask(msg, history);
      if (!mounted) return;
      setState(() => _turns.add(AssistTurn.ai(r)));
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _asking = false);
      _toBottom();
    }
  }

  String _requestFor(AssistTurn t) {
    final i = _turns.indexOf(t);
    for (var j = i - 1; j >= 0; j--) {
      if (_turns[j].fromUser) return _turns[j].text;
    }
    return '';
  }

  Future<void> _apply(AssistTurn t) async {
    setState(() {
      _applying = true;
      _error = null;
    });
    try {
      final ok = await _cfg.apply(_requestFor(t), t.reply!.changes);
      if (!mounted || ok == false) return;
      setState(() => t.applied = true);
      showMessage(context, _cfg.applied);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  Future<void> _openHistory() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (_) => AssistHistorySheet(sources: [
        AssistHistorySource(load: _cfg.history, undo: _cfg.undo),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_cfg.title),
        actions: [
          // 公版：圖示旁邊加字（修改清單 #31）；兩家店照舊只有圖示
          appBarAction(icon: Icons.history, label: '最近的修改', onPressed: _openHistory),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              children: [
                if (_turns.isEmpty) _intro(),
                for (final t in _turns)
                  t.fromUser ? _userBubble(t) : _aiTurn(t),
                if (_asking)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(children: [
                      SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: AppColors.primary)),
                      const SizedBox(width: 10),
                      Text('正在看你的設定…',
                          style: TextStyle(
                              color: AppColors.muted, fontSize: AppType.small)),
                    ]),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_error!,
                        style: TextStyle(
                            color: AppColors.bad, fontSize: AppType.small)),
                  ),
              ],
            ),
          ),
          _composer(),
        ]),
      ),
    );
  }

  Widget _intro() => Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('想改什麼，直接說',
              style: TextStyle(
                  fontSize: AppType.heading, fontWeight: AppFont.heading)),
          const SizedBox(height: 6),
          Text('確認後才套用，可整筆還原。',
              style: TextStyle(
                  color: AppColors.muted,
                  fontSize: AppType.small,
                  height: 1.5)),
          const SizedBox(height: 6),
          Text(_cfg.canChange,
              style: TextStyle(
                  color: AppColors.muted,
                  fontSize: AppType.small,
                  height: 1.5)),
          // 示範版不連 AI，只認得固定幾種說法（試用報告 2026-12-02：要講明）
          if (AppConfig.demo) ...[
            const SizedBox(height: 12),
            const DemoNote('示範版僅支援下方範例，不會連線到 AI。'),
          ],
          const SizedBox(height: 16),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in _cfg.examples)
              ActionChip(
                label: Text(e),
                onPressed: () => _send(e),
                backgroundColor: AppColors.cardHigh,
                side: BorderSide(color: AppColors.line),
              ),
          ]),
        ]),
      );

  Widget _userBubble(AssistTurn t) => Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(top: 12, left: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
              color: AppColors.cardHigh,
              borderRadius: BorderRadius.circular(AppRadius.lg)),
          child: Text(t.text, style: const TextStyle(height: 1.45)),
        ),
      );

  Widget _aiTurn(AssistTurn t) {
    final r = t.reply!;
    return Padding(
      padding: const EdgeInsets.only(top: 12, right: 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(r.reply, style: const TextStyle(height: 1.5)),
        for (final s in r.skipped)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('・$s',
                style:
                    TextStyle(color: AppColors.warn, fontSize: AppType.small)),
          ),
        if (r.changes.isNotEmpty) ...[
          const SizedBox(height: 10),
          _proposal(t),
        ],
      ]),
    );
  }

  Widget _proposal(AssistTurn t) => AssistProposalCard(
        changes: t.reply!.changes,
        applied: t.applied,
        applying: _applying,
        onApply: () => _apply(t),
        onDismiss: () => setState(() => t.applied = false),
        onUndo: _openHistory,
      );

  Widget _composer() => Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        decoration: BoxDecoration(
            color: AppColors.bg,
            border: Border(top: BorderSide(color: AppColors.line))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: TextField(
              controller: _input,
              minLines: 1,
              maxLines: 4,
              maxLength: 500,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _send(),
              decoration: InputDecoration(
                  hintText: _cfg.hint, counterText: '', isDense: true),
            ),
          ),
          const SizedBox(width: 4),
          IconButton.filled(
            tooltip: '送出',
            onPressed: _asking ? null : _send,
            icon: const Icon(Icons.arrow_upward),
          ),
        ]),
      );
}

/// 建議卡片：改前（劃掉）→ 改後，一項一項列出來；按「確認套用」才改（AI 助理也用這一張，老闆 2026-12-08）
class AssistProposalCard extends StatelessWidget {
  const AssistProposalCard({
    super.key,
    required this.changes,
    required this.applied,
    required this.applying,
    required this.onApply,
    required this.onDismiss,
    required this.onUndo,
    this.verb = '套用',
    this.note,
  });
  final List<AssistChange> changes;

  /// 按鈕上的動詞：設定助理「套用」，掌櫃客服修正支出「修正」（確認修正／已修正／沒有修正）
  final String verb;

  /// 按鈕下面的一行小字（例：24 小時內可以改回去）；按過就不顯示
  final String? note;

  /// null＝還沒決定、true＝套用了、false＝不用
  final bool? applied;
  final bool applying;
  final VoidCallback onApply, onDismiss, onUndo;

  @override
  Widget build(BuildContext context) => SectionCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final c in changes) ...[
            Text(c.label,
                style: const TextStyle(
                    fontWeight: AppFont.heading, fontSize: AppType.small)),
            const SizedBox(height: 4),
            Text(c.beforeText,
                style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.small,
                    decoration: TextDecoration.lineThrough,
                    decorationColor: AppColors.muted)),
            const SizedBox(height: 2),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.arrow_forward, size: 16, color: AppColors.primary),
              const SizedBox(width: 6),
              Expanded(
                  child:
                      Text(c.afterText, style: const TextStyle(height: 1.45))),
            ]),
            if (c != changes.last) Divider(height: 20, color: AppColors.line),
          ],
          const SizedBox(height: 12),
          switch (applied) {
            true => Row(children: [
                Icon(Icons.check_circle, size: 18, color: AppColors.good),
                const SizedBox(width: 6),
                Text('已$verb',
                    style: TextStyle(
                        color: AppColors.good, fontSize: AppType.small)),
                const Spacer(),
                TextButton(onPressed: onUndo, child: const Text('改回去')),
              ]),
            false => Text('沒有$verb',
                style: TextStyle(
                    color: AppColors.muted, fontSize: AppType.small)),
            null => Row(children: [
                Expanded(
                  child: FilledButton(
                    onPressed: applying ? null : onApply,
                    child: Text(applying ? '$verb中…' : '確認$verb'),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                    onPressed: applying ? null : onDismiss,
                    child: const Text('不用')),
              ]),
          },
          if (applied == null && note != null) ...[
            const SizedBox(height: 6),
            Text(note!,
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ],
        ]),
      );
}

/// 「最近用 AI 改的」其中一種（訂位、排班）；[label] 有給就寫在每一筆前面
class AssistHistorySource {
  const AssistHistorySource(
      {this.label, required this.load, required this.undo, this.undoHours});
  final String? label;

  /// 套用後幾小時內才能改回去（掌櫃 24 小時，ops 0269／0271）；null＝不限（兩家店的訂位、排班）
  final int? undoHours;

  /// 這一筆現在還能不能在這裡改回去
  bool canUndo(AssistRecord r, [DateTime? now]) =>
      r.undoneAt == null &&
      (undoHours == null ||
          (now ?? zgNow()).difference(r.appliedAt) <
              Duration(hours: undoHours!));
  final Future<List<AssistRecord>> Function() load;
  /// 改回去；回傳字串＝要跟老闆說的話（例如過去的日子沒改回，CR-AI-25），其他（null、void）＝都改回了
  final Future<Object?> Function(String id) undo;
}

/// 最近用 AI 改的（可以查看改回結果）；AI 助理把訂位、排班的放在一起，照時間排
class AssistHistorySheet extends StatefulWidget {
  const AssistHistorySheet({super.key, required this.sources});
  final List<AssistHistorySource> sources;
  @override
  State<AssistHistorySheet> createState() => _AssistHistorySheetState();
}

class _AssistHistorySheetState extends State<AssistHistorySheet> {
  List<(AssistHistorySource, AssistRecord)>? _rows;
  String? _error;
  String? _note;
  String? _busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final all = await Future.wait([
        for (final s in widget.sources)
          s.load().then((rows) => [for (final r in rows) (s, r)]),
      ]);
      final rows = [for (final l in all) ...l]
        ..sort((a, b) => b.$2.appliedAt.compareTo(a.$2.appliedAt));
      if (mounted) setState(() => _rows = rows);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  Future<void> _undo(AssistHistorySource s, AssistRecord r) async {
    final hasDay = r.changes.any((c) => c.op == 'day');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(hasDay ? '改回這次的設定？' : '整筆改回去？'),
        content: Text(hasDay
            ? '只會改回還能調整的項目，已經過去的日期會跳過。'
            : '這次改的 ${r.changes.length} 項都會回到改之前的樣子。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('改回去')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _busy = r.id;
      _error = null;
      _note = null;
    });
    try {
      final note = await s.undo(r.id);
      await _load();
      if (note is String && mounted) setState(() => _note = note);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  String _when(DateTime d) =>
      '${d.month}/${d.day} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.75),
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 20, 20, 8),
                child: Text('最近用 AI 改的',
                    style: TextStyle(
                        fontSize: AppType.title,
                        fontWeight: AppFont.heading)),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(_error!,
                      style: TextStyle(
                          color: AppColors.bad, fontSize: AppType.small)),
                ),
              if (_note != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(_note!,
                      key: const Key('assist-undo-note'),
                      style: TextStyle(
                          color: AppColors.warn, fontSize: AppType.small)),
                ),
              if (rows == null && _error == null)
                const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()))
              else if (rows != null && rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                  child: Text('還沒有用 AI 改過。',
                      style: TextStyle(color: AppColors.muted)),
                )
              else if (rows != null)
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                    itemCount: rows.length,
                    separatorBuilder: (_, __) =>
                        Divider(color: AppColors.line, height: 24),
                    itemBuilder: (_, i) {
                      final (s, r) = rows[i];
                      return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Expanded(
                                child: Text(
                                    [if (s.label != null) s.label!, _when(r.appliedAt)]
                                        .join('・'),
                                    style: TextStyle(
                                        color: AppColors.muted,
                                        fontSize: AppType.small)),
                              ),
                              const SizedBox(width: 12),
                              if (r.undoneAt != null)
                                Text(r.partiallyUndone ? '部分改回' : '已改回去',
                                    style: TextStyle(
                                        color: r.partiallyUndone
                                            ? AppColors.warn
                                            : AppColors.muted,
                                        fontSize: AppType.small))
                              else if (!s.canUndo(r))
                                Flexible(
                                  child: Text(
                                      '超過 ${s.undoHours} 小時，要到 App 手動改',
                                      key: const Key('undo-expired'),
                                      textAlign: TextAlign.end,
                                      style: TextStyle(
                                          color: AppColors.muted,
                                          fontSize: AppType.small)),
                                )
                              else
                                TextButton(
                                    onPressed: _busy == null
                                        ? () => _undo(s, r)
                                        : null,
                                    child:
                                        Text(_busy == r.id ? '改回去中…' : '改回去')),
                            ]),
                            if (r.partiallyUndone)
                              Text('未改回的日期：${r.undoSkipped.join('、')}',
                                  style: TextStyle(
                                      color: AppColors.warn,
                                      fontSize: AppType.small)),
                            if ((r.request ?? '').isNotEmpty)
                              Text('「${r.request}」',
                                  style: const TextStyle(height: 1.4)),
                            const SizedBox(height: 4),
                            for (final c in r.changes)
                              Text('・${c.label}：${c.afterText}',
                                  style: TextStyle(
                                      color: AppColors.muted,
                                      fontSize: AppType.small,
                                      height: 1.45)),
                          ]);
                    },
                  ),
                ),
            ]),
      ),
    );
  }
}
