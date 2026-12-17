import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../theme.dart';
import 'create_store_screen.dart';
import 'delete_account_screen.dart';
import 'push_settings_screen.dart' show signOutWithCleanup;

/// 公版：登入了、還沒有任何店（必修 #4，2026-12-17）。
/// 建立帳號時選「我要開店」的人直接到取店名（跟以前一樣）；其他人（選「我有邀請碼」但碼沒用成、
/// 換了手機、或以前的帳號）先問要「加入店家」還是「建立新的店」，員工才不會一路被帶去開新店。
class NoStoreView extends StatefulWidget {
  const NoStoreView({super.key, required this.onEnterCode});

  /// 「加入店家（輸入邀請碼）」：主畫面的輸入邀請碼視窗
  final VoidCallback onEnterCode;

  @override
  State<NoStoreView> createState() => _NoStoreViewState();
}

class _NoStoreViewState extends State<NoStoreView> {
  bool _create = false;

  Future<void> _signOut(AppState state) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('要登出嗎？'),
        content: const Text('登出後要重新輸入 Email 和密碼才能回來。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('登出')),
          FilledButton(onPressed: () => Navigator.pop(c, false), child: const Text('留在這裡')),
        ],
      ),
    );
    if (ok == true) await signOutWithCleanup(state.repo);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final own = state.repo.signupIntent.own;
    if (own == true) return Scaffold(body: CreateStoreView(onEnterCode: widget.onEnterCode));
    if (_create) {
      return Scaffold(
        appBar: AppBar(
          leading: BackButton(key: const Key('no-store-back'), onPressed: () => setState(() => _create = false)),
          title: const Text('建立新的店'),
        ),
        body: CreateStoreView(onEnterCode: widget.onEnterCode),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Icon(Icons.storefront_outlined, color: AppColors.muted, size: 56),
              const SizedBox(height: 16),
              const Text('這個帳號還沒有加入任何店家',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Text('員工請輸入老闆給的邀請碼；要自己開店的，按「建立新的店」。',
                  textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, height: 1.5)),
              const SizedBox(height: 28),
              FilledButton.icon(
                key: const Key('no-store-join'),
                onPressed: widget.onEnterCode,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                icon: const Icon(Icons.key_outlined),
                label: const Text('加入店家（輸入邀請碼）'),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const Key('no-store-create'),
                onPressed: () => setState(() => _create = true),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                icon: const Icon(Icons.add_business_outlined),
                label: const Text('建立新的店'),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: state.loadMemberships,
                style: TextButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                child: const Text('已經加入了？重新整理'),
              ),
              // 示範版不用帳號：登出、刪除帳號不放
              if (!AppConfig.demo) ...[
                const SizedBox(height: 20),
                TextButton(
                  onPressed: () => _signOut(state),
                  style: TextButton.styleFrom(minimumSize: const Size.fromHeight(44), foregroundColor: AppColors.muted),
                  child: const Text('登出'),
                ),
                TextButton(
                  onPressed: () =>
                      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DeleteAccountScreen())),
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
