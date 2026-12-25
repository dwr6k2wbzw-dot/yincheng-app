import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter/material.dart';
import '../app_state.dart';
import '../data/community.dart';
import '../data/tw_districts.dart';
import '../data/models.dart';
import '../data/repository.dart' show friendlyError;
import '../data/store_features.dart';
import '../data/subscription.dart' show termsUrl;
import '../services/open_external.dart';
import '../theme.dart';
import 'community_access.dart';
import '../widgets/common.dart';
import '../widgets/content_width_limit.dart' show saasColumnWidth;
import '../widgets/unsaved_guard.dart';
import 'community_inbox.dart';
import 'community_identity.dart';
import 'community_posts.dart';

/// 螢幕至少這麼寬，動態和訊息並排
const communityWideMin = 1024.0;

/// 掌櫃商圈：加入、店家名片、授權店長、退出（ops 0306 第 1 階段）；動態（需求布告欄）、訊息（邀請制私訊）、
/// 封鎖、檢舉（ops 0310 第 2 階段）。進來時重新問一次資料庫（選單上的狀態可能是舊的）。
class CommunityScreen extends StatefulWidget {
  CommunityScreen({super.key, required this.membership, CommunityApi? api, this.push})
      : api = api ?? CommunityApi.forApp(membership);
  final Membership membership;
  final CommunityApi api;

  /// 點手機通知進來的（ops 0359）：help＝同區有店家缺人，打開同區的徵求；local＝週報，打開同區的動態；
  /// 空字串＝一般的商圈通知，有還沒看的就打開「訊息」。null＝自己從選單進來
  final String? push;
  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen> with WidgetsBindingObserver {
  int _version = 0;
  CommunityStatus? _s;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (mounted && state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final version = ++_version;
    setState(() => _error = null);
    try {
      final s = await widget.api.status(widget.membership.storeId);
      if (!mounted || version != _version) return;
      // 從背景回來時仍可能停在貼文或對話，撤銷授權後連同上層頁面一起更新。
      if (_s?.joined == true && !s.available) {
        notifyCommunityChanged(widget.membership.storeId, CommunityChange.visibility);
      }
      setState(() => _s = s);
      final app = AppScope.of(context);
      if (app.current?.storeId == widget.membership.storeId) app.loadCommunity();
    } catch (_) {
      if (mounted && version == _version) {
        setState(() {
          _s = null;
          _error = '暫時無法確認商圈權限，請重新整理。';
        });
      }
    }
  }

  static String _md(DateTime t) => '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  /// 規範改版：老闆看過新版、按同意（ops 0320 community_rules_accept）
  Future<void> _acceptRules() async {
    final ok = await showCommunityRules(context, agree: true);
    if (ok != true || !mounted) return;
    try {
      await widget.api.acceptRules(widget.membership.storeId, communityRulesVersion);
      if (mounted) showMessage(context, '已經同意新版規範', top: true);
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    Widget body;
    if (_error != null) {
      body = _Center(icon: Icons.wifi_off_outlined, title: '讀不到商圈', text: _error!, action: ('再試一次', _load));
    } else if (s == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (!s.available) {
      body = const _Center(icon: Icons.storefront_outlined, title: '商圈還沒對這家店開放', text: '開放試辦的店家會先看到。');
    } else if (!s.joined) {
      body = s.isOwner
          ? _JoinView(storeId: widget.membership.storeId, status: s, api: widget.api, onDone: _load)
          : const _Center(icon: Icons.storefront_outlined, title: '老闆還沒加入商圈', text: '老闆加入之後，你就可以一起用。');
    } else {
      final api = widget.api, id = widget.membership.storeId;
      // 電腦上（夠寬）：動態和訊息並排成一頁，只剩「動態・訊息」「本店」兩個分頁（12/20 實測）
      final wide = MediaQuery.sizeOf(context).width >= communityWideMin;
      final feed = CommunityFeedView(
          storeId: id,
          api: api,
          onChanged: _load,
          canWrite: s.canWrite,
          category: widget.push == 'help' ? 'help' : null,
          local: widget.push == 'help' || widget.push == 'local');
      final inbox = CommunityInboxView(storeId: id, api: api, onChanged: _load);
      return DefaultTabController(
        key: ValueKey('community-tabs-$wide'),
        length: wide ? 2 : 3,
        initialIndex: !wide && widget.push == '' && s.unread.total > 0 ? 1 : 0,
        child: Scaffold(
          appBar: AppBar(
            title: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.storefront_outlined, color: AppColors.primary, size: 22),
              const SizedBox(width: 9),
              const Flexible(child: Text('掌燈商圈', style: TextStyle(fontWeight: FontWeight.w600, letterSpacing: 1.5))),
            ]),
            centerTitle: true,
            bottom: TabBar(
                indicatorWeight: 2,
                dividerColor: AppColors.line,
                labelStyle: AppFont.base.copyWith(fontSize: AppType.body, fontWeight: FontWeight.w600),
                tabs: [
                  if (wide)
                    Tab(key: const Key('community-tab-feed'), child: _TabLabel('動態・訊息', s.unread.total))
                  else ...[
                    const Tab(key: Key('community-tab-feed'), text: '動態'),
                    Tab(key: const Key('community-tab-inbox'), child: _TabLabel('訊息', s.unread.total)),
                  ],
                  // 本店貼文的新留言也在「訊息」最上面，數字只放一個地方（ops 0359）
                  const Tab(key: Key('community-tab-me'), text: '本店'),
                ]),
          ),
          body: Column(children: [
            if (s.suspendedUntil != null)
              _Notice(
                key: const Key('community-suspended'),
                text: '平台暫停本店在商圈發言到 ${_md(s.suspendedUntil!)}。這段時間可以看，不能發文、留言、傳訊息。有問題可以寫信給我們。',
              )
            else if (!s.rulesOk)
              _Notice(
                key: const Key('community-rules-new'),
                // 這份 App 還是舊的（規範又改了新的一版）：先換新版的 App，不讓人沒看到新版就按同意
                text: s.rulesVersion != communityRulesVersion
                    ? '商圈使用規範更新了。請先重新整理，換成新版的 App，再看一次規範。'
                    : s.isOwner
                        ? '商圈使用規範更新了。同意新版之後，店裡才能繼續發文、留言、傳訊息。'
                        : '商圈使用規範更新了，老闆同意新版之後才能繼續發文、留言、傳訊息。',
                action: s.isOwner && s.rulesVersion == communityRulesVersion ? ('看新版並同意', _acceptRules) : null,
              ),
            Expanded(
              child: TabBarView(children: [
                if (wide)
                  Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(flex: 3, child: feed),
                    VerticalDivider(width: 1, color: AppColors.line),
                    // 右欄就是訊息分頁原本的內容（邀請、對話），分頁名稱已經寫了「訊息」
                    Expanded(flex: 2, child: inbox),
                  ])
                else ...[
                  feed,
                  inbox,
                ],
                _MyStoreView(storeId: id, status: s, api: api, onChanged: _load),
              ]),
            ),
          ]),
        ),
      );
    }
    return Scaffold(appBar: AppBar(title: const Text('掌燈商圈')), body: body);
  }
}

