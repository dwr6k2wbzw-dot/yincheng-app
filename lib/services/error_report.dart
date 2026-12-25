import 'package:yincheng_ops/zg_now.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config.dart';

/// App 錯誤回報到 Sentry（收費前該做 A6，2026-12-17；ops 0294 同一批）。
///
/// **預設完全關掉**：只有公版那一份（SELF_SIGNUP）、不是示範版、而且建置時有給 `--dart-define=SENTRY_DSN=...`
/// （deploy.yml 讀 repo 變數 `SAAS_SENTRY_DSN`，老闆自己開 Sentry 帳號後設）才會動作。
/// 兩家店那一份、示範版、預覽版都不會送任何東西（條件是建置時就決定的常數，沒開時這段程式會被拿掉）。
///
/// 不用 Sentry 的套件（少一個相依、App 不變大），直接照 Sentry 的格式（envelope）送一則錯誤：
///   * 送：錯誤種類、訊息（前 300 字，信箱、電話號碼、長串數字遮掉）、出錯的地方、版本、網址的路徑（不含 ? 後面）。
///   * 不送：帳號、店名、Email、畫面上的資料、網址參數。
///   * 一次開 App 最多送 10 則，同一個錯誤只送一次；網路斷線這類常見、不是程式問題的錯誤不送（Sentry 免費方案每月 5,000 則）。
class ErrorReport {
  /// 建置時決定（公版、不是示範版、有 DSN）
  static const dsn = String.fromEnvironment('SENTRY_DSN');
  static const enabled = AppConfig.selfSignup && !AppConfig.demo && dsn != '';

  static ErrorReporter? _instance;

  /// 接上 Flutter 的錯誤處理（main() 一開始叫）。沒開時什麼都不做
  static void install({String? release}) {
    if (!enabled) return;
    final r = ErrorReporter.fromDsn(dsn, release: release, environment: 'saas');
    if (r == null) return;
    _instance = r;
    final prevFlutter = FlutterError.onError;
    FlutterError.onError = (details) {
      prevFlutter?.call(details);
      r.capture(
        details.exception,
        details.stack,
        where: details.library ?? details.context?.toDescription(),
      );
    };
    final prevPlatform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      r.capture(error, stack, where: '非同步');
      return prevPlatform?.call(error, stack) ?? false;
    };
  }

  /// 自己抓到、但想回報的錯誤（例如啟動失敗）。沒開時什麼都不做
  static void capture(Object error, StackTrace? stack, {String? where}) {
    if (!enabled) return;
    _instance?.capture(error, stack, where: where);
  }

  /// 把整個 App（含 ensureInitialized 和 runApp）包起來跑，接住沒人處理的非同步錯誤。
  /// 網頁版的 PlatformDispatcher.onError 收不到這種錯誤（Codex #488），要靠 zone。
  /// 沒開時就直接跑，跟以前一樣。
  static void run(Future<void> Function() body) {
    if (!enabled) {
      unawaited(body());
      return;
    }
    ErrorReporter.runGuarded(body, (e, st) => capture(e, st, where: '非同步'));
  }
}

typedef EnvelopeSender = Future<void> Function(Uri url, String body);

class ErrorReporter {
  ErrorReporter({
    required this.endpoint,
    required this.dsn,
    this.release,
    this.environment = 'saas',
    EnvelopeSender? send,
    DateTime Function()? clock,
    String Function()? path,
    this.maxPerSession = 10,
  })  : _send = send ?? _httpSend,
        _clock = clock ?? zgNow,
        _path = path ?? (() => Uri.base.path);

  final Uri endpoint;
  final String dsn;
  final String? release;
  final String environment;
  final int maxPerSession;
  final EnvelopeSender _send;
  final DateTime Function() _clock;
  final String Function() _path;
  final Set<String> _seen = {};
  int _count = 0;

