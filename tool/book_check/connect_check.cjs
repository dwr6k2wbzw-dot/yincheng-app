// 接到我的 AI 的同意頁（tool/connect）：登入、官方網址／假冒的紅字、不是老闆店長、允許後回到 AI、過期、之前允許過
// 用法：python3 tool/connect/build.py /tmp/cn/connect https://abc.supabase.co sb_publishable_x 掌櫃 https://example.com/app/
//       python3 tool/connect/build.py /tmp/cn/connect-cf https://abc.supabase.co sb_publishable_x 掌櫃 https://example.com/app/ 0x4AAAAtest
//       cd /tmp/cn && python3 -m http.server 8767 &   然後 node tool/book_check/connect_check.cjs（PORT= 可改埠號）
const { chromium } = require('playwright');
const port = process.env.PORT || 8767;
const base = `http://localhost:${port}/connect/`;
const baseCf = `http://localhost:${port}/connect-cf/`; // 有設 Turnstile site key 的那一份
let pass = 0, fail = 0;
const check = (name, got, want) => { const y = JSON.stringify(got) === JSON.stringify(want); y ? pass++ : fail++; console.log((y ? 'PASS ' : 'FAIL ') + name + (y ? '' : '  got=' + JSON.stringify(got) + ' want=' + JSON.stringify(want))); };
const json = (r, status, body) => r.fulfill({ status, contentType: 'application/json', body: JSON.stringify(body) });
const tok = { access_token: 'AT', refresh_token: 'RT', expires_in: 3600, user: { id: 'u1', email: 'boss@test.tw' } };

async function open(opts) {
  const o = Object.assign({ redirect: 'https://claude.ai/api/mcp/auth_callback', role: 'owner', auth: 200, consent: [], logged: false, logins: [] }, opts);
  const b = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME, args: ['--no-sandbox'] } : {});
  const p = await b.newPage({ viewport: { width: 390, height: 844 }, locale: 'zh-TW' });
  if (o.logged) await p.addInitScript(() => { localStorage.setItem('zc_session:https://abc.supabase.co', JSON.stringify({ access_token: 'AT', refresh_token: 'RT', expires_at: Date.now() + 3e6, email: 'boss@test.tw', uid: 'u1' })); });
  await p.route('**/auth/v1/token?grant_type=password', async (r) => {
    const b2 = JSON.parse(r.request().postData());
    o.logins.push(b2);
    b2.password === 'right' ? json(r, 200, tok) : json(r, 400, { error_code: 'invalid_credentials' });
  });
  await p.route('**/auth/v1/oauth/authorizations/*', (r) => {
    if (o.auth === 404) return json(r, 404, { error_code: 'oauth_authorization_not_found' });
    if (o.already) return json(r, 200, { redirect_url: 'https://claude.ai/api/mcp/auth_callback?code=old' });
    json(r, 200, { authorization_id: 'aid1', redirect_uri: o.redirect, client: { id: 'c1', name: o.name || 'Claude' }, scope: 'openid email' });
  });
  await p.route('**/auth/v1/oauth/authorizations/*/consent', (r) => {
    o.consent.push([r.request().headers().authorization, JSON.parse(r.request().postData()).action]);
    json(r, 200, { redirect_url: o.redirect + '?code=xyz&state=s' });
  });
  await p.route('**/auth/v1/user', (r) => o.userDown ? json(r, 503, { msg: 'down' })
    : json(r, 200, { id: 'u1', email: 'boss@test.tw', user_metadata: o.mustReset || o.resetLater && o.consent.length === 0 && o.userCalls++ > 0 ? { must_reset_password: true } : {} }));
  await p.route('https://challenges.cloudflare.com/**', (r) => r.fulfill({ status: 200, contentType: 'application/javascript',
    body: 'window.turnstile={render:function(el,o){setTimeout(function(){o.callback("cf-token")},10);return 1},remove:function(){}};window.zcCaptchaReady&&window.zcCaptchaReady();' }));
  await p.route('**/rest/v1/store_members*', (r) => json(r, 200, o.role ? [{ role: o.role, stores: { name: '示範酒吧' } }] : []));
  await p.route(/^https:\/\/(claude\.ai|evil\.example\.com)\//, (r) => r.fulfill({ status: 200, contentType: 'text/html', body: '<p>back</p>' }));
  await p.goto((o.cf ? baseCf : base) + (o.aid === false ? '' : '?authorization_id=aid1'), { waitUntil: 'load' });
  await p.waitForTimeout(300);
  return { b, p, o };
}
const vis = (p, id) => p.evaluate((i) => { const e = document.getElementById(i); return !!e && !e.hidden && e.getClientRects().length > 0; }, id);
const txt = (p, id) => p.evaluate((i) => document.getElementById(i).textContent, id);
const dis = (p, id) => p.evaluate((i) => document.getElementById(i).disabled, id);

