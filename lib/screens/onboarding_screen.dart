import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/models.dart';
import '../data/onboarding.dart';
import '../data/repository.dart';
import '../data/reservation_models.dart';
import '../data/store_features.dart';
import '../services/open_external.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/copy_text.dart';
import '../widgets/number_field.dart';
import '../widgets/booking_link_sheet.dart';
import '../widgets/slug_input.dart';
import '../widgets/time_picker24.dart';
import 'booking_page_screen.dart';
import 'staff_screen.dart';
import 'onboarding_action_bar.dart';
import 'reservations_screen.dart';
import '../data/biz_cutoff.dart';

/// 開店精靈（公版，ops 0155）：新店建好之後，一步一步把線上訂位設好。
/// 三件事（[onboardingTasks]）：線上訂位（基本資料、訂位網址與時段兩頁）、訂位頁的樣子、邀請同事，最後一頁完成。
/// 每一步都可以略過、之後從總覽再回來。
/// 只有老闆會看到（第一次開線上訂位只有老闆能做；設好之後店長也能改，ops 0374）；隱城、小城外那一份 App 沒有這個畫面。
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.membership, this.initialStep = 0});
  final Membership membership;
  /// 從哪一步開始（例：訂位頁沒有設定時，按「設定線上訂位」直接到第 2 步）
  final int initialStep;
  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

