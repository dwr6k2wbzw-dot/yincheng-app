import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/onboarding.dart';
import '../data/repository.dart';
import '../data/reservation_models.dart';
import '../data/store_features.dart';
import '../services/open_external.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import 'booking_page_screen.dart';
import 'members_screen.dart';
import 'onboarding_action_bar.dart';
import 'reservations_screen.dart';
import 'start_actions.dart';

/// 開店精靈（公版，ops 0155）：新店建好之後，一步一步把線上訂位設好。
/// 三件事（[onboardingTasks]）：線上訂位（基本資料、訂位網址與時段兩頁）、訂位頁的樣子、邀請同事，最後一頁完成。
/// 每一步都可以略過、之後從總覽再回來。
/// 只有老闆會看到（訂位設定、訂位頁本來就只有老闆能改）；隱城、小城外那一份 App 沒有這個畫面。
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

  // ① 基本資料
  late final _name = TextEditingController(text: widget.membership.storeName);
  final _address = TextEditingController();
  final _phone = TextEditingController();
  // ② 訂位網址與時段
  late final _slug = TextEditingController(
    text: suggestSlug(widget.membership.storeName),
  );
  final _groups = TextEditingController();
  final _guests = TextEditingController();
  // 訂位時段照建店時選的店型（ops 0185 記在資料庫；舊的店記在這支手機，見 initState）
  late List<String> _slots = [...onboardingSlotsFor(StoreFeatures.of(widget.membership.storeName).storeKind)];
  final Set<int> _closed = {};
  final Map<String, String?> _err = {};

  @override
  void initState() {
    super.initState();
    // AppScope 要等第一個畫面掛上去才讀得到
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh(jumpToFirstOpen: true));
    // 訂位時段照建店時選的店型帶入（咖啡廳白天、酒吧晚上…）；還沒動過才換
    if (StoreFeatures.of(widget.membership.storeName).storeKind != null) return;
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
    for (final c in [_name, _address, _phone, _slug, _groups, _guests]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _refresh({bool jumpToFirstOpen = false}) async {
    try {
      var s = await AppScope.of(context).repo
          .onboardingStatus(widget.membership.storeId);
      if (!s.page && (await SharedPreferences.getInstance()).getBool(onboardingPageOkKey(widget.membership.storeId)) == true) {
        s = s.withPageDone();
      }
      if (!mounted) return;
      setState(() {
        _status = s;
        _loading = false;
        _loadErr = null;
        // 已經設好訂位的店，直接從還沒做的那一步開始
        if (jumpToFirstOpen && s.booking) {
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
    // 走到完成頁＝開店設定走過一遍：總覽改顯示「開始使用」（每天要用的幾件事）
    if (_step == _stepTitles.length - 1) markOnboardingFinished(widget.membership.storeId);
  }

  // ① → ②：店名一定要有，電話有填就要像電話
  void _nextFromBasics() {
    final name = _name.text.trim();
    final phone = _phone.text.trim();
    setState(() {
      _err['name'] = name.isEmpty ? '請填訂位頁要顯示的店名' : null;
      _err['phone'] =
          phone.isNotEmpty && !RegExp(r'^[0-9+() -]{6,30}$').hasMatch(phone)
          ? '電話只能有數字、空白和 + ( ) -'
          : null;
    });
    if (_err['name'] == null && _err['phone'] == null) _go(1);
  }

  Future<void> _createBooking() async {
    final slugErr = slugError(_slug.text);
    final (groups, gErr) = parseDayLimit(_groups.text, 500, '每天最多幾組');
    final (guests, pErr) = parseDayLimit(_guests.text, 2000, '每天最多幾位');
    setState(() {
      _err['slug'] = slugErr;
      _err['slots'] = _slots.isEmpty ? '至少要有一個訂位時段' : null;
      _err['weekdays'] = _closed.length == 7 ? '不能每天都公休' : null;
      _err['groups'] = gErr;
      _err['guests'] = pErr;
      _err['other'] = null;
    });
    if ([
      slugErr,
      _err['slots'],
      _err['weekdays'],
      gErr,
      pErr,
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
          Text('建好之後代號就不能改了。時段、公休、名額之後都可以在「訂位設定」改。',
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
      );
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
      setState(() => _err[field == 'limits' ? 'groups' : field] = msg);
      if (e.toString().contains('ONBOARD_EXISTS')) await _refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 加時段：從清單點選（修改清單 #28：轉盤選時間不好按），每 30 分鐘一格，可以一次選好幾個
  Future<void> _addSlot() async {
    final have = _slots.toSet();
    // 早上 6 點排到隔天凌晨 5:30（過午夜接單的酒吧也選得到；Codex P2）
    final all = [
      for (var m = 6 * 60; m < 30 * 60; m += 30)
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
        builder: (_) => MembersScreen(membership: widget.membership),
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
        _lead('客人在訂位頁和確認信上會看到這些。地址、電話之後也可以再補。'),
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
    if (s.booking) return _alreadyBooked('客人用這個網址訂位。時段、公休、名額之後都可以在「訂位設定」改。');
    final slug = _slug.text.trim().toLowerCase();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _lead('取一個訂位網址結尾，再選好開放訂位的時段。'),
        const SizedBox(height: 20),
        TextField(
          controller: _slug,
          maxLength: 30,
          autocorrect: false,
          keyboardType: TextInputType.url,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9-]')),
          ],
          onChanged: (_) => setState(() => _err['slug'] = null),
          decoration: InputDecoration(
            labelText: '訂位網址結尾',
            hintText: '例如：lane-bar',
            counterText: '',
            prefixIcon: const Icon(Icons.link),
            helperText: '小寫英文、數字、減號，2～30 個字；建好之後不能改',
            helperMaxLines: 2,
            errorText: _err['slug'],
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
        _label('開放訂位的時段', '點一下拿掉；客人只能選這些時間'),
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
        _label('每週固定公休', '這幾天不開放線上訂位'),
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
                  _err['weekdays'] = null;
                }),
              ),
          ],
        ),
        if (_err['weekdays'] != null) _fieldError(_err['weekdays']!),
        const SizedBox(height: 24),
        _label('每天名額', '空白＝不限；店家自己新增的訂位不受限制'),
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
        if (_err['other'] != null) ...[
          const SizedBox(height: 16),
          _fieldError(_err['other']!),
        ],
      ],
    );
  }

  // ---------------------------------------------------------------- ③
  Widget _pageStep() {
    final s = _status!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _lead('放上 logo 或封面照，客人打開訂位頁就知道是哪一家；放好一張，這一項就會打勾。沒有 logo 也沒關係，訂位頁會顯示店名。'),
        const SizedBox(height: 20),
        _StatusRow(
          done: s.page,
          // 一句話介紹只出現在姊妹店卡片上，只有一家店時看不到，這裡只講圖（試用報告 2026-12-02：說明跟欄位不一致）
          text: s.page ? '訂位頁已經設定好了' : '還沒放 logo 或封面照',
        ),
        const SizedBox(height: 20),
        if (!s.booking)
          Text(
            '要先完成「訂位網址與時段」，才能設定訂位頁。',
            style: TextStyle(color: AppColors.warn, fontSize: AppType.small),
          )
        else
          OutlinedButton.icon(
            onPressed: _openBookingPage,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            icon: const Icon(Icons.palette_outlined),
            label: Text(s.page ? '再改一下訂位頁' : '設定訂位頁的樣子'),
          ),
        if (s.booking && !s.page) ...[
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
        _lead('產生邀請碼給同事，他們用自己的帳號加入，就能一起看訂位、班表、交接。'),
        const SizedBox(height: 20),
        _StatusRow(
          done: s.members,
          text: s.members ? '已經有同事或等待加入的邀請' : '目前只有你一個人',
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
              : '還差「${[for (final (i, t) in onboardingTasks.indexed) if (!s.taskDone[i]) t].join('」「')}」，'
                  '之後可以從「⋯ → 開店設定」回來繼續。',
        ),
        const SizedBox(height: 20),
        for (final (i, t) in onboardingTasks.indexed)
          _StatusRow(
            done: s.taskDone[i],
            // 訂位頁的樣子要放 logo 或封面照才算（第四批驗收：按了儲存卻沒打勾、沒說原因）
            text: i == 1 && !s.taskDone[i] ? '$t（還沒放 logo、封面照；沒有 logo 可以按「先用店名」）' : t,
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
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: url));
                          showMessage(context, '已複製訂位頁網址', above: _barKey);
                        },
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
              ],
            ),
          ),
        ],
        // 接下來：每天會用到的幾件事（試用報告 2026-12-02：開店設定走完不知道下一步）
        const SizedBox(height: 28),
        const Text('接下來', style: TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text('每天會用到的，點了直接過去', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        const SizedBox(height: 8),
        for (final a in startActionsFor(widget.membership))
          StartActionTile(
            action: a,
            onTap: () => openStartAction(context, widget.membership, a, closeFirst: true),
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

/// 最上面：第幾件事（1／3）、這一頁的名稱、三格進度（跟完成頁的清單、總覽的 x／3 同一套）
class _StepHeader extends StatelessWidget {
  const _StepHeader({required this.step, required this.status});
  final int step;
  final OnboardingStatus status;
  @override
  Widget build(BuildContext context) {
    final task = onboardingTaskOfStep(step);
    final done = status.taskDone;
    final total = onboardingTasks.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                // 線上訂位有兩頁：寫清楚還在第 1 件事、這是第幾頁（第四批驗收 2026-12-03：兩頁都寫 1／3，按下一步不會動）
                task >= total
                    ? '開店設定'
                    : step <= 1
                        ? '開店設定 1／$total・${onboardingTasks[0]}（第 ${step + 1}／2 頁）'
                        : '開店設定 ${task + 1}／$total',
                style: TextStyle(
                  color: AppColors.muted,
                  fontSize: AppType.small,
                ),
              ),
              const SizedBox(height: 4),
              Semantics(
                header: true,
                child: Text(
                  task >= total && !status.complete ? '還差 ${total - status.done} 件' : _stepTitles[step],
                  style: const TextStyle(
                    fontSize: AppType.heading,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Semantics(
                label: '開店設定 $total 件事，做好 ${status.done} 件',
                child: Row(
                  children: [
                    for (var i = 0; i < total; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: Container(
                            height: 4,
                            color: i != task && done[i]
                                ? AppColors.primary.withValues(alpha: 0.45)
                                : AppColors.line,
                            alignment: Alignment.centerLeft,
                            // 現在這件事：線上訂位第 1 頁走一半、第 2 頁走滿
                            child: i == task
                                ? AnimatedFractionallySizedBox(
                                    duration: AppMotion.fast,
                                    // 第 1 頁走一半看起來像 4 段（修改清單 #28）：一律走滿，第幾頁寫在上面那行
                                    widthFactor: 1,
                                    child: Container(color: AppColors.primary),
                                  )
                                : null,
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

/// 開店設定走到完成頁了（記在這支手機）：總覽改顯示「開始使用」
String _finishedKey(String store) => 'onboard_finished_$store';
Future<void> markOnboardingFinished(String store) async {
  try {
    await (await SharedPreferences.getInstance()).setBool(_finishedKey(store), true);
  } catch (_) {}
}

/// 總覽最上面的開店卡片（公版、老闆）。新店第一次進總覽自動打開精靈一次。
/// 開店設定還沒走完：「開店設定還沒完成 x／3」；走完（或三件都做好）：「開始使用」，列每天會用到的幾件事，
/// 按「知道了」就不再顯示（試用報告 2026-12-02 A：開店設定走完，不知道接著要做什麼）
class OnboardingCard extends StatefulWidget {
  const OnboardingCard({super.key, required this.membership});
  final Membership membership;
  @override
  State<OnboardingCard> createState() => _OnboardingCardState();
}

class _OnboardingCardState extends State<OnboardingCard> {
  static final Set<String> _hiddenThisSession = {};
  OnboardingStatus? _s;
  bool _hidden = false; // 「開店設定還沒完成」按了先不要提醒
  bool _finished = false; // 開店設定走到完成頁過
  bool _startHidden = false; // 「開始使用」按了知道了

  String get _store => widget.membership.storeId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load(autoOpen: true));
    overviewDataChanged.addListener(_reload); // 從「⋯ → 開店設定」回來
  }

  @override
  void dispose() {
    overviewDataChanged.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) _load();
  }

  Future<void> _load({bool autoOpen = false}) async {
    try {
      final repo = AppScope.of(context).repo;
      var s = await repo.onboardingStatus(_store);
      final prefs = await SharedPreferences.getInstance();
      if (!s.page && prefs.getBool(onboardingPageOkKey(_store)) == true) s = s.withPageDone();
      if (!mounted) return;
      setState(() {
        _s = s;
        _hidden =
            _hiddenThisSession.contains(_store) ||
            (prefs.getBool('onboard_hidden_$_store') ?? false);
        _finished = prefs.getBool(_finishedKey(_store)) ?? false;
        _startHidden = prefs.getBool('start_hidden_$_store') ?? false;
      });
      // 新店第一次進總覽（還沒設線上訂位、也還沒打開過精靈）→ 自動打開一次
      if (autoOpen &&
          !s.booking &&
          !(prefs.getBool('onboard_opened_$_store') ?? false)) {
        await prefs.setBool('onboard_opened_$_store', true);
        if (mounted) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _open());
        }
      }
    } catch (e) {
      // 資料庫還沒更新到 0155（或沒權限）：不顯示卡片
      debugPrint('開店設定卡片讀不到進度：$e');
    }
  }

  Future<void> _open() async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OnboardingScreen(membership: widget.membership),
      ),
    );
    if (mounted) _load();
  }

  Future<void> _hide() async {
    _hiddenThisSession.add(_store);
    setState(() => _hidden = true);
    try {
      (await SharedPreferences.getInstance()).setBool(
        'onboard_hidden_$_store',
        true,
      );
    } catch (_) {}
  }

  Future<void> _hideStart() async {
    setState(() => _startHidden = true);
    try {
      (await SharedPreferences.getInstance()).setBool('start_hidden_$_store', true);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    if (s == null) return const SizedBox.shrink();
    if (s.complete || _finished) {
      if (!_startHidden) return _startCard(s);
      // 「收起捷徑」只收起捷徑：開店設定還沒做完就留一行提醒，按「先不要提醒」才整張收起（第四批驗收 2026-12-03）
      final left = [
        for (final (i, t) in onboardingTasks.indexed)
          if (!s.taskDone[i]) i == 1 ? '$t（放 logo 或封面照）' : t,
      ];
      return left.isEmpty || _hidden ? const SizedBox.shrink() : _leftCard(left);
    }
    if (_hidden) return const SizedBox.shrink();
    final next = !s.booking
        ? '下一步：設定線上訂位'
        : (!s.page ? '下一步：訂位頁的樣子' : '下一步：邀請同事');
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.flag_outlined, color: AppColors.primary, size: 22),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '開店設定還沒完成',
                    style: TextStyle(
                      fontSize: AppType.title,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '${s.done}／${OnboardingStatus.total}',
                  style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.small,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.xs),
              child: LinearProgressIndicator(
                value: s.done / OnboardingStatus.total,
                minHeight: 4,
                color: AppColors.primary,
                backgroundColor: AppColors.line,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              next,
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                FilledButton(onPressed: _open, child: const Text('繼續設定')),
                const SizedBox(width: 8),
                TextButton(onPressed: _hide, child: const Text('先不要提醒')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 開始使用：每天會用到的幾件事；開店設定還沒做完的那幾件也提一下
  Widget _startCard(OnboardingStatus s) {
    final m = widget.membership;
    final left = [
      for (final (i, t) in onboardingTasks.indexed)
        if (!s.taskDone[i]) i == 1 ? '$t（放 logo 或封面照）' : t,
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.wb_sunny_outlined, color: AppColors.primary, size: 22),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '開始使用',
                    style: TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '每天會用到的幾件事，點了直接過去',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small),
            ),
            const SizedBox(height: 6),
            for (final a in startActionsFor(m))
              StartActionTile(action: a, onTap: () => openStartAction(context, m, a)),
            if (left.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '開店設定還差：${left.join('、')}',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5),
              ),
            ],
            const SizedBox(height: 4),
            Wrap(
              spacing: 4,
              children: [
                if (left.isNotEmpty) TextButton(onPressed: _open, child: const Text('繼續設定')),
                TextButton(
                    onPressed: _hideStart,
                    child: Text(left.isEmpty ? '知道了，不用再顯示' : '收起捷徑')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 捷徑收起來之後，開店設定還沒做完的提醒（一行＋繼續設定）
  Widget _leftCard(List<String> left) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: SectionCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.flag_outlined, color: AppColors.primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text('開店設定還差：${left.join('、')}',
                    style: const TextStyle(fontSize: AppType.body, height: 1.4)),
              ),
            ]),
            const SizedBox(height: 4),
            Wrap(spacing: 4, children: [
              TextButton(onPressed: _open, child: const Text('繼續設定')),
              TextButton(onPressed: _hide, child: const Text('先不要提醒')),
            ]),
          ]),
        ),
      );
}