/// 分頁名稱＋未讀數字
class _TabLabel extends StatelessWidget {
  const _TabLabel(this.text, this.count);
  final String text;
  final int count;
  @override
  Widget build(BuildContext context) => Semantics(
        label: count > 0 ? '$text，$count 則未讀' : text,
        excludeSemantics: true,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(text),
          if (count > 0) ...[
            const SizedBox(width: 6),
            Container(
              constraints: const BoxConstraints(minWidth: 18),
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(color: AppColors.seal, borderRadius: BorderRadius.circular(9)),
              child: Text(count > 99 ? '99+' : '$count',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: AppType.caption, fontWeight: FontWeight.w600)),
            ),
          ],
        ]),
      );
}

class _Center extends StatelessWidget {
  const _Center({required this.icon, required this.title, required this.text, this.action});
  final IconData icon;
  final String title;
  final String text;
  final (String, VoidCallback)? action;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 40, color: AppColors.muted),
              const SizedBox(height: 16),
              Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Text(text, textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
              if (action != null) ...[
                const SizedBox(height: 20),
                OutlinedButton(onPressed: action!.$2, child: Text(action!.$1)),
              ],
            ]),
          ),
        ),
      );
}

/// 名片的四個欄位（加入、編輯共用）
class _CardFields extends StatefulWidget {
  const _CardFields({required this.initial, required this.onChanged, this.problems = const {}, this.areaNote});
  final CommunityCard initial;
  final ValueChanged<CommunityCard> onChanged;
  final Map<String, String> problems;

  /// 選好區之後多說一句（加入時：這一區有幾家店）
  final String? Function(String area)? areaNote;
  @override
  State<_CardFields> createState() => _CardFieldsState();
}

class _CardFieldsState extends State<_CardFields> {
  late final _name = TextEditingController(text: widget.initial.name);
  late final (String, String)? _split = splitTwArea(widget.initial.area);
  late String? _city = _split?.$1;
  late String? _district = _split?.$2;

  /// 舊名片的區域對不上選單時，沒重選前照舊保留原本的字
  late final String _legacyArea = _split == null ? widget.initial.area.trim() : '';
  String get _areaText => _city != null && _district != null ? '$_city$_district' : (_city == null ? _legacyArea : '');
  late final _intro = TextEditingController(text: widget.initial.intro ?? '');
  late String _kind = widget.initial.kind;

