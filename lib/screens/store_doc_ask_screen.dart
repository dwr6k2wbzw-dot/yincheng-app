import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/assistant.dart';
import '../data/data_changes.dart';
import '../data/help_topics.dart';
import '../data/member_perms.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/store_docs.dart';
import '../data/store_features.dart';
import '../data/start_todo.dart' show markStaffingConfirmed;
import '../data/support_ticket.dart';
import '../services/slip_scan.dart' show dataUrlBytes, pickSlipImage;
import '../services/voice.dart' as voice;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/demo_notice.dart';
import '../widgets/xiao_zhanggui.dart';
import 'assistant_chat_screen.dart';
import 'ai_hub_screen.dart';
import 'booked_impact.dart';
import 'platform_wishes_screen.dart';
import 'store_doc_detail_screen.dart';

/// 問資料（ops 0176）：打字或說話問，AI 只用你看得到的文件（＋最近的進貨價格）回答，附上是哪份文件、第幾頁。
/// 「唸出來」打開時，回答會用手機內建的語音唸出來（免費）。
///
/// AI 助理（ops 0180，老闆 2026-12-01）：同一個畫面，[assistant] 打開時改問 Edge Function assistant——
/// 店裡的任何資料（營業額、訂位、班表、進貨、薪資、文件…，只查得到自己在 App 看得到的）或一般問題。
/// 只有老闆、店長（data/assistant.dart 的 canUseAssistant）；其他成員在資料庫裡照舊只問文件。
///
/// 公版（老闆 2026-12-08「AI 助理只留一個入口」）：原本訂位設定、排班條件裡的「用講的改」收進這裡——
/// 說要改訂位、排班設定（老闆、店長），回答下面列出改前 → 改後，按「確認套用」才改，右上角「最近的修改」可以整筆改回去；
/// 問「怎麼用 App」照說明（help_topics.dart）回答。兩家店照舊：只問資料，訂位設定裡的「用講的改」留著。
///
/// 掌櫃客服（第 1 輪 B，老闆 2026-12-15）：公版改名「掌櫃客服」，開場四個問題照目前的分頁排，
/// 問的時候帶 [screen]（從哪個分頁打開），客服先照那一頁回答。
///
/// 掌櫃客服第 3 輪（老闆 2026-12-15，只在公版 [_settings]）：拿掉「唸出來」和麥克風；
/// 可以附照片、截圖（一題最多 3 張，有附圖的每問一次算一次 AI 次數）；
/// 做不到、壞掉的，客服幫你寫需求單（功能／問題），你看過、可以改，按「送出」才寄到平台。
class StoreDocAskScreen extends StatefulWidget {
  const StoreDocAskScreen(
      {super.key,
      required this.membership,
      this.aboutDoc,
      this.assistant = false,
      this.screen,
      this.draft,
      this.saas = AppConfig.selfSignup,
      this.pickImage});
  final Membership membership;

  /// 公版：可以用講的改訂位、排班設定，問「怎麼用 App」照說明回答（測試可以直接打開）
  final bool saas;

  /// 從某份文件點「問這份」進來：建議的問題、送出時帶上文件名稱
  final StoreDoc? aboutDoc;

  /// AI 助理模式（問任何資料＋一般問題）
  final bool assistant;

  /// 公版：從哪個分頁打開（總覽、營收、帳務…），問的時候帶給客服
  final String? screen;

  /// 先放進輸入框的字（說明搜尋不到時帶過來，按送出才問）
  final String? draft;

  /// 掌櫃客服附圖時選圖（回 data URL，取消回 null）；沒給＝從手機相簿選（測試可以換掉）
  final Future<String?> Function()? pickImage;

  @override
  State<StoreDocAskScreen> createState() => _StoreDocAskScreenState();
}

class _Turn {
  _Turn(this.q, {this.images = const []});
  final String q;

  /// 這一題附的圖（data URL），只顯示在自己那一則、不再送一次
  final List<String> images;
  DocAnswer? answer;
  String? error;

