import 'package:flutter/material.dart';

import '../config.dart';
import 'revenue_lines.dart';
import 'shift_span.dart';

/// 排班的業態範本（ops 0152，只有公版）：開店時選，帶入每天要幾人、班別與上班時間、排班設定，之後店長自己改。
/// 內容跟資料庫 app.shift_template(kind) 一樣（那邊才是真的寫入；這裡只給畫面顯示），要改兩邊一起改。
class ShiftTemplate {
  final String kind;
  final String label;
  final String note;
  final IconData icon;

  /// 週一～週日：(要幾人, 正職至少)
  final List<(int, int)> staffing;

  /// 班別代碼＋時間（空＝用 V／休 記號）
  final List<(String, String)> codes;
  /// 班別的中文名稱（ops 0196 `app.shift_template_labels`，兩邊要一起改）
  final Map<String, String> labels;
  final List<String> ranges;

  /// 週一～週日每個班別要幾人（ops 0191 照班別設人數；加起來＝staffing 的人數）
  final List<Map<String, int>> marks;
  const ShiftTemplate({
    required this.kind,
    required this.label,
    required this.note,
    required this.icon,
    required this.staffing,
    this.codes = const [],
    this.labels = const {},
    this.ranges = const [],
    this.marks = const [],
  });

  /// 這種店的重點功能，其他的在 [commonFeatures]（老闆 2026-12-30：店型的介紹只放有哪些功能；座位圖改成 AI 營運長，每一種店都有）
  String get features => !isPosKind(kind)
      ? '線上訂位、$_aiHub'
      : kind == 'drink'
          ? '點單、掃碼點餐、取餐叫號、杯貼、$_aiHub'
          : '點單、掃碼點餐、取餐叫號、$_aiHub';
  static const _aiHub = 'AI\u00a0營\u2060運\u2060長'; // 手機換行時不會拆成兩半
  static const commonFeatures = '營收損益、進貨庫存、班表、打卡、薪資';

  /// 一句話摘要：「平日 2 人・週五六 4 人・兩種班 18:00–01:00、19:00–02:00」
  /// （試用報告 2026-12-02：寫「班別 B、BL」「用 V／休 記號」新店家看不懂代號，改寫成幾點到幾點）
  String get summary {
    // 每天各班人數都一樣（早餐店、小吃店）：直接寫各班幾人，不寫「每天 3 人」（GPT 驗收 2026-12-16：看起來像要請 3 個人）
    if (codes.isNotEmpty && marks.length == 7 && marks.every((m) => _sameMarks(m, marks.first))) {
      return '每天 ${codes.map((c) => '${labels[c.$1] == null ? '' : '${labels[c.$1]} '}${_time(c.$2)} ${marks.first[c.$1] ?? 0} 人').join('、')}';
    }
    final needs = [for (final s in staffing) s.$1];
    final parts = <String>[];
    final lo = needs.reduce((a, b) => a < b ? a : b),
        hi = needs.reduce((a, b) => a > b ? a : b);
    if (lo == hi) {
      parts.add('每天 $lo 人');
    } else {
      final busy = [
        for (var i = 0; i < 7; i++)
          if (needs[i] == hi) i,
      ];
      parts.add('平日 $lo 人');
      parts.add('${_days(busy)} $hi 人');
    }
    parts.add(
      codes.isEmpty
          ? '不分班別，只記上班、休假'
          // 時間中間的「–」前後放不斷行的記號，換行時不會把「18:00–01:00」拆成兩半
          : '${_count(codes.length)}種班 ${codes.map((c) => '${labels[c.$1] == null ? '' : '${labels[c.$1]} '}${_time(c.$2)}').join('、')}',
    );
    return parts.join('・');
  }

  /// 兩頭班寫「11:00–14:00＋17:00–21:00」（中間用頓號會跟下一個班別混在一起）
  static String _time(String t) => shiftSpanText(t, dash: '\u2060–\u2060').replaceAll('、', '＋');

