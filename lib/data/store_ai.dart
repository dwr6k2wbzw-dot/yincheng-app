/// 店家接自己的 AI（ops 0157，公版）：選哪一家（Claude／OpenAI／Gemini）、模型、貼金鑰。
/// 金鑰存進資料庫的加密保管庫，App 永遠拿不到原文，只看得到末 4 碼和上次驗證時間。
/// 接了之後，訂位 AI 助理、送貨單辨識（之後班表照片、排班助理）都改用店家的 AI，不受平台每天次數限制。
library;

enum StoreAiProvider { anthropic, openai, gemini }

class StoreAiProviderInfo {
  const StoreAiProviderInfo({
    required this.provider,
    required this.label,
    required this.models,
    required this.keyHint,
    required this.whereToGet,
    required this.url,
    required this.site,
    required this.steps,
    required this.billing,
  });
  final StoreAiProvider provider;
  final String label;

  /// 建議的模型（第一個是預設；也可以自己打）。要能看圖：送貨單、班表照片辨識會傳照片
  final List<String> models;
  final String keyHint;
  final String whereToGet;

  /// 拿金鑰的網頁（App 裡一鍵打開）
  final String url;
  final String site;

  /// 一步一步怎麼拿（老闆 2026-12-01：「App 接 AI 要好接，不要太複雜」）
  final List<String> steps;

  /// 費用怎麼算（月費訂閱不能用，要另外儲值）
  final String billing;
}

const storeAiProviders = <StoreAiProviderInfo>[
  StoreAiProviderInfo(
    provider: StoreAiProvider.anthropic,
    label: 'Claude',
    models: ['claude-sonnet-5-5', 'claude-haiku-5-5', 'claude-opus-5-5'],
    keyHint: 'sk-ant-…',
    whereToGet: '到 console.anthropic.com 的 API Keys 建立一把',
    url: 'https://console.anthropic.com/settings/keys',
    site: 'Claude 金鑰頁',
    steps: ['登入（沒有帳號就用 Email 註冊一個）', '按「Create Key」，名字隨便取，例如「店裡 App」', '按「Copy」複製那一串 sk-ant- 開頭的字'],
    billing: '要先在同一個網站的 Billing 儲值（跟 Claude 的月費訂閱分開算）。',
  ),
  StoreAiProviderInfo(
    provider: StoreAiProvider.openai,
    label: 'GPT',
    // 2026-12-25 換過：gpt-5-mini、gpt-5 在 12/11 停用，gpt-4.1-mini 在 2027/1/14 停用；換成 OpenAI 停用公告上寫的接替型號
    models: ['gpt-6.1-terra', 'gpt-6.2-sol', 'gpt-6-luna'],
    keyHint: 'sk-…',
    whereToGet: '到 platform.openai.com 的 API keys 建立一把',
    url: 'https://platform.openai.com/api-keys',
    site: 'OpenAI 金鑰頁',
    steps: ['用 ChatGPT 的帳號登入', '按「Create new secret key」，名字隨便取，例如「店裡 App」', '按「Copy」複製那一串 sk- 開頭的字'],
    billing: '要先在同一個網站的 Billing 儲值（跟 ChatGPT Plus 的月費分開算）。',
  ),
  StoreAiProviderInfo(
    provider: StoreAiProvider.gemini,
    label: 'Gemini',
    // 2026-12-25 換過：2.5 兩個從 12/1 起 Google 自動轉到這兩個、照新的價錢算
    models: ['gemini-3.5-flash-lite', 'gemini-3.8-flash'],
    keyHint: 'AIza…',
    whereToGet: '到 aistudio.google.com 的 Get API key 建立一把',
    url: 'https://aistudio.google.com/apikey',
    site: 'Google AI Studio',
    steps: ['用 Google 帳號登入', '按「Create API key」', '按複製，那一串 AIza 開頭的字'],
    billing: '有免費額度；用超過才要綁信用卡。',
  ),
];

StoreAiProviderInfo storeAiInfo(StoreAiProvider p) =>
    storeAiProviders.firstWhere((i) => i.provider == p);

StoreAiProvider? storeAiProviderFrom(String? s) => switch (s) {
  'anthropic' => StoreAiProvider.anthropic,
  'openai' => StoreAiProvider.openai,
  'gemini' => StoreAiProvider.gemini,
  _ => null,
};

/// 這家店目前的設定（沒有＝用平台內建的 AI）
class StoreAiSetting {
  const StoreAiSetting({
    required this.provider,
    required this.model,
    required this.keyLast4,
    this.verifiedAt,
    this.lastError,
  });
  final StoreAiProvider provider;
  final String model;
  final String keyLast4;
  final DateTime? verifiedAt;
  final String? lastError;

  static StoreAiSetting? fromRow(Map<String, dynamic> r) {
    final p = storeAiProviderFrom(r['provider'] as String?);
    if (p == null) return null;
    return StoreAiSetting(
      provider: p,
      model: '${r['model'] ?? ''}',
      keyLast4: '${r['key_last4'] ?? ''}',
      verifiedAt: r['verified_at'] == null
          ? null
          : DateTime.parse(r['verified_at'] as String),
      lastError: r['last_error'] as String?,
    );
  }
}

/// 存金鑰、測試連線的結果（失敗的原因是給老闆看的中文）
class StoreAiResult {
  const StoreAiResult.ok({this.last4}) : ok = true, error = null;
  const StoreAiResult.fail(this.error) : ok = false, last4 = null;
  final bool ok;
  final String? error;
  final String? last4;
}

/// 模型名稱：英文、數字、. _ : / -（跟資料庫同一套；開頭的 models/ 拿掉）
String? storeAiModelProblem(String model) {
  final m = model.trim().replaceFirst(RegExp(r'^models/'), '');
  if (m.isEmpty) return '請選或填一個模型';
  if (m.length > 80 || !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:/-]*$').hasMatch(m)) {
    return '模型名稱只能有英文、數字和 . _ : / -';
  }
  return null;
}

/// 金鑰：整串、不能有空白（跟資料庫同一套）
String? storeAiKeyProblem(String key) {
  final k = key.trim();
  if (k.isEmpty) return '請貼上金鑰';
  if (k.length < 20 || k.length > 400 || !RegExp(r'^[!-~]+$').hasMatch(k)) {
    return '金鑰格式不對，請整串貼上（不要有空白或換行）';
  }
  return null;
}