  void _emit() => widget.onChanged(CommunityCard(name: _name.text, area: _areaText, kind: _kind, intro: _intro.text));

  @override
  void dispose() {
    _name.dispose();
    _intro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.problems;
    // 區域沒選時用選單的說法；有選但資料庫不收時照原本的訊息
    final areaError = p['area'] == null ? null : (_areaText.isEmpty ? '請選縣市和區' : p['area']);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        key: const Key('community-name'),
        controller: _name,
        maxLength: 20,
        onChanged: (_) => _emit(),
        decoration: InputDecoration(labelText: '對外店名', errorText: p['name']),
      ),
      const SizedBox(height: 8),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: DropdownButtonFormField<String>(
            key: const Key('community-city'),
            initialValue: _city,
            isExpanded: true,
            menuMaxHeight: 360,
            decoration: InputDecoration(labelText: '縣市', errorText: areaError != null && _city == null ? areaError : null),
            items: [for (final c in twDistricts.keys) DropdownMenuItem(value: c, child: Text(c))],
            onChanged: (v) {
              setState(() {
                _city = v;
                _district = null;
              });
              _emit();
            },
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: DropdownButtonFormField<String>(
            // 換縣市時整個重建，選項才會跟著換
            key: ValueKey('community-district-$_city'),
            initialValue: _district,
            isExpanded: true,
            menuMaxHeight: 360,
            decoration: InputDecoration(labelText: '區', errorText: areaError != null && _city != null ? areaError : null),
            items: [for (final d in twDistricts[_city] ?? const <String>[]) DropdownMenuItem(value: d, child: Text(d))],
            onChanged: _city == null
                ? null
                : (v) {
                    setState(() => _district = v);
                    _emit();
                  },
          ),
        ),
      ]),
      if (areaError == null)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: Text(
              _legacyArea.isNotEmpty && _city == null
                  ? '目前名片寫的是「$_legacyArea」，選好縣市和區就會換成新的寫法。'
                  : '${_areaText.isEmpty ? '' : widget.areaNote?.call(_areaText) ?? ''}只放到區，別家店看不到地址。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.5)),
        ),
      const SizedBox(height: 12),
      Text('類型', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final e in communityKinds.entries)
          ChoiceChip(
            key: Key('community-kind-${e.key}'),
            label: Text(e.value),
            selected: _kind == e.key,
            onSelected: (_) {
              setState(() => _kind = e.key);
              _emit();
            },
          ),
      ]),
      if (p['kind'] != null) FieldNote(p['kind']!),
      const SizedBox(height: 16),
      TextField(
        key: const Key('community-intro'),
        controller: _intro,
        maxLength: 40,
        onChanged: (_) => _emit(),
        decoration: InputDecoration(labelText: '一句話介紹（可以不填）', errorText: p['intro']),
      ),
    ]);
  }
}

bool _sameCard(CommunityCard a, CommunityCard b) =>
    a.name.trim() == b.name.trim() && a.area == b.area && a.kind == b.kind && (a.intro ?? '').trim() == (b.intro ?? '').trim();

/// 還沒加入（老闆）：先看商圈能做什麼、附近有幾家店，再去做名片（老闆 2026-12-23：原本一進來就是一張要填的表）
class _JoinView extends StatelessWidget {
  const _JoinView({required this.storeId, required this.status, required this.api, required this.onDone});
  final String storeId;
  final CommunityStatus status;
  final CommunityApi api;
  final Future<void> Function() onDone;

  static const _uses = [
    (Icons.event_available_outlined, '臨時缺人，問附近的店', '三天內要用人，同區的店會收到通知。'),
    (Icons.handshake_outlined, '找店一起做活動', '聯名套餐、市集、互相放傳單。'),
    (Icons.coffee_maker_outlined, '器材讓出、找二手', '製冰機、磨豆機、桌椅杯盤。'),
    (Icons.forum_outlined, '私訊別家老闆', '對方接受邀請才會開始聊。'),
  ];

  // 範例貼文：讓老闆看到貼文長什麼樣子，不是真的店
  static final _sample = CommunityPost(
      id: 'sample',
      category: 'help',
      title: '週六晚上缺一位內場支援',
      body: '會切菜和備料就可以，供餐。',
      status: 'open',
      createdAt: zgNow().subtract(const Duration(minutes: 20)),
      mine: false,
      store: const CommunityStoreRef(name: '範例小館', area: '台北市大同區', kind: 'restaurant'),
      need: const CommunityNeed(time: '18:00–23:00', people: 1, pay: '時薪 220'));

