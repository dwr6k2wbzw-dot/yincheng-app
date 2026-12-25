import 'package:yincheng_ops/zg_now.dart';
import '../config.dart';

/// 打卡平板配對碼（ops 0290，掌櫃「收費前該做」第 3 批；只在公版）。
/// 老闆手機按「把一台平板設成打卡機」→ 8 碼配對碼＋QR（10 分鐘、只能用一次）；
/// 平板打開「…/?pair=配對碼」或在登入頁輸入 → 雲端程式 kiosk-pair 建一個這家店專用的打卡平板帳號、替平板登入。
/// 不用 Email、不用密碼。配對的平板只能打卡（資料庫擋其他資料）。
/// 解除：老闆在「打卡機」解除那台，或在平板上按「退出打卡模式」輸入老闆設的 4 位數退出密碼；平板自動登出。

/// 配對碼的字（拿掉容易看錯的 0/O/1/I/L）
const kioskPairAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

/// 整理成 XXXX-XXXX（大寫、去掉空白和符號）；不是 8 個配對碼的字就不算
String? normalizePairCode(String? raw) {
  final s = (raw ?? '').replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
  if (s.length != 8 || s.split('').any((c) => !kioskPairAlphabet.contains(c))) return null;
  return '${s.substring(0, 4)}-${s.substring(4)}';
}

/// 平板要打開的網址：這份 App 的網址＋?pair=
String pairLinkFor(String code, Uri base) => '${base.origin}${base.path}?pair=$code';

/// 這次打開 App 的網址帶的配對碼（只有公版）；用掉或不要了就清掉
String? _linkCode = AppConfig.selfSignup ? normalizePairCode(Uri.base.queryParameters['pair']) : null;
String? get pairLinkCode => _linkCode;
void consumePairLinkCode() => _linkCode = null;

/// 老闆產生的一組配對碼
class KioskPairCode {
  const KioskPairCode({required this.pairingId, required this.code, required this.expiresAt});
  final String pairingId;
  final String code;
  final DateTime expiresAt;

  factory KioskPairCode.fromRow(Map<String, dynamic> r) => KioskPairCode(
        pairingId: '${r['pairing_id']}',
        code: '${r['code']}',
        expiresAt: DateTime.tryParse('${r['expires_at']}') ?? zgNow().add(const Duration(minutes: 10)),
      );
}

/// 平板問自己：是不是配對出來的打卡平板、還能不能用（老闆解除了 → 自動登出）
class KioskPairMe {
  const KioskPairMe({required this.paired, required this.active});
  final bool paired;
  final bool active;
  static const none = KioskPairMe(paired: false, active: false);

  factory KioskPairMe.fromJson(Object? j) => j is Map
      ? KioskPairMe(paired: j['paired'] == true, active: j['active'] == true)
      : none;

  /// 配對的平板已經被老闆解除：要登出
  bool get unbound => paired && !active;
}

/// 平板按「退出打卡模式」輸入退出密碼的結果（ops 0290 kiosk_pair_exit）
class KioskExitResult {
  const KioskExitResult({required this.result, this.remaining, this.lockedUntil, this.message});
  final String result; // ok／wrong／locked／no_pin
  final int? remaining;
  final DateTime? lockedUntil;
  final String? message;
  bool get ok => result == 'ok';

  factory KioskExitResult.fromRow(Map<String, dynamic> r) => KioskExitResult(
        result: '${r['result']}',
        remaining: (r['remaining'] as num?)?.toInt(),
        lockedUntil: r['locked_until'] == null ? null : DateTime.tryParse('${r['locked_until']}'),
        message: r['message'] as String?,
      );
}

/// 退出密碼：4 位數、不能四個一樣或連號（跟資料庫同一條規則）；可以用回 null，不行回原因
String? exitPinProblem(String pin) {
  if (!RegExp(r'^[0-9]{4}$').hasMatch(pin)) return '退出密碼要 4 位數字';
  if (pin == pin[0] * 4 || '0123456789'.contains(pin) || '9876543210'.contains(pin)) {
    return '這組太好猜了（四個一樣或連號），請換一組';
  }
  return null;
}

/// 平板輸入配對碼失敗：訊息照雲端程式（資料庫）給的原文
class KioskPairError implements Exception {
  const KioskPairError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 平板上的步驟（老闆手機的配對視窗用）
const kioskPairSteps = [
  '在店裡的平板用瀏覽器打開掌燈（或用平板的相機掃這個 QR 碼）。',
  '登入頁按「把這台設成打卡機」，輸入下面的配對碼（掃 QR 碼會自動填好）。',
  '好了之後平板只有打卡鍵盤，不用 Email、不用密碼。要退出打卡模式，在平板右上角按「退出」、輸入你設的退出密碼。',
];
