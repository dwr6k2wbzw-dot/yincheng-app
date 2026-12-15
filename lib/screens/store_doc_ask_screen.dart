import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/assistant.dart';
import '../data/data_changes.dart';
import '../data/help_topics.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/store_docs.dart';
import '../data/store_features.dart';
import '../data/start_todo.dart' show markStaffingConfirmed;
import '../services/voice.dart' as voice;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/demo_notice.dart';
import 'assistant_chat_screen.dart';
import 'ai_hub_screen.dart';
import 'store_doc_detail_screen.dart';

/// 問資料（ops 0176）：打字或說話問，AI 只用你看得到的文件（＋最近的進貨價格）回答，附上是哪份文件、第幾頁。
/// 「唸出來」打開時，回答會用手機內建的語音唸出來（免費）。
///
/// AI 助理（ops 0180，老闆 2026-12-01）：同一個畫面，[assistant] 打開時改問 Edge Function assistant——
/// 店裡的任何資料（營業額、訂位、班表、進貨、薪資、文件…，只查得到自己在 App 看得到的）或一般問題。
/// 只有老闆、店長（data/assistant.dart 的 canUseAssistant）；其他成員在資料庫裡照舊只問文件。
///
/// 公版（老闆 2026-12-08「AI 助理只留一個入口」）：原本訂位設定、排班條件裡的「用講的改」收進這裡——
/// 說要改訂位（只有老闆）、排班設定，回答下面列出改前 → 改後，按「確認套用」才改，右上角「最近的修改」可以整筆改回去；
/// 問「怎麼用 App」照說明（help_topics.dart）回答。兩家店照舊：只問資料，訂位設定裡的「用講的改」留著。
///
/// 掌櫃客服（第 1 輪 B，老闆 2026-12-15）：公版改名「掌櫃客服」，開場四個問題照目前的分頁排，
/// 問的時候帶 [screen]（從哪個分頁打開），客服先照那一頁回答。
class StoreDocAskScreen extends StatefulWidget {
  const StoreDocAskScreen(
      {super.key,
      required this.membership,
      this.aboutDoc,
      this.assistant = false,
      this.screen,
      this.saas = AppConfig.selfSignup});
  final Membership membership;

  /// 公版：可以用講的改訂位、排班設定，問「怎麼用 App」照說明回答（測試可以直接打開）
  final bool saas;

  /// 從某份文件點「問這份」進來：建議的問題、送出時帶上文件名稱
  final StoreDoc? aboutDoc;

  /// AI 助理模式（問任何資料＋一般問題）
  final bool assistant;

  /// 公版：從哪個分頁打開（總覽、營收、帳務…），問的時候帶給客服
  final String? screen;

  @override
  State<StoreDocAskScreen> createState() => _StoreDocAskScreenState();
}

class _Turn {
  _Turn(this.q);
  final String q;
  DocAnswer? answer;
  String? error;

  /// 改設定的建議：null＝還沒決定、true＝套用了、false＝不用
  bool? applied;

  bool get hasProposal => answer?.proposal?.changes.isNotEmpty ?? false;
}

