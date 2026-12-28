import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../data/pending_invite.dart';
import '../data/auto_update.dart';
import '../data/invite_link.dart';
import '../data/repository.dart';
import '../data/subscription.dart';
import '../widgets/terms_consent.dart' show termsLinkSpans;
import '../widgets/install_app.dart';
import '../app_state.dart';
import '../theme.dart';
import 'attendance_screen.dart' show pendingPunch;
import 'kiosk_pair_screen.dart' show KioskPairScreen;
import '../services/url_clean.dart' show dropInviteParam, dropPairParam;
import '../services/auth_captcha.dart';
import '../data/signup_mail.dart';
import '../widgets/resend_signup_mail.dart';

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
  // 公版建立帳號要勾同意條款（第二輪實測 17：條款寫「勾選同意」，註冊頁卻沒有勾選框）
  bool _agree = false;
  String? _agreeErr;
  bool _own = AppConfig.selfSignup; // 公版：自己開店（不用邀請碼）；false＝用邀請碼加入別人的店
  bool _showPw = false;
  bool _showPw2 = false; // 收尾清單 #5：「再輸入一次密碼」自己一個顯示／隱藏
  // 欄位下方的紅字（試用報告 2026-12-02：原本只跳底部提示條，看不到哪一欄錯）；_formErr＝伺服器回的錯
  String? _emailErr, _pwErr, _pw2Err, _codeErr, _formErr;
  // 必修 #3：登入時 Email 還沒確認 → 這個 Email 旁邊放「再寄一次」
  String? _unconfirmed;

  /// 從邀請連結打開（公版 ?invite=）：直接到「建立帳號・我有邀請碼」、邀請碼填好
  bool _fromLink = false;

  // 自動更新：打了帳號密碼（例如去信箱找密碼）就先不換新版，打的字才不會不見（老闆 2026-12-08）
  bool _filled() => _email.text.isNotEmpty || _password.text.isNotEmpty || _code.text.isNotEmpty;

  @override
  void initState() {
    super.initState();
    autoUpdateBlockers.add(_filled);
    // 公版：平板打開老闆給的配對網址（?pair=）→ 直接到「這是店裡的平板」、碼填好（還是要按一下，老闆自己點開不會用掉）；
    // 老闆在這台按了「就用這台」（剛登出）→ 直接接著配對
    final pair = pairLinkCode;
    if (pair != null) {
      final auto = pairCodeAuto;
      consumePairLinkCode();
      dropPairParam();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openPair(prefill: pair, auto: auto);
      });
    }
    if (AppConfig.selfSignup) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final docs = await AppScope.of(context).repo.termsCurrent();
        if (!mounted || docs.isEmpty) return;
        setState(() {
          final before = _signupDocs.length;
          _current = docs;
          // 已經勾了才讀到：條款沒有換，只是知道是哪一版。多出一份的（自己開店的「資料處理約定」）
          // 勾的時候還沒看到，不能算同意過，請他再勾一次
          if (_signupDocs.length > before) _agree = false;
        });
      });
    }
    final code = inviteLinkCode;
    if (code != null) {
      _fromLink = true;
      _signUp = true;
      _own = false;
      _code.text = code;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _signUp) _rememberSignUp();
      });
    }
  }

  void _openPair({String? prefill, bool auto = false}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => KioskPairScreen(prefill: prefill, auto: auto)));

  /// 建立帳號那一頁記成一個「上一頁」：按瀏覽器或手機的返回會回到登入，不會直接離開 App
  /// （試用報告 2026-12-02：在建立帳號頁按返回，整個 App 不見了）
  LocalHistoryEntry? _signUpEntry;
  void _rememberSignUp() {
    if (_signUpEntry != null) return;
    final route = ModalRoute.of(context);
    if (route == null) return;
    final e = LocalHistoryEntry(onRemove: () {
      _signUpEntry = null;
      if (mounted && _signUp) {
        setState(() {
          _signUp = false;
          _resetForm();
        });
      }
    });
    _signUpEntry = e;
    route.addLocalHistoryEntry(e);
  }

  void _forgetSignUp() {
    final e = _signUpEntry;
    _signUpEntry = null;
    e?.remove();
  }

  @override
  void dispose() {
    autoUpdateBlockers.remove(_filled);
    // 登入後這頁換成主畫面：把「上一頁」一起拿掉，不然主畫面第一次按返回會沒反應
    _signUp = false;
    _forgetSignUp();
    _email.dispose();
    _password.dispose();
    _password2.dispose();
    _code.dispose();
    super.dispose();
  }

  static final _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  static String? _checkEmail(String v) =>
      v.isEmpty ? '請輸入 Email' : (_emailRe.hasMatch(v) ? null : 'Email 格式不對，例如 name@gmail.com');

  void _clearErrs() => _emailErr = _pwErr = _pw2Err = _codeErr = _formErr = _agreeErr = _unconfirmed = null;

  /// 收尾清單 #5（2026-12-07）：切換「登入／我要開店／我有邀請碼」時，紅字清掉、密碼清空並遮起來（Email 留著，同一個人）
  void _resetForm() {
    _clearErrs();
    _agree = false; // 開店和加入要同意的份數不一樣，換一邊就重新勾
    _showPw = _showPw2 = false;
    _password.clear();
    _password2.clear();
  }

  /// 公版登入頁的「我要開店」「我有邀請碼」：直接到建立帳號、選好那一邊
  void _startSignUp({required bool own}) {
    setState(() {
      _signUp = true;
      _own = own;
      _resetForm();
    });
    _rememberSignUp();
  }

  Future<void> _submitSignUp() async {
    final email = _email.text.trim();
    final code = _code.text.trim();
    // 一次列出所有問題，不要改一個才跳下一個
    setState(() {
      _clearErrs();
      _emailErr = _checkEmail(email);
      _pwErr = _password.text.length < 8 ? '密碼至少 8 個字' : null;
      // 收尾清單 #5：密碼太短時也一起說兩次不一樣（一次列出所有問題）
      _pw2Err = _password.text != _password2.text ? '兩次輸入的密碼不一樣' : null;
      _codeErr = !_own && code.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').length != 10 ? '請輸入老闆給你的 10 碼邀請碼' : null;
      _agreeErr = AppConfig.selfSignup && !_agree ? '請先勾選同意服務條款和隱私權政策' : null;
    });
    if ([_emailErr, _pwErr, _pw2Err, _codeErr, _agreeErr].any((e) => e != null)) return;
    final repo = AppScope.of(context).repo;
    setState(() => _busy = true);
    try {
      if (!_own) {
        try {
          // 連 Email 一起記：只給這個 Email 的帳號用（GPT CR-DB-01）
          (await SharedPreferences.getInstance()).setString(AppState.pendingCodeKey, pendingInviteValue(code, email));
        } catch (_) {}
        // 建好帳號登入後會自動用這組碼加入，主畫面就不用再問一次
        if (normalizeInviteCode(code) == inviteLinkCode) consumeInviteLinkCode();
      }
      // 必修 #4：邀請碼也存在帳號上，換手機、換瀏覽器點確認信也能自動加入
      final signedIn = await repo.signUp(email, _password.text,
          captchaToken: await authCaptchaToken(),
          inviteCode: _own ? null : code,
          terms: [for (final d in _signupDocs) if (d.version.isNotEmpty) d.tag]);
      dropInviteParam(); // 帳號建好了，邀請碼記在帳號上：重新整理不用再問一次（測試報告 A-01）
      if (!signedIn && mounted) {
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('請到信箱確認'),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('確認信已寄到 $email。\n請點信裡的連結，再回到這裡用剛剛的 Email 和密碼登入，${_own ? '就可以建立你的店。' : '就會自動加入店家。'}'
                    '${AppConfig.selfSignup ? '\n用別的手機或電腦點連結也可以，確認好之後在哪裡登入都行。' : ''}'
                    '${pendingPunch != null ? '\n\n注意：這次打卡沒有打到。登入後請回打卡機重新掃碼。' : ''}'),
                // 必修 #3：信沒到可以再寄一次（剛寄出，先倒數 60 秒）
                if (AppConfig.selfSignup) ...[
                  const SizedBox(height: 16),
                  ResendSignupMail(email: email, startCooldown: true),
                ],
              ]),
            ),
            actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('知道了'))],
          ),
        );
        if (mounted) {
          setState(() => _signUp = false);
          _forgetSignUp();
        }
      }
    } catch (e) {
      // 帳號沒建成：剛記下的邀請碼也不要留（GPT CR-DB-01）
      if (!_own) {
        try {
          await (await SharedPreferences.getInstance()).remove(AppState.pendingCodeKey);
        } catch (_) {}
      }
      if (mounted) setState(() => _formErr = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    setState(() {
      _clearErrs();
      // 收尾清單 #5：跟註冊、重設密碼一樣先看 Email 格式，不要直接回「帳號或密碼錯誤」
      _emailErr = _checkEmail(_email.text.trim());
      _pwErr = _password.text.isEmpty ? '請輸入密碼' : null;
    });
    if (_emailErr != null || _pwErr != null) return;
    setState(() => _busy = true);
    try {
      final repo = AppScope.of(context).repo;
      await repo.signIn(_email.text, _password.text, captchaToken: await authCaptchaToken());
    } catch (e) {
      if (!mounted) return;
      // 必修 #3：還沒點確認信 → 說清楚，旁邊放「再寄一次」（公版才有；兩家店的帳號是老闆開的）
      if (AppConfig.selfSignup && isEmailNotConfirmed(e)) {
        setState(() {
          _unconfirmed = _email.text.trim();
          _formErr = '這個 Email 還沒確認。請到信箱點確認信裡的連結，再回來登入。沒收到信可以按下面「再寄一次」。';
        });
      } else {
        setState(() => _formErr = friendlyError(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // 忘記密碼（公版，試用報告 2026-12-02）：寄重設密碼的信，點信裡的連結回到 App 設新密碼
  Future<void> _forgot() async {
    final repo = AppScope.of(context).repo;
    final c = TextEditingController(text: _email.text.trim());
    String? err;
    var sending = false;
    final sent = await showDialog<String>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) {
          Future<void> send() async {
            final e = c.text.trim();
            final bad = _checkEmail(e);
            if (bad != null) {
              set(() => err = bad);
              return;
            }
            set(() => sending = true);
            try {
              await repo.sendPasswordReset(e, captchaToken: await authCaptchaToken());
              if (d.mounted) Navigator.pop(d, e);
            } on PasswordResetError catch (x) {
              set(() {
                err = x.message;
                sending = false;
              });
            } catch (x) {
              set(() {
                err = friendlyError(x);
                sending = false;
              });
            }
          }

          return AlertDialog(
            title: const Text('重設密碼'),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('輸入註冊時用的 Email，我們會寄一封重設密碼的信給你。', style: TextStyle(color: AppColors.muted, height: 1.5)),
              const SizedBox(height: 16),
              TextField(
                controller: c,
                autofocus: c.text.isEmpty,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                onChanged: (_) {
                  if (err != null) set(() => err = null);
                },
                onSubmitted: (_) => sending ? null : send(),
                decoration: InputDecoration(labelText: 'Email', prefixIcon: const Icon(Icons.mail_outline), errorText: err),
              ),
            ]),
            actions: [
              TextButton(onPressed: sending ? null : () => Navigator.pop(d), child: const Text('取消')),
              FilledButton(
                onPressed: sending ? null : send,
                child: sending
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('寄出'),
              ),
            ],
          );
        },
      ),
    );
    c.dispose();
    if (sent == null || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('信已寄出'),
        content: Text(AppConfig.demo
            ? '示範版不會真的寄信。正式版會寄一封重設密碼的信到 $sent，點信裡的連結就能設新密碼。'
            : '重設密碼的信已寄到 $sent。\n請用這支手機（同一個瀏覽器）打開信裡的連結，設一組新密碼。\n\n沒收到的話，看一下垃圾郵件；過幾分鐘還沒收到，可以再寄一次。'),
        actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('知道了'))],
      ),
    );
  }

  InputDecoration _pwDeco(String label, String? err, {bool second = false, String? helper}) {
    final shown = second ? _showPw2 : _showPw;
    return InputDecoration(
      labelText: label,
      helperText: helper,
      errorText: err,
      prefixIcon: const Icon(Icons.lock_outline),
      suffixIcon: IconButton(
        tooltip: shown ? '隱藏密碼' : '顯示密碼',
        icon: Icon(shown ? Icons.visibility_off_outlined : Icons.visibility_outlined),
        onPressed: () => setState(() => second ? _showPw2 = !_showPw2 : _showPw = !_showPw),
      ),
    );
  }

  /// 公版：服務條款、隱私權政策（收尾清單 #2）
  static final _legalDocs = [
    for (final (t, u) in termsLinks.take(2)) TermsDoc(doc: '', version: '', title: t, url: u),
  ];

  /// 現在的條款版本（ops 0364）；讀不到＝空的（照舊用 App 旁邊那幾頁的網址，登入後再請他同意）
  List<TermsDoc> _current = const [];

  /// 註冊頁勾同意的那幾份：自己開店的多一份「資料處理約定」，建店時就不用再勾一次（測試報告 A-02）
  List<TermsDoc> get _signupDocs {
    if (_current.isEmpty) return _legalDocs;
    return [for (final d in _current) if (_own || d.doc != 'dpa') d];
  }

  Widget _legal(String lead, {bool center = true, List<TermsDoc>? docs}) {
    final style = TextStyle(fontSize: AppType.small, height: 1.6, color: AppColors.muted);
    return Text.rich(
      TextSpan(style: style, children: [TextSpan(text: lead), ...termsLinkSpans(docs ?? _legalDocs, style: style)]),
      key: const Key('login-legal'),
      textAlign: center ? TextAlign.center : TextAlign.start,
    );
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
                  // 在 LINE、IG、FB 裡打開的：先改用手機瀏覽器（老闆 2026-12-08，加到手機桌面）
                  if (!AppConfig.demo) const InAppBrowserNotice(),
                  // 公版：產品名稱「掌櫃」、logo 櫃檯（老闆 2026-12-02 選）；隱城／小城外這一份照舊
                  if (AppConfig.selfSignup) ...[
                    // 淺色時換深色字的那一張（米白字放在米白底上看不到，修改清單 #54）
                    Image.asset(
                        AppColors.p.brightness == Brightness.light
                            ? 'assets/brand/zhangdeng_light.png'
                            : 'assets/logos/zhangdeng.png',
                        height: 120,
                        filterQuality: FilterQuality.medium,
                        semanticLabel: '掌燈'),
                    const SizedBox(height: 10),
                    Text('一個人，也能把店顧好。', textAlign: TextAlign.center,
                        style: TextStyle(fontSize: AppType.body, color: AppColors.muted)),
                    const SizedBox(height: 28),
                    Text(_signUp ? '建立帳號' : '登入', textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w600)),
                  ] else ...[
                    Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                      // 淺色時換古銅色那一張（香檳金細線在米白底上看不到，修改清單 #54）
                      Image.asset(
                          AppColors.p.brightness == Brightness.light
                              ? 'assets/logos/yincheng_light.png'
                              : 'assets/logos/yincheng.png',
                          height: 88,
                          filterQuality: FilterQuality.medium),
                      const SizedBox(width: 28),
                      Image.asset('assets/logos/xcw.png', height: 72, filterQuality: FilterQuality.medium),
                    ]),
                    const SizedBox(height: 18),
                    const Text('隱城 · 小城外', textAlign: TextAlign.center,
                        style: TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w600, letterSpacing: 4)),
                  ],
                  if (!AppConfig.selfSignup || _signUp) ...[
                    const SizedBox(height: 4),
                    Text(
                        AppConfig.demo && !AppConfig.selfSignup
                            ? '示範模式：任意帳密即可登入（帳號含 staff 是正職、manager 是店長、part 是兼職，其他是老闆）'
                            : !_signUp
                                ? '以店家提供的帳號登入'
                                : _own ? '下一步為店家取名' : '請輸入老闆提供的邀請碼',
                        textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
                  ],
                  if (pendingPunch != null) ...[
                    const SizedBox(height: 12),
                    Text('登入後會自動打卡；QR 碼 30 秒換一次，登入太久會標「待確認」，可回打卡機重掃',
                        textAlign: TextAlign.center, style: TextStyle(color: AppColors.warn)),
                  ],
                  const SizedBox(height: 32),
                  if (_signUp && AppConfig.selfSignup) ...[
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(
                            value: true,
                            label: FittedBox(fit: BoxFit.scaleDown, child: Text('我要開店', maxLines: 1)),
                            icon: Icon(Icons.storefront_outlined)),
                        ButtonSegment(
                            value: false,
                            label: FittedBox(fit: BoxFit.scaleDown, child: Text('我有邀請碼', maxLines: 1)),
                            icon: Icon(Icons.key_outlined)),
                      ],
                      selected: {_own},
                      showSelectedIcon: false,
                      // 沒選到的那一邊字放淡，選到的才是重點
                      style: ButtonStyle(
                        minimumSize: const WidgetStatePropertyAll(Size.fromHeight(48)),
                        foregroundColor: WidgetStateProperty.resolveWith(
                            (st) => st.contains(WidgetState.selected) ? AppColors.primary : AppColors.muted),
                      ),
                      onSelectionChanged: _busy
                          ? null
                          : (s) => setState(() {
                                _own = s.first;
                                _resetForm(); // 收尾清單 #5：前一頁的紅字、密碼不要帶過來
                                // 自己開店：不要登入後又問要不要用連結的邀請碼加入
                                if (_own) consumeInviteLinkCode();
                              }),
                    ),
                    if (_own) ...[
                      const SizedBox(height: 10),
                      Text(signupOfferText,
                          key: const Key('signup-offer'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
                    ],
                    const SizedBox(height: 16),
                  ],
                  TextField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    onChanged: (_) {
                      if (_emailErr != null || _formErr != null || _unconfirmed != null) {
                        setState(() => _emailErr = _formErr = _unconfirmed = null);
                      }
                    },
                    decoration: InputDecoration(labelText: 'Email', prefixIcon: const Icon(Icons.mail_outline), errorText: _emailErr),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    obscureText: !_showPw,
                    autofillHints: [_signUp ? AutofillHints.newPassword : AutofillHints.password],
                    onChanged: (_) {
                      if (_pwErr != null || _formErr != null) setState(() => _pwErr = _formErr = null);
                    },
                    onSubmitted: (_) => _signUp ? null : _submit(),
                    // 收尾清單 #6：320 寬時標籤被截斷，「至少 8 個字」移到欄位下面
                    decoration: _pwDeco(_signUp ? '設定密碼' : '密碼', _pwErr, helper: _signUp ? '至少 8 個字' : null),
                  ),
                  // 忘記密碼：公版才有（兩家店由老闆幫員工重設，ops 0172）
                  if (!_signUp && AppConfig.selfSignup)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(onPressed: _busy ? null : _forgot, child: const Text('忘記密碼？')),
                    ),
                  if (_signUp) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _password2,
                      obscureText: !_showPw2,
                      autofillHints: const [AutofillHints.newPassword],
                      onChanged: (_) {
                        if (_pw2Err != null) setState(() => _pw2Err = null);
                      },
                      decoration: _pwDeco('再輸入一次密碼', _pw2Err, second: true),
                    ),
                    if (!_own) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _code,
                        textCapitalization: TextCapitalization.characters,
                        onChanged: (_) {
                          if (_codeErr != null) setState(() => _codeErr = null);
                        },
                        decoration: InputDecoration(
                            labelText: '邀請碼',
                            hintText: 'XXXXX-XXXXX',
                            prefixIcon: const Icon(Icons.key_outlined),
                            errorText: _codeErr,
                            // 從邀請連結打開：碼已經填好；已經有帳號的人回到登入，登入後主畫面會問要不要加入
                            helperText: _fromLink ? '已帶入邀請碼。已有帳號可回到登入，登入後再確認加入。' : null,
                            helperMaxLines: 3),
                      ),
                    ],
                  ],
                  if (_formErr != null) ...[
                    const SizedBox(height: 16),
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.error_outline, size: 18, color: AppColors.bad),
                      const SizedBox(width: 8),
                      Expanded(child: Text(_formErr!, style: TextStyle(color: AppColors.bad, height: 1.4))),
                    ]),
                  ],
                  if (_unconfirmed != null && !_signUp) ...[
                    const SizedBox(height: 12),
                    ResendSignupMail(key: ValueKey('resend-$_unconfirmed'), email: _unconfirmed!),
                  ],
                  if (_signUp && AppConfig.selfSignup) ...[
                    const SizedBox(height: 12),
                    Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                      Checkbox(
                        key: const Key('signup-agree'),
                        value: _agree,
                        onChanged: _busy
                            ? null
                            : (v) => setState(() {
                                  _agree = v ?? false;
                                  if (_agree) _agreeErr = null;
                                }),
                      ),
                      Expanded(child: _legal('我已閱讀並同意', center: false, docs: _signupDocs)),
                    ]),
                    if (_agreeErr != null)
                      Padding(
                        padding: const EdgeInsets.only(left: 12),
                        child: Text(_agreeErr!,
                            key: const Key('signup-agree-err'), style: TextStyle(color: AppColors.bad, fontSize: AppType.small)),
                      ),
                  ],
                  SizedBox(height: !_signUp && AppConfig.selfSignup ? 12 : (_signUp && AppConfig.selfSignup ? 16 : 24)),
                  FilledButton(
                    onPressed: _busy ? null : (_signUp ? _submitSignUp : _submit),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    child: _busy
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(_signUp ? (_own ? '建立帳號' : '建立帳號並加入') : '登入', style: const TextStyle(fontSize: AppType.title)),
                  ),

                  // 公版的登入頁直接放「我要開店」「我有邀請碼」（第四批驗收 2026-12-03：要先點「第一次使用」才看得到）
                  if (AppConfig.selfSignup && !_signUp) ...[
                    const SizedBox(height: 20),
                    Row(children: [
                      Expanded(child: Divider(color: AppColors.line)),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text('第一次使用', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                      ),
                      Expanded(child: Divider(color: AppColors.line)),
                    ]),
                    const SizedBox(height: 14),
                    Row(children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : () => _startSignUp(own: true),
                          style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(48), padding: const EdgeInsets.symmetric(horizontal: 10)),
                          icon: const Icon(Icons.storefront_outlined),
                          // 收尾清單 #6：320 寬不要折成兩行
                          label: const FittedBox(fit: BoxFit.scaleDown, child: Text('我要開店', maxLines: 1)),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : () => _startSignUp(own: false),
                          style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(48), padding: const EdgeInsets.symmetric(horizontal: 10)),
                          icon: const Icon(Icons.key_outlined),
                          label: const FittedBox(fit: BoxFit.scaleDown, child: Text('我有邀請碼', maxLines: 1)),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 6),
                    // 店裡的平板（ops 0290、0384）：老闆手機上產生配對碼，平板在這裡輸入，不用 Email
                    TextButton.icon(
                      key: const Key('login-kiosk-pair'),
                      onPressed: _busy ? null : () => _openPair(),
                      icon: const Icon(Icons.tablet_mac_outlined, size: 18),
                      label: const Text('這是店裡的平板'),
                    ),
                    const SizedBox(height: 4),
                    Text(signupOfferText,
                        key: const Key('login-offer'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
                    const SizedBox(height: 20),
                    _legal('使用前請先看'),
                  ] else if (!AppConfig.demo || AppConfig.selfSignup) ...[
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () {
                              setState(() {
                                _signUp = !_signUp;
                                _resetForm();
                              });
                              _signUp ? _rememberSignUp() : _forgetSignUp();
                            },
                      child: Text(_signUp ? '已經有帳號？回到登入' : '第一次使用？用邀請碼建立帳號'),
                    ),
                  ],
                ]),
              ),
            ),
          ),
        ),
      );
}
