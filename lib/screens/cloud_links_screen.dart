import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../services/open_external.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 從 Google／Dropbox 連結完回到 App（網址帶 ?cloud=…&cs=店）：主畫面讀到店家清單就打開這一頁、跳提示
CloudReturn? pendingCloudReturn = cloudReturnOf(Uri.base);

/// 信箱與雲端（ops 0225，老闆 2026-12-08）：連結 Google（Gmail 只讀＋雲端硬碟）、Dropbox，
/// 每天凌晨 4 點把帳務 Excel 存一份到店家自己的雲端。只有老闆（入口只給老闆、資料庫也擋）。
/// 公版（ops 0293，收費前第 4 批）叫「雲端備份」、Google 只連雲端硬碟（選單名稱 [cloudMenuTitle]）。
class CloudLinksScreen extends StatefulWidget {
  const CloudLinksScreen({super.key, required this.membership, this.notice});
  final Membership membership;

  /// 剛連結回來的結果（主畫面帶進來，打開就跳提示）
  final CloudReturn? notice;

  @override
  State<CloudLinksScreen> createState() => _CloudLinksScreenState();
}

class _CloudLinksScreenState extends State<CloudLinksScreen> {
  List<CloudLink>? _links;
  CloudProviders _providers = CloudProviders.none;
  Object? _error;
  final _busy = <String>{};

