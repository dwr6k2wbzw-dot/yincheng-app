import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/booking_profile.dart';
import '../data/payroll.dart';
import '../data/models.dart';
import '../data/onboarding.dart';
import '../data/pos.dart';
import '../data/repository.dart';
import '../data/reservation_models.dart';
import '../data/revenue_lines.dart';
import '../data/signup.dart';
import '../data/store_features.dart';
import '../data/store_hours.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/copy_button.dart';
import '../widgets/slug_input.dart';
import 'booking_page_screen.dart';
import 'home_icon_screen.dart';
import 'onboarding_screen.dart';
import 'payroll_settings_screen.dart' show askPayrollCompany;
import 'reservations_screen.dart';
import 'store_kind_screen.dart';
import '../widgets/settings_path.dart';
import '../data/biz_cutoff.dart';
import '../data/cutoff_split.dart';

/// 店家資料（公版，試用報告 2026-12-02：「⋯」選單找不到店家資料；2026-12-12 起兩家店也有）。
/// 一頁看到、也在這裡改：店名、類型、客人看到的店名地址電話（存在訂位設定）、訂位網址、損益表抬頭、薪資單抬頭
/// （老闆 2026-12-12「店名、地址、電話、抬頭都放店家資料」：原本分在訂位設定、損益設定、薪資四個地方）。
/// 店名：公版的老闆可以自己改（ops 0202，30 天內最多 3 次），店長、員工只能看。
class StoreInfoScreen extends StatefulWidget {
  const StoreInfoScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<StoreInfoScreen> createState() => _StoreInfoScreenState();
}

class _StoreInfoScreenState extends State<StoreInfoScreen> {
  ReservationSettings? _rs;
  BookingProfile? _profile; // 掌櫃：中文簡稱改在這頁（老闆 2026-12-15）
  BookingSlugInfo? _slugInfo; // 掌櫃：訂位網址可以改一次（ops 0286）
  String? _plTitle;
  PayrollSettings? _pay;
  bool _loading = true;
  String? _err;
  bool _saving = false;

