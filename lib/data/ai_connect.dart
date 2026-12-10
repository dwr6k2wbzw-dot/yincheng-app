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

/// 怎麼接（照 2026-12 Claude、ChatGPT 的設定畫面；老闆 2026-12-10「清楚、簡化」）。
/// 第 1 步一律是複製網址（畫面在那一步放複製按鈕）；最後一句是接好之後怎麼用
class AiConnectGuide {
  const AiConnectGuide(
      {required this.name, required this.steps, required this.after, required this.link, required this.linkLabel});
  final String name;
  final List<String> steps;
  final String after;

  /// 第 2 步下面那顆按鈕直接打開的設定頁（老闆 2026-12-10「直接給連結」）
  final String link;
  final String linkLabel;
}

const aiConnectGuides = <AiConnectGuide>[
  AiConnectGuide(
    name: 'Claude',
    steps: [
      '複製上面的網址',
      '按下面的按鈕打開 Claude 的連接器設定（Claude App 裡加不了，要在瀏覽器）→「新增自訂連接器」，名稱打「掌櫃」、貼上網址',
      '按「連接」，登入掌櫃、按「允許」',
    ],
    after: '接好之後，手機的 Claude App 也能用，直接問：「上個月哪天生意最好？」',
    link: 'https://claude.ai/settings/connectors',
    linkLabel: '打開 Claude 連接器設定',
  ),
  AiConnectGuide(
    name: 'ChatGPT',
    steps: [
      '複製上面的網址',
      '按下面的按鈕打開 ChatGPT 的外掛程式頁（ChatGPT App 裡加不了，要在瀏覽器）→「新增」→「建立自訂 MCP 伺服器」，名稱打「掌櫃」、貼上網址、驗證方式選 OAuth',
      '登入掌櫃、按「允許」',
    ],
    after: '對話時從輸入框旁的工具選單選「掌櫃」再問',
    link: 'https://chatgpt.com/plugins',
    linkLabel: '打開 chatgpt.com/plugins',
  ),
];