  Future<void> _start(BuildContext context) async {
    final joined = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => _JoinForm(storeId: storeId, status: status, api: api)));
    if (joined != true) return;
    if (context.mounted) showMessage(context, '加入了，其他店家現在看得到你的名片', top: true);
    await onDone();
  }

  @override
  Widget build(BuildContext context) {
    final area = twAreaOf(status.card?.area) ?? twAreaOf(status.address);
    final near = area == null ? 0 : status.storesNear(area), total = status.storeCount;
    final short = area == null ? '' : CommunityCard(name: '', area: area, kind: '').shortArea;
    final (title, sub) = total == 0
        ? ('商圈剛開始，你是第一家', '之後加入的店都看得到你。')
        : near > 0
            ? ('$short已經有 $near 家店', '整個商圈有 $total 家。缺人手、找合作，直接問附近的店。')
            : area != null
                ? ('$short你是第一家', '整個商圈有 $total 家店，缺人手、找合作都可以直接問。')
                : ('商圈裡有 $total 家店', '缺人手、找合作，直接問附近的店。');
    return Column(children: [
      Expanded(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                CommunityStreet(lit: near > 0 ? near : (area == null ? total : 0)),
                const SizedBox(height: 20),
                Text(title,
                    key: const Key('community-join-count'),
                    style: const TextStyle(fontSize: AppType.display, fontWeight: FontWeight.w600, height: 1.3)),
                const SizedBox(height: 6),
                Text(sub, style: TextStyle(color: AppColors.muted, height: 1.55)),
                const SizedBox(height: 24),
                for (final (icon, name, note) in _uses)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(icon, color: AppColors.primary, size: 24),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
                          const SizedBox(height: 2),
                          Text(note, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
                        ]),
                      ),
                    ]),
                  ),
                const SizedBox(height: 6),
                Text('貼文大概長這樣（範例）', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                const SizedBox(height: 10),
                ExcludeSemantics(child: CommunityPostCard(storeId: storeId, api: api, post: _sample)),
                const SizedBox(height: 20),
                Text('別家店只看得到你的名片和你發的內容，營收、薪資、客人資料都不會出現。加入後隨時可以退出。',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.6)),
              ]),
            ),
          ),
        ),
      ),
      Container(
        width: double.infinity,
        decoration: BoxDecoration(color: AppColors.bg, border: Border(top: BorderSide(color: AppColors.line))),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
            child: Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: FilledButton(
                    key: const Key('community-join-start'),
                    style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 48)),
                    onPressed: () => _start(context),
                    child: const Text('做一張名片，加入商圈')),
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// 做名片、同意規則、加入
class _JoinForm extends StatefulWidget {
  const _JoinForm({required this.storeId, required this.status, required this.api});
  final String storeId;
  final CommunityStatus status;
  final CommunityApi api;
  @override
  State<_JoinForm> createState() => _JoinFormState();
}

class _JoinFormState extends State<_JoinForm> {
  // 店名、區域、類型先照店家資料帶好（之前加入過的用原本那張名片）
  late final CommunityCard _first = widget.status.card ??
      CommunityCard(
          name: widget.status.storeName.length <= 20 ? widget.status.storeName : '',
          area: twAreaOf(widget.status.address) ?? '',
          kind: communityKindOf(StoreFeatures.ofStore(widget.storeId).storeKind));
  late CommunityCard _card = _first;
  Map<String, String> _problems = const {};
  bool _agree = false;
  bool _agreeMissing = false;
  bool _busy = false;
  String? _error; // 加入不了的原因，寫在按鈕上面

