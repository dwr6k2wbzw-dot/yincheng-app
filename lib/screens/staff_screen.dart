import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/invite_link.dart';
import '../data/min_wage.dart';
import '../data/models.dart';
import '../data/staff_add.dart';
import 'staff_add_screen.dart';
import '../data/repository.dart';
import '../data/saas_words.dart';
import '../data/shift_links.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'staff_leave.dart';
import '../widgets/copy_button.dart';
import '../widgets/scroll_hides_fab.dart';
import 'attendance_manage_screen.dart' show StaffEditScreen;
import 'member_perms_screen.dart';
import 'members_screen.dart';
import 'staff_import_screen.dart';
import '../widgets/read_only.dart';
import '../widgets/settings_path.dart';

/// 員工（修改清單 #30，老闆 2026-12-06：成員、班表人員、員工資料合成一份名單；兩家店也一起改）：
/// 一個人一列，標出 App 帳號、正職兼職、電話與薪資；點人看到班表、App 帳號、員工資料三段。
/// 邀請時決定他是班表上的誰（ops 0204），用碼加入就自動對應；已經有帳號、還沒對應的列在「有 App 帳號、不在班表上」，點一下對應。
/// 直接打開「邀請成員」（⋯ 選單，老闆 2026-12-06）：先讀班表上還沒對應帳號的人，讀不到就只能選新增／不排班
Future<void> openInviteScreen(BuildContext context, Membership m) async {
  final state = AppScope.of(context);
  final ownerStores = state.memberships.where((x) => x.role == Role.owner || x.role == Role.manager).toList();
  var people = const <ShiftPerson>[];
  try {
    final month = await state.repo.shiftMonth(m.storeId, DateTime.now());
    // 兩家店：已離職的人不能再邀請（跟員工頁裡的邀請一樣；Codex P2 2026-12-12）。讀不到員工資料就不過濾
    final dir = leaveRemovesFromList
        ? await state.repo.staffDirectory(m.storeId).then<List<StaffEntry>?>((v) => v, onError: (_) => null)
        : null;
    final today = bizToday();
    people = [
      for (final p in month.people)
        if (p.userId == null && !isDeparted(dir?.where((e) => e.personId == p.id).firstOrNull, today)) p
    ];
  } catch (_) {}
  if (!context.mounted) return;
  await Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => InviteScreen(current: m, ownerStores: ownerStores, people: people)));
}

class StaffScreen extends StatefulWidget {
  const StaffScreen({super.key, required this.membership, this.initialView = 'members'});
  final Membership membership;

  /// 一打開在哪個分頁：members＝App 成員（從「更多」「設定」進來）；people＝班表上的人（從班表、出勤進來）
  final String initialView;
  @override
  State<StaffScreen> createState() => _StaffScreenState();
}