  /// DSN（https://公開金鑰@主機/專案編號）→ 送出的網址；格式不對回 null（不送）
  static Uri? endpointFor(String dsn) {
    final u = Uri.tryParse(dsn.trim());
    if (u == null ||
        u.scheme != 'https' ||
        u.userInfo.isEmpty ||
        u.host.isEmpty) {
      return null;
    }
    final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segs.isEmpty || !RegExp(r'^\d+$').hasMatch(segs.last)) return null;
    final prefix = segs.sublist(0, segs.length - 1).map((s) => '/$s').join();
    final key = u.userInfo.split(':').first;
    return Uri(
      scheme: 'https',
      host: u.host,
      port: u.hasPort ? u.port : null,
      path: '$prefix/api/${segs.last}/envelope/',
      queryParameters: {
        'sentry_key': key,
        'sentry_version': '7',
        'sentry_client': 'zhanggui-web/1',
      },
    );
  }

  /// 在 zone 裡跑 [body]：沒人處理的錯誤先交給 [report]，再照原樣丟回最外層
  /// （瀏覽器原本的錯誤畫面、本機紀錄照舊看得到）。[forward] 只給測試關掉。
  static void runGuarded(
    Future<void> Function() body,
    void Function(Object error, StackTrace stack) report, {
    bool forward = true,
  }) {
    runZonedGuarded(() => unawaited(body()), (error, stack) {
      try {
        report(error, stack);
      } catch (_) {}
      if (forward) Zone.root.handleUncaughtError(error, stack);
    });
  }

  static ErrorReporter? fromDsn(
    String dsn, {
    String? release,
    String environment = 'saas',
  }) {
    final ep = endpointFor(dsn);
    return ep == null
        ? null
        : ErrorReporter(
            endpoint: ep,
            dsn: dsn.trim(),
            release: release,
            environment: environment,
          );
  }

  /// 常見、不是程式問題的錯誤（網路斷線、逾時）：不送
  static bool isNoise(Object error) {
    final s = error.toString();
    return s.contains('Failed to fetch') ||
        s.contains('XMLHttpRequest error') ||
        s.contains('ClientException') ||
        s.contains('SocketException') ||
        s.contains('TimeoutException') ||
        s.contains('AuthRetryableFetchException') ||
        s.contains('NetworkError');
  }

  /// 遮掉可能是個資的東西：Email、電話、6 位以上的數字、UUID；最多 300 字
  static String scrub(String s) {
    var t = s
        .replaceAll(RegExp(r'[\w.+-]+@[\w-]+(\.[\w-]+)+'), '<email>')
        .replaceAll(
          RegExp(
            r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}',
          ),
          '<id>',
        )
        .replaceAll(RegExp(r'\+?\d[\d -]{5,}\d'), '<number>');
    if (t.length > 300) {
      t = '${t.substring(0, 300)}…';
    }
    return t;
  }

  static String _eventId() {
    final r = Random.secure();
    return List.generate(
      16,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  static final _dartFrame =
      RegExp(r'^#\d+\s+(.+?)\s+\((.+?):(\d+)(?::(\d+))?\)$');
  static final _jsAt = RegExp(r'^at\s+(?:(.+?)\s+\()?(.+?):(\d+):(\d+)\)?$');
  static final _jsAtSign = RegExp(r'^(.*?)@(.+?):(\d+):(\d+)$');

  /// 把錯誤的呼叫順序拆成 Sentry 的 frames（最早呼叫的在前、出錯的地方在最後；最多 50 層）。
  /// 認得 Dart（`#0 函式 (檔案:行:欄)`）、Chrome（`at 函式 (網址:行:欄)`）、Firefox／Safari（`函式@網址:行:欄`），
  /// 全部都認不得時整行當函式名稱。網址拿掉 ? 和 # 後面；名稱照樣遮個資。
  static List<Map<String, Object?>> stackFrames(StackTrace? stack) {
    if (stack == null) return const [];
    final out = <Map<String, Object?>>[];
    for (final raw in stack.toString().split('\n')) {
      final line = raw.trim();
      if (line.isEmpty || line == '<asynchronous suspension>') continue;
      if (out.length >= 50) break;
      String? fn;
      String? file;
      int? lineNo;
      int? col;
      final m = _dartFrame.firstMatch(line) ??
          _jsAt.firstMatch(line) ??
          _jsAtSign.firstMatch(line);
      if (m != null) {
        fn = m.group(1);
        file = m.group(2);
        lineNo = int.tryParse(m.group(3) ?? '');
        col = int.tryParse(m.group(4) ?? '');
      } else {
        fn = line;
      }
      if (file != null) {
        file = file.split('?').first.split('#').first;
      }
      out.add({
        if (fn != null && fn.isNotEmpty) 'function': scrub(fn),
        if (file != null && file.isNotEmpty) 'filename': file,
        if (lineNo != null) 'lineno': lineNo,
        if (col != null) 'colno': col,
        if (file != null)
          'in_app': file.startsWith('package:yincheng') ||
              file.contains('main.dart.js'),
      });
    }
    // 有認得的層時，認不得的那幾行（例如 Chrome 第一行的錯誤訊息）不算一層
    final known = out.where((f) => f.containsKey('filename')).toList();
    return (known.isEmpty ? out : known).reversed.toList();
  }

  /// 組一則 Sentry envelope（三行 JSON）
  String envelope(
    Object error,
    StackTrace? stack, {
    String? where,
    String? eventId,
  }) {
    final id = eventId ?? _eventId();
    final now = _clock().toUtc();
    final type = error.runtimeType.toString();
    final frames = stackFrames(stack);
    final event = <String, Object?>{
      'event_id': id,
      'timestamp': now.millisecondsSinceEpoch / 1000,
      'platform': 'dart',
      'level': 'error',
      'environment': environment,
      if (release != null && release!.isNotEmpty)
        'release': 'zhanggui@$release',
      'tags': {if (where != null && where.isNotEmpty) 'where': scrub(where)},
      'request': {'url': _path()},
      'exception': {
        'values': [
          {
            'type': type,
            'value': scrub(error.toString()),
            // Sentry 照出錯的地方分組、顯示呼叫順序：要放在 stacktrace.frames（Codex #488）
            if (frames.isNotEmpty) 'stacktrace': {'frames': frames},
          },
        ],
      },
    };
    final header = {
      'event_id': id,
      'sent_at': now.toIso8601String(),
      'dsn': dsn,
    };
    return '${jsonEncode(header)}\n${jsonEncode({
          'type': 'event'
        })}\n${jsonEncode(event)}\n';
  }

  /// 回報一則（不等結果、送不出去也不影響 App）。回傳有沒有排進去送
  bool capture(Object error, StackTrace? stack, {String? where}) {
    if (_count >= maxPerSession || isNoise(error)) return false;
    final key = '${error.runtimeType}|${scrub(error.toString())}';
    if (!_seen.add(key)) return false;
    _count++;
    final body = envelope(error, stack, where: where);
    unawaited(_send(endpoint, body).catchError((_) {}));
    return true;
  }

  static Future<void> _httpSend(Uri url, String body) async {
    // 純文字送出（跟 Sentry 網頁版一樣），瀏覽器不用先問 CORS
    await http.post(url, body: body).timeout(const Duration(seconds: 10));
  }
}
