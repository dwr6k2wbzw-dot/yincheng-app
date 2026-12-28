import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestClient, PostgrestException;

import 'repository.dart';

/// 公版的 LINE 群組裡問不問得到營業額、進貨（ops 0383，只有老闆讀寫得到）。
/// [version]＝讀到時 store_settings 那一列的版本，存的時候帶回去比；還沒有那一列是 null
typedef LineGroupMoney = ({bool on, String? version});

Future<LineGroupMoney> readLineGroupMoney(PostgrestClient db, String storeId) async {
  final r = await db.from('store_settings').select('line_group_money, updated_at').eq('store_id', storeId).maybeSingle();
  return (on: r?['line_group_money'] == true, version: r?['updated_at'] as String?);
}

/// 存好回新的版本；打開之後那一列被改過就丟 [StaleWrite]、不存。
/// 這個開關管的是營業額給誰看：兩台同時改，早送出、晚到的「打開」不能蓋掉另一台剛存好的「關閉」（Codex #565）
Future<LineGroupMoney> writeLineGroupMoney(PostgrestClient db, String storeId, bool on, {required String? version}) async {
  const stale = StaleWrite('剛剛有人改過設定，這次沒有存');
  final table = db.from('store_settings');
  final List<Map<String, dynamic>> r;
  try {
    r = version == null
        ? await table.insert({'store_id': storeId, 'line_group_money': on}).select('updated_at')
        : await table.update({'line_group_money': on}).eq('store_id', storeId).eq('updated_at', version).select('updated_at');
  } on PostgrestException catch (e) {
    if (e.code == '23505') throw stale; // 打開時還沒有設定，別台先存了一份
    rethrow;
  }
  if (r.isEmpty) throw stale;
  return (on: on, version: r.first['updated_at'] as String?);
}