(async () => {
  // 沒帶 authorization_id
  let { b, p } = await open({ aid: false });
  check('沒有授權代碼：說明這頁是做什麼的', await txt(p, 'msg-title'), '這一頁是給 AI 接上用的');
  check('品牌名稱', await txt(p, 'brand'), '掌櫃');
  await b.close();

  // 還沒登入 → 登入頁；密碼錯 → 中文訊息；對了 → 同意畫面
  ({ b, p } = await open({}));
  check('還沒登入：先登入', await vis(p, 'v-login'), true);
  await p.fill('#email', 'boss@test.tw'); await p.fill('#password', 'wrong'); await p.click('#login-btn'); await p.waitForTimeout(200);
  check('密碼錯：中文訊息', await txt(p, 'login-err'), 'Email 或密碼不對');
  await p.fill('#password', 'right'); await p.click('#login-btn'); await p.waitForTimeout(300);
  check('登入後：同意畫面', await vis(p, 'v-consent'), true);
  check('標題寫 AI 的名字', await txt(p, 'c-title'), '「Claude」想接上你的帳號');
  check('官方網址：沒有紅字', await vis(p, 'c-warn'), false);
  check('官方網址：可以直接按允許', await dis(p, 'c-yes'), false);
  check('寫用哪個帳號登入', await txt(p, 'who-email'), '用 boss@test.tw 登入・');
  check('密碼欄清掉', await p.inputValue('#password'), '');
  await p.screenshot({ path: '/tmp/connect_ok.png', fullPage: true });
  await b.close();

  // 允許 → 帶著通行證送出 → 回到 AI 那邊
  let r = await open({ logged: true });
  await r.p.click('#c-yes'); await r.p.waitForURL(/claude\.ai/, { timeout: 5000 }).catch(() => {});
  check('允許：送出 approve、帶登入的通行證', r.o.consent, [['Bearer AT', 'approve']]);
  check('允許：回到 AI 那邊（帶 code）', r.p.url(), 'https://claude.ai/api/mcp/auth_callback?code=xyz&state=s');
  await r.b.close();

  // 不允許
  r = await open({ logged: true });
  await r.p.click('#c-no'); await r.p.waitForURL(/claude\.ai/, { timeout: 5000 }).catch(() => {});
  check('不允許：送出 deny', r.o.consent, [['Bearer AT', 'deny']]);
  await r.b.close();

  // 攻擊：名字叫 Claude、網址不是官方 → 紅字，勾了才能按
  ({ b, p } = await open({ logged: true, redirect: 'https://evil.example.com/cb' }));
  check('假冒：紅字', await vis(p, 'c-warn'), true);
  check('假冒：寫出要回到哪個網址', (await txt(p, 'c-warn-text')).includes('evil.example.com'), true);
  check('假冒：還不能按允許', await dis(p, 'c-yes'), true);
  await p.click('#c-sure');
  check('假冒：勾了才能按', await dis(p, 'c-yes'), false);
  await p.screenshot({ path: '/tmp/connect_warn.png', fullPage: true });
  await b.close();
  ({ b, p } = await open({ logged: true, redirect: 'http://claude.ai/cb' }));
  check('攻擊：http 的 claude.ai 也算不是官方', await vis(p, 'c-warn'), true);
  await b.close();
  ({ b, p } = await open({ logged: true, redirect: 'https://claude.ai.evil.com/cb' }));
  check('攻擊：claude.ai.evil.com 不是官方', await vis(p, 'c-warn'), true);
  await b.close();

  // 不是老闆、店長
  ({ b, p } = await open({ logged: true, role: 'staff' }));
  check('員工：沒有允許按鈕', await vis(p, 'c-yes'), false);
  check('員工：說明不能接', await txt(p, 'c-err'), '你在每家店都不是老闆或店長，不能接。');
  check('員工：還是可以不允許', await vis(p, 'c-no'), true);
  await b.close();

  // 過期、之前允許過
  ({ b, p } = await open({ logged: true, auth: 404 }));
  check('過期：說要重新連接', await txt(p, 'msg-title'), '這次連接已經失效');
  await b.close();
  r = await open({ logged: true, already: true });
  await r.p.waitForURL(/claude\.ai/, { timeout: 5000 }).catch(() => {});
  check('之前允許過：直接回去', r.p.url(), 'https://claude.ai/api/mcp/auth_callback?code=old');
  await r.b.close();

  // 帳號要先換密碼（被重設過）：不能接（Codex P2）
  ({ b, p } = await open({ logged: true, mustReset: true }));
  check('要先換密碼：不能接', [await txt(p, 'msg-title'), await vis(p, 'v-consent')], ['要先換密碼', false]);
  await b.close();

  // 讀不到帳號資料（503）：停下來，不給允許（Codex P2）
  ({ b, p } = await open({ logged: true, userDown: true }));
  check('帳號資料讀不到：不顯示同意畫面', [await txt(p, 'msg-title'), await vis(p, 'v-consent')], ['連不上', false]);
  await b.close();
  // 打開時正常，按允許前被重設密碼：不送出
  r = await open({ logged: true, resetLater: true, userCalls: 0 });
  await r.p.click('#c-yes'); await r.p.waitForTimeout(300);
  check('按允許前被重設密碼：不送出、說要先換密碼', [r.o.consent.length, await txt(r.p, 'msg-title')], [0, '要先換密碼']);
  await r.b.close();

  // 沒設 Turnstile：登入不帶驗證；有設：先驗證，token 帶在登入裡（Codex P2）
  r = await open({});
  await r.p.fill('#email', 'boss@test.tw'); await r.p.fill('#password', 'right'); await r.p.click('#login-btn'); await r.p.waitForTimeout(300);
  check('沒設驗證：登入不帶 token', r.o.logins.map((x) => x.gotrue_meta_security || null), [null]);
  await r.b.close();
  r = await open({ cf: true });
  await r.p.fill('#email', 'boss@test.tw'); await r.p.fill('#password', 'right'); await r.p.click('#login-btn'); await r.p.waitForTimeout(500);
  check('有設驗證：登入帶 captcha_token', r.o.logins.map((x) => x.gotrue_meta_security || null), [{ captcha_token: 'cf-token' }]);
  check('有設驗證：登入後到同意畫面', await vis(r.p, 'v-consent'), true);
  await r.b.close();

  // 換帳號
  ({ b, p } = await open({ logged: true }));
  await p.click('#switch');
  check('換帳號：回到登入、清掉記住的登入', [await vis(p, 'v-login'), await p.evaluate(() => Object.keys(localStorage).filter((k) => k.startsWith('zc_session')).length)], [true, 0]);
  await b.close();

  // 怪的授權代碼不送出去
  ({ b, p } = await open({ aid: false }));
  await p.goto(base + '?authorization_id=../../x', { waitUntil: 'load' }); await p.waitForTimeout(200);
  check('怪的授權代碼：當作沒有', await txt(p, 'msg-title'), '這一頁是給 AI 接上用的');
  await b.close();

  console.log(`\n${pass} pass / ${fail} fail`);
  process.exit(fail ? 1 : 0);
})();