  /// 改設定的建議：null＝還沒決定、true＝套用了、false＝不用
  bool? applied;

  bool get hasProposal => answer?.proposal?.changes.isNotEmpty ?? false;

  // 需求單（第 3 輪）：可以改種類、標題、內容；sent：null＝還沒決定、true＝送出了、false＝不用送
  String ticketKind = wishKindFeature;
  TextEditingController? ticketTitle, ticketBody;
  String? ticketTitleError, ticketBodyError;
  bool? ticketSent;
  bool ticketSending = false;

  bool get hasTicket => answer?.ticket != null;

  /// 拿到回答時把需求單放進可以改的欄位
  void setAnswer(DocAnswer a) {
    answer = a;
    final t = a.ticket;
    if (t == null) return;
    ticketKind = t.kind;
    ticketTitle = TextEditingController(text: t.title);
    ticketBody = TextEditingController(text: t.body);
  }

  void dispose() {
    ticketTitle?.dispose();
    ticketBody?.dispose();
  }
}

class _StoreDocAskScreenState extends State<StoreDocAskScreen> {
  late final _input = TextEditingController(text: widget.draft);
  final _scroll = ScrollController();
  final List<_Turn> _turns = [];
  bool _asking = false;
  bool _applying = false;
  bool _listening = false;
  bool _speak = false;
  final bool _canListen = voice.speechInputSupported();

  /// 掌櫃客服：還沒送出的附圖（data URL）
  final List<String> _images = [];
  bool _picking = false;

  Repository get _repo => AppScope.of(context).repo;

  /// 公版的 AI 助理：可以改設定、照說明回答
  bool get _settings =>
      widget.assistant && widget.saas && widget.aboutDoc == null;
  bool get _owner => widget.membership.role == Role.owner;

  /// 公版的正職、兼職（ops 0286）：只問 App 怎麼用：不附圖、不改設定、不寫需求單（後台也擋）
  /// 排班那一塊是店長以上才轉去改排班（雲端那邊也會再問 shift_manage_ok；GPT CR-AI-07）
  bool get _shiftOk => widget.membership.inArea('schedule')?.isManager ?? false;

  /// 訂位設定一樣（ops 0374）：雲端那邊也會再問 booking_manage_ok
  bool get _bookingOk => widget.membership.inArea('reservations')?.isManager ?? false;
  bool get _helpOnly => _settings && supportHelpOnly(widget.membership, saas: widget.saas);

  /// 新店前 7 天：開場的問題換成「怎麼開始」（看店的建立時間）
  bool _isNew = false;
  bool _newLoaded = false;

  /// 唸出來、麥克風：掌櫃客服拿掉（第 3 輪），兩家店、問文件照舊
  bool get _voice => !_settings;

  /// 附照片、截圖：只有掌櫃客服（示範版也放，讓老闆預覽時點得到；示範版不讀圖，回一句說明）
  bool get _canAttach => _settings && !_helpOnly;

  List<String> get _suggestions => widget.aboutDoc != null
      ? ['這份的重點是什麼？', '什麼時候到期？', '有哪些要注意的條款？']
      : _settings
          ? supportQuestions(
              screen: widget.screen, owner: _owner, isNew: _isNew, role: _helpOnly ? widget.membership.role : null,
              pos: AppScope.of(context).isPosMode(widget.membership.storeId))
          : widget.assistant
              ? [
                  '每週三平均營業額多少？',
                  // 成本率的名字照店型叫（公版咖啡廳＝飲品；兩家店照舊＝酒水）
                  '這個月${costGroupNames(StoreFeatures.ofStore(widget.membership.storeId).storeKind).drink}成本率多少？',
                  '明天有幾組訂位？',
                  '這週誰上班？',
                  '幫我寫一則今晚的 IG 限動文案'
                ]
              : ['琴酒哪家報價最便宜？', '租約什麼時候要續約？', '哪些東西快到期了？', '製冰機保固到什麼時候？'];

