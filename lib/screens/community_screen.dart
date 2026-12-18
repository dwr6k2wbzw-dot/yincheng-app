import 'package:flutter/material.dart';
import '../app_state.dart';
import '../data/community.dart';
import '../data/models.dart';
import '../data/repository.dart' show friendlyError;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/content_width_limit.dart' show saasColumnWidth;

/// 掌櫃商圈（ops 0305 第 1 階段）：加入、店家名片、授權店長、退出。
/// 動態、訊息兩個分頁先佔位，第 2 階段才有內容。進來時重新問一次資料庫（選單上的狀態可能是舊的）。
class CommunityScreen extends StatefulWidget {
  CommunityScreen({super.key, required this.membership, CommunityApi? api}) : api = api ?? CommunityApi.forApp(membership);
  final Membership membership;
  final CommunityApi api;
  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen> {
  CommunityStatus? _s;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final s = await widget.api.status(widget.membership.storeId);
      if (!mounted) return;
      setState(() => _s = s);
      final app = AppScope.of(context);
      if (app.current?.storeId == widget.membership.storeId) app.loadCommunity();
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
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
      return DefaultTabController(
        length: 3,
        initialIndex: 2,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('掌櫃商圈'),
            bottom: const TabBar(tabs: [Tab(text: '動態'), Tab(text: '訊息'), Tab(text: '本店')]),
          ),
          body: TabBarView(children: [
            const _Center(icon: Icons.dynamic_feed_outlined, title: '動態還在準備中', text: '開放後，加入的店家可以在這裡找人手、找合作、問問題。'),
            const _Center(icon: Icons.forum_outlined, title: '訊息還在準備中', text: '開放後，店家之間可以在這裡私訊。'),
            _MyStoreView(storeId: widget.membership.storeId, status: s, api: widget.api, onChanged: _load),
          ]),
        ),
      );
    }
    return Scaffold(appBar: AppBar(title: const Text('掌櫃商圈')), body: body);
  }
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
  const _CardFields({required this.initial, required this.onChanged, this.problems = const {}});
  final CommunityCard initial;
  final ValueChanged<CommunityCard> onChanged;
  final Map<String, String> problems;
  @override
  State<_CardFields> createState() => _CardFieldsState();
}

class _CardFieldsState extends State<_CardFields> {
  late final _name = TextEditingController(text: widget.initial.name);
  late final _area = TextEditingController(text: widget.initial.area);
  late final _intro = TextEditingController(text: widget.initial.intro ?? '');
  late String _kind = widget.initial.kind;

  void _emit() => widget.onChanged(CommunityCard(name: _name.text, area: _area.text, kind: _kind, intro: _intro.text));

  @override
  void dispose() {
    _name.dispose();
    _area.dispose();
    _intro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.problems;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        key: const Key('community-name'),
        controller: _name,
        maxLength: 20,
        onChanged: (_) => _emit(),
        decoration: InputDecoration(labelText: '對外店名', errorText: p['name']),
      ),
      const SizedBox(height: 8),
      TextField(
        key: const Key('community-area'),
        controller: _area,
        maxLength: 12,
        onChanged: (_) => _emit(),
        decoration: InputDecoration(labelText: '區域', helperText: '只填到區，不放地址', errorText: p['area']),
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

/// 第一次進來（老闆）：做名片、同意規則、加入
class _JoinView extends StatefulWidget {
  const _JoinView({required this.storeId, required this.status, required this.api, required this.onDone});
  final String storeId;
  final CommunityStatus status;
  final CommunityApi api;
  final Future<void> Function() onDone;
  @override
  State<_JoinView> createState() => _JoinViewState();
}

class _JoinViewState extends State<_JoinView> {
  late CommunityCard _card = widget.status.card ??
      CommunityCard(name: widget.status.storeName.length <= 20 ? widget.status.storeName : '', area: '', kind: 'bar');
  Map<String, String> _problems = const {};
  bool _agree = false;
  bool _agreeMissing = false;
  bool _busy = false;

  Future<void> _join() async {
    final problems = communityCardProblems(name: _card.name, area: _card.area, kind: _card.kind, intro: _card.intro);
    setState(() {
      _problems = problems;
      _agreeMissing = !_agree;
    });
    if (problems.isNotEmpty || !_agree) return;
    setState(() => _busy = true);
    try {
      await widget.api.join(widget.storeId,
          name: _card.name, area: _card.area, kind: _card.kind, intro: _card.intro, rulesVersion: widget.status.rulesVersion);
      if (mounted) showMessage(context, '加入了，其他店家現在看得到你的名片');
      await widget.onDone();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('先做一張店家名片。其他店只看得到這張名片和你發的內容，看不到你店裡的營收、員工或帳務。',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.55)),
              const SizedBox(height: 20),
              _CardFields(initial: _card, problems: _problems, onChanged: (c) => _card = c),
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
                title: Text.rich(TextSpan(children: [
                  const TextSpan(text: '我讀過'),
                  WidgetSpan(
                    alignment: PlaceholderAlignment.baseline,
                    baseline: TextBaseline.alphabetic,
                    child: InkWell(
                      onTap: () => showCommunityRules(context),
                      child: Text('商圈使用規則', style: TextStyle(color: AppColors.primary, decoration: TextDecoration.underline)),
                    ),
                  ),
                  const TextSpan(text: '，同意名片和我發的內容給其他加入的店家看到。'),
                ]), style: const TextStyle(fontSize: AppType.small, height: 1.5)),
              ),
              if (_agreeMissing) const FieldNote('要先同意商圈使用規則'),
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('community-join'),
                onPressed: _busy ? null : _join,
                child: Text(_busy ? '加入中…' : '加入商圈'),
              ),
            ]),
          ),
        ),
      );
}

