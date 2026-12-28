import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/install_hint.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/read_only.dart';
import '../widgets/stale_dialog.dart';
import 'kiosk_pair_screen.dart' show tabletHomeFirst;
import 'kiosk_setup_sheet.dart';
import 'push_settings_screen.dart' show signOutWithCleanup;

/// 店裡的平板（老闆 2026-12-28，ops 0384；只在公版）：給店裡平板用的公用帳號，不用 Email、不用密碼。
/// 加一台、改名字、解除、改退出密碼都在這裡（只有老闆；店長看得到有哪幾台）。
/// 設定 →「店裡的平板」、打卡「開始使用」、出勤管理「平板」都是同一份。
class StoreTabletsScreen extends StatelessWidget {
  const StoreTabletsScreen({super.key, required this.membership});
  final Membership membership;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('店裡的平板')),
        body: StoreTabletsView(membership: membership),
      );
}

class StoreTabletsView extends StatefulWidget {
  const StoreTabletsView({super.key, required this.membership});
  final Membership membership;
  @override
  State<StoreTabletsView> createState() => _StoreTabletsViewState();
}

typedef _Data = ({
  List<KioskInfo> tablets,
  Map<String, TabletUse> uses,
  bool pin
});

class _StoreTabletsViewState extends State<StoreTabletsView> {
  Future<_Data>? _future;

