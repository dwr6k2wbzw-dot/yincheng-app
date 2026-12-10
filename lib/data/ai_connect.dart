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
      this.userName = ''});
  final DateTime at;
  final String tool;
  final bool write;
  final String? detail;
  final String userName;

  factory AiConnectLog.fromRow(Map<String, dynamic> r) => AiConnectLog(
        at: DateTime.parse(r['created_at'] as String).toLocal(),
        tool: r['tool'] as String,
        write: r['write'] == true,
        detail: r['detail'] as String?,
        userName: (r['user_name'] as String?) ?? '',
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
      _ => tool,
    };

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

/// 怎麼接（照 2026-12 Claude、ChatGPT 的設定畫面）
const aiConnectSteps = <(String, List<String>)>[
  (
    'Claude',
    [
      '打開 claude.ai 或 Claude App →「設定」→「連接器」',
      '按「新增自訂連接器」，名稱打「掌櫃」，網址貼上面那一串',
      '按「連接」，跳出掌櫃的登入頁，登入後按「允許」',
      '回到 Claude 對話，直接問「上個月哪天生意最好？」',
    ]
  ),
  (
    'ChatGPT',
    [
      'ChatGPT Pro 只能查；Business、Enterprise 才能新增訂位、登記營收',
      '「設定」→「應用程式」（或「連接器」）→ 建立，網址貼上面那一串',
      '跳出掌櫃的登入頁，登入後按「允許」',
    ]
  ),
];
