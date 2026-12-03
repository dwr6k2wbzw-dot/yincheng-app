import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/store_docs.dart';
import '../data/store_features.dart';
import '../services/voice.dart' as voice;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/demo_notice.dart';
import 'store_ai_screen.dart';
import 'store_doc_detail_screen.dart';

/// 問資料（ops 0176）：打字或說話問，AI 只用你看得到的文件（＋最近的進貨價格）回答，附上是哪份文件、第幾頁。
/// 「唸出來」打開時，回答會用手機內建的語音唸出來（免費）。
///
/// AI 助理（ops 0180，老闆 2026-12-01）：同一個畫面，[assistant] 打開時改問 Edge Function assistant——
/// 店裡的任何資料（營業額、訂位、班表、進貨、薪資、文件…，只查得到自己在 App 看得到的）或一般問題。
/// 只有老闆、店長（data/assistant.dart 的 canUseAssistant）；其他成員在資料庫裡照舊只問文件。
class StoreDocAskScreen extends StatefulWidget {
  const StoreDocAskScreen(
      {super.key, required this.membership, this.aboutDoc, this.assistant = false});
  final Membership membership;

  /// 從某份文件點「問這份」進來：建議的問題、送出時帶上文件名稱
  final StoreDoc? aboutDoc;

  /// AI 助理模式（問任何資料＋一般問題）
  final bool assistant;

  @override
  State<StoreDocAskScreen> createState() => _StoreDocAskScreenState();
}

class _Turn {
  _Turn(this.q);
  final String q;
  DocAnswer? answer;
  String? error;
}

class _StoreDocAskScreenState extends State<StoreDocAskScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<_Turn> _turns = [];
  bool _asking = false;
  bool _listening = false;
  bool _speak = false;
  final bool _canListen = voice.speechInputSupported();

  Repository get _repo => AppScope.of(context).repo;

  List<String> get _suggestions => widget.aboutDoc != null
      ? ['這份的重點是什麼？', '什麼時候到期？', '有哪些要注意的條款？']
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
    if (widget.assistant && !_aiLoaded && widget.membership.role == Role.owner) {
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
        builder: (_) => StoreAiScreen(membership: widget.membership)));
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
      for (final t in _turns.reversed.take(widget.assistant ? 6 : 3).toList().reversed)
        if (t.answer != null) (t.q, t.answer!.answer),
    ];
    final turn = _Turn(q);
    setState(() {
      _turns.add(turn);
      _input.clear();
      _asking = true;
    });
    _toBottom();
    final about = widget.aboutDoc;
    try {
      final text = about == null ? q : '（關於「${about.title}」）$q';
      final a = widget.assistant
          ? await _repo.askAssistant(widget.membership.storeId, text, history)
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
    return Scaffold(
      appBar: AppBar(
        title: Text(
            widget.aboutDoc != null
                ? '問「${widget.aboutDoc!.title}」'
                : widget.assistant
                    ? 'AI 助理'
                    : '問資料',
            overflow: TextOverflow.ellipsis),
        actions: [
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
      this.aiLabel,
      this.onAiSettings});
  final List<String> suggestions;
  final ValueChanged<String> onTap;
  final StoreDoc? about;
  final bool assistant;

  /// 老闆才有：目前用誰的 AI（點了到 AI 設定）
  final String? aiLabel;
  final VoidCallback? onAiSettings;
  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.fromLTRB(20, 32, 20, 20),
        children: [
          Icon(assistant ? Icons.auto_awesome_outlined : Icons.forum_outlined,
              size: 36, color: AppColors.primary),
          const SizedBox(height: 12),
          Text(
              about != null
                  ? '問這份文件的內容'
                  : assistant
                      ? '店裡的事、一般問題，都可以問'
                      : '想找什麼資料，直接問',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 6),
          Text(
              assistant && about == null
                  ? '營業額、訂位、班表、進貨、薪資、文件都查得到，只會用你在 App 看得到的資料回答；也可以請它寫文案、翻譯。'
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
                icon: Icon(Icons.memory_outlined, size: 16, color: AppColors.muted),
                label: Text('目前用：$aiLabel　·　換 AI',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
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
      this.assistant = false});
  final _Turn turn;
  final bool assistant;
  final ValueChanged<DocSource> onSource;
  final ValueChanged<String> onSpeak;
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
                                style: TextStyle(color: AppColors.warn, fontSize: AppType.caption, fontWeight: AppFont.label)),
                            const SizedBox(height: 6),
                          ],
                          SelectableText(a!.answer,
                              style: const TextStyle(
                                  fontSize: AppType.body, height: 1.6)),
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
            size: 14, color: AppColors.primary),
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