  Membership get m => widget.membership;
  bool get _owner => m.role == Role.owner;
  Repository get _repo => AppScope.of(context).repo;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
  }

  Future<_Data> _load() async {
    final repo = _repo;
    final r = await Future.wait<Object>([
      repo.kiosks(m.storeId),
      repo.kioskPairedUses(m.storeId),
      repo.kioskExitPinStatus(m.storeId)
    ]);
    return (
      tablets: [
        for (final k in r[0] as List<KioskInfo>)
          if (k.active) k
      ],
      uses: r[1] as Map<String, TabletUse>,
      pin: r[2] as bool,
    );
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _future = _load();
    });
  }

  Future<void> _add() async {
    await Navigator.of(context).push(MaterialPageRoute<bool>(
        builder: (_) => AddTabletScreen(membership: m)));
    _reload();
  }

  String _nameOf(KioskInfo k) => k.accountName ?? k.name;

  /// 用配對碼設的寫用途；以前用 Email 開的公用帳號另外標（退出、解除的意思不一樣）
  String _kindOf(KioskInfo k, _Data d) =>
      d.uses[k.id]?.label ?? (k.isAccount ? '用 Email 登入的公用帳號' : '打卡機');

  Future<void> _open(KioskInfo k, _Data d) async {
    final paired = d.uses.containsKey(k.id);
    final act = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: AppColors.card,
      builder: (c) => SafeArea(
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_nameOf(k),
                          style: const TextStyle(
                              fontSize: AppType.title,
                              fontWeight: AppFont.heading)),
                      const SizedBox(height: 2),
                      Text('${_kindOf(k, d)}・${tabletSeenText(k.lastSeenAt)}',
                          style: TextStyle(
                              color: AppColors.muted, fontSize: AppType.small)),
                    ]),
              ),
              if (k.isAccount)
                ListTile(
                  key: const Key('tablet-rename'),
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('改名字'),
                  onTap: () => Navigator.pop(c, 'rename'),
                ),
              ListTile(
                key: const Key('tablet-remove'),
                leading: Icon(Icons.link_off, color: AppColors.bad),
                title: Text(
                    paired
                        ? '解除這台平板'
                        : k.isAccount
                            ? '取消打卡用帳號'
                            : '停用',
                    style: TextStyle(color: AppColors.bad)),
                onTap: () => Navigator.pop(c, 'remove'),
              ),
              const SizedBox(height: 8),
            ]),
      ),
    );
    if (!mounted) return;
    if (act == 'rename') await _rename(k);
    if (act == 'remove') await _remove(k, paired: paired);
  }

  Future<void> _rename(KioskInfo k) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    // 這幾個視窗按外面都不關：連按兩下的第二下剛好按到外面，會一閃就不見
    final name = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _RenameDialog(_nameOf(k)));
    if (name == null || !mounted) return;
    try {
      await _repo.renameKiosk(k.id, name, seen: _nameOf(k));
      _reload();
    } on StaleWrite catch (e) {
      if (mounted && await showStaleDialog(context, e)) _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _remove(KioskInfo k, {required bool paired}) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (d) => AlertDialog(
        title: Text(paired
            ? '解除「${_nameOf(k)}」？'
            : k.isAccount
                ? '取消打卡用帳號「${_nameOf(k)}」？'
                : '停用「${k.name}」？'),
        content: Text(paired
            ? '那台平板馬上看不到店裡的資料，一分鐘內自動登出。之前的紀錄都保留。要再用，重新加一台就好。'
            : k.isAccount
                ? '取消後這個帳號登入就沒有「打卡」頁，其他功能照舊。之前的打卡紀錄都保留。'
                : '停用後這台的 QR 碼掃了會標「打卡機已停用」待確認。不能再開回來。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('先不要')),
          _SureButton(
              key: const Key('tablet-remove-go'),
              onPressed: () => Navigator.pop(d, true),
              child: Text(paired
                  ? '解除'
                  : k.isAccount
                      ? '取消打卡用帳號'
                      : '停用')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _repo.disableKiosk(k.id);
      if (mounted) showMessage(context, paired ? '已解除「${_nameOf(k)}」' : '已取消');
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Widget _listCard(Widget child) => SectionCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(type: MaterialType.transparency, child: child));

  @override
  Widget build(BuildContext context) => FutureBuilder<_Data>(
        future: _future,
        builder: (context, snap) {
          final d = snap.data;
          return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                Text('放在店裡大家一起用的平板，不用 Email、不用密碼。看不到營收、薪資和帳務。',
                    style: TextStyle(
                        color: AppColors.muted,
                        fontSize: AppType.small,
                        height: 1.5)),
                const SizedBox(height: 12),
                if (_owner)
                  ReadOnlyGate(
                    label: '加一台平板',
                    child: FilledButton.icon(
                      key: const Key('tablet-add'),
                      onPressed: _add,
                      icon: const Icon(Icons.add),
                      label: const Text('加一台平板'),
                      style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(48)),
                    ),
                  )
                else
                  Text('加平板、解除平板要老闆來做。',
                      style: TextStyle(
                          color: AppColors.muted, fontSize: AppType.small)),
                const SizedBox(height: 16),
                if (snap.hasError)
                  ErrorView(
                      message: friendlyError(snap.error!), onRetry: _reload)
                else if (d == null)
                  const Center(
                      child: Padding(
                          padding: EdgeInsets.all(24),
                          child: CircularProgressIndicator()))
                else ...[
                  if (d.tablets.isNotEmpty)
                    _listCard(
                      Column(children: [
                        for (final (i, k) in d.tablets.indexed) ...[
                          if (i > 0)
                            Divider(
                                height: 1, indent: 56, color: AppColors.line),
                          ListTile(
                            key: Key('tablet-${k.id}'),
                            leading: Icon(
                                d.uses[k.id] == TabletUse.punch
                                    ? Icons.dialpad
                                    : Icons.tablet_mac_outlined,
                                color: AppColors.primary),
                            title: Text(_nameOf(k)),
                            subtitle: Text(
                                '${_kindOf(k, d)}・${tabletSeenText(k.lastSeenAt)}',
                                style: TextStyle(
                                    color: AppColors.muted,
                                    fontSize: AppType.small)),
                            trailing: _owner
                                ? Icon(Icons.chevron_right,
                                    color: AppColors.muted)
                                : null,
                            onTap: _owner ? () => _open(k, d) : null,
                          ),
                        ],
                      ]),
                    ),
                  if (_owner) ...[
                    const SizedBox(height: 16),
                    _listCard(
                      ListTile(
                        key: const Key('tablet-exit-pin'),
                        leading:
                            Icon(Icons.lock_outline, color: AppColors.primary),
                        title: const Text('退出密碼'),
                        subtitle: Text(
                            d.pin ? '在平板上按「退出」時要輸入，忘了就在這裡換一組' : '加第一台平板的時候會請你設',
                            style: TextStyle(
                                color: AppColors.muted,
                                fontSize: AppType.small)),
                        trailing:
                            Icon(Icons.chevron_right, color: AppColors.muted),
                        onTap: () async {
                          if (storeReadOnly(context))
                            return showReadOnlyNotice(context);
                          if (await showKioskExitPinSet(context, m.storeId,
                                  first: !d.pin) ==
                              true) _reload();
                        },
                      ),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        key: const Key('tablet-account'),
                        onPressed: () async {
                          if (storeReadOnly(context))
                            return showReadOnlyNotice(context);
                          if (await pickKioskAccount(context, m)) _reload();
                        },
                        child: const Text('把用 Email 登入的共用帳號加進來'),
                      ),
                    ),
                  ],
                ],
              ]);
        },
      );
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog(this.name);
  final String name;
  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _name = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final n = _name.text.trim();
    if (n.isNotEmpty) Navigator.pop(context, n == widget.name ? null : n);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('改平板的名字'),
        content: TextField(
          key: const Key('tablet-name'),
          controller: _name,
          autofocus: true,
          maxLength: tabletNameMax,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _save(),
          decoration: const InputDecoration(labelText: '名字', counterText: ''),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
              key: const Key('tablet-name-save'),
              onPressed: _name.text.trim().isEmpty ? null : _save,
              child: const Text('儲存')),
        ],
      );
}