  // AI 助理：目前用誰的 AI（只有老闆讀得到設定；店長不顯示）。
  // 公版拿掉「App 用我的金鑰」（老闆 2026-12-16），不顯示「目前用：… · 換 AI」
  StoreAiSetting? _ai;
  bool _aiLoaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_settings && !_helpOnly && !_newLoaded) {
      _newLoaded = true;
      _loadNew();
    }
    if (!AppConfig.selfSignup &&
        widget.assistant &&
        !_aiLoaded &&
        widget.membership.role == Role.owner) {
      _aiLoaded = true;
      _loadAi();
    }
  }

  Future<void> _loadNew() async {
    try {
      final at = await _repo.storeCreatedAt(widget.membership.storeId);
      if (mounted && isNewStore(at)) setState(() => _isNew = true);
    } catch (_) {/* 讀不到就照一般的問題 */}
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
    for (final t in _turns) {
      t.dispose();
    }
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
    final images = _canAttach ? List<String>.of(_images) : const <String>[];
    if ((q.isEmpty && images.isEmpty) || _asking) return;
    voice.stopSpeaking();
    final history = [
      for (final t
          in _turns.reversed.take(widget.assistant ? 6 : 3).toList().reversed)
        if (t.answer != null)
          (questionWithImageNote(t.q, t.images.length), _historyText(t)),
    ];
    final turn = _Turn(q, images: images);
    setState(() {
      _images.clear();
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
      final asked = q.isEmpty ? imageOnlyQuestion : q;
      final text = about == null ? asked : '（關於「${about.title}」）$asked';
      final a = widget.assistant
          ? await _repo.askAssistant(widget.membership.storeId, text, history,
              routes: _settings && !_helpOnly ? ['booking', if (_shiftOk) 'shift', 'fix'] : const [],
              help: _settings
                  ? helpForAi(
                      pos: AppScope.of(context).isPosMode(widget.membership.storeId),
                      community: AppScope.of(context).community.available)
                  : null,
              screen: _settings ? widget.screen : null,
              tickets: _settings && !_helpOnly,
              images: [for (final i in images) assistantImage(i)],
              docId: about?.id)
          : await _repo.askStoreDocs(widget.membership.storeId, text, history, docId: about?.id);
      if (!mounted) return;
      setState(() => turn.setAnswer(a));
      if (_speak && _voice) voice.speak(a.answer);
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
    if (t.hasTicket) {
      return '${a.answer}\n${supportTicketHistoryNote(t.ticketTitle!.text, t.ticketSent)}';
    }
    if (!t.hasProposal) return a.answer;
    return [
      a.answer,
      for (final c in a.proposal!.changes)
        '・${c.label}：${c.beforeText} → ${c.afterText}',
      switch (t.applied) {
        true => a.target == 'fix' ? '（已修正）' : '（已套用）',
        false => a.target == 'fix' ? '（沒有修正）' : '（沒有套用）',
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
        if (!await applyBookingChanges(context, _repo, store, t.q, a.proposal!.changes)) return;
      } else if (a.target == 'fix') {
        // 客服修正支出、科目的大項（ops 0269；只有老闆）：本月損益、帳務跟著重讀
        await _repo.applySupportFix(store, t.q, a.proposal!.changes);
        markOverviewDataChanged();
      } else {
        await _repo.applyShiftAssist(store, t.q, a.proposal!.changes);
        await markStaffingConfirmed(store);
        markOverviewDataChanged(); // AI 可能改了每天的人數：新手待辦跟著重讀
      }
      markSettingsChanged(); // 已經打開過的訂位、班表分頁重讀
      if (!mounted) return;
      setState(() => t.applied = true);
      showMessage(
          context,
          switch (a.target) {
            'booking' => '改好了，客人重新整理訂位頁就看得到',
            'fix' => _fixDone(a.proposal!.changes),
            _ => '改好了，下次自動排班就照新的設定',
          },
          top: true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  /// 附照片、截圖（掌櫃客服）：從相簿選一張，最多 3 張
  Future<void> _addImage() async {
    if (_picking || _images.length >= supportImageMax) return;
    setState(() => _picking = true);
    try {
      final url = await (widget.pickImage ?? () => pickSlipImage(fromLibrary: true))();
      if (!mounted || url == null) return;
      setState(() {
        if (_images.length < supportImageMax) _images.add(url);
      });
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  /// 送出客服寫的需求單：先檢查，存好再通知平台（通知不等、失敗也不管）
  Future<void> _sendTicket(_Turn t) async {
    final title = t.ticketTitle!.text.trim(), body = t.ticketBody!.text.trim();
    final (te, be) = validateSupportTicket(title, body);
    setState(() {
      t.ticketTitleError = te;
      t.ticketBodyError = be;
    });
    if (te != null || be != null || t.ticketSending) return;
    final store = widget.membership.storeId;
    // 先拿好 repo：存好時就算他已經離開這頁，通知也照樣寄
    final repo = _repo;
    setState(() => t.ticketSending = true);
    try {
      final id = await repo.createSupportTicket(store,
          kind: t.ticketKind, title: title, body: body, screen: t.answer!.ticket!.screen);
      unawaited(repo.notifyTicket(store, id).catchError((_) {}));
      if (!mounted) return;
      setState(() => t.ticketSent = true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => t.ticketSending = false);
    }
  }

  /// 修正完的提示：營收改日期、大項各自講
  static String _fixDone(List<AssistChange> changes) {
    final day = changes.any((c) => c.op == 'revenue_date');
    final cat = changes.any((c) => c.op != 'revenue_date');
    if (day && cat) return '改好了，營收和本月損益已經重新算';
    if (day) return '改好了，營收已經移到正確的日期';
    return '改好了，本月損益已經照新的大項算';
  }

  void _openTickets() => Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlatformWishesScreen(membership: widget.membership)));

  /// 最近用 AI 改的：訂位、排班放在一起
  Future<void> _openHistory() async {
    final store = widget.membership.storeId;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (_) => AssistHistorySheet(sources: [
        // 掌櫃：用講的改，24 小時內才能在這裡改回去（第 2 階段 B，ops 0271）；兩家店的訂位、排班不限
        if (_bookingOk)
          AssistHistorySource(
              label: '訂位',
              load: () => _repo.bookingAssistHistory(store),
              undo: _repo.undoBookingAssist,
              undoHours: widget.saas ? 24 : null),
        AssistHistorySource(
            label: '排班',
            load: () => _repo.shiftAssistHistory(store),
            undo: _repo.undoShiftAssist,
            undoHours: widget.saas ? 24 : null),
        if (_owner)
          AssistHistorySource(
              label: '修正',
              load: () => _repo.supportFixHistory(store),
              undo: _repo.undoSupportFix,
              undoHours: 24),
      ]),
    );
    markSettingsChanged(); // 可能改回去了
    if (_owner) markOverviewDataChanged(); // 支出的大項、營收的日期改回去：總覽、本月損益重讀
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
          if (_settings && !_helpOnly)
            appBarAction(
                key: const Key('ai-history'),
                icon: Icons.history,
                label: '最近的修改',
                onPressed: _openHistory),
          if (_voice && narrow)
            IconButton(
              tooltip: _speak ? '唸出來：開' : '唸出來：關',
              onPressed: () {
                setState(() => _speak = !_speak);
                if (!_speak) voice.stopSpeaking();
              },
              icon: Icon(_speak ? Icons.volume_up : Icons.volume_off_outlined,
                  color: _speak ? AppColors.primary : AppColors.muted),
            )
          else if (_voice)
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
                  helpOnly: _helpOnly,
                  settingsNote: _settings && !_helpOnly
                      ? '也能用講的改${_bookingOk ? '訂位、' : ''}排班設定，確認後才套用。'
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
                    saas: widget.saas,
                    applying: _applying,
                    onApply: _apply,
                    onDismiss: (t) => setState(() => t.applied = false),
                    onUndo: _openHistory,
                    onSource: _openSource,
                    onSpeak: _voice ? (t) => voice.speak(t) : null,
                    onTicketKind: (t, k) => setState(() => t.ticketKind = k),
                    onTicketSend: _sendTicket,
                    onTicketSkip: (t) => setState(() => t.ticketSent = false),
                    onTickets: _openTickets,
                  ),
                ),
        ),
        _Composer(
          controller: _input,
          asking: _asking,
          listening: _listening,
          canListen: _voice && _canListen,
          voiceHint: _voice,
          onSend: () => _send(),
          onMic: _listen,
          images: _canAttach ? _images : null,
          picking: _picking,
          onAddImage: _addImage,
          onRemoveImage: (i) => setState(() => _images.removeAt(i)),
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
      this.helpOnly = false,
      this.aiLabel,
      this.onAiSettings});
  final List<String> suggestions;
  final ValueChanged<String> onTap;
  final StoreDoc? about;
  final bool assistant;

  /// 公版的小掌櫃（AI 客服）：開場換成小掌櫃的動畫和客服的說法
  final bool support;

  /// 公版：也能改設定、問怎麼用（多一句說明）
  final String? settingsNote;

  /// 公版的正職、兼職：只教 App 怎麼用
  final bool helpOnly;

  /// 老闆才有：目前用誰的 AI（點了到 AI 設定）
  final String? aiLabel;
  final VoidCallback? onAiSettings;
  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.fromLTRB(20, 32, 20, 20),
        children: [
          // 小掌櫃（老闆 2026-12-15）：掌櫃 logo 的小人坐在辦公椅上打電腦；兩家店、問文件照舊用圖示
          if (support)
            const Center(child: XiaoZhanggui(width: 128))
          else
            Icon(assistant ? Icons.auto_awesome_outlined : Icons.forum_outlined,
                size: 36, color: AppColors.primary),
          const SizedBox(height: 12),
          Text(
              about != null
                  ? '問這份文件的內容'
                  : support && helpOnly
                      ? 'App 怎麼用，都可以問'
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
              support && helpOnly
                  ? '可以問班表、交接怎麼用。查店內數字、改設定或回報問題請找老闆、店長。'
                  : support
                  ? '只使用你看得到的資料回答。'
                      '${settingsNote ?? ''}'
                  : assistant && about == null
                  ? '可查你有權查看的店內資料，也能寫文案、翻譯。'
                      '${settingsNote ?? ''}'
                  : '只使用你看得到的文件回答，並附出處和頁碼。',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: AppColors.muted,
                  fontSize: AppType.small,
                  height: 1.5)),
          // 示範版不連 AI（試用報告 2026-12-02：固定的答案要講明是示範）
          if (AppConfig.demo) ...[
            const SizedBox(height: 16),
            const DemoNote('示範版僅支援下列問法，使用範例資料，不連線至 AI。'),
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
      this.onSpeak,
      this.assistant = false,
      this.saas = false,
      this.applying = false,
      this.onApply,
      this.onDismiss,
      this.onUndo,
      this.onTicketKind,
      this.onTicketSend,
      this.onTicketSkip,
      this.onTickets});
  final _Turn turn;
  final bool assistant;

  /// 掌櫃（公版）：訂位、排班的建議卡也寫「24 小時內可以改回去」
  final bool saas;
  final ValueChanged<DocSource> onSource;

  /// 每則回答的「唸出來」；null＝不放（掌櫃客服）
  final ValueChanged<String>? onSpeak;

  /// 需求單（掌櫃客服第 3 輪）
  final void Function(_Turn, String)? onTicketKind;
  final ValueChanged<_Turn>? onTicketSend, onTicketSkip;
  final VoidCallback? onTickets;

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
          child: turn.images.isEmpty
              ? Text(turn.q,
                  style: const TextStyle(fontSize: AppType.body, height: 1.5))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      for (final i in turn.images) _Thumb(dataUrl: i, size: 72),
                    ]),
                    if (turn.q.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(turn.q,
                          style: const TextStyle(
                              fontSize: AppType.body, height: 1.5)),
                    ],
                  ]),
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
                              // 掌櫃客服修正支出的大項（ops 0269）
                              verb: a.target == 'fix' ? '修正' : '套用',
                              // 掌櫃的訂位、排班也是 24 小時內才能改回去（第 2 階段 B）
                              note: a.target == 'fix' || saas
                                  ? '按確認才會改，24 小時內可以改回去'
                                  : null,
                            ),
                          ],
                          // 客服寫好的需求單：看過、可以改，按「送出」才寄
                          if (turn.hasTicket) ...[
                            const SizedBox(height: 10),
                            _TicketCard(
                              turn: turn,
                              onKind: (k) => onTicketKind?.call(turn, k),
                              onSend: () => onTicketSend?.call(turn),
                              onSkip: () => onTicketSkip?.call(turn),
                              onList: () => onTickets?.call(),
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
                          if (onSpeak != null)
                            Align(
                              alignment: Alignment.centerRight,
                              child: IconButton(
                                tooltip: '唸出來',
                                visualDensity: VisualDensity.compact,
                                onPressed: () => onSpeak!(a.answer),
                                icon: Icon(Icons.volume_up_outlined,
                                    size: 18, color: AppColors.muted),
                              ),
                            )
                          else
                            const SizedBox(height: 4),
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
    this.voiceHint = true,
    this.images,
    this.picking = false,
    this.onAddImage,
    this.onRemoveImage,
  });
  final TextEditingController controller;
  final bool asking, listening, canListen;
  final VoidCallback onSend, onMic;

  /// 提示字講不講麥克風（掌櫃客服不講）
  final bool voiceHint;

  /// 掌櫃客服：還沒送出的附圖；null＝不能附圖（兩家店、問文件、示範版）
  final List<String>? images;
  final bool picking;
  final VoidCallback? onAddImage;
  final ValueChanged<int>? onRemoveImage;

  @override
  Widget build(BuildContext context) {
    final imgs = images;
    final full = imgs != null && imgs.length >= supportImageMax;
    return SafeArea(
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
          // 附的圖：小縮圖，右上角 ✕ 拿掉；有圖時說明會算 AI 次數（老闆選的）
          if (imgs != null && imgs.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final (i, url) in imgs.indexed)
                        Stack(clipBehavior: Clip.none, children: [
                          _Thumb(dataUrl: url, size: 56),
                          Positioned(
                            top: -10,
                            right: -10,
                            child: IconButton(
                              key: Key('support-image-remove-$i'),
                              tooltip: '拿掉這張',
                              visualDensity: VisualDensity.compact,
                              style: IconButton.styleFrom(
                                  backgroundColor: AppColors.cardHigh,
                                  minimumSize: const Size(28, 28),
                                  padding: EdgeInsets.zero),
                              onPressed: asking
                                  ? null
                                  : () => onRemoveImage?.call(i),
                              icon: Icon(Icons.close,
                                  size: 16, color: AppColors.text),
                            ),
                          ),
                        ]),
                    ]),
                    const SizedBox(height: 6),
                    Text('有附圖片的問題，每問一次算一次 AI 次數',
                        style: TextStyle(
                            color: AppColors.muted,
                            fontSize: AppType.caption)),
                  ]),
            ),
          Row(children: [
            if (imgs != null) ...[
              IconButton(
                key: const Key('support-add-image'),
                tooltip: full ? '最多附 $supportImageMax 張' : '附照片、截圖',
                style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: asking || picking || full ? null : onAddImage,
                icon: Icon(Icons.add_photo_alternate_outlined,
                    color: full ? AppColors.muted : AppColors.primary),
              ),
              const SizedBox(width: 4),
            ],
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
                  hintText: imgs != null
                      ? '打字問，或附照片、截圖'
                      : !voiceHint
                          ? '打字問'
                          : canListen
                              ? '打字，或按麥克風用說的'
                              : '打字問（也可以用鍵盤上的麥克風）',
                  counterText: '',
                  isDense: true,
                  // 公版：跟旁邊的按鈕一樣高（原本只有一行字高，字貼著上下邊、不好點；驗收 2026-12-22）
                  contentPadding: AppConfig.selfSignup ? const EdgeInsets.symmetric(horizontal: 14, vertical: 12) : null,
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
}

/// 附的圖的小縮圖（圓角、裁成正方形）
class _Thumb extends StatelessWidget {
  const _Thumb({required this.dataUrl, required this.size});
  final String dataUrl;
  final double size;
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Image.memory(dataUrlBytes(dataUrl),
            width: size,
            height: size,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => Container(
                width: size,
                height: size,
                color: AppColors.cardHigh,
                child: Icon(Icons.image_outlined,
                    size: 20, color: AppColors.muted))),
      );
}