  Future<void> _join() async {
    final problems = communityCardProblems(name: _card.name, area: _card.area, kind: _card.kind, intro: _card.intro);
    setState(() {
      _problems = problems;
      _agreeMissing = !_agree;
      _error = problems.isEmpty ? null : '名片有地方還沒填好，看上面的紅字。';
    });
    if (problems.isNotEmpty || !_agree) return;
    setState(() => _busy = true);
    try {
      await widget.api.join(widget.storeId,
          name: _card.name, area: _card.area, kind: _card.kind, intro: _card.intro, rulesVersion: communityRulesVersion);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  String? _areaNote(String area) {
    final n = widget.status.storesNear(area);
    final short = CommunityCard(name: '', area: area, kind: '').shortArea;
    return n > 0 ? '$short已經有 $n 家店。' : '$short你是第一家。';
  }

  @override
  Widget build(BuildContext context) => UnsavedGuard(
        busy: _busy,
        dirty: () => !_sameCard(_card, _first),
        child: Scaffold(
          appBar: AppBar(title: const Text('做一張名片')),
          body: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  CommunityIdentity(card: _card, preview: true),
                  const SizedBox(height: 12),
                  Text('其他店家只看得到名片和你主動分享的內容。店內營運資料不會公開。',
                      style: TextStyle(color: AppColors.muted, height: 1.5, fontSize: AppType.small)),
                  const SizedBox(height: 20),
                  _CardFields(
                      initial: _card,
                      problems: _problems,
                      areaNote: _areaNote,
                      onChanged: (c) => setState(() {
                            _card = c;
                            _error = null;
                            if (_problems.isNotEmpty) {
                              _problems = communityCardProblems(name: c.name, area: c.area, kind: c.kind, intro: c.intro);
                            }
                          })),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    key: const Key('community-agree'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _agree,
                    onChanged: (v) => setState(() {
                      _agree = v ?? false;
                      if (_agree) _agreeMissing = false;
                    }),
                    title: Text.rich(
                        TextSpan(children: [
                          const TextSpan(text: '我讀過'),
                          WidgetSpan(
                            alignment: PlaceholderAlignment.baseline,
                            baseline: TextBaseline.alphabetic,
                            child: InkWell(
                              onTap: () => showCommunityRules(context),
                              child: Text('商圈使用規範',
                                  style: TextStyle(
                                      color: AppColors.primary,
                                      fontSize: AppType.small,
                                      height: 1.5,
                                      decoration: TextDecoration.underline,
                                      decorationColor: AppColors.primary)),
                            ),
                          ),
                          const TextSpan(text: '，同意名片和我發的內容給其他加入的店家看到。'),
                        ]),
                        style: const TextStyle(fontSize: AppType.small, height: 1.5)),
                  ),
                  if (_agreeMissing) const FieldNote('要先同意商圈使用規範'),
                  const SizedBox(height: 16),
                  CommunityProblem(_error),
                  FilledButton(
                    key: const Key('community-join'),
                    onPressed: _busy ? null : _join,
                    child: Text(_busy ? '加入中…' : '加入商圈'),
                  ),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// 商圈使用規範（版本 [communityRulesVersion]，ops 0359）：重點在這裡，完整條文是條款頁的 legal/community.html，兩邊一起改。
/// agree：規範改版時給老闆按「同意新版」，回傳 true＝按了同意
const communityRulesPoints = [
  '商圈是店家互相幫忙的地方：找人手、找合作、二手器材、分享經驗。貼文、留言、私訊都以「店」的名義發出。',
  '別家店只看得到你的名片、你發的貼文和留言，以及你傳給對方的私訊。營收、薪資、員工、成本、帳務、訂位、客人資料都不會出現在商圈。',
  '貼文可以改，改過的會標「改過」；改之前的內容，只有平台處理檢舉時看得到。沒寫日期的徵求，30 天後自動收起來。',
  '三天內要用人的徵求，會馬上通知同區打開通知的店。通知只寫「同區有店家三天內缺人」，不寫店名；一家店一天最多一次。',
  '文字和照片都不要放客人、員工或其他人的個資。拍照先避開單據、班表及人臉，不要轉貼別家店私下告訴你的事。',
  '不要跟同業約定售價、一起漲價、分配客人或地區，這可能違反公平交易法。',
  '商圈不經手交易。二手器材、人手支援、合作，請雙方自己確認、自己負責。',
  '私訊要對方接受邀請才能開始；對方婉拒後 30 天內不能再邀。私訊只有雙方看得到，平台只在被檢舉時看被檢舉的那一則。',
  '夥伴店功能開放之後：兩家店都同意，客滿時才會在訂位頁推薦對方，任一方隨時可以停。這只是推薦，由客人自己決定；不能約定價格或分配客人，也看不到對方的客人是誰。',
  '不發廣告洗版、不騷擾、不詐騙。三家店檢舉同一則會先隱藏；違規的內容平台會下架，並可以暫停店家發言最多 30 天，嚴重的移出商圈。',
  '刪掉的內容 30 天後永久刪除，被下架的 180 天後刪除。手機通知預設關，不寫店名和內容。老闆隨時可以退出。',
];

/// 這一版新增的是哪幾點（從 0 數）：請老闆同意新版時上面標「新增」
const communityRulesNew = {2, 3, 8};

Future<bool?> showCommunityRules(BuildContext context, {bool agree = false}) => showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(agree ? '商圈使用規範（新版）' : '商圈使用規範', style: const TextStyle(fontSize: AppType.heading)),
          Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(agree ? '共 ${communityRulesPoints.length} 點，這次多了 ${communityRulesNew.length} 點' : '共 ${communityRulesPoints.length} 點',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            TextButton.icon(
              key: const Key('community-rules-full'),
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => openExternal(termsUrl('legal/community.html')),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('看完整規範'),
            ),
          ]),
        ]),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(right: 12), // 電腦上的捲軸不要壓到字
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final (i, t) in communityRulesPoints.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(width: 28, child: Text('${i + 1}.', style: TextStyle(color: AppColors.muted, height: 1.6))),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        if (agree && communityRulesNew.contains(i))
                          const Padding(padding: EdgeInsets.only(top: 2, bottom: 4), child: CommunityTag('新增', strong: true)),
                        Text(t, style: const TextStyle(height: 1.6)),
                      ]),
                    ),
                  ]),
                ),
            ]),
          ),
        ),
        actions: agree
            ? [
                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('稍後')),
                FilledButton(key: const Key('community-rules-agree'), onPressed: () => Navigator.pop(c, true), child: const Text('同意新版')),
              ]
            : [TextButton(onPressed: () => Navigator.pop(c), child: const Text('知道了'))],
      ),
    );

