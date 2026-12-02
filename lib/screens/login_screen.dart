import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../data/repository.dart';
import '../app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'attendance_screen.dart' show pendingPunch;
import '../services/auth_captcha.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _password2 = TextEditingController();
  final _code = TextEditingController();
  bool _busy = false;
  bool _signUp = false; // true：第一次使用，建立帳號
  bool _own = AppConfig.selfSignup; // 公版：自己開店（不用邀請碼）；false＝用邀請碼加入別人的店

  Future<void> _submitSignUp() async {
    final email = _email.text.trim();
    final code = _code.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      showMessage(context, '請輸入 Email', error: true);
      return;
    }
    if (_password.text.length < 8) {
      showMessage(context, '密碼至少 8 個字', error: true);
      return;
    }
    if (_password.text != _password2.text) {
      showMessage(context, '兩次輸入的密碼不一樣', error: true);
      return;
    }
    if (!_own && code.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').length != 10) {
      showMessage(context, '請輸入老闆給你的 10 碼邀請碼', error: true);
      return;
    }
    final repo = AppScope.of(context).repo;
    setState(() => _busy = true);
    try {
      if (!_own) {
        try {
          (await SharedPreferences.getInstance()).setString(AppState.pendingCodeKey, code.toUpperCase());
        } catch (_) {}
      }
      final signedIn = await repo.signUp(email, _password.text, captchaToken: await authCaptchaToken());
      if (!signedIn && mounted) {
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('請到信箱確認'),
            content: Text('確認信已寄到 $email。\n請點信裡的連結，再回到這裡用剛剛的 Email 和密碼登入，${_own ? '就可以建立你的店。' : '就會自動加入店家。'}'
                '${pendingPunch != null ? '\n\n注意：這次打卡沒有打到。登入後請回打卡機重新掃碼。' : ''}'),
            actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('知道了'))],
          ),
        );
        if (mounted) setState(() => _signUp = false);
      }
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      showMessage(context, '請輸入帳號與密碼', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final repo = AppScope.of(context).repo;
      await repo.signIn(_email.text, _password.text, captchaToken: await authCaptchaToken());
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  // 公版：產品名稱「掌櫃」、logo 櫃檯（老闆 2026-12-02 選）；隱城／小城外這一份照舊
                  if (AppConfig.selfSignup) ...[
                    Image.asset('assets/logos/zhanggui.png', height: 120, filterQuality: FilterQuality.medium,
                        semanticLabel: '掌櫃'),
                    const SizedBox(height: 10),
                    Text('一個人，也能把店顧好。', textAlign: TextAlign.center,
                        style: TextStyle(fontSize: AppType.body, color: AppColors.muted)),
                    const SizedBox(height: 28),
                    Text(_signUp ? '建立帳號' : '登入', textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w600)),
                  ] else ...[
                    Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Image.asset('assets/logos/yincheng.png', height: 88, filterQuality: FilterQuality.medium),
                      const SizedBox(width: 28),
                      Image.asset('assets/logos/xcw.png', height: 72, filterQuality: FilterQuality.medium),
                    ]),
                    const SizedBox(height: 18),
                    const Text('隱城 · 小城外', textAlign: TextAlign.center,
                        style: TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w600, letterSpacing: 4)),
                  ],
                  const SizedBox(height: 4),
                  Text(
                      AppConfig.demo && !AppConfig.selfSignup // 公版的畫面預覽（示範＋自助註冊）顯示客人真的會看到的說明
                          ? '示範模式：任意帳密即可登入（帳號含 staff 以員工、含 manager 以店長身分登入）'
                          : _signUp
                              ? (_own
                                  ? '用你的 Email 建立帳號，下一步幫你的店取名字'
                                  : '第一次使用：用你的 Email 建立帳號，並輸入老闆給你的邀請碼')
                              : (AppConfig.selfSignup ? '用你的 Email 和密碼登入' : '以店家提供的帳號登入'),
                      textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
                  if (pendingPunch != null) ...[
                    const SizedBox(height: 12),
                    Text('登入後會自動打卡；QR 碼 30 秒換一次，登入太久會標「待確認」，可回打卡機重掃',
                        textAlign: TextAlign.center, style: TextStyle(color: AppColors.warn)),
                  ],
                  const SizedBox(height: 32),
                  if (_signUp && AppConfig.selfSignup) ...[
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: true, label: Text('我要開店'), icon: Icon(Icons.storefront_outlined)),
                        ButtonSegment(value: false, label: Text('我有邀請碼'), icon: Icon(Icons.key_outlined)),
                      ],
                      selected: {_own},
                      showSelectedIcon: false,
                      // 沒選到的那一邊字放淡，選到的才是重點
                      style: ButtonStyle(
                        minimumSize: const WidgetStatePropertyAll(Size.fromHeight(48)),
                        foregroundColor: WidgetStateProperty.resolveWith(
                            (st) => st.contains(WidgetState.selected) ? AppColors.primary : AppColors.muted),
                      ),
                      onSelectionChanged: _busy ? null : (s) => setState(() => _own = s.first),
                    ),
                    const SizedBox(height: 16),
                  ],
                  TextField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.mail_outline)),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    obscureText: true,
                    autofillHints: const [AutofillHints.password],
                    onSubmitted: (_) => _signUp ? null : _submit(),
                    decoration: InputDecoration(
                        labelText: _signUp ? '設定密碼（至少 8 個字）' : '密碼', prefixIcon: const Icon(Icons.lock_outline)),
                  ),
                  if (_signUp) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _password2,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: '再輸入一次密碼', prefixIcon: Icon(Icons.lock_outline)),
                    ),
                    if (!_own) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _code,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                            labelText: '邀請碼', hintText: 'XXXXX-XXXXX', prefixIcon: Icon(Icons.key_outlined)),
                      ),
                    ],
                  ],
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: _busy ? null : (_signUp ? _submitSignUp : _submit),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    child: _busy
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(_signUp ? (_own ? '建立帳號' : '建立帳號並加入') : '登入', style: const TextStyle(fontSize: AppType.title)),
                  ),
                  if (!AppConfig.demo || AppConfig.selfSignup) ...[
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: _busy ? null : () => setState(() => _signUp = !_signUp),
                      child: Text(_signUp
                          ? '已經有帳號？回到登入'
                          : (AppConfig.selfSignup ? '第一次使用？建立帳號' : '第一次使用？用邀請碼建立帳號')),
                    ),
                  ],
                ]),
              ),
            ),
          ),
        ),
      );
}