class _StoreDocAskScreenState extends State<StoreDocAskScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<_Turn> _turns = [];
  bool _asking = false;
  bool _applying = false;
  bool _listening = false;
  bool _speak = false;
  final bool _canListen = voice.speechInputSupported();

  Repository get _repo => AppScope.of(context).repo;

  /// 公版的 AI 助理：可以改設定、照說明回答
  bool get _settings =>
      widget.assistant && widget.saas && widget.aboutDoc == null;
  bool get _owner => widget.membership.role == Role.owner;

  List<String> get _suggestions => widget.aboutDoc != null
      ? ['這份的重點是什麼？', '什麼時候到期？', '有哪些要注意的條款？']
      : _settings
          ? supportQuestions(screen: widget.screen, owner: _owner)
          : widget.assistant
              ? [
                  '每週三平均營業額多少？',
                  // 成本率的名字照店型叫（公版咖啡廳＝飲品；兩家店照舊＝酒水）
                  '這個月${costGroupNames(StoreFeatures.of(widget.membership.storeName).storeKind).drink}成本率多少？',
                  '明天有幾組訂位？',
                  '這週誰上班？',
                  '幫我寫一則今晚的 IG 限動文案'
                ]
              : ['琴酒哪家報價最便宜？', '租約什麼時候要續約？', '哪些東西快到期了？', '製冰機保固到什麼時候？'];

  // AI 助理：目前用誰的 AI（只有老闆讀得到設定；店長不顯示）
  StoreAiSetting? _ai;
  bool _aiLoaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.assistant &&
        !_aiLoaded &&
        widget.membership.role == Role.owner) {
      _aiLoaded = true;
      _loadAi();
    }
  }

  Future<void> _loadAi() async {
    try {
      final s = await _repo.storeAiSetting(widget.membership.storeId);
      if (mounted) setState(() => _ai = s);
    } catch (_) {/* 讀不到就不顯示 */}
  }

  Future<void> _openAiSettings() async {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => AiHubScreen(membership: widget.membership, initialTab: 1)));
    if (mounted) _loadAi();
  }

  @override
  void dispose() {
    voice.stopSpeaking();
    voice.stopListening();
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
    final q = (text ?? _input.text).trim();
    if (q.isEmpty || _asking) return;
    voice.stopSpeaking();
    final history = [
      for (final t
          in _turns.reversed.take(widget.assistant ? 6 : 3).toList().reversed)
        if (t.answer != null) (t.q, _historyText(t)),
    ];
    final turn = _Turn(q);
    setState(() {
      // 還沒決定的建議：問了新的就當作不用（避免用舊的「改前」套用，同用講的改設定）
      for (final t in _turns) {
        if (t.hasProposal && t.applied == null) t.applied = false;
      }
      _turns.add(turn);
      _input.clear();
      _asking = true;
    });
    _toBottom();
    final about = widget.aboutDoc;
    try {
      final text = about == null ? q : '（關於「${about.title}」）$q';
      final a = widget.assistant
          ? await _repo.askAssistant(widget.membership.storeId, text, history,
              routes: _settings ? const ['booking', 'shift'] : const [],
              help: _settings ? helpForAi() : null,
              screen: _settings ? widget.screen : null)
          : await _repo.askStoreDocs(widget.membership.storeId, text, history);
      if (!mounted) return;
      setState(() => turn.answer = a);
      if (_speak) voice.speak(a.answer);
    } catch (e) {
      if (!mounted) return;
      setState(
          () => turn.error = e is DocAskError ? e.message : friendlyError(e));
    } finally {
      if (mounted) setState(() => _asking = false);
      _toBottom();
    }
  }

  /// 前面的對話：建議改什麼、有沒有套用也帶過去（接著說「改成 750 好了」才接得上）
  String _historyText(_Turn t) {
    final a = t.answer!;
    if (!t.hasProposal) return a.answer;
    return [
      a.answer,
      for (final c in a.proposal!.changes)
        '・${c.label}：${c.beforeText} → ${c.afterText}',
      switch (t.applied) {
        true => '（已套用）',
        false => '（沒有套用）',
        null => '（還沒決定）'
      },
    ].join('\n');
  }

  Future<void> _apply(_Turn t) async {
    final a = t.answer!;
    final store = widget.membership.storeId;
    setState(() => _applying = true);
    try {
      if (a.target == 'booking') {
        await _repo.applyBookingAssist(store, t.q, a.proposal!.changes);
      } else {
        await _repo.applyShiftAssist(store, t.q, a.proposal!.changes);
        await markStaffingConfirmed(store);
        markOverviewDataChanged(); // AI 可能改了每天的人數：新手待辦跟著重讀
      }
      markSettingsChanged(); // 已經打開過的訂位、班表分頁重讀
      if (!mounted) return;
      setState(() => t.applied = true);
      showMessage(context,
          a.target == 'booking' ? '改好了，客人重新整理訂位頁就看得到' : '改好了，下次自動排班就照新的設定',
          top: true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  /// 最近用 AI 改的：訂位（只有老闆）、排班放在一起
  Future<void> _openHistory() async {
    final store = widget.membership.storeId;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (_) => AssistHistorySheet(sources: [
        if (_owner)
          AssistHistorySource(
              label: '訂位',
              load: () => _repo.bookingAssistHistory(store),
              undo: _repo.undoBookingAssist),
        AssistHistorySource(
            label: '排班',
            load: () => _repo.shiftAssistHistory(store),
            undo: _repo.undoShiftAssist),
      ]),
    );
    markSettingsChanged(); // 可能改回去了
  }

  Future<void> _listen() async {
    if (_listening) {
      voice.stopListening();
      return;
    }
    voice.stopSpeaking();
    setState(() => _listening = true);
    try {
      final text = await voice.listenOnce();
      if (!mounted) return;
      setState(() => _listening = false);
      if (text.isNotEmpty) await _send(text);
    } catch (e) {
      if (!mounted) return;
      setState(() => _listening = false);
      showMessage(context,
          e.toString().replaceFirst(RegExp(r'^(Exception|Error): '), ''),
          error: true);
    }
  }

  void _openSource(DocSource s) {
    if (s.docId == null) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => StoreDocDetailScreen(
            membership: widget.membership, docId: s.docId!)));
  }

  @override
  Widget build(BuildContext context) {
    // 手機上右邊兩顆按鈕都帶字，標題只剩「AI …」（實測 12/9，390 寬）：窄的時候「唸出來」只留圖示
    final narrow = MediaQuery.sizeOf(context).width < 480;
    return Scaffold(
      appBar: AppBar(
        title: Text(
            widget.aboutDoc != null
                ? '問「${widget.aboutDoc!.title}」'
                : widget.assistant
                    ? (_settings ? supportTitle : 'AI 助理')
                    : '問資料',
            overflow: TextOverflow.ellipsis),
        actions: [
          if (_settings)
            appBarAction(
                key: const Key('ai-history'),
                icon: Icons.history,
                label: '最近的修改',
                onPressed: _openHistory),
          if (narrow)
            IconButton(
              tooltip: _speak ? '唸出來：開' : '唸出來：關',
              onPressed: () {
                setState(() => _speak = !_speak);
                if (!_speak) voice.stopSpeaking();
              },
              icon: Icon(_speak ? Icons.volume_up : Icons.volume_off_outlined,
                  color: _speak ? AppColors.primary : AppColors.muted),
            )
          else
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton.icon(
                onPressed: () {
                  setState(() => _speak = !_speak);
                  if (!_speak) voice.stopSpeaking();
                },
                icon: Icon(_speak ? Icons.volume_up : Icons.volume_off_outlined,
                    size: 20,
                    color: _speak ? AppColors.primary : AppColors.muted),
                label: Text('唸出來',
                    style: TextStyle(
                        color: _speak ? AppColors.primary : AppColors.muted)),
              ),
            ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: _turns.isEmpty
              ? _Intro(
                  suggestions: _suggestions,
                  onTap: _send,
                  about: widget.aboutDoc,
                  assistant: widget.assistant,
                  support: _settings,
                  settingsNote: _settings
                      ? '也能用講的改${_owner ? '訂位、' : ''}排班設定（先列出改前、改後，你按確認才改）。'
                      : null,
                  aiLabel: widget.assistant &&
                          widget.membership.role == Role.owner &&
                          _aiLoaded
                      ? (_ai == null
                          ? '內建的 Claude' // 跟 AI 設定同一種說法（試用報告 2026-12-02）
                          : '你的 ${storeAiInfo(_ai!.provider).label}（${_ai!.model}）')
                      : null,
                  onAiSettings: _openAiSettings)
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  itemCount: _turns.length,
                  itemBuilder: (_, i) => _TurnView(
                    turn: _turns[i],
                    assistant: widget.assistant,
                    applying: _applying,
                    onApply: _apply,
                    onDismiss: (t) => setState(() => t.applied = false),
                    onUndo: _openHistory,
                    onSource: _openSource,
                    onSpeak: (t) => voice.speak(t),
                  ),
                ),
        ),
        _Composer(
          controller: _input,
          asking: _asking,
          listening: _listening,
          canListen: _canListen,
          onSend: () => _send(),
          onMic: _listen,
        ),
      ]),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro(
      {required this.suggestions,
      required this.onTap,
      this.about,
      this.assistant = false,
      this.support = false,
      this.settingsNote,
      this.aiLabel,
      this.onAiSettings});
  final List<String> suggestions;
  final ValueChanged<String> onTap;
  final StoreDoc? about;
  final bool assistant;

  /// 公版的掌櫃客服：開場的字換成客服的說法
  final bool support;

  /// 公版：也能改設定、問怎麼用（多一句說明）
  final String? settingsNote;

  /// 老闆才有：目前用誰的 AI（點了到 AI 設定）
  final String? aiLabel;
  final VoidCallback? onAiSettings;
  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.fromLTRB(20, 32, 20, 20),
        children: [
          Icon(
              support
                  ? Icons.support_agent_outlined
                  : assistant
                      ? Icons.auto_awesome_outlined
                      : Icons.forum_outlined,
              size: 36, color: AppColors.primary),
          const SizedBox(height: 12),
          Text(
              about != null
                  ? '問這份文件的內容'
                  : support
                      ? '數字怎麼來的、App 怎麼用，都可以問'
                      : assistant
                      ? '店裡的事、一般問題，都可以問'
                      : '想找什麼資料，直接問',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 6),
          Text(
              support
                  ? '我會查你在 App 看得到的資料，告訴你數字是怎麼來的、是哪幾筆算出來的；App 哪裡不會用、數字對不上也可以問。'
                      '${settingsNote ?? ''}'
                  : assistant && about == null
                  ? '營業額、訂位、班表、進貨、薪資、文件都查得到，只會用你在 App 看得到的資料回答；也可以請它寫文案、翻譯。'
                      '${settingsNote ?? ''}'
                  : '只會用你看得到的文件回答，並告訴你在哪份文件、第幾頁。',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: AppColors.muted,
                  fontSize: AppType.small,
                  height: 1.5)),
          // 示範版不連 AI（試用報告 2026-12-02：固定的答案要講明是示範）
          if (AppConfig.demo) ...[
            const SizedBox(height: 16),
            const DemoNote('示範版不會真的問 AI：只認得下面這幾種問法，回答裡的數字、文件都是範例，不是你店裡的資料。'),
          ],
          if (aiLabel != null) ...[
            const SizedBox(height: 14),
            Center(
              child: TextButton.icon(
                onPressed: onAiSettings,
                icon: Icon(Icons.memory_outlined,
                    size: 16, color: AppColors.muted),
                label: Text('目前用：$aiLabel　·　換 AI',
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.caption)),
              ),
            ),
          ],
          const SizedBox(height: 24),
          for (final s in suggestions)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 14)),
                onPressed: () => onTap(s),
                child: Text(s, style: const TextStyle(fontSize: AppType.body)),
              ),
            ),
        ],
      );
}