/// 商圈最上面的提示條（被平台暫停、規範改版還沒同意）
class _Notice extends StatelessWidget {
  const _Notice({super.key, required this.text, this.action});
  final String text;
  final (String, Future<void> Function())? action;
  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.cardHigh,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: saasColumnWidth),
              child: Row(children: [
                Icon(Icons.info_outline, color: AppColors.warn, size: 20),
                const SizedBox(width: 10),
                Expanded(child: Text(text, style: const TextStyle(fontSize: AppType.small, height: 1.5))),
                if (action != null) ...[
                  const SizedBox(width: 8),
                  FilledButton.tonal(key: const Key('community-rules-open'), onPressed: action!.$2, child: Text(action!.$1)),
                ],
              ]),
            ),
          ),
        ),
      );
}

/// 本店：名片、哪些店長能用、規則、退出
class _MyStoreView extends StatefulWidget {
  const _MyStoreView({required this.storeId, required this.status, required this.api, required this.onChanged});
  final String storeId;
  final CommunityStatus status;
  final CommunityApi api;
  final Future<void> Function() onChanged;
  @override
  State<_MyStoreView> createState() => _MyStoreViewState();
}

class _MyStoreViewState extends State<_MyStoreView> {
  late bool _push = widget.status.pushOn;
  bool _pushBusy = false;

  /// 這個帳號的商圈手機通知（預設關；ops 0320）
  Future<void> _setPush(bool on) async {
    setState(() {
      _pushBusy = true;
      _push = on;
    });
    try {
      await widget.api.setPush(on);
      if (mounted) showMessage(context, on ? '有新的商圈訊息會通知你' : '商圈不會再通知你');
      await widget.onChanged();
    } catch (e) {
      if (!mounted) return;
      setState(() => _push = !on);
      showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _pushBusy = false);
    }
  }

  @override
  void didUpdateWidget(covariant _MyStoreView old) {
    super.didUpdateWidget(old);
    if (old.status != widget.status) {
      if (!_pushBusy) _push = widget.status.pushOn;
    }
  }

  Future<void> _permissions() async {
    if (!widget.status.isOwner) return;
    await Navigator.of(context).push(MaterialPageRoute(
      settings: const RouteSettings(name: '/settings/store/permissions'),
      builder: (_) => _OwnerAccess(storeId: widget.storeId, api: widget.api),
    ));
    if (mounted) await widget.onChanged();
  }

  Future<void> _edit() async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false, // 往下滑會跳過「還沒儲存」的提醒
      builder: (_) => _EditCardSheet(storeId: widget.storeId, card: widget.status.card!, api: widget.api),
    );
    if (saved == true) {
      if (mounted) showMessage(context, '名片改好了');
      await widget.onChanged();
    }
  }

  Future<void> _myPosts() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('我發的貼文')),
        body: CommunityFeedView(storeId: widget.storeId, api: widget.api, onChanged: widget.onChanged, mine: true),
      ),
    ));
    await widget.onChanged();
  }

  Future<void> _blocked() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => _BlockedScreen(storeId: widget.storeId, api: widget.api),
    ));
  }

  Future<void> _leave() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('退出掌燈商圈？'),
        content: const Text('名片和本店的貼文會馬上下架，其他店家看不到你；已有的對話留給對方看，但不能再傳。重新加入時，舊貼文不會自動恢復。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.bad),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.leave(widget.storeId);
      if (mounted) showMessage(context, '已經退出商圈');
      await widget.onChanged();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.status.card!;
    final owner = widget.status.isOwner;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 40), children: [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: saasColumnWidth),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            CommunityIdentity(card: c, onEdit: _edit),
            if (owner) ...[
              const SizedBox(height: 16),
              SectionCard(
                padding: EdgeInsets.zero,
                child: _TileInk(ListTile(
                  key: const Key('community-access-settings'),
                  leading: Icon(Icons.admin_panel_settings_outlined, color: AppColors.primary),
                  title: const Text('哪些店長也能用商圈'),
                  subtitle: const Text('前往店內權限設定，僅老闆可管理'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _permissions,
                )),
              ),
            ],
            const SizedBox(height: 24),
            SectionCard(
              padding: EdgeInsets.zero,
              child: _TileInk(Column(children: [
                ListTile(
                  key: const Key('community-my-posts'),
                  leading: const Icon(Icons.article_outlined),
                  title: const Text('我發的貼文'),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (widget.status.unread.comments > 0) ...[
                      Text('${widget.status.unread.comments} 則新留言', style: TextStyle(color: AppColors.text, fontSize: AppType.small)),
                      const SizedBox(width: 6),
                      const CommunityDot(),
                      const SizedBox(width: 4),
                    ],
                    const Icon(Icons.chevron_right),
                  ]),
                  onTap: _myPosts,
                ),
                if (widget.status.pushAvailable) ...[
                  Divider(height: 1, indent: 56, color: AppColors.line),
                  SwitchListTile(
                    key: const Key('community-push'),
                    secondary: const Icon(Icons.notifications_outlined),
                    title: const Text('手機通知'),
                    subtitle: Text('有人找你、回你，或同區的店三天內缺人，會馬上通知；每週一早上說同區有幾則新貼文。通知不寫店名和內容。這支手機要先在「我的帳號 → 手機通知」打開。',
                        style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
                    value: _push,
                    onChanged: _pushBusy ? null : _setPush,
                  ),
                ],
                Divider(height: 1, indent: 56, color: AppColors.line),
                ListTile(
                  key: const Key('community-blocked'),
                  leading: const Icon(Icons.block),
                  title: const Text('封鎖的店家'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _blocked,
                ),
                Divider(height: 1, indent: 56, color: AppColors.line),
                ListTile(
                  leading: const Icon(Icons.menu_book_outlined),
                  title: const Text('商圈使用規範'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => showCommunityRules(context),
                ),
              ])),
            ),
            if (owner) ...[
              const SizedBox(height: 32),
              OutlinedButton(
                key: const Key('community-leave'),
                style: OutlinedButton.styleFrom(foregroundColor: AppColors.bad, side: BorderSide(color: AppColors.line)),
                onPressed: _leave,
                child: const Text('退出商圈'),
              ),
            ],
          ]),
        ),
      ),
    ]);
  }
}

