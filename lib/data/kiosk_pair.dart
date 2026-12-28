import '../config.dart';
import '../services/clock.dart' show toTaipei;

/// 店裡的平板（公用帳號）不用 Email（ops 0290、0384；只在公版）。
/// 老闆手機「設定 → 店裡的平板」按「加一台平板」選用途 → 8 碼配對碼＋QR（10 分鐘、只能用一次）；
/// 平板打開「…/?pair=配對碼」或在登入頁輸入 → 雲端程式 kiosk-pair 建一個這家店專用的平板帳號、替平板登入。
/// 解除：老闆在「店裡的平板」解除那台，或在平板上按「退出」輸入老闆設的 4 位數退出密碼；平板自動登出、馬上讀不到資料。

/// 這台平板做什麼用（老闆 2026-12-28：掌燈也要有一個給店裡平板用的公用帳號，跟兩家店的一樣）
enum TabletUse {
  /// 打卡、訂位（或點單）、庫存、班表、交接：跟兩家店的公用帳號一樣（權限＝兼職，固定、調不大）
  shared,

  /// 只有打卡鍵盤（原本的）：放在客人碰得到的地方
  punch;

  /// 資料庫沒回、看不懂的都當只打卡：不會顯示不該有的分頁
  static TabletUse of(Object? mode) => mode == 'shared' ? shared : punch;

  String get label => this == shared ? '店裡共用' : '只打卡';
}

/// 平板的名字最多幾個字（訂位、交接的紀錄上放得下）
const tabletNameMax = 12;

/// 配對碼的字（拿掉容易看錯的 0/O/1/I/L）
const kioskPairAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

/// 整理成 8 碼（大寫、去掉空白和符號，不帶「-」）；不是 8 個配對碼的字就不算
String? normalizePairCode(String? raw) {
  final s = (raw ?? '').replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
  if (s.length != 8 || s.split('').any((c) => !kioskPairAlphabet.contains(c))) return null;
  return s;
}

/// 平板要打開的網址：這份 App 的網址＋?pair=
String pairLinkFor(String code, Uri base) => '${base.origin}${base.path}?pair=$code';

/// 這次打開 App 的網址帶的配對碼（只有公版）；用掉或不要了就清掉
String? _linkCode = AppConfig.selfSignup ? normalizePairCode(Uri.base.queryParameters['pair']) : null;
String? get pairLinkCode => _linkCode;
void consumePairLinkCode() {
  _linkCode = null;
  _codeAuto = false;
}

/// 「就用這台」：老闆在這台平板上按的——先記著配對碼，登出之後登入頁直接接著配對，不用再輸入
bool _codeAuto = false;
bool get pairCodeAuto => _codeAuto;
void usePairCodeHere(String code) {
  _linkCode = normalizePairCode(code);
  _codeAuto = _linkCode != null;
}

/// 老闆產生的一組配對碼
class KioskPairCode {
  const KioskPairCode({required this.pairingId, required this.code, required this.expiresAt});
  final String pairingId;
  final String code;
  final DateTime expiresAt;

  factory KioskPairCode.fromRow(Map<String, dynamic> r) => KioskPairCode(
        pairingId: '${r['pairing_id']}',
        code: normalizePairCode('${r['code']}') ?? '${r['code']}', // 資料庫給的中間有「-」
        expiresAt: DateTime.tryParse('${r['expires_at']}') ?? DateTime.now().add(const Duration(minutes: 10)),
      );
}

/// 平板問自己：是不是配對出來的平板、還能不能用（老闆解除了 → 自動登出）、做什麼用、叫什麼、店裡有沒有開打卡
class KioskPairMe {
  const KioskPairMe(
      {required this.paired, required this.active, this.use = TabletUse.punch, this.name = '', this.attendance = false});
  final bool paired;
  final bool active;
  final TabletUse use;
  final String name;

  /// 這家店有開打卡：店裡共用的平板才放「打卡」分頁（早餐店多半沒開）
  final bool attendance;
  static const none = KioskPairMe(paired: false, active: false);

  factory KioskPairMe.fromJson(Object? j) => j is Map
      ? KioskPairMe(
          paired: j['paired'] == true,
          active: j['active'] == true,
          use: TabletUse.of(j['mode']),
          name: j['name'] as String? ?? '',
          attendance: j['attendance'] == true)
      : none;

  bool get shared => paired && use == TabletUse.shared;

  /// 配對的平板已經被老闆解除：要登出
  bool get unbound => paired && !active;
}

/// 平板按「退出」輸入退出密碼的結果（ops 0290 kiosk_pair_exit）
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

/// 平板上的步驟（老闆手機的配對視窗用）。iPad 從主畫面打開的跟 Safari 是分開登入的，所以先加到主畫面再輸入
const kioskPairSteps = [
  '用平板的相機掃下面的 QR 碼，打開掌燈。',
  'iPad 先把掌燈加到主畫面，再從主畫面打開。',
  '在登入頁按「這是店裡的平板」，輸入下面 8 碼。',
];

/// 清單上寫的最後連線：平板每 5 分鐘回報一次，10 分鐘內有回報＝正在用
String tabletSeenText(DateTime? seen, {DateTime? now}) {
  if (seen == null) return '還沒連線';
  final t = toTaipei(seen), n = toTaipei(now ?? DateTime.now());
  if (n.difference(t) < const Duration(minutes: 10)) return '使用中';
  final hm = '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';
  final sameDay = t.year == n.year && t.month == n.month && t.day == n.day;
  return '最後連線 ${sameDay ? '今天' : '${t.month}/${t.day}'} $hm';
}
