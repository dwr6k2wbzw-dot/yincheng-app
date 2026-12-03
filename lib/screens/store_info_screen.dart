import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/reservation_models.dart';
import '../data/revenue_lines.dart';
import '../data/store_features.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'booking_page_screen.dart';
import 'onboarding_screen.dart';
import 'reservations_screen.dart';

/// 店家資料（公版，試用報告 2026-12-02：「⋯」選單找不到店家資料）。
/// 一頁看到店名、類型、客人看到的地址電話與訂位網址；要改的連到原本改的地方。店名目前只能請平台改（ops 0122）。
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

  @override
  Widget build(BuildContext context) {
    final m = widget.membership;
    final kind = storeKindLabel(StoreFeatures.of(m.storeName).storeKind);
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
                              const InfoLine(
                                icon: null,
                                text: '店名目前不能自己改',
                                detail: '店名會用在訂位頁、通知、報表上。要改的話，請在「⋯ → 許願單」告訴我們。',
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
    final m = widget.membership;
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
