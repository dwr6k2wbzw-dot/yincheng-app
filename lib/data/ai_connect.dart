/// 接到我的 AI（ops 0238，老闆 2026-12-10；兩家店和公版）：讓老闆、店長在自己的 Claude／ChatGPT 裡查、改這家店。
///
/// 外面的 AI 連到掌櫃的接口（雲端程式 mcp），用掌櫃帳號登入（Supabase Auth 的 OAuth 2.1），
/// 登入時跳回 App 的同意頁（網址帶 `?authorization_id=`），老闆按允許才接上。
/// 每家店要老闆打開開關（`mcp_settings`）才能用；能查、改的範圍跟這個人在 App 裡一樣。
library;

import '../config.dart';

/// 給外面的 AI 貼的接口網址
/// 示範版沒有自己的接口：給一串看得出是範例的網址
String aiConnectUrl() => AppConfig.demo ? 'https://（開店後是你自己的網址）/functions/v1/mcp' : '${AppConfig.supabaseUrl}/functions/v1/mcp';

/// 網址上的 authorization_id（外面的 AI 要登入時，Supabase 帶過來的）；沒有回 null
String? authorizationIdOf(Uri u) {
  final id = u.queryParameters['authorization_id']?.trim();
  if (id == null || id.isEmpty || id.length > 200) return null;
  return RegExp(r'^[A-Za-z0-9_\-]+$').hasMatch(id) ? id : null;
}

/// Claude、ChatGPT 官方轉回去的網域（同意頁用來判斷要不要顯示紅字警告）
const officialAiHosts = {'claude.ai', 'claude.com', 'chatgpt.com', 'chat.openai.com'};

/// 外面的 AI 要的授權（同意頁顯示用）
class AiAuthRequest {
  const AiAuthRequest({
    required this.id,
    required this.clientName,
    required this.redirectUri,
    required this.scopes,
    this.alreadyApproved,
  });

  final String id;
  final String clientName;
  final String redirectUri;
  final List<String> scopes;

  /// 已經允許過（Supabase 直接給轉回去的網址）；null＝還沒
  final String? alreadyApproved;

  /// 轉回去的網站（給人看：claude.ai、chatgpt.com…）
  String get redirectHost => Uri.tryParse(redirectUri)?.host ?? redirectUri;

  /// 轉回去的是 Claude、ChatGPT 官方網站（https、網域完全一樣）。
  /// AI 的名字誰都能自己取（動態註冊），所以只認轉回去的網址；不是官方的，同意頁顯示紅字、要多勾一次。
  bool get isOfficial {
    final u = Uri.tryParse(redirectUri);
    if (u == null || u.scheme != 'https') return false;
    return officialAiHosts.contains(u.host.toLowerCase());
  }

  factory AiAuthRequest.fromJson(String id, Map<String, dynamic> j) {
    final client = j['client'] is Map
        ? Map<String, dynamic>.from(j['client'] as Map)
        : const <String, dynamic>{};
    final redirect = j['redirect_url'] as String?;
    return AiAuthRequest(
      id: id,
      clientName: (client['name'] as String?)?.trim().isNotEmpty == true
          ? (client['name'] as String).trim()
          : '不知道名字的 AI',
      redirectUri: (j['redirect_uri'] as String?) ?? '',
      scopes: [
        for (final s in ((j['scope'] as String?) ?? '').split(' '))
          if (s.trim().isNotEmpty) s.trim()
      ],
      alreadyApproved: j.containsKey('authorization_id') ? null : redirect,
    );
  }
}

/// 已經接上的 AI（這個帳號允許過的）
class AiGrant {
  const AiGrant(
      {required this.clientId,
      required this.name,
      required this.grantedAt,
      this.uri});
  final String clientId;
  final String name;
  final String? uri;
  final DateTime? grantedAt;

  factory AiGrant.fromJson(Map<String, dynamic> j) {
    final client = j['client'] is Map
        ? Map<String, dynamic>.from(j['client'] as Map)
        : const <String, dynamic>{};
    return AiGrant(
      clientId: (client['id'] as String?) ?? '',
      name: (client['name'] as String?)?.trim().isNotEmpty == true
          ? (client['name'] as String).trim()
          : '不知道名字的 AI',
      uri: client['uri'] as String?,
      grantedAt:
          DateTime.tryParse((j['granted_at'] as String?) ?? '')?.toLocal(),
    );
  }
}

/// 外面的 AI 用了什麼（只有老闆看得到）
class AiConnectLog {
  const AiConnectLog(
      {required this.at,
      required this.tool,
      required this.write,
      this.detail,
      this.userName = '',
      this.id,
      this.changes = 0,
      this.undoneAt});
  final DateTime at;
  final String tool;
  final bool write;
  final String? detail;
  final String userName;

  /// 這一次呼叫的編號（ops 0250；資料庫還沒更新時是 null）
  final int? id;

