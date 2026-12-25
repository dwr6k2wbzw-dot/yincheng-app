import 'package:yincheng_ops/zg_now.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 新增前先留下隨機代號。不同分頁各有自己的記號，不存名稱、金額、帳號或備註。
class PendingPayable {
  final SharedPreferences _prefs;
  final String user;
  final String _prefix;
  PendingPayable(this._prefs, this.user, String store, DateTime month)
      : _prefix = 'payable-request.v1.$user.$store.${month.year}.${month.month}.';

  Future<String?> read() async {
    await _prefs.reload();
    final candidates = _prefs.getKeys().where((k) => k.startsWith(_prefix)).toList()
      ..sort((a, b) => (_prefs.getInt(b) ?? 0).compareTo(_prefs.getInt(a) ?? 0));
    return candidates.isEmpty ? null : candidates.first.substring(_prefix.length);
  }

  Future<void> begin(String request) async {
    if (!await _prefs.setInt('$_prefix$request', zgNow().microsecondsSinceEpoch)) {
      throw StateError('無法保存新增代號，這次沒有送出');
    }
  }

  Future<void> finish(String request) async {
    await _prefs.remove('$_prefix$request');
  }
}
