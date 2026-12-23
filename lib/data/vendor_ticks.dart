import '../widgets/format.dart';
import 'member_perms.dart';
import 'models.dart';
import 'vendor_check.dart';

// 帳務「月結廠商」每家一個「已核對」勾（老闆 2026-12-22 月結對帳簡化，ops 0342）。
// 勾了＝列入待匯款；進貨金額變了，資料庫自動取消勾、通知重新核對。金額一律是整數「分」。

/// 能不能在帳務勾「已核對」：管帳務的老闆、店長（含老闆開了帳務的人），而且看得到進貨金額；不行回 null。
/// 回來的是帳務那一塊的身分（照請款付只有老闆）。資料庫 app.vendor_check_access 同一套。
/// [seesMoney]＝AppState.canSeeMoney(原本的身分, area: 'purchases')（公版正職看不看得到進貨金額）。
Membership? vendorCheckMember(Membership accounts, List<Membership> memberships,
    {required bool Function(Membership) seesMoney}) {
  final raw = memberships.where((m) => m.storeId == accounts.storeId).firstOrNull ??
      (memberships.isEmpty && accounts.perms.isEmpty ? accounts : null);
  if (raw == null || !accounts.isManager || !raw.sees('purchases')) return null;
  return raw.isManager || seesMoney(raw) ? accounts : null;
}

/// 清單上的一家（資料庫 vendor_check_load 回的一筆）
class VendorTick {
  const VendorTick({
    required this.vendor, required this.count, required this.cents, this.done = false, this.changed = false,
    this.quickCents, this.billCents, this.fromCents, this.seen = 0, this.payee, this.paid = false,
  });

  /// null＝這筆進貨沒寫廠商，不能核對
  final String? vendor;

  /// 這個月幾筆進貨、合計多少（退貨照扣）
  final int count, cents;

  /// 已核對、進貨也沒再變＝列入待匯款
  final bool done;

  /// 勾過之後進貨金額變了，要重新核對；[fromCents] 是打勾當下的合計
  final bool changed;
  final int? fromCents;

  /// 老闆照請款付的金額（[done] 才算數）
  final int? quickCents;

  /// 填過的廠商請款金額（只是拿來看差多少）
  final int? billCents;

  /// 逐張對過幾張
  final int seen;

  /// 跟哪一家一起匯（ops 0231）、匯了沒：只有老闆讀得到
  final String? payee;
  final bool paid;

  /// 請款比進貨多（＋）或少（−）多少；沒填請款金額是 null。差不到一元（進貨有角分）算一樣
  int? get gap => billCents == null ? null : billCents! - wholeCents(cents);

  /// 請款跟進貨不一樣、還沒決定照哪個付：要點進去看，不能直接打勾
  bool get needsLook => !done && (gap ?? 0) != 0;

  /// 列進待匯款的金額（整元）
  int get payCents => quickCents ?? wholeCents(cents);

  factory VendorTick.fromRow(Map row) {
    final name = row['vendor'], status = row['status'], count = row['count'];
    int? cents(String key) {
      final v = row[key];
      if (v == null || v is int) return v as int?;
      throw const FormatException('廠商清單不完整，請重新讀取');
    }
    if ((name != null && (name is! String || name.trim().isEmpty)) || count is! int || count < 0 ||
        cents('cents') == null || !const {'new', 'active', 'waiting', 'done', 'stale'}.contains(status)) {
      throw const FormatException('廠商清單不完整，請重新讀取');
    }
    final done = status == 'done';
    return VendorTick(
      vendor: name == '未填廠商' ? null : name as String?, count: count, cents: cents('cents')!,
      done: done, changed: status == 'stale', fromCents: cents('from_cents'),
      quickCents: done ? cents('quick_cents') : null,
      billCents: cents('quick_draft_cents') ?? (done ? null : cents('quick_cents')),
      seen: (row['seen'] as int?) ?? 0, payee: row['payee'] as String?, paid: row['paid'] == true,
    );
  }

  /// 廠商頁（單一廠商讀回來的）換成清單上的一筆，打勾時送的就是畫面上看到的金額
  factory VendorTick.of(VendorCheck c) => VendorTick(
    vendor: c.vendor, count: c.rows.length, cents: c.bookCents, done: c.done, changed: c.changed, fromCents: c.fromCents,
    quickCents: c.done ? c.quickCents : null, billCents: c.quickDraftCents ?? (c.done ? null : c.quickCents), paid: c.paid,
  );
}

String centsText(int cents) => ntdExact(cents / 100);

/// 待匯款是整元：進貨 $16,820.50 會列 $16,821（資料庫同一套）
int wholeCents(int cents) => (cents / 100).round() * 100;

/// 「比進貨多 $500」
String gapText(int gap) => gap == 0 ? '跟進貨一樣' : '比進貨${gap > 0 ? '多' : '少'} ${centsText(gap.abs())}';

