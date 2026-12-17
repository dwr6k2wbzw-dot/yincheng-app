import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/copy_button.dart';

/// 設定店裡的打卡平板（老闆 2026-12-12「打卡平板只留一種設法」）：打卡「開始使用」、出勤管理「打卡機」共用這一個。
/// 兩條路放在同一個地方選：平板還沒有帳號 → 產生平板用的邀請碼；店裡已經有共用帳號 → 選它。
/// 只有老闆能做（資料庫也擋）。回傳 true＝有改到（呼叫的畫面重讀）。
/// 公版（ops 0290，收費前第 3 批）：「平板還沒有帳號」改成配對碼——老闆手機出現碼＋QR，平板輸入就綁好，不用 Email；
/// 兩家店照舊是平板用的邀請碼。
Future<bool> showKioskSetup(BuildContext context, Membership m) async {
  final pair = AppConfig.selfSignup;
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    backgroundColor: AppColors.card,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text('設定店裡的打卡平板', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
              pair
                  ? '店裡放一台平板，第一頁就是打卡鍵盤；員工輸入自己的 4 位數密碼打卡。'
                  : '店裡放一台平板，用一個店裡共用的帳號登入，第一頁就是打卡鍵盤；員工輸入自己的 4 位數密碼打卡。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
        ),
        if (pair)
          ListTile(
            key: const Key('kiosk-setup-pair'),
            leading: const Icon(Icons.tablet_mac_outlined),
            title: const Text('把一台平板設成打卡機'),
            subtitle: const Text('手機上出現配對碼，平板輸入就好，不用 Email（建議）', style: TextStyle(fontSize: AppType.small)),
            onTap: () => Navigator.pop(c, 'pair'),
          )
        else
          ListTile(
          key: const Key('kiosk-setup-invite'),
          leading: const Icon(Icons.tablet_mac_outlined),
          title: const Text('平板還沒有帳號：產生平板用的邀請碼'),
          subtitle: const Text('在平板上用邀請碼建立一個店裡共用的帳號（建議）', style: TextStyle(fontSize: AppType.small)),
          onTap: () => Navigator.pop(c, 'invite'),
        ),
        ListTile(
          key: const Key('kiosk-setup-account'),
          leading: const Icon(Icons.person_pin_outlined),
          title: const Text('店裡已經有共用的帳號：選它'),
          subtitle: const Text('原本的功能不變，登入後第一頁多一個打卡', style: TextStyle(fontSize: AppType.small)),
          onTap: () => Navigator.pop(c, 'account'),
        ),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (!context.mounted) return false;
  if (choice == 'pair') return showKioskPair(context, m);
  if (choice == 'invite') return _invite(context, m);
  if (choice == 'account') return _pickAccount(context, m);
  return false;
}

Future<bool> _invite(BuildContext context, Membership m) async {
  final String code;
  try {
    code = await AppScope.of(context).repo.attendanceKioskInvite(m.storeId);
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return false;
  }
  if (!context.mounted) return true;
  await showDialog<void>(context: context, builder: (c) => KioskInviteDialog(code: code));
  return true;
}