  static bool _sameMarks(Map<String, int> a, Map<String, int> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  static String _count(int n) => const ['', '一', '兩', '三', '四', '五', '六'][n.clamp(0, 6)];

  static String _days(List<int> idx) {
    const n = ['一', '二', '三', '四', '五', '六', '日'];
    return '週${idx.map((i) => n[i]).join()}';
  }
}

const shiftTemplates = <ShiftTemplate>[
  ShiftTemplate(
    kind: 'bar',
    label: '酒吧',
    note: '晚上營業、週五六最忙',
    icon: Icons.local_bar_outlined,
    staffing: [(2, 1), (2, 1), (2, 1), (3, 1), (4, 1), (4, 1), (3, 1)],
    codes: [('B', '18:00-01:00'), ('BL', '19:00-02:00')],
    labels: {'B': '晚班', 'BL': '晚班到收'},
    ranges: ['18:00-23:00', '20:00-02:00'],
    marks: [
      {'B': 1, 'BL': 1},
      {'B': 1, 'BL': 1},
      {'B': 1, 'BL': 1},
      {'B': 2, 'BL': 1},
      {'B': 2, 'BL': 2},
      {'B': 2, 'BL': 2},
      {'B': 2, 'BL': 1},
    ],
  ),
  ShiftTemplate(
    kind: 'cafe',
    label: '咖啡廳',
    note: '白天營業、週末較忙',
    icon: Icons.local_cafe_outlined,
    staffing: [(2, 1), (2, 1), (2, 1), (2, 1), (2, 1), (3, 1), (3, 1)],
    codes: [('AM', '08:00-16:00'), ('PM', '12:00-20:00')],
    labels: {'AM': '早班', 'PM': '午班'},
    ranges: ['08:00-12:00', '12:00-16:00', '16:00-20:00'],
    marks: [
      {'AM': 1, 'PM': 1},
      {'AM': 1, 'PM': 1},
      {'AM': 1, 'PM': 1},
      {'AM': 1, 'PM': 1},
      {'AM': 1, 'PM': 1},
      {'AM': 2, 'PM': 1},
      {'AM': 2, 'PM': 1},
    ],
  ),
  ShiftTemplate(
    kind: 'restaurant',
    label: '餐廳',
    note: '午餐、晚餐兩個尖峰',
    icon: Icons.restaurant_outlined,
    staffing: [(4, 2), (4, 2), (4, 2), (4, 2), (5, 2), (5, 2), (5, 2)],
    // 全天是兩頭班：下午 2 點到 5 點空班不算工時（ops 0367；寫法見 ShiftSpan）
    codes: [('L', '10:30-15:00'), ('D', '16:30-22:00'), ('F', '11:00-21:00|180@14:00')],
    labels: {'L': '午班', 'D': '晚班', 'F': '全天'},
    ranges: ['11:00-15:00', '17:00-21:00'],
    marks: [
      {'L': 2, 'D': 2},
      {'L': 2, 'D': 2},
      {'L': 2, 'D': 2},
      {'L': 2, 'D': 2},
      {'L': 2, 'D': 3},
      {'L': 2, 'D': 3},
      {'L': 2, 'D': 3},
    ],
  ),
  ShiftTemplate(
    kind: 'other',
    label: '早餐店、小吃店',
    note: '一早開店、中午前後收',
    icon: Icons.breakfast_dining_outlined,
    staffing: [(3, 1), (3, 1), (3, 1), (3, 1), (3, 1), (3, 1), (3, 1)],
    codes: [('M', '05:30-10:30'), ('A', '10:30-14:00')],
    labels: {'M': '早班', 'A': '午班'},
    ranges: ['05:30-10:30', '10:30-14:00'],
    marks: [
      {'M': 2, 'A': 1},
      {'M': 2, 'A': 1},
      {'M': 2, 'A': 1},
      {'M': 2, 'A': 1},
      {'M': 2, 'A': 1},
      {'M': 2, 'A': 1},
      {'M': 2, 'A': 1},
    ],
  ),
  // ops 0343：飲料店（老闆 2026-12-22）
  ShiftTemplate(
    kind: 'drink',
    label: '飲料店',
    note: '下午、晚上最忙，工讀生輪班',
    icon: Icons.local_drink_outlined,
    staffing: [(4, 1), (4, 1), (4, 1), (4, 1), (5, 1), (5, 1), (5, 1)],
    codes: [('D', '10:00-16:00'), ('N', '16:00-22:00')],
    labels: {'D': '早班', 'N': '晚班'},
    ranges: ['10:00-14:00', '14:00-18:00', '18:00-22:00'],
    marks: [
      {'D': 2, 'N': 2},
      {'D': 2, 'N': 2},
      {'D': 2, 'N': 2},
      {'D': 2, 'N': 2},
      {'D': 2, 'N': 3},
      {'D': 2, 'N': 3},
      {'D': 2, 'N': 3},
    ],
  ),
];

const defaultShiftTemplate = 'other';

/// 排班條件頁的「套用業態範本」：只有公版、只有老闆、這家店還沒有人力也沒有班別與上班時間
bool showApplyTemplate({
  required bool isOwner,
  required bool staffingEmpty,
  required bool optionsEmpty,
}) => AppConfig.selfSignup && isOwner && staffingEmpty && optionsEmpty;