const _stepTitles = ['店的基本資料', '訂位網址與時段', '訂位頁的樣子', '邀請同事', '完成'];

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _barKey = GlobalKey();
  late int _step = widget.initialStep.clamp(0, _stepTitles.length - 1);
  OnboardingStatus? _status;
  bool _loading = true, _busy = false;
  String? _loadErr;
  /// 班表上幾個人、其中幾個已經用 App 加入（不算自己）；讀不到是 null（ChatGPT 報告 ZG-08：只加到班表的人原本都不算）
  (int, int)? _people;

  // ① 基本資料
  late final _name = TextEditingController(text: widget.membership.storeName);
  final _address = TextEditingController();
  final _phone = TextEditingController();
  // ② 訂位網址與時段
  // 公版（收費前第 1 批）：直接幫他取好一個能用的（英文店名轉的，不然 shop- 加亂碼），收在「進階」
  late final _slug = TextEditingController(
    text: AppConfig.selfSignup ? autoSlug(widget.membership.storeName) : suggestSlug(widget.membership.storeName),
  );
  bool _slugOpen = false;
  bool _slugTouched = false;
  final _groups = TextEditingController();
  // 每個時段最多幾組（ops 0219）：先放建議值，空白＝不限（掌櫃功能測試第二輪 #5：預設不限，新店沒去設就會超收）
  final _slotGroups = TextEditingController(text: '$suggestedSlotGroups');
  final _guests = TextEditingController();
  // 當天訂位收到幾點：沒改過就跟著時段走（最後時段前 1 小時）；一組最多幾位、開放幾天也寫出來（A-08）
  String? _cutoff;
  String? get _cutoffNow => _cutoff ?? suggestedSameDayCutoff(_slots, bizCutoff: bizCutoffMinutes);
  final _party = TextEditingController(text: '6');
  final _days = TextEditingController(text: '14');
  // 訂位時段照建店時選的店型（ops 0185 記在資料庫；舊的店記在這支手機，見 initState）
  late List<String> _slots = [...onboardingSlotsFor(StoreFeatures.ofStore(widget.membership.storeId).storeKind)];
  final Set<int> _closed = {};
  // 公休先帶入「營業時間與公休」已經設好的（ops 0217：先設公休、後做線上訂位，公休被清掉）；自己點過就不再帶
  bool _closedTouched = false;
  final Map<String, String?> _err = {};

  @override
  void initState() {
    super.initState();
    // AppScope 要等第一個畫面掛上去才讀得到
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh(jumpToFirstOpen: true));
    // 訂位時段照建店時選的店型帶入（咖啡廳白天、酒吧晚上…）；還沒動過才換
    if (StoreFeatures.ofStore(widget.membership.storeId).storeKind != null) return;
    SharedPreferences.getInstance().then((p) {
      final kind = p.getString(storeKindPrefKey(widget.membership.storeId));
      if (kind != null && mounted && _sameSlots(_slots, onboardingSlotsFor(null))) {
        setState(() => _slots = [...onboardingSlotsFor(kind)]);
      }
    }).catchError((_) {});
  }

  static bool _sameSlots(List<String> a, List<String> b) => a.length == b.length && a.every(b.contains);

  @override
  void dispose() {
    _slugNoteTimer?.cancel();
    for (final c in [_name, _address, _phone, _slug, _groups, _guests, _slotGroups, _party, _days]) {
      c.dispose();
    }
    super.dispose();
  }

  /// 訂位網址打了中文、空白、符號：不收，欄位下面說原因 4 秒（第五份報告 U18：原本打中文完全沒反應）
  String? _slugNote;
  Timer? _slugNoteTimer;
  void _slugRejected() {
    _slugNoteTimer?.cancel();
    setState(() => _slugNote = '只能打英文字母、數字和減號（-），例如 lane-bar');
    _slugNoteTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _slugNote = null);
    });
  }

  Future<void> _refresh({bool jumpToFirstOpen = false}) async {
    // 先拿 repo 再等（等完畫面可能已經關了，程式審查 2026-12-08）
    final repo = AppScope.of(context).repo;
    try {
      var s = await repo.onboardingStatus(widget.membership.storeId);
      if (!s.page && (await SharedPreferences.getInstance()).getBool(onboardingPageOkKey(widget.membership.storeId)) == true) {
        s = s.withPageDone();
      }
      // 還沒設線上訂位：先帶入已經設好的公休（讀不到就照原本空白）
      List<int>? closed;
      if (!s.booking && !_closedTouched) {
        try {
          closed = (await repo.storeHours(widget.membership.storeId))?.closed;
        } catch (_) {}
      }
      (int, int)? people;
      try {
        final now = bizToday();
        final m = await repo.shiftMonth(widget.membership.storeId, DateTime(now.year, now.month));
        final me = repo.currentUserId;
        final list = [for (final p in m.people) if (p.active && (me == null || p.userId != me)) p];
        people = (list.length, list.where((p) => p.userId != null).length);
      } catch (_) {} // 讀不到就照原本只寫有沒有同事
      if (!mounted) return;
      setState(() {
        _status = s;
        _people = people;
        if (closed != null && !_closedTouched) {
          _closed
            ..clear()
            ..addAll(closed);
        }
        _loading = false;
        _loadErr = null;
        // 已經設好訂位的店，直接從還沒做的那一步開始
        // 從新手待辦點「訂位頁的樣子」帶著第幾頁進來的，就停在那一頁（修改清單 #29）
        if (jumpToFirstOpen && s.booking && widget.initialStep == 0) {
          _step = !s.page ? 2 : (!s.members ? 3 : 4);
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadErr = friendlyError(e);
        });
      }
    }
  }

  void _go(int step) {
    setState(() {
      _step = step.clamp(0, _stepTitles.length - 1);
      _err.clear();
    });
  }

  // ① → ②：店名一定要有，電話有填就要像電話
  void _nextFromBasics() {
    final name = _name.text.trim();
    final phone = _phone.text.trim();
    setState(() {
      _err['name'] = name.isEmpty ? '請填訂位頁要顯示的店名' : null;
      // 原因講對：只有數字但太短寫「太短」，不是「只能有數字」（實測 12/9：填「1」）
      _err['phone'] = phone.isEmpty || RegExp(r'^[0-9+() -]{6,30}$').hasMatch(phone)
          ? null
          : !RegExp(r'^[0-9+() -]+$').hasMatch(phone)
          ? '電話只能有數字、空白和 + ( ) -'
          : phone.length < 6
          ? '電話號碼太短，請填完整（例如 02-2345-6789）'
          : '電話號碼太長了';
    });
    if (_err['name'] != null || _err['phone'] != null) return;
    if (phone.isEmpty && !_phoneAsked) {
      _phoneAsked = true;
      _askPhone();
      return;
    }
    _go(1);
  }

  /// 沒填電話問一次就好（測試報告 B-03：信上叫客人「晚到請先來電」，卻沒有號碼）
  bool _phoneAsked = false;
  Future<void> _askPhone() async {
    final skip = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('沒有留訂位電話'),
        content: const Text('客人晚到、臨時要改，會沒有地方可以打。之後也可以在「設定 → 店家資料」補。', style: TextStyle(height: 1.5)),
        actions: [
          TextButton(
              key: const Key('onboard-phone-skip'), onPressed: () => Navigator.pop(c, true), child: const Text('先不填')),
          FilledButton(onPressed: () => Navigator.pop(c, false), child: const Text('回去填')),
        ],
      ),
    );
    if (skip == true && mounted) _go(1);
  }

  Future<void> _createBooking() async {
    final slugErr = slugError(_slug.text);
    final (groups, gErr) = parseDayLimit(_groups.text, 500, '每天最多幾組');
    final (guests, pErr) = parseDayLimit(_guests.text, 2000, '每天最多幾位');
    final (slotGroups, sErr) = parseDayLimit(_slotGroups.text, 999, '每個時段最多幾組');
    int? within(TextEditingController c, int max) => switch (int.tryParse(c.text.trim())) { final n? when n >= 1 && n <= max => n, _ => null };
    final party = within(_party, 50), days = within(_days, 60);
    setState(() {
      _err['party'] = party == null ? '請填 1～50' : null;
      _err['days'] = days == null ? '請填 1～60' : null;
      _err['slug'] = slugErr;
      if (slugErr != null) _slugOpen = true;
      _err['slots'] = _slots.isEmpty ? '至少要有一個訂位時段' : null;
      _err['weekdays'] = _closed.length == 7 ? '不能每天都公休' : null;
      _err['groups'] = gErr;
      _err['guests'] = pErr;
      _err['slotGroups'] = sErr;
      _err['other'] = null;
    });
    if ([
      slugErr,
      _err['slots'],
      _err['weekdays'],
      gErr,
      pErr,
      sErr,
      _err['party'],
      _err['days'],
    ].any((e) => e != null)) {
      return;
    }
    if (_name.text.trim().isEmpty) {
      _go(0);
      setState(() => _err['name'] = '請先填訂位頁要顯示的店名');
      return;
    }
    // 訂位網址建好就不能改（試用報告 2026-12-02：原本一按就定案）：先確認一次
    final url = reservationPageUrl(_slug.text.trim().toLowerCase());
    final go = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('確定用這個訂位網址？'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          SelectableText(url, style: TextStyle(color: AppColors.primary, fontSize: AppType.body)),
          const SizedBox(height: 12),
          Text(
              AppConfig.selfSignup
                  ? '建好之後還可以在「店家資料」改一次，舊網址會自動轉到新的。時段、公休、名額之後都可以在「訂位設定」改。'
                  : '建好之後代號就不能改了。時段、公休、名額之後都可以在「訂位設定」改。',
              style: TextStyle(color: AppColors.muted, height: 1.5)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('再想想')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('確定建立')),
        ],
      ),
    );
    if (go != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await AppScope.of(context).repo.setupOnlineBooking(
        widget.membership.storeId,
        slug: _slug.text.trim().toLowerCase(),
        displayName: _name.text.trim(),
        address: _address.text.trim().isEmpty ? null : _address.text.trim(),
        phone: _phone.text.trim().isEmpty ? null : _phone.text.trim(),
        slotTimes: _slots,
        closedWeekdays: (_closed.toList()..sort()),
        maxGroups: groups,
        maxGuests: guests,
        sameDayCutoff: _cutoffNow,
        maxParty: party,
        daysAhead: days,
      );
      // 每個時段最多幾組：建好之後另外存（資料庫還沒有這一欄就略過）
      if (slotGroups != null) {
        final repo = AppScope.of(context).repo;
        final rs = await repo.reservationSettings(widget.membership.storeId);
        if (rs != null && rs.slotLimitSupported) {
          await repo.saveReservationSettings(widget.membership.storeId, {'max_groups_per_slot': slotGroups});
        }
      }
      await _refresh();
      if (!mounted) return;
      showMessage(context, '線上訂位建好了', above: _barKey);
      _go(2);
    } catch (e) {
      final field = onboardingErrorField(e.toString());
      final msg = friendlyError(e);
      if (!mounted) return;
      if (field == 'name' || field == 'phone' || field == 'address') {
        _go(0);
      }
      // 自動取的代號剛好有人用了：換一個新的亂碼，請他再按一次（自己改過的就讓他自己換）
      final taken = e.toString().contains('ONBOARD_SLUG_TAKEN');
      final auto = AppConfig.selfSignup && taken && !_slugTouched;
      if (auto) _slug.text = autoSlug('');
      setState(() {
        _err[field == 'limits' ? 'groups' : field] =
            auto ? '原本的代號有人用了，幫你換成 ${_slug.text}，再按一次建立就好' : msg;
        if (field == 'slug') _slugOpen = true;
      });
      if (e.toString().contains('ONBOARD_EXISTS')) await _refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 加時段：從清單點選（修改清單 #28：轉盤選時間不好按），每 30 分鐘一格，可以一次選好幾個
  Future<void> _addSlot() async {
    final have = _slots.toSet();
    // 從換日時間排到隔天換日前半小時（預設早上 6 點到隔天凌晨 5:30；過午夜接單的酒吧也選得到；Codex P2；ops 0273）
    final cut = bizCutoffMinutes - bizCutoffMinutes % 30;
    final all = [
      for (var m = cut; m < 1440 + cut; m += 30)
        '${((m ~/ 60) % 24).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}',
    ];
    final picked = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) {
        final sel = <String>{};
        return StatefulBuilder(
          builder: (c, set) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('加訂位時段', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
                const SizedBox(height: 4),
                Text('點要加的時間，可以選好幾個；已經有的不會出現。',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                const SizedBox(height: 12),
                Flexible(
                  child: SingleChildScrollView(
                    child: Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final t in all)
                        if (!have.contains(t))
                          FilterChip(
                            label: Text(t, style: const TextStyle(fontFeatures: tabular)),
                            selected: sel.contains(t),
                            onSelected: (v) => set(() => v ? sel.add(t) : sel.remove(t)),
                          ),
                    ]),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: sel.isEmpty ? null : () => Navigator.pop(c, sel),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  child: Text(sel.isEmpty ? '先點要加的時間' : '加進去（${sel.length} 個）'),
                ),
              ]),
            ),
          ),
        );
      },
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    setState(() {
      _slots = normalizeSlots([..._slots, ...picked]);
      _err['slots'] = _slots.length > 48 ? '訂位時段最多 48 個' : null;
    });
  }

  Future<void> _pickCutoff() async {
    final p = _cutoffNow!.split(':');
    final t = await pickTime24(context, TimeOfDay(hour: int.parse(p[0]), minute: int.parse(p[1])), help: '當天訂位收到幾點');
    if (t == null || !mounted) return;
    setState(() => _cutoff = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
  }

  Future<void> _openBookingPage() async {
    final state = AppScope.of(context);
    final settings = await state.repo.reservationSettings(
      widget.membership.storeId,
    );
    if (!mounted || settings == null) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => BookingPageScreen(
          membership: widget.membership,
          settings: settings,
          returnAfterSave: true,
        ),
      ),
    );
    await _refresh();
    if (saved == true && mounted) {
      showMessage(context, '已儲存訂位頁，客人重新整理就看得到', above: _barKey);
    }
  }

  Future<void> _openBookingSettings() async {
    final state = AppScope.of(context);
    final settings = await state.repo.reservationSettings(
      widget.membership.storeId,
    );
    if (!mounted || settings == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ReservationSettingsScreen(
          membership: widget.membership,
          settings: settings,
        ),
      ),
    );
    await _refresh();
  }

  Future<void> _openMembers() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StaffScreen(membership: widget.membership),
      ),
    );
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('開店設定')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadErr != null
          ? ErrorView(
              message: _loadErr!,
              onRetry: () {
                setState(() => _loading = true);
                _refresh();
              },
            )
          : SafeArea(
              child: Column(
                children: [
                  _StepHeader(step: _step, status: _status!),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 520),
                          child: AnimatedSwitcher(
                            duration: AppMotion.fast,
                            child: KeyedSubtree(
                              key: ValueKey(_step),
                              child: _body(),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // 提示條浮在這一列上面（showMessage 的 above）
                  KeyedSubtree(key: _barKey, child: _actions()),
                ],
              ),
            ),
    );
  }

  Widget _body() => switch (_step) {
    0 => _basics(),
    1 => _bookingStep(),
    2 => _pageStep(),
    3 => _membersStep(),
    _ => _doneStep(),
  };

  // ---------------------------------------------------------------- ①
  Widget _basics() {
    final s = _status!;
    if (s.booking) return _alreadyBooked('店名、地址、電話已經跟著線上訂位存好了，要改請到「訂位設定」。');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _lead('訂位頁與確認信會顯示以下資料。地址、電話可稍後補填。'),
        const SizedBox(height: 20),
        TextField(
          controller: _name,
          maxLength: 40,
          textInputAction: TextInputAction.next,
          onChanged: (_) =>
              _err['name'] == null ? null : setState(() => _err['name'] = null),
          decoration: InputDecoration(
            labelText: '訂位頁顯示的店名',
            counterText: '',
            prefixIcon: const Icon(Icons.storefront_outlined),
            errorText: _err['name'],
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _address,
          maxLength: 200,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: '地址（選填）',
            hintText: '例如：台北市○○區○○路 1 號',
            counterText: '',
            prefixIcon: const Icon(Icons.place_outlined),
            errorText: _err['address'],
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _phone,
          keyboardType: TextInputType.phone,
          maxLength: 30,
          textInputAction: TextInputAction.done,
          onChanged: (_) => _err['phone'] == null
              ? null
              : setState(() => _err['phone'] = null),
          onSubmitted: (_) => _nextFromBasics(),
          decoration: InputDecoration(
            labelText: '訂位電話（選填）',
            hintText: '02-2700-0000',
            counterText: '',
            prefixIcon: const Icon(Icons.call_outlined),
            errorText: _err['phone'],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- ②
  Widget _bookingStep() {
    final s = _status!;
    if (s.booking) {
      return _alreadyBooked(AppConfig.selfSignup
          ? '客人用這個網址訂位。時段、公休、名額之後都可以在「訂位設定」改；網址可以在「店家資料」改一次。'
          : '客人用這個網址訂位。時段、公休、名額之後都可以在「訂位設定」改。');
    }
    final slug = _slug.text.trim().toLowerCase();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _lead(AppConfig.selfSignup
            ? '已預設訂位網址，可在「進階」修改。'
            : '取一個訂位網址結尾，再選好開放訂位的時段。'),
        const SizedBox(height: 20),
        if (!AppConfig.selfSignup) ..._slugField(slug),
        _label('開放訂位的時段', '客人只能選以下時段'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in _slots)
              InputChip(
                label: Text(
                  t,
                  style: const TextStyle(
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                onDeleted: () =>
                    setState(() => _slots = [..._slots]..remove(t)),
                deleteButtonTooltipMessage: '拿掉 $t',
              ),
            ActionChip(
              avatar: const Icon(Icons.add, size: 18),
              label: const Text('加時段'),
              onPressed: _addSlot,
            ),
          ],
        ),
        if (_err['slots'] != null) _fieldError(_err['slots']!),
        const SizedBox(height: 24),
        // 公休跟「營業時間與公休」同一個（ops 0215）：寫清楚也影響排班（ChatGPT 報告 ZG-08）
        _label('每週固定公休', '這幾天不開放線上訂位，自動排班也不排人'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (var i = 1; i <= 7; i++)
              SelectChip(
                label: Text(
                  '週${const ['一', '二', '三', '四', '五', '六', '日'][i - 1]}',
                ),
                selected: _closed.contains(i),
                onSelected: (v) => setState(() {
                  v ? _closed.add(i) : _closed.remove(i);
                  _closedTouched = true;
                  _err['weekdays'] = null;
                }),
              ),
          ],
        ),
        if (_err['weekdays'] != null) _fieldError(_err['weekdays']!),
        const SizedBox(height: 24),
        _label('每天名額', '留空不限，店家新增訂位可超收'),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: NumberField(
                controller: _groups,
                grouping: false,
                negative: '不能打負號',
                decoration: InputDecoration(
                  labelText: '最多幾組',
                  errorText: _err['groups'],
                  errorMaxLines: 3,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: NumberField(
                controller: _guests,
                grouping: false,
                negative: '不能打負號',
                decoration: InputDecoration(
                  labelText: '最多幾位',
                  errorText: _err['guests'],
                  errorMaxLines: 3,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        _label('每個時段最多幾組', '留空不限'),
        const SizedBox(height: 8),
        NumberField(
          key: const Key('onboard-slot-groups'),
          controller: _slotGroups,
          grouping: false,
          negative: '不能打負號',
          decoration: InputDecoration(
            labelText: '每個時段最多幾組',
            errorText: _err['slotGroups'],
            errorMaxLines: 3,
          ),
        ),
        const SizedBox(height: 24),
        _label('當天訂位收到幾點', '過了這個時間，客人當天就不能在網路上訂'),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('onboard-cutoff'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48), alignment: Alignment.centerLeft),
          onPressed: _slots.isEmpty ? null : _pickCutoff,
          icon: const Icon(Icons.schedule, size: 20),
          label: Text(switch (_cutoffNow) {
            null => '先選好時段',
            final t => '${cutoffText(t)}${_cutoff == null ? '，最後時段前 1 小時' : ''}',
          }),
        ),
        const SizedBox(height: 24),
        _label('一組人數、開放天數', '超過的請客人直接聯絡店家'),
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final (key, c, label) in [('party', _party, '一組最多幾位'), ('days', _days, '開放幾天內')]) ...[
            if (key == 'days') const SizedBox(width: 12),
            Expanded(
              child: NumberField(
                key: Key('onboard-$key'),
                controller: c,
                grouping: false,
                negative: '不能打負號',
                decoration: InputDecoration(labelText: label, errorText: _err[key]),
              ),
            ),
          ],
        ]),
        if (AppConfig.selfSignup) _slugAdvanced(slug),
        if (_err['other'] != null) ...[
          const SizedBox(height: 16),
          _fieldError(_err['other']!),
        ],
      ],
    );
  }

  /// 訂位網址結尾的欄位（兩家店照舊放最上面；公版收在「進階」）
  List<Widget> _slugField(String slug) => [
        TextField(
          controller: _slug,
          maxLength: 30,
          autocorrect: false,
          keyboardType: TextInputType.url,
          inputFormatters: [SlugInputGuard(_slugRejected)],
          onChanged: (_) => setState(() {
            _err['slug'] = null;
            _slugTouched = true;
          }),
          decoration: InputDecoration(
            labelText: '訂位網址結尾',
            hintText: '例如：lane-bar',
            counterText: '',
            prefixIcon: const Icon(Icons.link),
            helperText: AppConfig.selfSignup
                ? '小寫英文、數字、減號，2～30 個字；建好之後可以在「店家資料」改一次'
                : '小寫英文、數字、減號，2～30 個字；建好之後不能改',
            helperMaxLines: 2,
            errorText: _err['slug'] ?? _slugNote,
            errorMaxLines: 2,
          ),
        ),
        if (slug.isNotEmpty && slugError(slug) == null) ...[
          const SizedBox(height: 8),
          Text(
            reservationPageUrl(slug),
            style: TextStyle(color: AppColors.muted, fontSize: AppType.caption),
          ),
        ],
        const SizedBox(height: 24),
      ];

  /// 公版：訂位網址收在「進階」（收起來時只顯示網址）
  Widget _slugAdvanced(String slug) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 24),
          InkWell(
            key: const Key('onboard-slug-advanced'),
            onTap: () => setState(() => _slugOpen = !_slugOpen),
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                Icon(_slugOpen ? Icons.expand_less : Icons.expand_more, color: AppColors.muted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _slugOpen ? '進階：訂位網址' : '進階：訂位網址（${slugError(slug) == null ? reservationPageUrl(slug) : '要改一下'}）',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small),
                  ),
                ),
              ]),
            ),
          ),
          if (_slugOpen) ...[const SizedBox(height: 8), ..._slugField(slug)],
        ],
      );

  // ---------------------------------------------------------------- ③
  Widget _pageStep() {
    final s = _status!;
    if (!s.booking) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _StatusRow(done: false, text: '要先完成「訂位網址與時段」，才能設定訂位頁。'),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: () => _go(1),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            icon: const Icon(Icons.event_available_outlined),
            label: const Text('設定訂位網址與時段'),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _lead('上傳 logo 或封面照即可完成。沒有 logo 會顯示店名。'),
        const SizedBox(height: 20),
        _StatusRow(
          done: s.page,
          // 一句話介紹只出現在姊妹店卡片上，只有一家店時看不到，這裡只講圖（試用報告 2026-12-02：說明跟欄位不一致）
          text: s.page ? '訂位頁已經設定好了' : '還沒放 logo 或封面照',
        ),
        const SizedBox(height: 20),
        OutlinedButton.icon(
          onPressed: _openBookingPage,
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          icon: const Icon(Icons.palette_outlined),
          label: Text(s.page ? '再改一下訂位頁' : '設定訂位頁的樣子'),
        ),
        if (!s.page) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: _busy ? null : _pageWithoutLogo,
            child: const Text('沒有 logo，先用店名就好'),
          ),
        ],
      ],
    );
  }

  /// 沒有 logo 也能完成這一項（修改清單 #28）：記在這支手機，之後放了圖照樣算
  Future<void> _pageWithoutLogo() async {
    await (await SharedPreferences.getInstance()).setBool(onboardingPageOkKey(widget.membership.storeId), true);
    if (!mounted) return;
    setState(() => _status = _status?.withPageDone());
    _go(_step + 1);
  }

  // ---------------------------------------------------------------- ④
  Widget _membersStep() {
    final s = _status!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _lead('同事可用邀請碼加入。'),
        const SizedBox(height: 20),
        _StatusRow(
          // 發過邀請（或已經有同事）才打勾，跟完成頁、新手待辦一樣（程式審查 2026-12-08）
          done: s.members,
          // 只加到班表的人也算進來：寫班表上幾人、App 加入幾人（ChatGPT 報告 ZG-08）
          text: switch (_people) {
            (final n, final app) when n > 0 => '班表上 $n 人，其中 $app 人已經用 App 加入${s.members && app == 0 ? '；還有等待加入的邀請' : ''}',
            _ => s.members ? '已經有同事或等待加入的邀請' : '目前只有你一個人',
          },
        ),
        const SizedBox(height: 20),
        OutlinedButton.icon(
          onPressed: _openMembers,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
          icon: const Icon(Icons.group_add_outlined),
          label: const Text('邀請同事'),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- ⑤
  Widget _doneStep() {
    final s = _status!;
    final url = s.slug == null ? null : reservationPageUrl(s.slug!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _lead(
          s.complete
              ? '都設好了。把訂位網址放上 IG、Google 商家、LINE，客人就能直接訂位。'
              : s.booking
                  ? '「${[for (final (i, t) in onboardingTasks.indexed) if (!s.taskDone[i]) t].join('」「')}」之後再做也可以，'
                      '在總覽的「新手待辦」。'
                  : '還差「${[for (final (i, t) in onboardingTasks.indexed) if (!s.taskDone[i]) t].join('」「')}」，'
                      '之後可以從總覽的「新手待辦」回來繼續。',
        ),
        const SizedBox(height: 20),
        for (final (i, t) in onboardingTasks.indexed)
          _StatusRow(
            done: s.taskDone[i],
            // 訂位頁的樣子要放 logo 或封面照才算（第四批驗收：按了儲存卻沒打勾、沒說原因）
            text: i == 1 && s.booking && !s.page ? '$t（還沒放 logo、封面照；沒有 logo 可以按「先用店名」）' : t,
          ),
        if (url != null) ...[
          const SizedBox(height: 24),
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '客人訂位頁',
                  style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.small,
                  ),
                ),
                const SizedBox(height: 6),
                SelectableText(
                  url,
                  style: TextStyle(
                    color: AppColors.primary,
                    fontSize: AppType.body,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => copyAndTell(context, url, '已複製訂位頁網址', above: _barKey),
                        icon: const Icon(Icons.copy, size: 18),
                        label: const Text('複製網址'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => openExternal(url),
                        icon: const Icon(Icons.open_in_new, size: 18),
                        label: const Text('打開看看'),
                      ),
                    ),
                  ],
                ),
                if (AppConfig.selfSignup) ...[
                  const SizedBox(height: 4),
                  TextButton.icon(
                    key: const Key('onboard-places'),
                    onPressed: () => showBookingLinkSheet(context, s.slug!),
                    icon: const Icon(Icons.share_outlined, size: 18),
                    label: const Text('放到 Google、IG、LINE'),
                  ),
                ],
              ],
            ),
          ),
        ],
        // 接下來：記營收、進貨、排班、打卡都在總覽的「新手待辦」（修改清單 #29：三份清單合成一份）
        const SizedBox(height: 28),
        Text('接下來要做的（記營收、進貨、排班、打卡），都在總覽的「新手待辦」。',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () {
            final st = AppScope.of(context);
            Navigator.of(context).popUntil((r) => r.isFirst);
            st.tabRequest.value = '總覽';
          },
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          icon: const Icon(Icons.checklist_rtl),
          label: const Text('回總覽看新手待辦'),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- 共用
  Widget _alreadyBooked(String note) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _StatusRow(done: true, text: '線上訂位已經設好：${_status!.slug ?? ''}'),
      const SizedBox(height: 8),
      Text(
        note,
        style: TextStyle(
          color: AppColors.muted,
          fontSize: AppType.small,
          height: 1.5,
        ),
      ),
      const SizedBox(height: 20),
      OutlinedButton.icon(
        onPressed: _openBookingSettings,
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        icon: const Icon(Icons.tune),
        label: const Text('到訂位設定修改'),
      ),
    ],
  );

  Widget _lead(String text) => Text(
    text,
    style: TextStyle(
      color: AppColors.muted,
      fontSize: AppType.body,
      height: 1.6,
    ),
  );

  Widget _label(String title, String sub) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(
          fontSize: AppType.title,
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 2),
      Text(
        sub,
        style: TextStyle(color: AppColors.muted, fontSize: AppType.small),
      ),
    ],
  );

  Widget _fieldError(String msg) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, color: AppColors.bad, size: 18),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              msg,
              style: TextStyle(color: AppColors.bad, fontSize: AppType.small),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _actions() {
    final s = _status!;
    final last = _step == _stepTitles.length - 1;
    final (String label, VoidCallback onTap) = switch (_step) {
      0 => (
        '下一步',
        s.booking ? () => _go(1) : _nextFromBasics,
      ),
      1 => (
        s.booking ? '下一步' : '建立線上訂位',
        s.booking ? () => _go(2) : _createBooking,
      ),
      _ when last => ('完成', () => Navigator.of(context).pop()),
      // 最後一件事（邀請同事）的按鈕寫「完成」（修改清單 #28）
      _ when _step == _stepTitles.length - 2 => ('完成', () => _go(_step + 1)),
      _ => ('下一步', () => _go(_step + 1)),
    };
    return OnboardingActionBar(
      label: label,
      onPrimary: onTap,
      busy: _busy,
      showBack: _step > 0,
      onBack: () => _go(_step - 1),
      showSkip: !last && !(_step <= 1 && s.booking),
      // 線上訂位有兩頁：先略過就跳過整件事，不用按兩次（第四批驗收 2026-12-03）
      onSkip: () => _go(_step <= 1 ? 2 : _step + 1),
    );
  }
}

