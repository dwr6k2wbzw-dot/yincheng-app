import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/reservation_models.dart';
import '../data/revenue_lines.dart';
import '../data/signup.dart';
import '../data/store_features.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'booking_page_screen.dart';
import 'onboarding_screen.dart';
import 'reservations_screen.dart';

/// 店家資料（公版，試用報告 2026-12-02：「⋯」選單找不到店家資料）。
/// 一頁看到店名、類型、客人看到的地址電話與訂位網址；要改的連到原本改的地方。
/// 店名：公版的老闆可以自己改（ops 0202，30 天內最多 3 次），店長、員工只能看。
class StoreInfoScreen extends StatefulWidget {
  const StoreInfoScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<StoreInfoScreen> createState() => _StoreInfoScreenState();
}

class _StoreInfoScreenState extends State<StoreInfoScreen> {
  ReservationSettings? _rs;
  bool _loading = true;
  String? _err;

  bool get _owner => widget.membership.role == Role.owner;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final rs = await AppScope.of(context)
          .repo
          .reservationSettings(widget.membership.storeId);
      if (mounted) {
        setState(() {
          _rs = rs;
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
    final kind = storeKindLabel(StoreFeatures.of(m.storeName).storeKind);
    final sample = state.repo.isSampleStore(m.storeId);
    return Scaffold(
      appBar: AppBar(title: const Text('店家資料')),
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
                              _row('類型', kind.isEmpty ? '—' : kind),
                              _row('你的身分', roleLabel(m.role)),
                              const SizedBox(height: 4),
                              if (_owner && !sample)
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
                                  text: sample ? '範例店的店名不能改' : '店名只有老闆能改',
                                ),
                            ]),
                      ),
                      const SizedBox(height: 12),
                      _customerCard(),
                    ]),
    );
  }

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
          _row('訂位頁店名',
              rs.displayName.trim().isEmpty ? m.storeName : rs.displayName),
          _row('地址',
              rs.address?.trim().isNotEmpty == true ? rs.address! : '還沒填'),
          _row('電話', rs.phone?.trim().isNotEmpty == true ? rs.phone! : '還沒填'),
          _row('訂位網址', reservationPageUrl(rs.slug), selectable: true),
          const SizedBox(height: 8),
          if (_owner) ...[
            Divider(height: 1, color: AppColors.line),
            _link(Icons.tune, '訂位設定', '改地址、電話、時段、名額',
                () => _push(ReservationSettingsScreen(membership: m, settings: rs))),
            _link(Icons.palette_outlined, '訂位頁的樣子', '改 logo、封面照、大標、低消',
                () => _push(BookingPageScreen(membership: m, settings: rs))),
          ] else
            Text('地址、電話由老闆在訂位設定修改',
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ],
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
  late bool _syncBooking = _sameBooking;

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
          if (booking != null && _sameBooking) ...[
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
