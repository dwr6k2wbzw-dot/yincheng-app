import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../app_state.dart';
import '../data/auto_update.dart';
import '../data/onboarding.dart';
import '../data/repository.dart';
import '../data/signup.dart';
import '../data/subscription.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/demo_notice.dart';
import '../widgets/terms_consent.dart';
import 'delete_account_screen.dart';
import 'shift_template_picker.dart';
import 'push_settings_screen.dart' show signOutWithCleanup;

/// 自助註冊第二步（公版，ops 0119）：登入了、還沒有任何店 → 幫自己的店取名字。
/// 建好之後自己就是這家店的老闆；功能之後一樣一樣開。
/// ops 0152：同一頁選店的類型，排班先帶入那一類店常見的人力、班別（之後在排班條件裡改）。
class CreateStoreView extends StatefulWidget {
  const CreateStoreView({super.key, required this.onEnterCode});
  final VoidCallback onEnterCode;
  @override
  State<CreateStoreView> createState() => _CreateStoreViewState();
}

class _CreateStoreViewState extends State<CreateStoreView> {
  final _store = TextEditingController();
  // 名字先帶「老闆」，少打一次字（GPT 第四輪 P2-10）；可以改
  final _me = TextEditingController(text: '老闆');
  bool _busy = false;
  // 店型不先幫他選（重測 12/10：預設選中最下面的「其他」（0272 起叫早餐店、小吃店），很多人沒看就建好了，進貨類別、收款方式都帶錯）
  String? _kind;
  String? _storeErr, _meErr, _err, _termsErr, _kindErr;
  final _kindKey = GlobalKey();
  bool _agreed = false; // 條款（ops 0188）：一定要勾
  final _termsKey = GlobalKey();
  // 有錯的那一格在畫面外時捲過去、游標放進去（試用報告 2026-12-02：手機寬度按了「建立我的店」，紅字在上面看不到）
  final _storeKey = GlobalKey(), _meKey = GlobalKey();
  final _storeFocus = FocusNode(), _meFocus = FocusNode();

