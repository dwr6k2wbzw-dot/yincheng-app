// 先放著的單（第 6 批，測試報告 E-10）：客人還在想、去拿錢，先幫下一位點，等一下再拿回來。
// 只存在這台裝置（`pos_park_<店>`），每一份跟購物車（`pos_cart_<店>`）同一種寫法；拿回來時照現在的菜單重算。
library;

import 'package:yincheng_ops/zg_now.dart';
import 'dart:convert';
import 'dart:math' as math;

import 'pos.dart';

/// 一台最多放幾張
const posParkedMax = 20;

class PosParked {
  final String id;
  final DateTime at;
  final Map<String, dynamic> cart;
  const PosParked({required this.id, required this.at, required this.cart});

  static PosParked? from(Object? j) {
    if (j is! Map || j['cart'] is! Map || j['id'] is! String) return null;
    final at = DateTime.tryParse('${j['at']}');
    final p = PosParked(id: j['id'] as String, at: at ?? zgNow(), cart: Map<String, dynamic>.from(j['cart'] as Map));
    return p.lines.isEmpty ? null : p;
  }

  Map<String, dynamic> toJson() => {'id': id, 'at': at.toIso8601String(), 'cart': cart};

  List<PosDraftLine> get lines => [
        for (final x in (cart['lines'] as List? ?? const []))
          if (PosDraftLine.fromSaved(x) case final l?) l
      ];

  /// 「王先生」；沒寫稱呼的寫點了什麼：「蛋餅等 3 份」
  String get title {
    final guest = (cart['guest'] as String? ?? '').trim(), l = lines, n = draftCount(l);
    if (guest.isNotEmpty) return guest;
    return n > 1 ? '${l.first.name}等 $n 份' : l.first.name;
  }

  int get total {
    final sum = draftTotal(lines);
    return math.max(0, sum - (PosDiscount.fromJson(cart['discount'])?.amountOf(sum) ?? 0));
  }
}

List<PosParked> posParkedFrom(String? raw) {
  if (raw == null) return const [];
  try {
    return [
      for (final x in jsonDecode(raw) as List)
        if (PosParked.from(x) case final p?) p
    ];
  } catch (_) {
    return const [];
  }
}

String posParkedJson(List<PosParked> list) => jsonEncode([for (final p in list) p.toJson()]);
