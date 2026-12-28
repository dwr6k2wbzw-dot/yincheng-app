import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/kiosk_pair.dart';
import '../data/repository.dart';
import '../services/install_app.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'pin_punch_screen.dart';

/// 平板這一邊：輸入老闆手機上的配對碼，把這台變成店裡的平板（ops 0290、0384，只在公版）。
/// 登入頁「這是店裡的平板」、或打開「…/?pair=配對碼」的連結（碼已經填好，還是要按一下，免得老闆自己點開就用掉）。
/// 成功＝雲端程式替這台登入好了，這頁關掉，主畫面照老闆選的用途（店裡共用、只打卡）。
/// [auto]：老闆在這台按了「就用這台」，直接接著配對。[way] 測試用；平常看這台裝置。
class KioskPairScreen extends StatefulWidget {
  const KioskPairScreen({super.key, this.prefill, this.auto = false, this.way});
  final String? prefill;
  final bool auto;
  final InstallWay? way;
  @override
  State<KioskPairScreen> createState() => _KioskPairScreenState();
}

class _KioskPairScreenState extends State<KioskPairScreen> {
  late final _code = TextEditingController(text: widget.prefill ?? '');
  bool _busy = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    if (widget.auto) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _submit();
      });
    }
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final code = normalizePairCode(_code.text);
    if (code == null) {
      setState(() => _err = '配對碼是 8 個英文字母和數字（例如 K7PM3QXD）');
      return;
    }
    setState(() {
      _busy = true;
      _err = null;
    });
    final repo = AppScope.of(context).repo;
    final nav = Navigator.of(context);
    try {
      await repo.kioskPairClaim(code);
      consumePairLinkCode();
      if (mounted && nav.canPop()) nav.pop(true);
    } on KioskPairError catch (e) {
      if (mounted) setState(() => _err = e.message);
    } catch (_) {
      if (mounted) setState(() => _err = '暫時連不上，請稍後再試');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('這是店裡的平板')),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (tabletHomeFirst(widget.way)) ...[
                    SectionCard(
                      key: const Key('kiosk-pair-home-first'),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('先加到主畫面，再配對', style: TextStyle(fontWeight: AppFont.heading)),
                        const SizedBox(height: 6),
                        Text('1. 按瀏覽器的分享（方框裡一個往上的箭頭），往下找「加入主畫面」，按「加入」。\n'
                            '2. 回到主畫面，從剛加好的圖示打開掌燈，再按「這是店裡的平板」。',
                            style: TextStyle(color: AppColors.muted, height: 1.6)),
                        const SizedBox(height: 6),
                        Text('直接在這裡配對的話，之後從主畫面打開要再配對一次。',
                            style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
                      ]),
                    ),
                    const SizedBox(height: 24),
                  ] else ...[
                    Icon(Icons.tablet_mac_outlined, size: 48, color: AppColors.primary),
                    const SizedBox(height: 12),
                  ],
                  Text('請老闆打開手機的「設定 → 店裡的平板」，按「加一台平板」，把 8 碼配對碼輸入這裡。',
                      style: TextStyle(color: AppColors.muted, height: 1.6)),
                  const SizedBox(height: 20),
                  TextField(
                    key: const Key('kiosk-pair-input'),
                    controller: _code,
                    textCapitalization: TextCapitalization.characters,
                    autocorrect: false,
                    enableSuggestions: false,
                    style: const TextStyle(fontSize: AppType.title, letterSpacing: 3),
                    textAlign: TextAlign.center,
                    onChanged: (_) {
                      if (_err != null) setState(() => _err = null);
                    },
                    onSubmitted: (_) => _busy ? null : _submit(),
                    decoration: InputDecoration(labelText: '配對碼', hintText: '8 碼英文和數字', errorText: _err, errorMaxLines: 3),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('kiosk-pair-submit'),
                    onPressed: _busy ? null : _submit,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    child: _busy
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('開始使用'),
                  ),
                  const SizedBox(height: 16),
                  Text('不用 Email、不用密碼。之後要退出，得輸入老闆的退出密碼，或由老闆在手機解除這台。',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.6)),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// iPad（iPhone）從主畫面打開的跟 Safari 是分開登入的：在 Safari 配對好，之後從主畫面打開還要再配對一次。
