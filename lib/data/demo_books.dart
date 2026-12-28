import '../widgets/format.dart' show ntd;
import 'models.dart';
import 'month_lock.dart';
import 'repository.dart' show StaleWrite;
import 'package:yincheng_ops/zg_now.dart';

/// 示範版的做帳（ops 0366）：月份鎖起來、現金從哪裡來、員工代墊、零用金。規則跟資料庫同一套，只存在這一次。
mixin DemoBooks {
  /// 這家店的進貨、找一筆進貨（連是哪家店）
  Iterable<Purchase> booksPurchases(String storeId);
  ({Purchase row, String storeId})? booksPurchase(String id);
  void booksWritable(); // 唯讀就丟錯
  bool booksOwner(String storeId);

  /// 老闆、店長（照這家店的身分）；給了 [area] 還要那一塊沒有被關掉
  bool booksManager(String storeId, [String? area]);

  /// 這一塊開著沒有（正職打開「帳務」也能鎖月份，同資料庫）
  bool booksCan(String storeId, String area);
  String booksMe(String storeId);
  Future<List<ShiftPerson>> booksPeople(String storeId);

  static Exception _err(String s) => Exception('message: $s,');
  static DateTime _m(DateTime d) => DateTime(d.year, d.month);
  static DateTime _today() {
    final t = bizToday();
    return DateTime(t.year, t.month, t.day);
  }

  // ---------------- 月份鎖起來 ----------------
  final _locks = <String, Map<DateTime, MonthLock>>{};
  bool monthLocked(String storeId, DateTime d) => _locks[storeId]?.containsKey(_m(d)) ?? false;
  void lockGuard(String storeId, Iterable<DateTime?> days) {
    for (final d in days.nonNulls) {
      if (monthLocked(storeId, d)) throw _err('${d.year}-${d.month.toString().padLeft(2, '0')} 已月結鎖帳，不能新增、修改或刪除');
    }
  }

  Future<Map<DateTime, MonthLock>?> monthLocks(String storeId) async => peekMonthLocks(storeId);
  Map<DateTime, MonthLock>? peekMonthLocks(String storeId) => {...?_locks[storeId]};
  int _lockSeq = 0;
  Future<void> setMonthLock(String storeId, DateTime month, bool on, {MonthLock? seen}) async {
    booksWritable();
    if (!booksManager(storeId) && !booksCan(storeId, 'accounts')) throw _err('只有老闆、店長能把月份鎖起來');
    if (!on) {
      if (!booksOwner(storeId)) throw _err('已經鎖起來的月份只有老闆能解鎖');
      final now = _locks[storeId]?[_m(month)];
      if (now == null) return;
      if (now.atRaw != seen?.atRaw) throw StaleWrite('${month.month} 月剛剛有人解鎖、又重新鎖起來了，這次沒有解鎖，請看一下再按');
      _locks[storeId]?.remove(_m(month));
      return;
    }
    if (!_m(month).isBefore(_m(_today()))) throw _err('MONTH_LOCK：${month.month} 月還沒過完，月底過了再鎖');
    (_locks[storeId] ??= {}).putIfAbsent(_m(month), () => MonthLock(_m(month), by: booksMe(storeId), at: zgNow(), atRaw: 'k${++_lockSeq}'));
  }

  // ---------------- 現金進貨的錢從哪裡來 ----------------
  final demoCash = <String, CashSource>{};
  final _repaid = <String, ({CashFrom from, String by, String at})>{};
  int _repaidSeq = 0;
  bool get cashSourcesReady => true;
  Future<CashSource?> purchaseCashSource(String? purchaseId) async => demoCash[purchaseId] ?? const CashSource(CashFrom.other);
  Future<Map<String, CashSource>?> purchaseCashSources(String storeId, List<String> purchaseIds) async => {
        for (final id in purchaseIds)
          if (demoCash[id] case final c? when c.from == CashFrom.petty || c.from == CashFrom.staff) id: c,
      };

  /// 存進貨之前先看能不能這樣記（不能就整筆不存，跟資料庫一樣）；回要記的（帶名字）
  Future<CashSource> checkCash(String storeId, String? purchaseId, CashSource c, {required String paidBy, required double amount}) async {
    if (c.from != CashFrom.other && paidBy != 'petty_cash') throw _err('CASH_SOURCE：付款方式選「現金」的進貨才能選');
    final was = demoCash[purchaseId];
    if (was?.repaidOn != null) {
      final row = booksPurchase(purchaseId!)!.row;
      if (c != was || row.amount != amount || row.paidBy != paidBy) {
        throw _err('ADVANCE_REPAID：這筆 ${row.amount.round()} 元已經還給${was!.person}了，不能改金額或刪掉；要改請先到「帳務」的員工代墊按「改回還沒還」');
      }
      return was!;
    }
    if (c.from != CashFrom.staff) return CashSource(c.from);
    final who = (await booksPeople(storeId)).where((p) => p.id == c.personId && (p.active || p.id == was?.personId)).firstOrNull;
    if (who == null) throw _err('CASH_SOURCE：請選是哪一位員工先付的');
    return CashSource(CashFrom.staff, personId: who.id, person: who.name);
  }

  void repaidGuard(String purchaseId) {
    final c = demoCash[purchaseId];
    if (c?.repaidOn == null) return;
    throw _err('ADVANCE_REPAID：這筆已經還給${c!.person}了，不能改金額或刪掉；要改請先到「帳務」的員工代墊按「改回還沒還」');
  }

  Iterable<({Purchase row, CashSource cash})> _staffRows(String storeId) => [
        for (final p in booksPurchases(storeId))
          if (demoCash[p.id] case final c? when p.paidBy == 'petty_cash' && c.from == CashFrom.staff) (row: p, cash: c),
      ];

  Future<List<StaffAdvance>?> staffAdvances(String storeId) async {
    if (!booksManager(storeId, 'purchases')) throw _err('員工代墊只有老闆、店長看得到');
    final since = _today().subtract(const Duration(days: 62));
    return [
      for (final x in _staffRows(storeId))
        if (x.cash.repaidOn == null || !x.cash.repaidOn!.isBefore(since))
          StaffAdvance(
            purchaseId: x.row.id,
            personId: x.cash.personId,
            person: x.cash.person ?? '',
            date: x.row.purchaseDate,
            amount: x.row.amount,
            title: x.row.supplierName ?? x.row.memo ?? '',
            category: x.row.categoryCode,
            repaidOn: x.cash.repaidOn,
            repaidFrom: _repaid[x.row.id]?.from,
            repaidBy: _repaid[x.row.id]?.by,
            version: _version(x.row, x.cash),
          ),
    ];
  }

  String _version(Purchase p, CashSource c) => [c.personId, c.person, p.amount, _repaid[p.id]?.at].join('|');

  Future<void> repayAdvances(String storeId, List<StaffAdvance> seen, CashFrom from) async {
    booksWritable();
    if (!booksManager(storeId, 'purchases')) throw _err('只有老闆、店長能記還了');
    final want = {for (final x in seen) x.purchaseId: x.version};
    final rows = [
      for (final x in _staffRows(storeId))
        if (x.cash.repaidOn == null && want[x.row.id] == _version(x.row, x.cash)) x,
    ];
    if (rows.length != want.length) throw const StaleWrite('這幾筆代墊剛剛有人改過，這次沒有記，請看一下再按');
    for (final x in rows) {
      demoCash[x.row.id] = CashSource(CashFrom.staff, personId: x.cash.personId, person: x.cash.person, repaidOn: _today());
      _repaid[x.row.id] = (from: from, by: booksMe(storeId), at: '${++_repaidSeq}');
    }
  }

  Future<void> reopenAdvance(StaffAdvance seen) async {
    booksWritable();
    final id = seen.purchaseId, p = booksPurchase(id), c = demoCash[id];
    if (p == null || c == null || c.repaidOn == null) return;
    if (!booksManager(p.storeId, 'purchases')) throw _err('只有老闆、店長能改回還沒還');
    if (_version(p.row, c) != seen.version) throw const StaleWrite('這一筆剛剛又有人記過，這次沒有改，請看一下再按');
    if (_repaid[id]?.from == CashFrom.drawer && monthLocked(p.storeId, c.repaidOn!)) {
      throw _err('ADVANCE：是 ${c.repaidOn!.month}/${c.repaidOn!.day} 從收銀機還的，那個月已月結鎖帳，不能取消');
    }
    demoCash[id] = CashSource(CashFrom.staff, personId: c.personId, person: c.person);
    _repaid.remove(id);
  }

  // ---------------- 零用金 ----------------
  final _petty = <String, List<PettyRow>>{}; // 放進去、數一數；舊的在前
  final _pettyRequests = <String>{};
  int _pettySeq = 0;

  Iterable<PettyRow> _spent(String storeId) => [
        for (final p in booksPurchases(storeId))
          if (demoCash[p.id] case final c? when p.paidBy == 'petty_cash' && p.counted)
            if (c.from == CashFrom.petty)
              PettyRow(id: p.id, kind: 'buy', day: p.purchaseDate, amount: -p.amount, title: p.supplierName ?? p.memo)
            else if (c.repaidOn != null && _repaid[p.id]?.from == CashFrom.petty)
              PettyRow(id: p.id, kind: 'repay', day: c.repaidOn!, amount: -p.amount, title: p.supplierName ?? p.memo, person: c.person),
      ];

  void _pettyGuard(String storeId) {
    if (!booksManager(storeId, 'purchases')) throw _err('零用金只有老闆、店長看得到');
  }

  Future<PettyCash?> pettyCash(String storeId, {DateTime? from}) async {
    _pettyGuard(storeId);
    final moves = _petty[storeId] ?? const <PettyRow>[], spent = _spent(storeId).toList();
    final last = moves.lastIndexWhere((x) => x.kind == 'count');
    final rows = [
      for (final (i, x) in moves.indexed)
        PettyRow(
            id: x.id, kind: x.kind, day: x.day, amount: x.amount, counted: x.counted, fromDrawer: x.fromDrawer, note: x.note, by: x.by, canDelete: i >= last),
      ...spent,
    ];
    final order = {for (final (i, x) in rows.indexed) x: i};
    rows.sort((a, b) => b.day.compareTo(a.day) != 0 ? b.day.compareTo(a.day) : order[b]!.compareTo(order[a]!));
    // 從最後一次數到的那個金額開始，之後放的、花的才加減（同資料庫 app.petty_balance）：
    // 數過之後去改之前那筆進貨、補記數之前的，數到的錢不會跟著跑
    final count = last < 0 ? null : moves[last], seen = _pettySeen[count?.id] ?? const <String>{};
    bool later(PettyRow x) => count == null || !x.day.isBefore(count.day) && !seen.contains('${x.kind}|${x.id}');
    final balance = [...moves.skip(last + 1), ...spent].where(later).fold(count?.counted ?? 0.0, (a, x) => a + x.amount);
    return PettyCash(balance: balance, used: rows.isNotEmpty, rows: rows);
  }

  /// 每一次「數一數」的時候，已經記好的進貨、用零用金還過的代墊有哪幾筆
  final _pettySeen = <String, Set<String>>{};

  Future<void> addPettyCash(String storeId, String requestId, DateTime day, double amount, {bool fromDrawer = false, String? note}) async {
    booksWritable();
    _pettyGuard(storeId);
    if (amount == 0) throw _err('PETTY：金額請填 1～1,000,000');
    if (fromDrawer && monthLocked(storeId, day)) throw _err('PETTY：${day.month} 月已月結鎖帳，不能記從收銀機拿的錢');
    if (!_pettyRequests.add(requestId)) return;
    (_petty[storeId] ??= []).add(PettyRow(
        id: 'pm${++_pettySeq}', kind: 'in', day: DateTime(day.year, day.month, day.day), amount: amount, fromDrawer: fromDrawer, note: note, by: booksMe(storeId)));
  }

  Future<void> countPettyCash(String storeId, String requestId, double counted, double expect, {String? note}) async {
    booksWritable();
    final now = (await pettyCash(storeId))!.balance;
    if (_pettyRequests.contains(requestId)) return;
    if (now != expect) throw StaleWrite('零用金剛剛又有人記了一筆，現在應該剩 ${ntd(now)}，請看一下再存');
    _pettyRequests.add(requestId);
    final id = 'pm${++_pettySeq}';
    _pettySeen[id] = {for (final p in booksPurchases(storeId)) 'buy|${p.id}', for (final x in _spent(storeId)) '${x.kind}|${x.id}'};
    (_petty[storeId] ??= [])
        .add(PettyRow(id: id, kind: 'count', day: _today(), amount: counted - now, counted: counted, note: note, by: booksMe(storeId)));
  }

  Future<void> deletePettyRow(String storeId, String id) async {
    booksWritable();
    _pettyGuard(storeId);
    final list = _petty[storeId] ?? <PettyRow>[], i = list.indexWhere((x) => x.id == id);
    if (i < 0) throw const StaleWrite('這一筆已經不在了，請重新整理');
    if (list.skip(i + 1).any((x) => x.kind == 'count')) {
      throw _err('PETTY：這一筆之後已經數過零用金，差額調好了，不能再刪；現在的金額不對，請再數一次');
    }
    if (list[i].fromDrawer && monthLocked(storeId, list[i].day)) throw _err('PETTY：那個月已月結鎖帳，不能刪從收銀機拿的錢');
    list.removeAt(i);
  }

  // ---------------- 從收銀機拿走的現金 ----------------
  DrawerOut? drawerOn(String storeId, DateTime day) {
    bool on(DateTime d) => d.year == day.year && d.month == day.month && d.day == day.day;
    final buy = [
      for (final p in booksPurchases(storeId))
        if (demoCash[p.id]?.from == CashFrom.drawer && p.paidBy == 'petty_cash' && p.counted && on(p.purchaseDate)) p.amount,
    ];
    final repay = [
      for (final x in _staffRows(storeId))
        if (x.cash.repaidOn != null && _repaid[x.row.id]?.from == CashFrom.drawer && on(x.cash.repaidOn!)) x.row.amount,
    ];
    final petty = [for (final x in _petty[storeId] ?? const <PettyRow>[]) if (x.fromDrawer && on(x.day)) x.amount];
    double sum(List<double> v) => v.fold(0.0, (a, b) => a + b);
    final parts = <DrawerPart>[
      for (final (what, v) in [('buy', buy), ('repay', repay), ('petty', petty)])
        if (v.isNotEmpty) (what: what, amount: sum(v), count: v.length),
    ];
    if (parts.isEmpty) return null;
    return (amount: sum([for (final p in parts) p.amount]), count: parts.fold(0, (a, p) => a + p.count), parts: parts);
  }

  /// 範例酒吧一打開就看得到員工代墊、零用金長什麼樣子
  void seedBooks(String storeId, {required List<({String id, CashSource cash})> cash, required List<PettyRow> petty}) {
    for (final x in cash) {
      demoCash[x.id] = x.cash;
    }
    _petty[storeId] = [...petty];
  }

  /// 自己開的新店從空白開始
  void clearBooks() {
    _locks.clear();
    demoCash.clear();
    _repaid.clear();
    _petty.clear();
  }
}
