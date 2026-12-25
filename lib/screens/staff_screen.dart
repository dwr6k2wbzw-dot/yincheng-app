import 'package:yincheng_ops/zg_now.dart';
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
import 'staff_leave_todo.dart';
import '../data/staff_leave_todo.dart';
import '../widgets/copy_button.dart';
import '../widgets/perm_switches.dart' show ManagerPayrollSwitch;
import '../widgets/scroll_hides_fab.dart';
import 'attendance_manage_screen.dart' show StaffEditScreen, canViewStaffRate;
import 'member_perms_screen.dart';
import 'members_screen.dart';
import 'staff_import_screen.dart';
import 'store_owner_screen.dart';
import '../widgets/read_only.dart';
import '../widgets/settings_path.dart';

/// 員工（修改清單 #30，老闆 2026-12-06：成員、班表人員、員工資料合成一份名單；兩家店也一起改）：
/// 一個人一列，標出 App 帳號、正職兼職、電話與薪資；點人看到班表、App 帳號、員工資料三段。
/// 邀請時決定他是班表上的誰（ops 0204），用碼加入就自動對應；已經有帳號、不在班表上的，點一下「加到班表」自動連好（2026-12-16 起不再手動對應）。
/// 直接打開「邀請成員」（⋯ 選單，老闆 2026-12-06）：先讀班表上還沒對應帳號的人，讀不到就只能選新增／不排班
Future<void> openInviteScreen(BuildContext context, Membership m) async {
  final state = AppScope.of(context);
  final ownerStores = state.memberships.where((x) => x.role == Role.owner || x.role == Role.manager).toList();
  var people = const <ShiftPerson>[];
  try {
    final month = await state.repo.shiftMonth(m.storeId, zgNow());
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
  const StaffScreen({super.key, required this.membership});
  final Membership membership;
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
    // 老闆 2026-12-16「兩間店也改成跟公版一樣的員工頁內容」：三個版本都有（原本只在公版）
    if (!_isOwner) return;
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

  /// 店長不能動的：自己的帳號、自己對應的那個人
  bool _mine(ShiftPerson p) => !_isOwner && p.userId != null && p.userId == _me;

  Future<void> _reloadPeople() => _loadAll();

  void _reload() => _loadAll();

  /// 一次讀齊：班表上的人、App 帳號、等待加入的邀請、員工資料（看不到的部分讀不到就略過）
  /// 讀了幾次：第一次是打開，之後都是改過東西（新增、改名、離職…）重讀的
  int _loads = 0;

  /// 每次讀完名單就加一，右上角「已離職」那頁跟著換（那頁是另外推上去的畫面）
  final _rev = ValueNotifier<int>(0);

  @override
  void dispose() {
    _rev.dispose();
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
      // 公版：已經排好的調薪（最低工資提醒要看，GPT CR-HR-32）；看不到薪資的人讀到空的
      final ratesF = AppConfig.selfSignup
          ? repo.storePayRates(store).then<Map<String, List<PayRate>>>((v) => v, onError: (_) => <String, List<PayRate>>{})
          : Future.value(const <String, List<PayRate>>{});
      final settingsF = _isOwner
          ? repo.attendanceSettings(store).then<AttendanceSettings?>((v) => v, onError: (_) => null)
          : Future<AttendanceSettings?>.value(null);
      final r = await Future.wait<dynamic>([
        repo.shiftMonth(store, zgNow()),
        repo.storeMembers(store),
        repo.openInvites(store),
      ]);
      final staff = await staffF;
      final pins = await pinsF;
      final exempt = await exemptF;
      // 有人離職才讀「離職要處理的事」（ops 0369）
      final todo = _canLeave && (staff?.any((s) => s.leaveDate != null) ?? false)
          ? await repo.staffLeaveTodo(store).then<List<StaffLeaveTodo>?>((v) => v, onError: (_) => null)
          : null;
      final settings = await settingsF;
      final rates = await ratesF;
      if (!mounted) return;
      setState(() {
        _people = (r[0] as ShiftMonth).people;
        _rates = rates;
        _members = r[1] as List<MemberInfo>;
        _invites = r[2] as List<MemberInvite>;
        _staff = staff;
        _leaveTodo = {for (final t in todo ?? const <StaffLeaveTodo>[]) t.personId: t};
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
    await _stopDeparted();
    await _confirmPending();
    if (mounted) _rev.value++;
  }

  /// 老闆 2026-12-17「按離職就等同於 app 停權」：最後工作日訂在之後的，日子過了打開員工頁時補停
  /// （雲端每天 00:05 也會停；這裡是讓打開的人馬上看到）。老闆、店長；老闆和自己不動（ops 0279）
  Future<void> _stopDeparted() async {
    if (!_canLeave || !mounted) return;
    final todo = _people.where((p) {
      final m = _memberOf(p.userId);
      return _departed(p) && m != null && m.active && m.role != Role.owner && m.userId != _me;
    });
    if (todo.isEmpty) return;
    final repo = AppScope.of(context).repo;
    try {
      if (await repo.stopDepartedAccounts(_store) == 0) return;
      markOverviewDataChanged(); // 收費前報告 資料準確性 7：總覽的人事、損益跟著重算
      final ms = await repo.storeMembers(_store);
      if (mounted) setState(() => _members = ms);
    } catch (_) {} // 沒權限、沒網路：下次再說（雲端每天也會停）
  }

  /// App 帳號自動對應（老闆 2026-12-16「都改為自動對應，不要手動」）：用邀請碼加入的本來就自動連好；
  /// 以前留下來、連上了但還沒確認的，老闆（或店長替別人）打開員工頁時直接確認，不用再一個一個點
  Future<void> _confirmPending() async {
    final todo = [
      for (final p in _people)
        if (p.userId != null && !p.userVerified && !_departed(p) && (_isOwner || (_isManager && !_mine(p)))) p
    ];
    if (todo.isEmpty) return;
    final repo = AppScope.of(context).repo;
    final done = <String>{};
    for (final p in todo) {
      try {
        // 店長也能用的那支（shift_assign_account，0113）：指定同一個帳號＝確認；verifyBinding 只有老闆能用（Codex P2）
        await repo.assignShiftAccount(p.id, p.userId!);
        done.add(p.id);
      } catch (_) {} // 沒權限、沒網路：下次再說
    }
    if (done.isNotEmpty && mounted) {
      final d = await repo.shiftMonth(_store, zgNow()).then<ShiftMonth?>((v) => v, onError: (_) => null);
      if (d != null && mounted) setState(() => _people = d.people);
    }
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
    if (changed) markOverviewDataChanged(); // 收費前報告 資料準確性 7：總覽的人事、損益跟著重算
    if (changed && mounted) {
      setState(() => _people = [for (final p in _people) gone.contains(p.id) && p.active ? inactiveCopy(p) : p]);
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
          title: Text(p == null ? '新增員工' : '修改 ${p.label}'),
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
                      helperText: '例：吧台、外場',
                      helperMaxLines: 2)),
              // 順序改成在名單上長按拖曳（修改清單 #40；兩家店 2026-12-16 也一樣）
              // App 帳號自動對應（老闆 2026-12-16「都改為自動對應，不要手動」）：這裡不再手動指定
              if (p != null && _isOwner && _linkStores.isNotEmpty) ..._linkSection(c, p),
              if (locked)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_mine(p) ? '這是你自己：App 帳號已自動連好' : 'App 帳號：${_accountName(p)}（已自動連好）',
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
      markOverviewDataChanged(); // 收費前報告 資料準確性 7：總覽的人事、損益跟著重算（正職／兼職）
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
    // 拖的是名單上看得到的人；已離職、收起來的（兩家店）留在最後、順序不動
    final shown = [for (final p in _people) if (!_off(p)) p];
    final hidden = [for (final p in _people) if (_off(p)) p];
    final next = [...shown];
    next.insert(to, next.removeAt(from));
    // 正職排在兼職前面：原本就分好組的才擋（兩家店以前用數字排，可能還混在一起，不擋就能慢慢拖好）
    bool grouped(List<ShiftPerson> l) {
      final firstPart = l.indexWhere((p) => !p.isFull);
      return firstPart < 0 || !l.skip(firstPart).any((p) => p.isFull);
    }
    if (grouped(shown) && !grouped(next)) {
      showMessage(context, '正職排在兼職前面，請在同一組裡拖');
      return;
    }
    final before = _people;
    setState(() {
      _people = [...next, ...hidden];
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
      final d = await repo.shiftMonth(_store, zgNow());
      if (mounted) setState(() => _people = d.people);
    } catch (e) {
      if (!mounted) return;
      showMessage(context, friendlyError(e), error: true);
      // 可能存了一半：照資料庫重讀；讀不到才放回拖之前的樣子
      try {
        final d = await repo.shiftMonth(_store, zgNow());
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

  /// 他加入後班表怎麼辦（ops 0204）
  String? _inviteShiftText(MemberInvite i) => switch (i.shiftMode) {
        'new' => '加入後新增到班表',
        'person' => '加入後就是班表上的「${_people.where((p) => p.id == i.shiftPersonId).firstOrNull?.label ?? '（已對應別人）'}」',
        'none' => '只用 App，不上班表',
        _ => null,
      };

  Widget _inviteTile(MemberInvite i, {required bool canRevoke}) {
    // 公版：邀請碼不能重看，忘了或過期就重發一組（老闆 2026-12-03 選）；打卡用帳號的碼在「打卡開始使用」重新產生
    final reissue = canRevoke && !i.kiosk;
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
              i.kiosk ? '$when・到「打卡開始使用」重新產生' : when,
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
                  mode: i.shiftMode!,
                  personId: i.shiftPersonId,
                  // 原本那張選好的「看得到大家的薪水」照樣帶過去（ops 0363）
                  managerPayroll: i.role == Role.manager ? i.perms['payroll'] : null);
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
      showMessage(context, '新的邀請碼產生了，但舊的沒作廢成功（$revokeErr），請在清單上按「×」取消舊的', error: true);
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
          Text('僅顯示一次，登入後需設定新密碼。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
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
    // 公版：改成店長時當場決定看不看得到大家的薪水，預設關（測試報告 A-05）；本來就是店長的顯示現在的樣子
    final seesPay = m.role == Role.manager && (m.effective?['payroll'] ?? false);
    final askPay = AppConfig.selfSignup && m.effective != null;
    final result = await showModalBottomSheet<(Role?, bool?, bool?)>(
      context: context,
      backgroundColor: AppColors.card,
      isScrollControlled: true,
      builder: (c) {
        var role = m.role;
        var payroll = seesPay;
        return StatefulBuilder(
          builder: (c, setSheet) => SafeArea(
            // 可以捲：小手機、字調大時按鈕才按得到
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(m.displayName, style: const TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w700)),
                Text(m.email, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                const SizedBox(height: 12),
                if (m.active) ...[
                  for (final r in invitableRoles) ...[
                    RadioListTile<Role>(
                      value: r,
                      groupValue: role,
                      onChanged: (v) => setSheet(() => role = v!),
                      title: Text(roleLabel(r)),
                      subtitle: Text(roleHint(r, pos: posStoreOf(context)), style: const TextStyle(fontSize: AppType.small)),
                      contentPadding: EdgeInsets.zero,
                    ),
                    if (askPay && r == Role.manager && role == Role.manager)
                      Padding(
                        padding: const EdgeInsets.only(left: 44),
                        child: ManagerPayrollSwitch(
                            keyPrefix: 'member', value: payroll, onChanged: (v) => setSheet(() => payroll = v)),
                      ),
                  ],
                  const SizedBox(height: 8),
                  FilledButton(
                    key: const Key('member-role-save'),
                    onPressed: role == m.role && (role != Role.manager || payroll == seesPay)
                        ? null
                        : () => Navigator.pop(c, (role, null, askPay && role == Role.manager ? payroll : null)),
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
                    onPressed: () => Navigator.pop(c, (null, false, null)),
                    child: const Text('停權（不能再登入看這家店）'),
                  ),
                ] else
                  FilledButton(
                    onPressed: () => Navigator.pop(c, (null, true, null)),
                    child: const Text('恢復權限'),
                  ),
              ]),
            ),
          ),
        );
      },
    );
    if (result == null || !mounted) return;
    final (role, active, payroll) = result;
    if (active == false) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('停權'),
          content: Text('停權「${m.displayName}」？他就不能再看這家店的資料'
              '，也會從員工名單拿掉（在右上角「已離職」找得到）。之後可以再恢復。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('停權')),
          ],
        ),
      );
      if (ok != true) return;
    }
    try {
      if (role != null && askPay) {
        await repo.setMemberRole(storeId, m.userId, role, payroll: payroll, expect: m.role);
      } else {
        await repo.updateMember(storeId, m.userId, role: role, active: active);
      }
      markOverviewDataChanged(); // 收費前報告 資料準確性 7：總覽的人事、損益跟著重算（停權、恢復）
      final person = _personOf(m.userId);
      final stillLeft = person != null && _departed(person);
      if (mounted) {
        showMessage(
            context,
            active == false
                ? '已停權，移到右上角「已離職」'
                : (active == true
                    ? (stillLeft
                        ? '已恢復；他還是離職，要回到名單請點他選「讓他復職」'
                        : '已恢復，回到員工名單')
                    : '已更新身分'));
      }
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
  bool get _isManager => widget.membership.role == Role.manager;
  String? get _me => AppScope.of(context).repo.currentUserId;

  MemberInfo? _memberOf(String? userId) =>
      userId == null ? null : _members.where((m) => m.userId == userId).firstOrNull;
  StaffEntry? _entryOf(String personId) => _staff?.where((e) => e.personId == personId).firstOrNull;

  /// 兩家店：最後工作日已經過了＝離職，移出名單，收進右上角「已離職」（老闆 2026-12-12；資料都留著，見 staff_leave.dart）
  bool _departed(ShiftPerson p) => leaveRemovesFromList && isDeparted(_entryOf(p.id), bizToday());

  /// 班表上的人、App 帳號被停權（沒設離職日也一樣）：也不在名單上（老闆 2026-12-17「已離職或停權的就不要再出現在名單裡」）
  bool _suspended(ShiftPerson p) {
    final m = _memberOf(p.userId);
    return m != null && !m.active;
  }

  /// 不在名單上的人：離職的、帳號停權的
  bool _off(ShiftPerson p) => _departed(p) || _suspended(p);

  /// 設定離職之後重讀名單，回傳他是不是已經收進「已離職」
  Future<bool> _reloadAndCheckDeparted(ShiftPerson p) async {
    await _loadAll();
    return isDeparted(_entryOf(p.id), bizToday());
  }

  /// 設定離職、讓他復職：老闆、店長（同員工資料頁的「設定離職…」）
  bool get _canLeave => _isOwner || widget.membership.role == Role.manager;

  /// 不在名單上的帳號（停權了、也沒連到班表上的人）寫什麼：員工身分＝已離職，
  /// 自訂身分（例如會計）、打卡平板、老闆＝停權（老闆 2026-12-17「身份不是員工的則是停權」）
  String _offLabel(MemberInfo m) =>
      m.label == null && !m.kiosk && m.role != Role.owner ? '已離職' : '停權';

  /// 不在名單上的人：離職的人、帳號停權的人（班表上的、沒連到班表的都算）
  ({List<ShiftPerson> people, List<MemberInfo> members}) _offList() {
    final bound = {for (final p in _people) if (p.userId != null) p.userId!};
    final people = _people.where(_off).toList()
      ..sort((a, b) => (_entryOf(b.id)?.leaveDate ?? DateTime(2000)).compareTo(_entryOf(a.id)?.leaveDate ?? DateTime(2000)));
    return (people: people, members: _sortedMembers(_members.where((m) => !m.active && !bound.contains(m.userId))));
  }

  /// 右上角「已離職」：離職、停權的人都在這裡（老闆 2026-12-17「已離職或停權的就不要再出現在名單裡」），
  /// 點人跟名單上一樣：讓他復職、恢復權限
  Future<void> _openOffList() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ValueListenableBuilder<int>(
        valueListenable: _rev,
        builder: (c, _, __) {
          final off = _offList();
          final empty = off.people.isEmpty && off.members.isEmpty;
          return Scaffold(
            appBar: AppBar(title: const Text('已離職、停權的人')),
            body: ListView(key: const Key('staff-offlist-page'), padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              const InfoLine(
                icon: Icons.info_outline,
                text: '這些人不在員工名單上，App 也登不進這家店',
                detail: '員工離職寫「已離職」，自訂身分（例如會計）停權寫「停權」。'
                    '點人可以「讓他復職」回到名單，或「恢復權限」再用 App；以前的班表、打卡、薪資都留著。',
              ),
              if (empty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text('沒有離職或停權的人', style: TextStyle(color: AppColors.muted)),
                ),
              for (final p in off.people) _personTile(p),
              for (final m in off.members) _memberTile(m),
            ]),
          );
        },
      ),
    ));
  }

  /// 這個人的帳號誰能改對應：老闆；店長替別人、還沒生效的（同班表人員原本的規則，0125）

  /// 修改身分、停權、重設密碼：只有老闆，對象不是自己也不是老闆
  bool _canManageMember(MemberInfo? m) => _isOwner && m != null && m.userId != _me && m.role != Role.owner;

  /// 加他當老闆、把店交給他（ops 0372，公版）：在職的店長才行，正職、兼職要先改成店長
  bool _canOffer(MemberInfo? m) => AppConfig.selfSignup && _canManageMember(m) && m!.active && m.role == Role.manager && !m.kiosk;
  Widget _offerTile(BuildContext sheet) => ListTile(
        key: const Key('staff-sheet-owner'),
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.storefront_outlined),
        title: const Text('加他當老闆、把店交給他'),
        subtitle: const Text('合夥、夫妻，或頂讓', style: TextStyle(fontSize: AppType.small)),
        onTap: () => Navigator.pop(sheet, 'owner'),
      );
  Future<void> _openOwner(MemberInfo m) async {
    await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => StoreOwnerScreen(membership: widget.membership, suggest: m.userId)));
    if (mounted) await _loadAll();
  }

  /// 公版：現在的薪資低於最低工資、或下一次調整後會低於（#17）。看不到薪資、已離職、停用的不提醒
  String? _wageNote(StaffEntry? s) {
    if (s == null || !s.canSeePay || !s.active || s.leaveDate != null) return null;
    final a = s.rateAmount, t = s.ratePayType;
    if (a == null || t == null) return null;
    final today = bizToday();
    return minWageNote(t, a, s.rateEffectiveFrom ?? today, today: today, fullTime: s.kind == 'full', later: _laterRates(s.personId));
  }

  /// 每個人的薪資紀錄（公版；看不到薪資＝空的）
  Map<String, List<PayRate>> _rates = const {};

  /// 這個人已經排好、還沒生效的調薪
  List<LaterRate> _laterRates(String personId) => [
        for (final r in _rates[personId] ?? const <PayRate>[])
          if (r.effectiveFrom.isAfter(bizToday())) (from: r.effectiveFrom, type: r.payType, amount: r.amount)
      ];


  // 同一個調整日、同一薪別的提醒只顯示一次。未來才生效的薪率另列。
  List<Widget> _wageGroups(List<ShiftPerson> active) {
    final today = bizToday();
    final groups = <({String note, bool future}), List<ShiftPerson>>{};
    for (final p in active) {
      final e = _entryOf(p.id);
      if (e == null || !e.canSeePay || !e.active || e.leaveDate != null || !canViewStaffRate(context, widget.membership, e)) continue;
      final amount = e.rateAmount, type = e.ratePayType;
      if (amount == null || type == null) continue;
      final from = e.rateEffectiveFrom ?? today;
      final ref = from.isAfter(today) ? from : today;
      final low = belowMinWage(type, amount, ref, fullTime: e.kind == 'full');
      final note = low ?? belowNextMinWage(type, amount, ref, fullTime: e.kind == 'full', later: _laterRates(p.id));
      if (note == null) continue;
      final label = low != null && from.isAfter(today) ? '${DateFormat('yyyy/M/d').format(from)} 起，$note' : note;
      (groups[(note: label, future: low == null || from.isAfter(today))] ??= []).add(p);
    }
    return [
      for (final future in [false, true])
        for (final g in groups.entries.where((g) => g.key.future == future))
          ExpansionTile(
            key: ValueKey('staff-wage-${g.key.note}'),
            tilePadding: const EdgeInsets.symmetric(horizontal: 4),
            title: Text('${g.value.length} 位${future ? '需留意調薪' : '薪資偏低'}',
                style: TextStyle(color: AppColors.warn, fontWeight: AppFont.heading)),
            subtitle: Text(g.key.note, style: const TextStyle(fontSize: AppType.small)),
            children: [
              for (final p in g.value)
                ListTile(
                  key: Key('staff-wage-person-${p.id}'),
                  title: Text(p.label),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _reordering ? null : () => _editStaff(p),
                ),
            ],
          ),
    ];
  }

  Future<void> _editStaff(ShiftPerson p) async {
    final entry = _entryOf(p.id);
    if (entry == null) return;
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => StaffEditScreen(
            membership: widget.membership, entry: entry, pin: _pins?[p.id], punchExempt: _exempt?.contains(p.id))));
    if (mounted) await _loadAll();
  }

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
    return (permSummary(m.perms, pos: posStoreOf(context)), true);
  }

  Widget _textChip(String text, Role r, {bool muted = false}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: AppColors.cardHigh, borderRadius: BorderRadius.circular(AppRadius.sm)),
        child: Text(text,
            style: TextStyle(
                fontSize: AppType.small, color: muted ? AppColors.muted : (r == Role.owner ? AppColors.warn : null))),
      );

  /// 權限一句話：盾牌＝照身分預設，橘色＝老闆調過
  Widget _permRow(MemberInfo m) {
    final (perm, adjusted) = _permLine(m);
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(children: [
        Icon(adjusted ? Icons.tune : Icons.shield_outlined, size: 14, color: adjusted ? AppColors.warn : AppColors.muted),
        const SizedBox(width: 4),
        Expanded(
          child: Text(perm,
              key: Key('staff-member-perm-${m.userId}'),
              style: TextStyle(fontSize: AppType.small, color: adjusted ? AppColors.warn : AppColors.muted)),
        ),
      ]),
    );
  }

  /// 有 App 帳號、不在班表上的人（老闆、會計、打卡平板，或還沒連結的）：名字、身分（或稱呼）、權限一句話
  Widget _memberTile(MemberInfo m) => ListTile(
        key: Key('staff-member-${m.userId}'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        title: Text('${m.displayName}${m.userId == _me ? '（你）' : ''}',
            style: TextStyle(color: m.active ? null : AppColors.muted)),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              [
                if (!m.active) _offLabel(m),
                if (m.kiosk) '打卡平板' else if (m.active) '不在班表上',
              ].join('・'),
              style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
          _permRow(m),
        ]),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          _textChip(m.roleText, m.role, muted: !m.active),
          const Icon(Icons.chevron_right),
        ]),
        onTap: () => _openAccount(m),
      );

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

  /// 全店的預設開關（沒調過開關的人照這裡；ops 0209、0139）
  List<Widget> _storeSwitches() {
    final settings = _settings;
    // 正職看不看得到營收：只有公版的店能調（資料庫 0209；兩家店的正職一律看得到）
    final money = AppConfig.selfSignup && _isOwner;
    final payroll = settings != null && settings.canEdit;
    return [
      if (money || payroll) _header('全店的預設（沒調過開關的人照這裡）'),
      if (money) ...[
        SwitchListTile(
          key: const Key('staff-money-switch'),
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          value: AppScope.of(context).staffMoney,
          onChanged: _savingMoney ? null : _setStaffMoney,
          title: const Text('正職看得到營收和進貨成本'),
          subtitle: const Text('開著＝正職看得到全店營收、成本率、進貨單價，LINE 群組裡也問得到營業額；關掉＝正職照樣能記日結、記進貨，只看得到昨天和今天的',
              style: TextStyle(fontSize: AppType.small)),
        ),
      ],
      if (payroll)
        SwitchListTile(
          key: const Key('staff-payroll-switch'),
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
    final gone = _off(p);
    final exempt = _exempt?.contains(p.id) ?? false;
    final checks = gone
        ? const <StaffCheck>[]
        : staffChecks(
            p: p,
            hasAccount: p.userId != null && p.userVerified,
            invited: pending != null,
            hasPin: exempt ? null : _pins?[p.id]?.hasPin,
            hasPay: e != null && e.canSeePay && canViewStaffRate(context, widget.membership, e) ? e.rateAmount != null : null,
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
              // 帳號停權、沒設離職（或最後工作日還沒到）：員工寫「已離職」、自訂身分寫「停權」（老闆 2026-12-17）
              if (!_departed(p) && m != null && !m.active) _offLabel(m),
              if (linkSummary(p, _linkStores) case final l?) l,
              if (m != null && !gone) 'App：${m.roleText}${m.active ? '' : '（已停權）'}',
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
        // 有 App 帳號的：權限一句話（調過的橘色；老闆 2026-12-16「一個成員名單」）
        if (m != null && !gone && m.active) _permRow(m),
        // 離職還沒處理的事（ops 0369，D-16）
        if (_leaveTodo[p.id] case final t? when t.remind(bizToday()))
          Text('離職還沒處理：${t.open.join('、')}',
              key: Key('staff-leave-todo-${p.id}'), style: TextStyle(fontSize: AppType.small, color: AppColors.warn)),
        // 現在的薪資低於最低工資、或下一次調整後會低於（#17）
        if (!AppConfig.selfSignup)
          if (_wageNote(e) case final w?) Text(w, style: TextStyle(fontSize: AppType.small, color: AppColors.warn)),
      ]),
      trailing: const Icon(Icons.chevron_right),
      // 拖曳的順序還在存：先不開（存順序會一起送這個人的資料，同時改會被蓋掉；Codex P2）
      onTap: _reordering ? null : () => _openPerson(p),
    );
  }

  /// 離職要處理的事（ops 0369）：打勾之後名單上的提醒跟著變
  Map<String, StaffLeaveTodo> _leaveTodo = const {};
  Future<void> _showLeaveTodo(String personId) async {
    final t = _leaveTodo[personId];
    if (t == null) return;
    final after = await showStaffLeaveTodo(context, t);
    if (!mounted || identical(after, t)) return;
    setState(() => _leaveTodo = {..._leaveTodo, personId: after});
    _rev.value++;
  }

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
              if (_canManageMember(m)) ...[
                ListTile(
                  key: const Key('staff-sheet-member'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.manage_accounts_outlined),
                  title: const Text('修改身分、停權、重設密碼'),
                  onTap: () => Navigator.pop(c, 'member'),
                ),
                if (_canOffer(m)) _offerTile(c),
              ],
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
                      if (e.canSeePay && canViewStaffRate(context, widget.membership, e) && e.rateAmount != null) '${payTypeLabel(e.ratePayType)} ${ntd(e.rateAmount!)}',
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
                  subtitle: Text(p.userId == null ? '從員工名單拿掉；以前的班表、打卡、薪資都留著' : '從員工名單拿掉，App 帳號一起停權；以前的班表、打卡、薪資都留著',
                      style: const TextStyle(fontSize: AppType.small)),
                  onTap: () => Navigator.pop(c, 'leave'),
                )
              else ...[
                if (_leaveTodo[p.id] case final t?)
                  ListTile(
                    key: const Key('staff-sheet-leave-todo'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.checklist_outlined),
                    title: const Text('離職要處理的事'),
                    subtitle: Text(t.open.isEmpty ? '都處理好了' : '還沒處理：${t.open.join('、')}',
                        style: TextStyle(fontSize: AppType.small, color: t.open.isEmpty ? null : AppColors.warn)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.pop(c, 'leave-todo'),
                  ),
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
      case 'member':
        if (m != null) await _editMember(m);
      case 'owner':
        if (m != null) await _openOwner(m);
      case 'perms':
        if (m != null) await _openMemberPerms(m);
      case 'leave':
        if (e == null) return;
        final done = await showStaffLeaveFlow(context,
            membership: widget.membership,
            entry: e,
            pin: _pins?[p.id],
            accountUserId: p.userId,
            accountActive: m?.active);
        if (!done || !mounted) return;
        final gone = await _reloadAndCheckDeparted(p);
        if (mounted) {
          showMessage(
              context,
              gone
                  ? '已離職${m != null && m.active ? '，App 帳號也停權了' : ''}；在右上角「已離職」找得到他'
                  : '已設定最後工作日，過了那天會從名單拿掉${m != null && m.active ? '、App 帳號自動停權' : ''}');
          await _showLeaveTodo(p.id);
        }
      case 'leave-todo':
        await _showLeaveTodo(p.id);
      case 'rejoin':
        if (e == null) return;
        final ok = await rejoinStaff(context, membership: widget.membership, entry: e, person: p);
        if (!mounted || !ok) return;
        // 復職＝App 帳號也恢復（老闆；店長改不了別人的帳號，請老闆恢復）。
        // 最後工作日還沒到的「取消離職」不動帳號：帳號是老闆另外停的，不能跟著打開（Codex P2）
        var restored = false;
        if (departed && m != null && !m.active && _canManageMember(m)) {
          try {
            await AppScope.of(context).repo.updateMember(_store, m.userId, active: true);
            restored = true;
          } catch (_) {}
        }
        await _loadAll();
        if (mounted) {
          showMessage(
              context,
              !departed
                  ? m == null || m.active
                      ? '已取消離職'
                      : '已取消離職；App 帳號還是停權，${_isOwner ? '要恢復點他選「修改身分、停權」' : '要請老闆恢復'}'
                  : m == null || m.active
                  ? '已復職，回到員工名單'
                  : restored
                      ? '已復職，回到員工名單，App 帳號也恢復了'
                      : _isOwner
                          ? '已復職，回到員工名單；App 帳號沒有恢復成功，點他選「修改身分、停權」再試一次'
                          : '已復職，回到員工名單；App 帳號要請老闆恢復');
        }
      case 'hr':
        await _editStaff(p);
    }
  }

  /// 有帳號、不在班表上的人：加到班表（自動連到這個帳號）、權限、（老闆）修改身分。
  /// 老闆 2026-12-16「app 對應帳號都改為自動對應，不要手動」：拿掉「他是班表上的誰」手動挑人
  Future<void> _openAccount(MemberInfo m) async {
    // 店長不能把自己的帳號加到班表（0125）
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
          Text('${m.email}・${m.label ?? roleLabel(m.role)}${m.active ? '' : '・${_offLabel(m)}'}',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          const SizedBox(height: 8),
          Text(
              m.active
                  ? '他不在班表上。要排班、打卡，按「加到班表」，會自動連到這個帳號；老闆、會計這類不用排班的，不用理它。'
                  : _canManageMember(m)
                      ? '他現在登不進這家店，也不在員工名單上。按「恢復權限」就能再用 App、回到名單。'
                      : '他現在登不進這家店，也不在員工名單上。要恢復請找老闆。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
          if (canBind) ...[
            _sheetLabel('班表'),
            ListTile(
              key: const Key('staff-account-add'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.person_add_alt_1),
              title: const Text('加到班表'),
              subtitle: Text('用「${m.displayName}」加到班表，自動連到這個帳號', style: const TextStyle(fontSize: AppType.small)),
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
            if (_canOffer(m)) _offerTile(c),
          ],
        ]),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'member':
        await _editMember(m);
      case 'owner':
        await _openOwner(m);
      case 'perms':
        await _openMemberPerms(m);
      case 'add':
        await _addForAccount(m);
    }
  }

  /// 用帳號的名字新增一個班表人員，再對應過去
  Future<void> _addForAccount(MemberInfo m) async {
    final repo = AppScope.of(context).repo;
    final full = m.displayName.trim().isEmpty ? '新員工' : m.displayName.trim();
    final nick = full.length > 20 ? full.substring(0, 20) : full;
    if (_people.any((p) => p.name == nick)) {
      showMessage(context, '班表上已經有「$nick」：先把那個人改名，再加一次', error: true);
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
      final d = await repo.shiftMonth(_store, zgNow());
      final created = d.people.where((p) => p.name == nick).firstOrNull;
      if (created == null) throw Exception('message: 新增好了，但找不到這個人，請重新整理,');
      await repo.assignShiftAccount(created.id, m.userId);
      markOverviewDataChanged(); // 收費前報告 資料準確性 7：總覽的人事、損益跟著重算
      if (!mounted) return;
      showMessage(context, '已加到班表，自動連到帳號「${m.displayName}」');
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
    // 老闆 2026-12-16「員工那就統一一個 app 成員就好，不用有班表成員」：一份名單，標題用店名（例如「barway成員」）
    final shown = [for (final p in _people) if (!_off(p)) p];
    final accountsOnly = _sortedMembers(_members.where((m) => m.active && !bound.contains(m.userId)));
    // 離職、停權的人不在名單上（老闆 2026-12-17），收在右上角「已離職」
    final off = _offList();
    final offCount = off.people.length + off.members.length;
    final active = shown.where((p) => p.active).toList();
    final firstStaff = AppConfig.selfSignup && shown.isEmpty && !_loading && _error == null && widget.membership.isManager;
    final switches = _storeSwitches();
    final noAccount = active.where((p) => p.userId == null || !p.userVerified).length;
    final noFull = active.where((p) => p.fullName == null).length;
    final storeName = widget.membership.storeName;
    // 往下捲時把「新增員工」收起來，不擋最下面的開關和人（第四份報告 Q28）；往上捲、到頂又出來
    return ScrollHidesFab(builder: (_, showFab) => Scaffold(
      appBar: AppBar(title: AppConfig.selfSignup ? settingsTitle('員工') : Text(pageTitle('員工', storeName)), actions: [
        // 員工名冊搬家（ops 0170）：老闆 2026-12-16 起三個版本都有
        appBarAction(
            key: const Key('staff-offlist'),
            icon: Icons.person_off_outlined,
            label: offCount == 0 ? '已離職' : '已離職 $offCount',
            tooltip: '已離職、停權的人（不在名單上）',
            // 三個版本都寫字（兩家店其他按鈕只有圖示）：老闆 2026-12-17 要找得到離職、停權的人
            labeled: true,
            stacked: true,
            onPressed: _loading ? null : _openOffList),
        appBarAction(
            icon: Icons.import_export, label: '匯入匯出', tooltip: '匯入、匯出員工名冊', stacked: true, onPressed: _openImport),
        if (AppConfig.selfSignup) const SizedBox(width: 8),
      ]),
      // 加人只剩這一個入口：要排班的、只用 App 的（會計、另一位老闆）、自訂身分都從這裡
      floatingActionButton: !showFab || firstStaff
          ? null
          : ReadOnlyGate(
              label: '新增員工',
              child: FloatingActionButton.extended(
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
                    if (firstStaff)
                      SectionCard(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          const Text('班表還沒有員工', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
                          const SizedBox(height: 12),
                          ReadOnlyGate(
                            label: '新增員工',
                            child: FilledButton.icon(
                              key: const Key('staff-add'),
                              onPressed: _add,
                              icon: const Icon(Icons.person_add_alt_1),
                              label: const Text('新增員工'),
                            ),
                          ),
                          const SizedBox(height: 8),
                          ReadOnlyGate(
                            label: '匯入 Excel',
                            child: OutlinedButton.icon(
                              key: const Key('staff-empty-import'),
                              onPressed: _openImport,
                              icon: const Icon(Icons.upload_file_outlined),
                              label: const Text('匯入 Excel'),
                            ),
                          ),
                        ]),
                      ),
                    if (AppConfig.selfSignup) ..._wageGroups(active),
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
                                    if (noAccount > 0) '$noAccount 位還沒用 App（平板照樣能打卡）',
                                    if (noFull > 0) '$noFull 位還沒填全名',
                                  ].join('\n'),
                                  style: const TextStyle(fontSize: AppType.small)),
                            ),
                          ]),
                        ),
                      ),
                    _header('$storeName成員（${shown.length + accountsOnly.length}）'),
                    if (!firstStaff && shown.isEmpty && accountsOnly.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text('還沒有人。按「新增員工」填名字、選身分就好。',
                            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                      ),
                    // 長按拖曳調整順序（修改清單 #40；兩家店 2026-12-16 起也一樣）
                    if (shown.length > 1)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 2), // 跟上面「○○成員」對齊
                        child: Text('長按人名調整順序，正職在前',
                            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                      ),
                    ReorderableListView(
                      key: const Key('staff-list'),
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      buildDefaultDragHandles: false,
                      onReorder: _reorder,
                      children: [
                        for (final (i, p) in shown.indexed)
                          ReorderableDelayedDragStartListener(key: ValueKey(p.id), index: i, child: _personTile(p)),
                      ],
                    ),
                    for (final m in accountsOnly) _memberTile(m),
                    if (_invites.isNotEmpty) ...[
                      _header('等待加入（邀請碼還沒被使用）'),
                      for (final i in _invites) _inviteTile(i, canRevoke: _isOwner || i.invitedBy == _me),
                    ],
                    if (firstStaff) ...[
                      if (switches.isNotEmpty)
                        ExpansionTile(
                          key: const Key('staff-defaults'),
                          title: const Text('員工權限'),
                          children: switches,
                        ),
                    ] else ...[
                      ...switches,
                      const SizedBox(height: 12),
                      Text(
                        '有人離職：點他選「離職」，他就會從名單拿掉，App 帳號一起停權；以前的班表、打卡、薪資都留著，舊班表上照樣有他的名字。'
                        '離職、停權的人在右上角「已離職」，點他可以讓他復職或恢復權限。'
                        '只是暫時不排班（例如請長假），到「班表 → 排班人員」把他改成「$noAutoShiftLabel」。',
                        key: const Key('staff-leave-note'),
                        style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                    ],
                  ]),
                ),
    ));
  }
}