/// 選一個店裡共用的帳號設成打卡用帳號（ops 0112）。權限照舊，登入後第一頁多一個密碼打卡
Future<bool> _pickAccount(BuildContext context, Membership m) async {
  final repo = AppScope.of(context).repo;
  final List<KioskAccountCandidate> list;
  try {
    list = await repo.kioskAccountCandidates(m.storeId);
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return false;
  }
  if (!context.mounted) return false;
  final pick = await showDialog<KioskAccountCandidate>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('選店裡共用的帳號'),
      content: SizedBox(
        width: 400,
        child: ListView(shrinkWrap: true, children: [
          const Text('原本能用的功能都不變，登入後第一頁多一個「打卡」，員工輸入自己的 4 位數密碼打卡。這個帳號不能連到員工資料，也不能幫自己打卡。'),
          const SizedBox(height: 8),
          if (list.isEmpty)
            Text('這家店沒有可以選的帳號（老闆、店長不能設）。可以改用「產生平板用的邀請碼」。',
                style: TextStyle(color: AppColors.muted)),
          for (final c in list)
            ListTile(
              contentPadding: EdgeInsets.zero,
              enabled: c.blocked == null,
              title: Text(c.displayName),
              subtitle: Text(c.blocked ?? roleLabel(roleFrom(c.role))),
              onTap: c.blocked == null ? () => Navigator.pop(d, c) : null,
            ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('取消'))],
    ),
  );
  if (pick == null || !context.mounted) return false;
  try {
    await repo.setKioskAccount(m.storeId, pick.userId);
    if (context.mounted) showMessage(context, '已把「${pick.displayName}」設成打卡用帳號');
    return true;
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return false;
  }
}

/// 平板用的邀請碼：只顯示這一次，附上在平板上要做的步驟
class KioskInviteDialog extends StatelessWidget {
  const KioskInviteDialog({required this.code});
  final String code;

  @override
  Widget build(BuildContext context) {
    const steps = [
      '在店裡的平板打開這個 App 的網址（建議加到主畫面）。',
      '登入頁選「我有邀請碼」，用一個新的 Email 建立帳號（例如店裡共用的信箱，不要用員工自己的）。',
      '輸入下面這組邀請碼。完成後平板的第一頁就是打卡鍵盤。',
    ];
    return AlertDialog(
      title: const Text('平板用的邀請碼'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < steps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '${i + 1}. ${steps[i]}',
                  style: const TextStyle(fontSize: AppType.small, height: 1.5),
                ),
              ),
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.cardHigh,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: SelectableText(
                code,
                style: const TextStyle(
                  fontSize: AppType.display,
                  fontWeight: AppFont.figure,
                  letterSpacing: 2,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '14 天內有效、只能用一次；這組代碼現在才看得到，關掉後忘了就重新產生。這個帳號只有兼職的權限，不能連到員工資料。',
              style: TextStyle(
                color: AppColors.muted,
                fontSize: AppType.small,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
      actions: [
        CopyButton(text: code, label: '複製'),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('好了'),
        ),
      ],
    );
  }
}

/// 公版：把一台平板設成打卡機（ops 0290）。產生配對碼＋QR，等平板輸入；配對好了回 true
Future<bool> showKioskPair(BuildContext context, Membership m) async {
  final repo = AppScope.of(context).repo;
  // 平板上退出打卡模式要老闆的退出密碼：第一次先設
  try {
    if (!await repo.kioskExitPinStatus(m.storeId)) {
      if (!context.mounted) return false;
      final set = await showKioskExitPinSet(context, m.storeId, first: true);
      if (set != true) return false;
    }
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return false;
  }
  if (!context.mounted) return false;
  final KioskPairCode code;
  try {
    code = await repo.kioskPairCreate(m.storeId);
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return false;
  }
  if (!context.mounted) return false;
  final done = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (c) => KioskPairDialog(first: code, storeId: m.storeId),
  );
  if (done == true && context.mounted) showMessage(context, '平板設好了，第一頁就是打卡鍵盤');
  return done == true;
}

/// 配對碼視窗：碼、QR、平板上的步驟、還剩幾分鐘；每 3 秒看一次平板配好了沒。過期可以重新產生；關掉就作廢
class KioskPairDialog extends StatefulWidget {
  const KioskPairDialog({super.key, required this.first, required this.storeId, this.poll = const Duration(seconds: 3)});
  final KioskPairCode first;
  final String storeId;
  final Duration poll;
  @override
  State<KioskPairDialog> createState() => _KioskPairDialogState();
}