class _EditCardSheet extends StatefulWidget {
  const _EditCardSheet({required this.storeId, required this.card, required this.api});
  final String storeId;
  final CommunityCard card;
  final CommunityApi api;
  @override
  State<_EditCardSheet> createState() => _EditCardSheetState();
}

class _EditCardSheetState extends State<_EditCardSheet> {
  late CommunityCard _card = widget.card;
  Map<String, String> _problems = const {};
  bool _busy = false;
  String? _error; // 存不起來的原因，寫在按鈕上面

  bool get _dirty =>
      !_sameCard(_card, widget.card) || _hours.text.trim() != (widget.card.hours ?? '') || _ig.text.trim() != (widget.card.ig ?? '');

  // 營業時間、IG（ops 0334，可以不填）
  late final _hours = TextEditingController(text: widget.card.hours ?? '');
  late final _ig = TextEditingController(text: widget.card.ig ?? '');

  @override
  void dispose() {
    _hours.dispose();
    _ig.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final problems = {
      ...communityCardProblems(name: _card.name, area: _card.area, kind: _card.kind, intro: _card.intro),
      ...communityCardMoreProblems(hours: _hours.text, ig: _ig.text),
    };
    setState(() {
      _problems = problems;
      _error = problems.isEmpty ? null : '有地方還沒填好，看上面的紅字。';
    });
    if (problems.isNotEmpty) return;
    setState(() => _busy = true);
    try {
      await widget.api.saveCard(widget.storeId, name: _card.name, area: _card.area, kind: _card.kind, intro: _card.intro);
      final igNow = _ig.text.trim().replaceFirst(RegExp('^@'), '');
      if (_hours.text.trim() != (widget.card.hours ?? '') || igNow != (widget.card.ig ?? '')) {
        await widget.api.saveCardMore(widget.storeId, hours: _hours.text, ig: igNow, expect: (widget.card.hours, widget.card.ig));
      }
      notifyCommunityChanged(widget.storeId, CommunityChange.posts);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => UnsavedGuard(
      busy: _busy,
      dirty: () => _dirty,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 8, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SheetTitle('編輯名片'),
            const SizedBox(height: 12),
            _CardFields(initial: _card, problems: _problems, onChanged: (c) => _card = c),
            const SizedBox(height: 4),
            TextField(
              key: const Key('community-hours'),
              controller: _hours,
              maxLength: 24,
              decoration: InputDecoration(labelText: '營業時間（可以不填）', hintText: '18:00–02:00，週一休', errorText: _problems['hours']),
            ),
            const SizedBox(height: 4),
            TextField(
              key: const Key('community-ig'),
              controller: _ig,
              maxLength: 31,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(labelText: 'IG 帳號（可以不填）', prefixText: '@', hintText: 'your.shop', errorText: _problems['ig']),
            ),
            const SizedBox(height: 12),
            CommunityProblem(_error),
            FilledButton(
              key: const Key('community-save'),
              onPressed: _busy ? null : _save,
              child: Text(_busy ? '儲存中…' : '儲存'),
            ),
          ]),
        ),
      ));
}