  /// 這一次改了幾列資料（ops 0250）
  final int changes;

  /// 老闆按「改回」的時間
  final DateTime? undoneAt;

  /// 有改到資料、可以看改了什麼、改回
  bool get hasChanges => id != null && changes > 0;

  factory AiConnectLog.fromRow(Map<String, dynamic> r) => AiConnectLog(
        at: DateTime.parse(r['created_at'] as String).toLocal(),
        tool: r['tool'] as String,
        write: r['write'] == true,
        detail: r['detail'] as String?,
        userName: (r['user_name'] as String?) ?? '',
        id: (r['id'] as num?)?.toInt(),
        changes: (r['changes'] as num?)?.toInt() ?? 0,
        undoneAt: DateTime.tryParse((r['undone_at'] as String?) ?? '')?.toLocal(),
      );

  /// 給人看的動作名稱
  String get toolLabel => aiToolLabel(tool);
}

String aiToolLabel(String tool) => switch (tool) {
      'query' => '查資料',
      'list_reservations' => '看訂位',
      'create_reservation' => '新增訂位',
      'update_reservation' => '修改訂位',
      'add_handover' => '寫交接',
      'add_reminder' => '加提醒',
      'record_revenue' => '登記營收',
      'describe_data' => '看有哪些資料',
      'read_rows' => '讀資料',
      'write_rows' => '改資料',
      'call_function' => '做 App 裡的動作',
      _ => tool,
    };

/// AI 改過的一列（ops 0250，老闆看、改回用）
class AiCallChange {
  const AiCallChange(
      {required this.id,
      required this.table,
      required this.op,
      this.oldRow,
      this.newRow,
      this.undoneAt,
      this.undoNote});
  final int id;
  final String table;

  /// INSERT／UPDATE／DELETE
  final String op;
  final Map<String, dynamic>? oldRow;
  final Map<String, dynamic>? newRow;
  final DateTime? undoneAt;
  final String? undoNote;

  /// 舊版資料庫重試成功後可能還留著第一次沒改回的原因。
  String? get pendingUndoNote => undoneAt == null ? undoNote : null;

  factory AiCallChange.fromRow(Map<String, dynamic> r) => AiCallChange(
        id: (r['id'] as num).toInt(),
        table: r['table_name'] as String,
        op: r['op'] as String,
        oldRow: r['old_row'] is Map ? Map<String, dynamic>.from(r['old_row'] as Map) : null,
        newRow: r['new_row'] is Map ? Map<String, dynamic>.from(r['new_row'] as Map) : null,
        undoneAt: DateTime.tryParse((r['undone_at'] as String?) ?? '')?.toLocal(),
        undoNote: r['undo_note'] as String?,
      );

  String get opLabel => switch (op) { 'INSERT' => '新增', 'DELETE' => '刪除', _ => '修改' };

  /// 這一列是什麼（「訂位：王先生」）
  String get title {
    final row = newRow ?? oldRow ?? const <String, dynamic>{};
    String? name;
    for (final k in const ['title', 'guest_name', 'name', 'display_name', 'item_name', 'vendor', 'body', 'mark']) {
      final v = row[k];
      if (v is String && v.trim().isNotEmpty) {
        name = v.trim();
        break;
      }
    }
    final t = aiTableLabel(table);
    return name == null ? t : '$t：${name.length > 24 ? '${name.substring(0, 24)}…' : name}';
  }

  /// 修改：改了哪幾欄（「人數 4 → 6」），最多 4 個
  List<String> get diffs {
    if (op != 'UPDATE' || oldRow == null || newRow == null) return const [];
    final out = <String>[];
    for (final k in newRow!.keys) {
      if (const {'updated_at', 'updated_by', 'created_at'}.contains(k)) continue;
      final a = oldRow![k], b = newRow![k];
      if ('$a' == '$b') continue;
      out.add('${aiColumnLabel(k)} ${_short(a)} → ${_short(b)}');
      if (out.length == 4) break;
    }
    return out;
  }

  static String _short(Object? v) {
    if (v == null || v == '') return '（空白）';
    final s = v is Map || v is List ? '…' : '$v';
    return s.length > 20 ? '${s.substring(0, 20)}…' : s;
  }
}