class _KioskPairDialogState extends State<KioskPairDialog> {
  late KioskPairCode _code = widget.first;
  String _state = 'waiting';
  Timer? _timer;
  bool _checking = false;
  bool _busy = false;
  // 已經在關這個視窗（按了關閉，或配好了）：之後的查詢結果、再按關閉都不管，
  // 免得關兩次、關到底下那頁（Codex P2）
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(widget.poll, (_) => _check());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    if (_checking || !mounted) return;
    _checking = true;
    try {
      final s = await AppScope.of(context).repo.kioskPairState(_code.pairingId);
      if (!mounted || _leaving) return;
      if (s == 'done') {
        _timer?.cancel();
        _finish();
        return;
      }
      final expired = s == 'waiting' && DateTime.now().isAfter(_code.expiresAt);
      setState(() => _state = expired ? 'expired' : s);
    } catch (_) {
      // 連不上：下次再看
    } finally {
      _checking = false;
    }
  }

  // 配好了：關掉這個視窗。上面還開著「改退出密碼」時先記著，等那個關了再關（Codex P2：
  // 直接 pop 會關到上面那個，這個就卡在用過的碼）
  bool _donePending = false;
  void _finish() {
    if (!mounted || _leaving) return;
    if (ModalRoute.of(context)?.isCurrent == false) {
      _donePending = true;
      return;
    }
    _leaving = true;
    Navigator.pop(context, true);
  }

  Future<void> _changePin() async {
    await showKioskExitPinSet(context, widget.storeId, first: false);
    if (_donePending) _finish();
  }

  Future<void> _again() async {
    setState(() => _busy = true);
    try {
      final c = await AppScope.of(context).repo.kioskPairCreate(widget.storeId);
      if (mounted) {
        setState(() {
          _code = c;
          _state = 'waiting';
        });
      }
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _close() async {
    if (_leaving) return;
    // 關的時候「改退出密碼」「重新產生」都停用：作廢還沒好時開了別的視窗，這個就關不掉（Codex P2）
    setState(() => _leaving = true);
    _timer?.cancel();
    final repo = AppScope.of(context).repo;
    final nav = Navigator.of(context);
    final route = ModalRoute.of(context);
    // 關掉就作廢：碼不會留在外面被別人用
    if (_state == 'waiting') {
      try {
        await repo.kioskPairCancel(_code.pairingId);
      } catch (_) {}
    }
    // 等作廢的時候這個視窗可能已經不在了：只在它還在最上面才關，不關到底下那頁
    if (!mounted || route?.isCurrent != true) return;
    nav.pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final link = pairLinkFor(_code.code, Uri.base);
    final open = _state == 'waiting';
    final left = _code.expiresAt.difference(DateTime.now());
    final note = switch (_state) {
      'expired' => '這組配對碼過期了（10 分鐘內有效），請重新產生。',
      'revoked' => '這組配對碼已經作廢（產生了新的一組），請重新產生。',
      'failed' => '平板沒有配對成功，請重新產生一組再試。',
      _ => '${left.inMinutes < 1 ? '不到 1' : left.inMinutes} 分鐘內有效、只能用一次。平板輸入好了，這個視窗會自動關掉。',
    };
    // 手機的返回鍵也走「關閉」：一樣把碼作廢（Codex P2：返回鍵會繞過關閉，碼留到過期）
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: AlertDialog(
      title: const Text('把一台平板設成打卡機'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < kioskPairSteps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text('${i + 1}. ${kioskPairSteps[i]}', style: const TextStyle(fontSize: AppType.small, height: 1.5)),
              ),
            const SizedBox(height: 6),
            if (open) ...[
              Center(
                child: Container(
                  key: const Key('kiosk-pair-qr'),
                  color: Colors.white,
                  padding: const EdgeInsets.all(10),
                  child: QrImageView(data: link, size: 180, backgroundColor: Colors.white),
                ),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: AppColors.cardHigh, borderRadius: BorderRadius.circular(AppRadius.md)),
                child: SelectableText(_code.code,
                    key: const Key('kiosk-pair-code'),
                    style: const TextStyle(fontSize: AppType.display, fontWeight: AppFont.figure, letterSpacing: 3)),
              ),
              const SizedBox(height: 8),
            ],
            Text(note,
                key: const Key('kiosk-pair-note'),
                style: TextStyle(color: open ? AppColors.muted : AppColors.warn, fontSize: AppType.small, height: 1.5)),
            const SizedBox(height: 6),
            Text('這台平板只能用來打卡和看交接、訂位、班表、庫存（跟兼職一樣），看不到營收和薪資。要停用就在「打卡機」解除這台。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
          ]),
        ),
      ),
      actions: [
        TextButton(
            key: const Key('kiosk-exit-pin-change'),
            onPressed: _leaving ? null : _changePin,
            child: const Text('改退出密碼')),
        if (open) CopyButton(text: link, label: '複製網址'),
        if (!open)
          FilledButton(
              key: const Key('kiosk-pair-again'),
              onPressed: _busy || _leaving ? null : _again,
              child: const Text('重新產生')),
        TextButton(onPressed: _leaving ? null : _close, child: const Text('關閉')),
      ],
      ),
    );
  }
}

