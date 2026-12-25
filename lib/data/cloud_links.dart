// 信箱與雲端（ops 0225，老闆 2026-12-08）：連結 Google（Gmail 只讀＋雲端硬碟）、Dropbox，每天把帳務 Excel 備份到店家的雲端。
// 只有老闆（入口只給老闆、資料庫也擋）。純資料與文字，方便測試。

import 'package:yincheng_ops/zg_now.dart';
import '../config.dart';

/// 選單和頁面標題：公版（ops 0293，收費前第 4 批）叫「雲端備份」、Google 只連雲端硬碟；兩家店照舊
String get cloudMenuTitle => AppConfig.selfSignup ? '雲端備份' : '信箱與雲端';

const gmailScope = 'https://www.googleapis.com/auth/gmail.readonly';
const driveScope = 'https://www.googleapis.com/auth/drive.file';

class CloudLink {
  const CloudLink({
    required this.provider,
    this.email,
    this.scopes = const [],
    this.linkedAt,
    this.lastBackupAt,
    this.lastBackupFile,
    this.lastError,
    this.failStreak = 0,
    this.backupRequestedAt,
  });

  /// 'google'、'dropbox'
  final String provider;
  final String? email;
  final List<String> scopes;
  final DateTime? linkedAt;
  final DateTime? lastBackupAt;
  final String? lastBackupFile;
  final String? lastError;
  final int failStreak;
  final DateTime? backupRequestedAt;

  /// 能放檔案（Google 要有雲端硬碟權限）
  bool get canStore => provider == 'dropbox' || scopes.contains(driveScope);

  /// 能讀信（只有 Google 有 Gmail）
  bool get canMail => provider == 'google' && scopes.contains(gmailScope);

  static DateTime? _t(Object? v) =>
      v == null ? null : DateTime.tryParse(v.toString())?.toLocal();

  factory CloudLink.fromRow(Map<String, dynamic> r) => CloudLink(
        provider: r['provider'] as String,
        email: r['account_email'] as String?,
        scopes: [
          for (final s in (r['scopes'] as List? ?? const [])) s.toString()
        ],
        linkedAt: _t(r['linked_at']),
        lastBackupAt: _t(r['last_backup_at']),
        lastBackupFile: r['last_backup_file'] as String?,
        lastError: r['last_error'] as String?,
        failStreak: (r['fail_streak'] as num?)?.toInt() ?? 0,
        backupRequestedAt: _t(r['backup_requested_at']),
      );
}

/// 這個環境設好了哪些服務（雲端程式 cloud-link?op=providers 回的；沒部署、連不上＝都還沒開）
class CloudProviders {
  const CloudProviders(
      {this.google = false, this.dropbox = false, this.googleMail = true});
  final bool google;
  final bool dropbox;

  /// Google 連結有沒有要 Gmail（ops 0293：公版只要雲端硬碟＝false；兩家店、舊版雲端程式沒回這個欄位＝true）
  final bool googleMail;
  static const none = CloudProviders();
  factory CloudProviders.fromJson(Object? j) => j is Map
      ? CloudProviders(
          google: j['google'] == true,
          dropbox: j['dropbox'] == true,
          googleMail: j['google_mail'] != false)
      : none;
}

String cloudProviderName(String p) => p == 'google' ? 'Google' : 'Dropbox';

/// 這家店連到哪個雲端放備份
String cloudStoreName(String p) => p == 'google' ? 'Google 雲端硬碟' : 'Dropbox';

/// 連結完 Google／Dropbox 轉回 App 的網址：App 目前的網址（不帶參數）＋這家店的 id
String cloudReturnTo(Uri base, String storeId) =>
    '${base.origin}${base.path}?cs=$storeId';

final _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

/// 從 Google／Dropbox 回來（網址 ?cloud=linked|cancel|error&provider=…&msg=…&cs=店的 id）
class CloudReturn {
  const CloudReturn(
      {required this.result,
      required this.provider,
      required this.storeId,
      this.msg});
  final String result;
  final String provider;
  final String storeId;
  final String? msg;

  /// 回來之後跳的提示
  String get message => switch (result) {
        'linked' => '已經連好 ${cloudProviderName(provider)} 了',
        'cancel' => '沒有連結（你在 ${cloudProviderName(provider)} 按了取消）',
        _ =>
          '連結 ${cloudProviderName(provider)} 沒有成功${msg == null || msg!.isEmpty ? '' : '：$msg'}',
      };

  bool get ok => result == 'linked';
}

CloudReturn? cloudReturnOf(Uri u) {
  final q = u.queryParameters;
  final r = q['cloud'];
  final p = q['provider'];
  final s = q['cs'];
  if (r == null || !const ['linked', 'cancel', 'error'].contains(r))
    return null;
  if (p != 'google' && p != 'dropbox') return null;
  if (s == null || !_uuid.hasMatch(s)) return null;
  return CloudReturn(
      result: r, provider: p!, storeId: s.toLowerCase(), msg: q['msg']);
}

String _hm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// 「最近備份」那一行
String cloudBackupLine(CloudLink l, {DateTime? now}) {
  if (!l.canStore) {
    return l.provider == 'google' ? '沒有給雲端硬碟的權限，不會備份；要備份請重新連結並勾選雲端硬碟' : '不會備份';
  }
  if (l.backupRequestedAt != null) return '正在備份…';
  final t = l.lastBackupAt;
  if (t == null) return '還沒備份過，每天凌晨 4 點自動備份';
  final n = now ?? zgNow();
  final today = DateTime(n.year, n.month, n.day);
  final d = DateTime(t.year, t.month, t.day);
  final day = d == today
      ? '今天'
      : d == today.subtract(const Duration(days: 1))
          ? '昨天'
          : '${t.month} 月 ${t.day} 日';
  return '最近備份：$day ${_hm(t)}${l.lastBackupFile == null ? '' : '（${l.lastBackupFile}）'}';
}
