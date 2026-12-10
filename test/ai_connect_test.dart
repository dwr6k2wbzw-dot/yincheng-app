import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/ai_connect.dart';

// 接到我的 AI（ops 0238，老闆 2026-12-10）
void main() {
  test('網址上的 authorization_id：只收英數、底線、減號', () {
    expect(authorizationIdOf(Uri.parse('https://x/saas/?authorization_id=abc-123_X')), 'abc-123_X');
    expect(authorizationIdOf(Uri.parse('https://x/?auto=1')), isNull);
    expect(authorizationIdOf(Uri.parse('https://x/?authorization_id=')), isNull);
    expect(authorizationIdOf(Uri.parse('https://x/?authorization_id=a%2F..%2Fb')), isNull);
    expect(authorizationIdOf(Uri.parse('https://x/?authorization_id=${'a' * 201}')), isNull);
  });

  test('連接網址是這個環境的雲端程式 mcp', () {
    expect(aiConnectUrl(), endsWith('/functions/v1/mcp'));
  });

  test('同意頁讀 Supabase 回的內容；已經允許過的直接給回去的網址', () {
    final r = AiAuthRequest.fromJson('aid', {
      'authorization_id': 'aid',
      'redirect_uri': 'https://claude.ai/api/mcp/auth_callback',
      'client': {'id': 'c1', 'name': 'Claude', 'uri': 'https://claude.ai'},
      'scope': 'openid email',
    });
    expect(r.clientName, 'Claude');
    expect(r.redirectHost, 'claude.ai');
    expect(r.scopes, ['openid', 'email']);
    expect(r.alreadyApproved, isNull);

    final again = AiAuthRequest.fromJson('aid', {'redirect_url': 'https://claude.ai/cb?code=x'});
    expect(again.alreadyApproved, 'https://claude.ai/cb?code=x');
    expect(again.clientName, '不知道名字的 AI');
  });

  test('已接上的 AI', () {
    final g = AiGrant.fromJson({
      'client': {'id': 'c1', 'name': ' ChatGPT '},
      'scopes': ['email'],
      'granted_at': '2026-12-10T05:00:00Z',
    });
    expect(g.clientId, 'c1');
    expect(g.name, 'ChatGPT');
    expect(g.grantedAt, isNotNull);
    expect(AiGrant.fromJson({'client': {'id': 'c2'}}).name, '不知道名字的 AI');
  });

  test('紀錄：動作、查了什麼的中文', () {
    final l = AiConnectLog.fromRow({
      'created_at': '2026-12-10T05:00:00Z',
      'tool': 'create_reservation',
      'write': true,
      'detail': null,
      'user_name': '阿本',
    });
    expect(l.toolLabel, '新增訂位');
    expect(l.write, isTrue);
    expect(aiToolLabel('record_revenue'), '登記營收');
    expect(aiSourceLabel('payroll'), '薪資');
    expect(aiSourceLabel('weird'), 'weird');
  });

  test('官方網址：只認 https、網域完全一樣', () {
    AiAuthRequest r(String u) => AiAuthRequest(id: 'a', clientName: 'Claude', redirectUri: u, scopes: const []);
    expect(r('https://claude.ai/api/mcp/auth_callback').isOfficial, isTrue);
    expect(r('https://chatgpt.com/connector_platform_oauth_redirect').isOfficial, isTrue);
    expect(r('https://CLAUDE.AI/cb').isOfficial, isTrue);
    expect(r('http://claude.ai/cb').isOfficial, isFalse);
    expect(r('https://claude.ai.evil.com/cb').isOfficial, isFalse);
    expect(r('https://evil-claude.ai/cb').isOfficial, isFalse);
    expect(r('https://x.claude.ai/cb').isOfficial, isFalse);
    expect(r('http://localhost:3000/cb').isOfficial, isFalse);
    expect(r('').isOfficial, isFalse);
  });
}