  bool get _owner => widget.membership.role == Role.owner;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final repo = AppScope.of(context).repo;
      final store = widget.membership.storeId;
      final rs = await repo.reservationSettings(store);
      // 抬頭只有老闆看得到、改得到；讀不到不擋這一頁
      final pl = _owner ? await repo.plTitle(store).then<String?>((v) => v, onError: (_) => null) : null;
      final pay = _owner
          ? await repo.payrollSettings(store).then<PayrollSettings?>((v) => v, onError: (_) => null)
          : null;
      final profile = AppConfig.selfSignup && _owner && rs != null
          ? await repo.bookingProfile(store).then<BookingProfile?>((v) => v, onError: (_) => null)
          : null;
      final slugInfo = AppConfig.selfSignup && _owner && rs != null
          ? await repo.bookingSlugInfo(store).then<BookingSlugInfo?>((v) => v, onError: (_) => null)
          : null;
      if (mounted) {
        setState(() {
          _rs = rs;
          _profile = profile;
          _slugInfo = slugInfo;
          _plTitle = pl;
          _pay = pay;
          _loading = false;
          _err = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _err = friendlyError(e);
        });
      }
    }
  }

  Future<void> _push(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (mounted) _load();
  }

  /// 目前這家店（改了店名之後店家清單會重讀，畫面上要用新的）
  Membership _current(AppState state) =>
      state.memberships.where((x) => x.storeId == widget.membership.storeId).firstOrNull ?? widget.membership;

  Future<void> _rename() async {
    final state = AppScope.of(context);
    final m = _current(state);
    final rs = _rs;
    final done = await showDialog<({String name, bool bookingFailed})>(
      context: context,
      builder: (_) => _RenameDialog(
        repo: state.repo,
        storeId: m.storeId,
        oldName: m.storeName,
        // 訂位頁上的名字跟店名一樣：預設一起改；不一樣（另外取的）就不動，只提醒
        bookingName: rs?.displayName.trim(),
      ),
    );
    if (done == null || !mounted) return;
    try {
      await state.reloadMembershipsKeep();
    } catch (_) {
      // 店名已經改好了，清單晚一點重讀就會換：不打擾
    }
    if (!mounted) return;
    _load();
    if (done.bookingFailed) {
      // 店名改好了，訂位頁的名字沒改到：用錯誤樣式的提示條講清楚（不會自己消失太快）
      showMessage(context, '店名已改成「${done.name}」，但訂位頁上的名字沒改到，請到訂位設定再改一次', error: true);
    } else {
      showMessage(context, '店名已改成「${done.name}」', top: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final m = _current(state);
    final kind = storeKindLabel(StoreFeatures.ofStore(m.storeId).storeKind);
    final sample = state.repo.isSampleStore(m.storeId);
    return Scaffold(
      appBar: AppBar(title: settingsTitle('店家資料')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _err != null
              ? ErrorView(
                  message: _err!,
                  onRetry: () {
                    setState(() => _loading = true);
                    _load();
                  })
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                      SectionCard(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _row('店名', m.storeName),
                              // 選錯可以改（ops 0372，公版；兩家店照舊）
                              Row(children: [
                                Expanded(child: _row('類型', kind.isEmpty ? '—' : kind)),
                                if (AppConfig.selfSignup && _owner && !sample)
                                  TextButton(
                                    key: const Key('store-kind'),
                                    onPressed: _saving ? null : () => _push(StoreKindScreen(membership: m)),
                                    child: const Text('改'),
                                  ),
                              ]),
                              // ops 0273：營業日幾點換日（公版，老闆能改；兩家店照舊凌晨 6 點，日報表同步靠這個）
                              if (AppConfig.selfSignup)
                                Row(children: [
                                  Expanded(child: _row('營業日換日', '${bizCutoffText(bizCutoffOf(m.storeId))}（之前算前一天）')),
                                  if (_owner && !sample)
                                    TextButton(
                                      key: const Key('store-day-cutoff'),
                                      onPressed: _saving ? null : () => _editCutoff(m),
                                      child: const Text('改'),
                                    ),
                                ]),
                              _row('你的身分', membershipTitle(m)),
                              const SizedBox(height: 4),
                              // 日報表同步的店（兩家店）店名是日報表、iCHEF 的鑰匙，資料庫也擋（0202）
                              if (_owner && !sample && !StoreFeatures.ofStore(m.storeId).excelSynced)
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton.icon(
                                    key: const Key('store-rename'),
                                    onPressed: _rename,
                                    icon: const Icon(Icons.edit_outlined, size: 20),
                                    label: const Text('改店名'),
                                  ),
                                )
                              else
                                InfoLine(
                                  icon: null,
                                  text: sample
                                      ? '範例店的店名不能改'
                                      : (StoreFeatures.ofStore(m.storeId).excelSynced ? '店名要改請找後台（日報表、iCHEF 都靠店名對應）' : '店名只有老闆能改'),
                                ),
                            ]),
                      ),
                      if (AppConfig.selfSignup) ...[
                        const SizedBox(height: 12),
                        SectionCard(
                          child: Material(
                            type: MaterialType.transparency,
                            child: ListTile(
                              key: const Key('store-home-icon'),
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.add_to_home_screen),
                              title: const Text('桌面圖示'),
                              subtitle: const Text('預覽店名、Logo 和底色'),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: _saving ? null : () => _push(HomeIconScreen(membership: m)),
                            ),
                          ),
                        ),
                      ],
                      // 早餐店、小吃店放點單：沒有線上訂位，不顯示訂位頁的資料（ops 0278）
                      if (!AppScope.of(context).isPosMode(m.storeId)) ...[
                        const SizedBox(height: 12),
                        _customerCard(),
                      ] else ...[
                        const SizedBox(height: 12),
                        _orderLinkCard(m),
                      ],
                      if (_owner) ...[
                        const SizedBox(height: 12),
                        _titlesCard(m),
                      ],
                    ]),
    );
  }

  /// 點單的店：外帶點餐網址（ops 0278）
  Widget _orderLinkCard(Membership m) => FutureBuilder<PosMenu>(
        future: _posMenu ??= AppScope.of(context).repo.posMenu(m.storeId),
        builder: (c, snap) {
          final s = snap.data?.settings;
          return SectionCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('外帶點餐網址', style: TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(s == null ? '讀取中…' : (s.acceptOnline ? '客人掃碼點餐開著' : '客人掃碼點餐關著：到「設定 → 掃碼點餐」打開'),
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              if (s != null && s.publicKey.isNotEmpty) ...[
                const SizedBox(height: 8),
                SelectableText(posOrderUrl(s.publicKey), style: const TextStyle(fontSize: AppType.small)),
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerLeft, child: CopyButton(text: posOrderUrl(s.publicKey), label: '複製網址')),
              ],
            ]),
          );
        },
      );
  Future<PosMenu>? _posMenu;

  /// 客人在訂位頁、確認信上看到的店名、地址、電話（存在訂位設定裡）
  Widget _customerCard() {
    final rs = _rs;
    final m = _current(AppScope.of(context));
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('客人看到的資料',
            style: TextStyle(
                fontSize: AppType.title, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text('訂位頁和確認信上會顯示',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        const SizedBox(height: 10),
        if (rs == null) ...[
          Text('還沒設定線上訂位。地址、電話在設定線上訂位時一起填。',
              style: TextStyle(
                  color: AppColors.muted, fontSize: AppType.body, height: 1.5)),
          if (_owner) ...[
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: () => _push(OnboardingScreen(membership: m)),
              icon: const Icon(Icons.event_available_outlined),
              label: const Text('設定線上訂位'),
            ),
          ],
        ] else ...[
          // 掌櫃只有一個店名（老闆 2026-12-15）：訂位頁、確認信用店名；以前另外取過名字的才列出來、可以一鍵改回店名
          if (!AppConfig.selfSignup)
            _row('訂位頁店名',
                rs.displayName.trim().isEmpty ? m.storeName : rs.displayName)
          else if (rs.displayName.trim().isNotEmpty && rs.displayName.trim() != m.storeName.trim()) ...[
            _row('訂位頁店名', rs.displayName),
            if (_owner)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const Key('store-align-name'),
                  onPressed: _saving
                      ? null
                      : () => _saveWith(
                          () => AppScope.of(context).repo.saveReservationSettings(m.storeId, {'display_name': m.storeName}),
                          '訂位頁改成用店名「${m.storeName}」'),
                  child: Text('訂位頁也改用店名「${m.storeName}」'),
                ),
              ),
          ],
          if (AppConfig.selfSignup && _owner && _profile != null)
            _shortNameRow(_profile!, m),
          _row('地址',
              rs.address?.trim().isNotEmpty == true ? rs.address! : '還沒填'),
          _row('電話', rs.phone?.trim().isNotEmpty == true ? rs.phone! : '還沒填'),
          _row('訂位網址', reservationPageUrl(rs.slug), selectable: true),
          // 掌櫃（收費前第 1 批）：建好之後老闆可以改一次，舊網址自動轉到新的（ops 0286）
          if (_slugInfo?.canChange == true)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('store-change-slug'),
                onPressed: _saving ? null : () => _changeSlug(rs),
                icon: const Icon(Icons.link, size: 20),
                label: const Text('改訂位網址（只能改一次）'),
              ),
            )
          else if (_slugInfo?.oldSlug != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('訂位網址已經改過一次；舊網址 ${reservationPageUrl(_slugInfo!.oldSlug!)} 會自動轉到這裡',
                  key: const Key('store-slug-changed'),
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
            ),
          if (_owner)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('store-edit-contact'),
                onPressed: _saving ? null : () => _editContact(rs, m),
                icon: const Icon(Icons.edit_outlined, size: 20),
                label: Text(AppConfig.selfSignup ? '改地址、電話' : '改店名、地址、電話'),
              ),
            ),
          if (!_owner)
            Text('店名、地址、電話由老闆在這裡修改',
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          const SizedBox(height: 8),
          // 訂位設定、訂位頁的樣子店長也能改（ops 0374）；「訂位」被老闆關掉的店長不行
          if (m.inArea('reservations')?.isManager ?? false) ...[
            Divider(height: 1, color: AppColors.line),
            _link(Icons.tune, '訂位設定', '時段、名額',
                () => _push(ReservationSettingsScreen(membership: m, settings: rs))),
            _link(Icons.palette_outlined, '訂位頁的樣子', AppConfig.selfSignup ? '改 logo、封面照、外語、低消' : '改 logo、封面照、大標、低消',
                () => _push(BookingPageScreen(membership: m, settings: rs))),
          ],
        ],
      ]),
    );
  }

  /// 改客人看到的店名、地址、電話（存在訂位設定；原本在訂位設定裡改）
  Future<void> _editContact(ReservationSettings rs, Membership m) async {
    final name = TextEditingController(text: rs.displayName);
    final addr = TextEditingController(text: rs.address ?? '');
    final phone = TextEditingController(text: rs.phone ?? '');
    String? nameErr;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(AppConfig.selfSignup ? '客人看到的地址、電話' : '客人看到的店名、地址、電話'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              // 掌櫃：店名在上面「改店名」改，這裡不再有第二個店名（老闆 2026-12-15）
              if (!AppConfig.selfSignup)
              TextField(
                  key: const Key('contact-name'),
                  controller: name,
                  maxLength: 40,
                  onChanged: (_) => nameErr == null ? null : set(() => nameErr = null),
                  decoration: InputDecoration(labelText: '訂位頁顯示的店名', counterText: '', errorText: nameErr)),
              const SizedBox(height: 8),
              TextField(
                  key: const Key('contact-address'),
                  controller: addr,
                  maxLength: 200,
                  maxLines: 2,
                  minLines: 1,
                  decoration: const InputDecoration(labelText: '地址（訂位頁、確認信顯示，可點開地圖）', counterText: '')),
              const SizedBox(height: 8),
              TextField(
                  key: const Key('contact-phone'),
                  controller: phone,
                  maxLength: 30,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: '電話（訂位頁可直接撥打）', counterText: '')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(
                onPressed: () {
                  if (!AppConfig.selfSignup && name.text.trim().isEmpty) {
                    set(() => nameErr = '請填店名');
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
    await _saveWith(
        () => AppScope.of(context).repo.saveReservationSettings(m.storeId, {
              if (!AppConfig.selfSignup) 'display_name': name.text.trim(),
              'address': addr.text.trim().isEmpty ? null : addr.text.trim(),
              'phone': phone.text.trim().isEmpty ? null : phone.text.trim(),
            }),
        '已儲存');
  }

  /// 簡稱：只用在另一家店訂位頁的「姊妹店」卡片，空白＝用店名（掌櫃，老闆 2026-12-15 從訂位頁的樣子搬過來）
  /// 營業日幾點換日（ops 0273）：00:00～06:00，每半小時一格；只影響之後新記的營收、進貨、打卡
  /// 換日時間會不會切到營業中或上班中的時間；讀不到就不問（照舊可以改）
  Future<String?> _cutoffSplit(Repository repo, String store, int cutoff) async {
    final r = await Future.wait<Object?>([
      repo.storeHours(store).then<StoreHours?>((v) => v, onError: (_) => null),
      // 班別、兼職時段跟著班表一起讀
      repo.shiftMonth(store, bizMonth()).then<ShiftOptions?>((v) => v.options, onError: (_) => null),
      repo.shiftMarkTimes(store).then<List<ShiftMarkTime>>((v) => v, onError: (_) => const <ShiftMarkTime>[]),
    ]);
    final h = r[0] as StoreHours?;
    final o = r[1] as ShiftOptions?;
    return cutoffSplits(cutoff, [
      for (var d = 1; d <= 7; d++)
        for (final (open, close) in h?.partsOn(d) ?? const <HoursPart>[]) '$open-$close',
      for (final x in o?.codes ?? const <ShiftMarkOption>[]) x.timeRange ?? '',
      ...?o?.ranges,
      for (final x in r[2] as List<ShiftMarkTime>) x.timeRange,
    ]);
  }

  Future<void> _editCutoff(Membership m) async {
    final now = bizCutoffOf(m.storeId);
    final picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('營業日幾點換日', style: TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
            const SizedBox(height: 4),
            Text('換日時間前的營收、進貨和打卡算前一天。'
                '已經記好的營收、進貨、打卡日期不會變；還沒到的凌晨訂位，客人到店的時間不變，但會改算到另一個營業日，'
                '排在「只有那天加開」的桌如果新的那天沒開，會改成待排桌。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 8),
            for (var v = 0; v <= 360; v += 30)
              ListTile(
                key: Key('day-cutoff-$v'),
                contentPadding: EdgeInsets.zero,
                title: Text(bizCutoffText(v)),
                trailing: v == now ? Icon(Icons.check, color: AppColors.primary, semanticLabel: '目前') : null,
                onTap: () => Navigator.pop(c, v),
              ),
          ]),
        ),
      ),
    );
    if (picked == null || picked == now || !mounted) return;
    final state = AppScope.of(context);
    // 比最晚的打烊、下班還早（或比最早的開門還晚）：先問一句（測試報告 A-16）
    final split = await _cutoffSplit(state.repo, m.storeId, picked);
    if (!mounted) return;
    if (split != null) {
      final go = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('同一個晚上會被分成兩天'),
          content: Text('$split\n\n通常選在打烊、大家都下班之後。', style: const TextStyle(height: 1.5)),
          actions: [
            TextButton(
                key: const Key('day-cutoff-anyway'),
                onPressed: () => Navigator.pop(c, true),
                child: Text('還是改成${bizCutoffText(picked)}')),
            FilledButton(onPressed: () => Navigator.pop(c, false), child: const Text('重新選')),
          ],
        ),
      );
      if (go == null || !mounted) return;
      if (!go) return _editCutoff(m);
    }
    setState(() => _saving = true);
    try {
      await state.repo.setStoreDayCutoff(m.storeId, picked);
      rememberBizCutoff(m.storeId, '${(picked ~/ 60).toString().padLeft(2, '0')}:${(picked % 60).toString().padLeft(2, '0')}');
      if (state.current?.storeId == m.storeId) setBizCutoff(picked);
      if (mounted) showMessage(context, '改好了：${bizCutoffText(picked)}換日');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _shortNameRow(BookingProfile p, Membership m) {
    final v = p.shortName['zh'] ?? '';
    return Row(children: [
      Expanded(child: _row('簡稱', v.isEmpty ? '沒設（姊妹店卡片用店名）' : v)),
      TextButton(
        key: const Key('store-short-name'),
        onPressed: _saving ? null : () => _editShortName(p, m),
        child: const Text('改'),
      ),
    ]);
  }

  Future<void> _editShortName(BookingProfile p, Membership m) async {
    final c = TextEditingController(text: p.shortName['zh'] ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('簡稱（選填）'),
        content: TextField(
          key: const Key('store-short-name-field'),
          controller: c,
          maxLength: 40,
          autofocus: true,
          decoration: const InputDecoration(
              labelText: '簡稱', helperText: '只用在姊妹店卡片上；空白＝用店名', helperMaxLines: 2),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('儲存')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // 先讀最新的訂位頁設定再改簡稱，不蓋掉別的裝置剛改的 logo、低消
    await _saveWith(() async {
      final repo = AppScope.of(context).repo;
      final fresh = await repo.bookingProfile(m.storeId) ?? p;
      await repo.saveBookingProfile(m.storeId, fresh.withZhShortName(c.text));
    }, '已儲存簡稱');
  }

  /// 改訂位網址（只能改一次；舊網址會自動轉到新的）
  Future<void> _changeSlug(ReservationSettings rs) async {
    final repo = AppScope.of(context).repo;
    final store = widget.membership.storeId;
    final c = TextEditingController();
    String? err;
    var busy = false;
    final done = await showDialog<String>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) {
          final v = c.text.trim().toLowerCase();
          Future<void> go() async {
            final e = slugError(v);
            if (e != null) {
              set(() => err = e);
              return;
            }
            set(() {
              busy = true;
              err = null;
            });
            try {
              final slug = await repo.changeBookingSlug(store, v);
              if (d.mounted) Navigator.pop(d, slug);
            } catch (e) {
              set(() {
                busy = false;
                err = bookingSlugChangeError(e.toString());
              });
            }
          }

          return AlertDialog(
            title: const Text('改訂位網址'),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('現在：${reservationPageUrl(rs.slug)}',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('slug-new'),
                  controller: c,
                  autofocus: true,
                  maxLength: 30,
                  autocorrect: false,
                  keyboardType: TextInputType.url,
                  inputFormatters: [SlugInputGuard(() {})],
                  onChanged: (_) => set(() => err = null),
                  decoration: InputDecoration(
                    labelText: '新的網址結尾',
                    hintText: '例如：lane-bar',
                    counterText: '',
                    errorText: err,
                    errorMaxLines: 2,
                  ),
                ),
                if (v.isNotEmpty && slugError(v) == null)
                  Text(reservationPageUrl(v), style: TextStyle(color: AppColors.primary, fontSize: AppType.small)),
                const SizedBox(height: 12),
                Text('只能改一次。舊網址自動轉址，原有連結和 QR 碼仍可用。',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
              ]),
            ),
            actions: [
              TextButton(onPressed: busy ? null : () => Navigator.pop(d), child: const Text('取消')),
              FilledButton(
                key: const Key('slug-save'),
                onPressed: busy || v.isEmpty ? null : go,
                child: const Text('確定改'),
              ),
            ],
          );
        },
      ),
    );
    if (done == null || !mounted) return;
    showMessage(context, '訂位網址改好了：${reservationPageUrl(done)}');
    await _load();
  }

  Future<void> _saveWith(Future<void> Function() f, String done) async {
    setState(() => _saving = true);
    try {
      await f();
      if (mounted) showMessage(context, done);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    await _load();
  }

  Future<void> _editPlTitle(Membership m) async {
    final c = TextEditingController(text: _plTitle ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('損益表抬頭'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: 40,
          decoration: InputDecoration(
              labelText: '損益表抬頭',
              hintText: m.storeName,
              helperText: '損益表抬頭，留空則使用店名。',
              helperMaxLines: 3),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('儲存')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final t = c.text.trim();
    await _saveWith(() => AppScope.of(context).repo.savePlTitle(m.storeId, t.isEmpty ? null : t), '已儲存損益表抬頭');
  }

  /// 抬頭（只有老闆）：損益表、薪資單最上面的名字
  Widget _titlesCard(Membership m) {
    final pay = _pay;
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('抬頭', style: TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text('匯出的損益表、薪資單最上面的名字', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        const SizedBox(height: 6),
        _link(Icons.account_balance_outlined, '損益表抬頭',
            (_plTitle ?? '').trim().isEmpty ? '還沒填（用店名「${m.storeName}」）' : _plTitle!,
            () => _editPlTitle(m)),
        if (pay != null)
          _link(Icons.request_quote_outlined, '薪資單抬頭',
              pay.companyName ?? '還沒填公司登記全名（用店名「${m.storeName}」）', () async {
            final name = await askPayrollCompany(context, pay);
            if (name == null || !mounted) return;
            await _saveWith(() => AppScope.of(context).repo.setPayrollCompany(m.storeId, name),
                name.isEmpty ? '已清掉，薪資單抬頭改回店名' : '已儲存薪資單抬頭');
          }),
      ]),
    );
  }

  /// 一列可以點的入口：圖示、名稱、一句說明、箭頭（整列都能點）
  Widget _link(IconData icon, String title, String desc, VoidCallback onTap) => Material(
        type: MaterialType.transparency,
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          minTileHeight: 56,
          leading: Icon(icon, color: AppColors.primary),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(desc, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          trailing: Icon(Icons.chevron_right, color: AppColors.muted),
          onTap: onTap,
        ),
      );

  Widget _row(String label, String value, {bool selectable = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 96,
            child: Text(label,
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.body)),
          ),
          Expanded(
            child: selectable
                ? SelectableText(value,
                    style: TextStyle(
                        color: AppColors.primary, fontSize: AppType.body))
                : Text(value, style: const TextStyle(fontSize: AppType.body)),
          ),
        ]),
      );
}