/// 還沒加到主畫面就用瀏覽器打開的，先請他加
bool tabletHomeFirst([InstallWay? way]) => const {InstallWay.ios, InstallWay.iosOther}.contains(way ?? installWay());

/// 配對的平板（只打卡、店裡共用）登入期間都包在最外面（main.dart 的 AuthGate）：每分鐘、從背景切回來的時候
/// 問一次自己還能不能用。老闆在手機上解除了就登出；上面開著的頁面由 AuthGate 收掉。
class TabletWatch extends StatefulWidget {
  const TabletWatch({super.key, required this.child});
  final Widget child;
  @override
  State<TabletWatch> createState() => _TabletWatchState();
}

class _TabletWatchState extends State<TabletWatch> {
  late final Timer _timer;
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _check());
    _life = AppLifecycleListener(onResume: _check);
  }

  @override
  void dispose() {
    _timer.cancel();
    _life.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    if (!mounted) return;
    final state = AppScope.of(context);
    if (await state.recheckKioskPair()) await state.repo.signOut();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 平板上按「退出」：輸入老闆的退出密碼，對了這台就解除、登出
Future<void> exitTablet(BuildContext context) async {
  final repo = AppScope.of(context).repo;
  // 按外面不關：連按兩下「退出」的第二下剛好按到外面，會一閃就不見
  final ok = await showDialog<bool>(
      context: context, barrierDismissible: false, builder: (_) => const KioskExitDialog());
  if (ok == true) await repo.signOut();
}

/// 只打卡的平板（ops 0290）：整個畫面只有打卡鍵盤；右上角「退出」要老闆的 4 位數退出密碼
class PairedKioskView extends StatelessWidget {
  const PairedKioskView({super.key, required this.kiosk});
  final KioskMine kiosk;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text('${kiosk.storeName}・打卡'),
          automaticallyImplyLeading: false,
          actions: [
            TextButton.icon(
              key: const Key('kiosk-exit'),
              onPressed: () => exitTablet(context),
              icon: const Icon(Icons.logout, size: 18),
              label: const Text('退出'),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(child: PinPunchScreen(key: ValueKey('pin-${kiosk.storeId}'), kiosk: kiosk)),
      );
}

/// 平板上的「退出」：輸入老闆的退出密碼。對了回 true（這台已解除，呼叫的地方接著登出）
class KioskExitDialog extends StatefulWidget {
  const KioskExitDialog({super.key});
  @override
  State<KioskExitDialog> createState() => _KioskExitDialogState();
}

class _KioskExitDialogState extends State<KioskExitDialog> {
  final _pin = TextEditingController();
  bool _busy = false;
  String? _err;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final pin = _pin.text.trim();
    if (!RegExp(r'^[0-9]{4}$').hasMatch(pin)) {
      setState(() => _err = '退出密碼是 4 位數字');
      return;
    }
    setState(() {
      _busy = true;
      _err = null;
    });
    final repo = AppScope.of(context).repo;
    final nav = Navigator.of(context);
    try {
      final r = await repo.kioskPairExit(pin);
      if (!mounted) return;
      if (r.ok) {
        nav.pop(true);
        return;
      }
      _pin.clear();
      setState(() => _err = r.message ?? '退出密碼不對');
    } catch (e) {
      if (mounted) setState(() => _err = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('退出這台平板'),
        content: SizedBox(
          width: 340,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('請老闆輸入 4 位數退出密碼。退出後要再用，需重新配對。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
            if (AppConfig.demo)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('示範版：退出密碼是老闆在配對時設的那組（沒設過是 2580）。',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
              ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('kiosk-exit-pin'),
              controller: _pin,
              autofocus: true,
              obscureText: true,
              autofillHints: const [AutofillHints.oneTimeCode], // 不然瀏覽器會當成網站的密碼：自動帶入、問要不要記住
              keyboardType: TextInputType.number,
              maxLength: 4,
              textAlign: TextAlign.center,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: const TextStyle(fontSize: AppType.title, letterSpacing: 8),
              onSubmitted: (_) => _busy ? null : _submit(),
              decoration: InputDecoration(labelText: '退出密碼', counterText: '', errorText: _err, errorMaxLines: 3),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(
              key: const Key('kiosk-exit-submit'), onPressed: _busy ? null : _submit, child: const Text('退出')),
        ],
      );
}