/// 確認視窗裡的那一顆：剛跳出來的半秒內不收。連按兩下的第二下剛好按到它，會直接跳過確認
/// （手機上「就用這台」跟視窗裡的「登出，就用這台」疊在同一個位置）
class _SureButton extends StatefulWidget {
  const _SureButton({super.key, required this.onPressed, required this.child});
  final VoidCallback onPressed;
  final Widget child;
  @override
  State<_SureButton> createState() => _SureButtonState();
}

class _SureButtonState extends State<_SureButton> {
  bool _ready = false;
  late final Timer _wait;

  @override
  void initState() {
    super.initState();
    _wait = Timer(const Duration(milliseconds: 500), () => _ready = true);
  }

  @override
  void dispose() {
    _wait.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FilledButton(
      onPressed: () {
        if (_ready) widget.onPressed();
      },
      child: widget.child);
}

/// 加一台平板：選用途（不預選，兩種差很多）→ 取名字 → 在平板上輸入 8 碼，或就用手上這台
class AddTabletScreen extends StatefulWidget {
  const AddTabletScreen({super.key, required this.membership, this.way});
  final Membership membership;
  final InstallWay? way; // 測試用；平常看這台裝置
  @override
  State<AddTabletScreen> createState() => _AddTabletScreenState();
}

class _AddTabletScreenState extends State<AddTabletScreen> {
  final _name = TextEditingController();
  TabletUse? _use;
  bool _missing = false;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<KioskPairCode?> _code() async {
    final use = _use;
    if (use == null) {
      setState(() => _missing = true);
      return null;
    }
    setState(() => _busy = true);
    try {
      return await createTabletCode(context, widget.membership,
          use: use, name: _name.text);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 平板在旁邊：手機出 8 碼，平板輸入
  Future<void> _other() async {
    final code = await _code();
    if (code == null || !mounted) return;
    final done = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => KioskPairDialog(
          first: code,
          storeId: widget.membership.storeId,
          use: _use!,
          name: _name.text),
    );
    if (done != true || !mounted) return;
    showMessage(context, '平板設好了');
    Navigator.of(context).pop(true);
  }

  /// 只有一台平板、老闆就在這台上：登出老闆，直接變成店裡的平板
  Future<void> _here() async {
    if (_use == null) {
      setState(() => _missing = true);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (d) => AlertDialog(
        title: const Text('就用這台當店裡的平板？'),
        content: Text([
          '這台會登出你的帳號，直接變成店裡的平板。',
          '之後要在這台看營收、改設定，先用退出密碼退出，再登入你自己的帳號。',
          '\n這台如果存過你的密碼，先到瀏覽器的設定刪掉，不然店裡的人也能用你的帳號登入。',
          if (tabletHomeFirst(widget.way)) '\n這台還沒加到主畫面。請先加到主畫面、從那裡打開登入，再來按「就用這台」；不然之後從主畫面打開要再設一次。',
        ].join('\n')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('先不要')),
          _SureButton(
              key: const Key('tablet-here-go'),
              onPressed: () => Navigator.pop(d, true),
              child: const Text('登出，就用這台')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final repo = AppScope.of(context).repo;
    final nav = Navigator.of(context);
    final code = await _code();
    if (code == null) return;
    // 登入頁一出來就接著配對（kiosk_pair_screen 的 auto）；上面開著的設定頁先收掉
    usePairCodeHere(code.code);
    nav.popUntil((r) => r.isFirst);
    await signOutWithCleanup(repo);
  }

  Widget _useCard(TabletUse u, IconData icon, String desc, String place) {
    final on = _use == u;
    void pick() => setState(() {
          _use = u;
          _missing = false;
        });
    return Semantics(
      button: true,
      selected: on,
      label: '${u.label}，$desc $place',
      onTap: pick,
      excludeSemantics: true,
      child: Material(
        color: on ? AppColors.cardHigh : AppColors.card,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            side: BorderSide(
                color: on ? AppColors.primary : AppColors.line,
                width: on ? 1.5 : 1)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('tablet-use-${u.name}'),
          onTap: pick,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(children: [
              Icon(icon,
                  color: on ? AppColors.primary : AppColors.muted, size: 26),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(u.label,
                          style: const TextStyle(
                              fontSize: AppType.title,
                              fontWeight: AppFont.heading)),
                      const SizedBox(height: 4),
                      Text(desc,
                          style: const TextStyle(
                              fontSize: AppType.small, height: 1.5)),
                      Text(place,
                          style: TextStyle(
                              color: AppColors.muted,
                              fontSize: AppType.small,
                              height: 1.5)),
                    ]),
              ),
              const SizedBox(width: 8),
              Icon(on ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: on ? AppColors.primary : AppColors.line),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final book =
        AppScope.of(context).isPosMode(widget.membership.storeId) ? '點單' : '訂位';
    return Scaffold(
      appBar: AppBar(title: const Text('加一台平板')),
      body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            const Text('這台要做什麼用？',
                style: TextStyle(
                    fontSize: AppType.title, fontWeight: AppFont.heading)),
            const SizedBox(height: 12),
            _useCard(TabletUse.shared, Icons.tablet_mac_outlined,
                '打卡、$book、庫存、班表、交接，店裡的人一起用。', '放櫃檯、吧台，客人碰不到的地方。'),
            const SizedBox(height: 10),
            _useCard(
                TabletUse.punch, Icons.dialpad, '只有打卡鍵盤。', '放門口，客人也碰得到的地方。'),
            if (_missing) const FieldNote('先選這台要做什麼用'),
            const SizedBox(height: 24),
            TextField(
              key: const Key('tablet-new-name'),
              controller: _name,
              maxLength: tabletNameMax,
              decoration: const InputDecoration(
                  labelText: '這台叫什麼（選填）', hintText: '例：櫃檯、吧台', counterText: ''),
            ),
            const SizedBox(height: 24),
            FilledButton(
              key: const Key('tablet-code'),
              onPressed: _busy ? null : _other,
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52)),
              child: _busy
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('產生 8 碼，在平板上輸入'),
            ),
            const SizedBox(height: 24),
            Divider(height: 1, color: AppColors.line),
            const SizedBox(height: 16),
            Text('現在手上拿的就是那台平板：',
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('tablet-here'),
              onPressed: _busy ? null : _here,
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48)),
              child: const Text('就用這台'),
            ),
          ]),
    );
  }
}