/// 資料表的中文（常見的；其他照原名）
String aiTableLabel(String t) => const {
      'reservations': '訂位',
      'reservation_settings': '訂位設定',
      'reservation_tables': '桌位',
      'reservation_special_days': '訂位特殊日期',
      'daily_revenue': '營收',
      'purchases': '進貨',
      'purchase_items': '進貨品項',
      'expenses': '支出',
      'expense_items': '支出項目',
      'products': '品項',
      'stock_counts': '盤點',
      'stock_count_lines': '盤點明細',
      'suppliers': '廠商',
      'vendor_contacts': '廠商資料',
      'shift_entries': '班表',
      'shift_people': '班表人員',
      'shift_requests': '指休',
      'shift_staffing': '排班人力',
      'shift_settings': '排班設定',
      'shift_mark_options': '班別',
      'handover_notes': '交接',
      'handover_items': '交接待辦',
      'work_reminders': '提醒',
      'reminder_done': '提醒完成',
      'app_notifications': '通知',
      'store_members': '成員',
      'staff_pay_rates': '薪資設定',
      'payroll_entries': '薪資',
      'payroll_months': '薪資月份',
      'attendance_punches': '打卡',
      'attendance_confirms': '出勤確認正常',
      'payable_marks': '已匯款',
      'payable_manual': '待匯款',
      'store_settings': '店家設定',
      'stores': '店家',
      'store_documents': '文件',
      'revenue_lines': '營收分類',
      'cost_categories': '進貨類別',
      'pl_accounts': '損益科目',
      'booking_profiles': '訂位頁',
      'pos_items': '菜單餐點',
      'pos_categories': '菜單分類',
      'pos_option_groups': '菜單選項',
      'pos_options': '菜單選項',
      'pos_orders': '點單',
      'pos_order_items': '點單內容',
      'pos_settings': '點單設定',
      'pos_tables': '點餐桌子',
      'pos_presets': '老樣子',
    }[t] ??
    t;

/// 欄位的中文（常見的；其他照原名）
String aiColumnLabel(String c) => const {
      'title': '標題',
      'name': '名稱',
      'guest_name': '客人',
      'party_size': '人數',
      'slot_date': '日期',
      'slot_time': '時間',
      'status': '狀態',
      'note': '備註',
      'amount': '金額',
      'qty': '數量',
      'price': '單價',
      'category': '類別',
      'vendor': '廠商',
      'mark': '班別',
      'work_date': '日期',
      'role': '身分',
      'active': '啟用',
      'detail': '內容',
      'body': '內容',
      'repeat': '重複',
      'due_date': '日期',
      'biz_date': '營業日',
      'guests': '來客數',
      'hourly_rate': '時薪',
      'monthly_salary': '月薪',
      'price_delta': '加減多少',
      'description': '說明',
      'sold_out': '賣完',
      'featured': '常用',
      'discount': '折扣',
      'total': '金額',
    }[c] ??
    c;

/// 查資料那一種的中文（紀錄的 detail 是 source）
String aiSourceLabel(String? source) => switch (source) {
      'revenue' => '營業額',
      'monthly' => '每月總表',
      'items' => '品項銷售',
      'purchases' => '進貨',
      'reservations' => '訂位',
      'shifts' => '班表',
      'payroll' => '薪資',
      'expenses' => '支出',
      'documents' => '文件',
      'vendors' => '廠商',
      'stock' => '庫存',
      'handovers' => '交接',
      'attendance' => '打卡',
      _ => source ?? '',
    };

/// 怎麼接（照 2026-12 Claude、ChatGPT 的設定畫面；老闆 2026-12-10「清楚、簡化」，2026-12-16 再簡化）。
/// 畫面第 1 步是一顆按鈕：同一下按就把網址複製起來、打開那個 AI 的設定頁；
/// `steps` 是打開之後在那個 AI 裡要做的事；`after` 是接好之後怎麼用
class AiConnectGuide {
  const AiConnectGuide(
      {required this.name, required this.steps, required this.after, required this.link});
  final String name;
  final List<String> steps;
  final String after;

  /// 第 1 步那顆按鈕直接打開的設定頁（老闆 2026-12-10「直接給連結」）
  final String link;
}

const aiConnectGuides = <AiConnectGuide>[
  AiConnectGuide(
    name: 'Claude',
    steps: [
      '在打開的頁面按「新增自訂連接器」，名稱打「掌燈」，網址貼上',
      '按「連接」，登入掌燈、按「允許」',
    ],
    after: '接好之後，手機的 Claude App 也能用，直接問：「上個月哪天生意最好？」',
    link: 'https://claude.ai/settings/connectors',
  ),
  AiConnectGuide(
    name: 'ChatGPT',
    steps: [
      '在打開的頁面按「新增」→「建立自訂 MCP 伺服器」，名稱打「掌燈」，網址貼上，驗證方式選 OAuth',
      '登入掌燈、按「允許」',
    ],
    after: '接好之後，對話時從輸入框旁的工具選單選「掌燈」再問',
    link: 'https://chatgpt.com/plugins',
  ),
];


/// 按「改回這一次」之後的提示（CR-AI-13：有沒改回的，這一次不算「已改回」，可以再按一次，只試剩下的）
String aiUndoMessage(int done, int skipped) {
  if (skipped == 0) return '已改回 $done 筆';
  if (done == 0) return '沒有改回任何一筆：$skipped 筆之後又被改過或沒辦法改回，原因寫在每一筆下面；處理好可以再按一次';
  return '已改回 $done 筆，$skipped 筆沒有動（原因寫在每一筆下面）；處理好可以再按一次，只會改回剩下的';
}