/// 改店名的對話框：欄位下面說哪裡不對；存好回傳新店名、訂位頁的名字有沒有沒改到
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.repo, required this.storeId, required this.oldName, this.bookingName});
  final Repository repo;
  final String storeId;
  final String oldName;
  /// 訂位設定裡「訂位頁店名」（還沒設線上訂位＝null）
  final String? bookingName;
  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _name = TextEditingController(text: widget.oldName);
  final _focus = FocusNode();
  String? _nameErr, _err;
  bool _busy = false;
  // 掌櫃只有一個店名：有訂位頁就一定一起改（老闆 2026-12-15）
  late bool _syncBooking = AppConfig.selfSignup ? widget.bookingName != null : _sameBooking;

  /// 訂位頁上的名字跟店名一樣（開店時照店名帶入、之後沒另外改）
  bool get _sameBooking => widget.bookingName != null && widget.bookingName == widget.oldName.trim();

  @override
  void dispose() {
    _name.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final n = _name.text.trim();
    final e = signupNameError(n, '店名');
    setState(() {
      _nameErr = e;
      _err = null;
    });
    if (e != null) {
      _focus.requestFocus();
      return;
    }
    if (n == widget.oldName.trim()) {
      setState(() => _nameErr = '跟現在的店名一樣');
      _focus.requestFocus();
      return;
    }
    setState(() => _busy = true);
    try {
      final saved = await widget.repo.renameStore(widget.storeId, n);
      if (_syncBooking) {
        try {
          await widget.repo.saveReservationSettings(widget.storeId, {'display_name': saved});
        } catch (_) {
          // 店名已經改好了：訂位頁的名字沒改到，關掉之後提示條會講（不擋關閉）
          if (mounted) Navigator.of(context).pop((name: saved, bookingFailed: true));
          return;
        }
      }
      if (mounted) Navigator.of(context).pop((name: saved, bookingFailed: false));
    } catch (err) {
      final raw = err.toString();
      final msg = friendlyError(err);
      if (!mounted) return;
      setState(() {
        if (raw.contains('RENAME_TAKEN') || raw.contains('RENAME_NAME')) {
          _nameErr = msg;
          _focus.requestFocus();
        } else {
          _err = msg;
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final note = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5);
    final booking = widget.bookingName;
    // 存的時候不能關（點外面、按返回）：不然店名改好了畫面卻沒換、還可能再改一次多算次數（Codex P2）
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
      title: const Text('改店名'),
      content: SizedBox(
        width: 400,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_err != null) ...[
            Text(_err!, style: TextStyle(color: AppColors.bad, fontSize: AppType.body, height: 1.5)),
            const SizedBox(height: 12),
          ],
          TextField(
            key: const Key('store-rename-field'),
            controller: _name,
            focusNode: _focus,
            autofocus: true,
            enabled: !_busy,
            maxLength: 40,
            decoration: InputDecoration(labelText: '新店名', errorText: _nameErr, errorMaxLines: 3),
            onSubmitted: (_) => _busy ? null : _save(),
          ),
          const SizedBox(height: 4),
          Text('App、通知、報表、匯出的檔案都會換成新店名。30 天內最多改 3 次。', style: note),
          if (AppConfig.selfSignup && booking != null) ...[
            const SizedBox(height: 4),
            Text('訂位頁、確認信上的店名也會一起換。', style: note),
          ] else if (booking != null && _sameBooking) ...[
            const SizedBox(height: 8),
            CheckboxListTile(
              key: const Key('store-rename-booking'),
              value: _syncBooking,
              onChanged: _busy ? null : (v) => setState(() => _syncBooking = v ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('訂位頁上的店名也一起改'),
            ),
          ] else if (booking != null && booking.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('訂位頁上的名字是另外取的（「$booking」），不會跟著改；要改請到訂位設定。', style: note),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(
          key: const Key('store-rename-save'),
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('改好了'),
        ),
      ],
    ),
    );
  }
}
