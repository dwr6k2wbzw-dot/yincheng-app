// 營收的組成項目（名稱、金額、顏色）與「用自己分類的店」的營收組成（ops 0185，公版）。
// 只用到 flutter 的 Color，不連到畫面元件（revenue_mix.dart 會連到網頁專用的程式），
// 所以 VM 上跑的單元測試也能直接 import 這個檔。
import 'package:flutter/painting.dart';

import '../data/revenue_lines.dart';

/// 營收的一個組成項目（金額＋顏色）
class RevenuePart {
  final String label;
  final double amount;
  final Color color;
  const RevenuePart(this.label, this.amount, this.color);
}

/// 用自己分類的店（ops 0185）：營收組成照自己的營收分類（使用中的＋停用但有金額的），顏色照排序輪流
List<RevenuePart> lineParts(RevenueLineSet set, Map<String, double> amounts, {bool onlyNonZero = false}) {
  final all = set.sale;
  return [
    for (final l in set.shown('sale', amounts))
      if (!onlyNonZero || (amounts[l.id] ?? 0) != 0)
        RevenuePart(l.name, amounts[l.id] ?? 0, revenueLineColor(all.indexOf(l))),
  ];
}

/// 營收分類在占比條上的顏色（照排序輪流；跟黑金底協調的低飽和色）
const revenueLineColors = [
  Color(0xFFC9A961), // 金（跟主色同一系）
  Color(0xFFC57B6A), // 赤陶
  Color(0xFF8DAE92), // 鼠尾草綠
  Color(0xFF8FA3C4), // 霧藍
  Color(0xFFB58DB0), // 灰紫
  Color(0xFFD4B483), // 奶茶
  Color(0xFF7FA9A3), // 青灰
  Color(0xFF9C8F7A), // 卡其
];

Color revenueLineColor(int index) => revenueLineColors[index % revenueLineColors.length];