/// 最上面：第幾步（共 4 步：線上訂位兩頁、訂位頁的樣子、邀請同事）、這一頁的名稱、四格進度。
/// 第五份報告 U34（老闆 2026-12-07）：原本「開店設定 1／3・線上訂位（第 1／2 頁）」兩層進度看不懂，改成只數步數，一頁一格
class _StepHeader extends StatelessWidget {
  const _StepHeader({required this.step, required this.status});
  final int step;
  final OnboardingStatus status;
  @override
  Widget build(BuildContext context) {
    final done = status.taskDone;
    final pages = _stepTitles.length - 1; // 最後一頁是完成，不算一步
    final finished = step >= pages;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                finished ? '開店設定' : '開店設定・第 ${step + 1}／$pages 步',
                style: TextStyle(
                  color: AppColors.muted,
                  fontSize: AppType.small,
                ),
              ),
              const SizedBox(height: 4),
              Semantics(
                header: true,
                child: Text(
                  // 訂位已經開好就先說好消息，剩下的之後再做（原本標題是「還差 2 件」，像沒做好；驗收 2026-12-22）
                  finished && !status.complete
                      ? (status.booking ? '線上訂位開好了' : '還差 ${onboardingTasks.length - status.done} 件')
                      : _stepTitles[step],
                  style: const TextStyle(
                    fontSize: AppType.heading,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Semantics(
                label: finished ? '開店設定做好 ${status.done} 件' : '開店設定第 ${step + 1} 步，共 $pages 步',
                child: Row(
                  children: [
                    for (var i = 0; i < pages; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: AnimatedContainer(
                            duration: AppMotion.fast,
                            height: 4,
                            // 現在這一步：主色；做好的：淡一點的主色；還沒做：線的顏色
                            color: i == step
                                ? AppColors.primary
                                : done[onboardingTaskOfStep(i)]
                                    ? AppColors.primary.withValues(alpha: 0.45)
                                    : AppColors.line,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.done, required this.text});
  final bool done;
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        Icon(
          done ? Icons.check_circle : Icons.radio_button_unchecked,
          size: 22,
          color: done ? AppColors.good : AppColors.muted,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: AppType.body, color: AppColors.text),
          ),
        ),
      ],
    ),
  );
}
