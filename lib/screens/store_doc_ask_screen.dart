import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/store_docs.dart';
import '../services/voice.dart' as voice;
import '../theme.dart';
import '../widgets/common.dart';
import 'store_doc_detail_screen.dart';

/// 問資料（ops 0176）：打字或說話問，AI 只用你看得到的文件（＋最近的進貨價格）回答，附上是哪份文件、第幾頁。
/// 「唸出來」打開時，回答會用手機內建的語音唸出來（免費）。
class StoreDocAskScreen extends StatefulWidget {
  const StoreDocAskScreen({super.key, required this.membership, this.aboutDoc});
  final Membership membership;

  /// 從某份文件點「問這份」進來：建議的問題、送出時帶上文件名稱
  final StoreDoc? aboutDoc;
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
      : ['琴酒哪家報價最便宜？', '租約什麼時候要續約？', '哪些東西快到期了？', '製冰機保固到什麼時候？'];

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
      for (final t in _turns.reversed.take(3).toList().reversed)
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
      final a = await _repo.askStoreDocs(widget.membership.storeId,
          about == null ? q : '（關於「${about.title}」）$q', history);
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
            widget.aboutDoc == null ? '問資料' : '問「${widget.aboutDoc!.title}」',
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
                  about: widget.aboutDoc)
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  itemCount: _turns.length,
                  itemBuilder: (_, i) => _TurnView(
                    turn: _turns[i],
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
  const _Intro({required this.suggestions, required this.onTap, this.about});
  final List<String> suggestions;
  final ValueChanged<String> onTap;
  final StoreDoc? about;
  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.fromLTRB(20, 32, 20, 20),
        children: [
          Icon(Icons.forum_outlined, size: 36, color: AppColors.primary),
          const SizedBox(height: 12),
          Text(about == null ? '想找什麼資料，直接問' : '問這份文件的內容',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 6),
          Text('只會用你看得到的文件回答，並告訴你在哪份文件、第幾頁。',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: AppColors.muted,
                  fontSize: AppType.small,
                  height: 1.5)),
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
      {required this.turn, required this.onSource, required this.onSpeak});
  final _Turn turn;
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
                  Text('查文件中…',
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
        Icon(isDoc ? Icons.description_outlined : Icons.receipt_long_outlined,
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