/// 客服寫好的需求單（掌櫃客服第 3 輪）：種類（功能／問題）、標題、內容都可以改，按「送出」才寄到平台
class _TicketCard extends StatelessWidget {
  const _TicketCard({
    required this.turn,
    required this.onKind,
    required this.onSend,
    required this.onSkip,
    required this.onList,
  });
  final _Turn turn;
  final ValueChanged<String> onKind;
  final VoidCallback onSend, onSkip, onList;

  @override
  Widget build(BuildContext context) {
    final sent = turn.ticketSent;
    final busy = turn.ticketSending;
    final head = Row(children: [
      Icon(Icons.assignment_outlined, size: 18, color: AppColors.primary),
      const SizedBox(width: 6),
      const Text('需求單',
          style: TextStyle(
              fontWeight: AppFont.heading, fontSize: AppType.body)),
    ]);
    if (sent == true) {
      return SectionCard(
        key: const Key('ticket-card'),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          head,
          const SizedBox(height: 8),
          Text('${wishKindLabel(turn.ticketKind)}・${turn.ticketTitle!.text.trim()}',
              style: const TextStyle(height: 1.45)),
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.check_circle, size: 18, color: AppColors.good),
            const SizedBox(width: 6),
            Expanded(
              child: Text('已送出，我們回覆後你會收到通知',
                  style: TextStyle(
                      color: AppColors.good, fontSize: AppType.small)),
            ),
          ]),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
                key: const Key('ticket-list'),
                onPressed: onList,
                child: const Text('看送過的需求單')),
          ),
        ]),
      );
    }
    if (sent == false) {
      return SectionCard(
        key: const Key('ticket-card'),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          head,
          const SizedBox(height: 8),
          Text('沒有送出',
              style:
                  TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ]),
      );
    }
    return SectionCard(
      key: const Key('ticket-card'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        head,
        const SizedBox(height: 4),
        Text('可先修改，按「送出」後才會寄出。',
            style: TextStyle(
                color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, children: [
          for (final k in const [wishKindFeature, wishKindBug])
            ChoiceChip(
              key: Key('ticket-kind-$k'),
              label: Text(wishKindLabel(k)),
              selected: turn.ticketKind == k,
              onSelected: busy ? null : (_) => onKind(k),
            ),
        ]),
        const SizedBox(height: 10),
        TextField(
          key: const Key('ticket-title'),
          controller: turn.ticketTitle,
          enabled: !busy,
          maxLength: supportTicketTitleMax,
          decoration: InputDecoration(
              labelText: '標題', errorText: turn.ticketTitleError),
        ),
        const SizedBox(height: 4),
        TextField(
          key: const Key('ticket-body'),
          controller: turn.ticketBody,
          enabled: !busy,
          minLines: 3,
          maxLines: 8,
          maxLength: supportTicketBodyMax,
          decoration: InputDecoration(
              labelText: '內容',
              alignLabelWithHint: true,
              errorText: turn.ticketBodyError),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: FilledButton(
              key: const Key('ticket-send'),
              onPressed: busy ? null : onSend,
              child: Text(busy ? '送出中…' : '送出'),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
              key: const Key('ticket-skip'),
              onPressed: busy ? null : onSkip,
              child: const Text('不用送')),
        ]),
      ]),
    );
  }
}