  String get _sid => widget.membership.storeId;
  Repository get _repo => AppScope.of(context).repo;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _load();
      final n = widget.notice;
      if (n != null && mounted)
        showMessage(context, n.message, error: !n.ok && n.result == 'error');
    });
  }

  Future<void> _load() async {
    try {
      final r =
          await Future.wait([_repo.cloudLinks(_sid), _repo.cloudProviders()]);
      if (!mounted) return;
      setState(() {
        _links = r[0] as List<CloudLink>;
        _providers = r[1] as CloudProviders;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  CloudLink? _link(String p) =>
      _links?.where((l) => l.provider == p).firstOrNull;

  Future<void> _run(String key, Future<void> Function() f,
      {String? done}) async {
    if (_busy.contains(key)) return;
    setState(() => _busy.add(key));
    try {
      await f();
      if (done != null && mounted) showMessage(context, done, top: true);
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Future<void> _connect(String provider) => _run('link-$provider', () async {
        final url = await _repo.cloudLinkStartUrl(
            _sid, provider, cloudReturnTo(Uri.base, _sid));
        if (url.isEmpty) {
          // 示範版：不轉去 Google／Dropbox，直接當成連好了
          if (mounted)
            showMessage(context, '已經連好 ${cloudProviderName(provider)} 了（示範）',
                top: true);
          return;
        }
        goTo(url); // 同一個分頁轉去同意畫面，同意完會轉回 App
      });

  Future<void> _unlink(String provider) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('解除連結 ${cloudProviderName(provider)}？'),
        content: Text('解除之後 App ${provider == 'google' && _providers.googleMail ? '讀不到信、' : ''}不會再備份。'
            '已經存在雲端的備份檔不會刪掉。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消')),
          FilledButton(
              key: const Key('cloud-unlink-go'),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('解除連結')),
        ],
      ),
    );
    if (ok != true) return;
    await _run('unlink-$provider', () => _repo.cloudUnlink(_sid, provider),
        done: '已經解除連結');
  }

  @override
  Widget build(BuildContext context) {
    final links = _links;
    return Scaffold(
      appBar: AppBar(title: Text(cloudMenuTitle)),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            Text(
                AppConfig.selfSignup
                    ? '資料除了放在掌櫃，最好在你自己的雲端也留一份。連結之後，每天凌晨 4 點會把帳務整理成一個 Excel 存進去，不用自己記得匯出。'
                    : '連結店裡的雲端，App 每天凌晨 4 點會把帳務整理成一個 Excel 存一份進去。',
                style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.small,
                    height: 1.5)),
            const SizedBox(height: 12),
            if (_error != null)
              ErrorView(message: friendlyError(_error!), onRetry: _load)
            else if (links == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              // 公版：還沒開通的服務整張不顯示（不出現「準備中」按鈕；公版正式上線整理 2026-12-09）；兩家店照舊
              // 公版只連雲端硬碟（ops 0293，收費前第 4 批：Gmail 要 Google 送審，先只做每天備份）
              if (_shows('google', _providers.google))
                _card(
                  provider: 'google',
                  icon: _providers.googleMail ? Icons.mail_outline : Icons.add_to_drive_outlined,
                  title: _providers.googleMail ? 'Google（Gmail＋雲端硬碟）' : 'Google 雲端硬碟',
                  about: _providers.googleMail
                      ? 'Gmail 只讀，不會寄信、改信、刪信；雲端硬碟只碰 App 自己建的備份資料夾，看不到你其他的檔案。接上掌櫃的 AI（右上角 ⋯ →「AI」）也能照老闆的意思讀這個信箱、把信和附件存進文件庫（Gmail 照舊只讀）。'
                      : '每天凌晨把帳務 Excel 存一份到你自己的雲端硬碟「掌櫃備份」資料夾。只碰掌櫃自己建的資料夾，看不到你其他的檔案；不讀你的信。',
                  firstTime: AppConfig.selfSignup
                      ? null
                      : '第一次連結時 Google 會說「這個應用程式未經驗證」，這是店裡自己用的 App，按「進階」→「前往」就可以。',
                  ready: _providers.google,
                ),
              if (_shows('google', _providers.google) &&
                  _shows('dropbox', _providers.dropbox))
                const SizedBox(height: 12),
              if (_shows('dropbox', _providers.dropbox))
                _card(
                  provider: 'dropbox',
                  icon: Icons.cloud_outlined,
                  title: 'Dropbox',
                  about: '只用 App 專屬的資料夾，看不到你 Dropbox 裡其他的檔案。',
                  ready: _providers.dropbox,
                ),
              const SizedBox(height: 16),
              Text(
                  '備份裡有：每日營收、進貨明細、品項、訂位、班表、員工名冊。'
                  '為了安全，員工的身分證字號、銀行帳號不放進備份。備份檔全部留著，要刪請到雲端自己刪。',
                  style: TextStyle(
                      color: AppColors.muted,
                      fontSize: AppType.small,
                      height: 1.5)),
            ],
          ],
        ),
      ),
    );
  }

  /// 公版：服務沒開通、也還沒連過，這張卡不顯示
  bool _shows(String provider, bool ready) =>
      !AppConfig.selfSignup || ready || _link(provider) != null;

  Widget _card({
    required String provider,
    required IconData icon,
    required String title,
    required String about,
    required bool ready,
    String? firstTime,
  }) {
    final l = _link(provider);
    final linking = _busy.contains('link-$provider');
    Widget small(String t, {Color? color}) => Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(t,
              style: TextStyle(
                  color: color ?? AppColors.muted,
                  fontSize: AppType.small,
                  height: 1.45)),
        );
    return SectionCard(
      key: Key('cloud-$provider'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, color: AppColors.primary),
          const SizedBox(width: 10),
          Expanded(
              child: Text(title,
                  style: const TextStyle(fontWeight: FontWeight.w600))),
          if (l != null)
            Text('已連結',
                style:
                    TextStyle(color: AppColors.good, fontSize: AppType.small)),
        ]),
        if (l == null) ...[
          small(about),
          if (firstTime != null && ready) small(firstTime),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              key: Key('cloud-link-$provider'),
              onPressed: ready && !linking ? () => _connect(provider) : null,
              child: Text(!ready
                  ? '準備中'
                  : linking
                      ? '正在打開…'
                      : '連結 ${cloudProviderName(provider)}'),
            ),
          ),
        ] else ...[
          small('帳號：${l.email ?? '（沒有讀到 Email）'}', color: AppColors.text),
          if (provider == 'google')
            small(_providers.googleMail || l.canMail
                ? '${l.canMail ? '✓' : '✗'} Gmail 只讀　${l.canStore ? '✓' : '✗'} 雲端硬碟'
                : '${l.canStore ? '✓' : '✗'} 雲端硬碟'),
          small(cloudBackupLine(l)),
          if (l.lastError != null)
            small('上次失敗：${l.lastError}', color: AppColors.bad),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (l.canStore)
              FilledButton.tonal(
                key: Key('cloud-backup-$provider'),
                onPressed: _busy.contains('backup-$provider')
                    ? null
                    : () => _run('backup-$provider',
                        () => _repo.cloudBackupNow(_sid, provider),
                        done: '開始備份，大約一分鐘後到「${cloudStoreName(provider)}」看'),
                child: const Text('立即備份'),
              ),
            OutlinedButton(
              key: Key('cloud-relink-$provider'),
              onPressed: ready && !linking ? () => _connect(provider) : null,
              child: const Text('重新連結'),
            ),
            TextButton(
              key: Key('cloud-unlink-$provider'),
              onPressed: _busy.contains('unlink-$provider')
                  ? null
                  : () => _unlink(provider),
              child: Text('解除連結', style: TextStyle(color: AppColors.bad)),
            ),
          ]),
        ],
      ]),
    );
  }
}