/// 老闆設（或換）平板的退出密碼：4 位數、輸入兩次。設好回 true
Future<bool?> showKioskExitPinSet(BuildContext context, String storeId, {required bool first}) => showDialog<bool>(
      context: context,
      builder: (_) => KioskExitPinDialog(storeId: storeId, first: first),
    );

class KioskExitPinDialog extends StatefulWidget {
  const KioskExitPinDialog({super.key, required this.storeId, required this.first});
  final String storeId;
  final bool first;
  @override
  State<KioskExitPinDialog> createState() => _KioskExitPinDialogState();
}

class _KioskExitPinDialogState extends State<KioskExitPinDialog> {
  final _a = TextEditingController();
  final _b = TextEditingController();
  bool _busy = false;
  String? _err;

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final pin = _a.text.trim();
    final bad = exitPinProblem(pin);
    if (bad != null) {
      setState(() => _err = bad);
      return;
    }
    if (_b.text.trim() != pin) {
      setState(() => _err = '兩次輸入的不一樣');
      return;
    }
    setState(() {
      _busy = true;
      _err = null;
    });
    final nav = Navigator.of(context);
    try {
      await AppScope.of(context).repo.kioskExitPinSet(widget.storeId, pin);
      if (!mounted) return;
      if (!widget.first) showMessage(context, '退出密碼換好了');
      nav.pop(true);
    } catch (e) {
      if (mounted) setState(() => _err = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(Key key, TextEditingController c, String label) => TextField(
        key: key,
        controller: c,
        obscureText: true,
        keyboardType: TextInputType.number,
        maxLength: 4,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: AppType.title, letterSpacing: 8),
        decoration: InputDecoration(labelText: label, counterText: ''),
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.first ? '先設一組退出密碼' : '改平板的退出密碼'),
        content: SizedBox(
          width: 340,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
                '設成打卡機的平板只能打卡。要在平板上退出打卡模式，得輸入這組 4 位數的退出密碼（只有你知道，員工不能自己退出）。'
                '${widget.first ? '' : '換了之後，店裡所有打卡平板都用新的這組。'}',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
            const SizedBox(height: 12),
            _field(const Key('kiosk-exit-pin-a'), _a, '退出密碼（4 位數）'),
            const SizedBox(height: 8),
            _field(const Key('kiosk-exit-pin-b'), _b, '再輸入一次'),
            if (_err != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_err!, key: const Key('kiosk-exit-pin-err'), style: TextStyle(color: AppColors.bad, fontSize: AppType.small)),
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(
              key: const Key('kiosk-exit-pin-save'),
              onPressed: _busy ? null : _save,
              child: Text(widget.first ? '設好，下一步' : '儲存')),
        ],
      );
}
