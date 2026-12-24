import 'package:shared_preferences/shared_preferences.dart';

import 'onboarding.dart' show onboardingPageOkKey;
import 'repository.dart';
import 'start_todo.dart';

// 新手待辦選了什麼、略過哪幾件、收起來沒（ops 0364，測試報告 A-27）：原本只記在這支手機，換手機、用電腦又從頭問。
// 現在存在資料庫（每家店一份，只有老闆），這支手機照舊留一份：連不上、資料庫還沒更新時照這一份。

String _dirtyKey(String storeId) => 'start_state_dirty_$storeId';

/// 做好了就一直是做好的那幾項：(資料庫的名字, 這支手機的 key)
List<(String, String)> _doneKeys(String store) => [
      ('staffing_ok', startStaffingOkKey(store)),
      ('shift_times', startShiftTimesKey(store)),
      ('first_plan', startFirstPlanKey(store)),
      ('page_ok', onboardingPageOkKey(store)),
    ];

/// 跟資料庫對一次：資料庫記過的照資料庫；這支手機有、資料庫還沒有的補上去（舊版只記在手機的那些）。
/// 回傳記過營收幾天；資料庫還沒更新、連不上＝null（這時照這支手機的，不擋）
Future<int?> syncStartState(Repository repo, String store, SharedPreferences prefs) async {
  final StartTodoRemote? r;
  try {
    r = await repo.startTodoState(store);
  } catch (_) {
    return null;
  }
  if (r == null) return null;
  final s = r.state;
  final dirty = prefs.getBool(_dirtyKey(store)) == true; // 上次改了沒存上去：這次以手機的為準
  final push = <String, dynamic>{};

  final focus = prefs.getString(startFocusKey(store));
  if (s['focus'] is String && !dirty) {
    await prefs.setString(startFocusKey(store), s['focus'] as String);
  } else if (focus != null && focus != s['focus']) {
    push['focus'] = focus;
  }

  final skip = prefs.getStringList(startSkipKey(store));
  if (s['skip'] is List && !dirty) {
    await prefs.setStringList(startSkipKey(store), [for (final x in s['skip'] as List) '$x']);
  } else if (skip != null && (skip.isNotEmpty || s['skip'] is List)) {
    push['skip'] = skip;
  }

  final hidden = prefs.getBool(startHiddenKey(store)) == true;
  if (s['hidden'] is bool && !dirty) {
    s['hidden'] == true ? await prefs.setBool(startHiddenKey(store), true) : await prefs.remove(startHiddenKey(store));
  } else if (hidden != (s['hidden'] == true)) {
    push['hidden'] = hidden;
  }

  for (final (name, key) in _doneKeys(store)) {
    final local = prefs.getBool(key) == true;
    if (s[name] == true && !local) await prefs.setBool(key, true);
    if (local && s[name] != true) push[name] = true;
  }
  if (push.isNotEmpty) {
    await _push(repo, store, prefs, push);
  } else if (dirty) {
    await prefs.remove(_dirtyKey(store));
  }
  return r.revenueDays;
}

Future<void> _push(Repository repo, String store, SharedPreferences prefs, Map<String, dynamic> patch) async {
  try {
    await repo.setStartTodoState(store, patch);
    await prefs.remove(_dirtyKey(store));
  } catch (_) {
    await prefs.setBool(_dirtyKey(store), true); // 沒存上去：下次對的時候再補
  }
}

/// 選了最想先解決什麼。選「現場、外帶為主」時，訂位那兩件一起記成略過——記在略過清單裡，之後按「放回來」才放得回來
/// （BIZ-1218 #18；Codex P2：原本每次算的時候硬標略過，按了放回來也沒用）
Future<void> saveStartFocus(Repository repo, String store, String focus) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(startFocusKey(store), focus);
    final patch = <String, dynamic>{'focus': focus};
    if (focus == 'walkin') {
      final skip = {...?prefs.getStringList(startSkipKey(store)), ...walkinSkips}.toList();
      await prefs.setStringList(startSkipKey(store), skip);
      patch['skip'] = skip;
    }
    await _push(repo, store, prefs, patch);
  } catch (_) {}
}

Future<void> saveStartSkip(Repository repo, String store, String id, bool skip) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final cur = {...?prefs.getStringList(startSkipKey(store))};
    skip ? cur.add(id) : cur.remove(id);
    await prefs.setStringList(startSkipKey(store), cur.toList());
    await _push(repo, store, prefs, {'skip': cur.toList()});
  } catch (_) {}
}

/// 收起來／放回總覽
Future<void> saveStartHidden(Repository repo, String store, bool hidden) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    if (hidden) {
      await prefs.setBool(startHiddenKey(store), true);
    } else {
      if (prefs.getBool(startHiddenKey(store)) != true) return; // 本來就在總覽上
      await prefs.remove(startHiddenKey(store));
    }
    await _push(repo, store, prefs, {'hidden': hidden});
  } catch (_) {}
}