class _StaffScreenState extends State<StaffScreen> {
  List<ShiftPerson> _people = const [];
  List<MemberInfo> _members = const [];
  List<MemberInvite> _invites = const [];
  List<StaffEntry>? _staff; // 員工資料（看不到就是 null）
  Map<String, PinStatus>? _pins;
  Set<String>? _exempt;
  AttendanceSettings? _settings; // 公版：店長看得到薪資（老闆）
  bool _savingPayroll = false;
  bool _loading = true;
  Object? _error;
  List<ShiftAccountCandidate> _accounts = const [];
  List<ShiftLinkStore> _linkStores = const []; // 0098：我也是老闆的其他店（兩家店同一個人）
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _loadAll();
    }
  }

  Future<void> _loadLinks() async {
    // 只在公版顯示（老闆 2026-11-27：隱城／小城外這一份畫面完全不變；兩店的連結照舊由後台處理）
    if (!AppConfig.selfSignup || !_isOwner) return;
    try {
      final l = await AppScope.of(context).repo.shiftLinkStores(_store);
      if (mounted) setState(() => _linkStores = l);
    } catch (_) {
      // 讀不到：不顯示連結
    }
  }

  /// 連到另一家店的同一個人：選店（只有一家就直接跳過）→ 選人 → 確認
  Future<void> _link(ShiftPerson p) async {
    final stores = linkableStores(p, _linkStores);
    if (stores.isEmpty) return;
    ShiftLinkStore? store = stores.length == 1 ? stores.first : null;
    store ??= await showModalBottomSheet<ShiftLinkStore>(
      context: context,
      backgroundColor: AppColors.card,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
          Text('「${p.label}」也在哪一家店上班？', style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          for (final st in stores)
            ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(st.storeName),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pop(c, st)),
        ]),
      ),
    );
    if (store == null || !mounted) return;
    final st = store;
    final picked = await showModalBottomSheet<ShiftPerson>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
            SheetTitle('「${p.label}」在${st.storeName}的班表上是誰？'),
            const SizedBox(height: 4),
            Text('連結後，兩家店不能同一天排這個人。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 8),
            if (st.people.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text('${st.storeName}的班表上還沒有人', style: TextStyle(color: AppColors.muted)),
              ),
            for (final q in linkCandidates(st))
              Builder(builder: (_) {
                final block = linkBlockReason(q, _people);
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  enabled: block == null,
                  title: Text(q.label),
                  subtitle: Text(
                      [
                        q.isFull ? '正職' : '兼職',
                        if (!q.active) '已隱藏',
                        if (block != null) block,
                      ].join('・'),
                      style: const TextStyle(fontSize: AppType.small)),
                  onTap: () => Navigator.pop(c, q),
                );
              }),
          ]),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('「${p.label}」就是${st.storeName}的「${picked.label}」？'),
        content: const Text('連結後，兩家店不能同一天排這個人（手動排、自動排班、照片套用都會擋）。之後可以解除。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('連結')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.of(context).repo.linkShiftPeople(p.id, picked.id);
      if (!mounted) return;
      showMessage(context, '連結好了：「${p.label}」也在${st.storeName}上班');
      await _reloadPeople();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _unlink(ShiftPerson p, ShiftLinkPeer peer) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('解除「${p.label}」和${peer.storeName}「${peer.person.label}」的連結？'),
        content: const Text('解除後兩家店會當成不同的人，可能同一天都排到他。已經排好的班不會變。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('解除')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      // 解除另一家店那一邊：這家店的人如果同時連到第三家店，那邊的連結不受影響
      await AppScope.of(context).repo.unlinkShiftPerson(peer.person.id);
      if (!mounted) return;
      showMessage(context, '已解除連結');
      await _reloadPeople();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _loadAccounts() async {
    try {
      final a = await AppScope.of(context).repo.shiftAccountCandidates(_store);
      if (mounted) setState(() => _accounts = a);
    } catch (_) {
      // 讀不到（資料庫還沒更新）：不顯示指定帳號
    }
  }

  String? _accountName(ShiftPerson p) =>
      p.userId == null ? null : (_accounts.where((a) => a.userId == p.userId).firstOrNull?.name ?? '已對應的帳號');

  String _personLabelOf(String? id, String? fallback) =>
      _people.where((x) => x.id == id).firstOrNull?.label ?? fallback ?? '';

  /// 店長不能動的：自己的帳號、自己對應的那個人
  bool _mine(ShiftPerson p) => !_isOwner && p.userId != null && p.userId == _me;

  Future<void> _reloadPeople() => _loadAll();

  void _reload() => _loadAll();

  /// 一次讀齊：班表上的人、App 帳號、等待加入的邀請、員工資料（看不到的部分讀不到就略過）
  /// 讀了幾次：第一次是打開，之後都是改過東西（新增、改名、離職…）重讀的
  int _loads = 0;

  @override
  void dispose() {
    // GPT63B-09：新增、改名、離職之後回到班表，班表要換新名單（原本要換一次月份才看得到）
    if (_loads > 1) markSettingsChanged();
    super.dispose();
  }

  Future<void> _loadAll() async {
    _loads++;
    final repo = AppScope.of(context).repo;
    final store = _store;
    try {
      // 讀不到也不擋名單的幾樣，跟名單一起同時讀（收尾清單 #4：原本一個接一個讀，存好之後名單要等很久才換）
      final staffF = repo.staffDirectory(store).then<List<StaffEntry>?>((v) => v, onError: (_) => null);
      final pinsF = repo.pinStatus(store).then<List<PinStatus>?>((v) => v, onError: (_) => null);
      final exemptF = repo.punchExemptIds(store).then<Set<String>?>((v) => v, onError: (_) => null);
      final settingsF = AppConfig.selfSignup && _isOwner
          ? repo.attendanceSettings(store).then<AttendanceSettings?>((v) => v, onError: (_) => null)
          : Future<AttendanceSettings?>.value(null);
      final r = await Future.wait<dynamic>([
        repo.shiftMonth(store, DateTime.now()),
        repo.storeMembers(store),
        repo.openInvites(store),
      ]);
      final staff = await staffF;
      final pins = await pinsF;
      final exempt = await exemptF;
      final settings = await settingsF;
      if (!mounted) return;
      setState(() {
        _people = (r[0] as ShiftMonth).people;
        _members = r[1] as List<MemberInfo>;
        _invites = r[2] as List<MemberInvite>;
        _staff = staff;
        _pins = pins == null ? null : {for (final x in pins) x.personId: x};
        _exempt = exempt;
        _settings = settings;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
    await Future.wait([_loadAccounts(), _loadLinks()]);
    await _retireLeft();
  }

  /// 設定離職時最後工作日還沒到的人：日子過了，打開員工頁時不再加入排班（之前有班的月份照樣看得到他）
  Future<void> _retireLeft() async {
    final staff = _staff;
    if (staff == null || !mounted) return;
    final today = bizToday();
    final gone = {
      for (final s in staff)
        if (s.leaveDate != null && s.leaveDate!.isBefore(today)) s.personId
    };
    final repo = AppScope.of(context).repo;
    var changed = false;
    for (final p in _people.where((p) => p.active && gone.contains(p.id)).toList()) {
      try {
        await repo.saveShiftPerson(_store, inactiveCopy(p));
        changed = true;
      } catch (_) {} // 沒權限、沒網路：下次再說
    }
    if (changed && mounted) {
      setState(() => _people = [for (final p in _people) gone.contains(p.id) && p.active ? inactiveCopy(p) : p]);
    }
  }

  /// 替這個人指定 App 帳號。老闆指定、店長替別人指定都直接生效；已經對應好的要改只有老闆（0125）
  Future<void> _assign(ShiftPerson p) async {
    const none = '\u0000';
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
            SheetTitle('「${p.label}」是哪一個 App 帳號？'),
            const SizedBox(height: 4),
            Text(_isOwner ? '指定好就生效：那個人登入後直接是自己，可以打卡、看自己的出勤和薪資單。' : '指定好就生效：那個人登入後直接是自己。對應好之後要改，請找老闆。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 8),
            for (final a in _accounts)
              Builder(builder: (_) {
                final elsewhere = a.personId != null && a.personId != p.id;
                final block = _isOwner
                    ? null
                    : a.userId == _me
                        ? '自己的帳號要請老闆對應'
                        : elsewhere && a.verified
                            ? '已經對應到「${_personLabelOf(a.personId, a.personName)}」，要改請找老闆'
                            : null;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  enabled: block == null,
                  selected: a.userId == p.userId,
                  title: Text(a.name.isEmpty ? '（沒有名字）' : a.name),
                  subtitle: Text(
                      [
                        roleLabel(roleFrom(a.role)),
                        if (block != null) block,
                        if (block == null && elsewhere) '目前是「${_personLabelOf(a.personId, a.personName)}」，改指定會解除那邊',
                        if (a.personId == p.id) a.verified ? '目前就是這個帳號' : '目前就是這個帳號（還沒生效，點一下確認）',
                      ].join('・'),
                      style: const TextStyle(fontSize: AppType.small)),
                  onTap: () => Navigator.pop(c, a.userId),
                );
              }),
            if (p.userId != null && (_isOwner || !p.userVerified))
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.link_off),
                title: const Text('不指定（解除）'),
                onTap: () => Navigator.pop(c, none),
              ),
          ]),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    if (!_isOwner && picked != none) {
      final acc = _accounts.where((a) => a.userId == picked).firstOrNull?.name ?? '';
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('「${p.label}」就是帳號「$acc」？'),
          content: const Text('確定後馬上生效：這個帳號看得到這個人的出勤、薪資單和個人資料。對應好之後只有老闆能改。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('確定')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    try {
      await AppScope.of(context).repo.assignShiftAccount(p.id, picked == none ? null : picked);
      if (!mounted) return;
      showMessage(context, picked == none ? '已解除「${p.label}」的帳號' : '對應好了，「${p.label}」登入後就是自己');
      await _reloadPeople();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 修改人員的對話框裡：「也在 ○○ 上班：某某」＋解除；還能連的店有「另一家店也是這個人」
  List<Widget> _linkSection(BuildContext dialog, ShiftPerson p) {
    final peers = linkedPeers(p, _linkStores);
    final canLink = linkableStores(p, _linkStores).isNotEmpty;
    return [
      for (final peer in peers)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(children: [
            Icon(Icons.link, size: 18, color: AppColors.muted),
            const SizedBox(width: 8),
            Expanded(
                child: Text('也在${peer.storeName}上班：${peer.person.label}',
                    style: const TextStyle(fontSize: AppType.small))),
            TextButton(
              onPressed: () {
                Navigator.pop(dialog, false);
                _unlink(p, peer);
              },
              child: const Text('解除連結'),
            ),
          ]),
        ),
      if (canLink)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.add_link, size: 18),
            label: Text(peers.isEmpty ? '另一家店也是這個人' : '還有別家店也是這個人'),
            onPressed: () {
              Navigator.pop(dialog, false);
              _link(p);
            },
          ),
        ),
    ];
  }

  /// [newKind]：新增時預設選哪一種（「只加到班表（不用 App）」多半是兼職，預設兼職；第四份報告 Q25）
  Future<void> _edit(ShiftPerson? p, {String newKind = 'full'}) async {
    final name = TextEditingController(text: p?.name ?? '');
    final full = TextEditingController(text: p?.fullName ?? '');
    final order = TextEditingController(text: '${p?.sortOrder ?? (_people.length + 1) * 10}');
    var kind = p?.kind ?? newKind;
    final role = TextEditingController(text: p?.roleCode ?? '');
    String? errName;
    // 已經對應好的：店長不能改；店長自己那一列也不能動
    final locked = p != null && !_isOwner && (p.userVerified || _mine(p));
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(p == null ? (AppConfig.selfSignup ? '新增員工' : '新增人員') : '修改 ${p.label}'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                  controller: full,
                  maxLength: 40,
                  onChanged: (_) => errName == null ? null : set(() => errName = null),
                  decoration: InputDecoration(
                      labelText: '全名', hintText: '例：王小明', helperText: '班表、薪資單都用全名', errorText: errName)),
              TextField(
                  controller: name,
                  maxLength: 20,
                  decoration:
                      // 不顯示「0/20」：窄螢幕上跟說明字疊在一起（實測 12/9）；打到 20 字照樣停
                      const InputDecoration(
                          labelText: '暱稱', helperText: '班表照片辨識、排班用；畫面上一律顯示全名', helperMaxLines: 3, counterText: '')),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'full', label: Text('正職')),
                  ButtonSegment(value: 'part', label: Text('兼職'))
                ],
                selected: {kind},
                onSelectionChanged: (v) => set(() => kind = v.first),
              ),
              TextField(
                  controller: role,
                  maxLength: 10,
                  decoration: InputDecoration(
                      labelText: '職務／班別（選填）',
                      helperText: AppConfig.selfSignup ? '例：吧台、外場' : '例：B、R',
                      helperMaxLines: 2)),
              // 公版改成在名單上長按拖曳（修改清單 #40），這一格只留給兩家店
              if (!AppConfig.selfSignup)
                TextField(
                    controller: order,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '排在第幾個', helperText: '數字小的排在班表上面', helperMaxLines: 2)),
              if (p != null && _accounts.isNotEmpty && !locked)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.how_to_reg_outlined, size: 18),
                    label: Text(p.userId == null
                        ? sw('對應 App 帳號')
                        : 'App 帳號：${_accountName(p)}${p.userVerified ? '（改指定）' : '（還沒生效，點這裡確認）'}'),
                    onPressed: () {
                      Navigator.pop(c, false);
                      _assign(p);
                    },
                  ),
                ),
              if (p != null && _isOwner && _linkStores.isNotEmpty) ..._linkSection(c, p),
              if (locked)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_mine(p) ? '這是你自己：你的 App 帳號由老闆對應' : 'App 帳號：${_accountName(p)}（要改請找老闆）',
                        style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                  ),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(
                onPressed: () {
                  // 兩格都空白：留在視窗裡說要填什麼（原本視窗直接關掉、什麼都沒存）
                  if (full.text.trim().isEmpty && name.text.trim().isEmpty) {
                    set(() => errName = '請填全名');
                    return;
                  }
                  Navigator.pop(c, true);
                },
                child: const Text('儲存')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    // 只填全名的：暱稱先用全名（暱稱一定要有，班表照片辨識、排班靠它）
    final nick = name.text.trim().isEmpty ? full.text.trim() : name.text.trim();
    if (nick.isEmpty) return;
    final repo = AppScope.of(context).repo;
    final np = ShiftPerson(
        id: p?.id ?? '',
        name: nick.length > 20 ? nick.substring(0, 20) : nick,
        fullName: full.text.trim().isEmpty ? null : full.text.trim(),
        kind: kind,
        sortOrder: int.tryParse(order.text) ?? 0,
        hireDate: p?.hireDate,
        // 排不排班在「排班人員」改（老闆 2026-12-12 晚上改回去），這裡照原本的
        active: p?.active ?? true,
        roleCode: role.text.trim().isEmpty ? null : role.text.trim(),
        userId: p?.userId,
        userVerified: p?.userVerified ?? false,
        linkId: p?.linkId,
        supportOnly: p?.supportOnly ?? false);
    try {
      await repo.saveShiftPerson(_store, np, isNew: p == null);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      return;
    }
    // 收尾清單 #4（2026-12-07）：改好的人先換到名單上（正職／兼職、顯示在班表），不用等整份重讀完
    if (p != null && mounted) {
      setState(() => _people = [
            for (final x in _people)
              x.id == p.id
                  ? ShiftPerson(
                      id: p.id,
                      name: np.name,
                      fullName: np.fullName,
                      kind: np.kind,
                      sortOrder: np.sortOrder,
                      hireDate: p.hireDate,
                      active: np.active,
                      roleCode: np.roleCode,
                      userId: p.userId,
                      userVerified: p.userVerified,
                      linkId: p.linkId,
                      supportOnly: np.supportOnly)
                  : x
          ]);
    }
    // 員工資料、打卡密碼一起重讀：新增的人點開就能填電話、薪資（Codex P2）
    await _loadAll();
  }

  /// 拖曳排序（公版）：照新的順序重編 10、20、30…，只存有變的人；正職一定排在兼職前面（名單本來就這樣排）
  bool _reordering = false; // 上一次拖曳還在存：先不接下一次（Codex P2：存到一半的順序跟資料庫對不上）
  bool _orderStale = false; // 存到一半失敗又重讀不到：重新打開這一頁之前不能再拖

  Future<void> _reorder(int from, int to) async {
    if (to > from) to -= 1;
    if (to == from) return;
    if (_reordering) {
      showMessage(context, '上一次調整的順序還在存，請稍等再拖');
      return;
    }
    if (_orderStale) {
      showMessage(context, '順序可能只存了一半，請重新打開這一頁再拖', error: true);
      return;
    }
    final next = [..._people];
    next.insert(to, next.removeAt(from));
    final firstPart = next.indexWhere((p) => !p.isFull);
    if (firstPart >= 0 && next.skip(firstPart).any((p) => p.isFull)) {
      showMessage(context, '正職排在兼職前面，請在同一組裡拖');
      return;
    }
    final before = _people;
    setState(() {
      _people = next;
      _reordering = true;
    });
    final repo = AppScope.of(context).repo;
    try {
      for (final (i, p) in next.indexed) {
        final order = (i + 1) * 10;
        if (p.sortOrder == order) continue;
        await repo.saveShiftPerson(
            _store,
            ShiftPerson(
                id: p.id,
                name: p.name,
                fullName: p.fullName,
                kind: p.kind,
                sortOrder: order,
                hireDate: p.hireDate,
                active: p.active,
                roleCode: p.roleCode,
                userId: p.userId,
                userVerified: p.userVerified, // 示範版會照這個存：不帶的話拖一下帳號就變成還沒生效（Codex P2）
                linkId: p.linkId,
                supportOnly: p.supportOnly));
      }
      final d = await repo.shiftMonth(_store, DateTime.now());
      if (mounted) setState(() => _people = d.people);
    } catch (e) {
      if (!mounted) return;
      showMessage(context, friendlyError(e), error: true);
      // 可能存了一半：照資料庫重讀；讀不到才放回拖之前的樣子
      try {
        final d = await repo.shiftMonth(_store, DateTime.now());
        if (mounted) setState(() => _people = d.people);
      } catch (_) {
        // 連重讀都失敗：畫面上的順序可能跟資料庫對不上，先不接受下一次拖曳（Codex P2）
        if (mounted) {
          setState(() {
            _people = before;
            _orderStale = true;
          });
        }
      }
    } finally {
      if (mounted) setState(() => _reordering = false);
    }
  }

  Future<void> _openImport() async {
    final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => StaffImportScreen(storeId: _store, storeName: widget.membership.storeName)));
    if (changed != true || !mounted) return;
    // 員工資料、打卡密碼一起重讀：匯入的人點開就能填電話、薪資（Codex P2）
    await _loadAll();
  }

  bool _savingMoney = false;
  Future<void> _setStaffMoney(bool on) async {
    setState(() => _savingMoney = true);
    final state = AppScope.of(context);
    try {
      await state.repo.setStaffMoneyVisible(widget.membership.storeId, on);
      await state.loadStaffMoney();
      if (!mounted) return;
      showMessage(context, on ? '正職看得到全店營收和進貨成本了' : '全店營收和進貨成本改成只有老闆、店長看得到');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _savingMoney = false);
    }
  }

  Future<void> _setManagerPayroll(AttendanceSettings before, bool on) async {
    setState(() => _savingPayroll = true);
    try {
      await AppScope.of(context)
          .repo
          .saveAttendanceSettings(widget.membership.storeId, before.copyWith(managerPayroll: on).changesFrom(before));
      if (!mounted) return;
      showMessage(context, on ? '店長看得到別人的薪資了' : '薪資改成只有老闆看得到');
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _savingPayroll = false);
    }
  }

  Widget _roleChip(Role r, {bool muted = false}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: AppColors.cardHigh, borderRadius: BorderRadius.circular(AppRadius.sm)),
        child: Text(roleLabel(r),
            style: TextStyle(
                fontSize: AppType.small, color: muted ? AppColors.muted : (r == Role.owner ? AppColors.warn : null))),
      );

  /// 他加入後班表怎麼辦（ops 0204）
  String? _inviteShiftText(MemberInvite i) => switch (i.shiftMode) {
        'new' => '加入後新增到班表',
        'person' => '加入後就是班表上的「${_people.where((p) => p.id == i.shiftPersonId).firstOrNull?.label ?? '（已對應別人）'}」',
        'none' => '不排班',
        _ => null,
      };

  Widget _inviteTile(MemberInvite i, {required bool canRevoke}) {
    // 公版：邀請碼不能重看，忘了或過期就重發一組（老闆 2026-12-03 選）；打卡用帳號的碼在「打卡開始使用」重新產生
    final reissue = AppConfig.selfSignup && canRevoke && !i.kiosk;
    final when = i.expired ? '已過期' : '${DateFormat('M/d').format(i.expiresAt)} 前有效';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SectionCard(
        padding: EdgeInsets.zero,
        child: ListTile(
          leading: CircleAvatar(backgroundColor: AppColors.cardHigh, child: Icon(Icons.key_outlined, size: 20)),
          title: Text(i.displayName),
          subtitle: Text(
            [
              AppConfig.selfSignup && i.kiosk ? '$when・到「打卡開始使用」重新產生' : when,
              if (_inviteShiftText(i) case final t?) t,
            ].join('・'),
            style: TextStyle(color: i.expired ? AppColors.bad : AppColors.muted, fontSize: AppType.small),
          ),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            _textChip(i.label ?? roleLabel(i.role), i.role),
            if (reissue) TextButton(onPressed: () => _reissue(i), child: const Text('重發')),
            if (canRevoke) IconButton(tooltip: '取消邀請', icon: const Icon(Icons.close), onPressed: () => _revoke(i)),
          ]),
        ),
      ),
    );
  }

  /// 重發：產生一組新的邀請碼（同一個名字、身分、這家店），舊的那組作廢
  Future<void> _reissue(MemberInvite i) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('重發邀請碼'),
        content: Text('給「${i.displayName}」產生一組新的邀請碼？舊的那組會馬上不能用。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('重發')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final repo = AppScope.of(context).repo;
    final String code;
    try {
      // 加入後班表怎麼辦照原本那張（ops 0204）；舊的邀請沒有這個設定，照舊
      // 自訂成員（有稱呼）：稱呼和開關照原本那張帶過去，不會變成一般兼職（Codex 2026-12-16）
      code = i.label != null
          ? await repo.createCustomInvite([widget.membership.storeId], i.displayName, i.label!, i.perms,
              mode: i.shiftMode ?? 'none', personId: i.shiftPersonId)
          : i.shiftMode == null
              ? await repo.createInvite([widget.membership.storeId], i.role, i.displayName)
              : await repo.createStaffInvite([widget.membership.storeId], i.role, i.displayName,
                  mode: i.shiftMode!, personId: i.shiftPersonId);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      return;
    }
    // 先有新的再作廢舊的：作廢失敗時，對方手上的舊碼還能用，不會兩組都不能用
    String? revokeErr;
    try {
      await repo.revokeInvite(i.id);
    } catch (e) {
      revokeErr = friendlyError(e);
    }
    if (!mounted) return;
    _reload();
    await showInviteCodeDialog(context,
        code: code, name: i.displayName, storeNames: widget.membership.storeName, role: i.role, roleText: i.label);
    if (revokeErr != null && mounted) {
      showMessage(context, '新的邀請碼產生了，但舊的沒作廢成功（$revokeErr），請在清單上按 ✕ 取消舊的', error: true);
    }
  }

  Future<void> _revoke(MemberInvite i) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('取消邀請'),
        content: Text('取消給「${i.displayName}」的邀請碼？取消後這組邀請碼就不能用了。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('取消邀請')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.of(context).repo.revokeInvite(i.id);
      if (mounted) showMessage(context, '已取消邀請');
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 老闆幫成員重設登入密碼（ops 0172）：產生臨時密碼、只顯示一次；他登入後會被要求設新密碼
  Future<void> _resetPassword(MemberInfo m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('重設登入密碼'),
        content: Text('幫「${m.displayName}」重設登入密碼？\n\n'
            '他現在的密碼會馬上不能用。系統會產生一組臨時密碼給你，只會顯示這一次；'
            '他用臨時密碼登入後，要先設一組自己的新密碼。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('重設')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final repo = AppScope.of(context).repo;
    final nav = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(canPop: false, child: Center(child: CircularProgressIndicator())),
    );
    String? pw;
    String? err;
    try {
      pw = await repo.resetLoginPassword(widget.membership.storeId, m.userId);
    } on PasswordResetError catch (e) {
      err = e.message;
    } catch (e) {
      err = friendlyError(e);
    } finally {
      nav.pop();
    }
    if (!mounted) return;
    if (pw == null) {
      showMessage(context, err ?? '暫時重設不了，請稍後再試', error: true);
      return;
    }
    final temp = pw;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        title: const Text('臨時密碼'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('請把這組臨時密碼交給「${m.displayName}」：'),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
            decoration: BoxDecoration(color: AppColors.cardHigh, borderRadius: BorderRadius.circular(AppRadius.md)),
            child: SelectableText(temp,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: 2, fontFamily: 'monospace')),
          ),
          const SizedBox(height: 12),
          Text('登入帳號：${m.email}', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          const SizedBox(height: 4),
          Text('只會顯示這一次，關掉就看不到了。他登入後會被要求設新密碼。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ]),
        actions: [
          CopyButton(text: temp, label: '複製'),
          FilledButton(onPressed: () => Navigator.pop(c), child: const Text('我記下了')),
        ],
      ),
    );
  }

  Future<void> _editMember(MemberInfo m) async {
    final repo = AppScope.of(context).repo;
    final storeId = widget.membership.storeId;
    final result = await showModalBottomSheet<(Role?, bool?)>(
      context: context,
      backgroundColor: AppColors.card,
      isScrollControlled: true,
      builder: (c) {
        var role = m.role;
        return StatefulBuilder(
          builder: (c, setSheet) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(m.displayName, style: const TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w700)),
                Text(m.email, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                const SizedBox(height: 12),
                if (m.active) ...[
                  for (final r in invitableRoles)
                    RadioListTile<Role>(
                      value: r,
                      groupValue: role,
                      onChanged: (v) => setSheet(() => role = v!),
                      title: Text(roleLabel(r)),
                      subtitle: Text(roleHints[r]!, style: const TextStyle(fontSize: AppType.small)),
                      contentPadding: EdgeInsets.zero,
                    ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: role == m.role ? null : () => Navigator.pop(c, (role, null)),
                    child: const Text('儲存身分'),
                  ),
                  const SizedBox(height: 8),
                  // 重設登入密碼（ops 0172）：只有老闆（這個面板本來就只有老闆、對象不是自己也不是老闆時才打得開）
                  OutlinedButton.icon(
                    icon: const Icon(Icons.lock_reset_outlined, size: 18),
                    label: const Text('重設登入密碼（忘記密碼時用）'),
                    onPressed: () {
                      Navigator.pop(c);
                      _resetPassword(m);
                    },
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(foregroundColor: AppColors.bad),
                    onPressed: () => Navigator.pop(c, (null, false)),
                    child: const Text('停權（不能再登入看這家店）'),
                  ),
                ] else
                  FilledButton(
                    onPressed: () => Navigator.pop(c, (null, true)),
                    child: const Text('恢復權限'),
                  ),
              ]),
            ),
          ),
        );
      },
    );
    if (result == null || !mounted) return;
    final (role, active) = result;
    if (active == false) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('停權'),
          content: Text('停權「${m.displayName}」？他就不能再看這家店的資料。之後可以再恢復。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('停權')),
          ],
        ),
      );
      if (ok != true) return;
    }
    try {
      await repo.updateMember(storeId, m.userId, role: role, active: active);
      if (mounted) showMessage(context, active == false ? '已停權' : (active == true ? '已恢復' : '已更新身分'));
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _invite({ShiftPerson? person}) async {
    final state = AppScope.of(context);
    // 可以邀請的店：自己是老闆或店長的店
    final ownerStores = state.memberships.where((x) => x.role == Role.owner || x.role == Role.manager).toList();
    final created = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => InviteScreen(
          current: widget.membership,
          ownerStores: ownerStores,
          people: [
            for (final p in _people)
              if (p.userId == null && !_departed(p)) p
          ],
          person: person,
          invites: _invites),
    ));
    if (created == true) _reload();
  }

  String get _store => widget.membership.storeId;
  bool get _isOwner => widget.membership.role == Role.owner;
  String? get _me => AppScope.of(context).repo.currentUserId;

  MemberInfo? _memberOf(String? userId) =>
      userId == null ? null : _members.where((m) => m.userId == userId).firstOrNull;
  StaffEntry? _entryOf(String personId) => _staff?.where((e) => e.personId == personId).firstOrNull;

  /// 兩家店：最後工作日已經過了＝離職，收進最下面「已離職」（老闆 2026-12-12；資料都留著，見 staff_leave.dart）
  bool _departed(ShiftPerson p) => leaveRemovesFromList && isDeparted(_entryOf(p.id), bizToday());

  /// 設定離職之後重讀名單，回傳他是不是已經收進「已離職」
  Future<bool> _reloadAndCheckDeparted(ShiftPerson p) async {
    await _loadAll();
    return isDeparted(_entryOf(p.id), bizToday());
  }

  /// 設定離職、讓他復職：老闆、店長（同員工資料頁的「設定離職…」）
  bool get _canLeave => _isOwner || widget.membership.role == Role.manager;

  bool _showDeparted = false; // 「已離職」展開了沒

  /// 這個人的帳號誰能改對應：老闆；店長替別人、還沒生效的（同班表人員原本的規則，0125）
  bool _canAssign(ShiftPerson p) => _accounts.isNotEmpty && (_isOwner || (!p.userVerified && !_mine(p)));

  /// 修改身分、停權、重設密碼：只有老闆，對象不是自己也不是老闆
  bool _canManageMember(MemberInfo? m) => _isOwner && m != null && m.userId != _me && m.role != Role.owner;

  /// 公版：現在的薪資低於最低工資、或下一次調整後會低於（#17）。看不到薪資、已離職、停用的不提醒
  String? _wageNote(StaffEntry? s) {
    if (s == null || !AppConfig.selfSignup || !s.canSeePay || !s.active || s.leaveDate != null) return null;
    final a = s.rateAmount, t = s.ratePayType;
    if (a == null || t == null) return null;
    final today = bizToday();
    return minWageNote(t, a, s.rateEffectiveFrom ?? today, today: today, fullTime: s.kind == 'full');
  }


  /// 員工頁上面兩個分頁：App 成員（預設，老闆 2026-12-16「員工頁改成顯示 App 內的成員名單」）／班表上的人
  late String _view = widget.initialView;

  /// 這個帳號在班表上是誰
  ShiftPerson? _personOf(String userId) => _people.where((p) => p.userId == userId).firstOrNull;

  /// App 成員的排序：老闆、店長、正職、兼職；同身分照名字
  List<MemberInfo> _sortedMembers(Iterable<MemberInfo> ms) => ms.toList()
    ..sort((a, b) {
      final r = roleRank(b.role).compareTo(roleRank(a.role));
      return r != 0 ? r : a.displayName.compareTo(b.displayName);
    });

  /// 名單上一句話講他的權限
  (String, bool) _permLine(MemberInfo m) {
    if (m.role == Role.owner) return ('全部都看得到', false);
    if (m.kiosk) return ('店裡打卡平板，只能打卡', false);
    if (m.perms.isEmpty) return ('權限照「${roleLabel(m.role)}」預設', false);
    return (permSummary(m.perms), true);
  }

  Widget _textChip(String text, Role r, {bool muted = false}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: AppColors.cardHigh, borderRadius: BorderRadius.circular(AppRadius.sm)),
        child: Text(text,
            style: TextStyle(
                fontSize: AppType.small, color: muted ? AppColors.muted : (r == Role.owner ? AppColors.warn : null))),
      );

  /// App 成員名單上的一個人：名字、身分（或稱呼）、班表上是誰、權限一句話；點進去看、調開關
  Widget _memberTile(MemberInfo m) {
    final person = _personOf(m.userId);
    final (perm, adjusted) = _permLine(m);
    return ListTile(
      key: Key('staff-member-${m.userId}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: CircleAvatar(
        backgroundColor: AppColors.cardHigh,
        child: Text(m.displayName.isEmpty ? '?' : m.displayName.characters.first,
            style: TextStyle(color: m.active ? AppColors.primary : AppColors.muted)),
      ),
      title: Text('${m.displayName}${m.userId == _me ? '（你）' : ''}',
          style: TextStyle(color: m.active ? null : AppColors.muted)),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            [
              if (!m.active) '已停權',
              if (m.kiosk)
                '打卡平板'
              else if (person != null)
                '班表上是「${person.label}」'
              else
                '不在班表上',
            ].join('・'),
            style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
        const SizedBox(height: 2),
        Row(children: [
          Icon(adjusted ? Icons.tune : Icons.shield_outlined, size: 14, color: adjusted ? AppColors.warn : AppColors.muted),
          const SizedBox(width: 4),
          Expanded(
            child: Text(perm,
                key: Key('staff-member-perm-${m.userId}'),
                style: TextStyle(fontSize: AppType.small, color: adjusted ? AppColors.warn : AppColors.muted)),
          ),
        ]),
      ]),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        _textChip(m.roleText, m.role, muted: !m.active),
        const Icon(Icons.chevron_right),
      ]),
      onTap: () => _openMemberPerms(m),
    );
  }

  /// 打開一個人的權限頁；回來後照結果重讀，或接著改身分、停權
  Future<void> _openMemberPerms(MemberInfo m) async {
    final r = await Navigator.of(context).push<Object?>(MaterialPageRoute(
        builder: (_) => MemberPermsScreen(
            viewer: widget.membership,
            member: m,
            shiftName: _personOf(m.userId)?.label,
            canManage: _canManageMember(m))));
    if (!mounted) return;
    if (r == 'member') {
      await _editMember(m);
    } else if (r == true) {
      await _loadAll();
    }
  }

  /// 「App 成員」分頁：全部 App 帳號（含老闆、停權的）、等待加入、全店的預設開關
  List<Widget> _membersView() {
    final active = _sortedMembers(_members.where((m) => m.active));
    final stopped = _sortedMembers(_members.where((m) => !m.active));
    final adjusted = active.where((m) => m.role != Role.owner && m.perms.isNotEmpty).length;
    final settings = _settings;
    return [
      InfoLine(
        icon: Icons.info_outline,
        text: _isOwner ? '點一個人，看他能看什麼、一個一個開關' : '點一個人，看他能看什麼（只有老闆能調）',
        detail: '每個人的開關一開始照身分（店長、正職、兼職）預設；老闆可以替某個人多開或關掉某一塊，'
            '例如讓兼職看訂位就好，或讓會計看帳務。調過的人，名字下面會用橘色寫出調了什麼。',
      ),
      _header('App 成員（${active.length}）${adjusted > 0 ? '・$adjusted 位調過權限' : ''}'),
      if (active.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text('還沒有人用 App。按「邀請成員」產生邀請碼傳給他。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ),
      for (final m in active) _memberTile(m),
      if (_invites.isNotEmpty) ...[
        _header('等待加入（邀請碼還沒被使用）'),
        for (final i in _invites) _inviteTile(i, canRevoke: _isOwner || i.invitedBy == _me),
      ],
      if (stopped.isNotEmpty) ...[
        _header('已停權（${stopped.length}）'),
        for (final m in stopped) _memberTile(m),
      ],
      // 全店的預設（公版）：沒調過開關的人照這裡（ops 0209、0139）
      if (AppConfig.selfSignup && _isOwner) ...[
        _header('全店的預設（沒調過開關的人照這裡）'),
        SwitchListTile(
          key: const Key('staff-money-switch'),
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          value: AppScope.of(context).staffMoney,
          onChanged: _savingMoney ? null : _setStaffMoney,
          title: const Text('正職看得到營收和進貨成本'),
          subtitle: const Text('開著＝正職看得到全店營收、成本率、進貨單價；關掉＝正職照樣能記日結、進貨，只看得到最近兩天的',
              style: TextStyle(fontSize: AppType.small)),
        ),
      ],
      if (settings != null && settings.canEdit)
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          value: settings.managerPayroll,
          onChanged: _savingPayroll ? null : (v) => _setManagerPayroll(settings, v),
          title: const Text('店長看得到薪資'),
          subtitle: const Text('開著＝店長能看、能算別人的薪資（看不到自己的）；關掉＝只有老闆', style: TextStyle(fontSize: AppType.small)),
        ),
    ];
  }

  Widget _header(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
        child: Text(t, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      );

  /// 班表上的一個人：上面一行（正職兼職、排班方式…），下面三個勾 App 帳號・打卡密碼・薪資（老闆 2026-12-12「白話、一眼看懂」）
  Widget _personTile(ShiftPerson p) {
    final m = _memberOf(p.userId);
    final e = _entryOf(p.id);
    final pending = p.userId == null ? pendingInviteFor(_invites, p.id) : null;
    final gone = _departed(p);
    final exempt = _exempt?.contains(p.id) ?? false;
    final checks = gone
        ? const <StaffCheck>[]
        : staffChecks(
            p: p,
            hasAccount: p.userId != null && p.userVerified,
            invited: pending != null,
            hasPin: exempt ? null : _pins?[p.id]?.hasPin,
            hasPay: e != null && e.canSeePay ? e.rateAmount != null : null,
          );
    return ListTile(
      key: Key('staff-person-${p.id}'),
      title: Text('${p.label}${p.userId != null && p.userId == _me ? '（你）' : ''}',
          style: TextStyle(color: p.active ? null : AppColors.muted)),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            [
              p.isFull ? '正職' : '兼職',
              if (p.roleCode != null) p.roleCode!,
              if (staffShiftMode(p) == 'off' && !gone) noAutoShiftLabel,
              if (e?.leaveDate case final d?)
                leaveRemovesFromList && !d.isBefore(bizToday()) ? '最後工作日 ${DateFormat('M/d').format(d)}' : '已離職',
              if (linkSummary(p, _linkStores) case final l?) l,
              if (m != null && !gone) 'App：${roleLabel(m.role)}',
              if (exempt && !gone) '不用打卡',
              if (gone && m != null) m.active ? 'App 帳號還能登入' : 'App 帳號已停用',
            ].join('・'),
            style: TextStyle(
                fontSize: AppType.small,
                color: gone && m != null && m.active ? AppColors.warn : null)),
        if (checks.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(spacing: 12, runSpacing: 4, children: [
            for (final c in checks)
              Semantics(
                key: Key('staff-check-${p.id}-${c.label}-${c.done ? 'ok' : 'todo'}'),
                label: '${c.label}${c.done ? '已完成' : '還沒好'}',
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(c.done ? Icons.check_circle : Icons.radio_button_unchecked,
                      size: 16, color: c.done ? AppColors.good : (p.active ? AppColors.warn : AppColors.muted)),
                  const SizedBox(width: 4),
                  Text(c.label,
                      style: TextStyle(
                          fontSize: AppType.small, color: c.done ? null : (p.active ? AppColors.warn : AppColors.muted))),
                ]),
              ),
          ]),
          if (pending != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(pendingInviteNote(pending), style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
            ),
        ],
        // 公版：現在的薪資低於最低工資、或下一次調整後會低於（#17）
        if (_wageNote(e) case final w?) Text(w, style: TextStyle(fontSize: AppType.small, color: AppColors.warn)),
      ]),
      trailing: const Icon(Icons.chevron_right),
      // 拖曳的順序還在存：先不開（存順序會一起送這個人的資料，同時改會被蓋掉；Codex P2）
      onTap: _reordering ? null : () => _openPerson(p),
    );
  }

  /// 有 App 帳號、沒對應到班表上任何人（老闆、打卡平板、不排班的人，或還沒對應的）
  Widget _accountTile(MemberInfo m) => ListTile(
        key: Key('staff-account-${m.userId}'),
        leading: CircleAvatar(
          backgroundColor: AppColors.cardHigh,
          child: Text(m.displayName.isEmpty ? '?' : m.displayName.characters.first,
              style: TextStyle(color: m.active ? AppColors.primary : AppColors.muted)),
        ),
        title: Text('${m.displayName}${m.userId == _me ? '（你）' : ''}',
            style: TextStyle(color: m.active ? null : AppColors.muted)),
        subtitle: Text(m.email, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          _roleChip(m.role, muted: !m.active),
          const Icon(Icons.chevron_right),
        ]),
        onTap: () => _openAccount(m),
      );

  Widget _sheetLabel(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 16, 0, 4),
        child: Text(t, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, letterSpacing: 1)),
      );

  /// 點人：班表、App 帳號、員工資料三段都在這裡
  Future<void> _openPerson(ShiftPerson p) async {
    final m = _memberOf(p.userId);
    final pending = p.userId == null ? pendingInviteFor(_invites, p.id) : null;
    final e = _entryOf(p.id);
    final peers = _isOwner && _linkStores.isNotEmpty ? linkedPeers(p, _linkStores) : const <ShiftLinkPeer>[];
    final canLink = _isOwner && linkableStores(p, _linkStores).isNotEmpty;
    final departed = _departed(p);
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.card,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.85),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
            Text(p.label, style: const TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(
                [
                  p.isFull ? '正職' : '兼職',
                  if (p.roleCode != null) p.roleCode!,
                  if (departed)
                    '已離職（最後工作日 ${DateFormat('yyyy/M/d').format(e!.leaveDate!)}）'
                  else if (!p.active)
                    noAutoShiftLabel,
                ].join('・'),
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            _sheetLabel('班表'),
            ListTile(
              key: const Key('staff-sheet-edit'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.edit_calendar_outlined),
              title: Text('全名：${p.fullName ?? '還沒填'}'),
              // 班表、各畫面一律顯示全名；暱稱只給照片辨識、排班用（第四份報告 Q25：原本寫「暱稱・顯示在班表」像是班表顯示暱稱）
              // 排不排班在「排班人員」改（老闆 2026-12-12 晚上改回去）
              subtitle: Text(
                  [
                    [
                      p.isFull ? '正職' : '兼職',
                      staffShiftMode(p) == 'off' ? noAutoShiftLabel : '排班',
                    ].join('・'),
                    p.fullName == null || p.fullName!.isEmpty
                        ? '暱稱：${p.name}（還沒填全名，畫面上先顯示暱稱）'
                        : '暱稱：${p.name}（照片辨識、排班用；畫面上顯示全名）',
                    '點這裡改名字、正職兼職（排不排班在「班表 → 排班人員」改）',
                  ].join('\n'),
                  style: const TextStyle(fontSize: AppType.small)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pop(c, 'edit'),
            ),
            for (final (i, peer) in peers.indexed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.link),
                title: Text('也在${peer.storeName}上班：${peer.person.label}'),
                trailing: TextButton(onPressed: () => Navigator.pop(c, 'unlink:$i'), child: const Text('解除連結')),
              ),
            if (canLink)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.add_link),
                title: Text(peers.isEmpty ? '另一家店也是這個人' : '還有別家店也是這個人'),
                onTap: () => Navigator.pop(c, 'link'),
              ),
            _sheetLabel('App 帳號'),
            if (p.userId == null && departed)
              Text('沒有 App 帳號', style: TextStyle(color: AppColors.muted, fontSize: AppType.small))
            else if (p.userId == null) ...[
              ListTile(
                key: const Key('staff-sheet-invite'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.send_outlined),
                title: const Text('邀請他用 App'),
                subtitle: Text(
                    pending != null
                        ? '${pendingInviteNote(pending)}；忘了碼到員工頁「等待加入」按「重發」'
                        : swBind('產生邀請碼傳給他；他加入就自動對應到這個人'),
                    style: TextStyle(fontSize: AppType.small)),
                onTap: () => Navigator.pop(c, 'invite'),
              ),
              if (_canAssign(p))
                ListTile(
                  key: const Key('staff-sheet-assign'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.how_to_reg_outlined),
                  title: Text(swBind('他已經有帳號：對應過去')),
                  onTap: () => Navigator.pop(c, 'assign'),
                ),
            ] else ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.account_circle_outlined),
                title: Text(m?.displayName ?? _accountName(p) ?? '已對應的帳號'),
                subtitle: Text(
                    [
                      if (m != null) m.email,
                      if (m != null) roleLabel(m.role),
                      if (!p.userVerified) '還沒生效',
                      if (m != null && !m.active) '已停權',
                    ].join('・'),
                    style: const TextStyle(fontSize: AppType.small)),
              ),
              if (m != null)
                ListTile(
                  key: const Key('staff-sheet-perms'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.tune),
                  title: const Text('權限：他能看什麼'),
                  subtitle: Text(_permLine(m).$1, style: const TextStyle(fontSize: AppType.small)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.pop(c, 'perms'),
                ),
              if (_canAssign(p))
                ListTile(
                  key: const Key('staff-sheet-assign'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.swap_horiz),
                  title: Text(swBind(p.userVerified ? '改對應或解除' : '確認或改對應')),
                  onTap: () => Navigator.pop(c, 'assign'),
                ),
              if (_canManageMember(m)) ...[
                ListTile(
                  key: const Key('staff-sheet-member'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.manage_accounts_outlined),
                  title: const Text('修改身分、停權、重設密碼'),
                  onTap: () => Navigator.pop(c, 'member'),
                ),
              ],
              if (!_isOwner && p.userVerified)
                Text(swBind('對應好的帳號要改，請找老闆'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            ],
            if (e != null) ...[
              _sheetLabel('員工資料'),
              ListTile(
                key: const Key('staff-sheet-hr'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.folder_shared_outlined),
                title: const Text('電話、薪資、身分資料'),
                subtitle: Text(
                    [
                      if (e.phone != null) e.phone!,
                      if (e.canSeePay && e.rateAmount != null) '${payTypeLabel(e.ratePayType)} ${ntd(e.rateAmount!)}',
                      if (_exempt?.contains(p.id) ?? false)
                        '不用打卡'
                      else if (_pins?[p.id] case final pin?)
                        pin.hasPin ? '打卡密碼已設定' : '打卡密碼未設定',
                    ].join('・'),
                    style: const TextStyle(fontSize: AppType.small)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pop(c, 'hr'),
              ),
            ],
            // 兩家店：離職＝從名單拿掉，舊資料都留著（老闆 2026-12-12）
            if (leaveRemovesFromList && _canLeave && e != null) ...[
              _sheetLabel('離職'),
              if (e.leaveDate == null)
                ListTile(
                  key: const Key('staff-sheet-leave'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.logout, color: AppColors.bad),
                  title: Text('離職', style: TextStyle(color: AppColors.bad)),
                  subtitle: const Text('從員工名單拿掉；以前的班表、打卡、薪資都留著', style: TextStyle(fontSize: AppType.small)),
                  onTap: () => Navigator.pop(c, 'leave'),
                )
              else
                ListTile(
                  key: const Key('staff-sheet-rejoin'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.undo),
                  title: Text(departed ? '讓他復職，回到名單' : '取消離職'),
                  subtitle: Text(
                      departed ? '回到員工名單和排班選單' : '最後工作日 ${DateFormat('M/d').format(e.leaveDate!)}；取消後照常排班',
                      style: const TextStyle(fontSize: AppType.small)),
                  onTap: () => Navigator.pop(c, 'rejoin'),
                ),
            ],
          ]),
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action.startsWith('unlink:')) return _unlink(p, peers[int.parse(action.substring(7))]);
    switch (action) {
      case 'edit':
        await _edit(p);
      case 'link':
        await _link(p);
      case 'invite':
        await _invite(person: p);
      case 'assign':
        await _assign(p);
      case 'member':
        if (m != null) await _editMember(m);
      case 'perms':
        if (m != null) await _openMemberPerms(m);
      case 'leave':
        if (e == null) return;
        final done = await showStaffLeaveFlow(context,
            membership: widget.membership,
            entry: e,
            pin: _pins?[p.id],
            accountUserId: p.userId,
            accountActive: m?.active,
            canStopAccount: _canManageMember(m));
        if (!done || !mounted) return;
        final gone = await _reloadAndCheckDeparted(p);
        if (mounted) showMessage(context, gone ? '已離職，移到最下面「已離職」' : '已設定最後工作日，過了那天會從名單拿掉');
      case 'rejoin':
        if (e == null) return;
        final ok = await rejoinStaff(context, membership: widget.membership, entry: e, person: p);
        if (!mounted || !ok) return;
        await _loadAll();
        if (mounted) {
          showMessage(context,
              m != null && !m.active ? '已回到員工名單；App 帳號停權了，要用的話點他選「修改身分、停權」恢復' : '已回到員工名單');
        }
      case 'hr':
        if (e == null) return;
        await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => StaffEditScreen(
                membership: widget.membership, entry: e, pin: _pins?[p.id], punchExempt: _exempt?.contains(p.id))));
        _loadAll();
    }
  }

  /// 有帳號、不在班表上的人：對應到班表上的人、加到班表、（老闆）修改身分
  Future<void> _openAccount(MemberInfo m) async {
    final free = [
      for (final p in _people)
        if (p.userId == null && !_departed(p)) p
    ];
    // 店長不能對應自己的帳號（0125）
    final canBind = m.active && (_isOwner || m.userId != _me);
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.card,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
          Text(m.displayName, style: const TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text('${m.email}・${roleLabel(m.role)}${m.active ? '' : '・已停權'}',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          const SizedBox(height: 8),
          Text(swBind('這個帳號還沒對應到班表上的人。要排班、打卡、看自己的薪資單，就對應一下；老闆、打卡平板這類不用排班的，不用理它。'),
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
          if (canBind) ...[
            _sheetLabel('班表'),
            if (free.isNotEmpty)
              ListTile(
                key: const Key('staff-account-bind'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.how_to_reg_outlined),
                title: Text(swBind('他是班表上的誰：對應過去')),
                onTap: () => Navigator.pop(c, 'bind'),
              ),
            ListTile(
              key: const Key('staff-account-add'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.person_add_alt_1),
              title: const Text('加到班表（新增一個人）'),
              subtitle: Text(swBind('用「${m.displayName}」新增，並對應這個帳號'), style: const TextStyle(fontSize: AppType.small)),
              onTap: () => Navigator.pop(c, 'add'),
            ),
          ],
          _sheetLabel('權限'),
          ListTile(
            key: const Key('staff-account-perms'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.tune),
            title: const Text('他能看什麼'),
            subtitle: Text(_permLine(m).$1, style: const TextStyle(fontSize: AppType.small)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.pop(c, 'perms'),
          ),
          if (_canManageMember(m)) ...[
            _sheetLabel('App 帳號'),
            ListTile(
              key: const Key('staff-sheet-member'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.manage_accounts_outlined),
              title: Text(m.active ? '修改身分、停權、重設密碼' : '恢復權限'),
              onTap: () => Navigator.pop(c, 'member'),
            ),
          ],
        ]),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'member':
        await _editMember(m);
      case 'perms':
        await _openMemberPerms(m);
      case 'bind':
        final p = await showModalBottomSheet<ShiftPerson>(
          context: context,
          isScrollControlled: true,
          backgroundColor: AppColors.card,
          builder: (c) => SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
                SheetTitle('「${m.displayName}」是班表上的誰？'),
                const SizedBox(height: 4),
                Text(swBind('只列還沒對應帳號的人。對應好馬上生效：他登入後看得到自己的出勤、薪資單。'),
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                for (final q in free)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(q.label),
                    subtitle: Text([q.isFull ? '正職' : '兼職', if (!q.active) '已隱藏'].join('・'),
                        style: const TextStyle(fontSize: AppType.small)),
                    onTap: () => Navigator.pop(c, q),
                  ),
              ]),
            ),
          ),
        );
        if (p == null || !mounted) return;
        await _bindAccount(p, m);
      case 'add':
        await _addForAccount(m);
    }
  }

  Future<void> _bindAccount(ShiftPerson p, MemberInfo m) async {
    try {
      await AppScope.of(context).repo.assignShiftAccount(p.id, m.userId);
      if (!mounted) return;
      showMessage(context, swBind('對應好了：「${p.label}」就是帳號「${m.displayName}」'));
      await _loadAll();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 用帳號的名字新增一個班表人員，再對應過去
  Future<void> _addForAccount(MemberInfo m) async {
    final repo = AppScope.of(context).repo;
    final full = m.displayName.trim().isEmpty ? '新員工' : m.displayName.trim();
    final nick = full.length > 20 ? full.substring(0, 20) : full;
    if (_people.any((p) => p.name == nick)) {
      showMessage(context, swBind('班表上已經有「$nick」：請改用「他是班表上的誰」對應，或先把那個人改名'), error: true);
      return;
    }
    try {
      await repo.saveShiftPerson(
          _store,
          ShiftPerson(
              id: '',
              name: nick,
              fullName: full.length > 40 ? full.substring(0, 40) : full,
              kind: m.role == Role.parttime ? 'part' : 'full',
              sortOrder: (_people.length + 1) * 10),
          isNew: true);
      final d = await repo.shiftMonth(_store, DateTime.now());
      final created = d.people.where((p) => p.name == nick).firstOrNull;
      if (created == null) throw Exception('message: 新增好了，但找不到這個人，請重新整理,');
      await repo.assignShiftAccount(created.id, m.userId);
      if (!mounted) return;
      showMessage(context, swBind('已加到班表，並對應帳號「${m.displayName}」'));
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
    await _loadAll();
  }

  /// 新增員工（ops 0252，老闆 2026-12-12）：一頁填完，自動產生打卡密碼、要 App 就產生邀請碼（他加入自動對上）
  Future<void> _add() async {
    await Navigator.of(context).push<bool>(
        MaterialPageRoute(
            builder: (_) => StaffAddScreen(
                current: widget.membership,
                takenNames: [for (final p in _people) ...[p.name, if (p.fullName != null) p.fullName!]])));
    // 不管從哪裡離開（完成、返回、手機的返回鍵）都重讀（Codex P2）
    if (mounted) await _loadAll();
  }

  @override
  Widget build(BuildContext context) {
    final bound = {
      for (final p in _people)
        if (p.userId != null) p.userId!
    };
    final accountsOnly = _members.where((m) => m.active && !bound.contains(m.userId)).toList();
    final active = _people.where((p) => p.active).toList();
    final departed = _people.where(_departed).toList();
    final noAccount = active.where((p) => p.userId == null || !p.userVerified).length;
    final noFull = active.where((p) => p.fullName == null).length;
    // 往下捲時把「新增員工」收起來，不擋最下面的開關和人（第四份報告 Q28）；往上捲、到頂又出來
    return ScrollHidesFab(builder: (_, showFab) => Scaffold(
      appBar: AppBar(title: AppConfig.selfSignup ? settingsTitle('員工') : Text(pageTitle('員工', widget.membership.storeName)), actions: [
        // 員工名冊搬家（ops 0170）：只有公版有入口；隱城／小城外這一份畫面不變
        if (AppConfig.selfSignup)
          appBarAction(icon: Icons.import_export, label: '匯入匯出', tooltip: '匯入、匯出員工名冊', onPressed: _openImport),
      ]),
      floatingActionButton: !showFab
          ? null
          : _view == 'members'
              ? ReadOnlyGate(
                  label: '邀請成員',
                  child: FloatingActionButton.extended(
                    key: const Key('staff-invite'),
                    onPressed: _loading ? null : () => _invite(),
                    icon: const Icon(Icons.send_outlined),
                    label: const Text('邀請成員'),
                  ))
              : ReadOnlyGate(label: '新增員工', child: FloatingActionButton.extended(
        key: const Key('staff-add'),
        onPressed: _reordering || _loading ? null : _add,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('新增員工'),
      )),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? ErrorView(
                  message: friendlyError(_error!),
                  onRetry: () {
                    setState(() => _loading = true);
                    _loadAll();
                  })
              : RefreshIndicator(
                  onRefresh: _loadAll,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SegmentedButton<String>(
                        key: const Key('staff-view'),
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                              value: 'members',
                              icon: const Icon(Icons.badge_outlined, size: 18),
                              label: Text('App 成員（${_members.where((m) => m.active).length}）')),
                          ButtonSegment(
                              value: 'people',
                              icon: const Icon(Icons.calendar_month_outlined, size: 18),
                              label: Text('班表上的人（${active.length}）')),
                        ],
                        selected: {_view},
                        onSelectionChanged: (v) => setState(() => _view = v.first),
                      ),
                    ),
                    if (_view == 'members') ..._membersView() else ...[
                    InfoLine(
                      icon: Icons.info_outline,
                      text: '每個人下面三個勾：App 帳號、打卡密碼、薪資',
                      detail: '還沒勾的點那個人就能補上。不用 App 也沒關係，有打卡密碼就能在店裡的平板打卡；'
                          '有 App 帳號，他的手機才看得到自己的班表、出勤和薪資單。',
                    ),
                    if (noAccount > 0 || noFull > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: SectionCard(
                          child: Row(children: [
                            Icon(Icons.info_outline, color: AppColors.warn),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                  [
                                    if (noAccount > 0) '$noAccount 位還沒有 App 帳號（平板照樣能打卡）',
                                    if (noFull > 0) '$noFull 位還沒填全名',
                                  ].join('\n'),
                                  style: const TextStyle(fontSize: AppType.small)),
                            ),
                          ]),
                        ),
                      ),
                    _header('班表上的人（${active.length}）'),
                    if (_people.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text('還沒有人。按「新增員工」邀請他用 App，或只加到班表。',
                            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                      ),
                    // 公版：長按拖曳調整順序（修改清單 #40）；兩家店照舊在人名裡改「排在第幾個」
                    if (AppConfig.selfSignup && _people.length > 1)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text('長按人名可以拖曳調整順序（正職排在兼職前面）',
                            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                      ),
                    if (AppConfig.selfSignup)
                      ReorderableListView(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        buildDefaultDragHandles: false,
                        onReorder: _reorder,
                        children: [
                          for (final (i, p) in _people.indexed)
                            ReorderableDelayedDragStartListener(key: ValueKey(p.id), index: i, child: _personTile(p)),
                        ],
                      )
                    else
                      for (final p in _people)
                        if (!_departed(p)) _personTile(p),
                    if (accountsOnly.isNotEmpty) ...[
                      _header('有 App 帳號、不在班表上（${accountsOnly.length}）'),
                      for (final m in accountsOnly) _accountTile(m),
                    ],
                    // 兩家店：離職的人收在這裡（預設收起來），點開可以看、讓他復職、停用帳號
                    if (departed.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      ListTile(
                        key: const Key('staff-departed'),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                        title: Text('已離職（${departed.length}）',
                            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                        trailing: Icon(_showDeparted ? Icons.expand_less : Icons.expand_more, color: AppColors.muted),
                        onTap: () => setState(() => _showDeparted = !_showDeparted),
                      ),
                      if (_showDeparted) for (final p in departed) _personTile(p),
                    ],
                    const SizedBox(height: 12),
                    Text(
                        leaveRemovesFromList
                            ? '有人離職：點他選「離職」，他就會從名單拿掉；以前的班表、打卡、薪資都留著，舊班表上照樣有他的名字。'
                                '只是暫時不排班（例如請長假），到「班表 → 排班人員」把他改成「不排班」。\n'
                                '邀請時選好他是班表上的誰，他用邀請碼加入就自動對應。'
                                '${_isOwner ? '' : '店長可以替別人對應；自己的、已經對應好要改的，請找老闆。'}'
                            : swBind('人員不會被刪除（避免舊班表對不上）；暫時不排班到「班表 → 排班人員」改成「不排班」。\n'
                            '邀請時選好他是班表上的誰，他用邀請碼加入就自動對應。'
                            '${_isOwner ? '' : '店長可以替別人對應；自己的、已經對應好要改的，請找老闆。'}'),
                        style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                    ],
                  ]),
                ),
    ));
  }
}
