import '../widgets/format.dart';
import 'booking_profile.dart';
import 'shift_planner.dart';

/// AI 設定助理的一項建議：訂位（ops 0147：text／min_spend／langs／day）、
/// 排班（ops 0154：staffing／staffing_day／setting／rule）、掌櫃客服修正（ops 0269：item_category／account_category；ops 0271：revenue_date）。原樣（[raw]）送回資料庫套用，畫面只用來顯示。
class AssistChange {
  const AssistChange(this.raw);
  final Map<String, dynamic> raw;
  String get op => raw['op'] as String? ?? '';

  /// 這一項把哪一天從開放改成不開放（不是＝null）：套用前要先看那天有沒有客人已經訂了（ops 0362）
  DateTime? get closesDay => op == 'day' && (raw['after'] as Map?)?['closed'] == true && (raw['before'] as Map?)?['closed'] != true
      ? DateTime.tryParse('${raw['date']}')
      : null;

  static const fieldNames = {
    'title': '大標',
    'short_name': '簡稱',
    'intro': '介紹',
    'address_i18n': '地址',
    'directions_i18n': '交通說明',
    'min_spend_text': '低消說明',
  };

  // 排班（ops 0154）
  static const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];
  static const settingNames = {
    'request_deadline': '填班截止日',
    'prefer_run': '盡量不連上',
    'off_per_day': '同一天最多幾位指休',
    'off_month_max': '每人每月最多指休',
  };
  static const ruleNames = {
    'month_off': '每月休幾天',
    'min_shifts': '每月最少上幾天',
    'max_shifts': '每月最多上幾天',
    'max_consecutive': '最多連上幾天',
    'no_weekdays': '固定不排的星期',
  };

  /// 這一項在改什麼（例：「介紹（English）」「12/5（週五）」）
  String get label {
    switch (op) {
      case 'text':
        final lang = BookingProfile.langNames[raw['lang']] ?? '${raw['lang']}';
        return '${fieldNames[raw['field']] ?? raw['field']}（$lang）';
      case 'min_spend':
        return '每人低消';
      case 'langs':
        return '訂位頁的語言';
      case 'day':
        return dayLabel(raw['date'] as String? ?? '');
      case 'staffing':
        final w = raw['weekday'];
        return w is int && w >= 1 && w <= 7 ? '每週${_weekdays[w - 1]}要幾人' : '每天要幾人';
      case 'staffing_day':
        return '${dayLabel(raw['date'] as String? ?? '')}要幾人';
      case 'setting':
        return settingNames[raw['field']] ?? '${raw['field']}';
      case 'rule':
        return '${raw['person_name'] ?? ''}・${ruleNames[raw['field']] ?? raw['field']}';
      // 掌櫃客服修正（ops 0269）：一筆支出、一個會計科目的預設大項
      case 'item_category':
        final m = raw['month'];
        final when = m is String && m.length >= 7
            ? '${int.tryParse(m.substring(0, 4)) ?? ''} 年 ${int.tryParse(m.substring(5, 7)) ?? ''} 月'
            : '每月固定';
        return '${raw['name'] ?? ''}（$when）';
      case 'account_category':
        return '科目「${raw['name'] ?? ''}」預設大項';
      // 第 2 階段 B（ops 0271）：一天的營收記錯日期，整筆移到正確的那天（金額、來客數不變）
      case 'revenue_date':
        final amt = raw['amount'];
        final refund = raw['refund'];
        final net = raw['net'];
        final g = raw['guests'];
        return [
          '營收的日期',
          if (amt is num) '${money.format(amt)} 元',
          if (refund is num && refund != 0 && net is num) '退款 ${money.format(refund)} 元・淨額 ${money.format(net)} 元',
          if (g is num && g > 0) '來客 ${g.toInt()} 位',
        ].join('・');
      default:
        return op;
    }
  }

  String get beforeText => _show(raw['before']);
  String get afterText => _show(raw['after']);

  String _show(Object? v) {
    switch (op) {
      case 'text':
        return v is String && v.isNotEmpty ? v : '（沒有）';
      case 'min_spend':
        return v is num ? '${v.toInt()} 元' : '（不顯示）';
      case 'langs':
        return v is List
            ? v.map((l) => BookingProfile.langNames[l] ?? '$l').join('、')
            : '';
      case 'day':
        if (v is Map && v['closed'] == true) {
          final note = v['note'];
          return note is String && note.isNotEmpty ? '整天不開放（$note）' : '整天不開放';
        }
        return '照平常開放';
      case 'staffing':
        if (v is Map) {
          final full = v['min_full'];
          return '${v['need']} 人${full is num && full > 0 ? '（正職至少 $full）' : ''}';
        }
        return '（沒設）';
      case 'staffing_day':
        return v is Map ? '${v['need']} 人' : '照星期的人數';
      case 'setting':
        // 空白的意思要跟排班實際算法一致（Codex P2）
        if (v == null) {
          return raw['field'] == 'prefer_run' ? '不設（只看每個人的最多連上幾天）' : '不限';
        }
        return switch (raw['field']) {
          'request_deadline' => '每月 $v 號',
          'off_per_day' => '$v 位',
          _ => '$v 天',
        };
      case 'rule':
        if (raw['field'] == 'no_weekdays') {
          return v is List && v.isNotEmpty
              ? v.map((d) => d is int && d >= 1 && d <= 7 ? '週${_weekdays[d - 1]}' : '$d').join('、')
              : '（沒有）';
        }
        // 空白＝排班照預設算（shift_auto_plan_screen）：最多連上 6 天、休幾天照當月應休、最少／最多天數不設限
        if (v == null) {
          return switch (raw['field']) {
            'max_consecutive' => '$defaultMaxConsecutive 天（預設）',
            'month_off' => '照當月應休（沒填約每月 9 天）',
            'min_shifts' => '沒有下限',
            'max_shifts' => '沒有上限',
            _ => '不限',
          };
        }
        final n = v is num && v == v.roundToDouble() ? v.toInt() : v;
        return '$n 天';
      case 'item_category':
      case 'account_category':
        return fixCategoryNames[v] ?? '$v';
      case 'revenue_date':
        return v is String ? dayLabel(v) : '$v';
      default:
        return '$v';
    }
  }

  /// 支出的大項（老闆 2026-12-15 下午：大項叫租金，只有房租那筆叫房租）
  static const fixCategoryNames = {'rent': '租金', 'payroll': '人事', 'misc': '雜項'};

  static String dayLabel(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    const w = ['一', '二', '三', '四', '五', '六', '日'];
    return '${d.month}/${d.day}（週${w[d.weekday - 1]}）';
  }
}

