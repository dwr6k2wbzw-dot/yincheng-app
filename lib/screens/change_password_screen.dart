import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/auto_update.dart';
import '../data/password_rules.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'push_settings_screen.dart' show signOutWithCleanup;

/// 設定／修改自己的登入密碼（ops 0172，老闆 2026-11-29）
/// - forced：老闆幫他重設過密碼，用臨時密碼登入後一定要先設新的（不能返回，只能登出）
///   recovery：從「忘記密碼」信裡的連結回來（公版），一樣要先設新密碼
/// - 一般：選單「修改登入密碼」
class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key, this.forced = false, this.recovery = false, this.onDone});
  final bool forced;
  final bool recovery;

  /// forced 時設好了要通知外面（重新決定顯示哪個畫面）
  final VoidCallback? onDone;
  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _p1 = TextEditingController();
  final _p2 = TextEditingController();
  bool _show = false;
  bool _saving = false;
  String? _error;
  // 自動更新：新密碼打了一半就先不換新版（老闆 2026-12-08）
  bool _filled() => _p1.text.isNotEmpty || _p2.text.isNotEmpty;

  @override
  void initState() {
    super.initState();
    autoUpdateBlockers.add(_filled);
  }

  @override
  void dispose() {
    autoUpdateBlockers.remove(_filled);
    _p1.dispose();
    _p2.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final err = newPasswordError(_p1.text, _p2.text);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    final repo = AppScope.of(context).repo;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await repo.changeMyPassword(_p1.text);
      if (!mounted) return;
      if (widget.forced) {
        widget.onDone?.call();
      } else {
        Navigator.of(context).pop();
        showMessage(context, '已更新登入密碼');
      }
    } on PasswordResetError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(TextEditingController c, String label) => TextField(
        controller: c,
        obscureText: !_show,
        enabled: !_saving,
        autofillHints: const [AutofillHints.newPassword],
        maxLength: 72,
        decoration: InputDecoration(
          labelText: label,
          counterText: '',
          suffixIcon: IconButton(
            tooltip: _show ? '隱藏密碼' : '顯示密碼',
            icon: Icon(_show
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined),
            onPressed: () => setState(() => _show = !_show),
          ),
        ),
        onSubmitted: (_) => _save(),
      );

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.of(context).repo;
    return PopScope(
      canPop: !widget.forced && !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.forced ? '設定新密碼' : '修改登入密碼'),
          automaticallyImplyLeading: !widget.forced,
          actions: [
            if (widget.forced)
              TextButton(
                  onPressed: _saving ? null : () => signOutWithCleanup(repo),
                  child: const Text('登出')),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: AutofillGroup(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.forced) ...[
                          Icon(Icons.lock_reset_outlined,
                              color: AppColors.primary, size: 44),
                          const SizedBox(height: 16),
                          Text(widget.recovery ? '設定新的登入密碼' : '老闆幫你重設了密碼',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: AppType.heading,
                                  fontWeight: FontWeight.w600)),
                          const SizedBox(height: 6),
                          Text(
                              widget.recovery
                                  ? '設好之後，下次就用新密碼登入。'
                                  : '請先設一組只有你自己知道的新密碼，之後都用新密碼登入。',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: AppColors.muted)),
                          const SizedBox(height: 24),
                        ] else if (repo.currentUserEmail != null) ...[
                          Text('登入帳號：${repo.currentUserEmail}',
                              style: TextStyle(color: AppColors.muted)),
                          const SizedBox(height: 16),
                        ],
                        _field(_p1, '新密碼'),
                        const SizedBox(height: 12),
                        _field(_p2, '再輸入一次'),
                        const SizedBox(height: 8),
                        Text('至少 8 碼。',
                            style: TextStyle(
                                color: AppColors.muted,
                                fontSize: AppType.small)),
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Text(_error!, style: TextStyle(color: AppColors.bad)),
                        ],
                        const SizedBox(height: 20),
                        FilledButton(
                          onPressed: _saving ? null : _save,
                          child: _saving
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2))
                              : const Text('儲存新密碼'),
                        ),
                      ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