/// 商圈使用規則（試辦版；正式條文第 4 階段補上）
Future<void> showCommunityRules(BuildContext context) => showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('商圈使用規則（試辦版）'),
        content: const SingleChildScrollView(
          child: Text(
            '1. 商圈是店家之間互相幫忙的地方：找人手、找合作、二手設備、經驗交流。\n\n'
            '2. 其他店只看得到你的名片和你發的內容。你的營收、薪資、員工、成本、帳務不會出現在商圈。\n\n'
            '3. 不要放客人或員工的個人資料，也不要轉貼別家店私下告訴你的事。\n\n'
            '4. 不發廣告洗版、不騷擾、不詐騙。違規的內容平台會下架，情況嚴重的店家會被移出商圈。\n\n'
            '5. 你隨時可以退出。退出後名片會下架。',
            style: TextStyle(height: 1.6),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('知道了'))],
      ),
    );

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
  late List<CommunityManager> _managers = widget.status.managers;
  final _busyUsers = <String>{};

  @override
  void didUpdateWidget(covariant _MyStoreView old) {
    super.didUpdateWidget(old);
    if (old.status != widget.status) _managers = widget.status.managers;
  }

  Future<void> _toggle(CommunityManager m, bool on) async {
    setState(() {
      _busyUsers.add(m.userId);
      _managers = [for (final x in _managers) x.userId == m.userId ? x.copyWith(on: on) : x];
    });
    try {
      await widget.api.setDelegate(widget.storeId, m.userId, on);
      // 重讀上一層的狀態：切到別的分頁再回來時，開關會照存好的資料畫，不會跳回舊值。
      await widget.onChanged();
    } catch (e) {
      if (!mounted) return;
      setState(() => _managers = [for (final x in _managers) x.userId == m.userId ? x.copyWith(on: !on) : x]);
      showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busyUsers.remove(m.userId));
    }
  }

  Future<void> _edit() async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _EditCardSheet(storeId: widget.storeId, card: widget.status.card!, api: widget.api),
    );
    if (saved == true) {
      if (mounted) showMessage(context, '名片改好了');
      await widget.onChanged();
    }
  }

  Future<void> _leave() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('退出掌櫃商圈？'),
        content: const Text('名片會馬上下架，其他店家看不到你。之後想回來可以重新加入。'),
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
            SectionCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: AppColors.cardHigh,
                    child: Text(c.name.isEmpty ? '店' : c.name.characters.first,
                        style: TextStyle(color: AppColors.primary, fontSize: AppType.heading, fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(c.name, style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text('${c.shortArea}　${c.kindLabel}', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                    ]),
                  ),
                  TextButton(key: const Key('community-edit'), onPressed: _edit, child: const Text('編輯')),
                ]),
                if (c.intro != null) ...[
                  const SizedBox(height: 12),
                  Text(c.intro!, style: const TextStyle(height: 1.5)),
                ],
              ]),
            ),
            if (owner) ...[
              const SizedBox(height: 24),
              Text('哪些店長也能用商圈', style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontWeight: FontWeight.w500)),
              const SizedBox(height: 8),
              SectionCard(
                padding: EdgeInsets.zero,
                child: _managers.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text('這家店還沒有店長。正職和兼職不能用商圈。',
                            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                      )
                    : _TileInk(Column(children: [
                        for (final m in _managers)
                          SwitchListTile(
                            key: Key('community-mgr-${m.userId}'),
                            title: Text(m.name),
                            subtitle: Text(m.on ? '可以發文、私訊、改名片' : '看不到商圈',
                                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                            value: m.on,
                            onChanged: _busyUsers.contains(m.userId) ? null : (v) => _toggle(m, v),
                          ),
                      ])),
              ),
            ],
            const SizedBox(height: 24),
            SectionCard(
              padding: EdgeInsets.zero,
              child: _TileInk(ListTile(
                leading: const Icon(Icons.menu_book_outlined),
                title: const Text('商圈使用規則'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showCommunityRules(context),
              )),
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

  Future<void> _save() async {
    final problems = communityCardProblems(name: _card.name, area: _card.area, kind: _card.kind, intro: _card.intro);
    setState(() => _problems = problems);
    if (problems.isNotEmpty) return;
    setState(() => _busy = true);
    try {
      await widget.api.saveCard(widget.storeId, name: _card.name, area: _card.area, kind: _card.kind, intro: _card.intro);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, friendlyError(e), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(20, 8, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SheetTitle('編輯名片'),
            const SizedBox(height: 12),
            _CardFields(initial: _card, problems: _problems, onChanged: (c) => _card = c),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('community-save'),
              onPressed: _busy ? null : _save,
              child: Text(_busy ? '儲存中…' : '儲存'),
            ),
          ]),
        ),
      );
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