/// AI 回覆：一兩句話＋建議（可能沒有）＋做不到的原因
class AssistReply {
  const AssistReply(
      {required this.reply, this.changes = const [], this.skipped = const []});
  final String reply;
  final List<AssistChange> changes;
  final List<String> skipped;
  factory AssistReply.fromJson(Map<String, dynamic> j) => AssistReply(
        reply: j['reply'] as String? ?? '',
        changes: [
          for (final c in (j['changes'] as List? ?? const []))
            if (c is Map) AssistChange(Map<String, dynamic>.from(c)),
        ],
        skipped: [for (final s in (j['skipped'] as List? ?? const [])) '$s'],
      );
}

/// 套用過的一筆。改回時，已過去的訂位日期會跳過。
class AssistRecord {
  const AssistRecord(
      {required this.id,
      required this.appliedAt,
      this.request,
      required this.changes,
      this.undoneAt,
      this.undoSkipped = const []});
  final String id;
  final DateTime appliedAt;
  final String? request;
  final List<AssistChange> changes;
  final DateTime? undoneAt;
  final List<String> undoSkipped;
  bool get partiallyUndone => undoneAt != null && undoSkipped.isNotEmpty;
  factory AssistRecord.fromRow(Map<String, dynamic> r) => AssistRecord(
        id: r['id'] as String,
        appliedAt: DateTime.parse(r['applied_at'] as String).toLocal(),
        request: r['request'] as String?,
        changes: [
          for (final c in (r['changes'] as List? ?? const []))
            if (c is Map) AssistChange(Map<String, dynamic>.from(c)),
        ],
        undoneAt: r['undone_at'] == null
            ? null
            : DateTime.parse(r['undone_at'] as String).toLocal(),
        undoSkipped: [
          for (final d in (r['undo_skipped'] as List? ?? const []))
            if (d is String) d,
        ],
      );
}

/// 對話裡的一則
class AssistTurn {
  AssistTurn.user(this.text)
      : fromUser = true,
        reply = null;
  AssistTurn.ai(AssistReply r)
      : fromUser = false,
        text = r.reply,
        reply = r;
  final bool fromUser;
  final String text;
  final AssistReply? reply;

  /// 建議卡片的狀態：null＝還沒決定、true＝套用了、false＝不用
  bool? applied;
}


/// booking_assist_undo 回的 {"skipped": ["2026-12-18", …]}（ops 0309 CR-AI-25：過去的日子沒辦法改回，其他照常改回）。
/// 沒有跳過、資料庫還沒更新（回空的）→ null
String? bookingUndoNote(Object? r) {
  final skipped = r is Map && r['skipped'] is List ? [for (final x in r['skipped'] as List) x.toString()] : const <String>[];
  if (skipped.isEmpty) return null;
  final days = [
    for (final d in skipped)
      if (DateTime.tryParse(d) case final t?) '${t.month}/${t.day}' else d
  ];
  return '其他都改回去了；${days.join('、')} 已經過去，沒辦法改回';
}
