import 'package:flutter/material.dart';
import '../data/revenue_lines.dart';
import '../data/store_features.dart';

import '../theme.dart';
import 'common.dart';
import 'revenue_colors.dart';

export 'revenue_colors.dart';

/// 營收的一個組成項目（金額＋顏色）
class RevenuePart {
  final String label;
  final double amount;
  final Color color;
  const RevenuePart(this.label, this.amount, this.color);
}


bool isMultiLineStore(String storeName) => StoreFeatures.of(storeName).multiLineRevenue;

/// 依店家決定營收要拆成哪幾項：
///   隱城：酒水／餐食（／專案）
///   小城外：咖啡／酒吧／拉麵／訂金（酒吧＝酒水＋餐食＋專案，與小城外 Excel 的「調酒」相同）
List<RevenuePart> revenueParts(
  String storeName, {
  required double drinks,
  required double food,
  double project = 0,
  double coffee = 0,
  double ramen = 0,
  double deposit = 0,
}) {
  if (isMultiLineStore(storeName)) {
    return [
      RevenuePart('咖啡', coffee, coffeeColor),
      RevenuePart('酒吧', drinks + food + project, AppColors.primary), // 老闆 2026-11-21：調酒改叫酒吧
      RevenuePart('拉麵', ramen, ramenColor),
      if (deposit != 0) RevenuePart('訂金', deposit, AppColors.muted),
    ];
  }
  return [
    RevenuePart('酒水', drinks, AppColors.primary),
    RevenuePart('餐食', food, ramenColor),
    if (project != 0) RevenuePart('專案', project, AppColors.muted),
  ];
}

/// 用自己分類的店（ops 0183）：營收組成照自己的營收分類（使用中的＋停用但有金額的），顏色照排序輪流
List<RevenuePart> lineParts(RevenueLineSet set, Map<String, double> amounts, {bool onlyNonZero = false}) {
  final all = set.sale;
  return [
    for (final l in set.shown('sale', amounts))
      if (!onlyNonZero || (amounts[l.id] ?? 0) != 0)
        RevenuePart(l.name, amounts[l.id] ?? 0, revenueLineColor(all.indexOf(l))),
  ];
}

/// 占比橫條＋（可選）文字說明
class MixBar extends StatelessWidget {
  const MixBar({super.key, required this.parts, this.height = 8, this.showLegend = true});
  final List<RevenuePart> parts;
  final double height;
  final bool showLegend;

  @override
  Widget build(BuildContext context) {
    final total = parts.fold<double>(0, (a, p) => a + (p.amount > 0 ? p.amount : 0));
    if (total <= 0) return const SizedBox.shrink();
    final shown = parts.where((p) => p.amount > 0).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(height / 2 + 2),
        child: Row(children: [
          for (final p in shown)
            Expanded(flex: (p.amount / total * 1000).round().clamp(1, 1000), child: Container(height: height, color: p.color)),
        ]),
      ),
      if (showLegend) ...[
        const SizedBox(height: 6),
        Text(shown.map((p) => '${p.label} ${pct(p.amount / total)}').join('・'),
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      ],
    ]);
  }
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
