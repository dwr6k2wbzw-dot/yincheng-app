import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/home_icon_settings.dart';
import '../screens/home_icon_screen.dart';
import '../services/home_icon.dart';
import '../services/install_app.dart';
import '../theme.dart';
import 'common.dart';
import 'content_width_limit.dart';
import 'copy_button.dart';

export '../services/install_app.dart' show InstallWay, installEntryShown, installWay;

/// 加到手機桌面（老闆 2026-12-08，兩家店和公版都有）：Android 按一下跳安裝框；iPhone 教步驟；
/// LINE、IG、FB 裡打開的先改用手機的瀏覽器。每台裝置一打開自動跳一次，之後在選單裡找得到。
const installHintSeenKey = 'install_hint_seen';

bool _tried = false;

/// 一打開自動跳一次（每台裝置一次）：等畫面穩定 4 秒，上面有別的畫面（說明、開店設定…）就這次不跳
void maybeShowInstallHint(BuildContext context) {
  if (_tried || AppConfig.demo) return;
  _tried = true;
  // 電腦、已經在桌面上（本機測試也是）：不用等
  if (!installEntryShown(installWay()) || MediaQuery.sizeOf(context).width >= desktopMinWidth) return;
  Future<void>.delayed(const Duration(seconds: 4), () async {
    if (!context.mounted) return;
    final way = installWay(); // 等的時間裡安卓可能剛拿到安裝提示
    final wide = MediaQuery.sizeOf(context).width >= desktopMinWidth;
    final prefs = await SharedPreferences.getInstance();
    final seen = prefs.getBool(installHintSeenKey) ?? false;
    final auto = installHintAuto(way: way, seen: seen, demo: AppConfig.demo, wide: wide);
    if (!auto) return;
    if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
    await prefs.setBool(installHintSeenKey, true);
    if (context.mounted) {
      await showInstallSheet(context, way: way);
    }
  });
}

/// 打開「加到手機桌面」（[way] 測試用；平常照這台手機判斷）
Future<void> showInstallSheet(BuildContext context, {InstallWay? way}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => InstallSheet(way: way ?? installWay()),
    );

class InstallSheet extends StatefulWidget {
  const InstallSheet({super.key, required this.way});
  final InstallWay way;

  @override
  State<InstallSheet> createState() => _InstallSheetState();
}

class _InstallSheetState extends State<InstallSheet> {
  bool _busy = false;
  late InstallWay _way = widget.way;