/// 卡片裡的列表列：自己帶一層透明 Material，按下去的水波紋才畫得出來，也不會蓋過卡片底色。
class _TileInk extends StatelessWidget {
  const _TileInk(this.child);
  final Widget child;
  @override
  Widget build(BuildContext context) => Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        clipBehavior: Clip.antiAlias,
        child: child,
      );
}

/// 封鎖的店家：解除封鎖
class _BlockedScreen extends StatefulWidget {
  const _BlockedScreen({required this.storeId, required this.api});
  final String storeId;
  final CommunityApi api;
  @override
  State<_BlockedScreen> createState() => _BlockedScreenState();
}

class _BlockedScreenState extends State<_BlockedScreen> {
  List<CommunityBlocked>? _list;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = await widget.api.blocks(widget.storeId);
      if (mounted) {
        setState(() {
          _list = l;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  Future<void> _unblock(CommunityBlocked b) async {
    try {
      await changeCommunityBlock(widget.api, widget.storeId, b.cid, false);
      if (mounted) showMessage(context, '已解除封鎖 ${b.name}');
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _list;
    Widget body;
    if (_error != null && l == null) {
      body = communityLoadError(_error!, _load);
    } else if (l == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (l.isEmpty) {
      body = const CommunityNotice(icon: Icons.block, title: '沒有封鎖任何店家', text: '在店家名片或對話的 ⋯ 可以封鎖。封鎖後雙方互相看不到，也不能私訊。');
    } else {
      body = ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
        communityColumn(SectionCard(
          padding: EdgeInsets.zero,
          child: Column(children: [
            for (final (i, b) in l.indexed) ...[
              if (i > 0) Divider(height: 1, color: AppColors.line),
              ListTile(
                title: Text(b.name),
                trailing: TextButton(key: Key('community-unblock-${b.cid}'), onPressed: () => _unblock(b), child: const Text('解除封鎖')),
              ),
            ],
          ]),
        )),
      ]);
    }
    return Scaffold(appBar: AppBar(title: const Text('封鎖的店家')), body: body);
  }
}

/// 獨立的店內權限頁。進入時以最新老闆身分重讀，不使用商圈頁的快照。
class _OwnerAccess extends StatefulWidget {
  const _OwnerAccess({required this.storeId, required this.api});
  final String storeId;
  final CommunityApi api;
  @override
  State<_OwnerAccess> createState() => _OwnerAccessState();
}

class _OwnerAccessState extends State<_OwnerAccess> {
  List<CommunityManager>? _list;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final s = await widget.api.status(widget.storeId);
      if (!mounted) return;
      setState(() {
        final allowed = s.available && s.joined && s.isOwner;
        _list = allowed ? s.managers : null;
        _error = allowed ? null : '只有已加入的店家老闆能管理權限。';
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _list = null;
          _error = '無法確認店內權限，請稍後再試。';
        });
      }
    }
  }

  Future<void> _save(CommunityManager m, bool value) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.api.setDelegate(widget.storeId, m.userId, value);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) await _load();
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('店內權限設定')),
        body: _error != null
            ? communityLoadError(_error!, _load)
            : _list == null
                ? const Center(child: CircularProgressIndicator())
                : ListView(padding: const EdgeInsets.all(20), children: [
                    communityColumn(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const Text('商圈使用權限', style: TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Text('這份名單只有本店老闆看得到。開啟後，該店長能代表店家發文、私訊及編輯名片。', style: TextStyle(color: AppColors.muted, height: 1.6)),
                      const SizedBox(height: 20),
                      if (_list!.isEmpty) const Text('目前沒有可授權的店長。'),
                      for (final m in _list!)
                        SwitchListTile(
                          key: Key('community-mgr-${m.userId}'),
                          title: Text(m.name),
                          subtitle: Text(m.on ? '已授權' : '未授權'),
                          value: m.on,
                          onChanged: _saving ? null : (v) => _save(m, v),
                        ),
                    ])),
                  ]),
      );
}