  void _showField(GlobalKey key, FocusNode focus) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = key.currentContext;
      if (c != null) Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 300), alignment: 0.15);
      focus.requestFocus();
    });
  }

  void _scrollTo(GlobalKey key) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = key.currentContext;
      if (c != null) Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 300), alignment: 0.3);
    });
  }

  /// 只在看不到時才捲（第五份報告 U34：勾選框已經在畫面上還被捲到上面，手指按下去就按錯）
  void _revealIfHidden(GlobalKey key) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final c = key.currentContext;
      if (c == null) return;
      const d = Duration(milliseconds: 300);
      await Scrollable.ensureVisible(c, duration: d, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      if (c.mounted) await Scrollable.ensureVisible(c, duration: d, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    });
  }

  // 自動更新：店名、名字打了一半就先不換新版（老闆 2026-12-08）
  bool _filled() => _store.text.isNotEmpty || (_me.text.isNotEmpty && _me.text != '老闆') || _agreed;

  @override
  void initState() {
    super.initState();
    autoUpdateBlockers.add(_filled);
    // 先帶的「老闆」點進去整個選起來，打自己的名字就蓋掉（第三份報告 2026-12-30：打阿明變成「老闆阿明」）
    _meFocus.addListener(() {
      if (!_meFocus.hasFocus || _me.text != '老闆') return;
      Future.delayed(const Duration(milliseconds: 30), () {
        if (mounted && _meFocus.hasFocus && _me.text == '老闆') _me.selection = const TextSelection(baseOffset: 0, extentOffset: 2);
      });
    });
    maybeShowDemoWelcome(context, fresh: true); // 公版示範版：一進來就講明（自己開的店從空白開始）
  }

  @override
  void dispose() {
    autoUpdateBlockers.remove(_filled);
    _store.dispose();
    _me.dispose();
    _storeFocus.dispose();
    _meFocus.dispose();
    super.dispose();
  }

  Future<void> _confirmSignOut(AppState state) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('要登出嗎？'),
        content: Text(_store.text.trim().isEmpty && (_me.text.trim().isEmpty || _me.text.trim() == '老闆')
            ? '登出後要重新輸入 Email 和密碼才能回來。'
            : '剛填的店名、名字還沒存，登出後要重新填。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('登出')),
          FilledButton(onPressed: () => Navigator.pop(c, false), child: const Text('留在這裡')),
        ],
      ),
    );
    if (ok == true) await signOutWithCleanup(state.repo);
  }

  /// 註冊時就勾過、也記好了：建店不用再勾一次（測試報告 A-02）。條款剛改版、沒記成的還有沒同意的，照舊要勾
  bool _agreedAtSignup(AppState state) => state.termsPending.isEmpty && state.repo.signupTerms.isNotEmpty;

  Future<void> _submit() async {
    final se = signupNameError(_store.text, '店名');
    final me = signupNameError(_me.text, '你的名字');
    setState(() {
      _storeErr = se;
      _meErr = me;
      _err = null;
    });
    if (se != null || me != null) {
      se != null ? _showField(_storeKey, _storeFocus) : _showField(_meKey, _meFocus);
      return;
    }
    if (_kind == null) {
      setState(() => _kindErr = '請選一種店型；都不像就選最接近的，之後可以再調整。');
      _scrollTo(_kindKey);
      return;
    }
    if (!_agreed && !_agreedAtSignup(AppScope.of(context))) {
      setState(() => _termsErr = '請先勾選上面的「我已閱讀並同意」。');
      _revealIfHidden(_termsKey);
      return;
    }
    final state = AppScope.of(context);
    setState(() => _busy = true);
    try {
      // 先記下同意：只送他畫面上看到的那幾份。問的這段時間條款剛好改版 → 換成新的、請他重新勾（Codex P2）。
      // 環境沒設定條款版本時兩邊都是空的，直接建店
      final shown = state.termsPending;
      final latest = await state.repo.termsPending();
      String key(List<TermsDoc> l) => [for (final d in l) '${d.doc}@${d.version}'].join(',');
      if (key(shown) != key(latest)) {
        await state.loadTerms();
        if (!mounted) return;
        setState(() {
          _agreed = false;
          _termsErr = '條款剛更新，請再看一次並重新勾選。';
        });
        _scrollTo(_termsKey);
        return;
      }
      if (shown.isNotEmpty) await state.acceptTerms(shown);
      final id = await state.repo.signupCreateStore(_store.text.trim(), _me.text.trim(), kind: _kind!);
      // 開店設定照店型帶入訂位時段（ops 0185 起資料庫也記；這支手機另外記一份，資料庫還沒更新時用）
      try {
        (await SharedPreferences.getInstance()).setString(storeKindPrefKey(id), _kind!);
      } catch (_) {}
      await state.loadMemberships();
    } catch (e) {
      final raw = e.toString();
      final msg = friendlyError(e);
      if (!mounted) return;
      setState(() {
        // 店名的問題標在店名那一格，其他的放在按鈕上面
        if (raw.contains('SIGNUP_TAKEN')) {
          _storeErr = msg;
          _showField(_storeKey, _storeFocus);
        } else if (raw.contains('TERMS_') || raw.contains('SIGNUP_TERMS')) {
          // 條款剛好改版：請他重新勾一次（重新勾時用最新版本）
          _agreed = false;
          _termsErr = msg;
          _scrollTo(_termsKey);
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
    final state = AppScope.of(context);
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Icon(Icons.storefront_outlined, color: AppColors.primary, size: 44),
              const SizedBox(height: 16),
              const Text('幫你的店取個名字', textAlign: TextAlign.center,
                  style: TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text('建好之後你就是這家店的老闆，可以再邀同事進來。', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 28),
              TextField(
                key: _storeKey,
                focusNode: _storeFocus,
                controller: _store,
                autofocus: true,
                enabled: !_busy,
                maxLength: 40,
                textInputAction: TextInputAction.next,
                // 字數上限要看得到（試用報告 2026-12-02）：右下角顯示「幾／40」
                onChanged: (_) => setState(() => _storeErr = null),
                decoration: InputDecoration(
                    labelText: '店名', hintText: '例如：巷口小店', helperText: '最多 40 個字',
                    prefixIcon: const Icon(Icons.storefront_outlined), errorText: _storeErr, errorMaxLines: 3),
              ),
              const SizedBox(height: 12),
              TextField(
                key: _meKey,
                focusNode: _meFocus,
                controller: _me,
                enabled: !_busy,
                maxLength: 40,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _busy ? null : _submit(),
                onChanged: (_) => _meErr == null ? null : setState(() => _meErr = null),
                decoration: InputDecoration(
                    labelText: '你的名字', hintText: '同事會看到的稱呼', counterText: '',
                    prefixIcon: const Icon(Icons.person_outline), errorText: _meErr, errorMaxLines: 3),
              ),
              const SizedBox(height: 28),
              const Text('你的店比較像哪一種？', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
              const SizedBox(height: 4),
              // ops 0185：店型也帶入進貨類別、收款方式、營收分類（試用報告 2026-12-02：咖啡廳拿到酒吧的分類）
              Text('排班、進貨、收款與營收分類依店型預設，可再調整。',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              const SizedBox(height: 12),
              ShiftTemplatePicker(
                  key: _kindKey,
                  selected: _kind ?? '',
                  enabled: !_busy,
                  onChanged: (k) => setState(() {
                        _kind = k;
                        _kindErr = null;
                      })),
              if (_kindErr != null) FieldNote(_kindErr!),
              // ops 0273：早餐店、小吃店開店凌晨 3 點換日；開到更晚的宵夜店要自己改（老闆 2026-12-16）
              if (_kind == 'other') ...[
                const SizedBox(height: 8),
                Text('預設凌晨 3 點換日，之前算前一天。可在「店家資料」調整。',
                    key: const Key('kind-cutoff-note'),
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ],
              const SizedBox(height: 20),
              if (_agreedAtSignup(state))
                Text('條款在註冊時同意過了。試用 60 天免費，不用先綁信用卡。',
                    key: const Key('create-store-agreed'),
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.55))
              else TermsConsentRow(
                key: _termsKey,
                checked: _agreed,
                enabled: !_busy,
                docs: state.termsPending,
                // 錯誤寫在「建立我的店」下面，勾選框不會被推動（第五份報告 U34）
                onChanged: (v) => setState(() {
                  _agreed = v;
                  _termsErr = null;
                }),
              ),
              if (_err != null) ...[
                const SizedBox(height: 16),
                Semantics(
                  liveRegion: true,
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.error_outline, color: AppColors.bad, size: 20),
                    const SizedBox(width: 8),
                    Expanded(child: Text(_err!, style: TextStyle(color: AppColors.bad))),
                  ]),
                ),
              ],
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _busy ? null : _submit,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                child: _busy
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('建立我的店', style: TextStyle(fontSize: AppType.title)),
              ),
              if (_termsErr != null) FieldNote(_termsErr!),
              // 示範版不用帳號：邀請碼、登出、刪除帳號都不放（掌櫃全 10 情境重測 P2 #6-1：看了會以為要先處理帳號）
              if (!AppConfig.demo) ...[
                const SizedBox(height: 20),
                TextButton(
                  onPressed: _busy ? null : widget.onEnterCode,
                  style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  child: const Text('我是員工，老闆有給我邀請碼'),
                ),
                // 登出放在最下面、先問一次（試用報告 2026-12-02：緊貼「建立我的店」，誤按就登出了）
                const SizedBox(height: 28),
                TextButton(
                  onPressed: _busy ? null : () => _confirmSignOut(state),
                  style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48), foregroundColor: AppColors.muted),
                  child: const Text('登出'),
                ),
                // 還沒有店的人也要刪得了帳號（ops 0190，#13；例如員工離職後被移出所有的店）
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DeleteAccountScreen())),
                  style: TextButton.styleFrom(minimumSize: const Size.fromHeight(44), foregroundColor: AppColors.muted),
                  child: const Text('刪除帳號'),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}