class _TurnView extends StatelessWidget {
  const _TurnView(
      {required this.turn,
      required this.onSource,
      required this.onSpeak,
      this.assistant = false,
      this.applying = false,
      this.onApply,
      this.onDismiss,
      this.onUndo});
  final _Turn turn;
  final bool assistant;
  final ValueChanged<DocSource> onSource;
  final ValueChanged<String> onSpeak;

  /// 改設定的建議（公版 AI 助理）
  final bool applying;
  final ValueChanged<_Turn>? onApply, onDismiss;
  final VoidCallback? onUndo;
  @override
  Widget build(BuildContext context) {
    final a = turn.answer;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(left: 48, bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.16),
            borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(AppRadius.md),
                topRight: Radius.circular(AppRadius.md),
                bottomLeft: Radius.circular(AppRadius.md),
                bottomRight: Radius.circular(AppRadius.xs)),
          ),
          child: Text(turn.q,
              style: const TextStyle(fontSize: AppType.body, height: 1.5)),
        ),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(right: 24, bottom: 18),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          decoration: BoxDecoration(
            color: AppColors.card,
            border: Border.all(color: AppColors.line),
            borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(AppRadius.md),
                topRight: Radius.circular(AppRadius.md),
                bottomLeft: Radius.circular(AppRadius.xs),
                bottomRight: Radius.circular(AppRadius.md)),
          ),
          child: a == null && turn.error == null
              ? Row(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: AppColors.primary)),
                  const SizedBox(width: 10),
                  Text(assistant ? '想一下、查資料中…' : '查文件中…',
                      style: TextStyle(
                          color: AppColors.muted, fontSize: AppType.small)),
                ])
              : turn.error != null
                  ? Text(turn.error!,
                      style: TextStyle(
                          color: AppColors.bad, fontSize: AppType.small))
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                          // 示範版的回答是固定的範例：每一則都標出來
                          if (AppConfig.demo) ...[
                            Text(a!.demoLabel ?? '示範回答・數字是範例',
                                style: TextStyle(
                                    color: AppColors.warn,
                                    fontSize: AppType.caption,
                                    fontWeight: AppFont.label)),
                            const SizedBox(height: 6),
                          ],
                          SelectableText(a!.answer,
                              style: const TextStyle(
                                  fontSize: AppType.body, height: 1.6)),
                          // 改設定：做不到的原因、改前 → 改後（按確認才改）
                          for (final s
                              in a.proposal?.skipped ?? const <String>[])
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text('・$s',
                                  style: TextStyle(
                                      color: AppColors.warn,
                                      fontSize: AppType.small)),
                            ),
                          if (turn.hasProposal) ...[
                            const SizedBox(height: 10),
                            AssistProposalCard(
                              changes: a.proposal!.changes,
                              applied: turn.applied,
                              applying: applying,
                              onApply: () => onApply?.call(turn),
                              onDismiss: () => onDismiss?.call(turn),
                              onUndo: () => onUndo?.call(),
                            ),
                          ],
                          if (a.sources.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Wrap(spacing: 6, runSpacing: 6, children: [
                              for (final s in a.sources)
                                _SourceChip(
                                    source: s, onTap: () => onSource(s)),
                            ]),
                          ],
                          Align(
                            alignment: Alignment.centerRight,
                            child: IconButton(
                              tooltip: '唸出來',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => onSpeak(a.answer),
                              icon: Icon(Icons.volume_up_outlined,
                                  size: 18, color: AppColors.muted),
                            ),
                          ),
                        ]),
        ),
      ),
    ]);
  }
}

