import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/repository.dart';
import '../data/signup_mail.dart';
import '../services/auth_captcha.dart';
import '../theme.dart';

/// 「再寄一次」確認信（公版，必修 #3，2026-12-17）：按了之後倒數 60 秒才能再按；
/// 下面一行寫找不到信去哪裡看，寄成功或失敗的結果寫在按鈕下面。
/// 用在「請到信箱確認」那一頁、還沒確認就登入時的提示。
class ResendSignupMail extends StatefulWidget {
  const ResendSignupMail({super.key, required this.email, this.startCooldown = false});

  /// 要再寄到哪個 Email
  final String email;

  /// 一打開就先倒數（剛建立帳號、信剛寄出去）
  final bool startCooldown;

  @override
  State<ResendSignupMail> createState() => _ResendSignupMailState();
}

class _ResendSignupMailState extends State<ResendSignupMail> {
  Timer? _timer;
  int _left = 0;
  bool _busy = false;
  String? _ok, _err;

  @override
  void initState() {
    super.initState();
    if (widget.startCooldown) _countdown();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _countdown([int seconds = resendCooldownSeconds]) {
    _timer?.cancel();
    _left = seconds;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _left = _left - 1);
      if (_left <= 0) t.cancel();
    });
  }

  Future<void> _send() async {
    final repo = AppScope.of(context).repo;
    setState(() {
      _busy = true;
      _ok = _err = null;
    });
    try {
      await repo.resendSignupEmail(widget.email, captchaToken: await authCaptchaToken());
      if (!mounted) return;
      setState(() => _ok = '已經再寄一次到 ${widget.email}，請看信箱（幾分鐘內會到）。');
      _countdown();
    } on SignupMailError catch (e) {
      if (!mounted) return;
      setState(() => _err = e.message);
      // 「請等 N 秒」：照 Supabase 說的秒數倒數
      final n = int.tryParse(RegExp(r'等 (\d+) 秒').firstMatch(e.message)?.group(1) ?? '');
      if (n != null) _countdown(n);
    } catch (e) {
      if (mounted) setState(() => _err = e is AuthCaptchaError ? e.message : friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        OutlinedButton.icon(
          key: const Key('resend-signup-mail'),
          onPressed: _busy || _left > 0 ? null : _send,
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          icon: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.forward_to_inbox_outlined),
          label: Text(resendButtonLabel(_left)),
        ),
        const SizedBox(height: 8),
        Text(resendMailHint,
            key: const Key('resend-signup-hint'),
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
        if (_ok != null || _err != null) ...[
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(_ok ?? _err!,
                key: const Key('resend-signup-result'),
                textAlign: TextAlign.center,
                style: TextStyle(color: _ok != null ? AppColors.good : AppColors.bad, height: 1.45)),
          ),
        ],
      ]);
}
