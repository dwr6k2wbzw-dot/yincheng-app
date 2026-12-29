// 點單的折扣（ops 0344，老闆 2026-12-22）：整張單打幾折、折多少元、招待。
// 規則存在單上，改單時照規則重算；算法跟資料庫 app.pos_discount_amount 同一套，改要兩邊一起改。

/// 一張單的折扣：打折（[value]＝折掉百分之幾，10＝9 折、100＝招待）或折多少元
class PosDiscount {
  const PosDiscount.pct(this.value) : isPct = true;
  const PosDiscount.off(this.value) : isPct = false;
  final bool isPct;
  final int value;

  static const free = PosDiscount.pct(100);

  static PosDiscount? fromJson(Object? j) {
    if (j is! Map) return null;
    final p = j['pct'], o = j['off'];
    if (p is num && p >= 1 && p <= 100) return PosDiscount.pct(p.toInt());
    if (o is num && o >= 1) return PosDiscount.off(o.toInt());
    return null;
  }

  Map<String, dynamic> toJson() => {isPct ? 'pct' : 'off': value};

  /// 折掉多少元：打折的四捨五入到元；折多少元的最多折到 0
  int amountOf(int sum) {
    if (sum <= 0) return 0;
    if (!isPct) return value < sum ? value : sum;
    return sum - (sum * (100 - value) + 50) ~/ 100;
  }

  /// 折得比這張單多、或剛好折光：多半是多打一位（85 元折 888，下一步就免費送出；實測 2026-12-30 A03）。
  /// 真的不收錢的走「招待」。還沒點東西（[sum] 0）先選好折扣不算錯
  bool tooMuchFor(int sum) => !isPct && sum > 0 && value >= sum;

  /// 「9 折」「85 折」「折 $20」「招待」
  String get label {
    if (!isPct) return '折 \$$value';
    if (value == 100) return '招待';
    final left = 100 - value;
    return left % 10 == 0 ? '${left ~/ 10} 折' : '$left 折';
  }

  @override
  bool operator ==(Object other) => other is PosDiscount && other.isPct == isPct && other.value == value;
  @override
  int get hashCode => Object.hash(isPct, value);
}

/// 折太多時說的話：最多可以折多少
String posDiscountLimitText(int sum) => '這張單 \$$sum，${sum > 1 ? '最多折 \$${sum - 1}；' : ''}不收錢請按「招待」';

/// 一下就選好的折扣
const posQuickDiscounts = [
  PosDiscount.pct(10),
  PosDiscount.pct(15),
  PosDiscount.pct(20),
  PosDiscount.off(5),
  PosDiscount.off(10),
  PosDiscount.free,
];

/// 照金額分攤到每一樣（示範版記帳用；跟資料庫 app.pos_discount_apply 同一套：照比例，零頭給小數最大的那幾樣）
List<int> splitDiscount(List<int> amounts, int off) {
  final sum = amounts.fold<int>(0, (a, b) => a + b);
  if (sum <= 0 || off <= 0) return List.filled(amounts.length, 0);
  final low = [for (final a in amounts) off * a ~/ sum];
  final rest = off - low.fold<int>(0, (a, b) => a + b);
  final order = List.generate(amounts.length, (i) => i)
    ..sort((x, y) {
      final fx = off * amounts[x] % sum, fy = off * amounts[y] % sum;
      return fx != fy ? fy.compareTo(fx) : x.compareTo(y);
    });
  for (final i in order.take(rest)) {
    low[i]++;
  }
  return low;
}