class _SourceChip extends StatelessWidget {
  const _SourceChip({required this.source, required this.onTap});
  final DocSource source;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final isDoc = source.docId != null;
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
          color: AppColors.cardHigh,
          borderRadius: BorderRadius.circular(AppRadius.sm)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(
            isDoc
                ? Icons.description_outlined
                : source.kind == 'data'
                    ? Icons.insights_outlined
                    : Icons.receipt_long_outlined,
            size: 14,
            color: AppColors.primary),
        const SizedBox(width: 6),
        Flexible(
          child: Text(source.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style:
                  TextStyle(fontSize: AppType.caption, color: AppColors.text)),
        ),
      ]),
    );
    final w = source.quote == null
        ? chip
        : Tooltip(message: '「${source.quote}」', child: chip);
    return isDoc
        ? InkWell(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            onTap: onTap,
            child: w)
        : w;
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.asking,
    required this.listening,
    required this.canListen,
    required this.onSend,
    required this.onMic,
  });
  final TextEditingController controller;
  final bool asking, listening, canListen;
  final VoidCallback onSend, onMic;
  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          decoration: BoxDecoration(
              color: AppColors.bg,
              border: Border(top: BorderSide(color: AppColors.line))),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (listening)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('正在聽…說完會自動送出，再按一次停止',
                    style: TextStyle(
                        color: AppColors.primary, fontSize: AppType.small)),
              ),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  enabled: !asking && !listening,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 500,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => onSend(),
                  decoration: InputDecoration(
                    hintText: canListen ? '打字，或按麥克風用說的' : '打字問（也可以用鍵盤上的麥克風）',
                    counterText: '',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (canListen)
                IconButton.filled(
                  tooltip: listening ? '停止' : '用說的',
                  style: IconButton.styleFrom(
                    backgroundColor:
                        listening ? AppColors.bad : AppColors.primary,
                    foregroundColor: AppColors.onPrimary,
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: asking ? null : onMic,
                  icon: Icon(listening ? Icons.stop : Icons.mic_none),
                ),
              if (canListen) const SizedBox(width: 4),
              IconButton(
                tooltip: '送出',
                style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: asking || listening ? null : onSend,
                icon: asking
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppColors.primary))
                    : Icon(Icons.send, color: AppColors.primary),
              ),
            ]),
          ]),
        ),
      );
}
