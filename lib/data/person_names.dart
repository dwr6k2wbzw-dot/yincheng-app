// 員工顯示用的名字（ops 0125；老闆 2026-11-18：所有畫面一律只顯示全名，ops 0128）。

/// 有全名就只顯示全名；沒填全名＝照舊顯示暱稱（跟資料庫 app.person_label 一樣）。
/// [twin]＝同一家店有人同名同姓：後面加上班表上的稱呼，才分得出誰是誰（第 5 批 D-12）
String personLabel(String name, String? fullName, {bool twin = false}) {
  if (fullName == null || fullName.isEmpty) return name;
  return twin && name != fullName ? '$fullName（$name）' : fullName;
}

// 同名同姓的人（id）。讀到一家店的班表人員時整份一起看；其他人照舊只有全名（老闆 2026-11-18）
final Set<String> _twins = {};
bool isNameTwin(String id) => _twins.contains(id);
void rememberNameTwins(Iterable<({String id, String name, String? fullName})> people) {
  final byName = <String, Set<String>>{};
  for (final p in people) {
    final f = p.fullName?.trim() ?? '';
    if (p.id.isNotEmpty && f.isNotEmpty) (byName[f] ??= {}).add(p.id);
  }
  for (final p in people) {
    if (p.id.isEmpty) continue;
    final twin = (byName[p.fullName?.trim() ?? '']?.length ?? 0) > 1;
    if (twin == _twins.contains(p.id)) continue;
    twin ? _twins.add(p.id) : _twins.remove(p.id);
    rememberPersonLabel(p.id, personLabel(p.name, p.fullName, twin: twin));
  }
}

/// 這次開 App 讀過的班表人員：id → 顯示用的名字。
/// 出勤、薪資那些畫面從資料庫只拿到暱稱，用人的 id 來這裡換成全名；
/// 沒讀過的人（例如別家店來支援的）照原樣顯示。
final Map<String, String> _labels = {};
void rememberPersonLabel(String personId, String label) => _labels[personId] = label;
String labelOfPerson(Object? personId, String fallback) => _labels[personId] ?? fallback;

/// 只要全名（薪資單上的姓名，ops 0126）：id → 全名；沒填全名的是班表上的名字
final Map<String, String> _fullNames = {};
void rememberPersonFullName(String personId, String fullName) => _fullNames[personId] = fullName;
String fullNameOfPerson(Object? personId, String fallback) => _fullNames[personId] ?? fallback;