  (String, String)? _store;
  IconResult? _icon;
  int _request = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!AppConfig.selfSignup || _way == InstallWay.installed) return;
    final state = context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier;
    final m = state?.current;
    final key = m == null ? null : (m.storeId, m.storeName);
    if (key == _store) return;
    _store = key;
    _icon = null;
    _request++;
    if (state != null && m != null) _refresh(state);
  }

  Future<void> _refresh(AppState state) async {
    final id = ++_request;
    final result = await syncHomeIcon(state.repo, state.current, force: true);
    if (mounted && id == _request) {
      setState(() {
        _icon = result;
        if (_way == InstallWay.prompt || _way == InstallWay.android) {
          _way = installWay() == InstallWay.prompt ? InstallWay.prompt : InstallWay.android;
        }
      });
    }
  }

  Future<void> _install() async {
    setState(() => _busy = true);
    final ok = await installPrompt();
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
      showMessage(context, '裝好了，之後從手機桌面的圖示打開');
      return;
    }
    // 按了「取消」：瀏覽器不一定會再給一次安裝框，改教從選單加
    setState(() {
      _busy = false;
      final now = installWay();
      if (now != InstallWay.prompt) _way = now == InstallWay.desktop ? InstallWay.android : now;
    });
  }

  Widget _steps(List<String> steps) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < steps.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                margin: const EdgeInsets.only(right: 10, top: 1),
                decoration: BoxDecoration(
                    color: AppColors.primary, shape: BoxShape.circle),
                child: Text('${i + 1}',
                    style: TextStyle(
                        color: AppColors.onPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w700)),
              ),
              Expanded(
                  child: Text(steps[i], style: const TextStyle(height: 1.5))),
            ]),
          ),
      ]);

  @override
  Widget build(BuildContext context) {
    final w = _way;
    final url = installPageUrl(Uri.base);
    final muted = TextStyle(color: AppColors.muted, height: 1.5);
    final ios = w == InstallWay.ios || w == InstallWay.iosOther;
    final state = context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier;
    final m = state?.current;
    final waiting = _store != null && _icon == null;
    final ready = !waiting && _icon?.failed != true;
    final body = <Widget>[
      switch (w) {
        InstallWay.installed => Text('已經在手機桌面上了，之後從桌面的圖示打開就好。', style: muted),
        InstallWay.line =>
          Text('在 LINE 裡打開的頁面沒辦法加到桌面，先改用手機的瀏覽器打開，再加到桌面。', style: muted),
        InstallWay.inApp =>
          Text('在 IG、FB 這類 App 裡打開的頁面沒辦法加到桌面，要先用手機的瀏覽器打開。', style: muted),
        InstallWay.desktop => Text('用手機打開這個網址，就能加到手機桌面。', style: muted),
        _ => Text('像一般 App 一樣從桌面點開，全螢幕、不用再找網址。', style: muted),
      },
      if (waiting) ...[
        const SizedBox(height: 12),
        const LinearProgressIndicator(),
        const Text('正在讀取店名和桌面圖示…'),
      ] else if (_store != null && state != null && m != null && _icon != null) ...[
        const SizedBox(height: 8),
        if (_icon!.image != null)
          Align(alignment: Alignment.centerLeft, child: ClipRRect(borderRadius: BorderRadius.circular(14),
            child: Image.memory(_icon!.image!, width: 64, height: 64))),
        Text(homeIconNote(m.storeName, saas: true, hasLogo: _icon!.image != null, failed: _icon!.failed) ?? '',
            key: const Key('install-home-icon-note'), style: muted.copyWith(fontSize: 13)),
        if (_icon!.failed) TextButton(onPressed: () {
          setState(() => _icon = null);
          _refresh(state);
        }, child: const Text('重新讀取')),
        if (mayEditHomeIcon(m)) TextButton(
          onPressed: () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => HomeIconScreen(membership: m)));
            if (!mounted || state.current == null) return;
            setState(() => _icon = null);
            _refresh(state);
          },
          child: const Text('設定桌面圖示'),
        ),
      ],
      const SizedBox(height: 16),
      if (ready && w == InstallWay.prompt)
        FilledButton.icon(
          key: const Key('install-now'),
          onPressed: _busy ? null : _install,
          icon: const Icon(Icons.add_to_home_screen),
          label: const Text('安裝到手機桌面'),
        ),
      if (ready && installSteps(w).isNotEmpty) _steps(installSteps(w)),
      if (ready && ios)
        Text('從桌面打開的第一次要再登入一次（iPhone 的規定），之後就會記得。',
            style: muted.copyWith(fontSize: 13)),
      if (w == InstallWay.line) ...[
        FilledButton.icon(
          key: const Key('install-open-browser'),
          onPressed: openInPhoneBrowser,
          icon: const Icon(Icons.open_in_browser),
          label: const Text('改用手機瀏覽器打開'),
        ),
        const SizedBox(height: 8),
        Text('沒反應的話：複製網址，貼到 Safari 或 Chrome 打開。',
            style: muted.copyWith(fontSize: 13)),
      ],
      if (w == InstallWay.line ||
          w == InstallWay.inApp ||
          w == InstallWay.desktop) ...[
        const SizedBox(height: 4),
        Align(
            alignment: Alignment.centerLeft,
            child: CopyButton(
                key: const Key('install-copy'), text: url, label: '複製網址')),
      ],
    ];
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('加到手機桌面', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              ...body,
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                    key: const Key('install-close'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('不用了')),
              ),
            ]),
      ),
    );
  }
}

/// 登入頁最上面：在 LINE、IG、FB 裡打開的，先改用手機瀏覽器再登入（不然登入完要加到桌面又得重登一次）
class InAppBrowserNotice extends StatelessWidget {
  const InAppBrowserNotice({super.key, this.way});

  /// 測試用；平常照這台手機判斷
  final InstallWay? way;

  @override
  Widget build(BuildContext context) {
    final w = way ?? installWay();
    if (w != InstallWay.line && w != InstallWay.inApp) return const SizedBox.shrink();
    return Container(
      key: const Key('inapp-notice'),
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.warn),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(w == InstallWay.line ? '你在 LINE 裡打開這個網頁' : '你在 App 裡的瀏覽器打開這個網頁',
            style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Text('建議先改用 Safari 或 Chrome 打開再登入，之後才能加到手機桌面、像一般 App 一樣用。',
            style: TextStyle(color: AppColors.muted, height: 1.5)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (w == InstallWay.line)
            const FilledButton(
                key: Key('inapp-open-browser'), onPressed: openInPhoneBrowser, child: Text('改用手機瀏覽器打開')),
          CopyButton(key: const Key('inapp-copy'), text: installPageUrl(Uri.base), label: '複製網址'),
        ]),
      ]),
    );
  }
}