/// 一個月的清單。[rows] 是要給人勾的：扣完是負的（只有退貨、二店轉出）不用匯，不列
/// （老闆 2026-12-09）；但跟別家一起匯的要整組都核對，照樣列。
class VendorTicks {
  VendorTicks._(this.rows, this.unnamed, this._groups);
  final List<VendorTick> rows;

  /// 沒寫廠商的進貨
  final List<VendorTick> unnamed;
  final Map<String, List<VendorTick>> _groups;

  factory VendorTicks(List<VendorTick> all) {
    final named = [for (final v in all) if (v.vendor != null) v];
    final groups = <String, List<VendorTick>>{};
    for (final v in named) {
      (groups[(v.payee ?? v.vendor!).toLowerCase()] ??= []).add(v);
    }
    return VendorTicks._(
      List.unmodifiable([
        for (final v in named)
          if (v.cents > 0 || v.count == 0 || v.billCents != null || v.quickCents != null || // 沒有進貨的，資料庫只回請款還沒處理完的
              groups[(v.payee ?? v.vendor!).toLowerCase()]!.length > 1) v,
      ]),
      List.unmodifiable([for (final v in all) if (v.vendor == null) v]),
      groups,
    );
  }

  int get done => rows.where((v) => v.done).length;
  int get waiting => rows.length - done;
  VendorTick? operator [](String name) => rows.where((v) => v.vendor == name).firstOrNull;

  /// 「全部打勾」會勾哪幾家：還沒勾、有進貨、金額沒問題的。請款不一樣、進貨剛變的要點進去看，不一起勾
  List<VendorTick> get plain => [for (final v in rows) if (!v.done && !v.needsLook && !v.changed && v.count > 0) v];
  List<VendorTick> get look => [for (final v in rows) if (!v.done && (v.needsLook || v.changed || v.count == 0)) v];

  /// 這家是不是跟別家一起匯（ops 0231）
  bool isMerged(VendorTick v) => (_groups[(v.payee ?? v.vendor!).toLowerCase()]?.length ?? 1) > 1;

  /// 勾好了、但一起匯的那幾家還沒核對（整組都勾好才會列入待匯款）：回還沒核對的那幾家
  List<String> partnersOf(VendorTick v) => [
    for (final o in _groups[(v.payee ?? v.vendor!).toLowerCase()] ?? const <VendorTick>[])
      if (o.vendor != v.vendor && !o.done) o.vendor!,
  ];
}

/// 電子帳單跟進貨單怎麼對上：畫面上的勾、「帳單上有這裡沒有」都看這一份。
/// 兩家店的進貨幾乎沒有單號，同一天同金額就算對上；同一天好幾張一樣的金額，一張配一張。
/// 兩邊都有單號、但不一樣的是兩張不同的單，不自動對上，留著給人看。
class VendorBillMatch {
  VendorBillMatch._(this.matched, this.different, this.missing);

  /// 對上帳單的進貨 id
  final Set<String> matched;

  /// 單號一樣、但日期或金額不同：進貨 id → 帳單上那一筆
  final Map<String, VendorCheckLine> different;

  /// 帳單上有、這裡沒有
  final List<VendorCheckLine> missing;

  factory VendorBillMatch.of(VendorCheck check) {
    final matched = <String>{};
    final different = <String, VendorCheckLine>{};
    final books = <(DateTime, int), List<VendorCheckRow>>{};
    final lines = <VendorCheckLine>[];
    if (check.statement == null) return VendorBillMatch._(matched, different, lines);
    final r = evaluateVendorCheck(check);
    for (final m in [...r.matched, ...r.issues]) {
      final book = m.book, line = m.line;
      if (book != null && line != null) {
        if (m.type == 'different' || m.type == 'crossPeriod' || book.cents != line.cents) {
          different[book.id] = line;
        } else {
          matched.add(book.id);
        }
      } else if (book != null) {
        (books[(book.day, book.cents)] ??= []).add(book);
      } else if (line != null) {
        lines.add(line);
      }
    }
    // 有單號的先挑（只能配同一個單號、或沒寫單號的那張），沒單號的再配剩下的
    final found = <VendorCheckLine>{};
    for (final numbered in const [true, false]) {
      for (final line in lines.where((l) => l.normalized.isNotEmpty == numbered)) {
        final same = books[(line.date, line.cents)] ?? const <VendorCheckRow>[];
        final book = same.where((b) => b.normalized == line.normalized).firstOrNull ??
            same.where((b) => !numbered || b.normalized.isEmpty).firstOrNull;
        if (book == null) continue;
        same.remove(book);
        matched.add(book.id);
        found.add(line);
      }
    }
    return VendorBillMatch._(matched, different, [for (final l in lines) if (!found.contains(l)) l]);
  }
}

/// 匯入前先說對上幾張：「對得上 6 張・金額或日期不同 1 張・帳單上有、這裡沒有 2 筆」
String billMatchText(VendorBillMatch m) => [
  '對得上 ${m.matched.length} 張',
  if (m.different.isNotEmpty) '金額或日期不同 ${m.different.length} 張',
  if (m.missing.isNotEmpty) '帳單上有、這裡沒有 ${m.missing.length} 筆',
].join('・');
