// 訂位頁共用：Supabase 公開函式（只能看剩餘名額、訂位、用取消碼取消；0050）
window.YC = {
  url: 'https://yfulcyeoqavqarpfnznw.supabase.co',
  key: 'sb_publishable_qRkNUf71em4UTxNaUuJ4DA_iu_KyN6Y', // 公開金鑰（publishable），本來就放在網頁裡
  async rpc(fn, args, expectedArrival) {
    let r;
    try {
      r = await fetch(this.url + '/rest/v1/rpc/' + fn, {
        method: 'POST',
        headers: { apikey: this.key, 'Content-Type': 'application/json',
          ...(expectedArrival ? { 'X-Client-Info': 'yc-book/' + expectedArrival } : {}) },
        body: JSON.stringify(args),
      });
    } catch (_) {
      // 手機斷線、訊號不好：瀏覽器丟的是英文訊息，換成看得懂的
      const e = new Error('連線失敗，請稍後再試');
      e.net = true;  // 不知道有沒有送到（GPT CR-BK-06）
      throw e;
    }
    const body = await r.json().catch(() => null);
    if (!r.ok) {
      const e = new Error((body && body.message) || '連線失敗，請稍後再試');
      e.code = body && body.code;
      // 沒有資料庫的回覆（閘道逾時等）：一樣不知道有沒有送到
      if (r.status >= 500 || r.status === 408 || !body || !body.message) e.net = true;
      throw e;
    }
    // 閘道回 200 但內容被截斷、沒有取消碼，也無法確定是否已經成立。
    if (fn === 'book_reservation' && (!body || typeof body.token !== 'string' || !body.token.trim() ||
        !body.date || !body.time || !Number.isInteger(body.party) || !body.name)) {
      throw Object.assign(new Error('無法確認訂位結果'), { net: true });
    }
    return body;
  },
  // 寄確認信／取消信（失敗不影響訂位本身）。回 true＝寄了、'sending'＝正在寄（資料庫那邊先寄了，還沒寄完）、false＝沒寄成
  async mail(token, kind) {
    try {
      const r = await fetch(this.url + '/functions/v1/reservation-email', {
        method: 'POST',
        headers: { apikey: this.key, 'Content-Type': 'application/json' },
        body: JSON.stringify({ token, kind }),
      });
      if (!r.ok) return false;
      // 函式沒寄（skipped）也回 200：只有之前真的寄過（sent）才算寄到，不然成功頁會說已經寄出（GPT CR-BK-22）
      const b = await r.json().catch(() => ({}));
      return b && b.skipped && !b.sent ? (b.sending ? 'sending' : false) : true;
    } catch (e) { return false; }
  },
  // 機器人驗證（ops 0146）：拿 Turnstile 的 token 換一張訂位通行證；換不到就丟錯（訊息由訂位頁照語言顯示）
  async captcha(slug, token) {
    let r;
    try {
      r = await fetch(this.url + '/functions/v1/booking-captcha', {
        method: 'POST',
        headers: { apikey: this.key, 'Content-Type': 'application/json' },
        body: JSON.stringify({ slug, token }),
      });
    } catch (_) { throw new Error('連線失敗，請稍後再試'); }
    const body = await r.json().catch(() => null);
    if (!r.ok || !body || !body.pass) throw new Error('CAPTCHA_REQUIRED');
    return body.pass;
  },
  week: ['日', '一', '二', '三', '四', '五', '六'],
  // 客人真的要來的那一天（GPT CR-BK-05）：訂位的日期是營業日，換日時間（這家店自己設，沒給照 06:00）前的時段是隔天凌晨
  arrival(iso, t, cutoff) {
    if (!iso || !t || t >= (cutoff || '06:00')) return iso;
    return new Date(Date.parse(iso + 'T00:00:00Z') + 864e5).toISOString().slice(0, 10);
  },
  dateLabel(iso) {
    const d = new Date(iso + 'T00:00:00');
    return (d.getMonth() + 1) + '/' + d.getDate() + '（週' + this.week[d.getDay()] + '）';
  },
  // 訂位頁內建的圖（logo、封面照，例 logo-xcw.png）加上這一版的版本號（部署時寫在 YC_V），網頁一換新手機就不會用到舊圖；
  // 老闆自己上傳的圖（ops 0145：{店的 id}/logo-xxxx.png）放在公開檔案區 booking-assets，換成那裡的網址
  // （每次換圖都是新檔名，不用版本號）；其他 https 網址原樣不動（Codex 審查）
  asset(f) {
    if (/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/(logo|hero)-[a-z0-9]{6,40}\.(png|jpe?g|webp)$/.test(f)) {
      return this.url + '/storage/v1/object/public/booking-assets/' + f;
    }
    if (/^[a-z0-9][a-z0-9-]*\.(png|jpe?g|webp)$/.test(f)) return f + (window.YC_V ? '?v=' + window.YC_V : '');
    return /^https:\/\/[^\s"'<>]+$/.test(f) ? f : '';  // 只收圖檔名和 https 網址（資安檢查 2026-12-22）
  },
  // 訂位頁配色（ops 0214，修改清單 #54）：店家在 App「訂位頁的樣子」選的；沒選、不認得＝黑金（原本的樣子）。
  // 記在這支手機上，下次打開同一家店的訂位頁第一個畫面就是對的顏色（<head> 裡先套，見 index.html）
  themes: { light: '#F4EFE6', forest: '#111A16', wine: '#170D10' },
  applyTheme(slug, t) {
    const h = document.documentElement, bg = Object.prototype.hasOwnProperty.call(this.themes, t) ? this.themes[t] : null;
    for (const k of Object.keys(this.themes)) h.classList.remove('bt-' + k);
    if (bg) h.classList.add('bt-' + t);
    const m = document.querySelector('meta[name="theme-color"]');
    if (m) m.content = bg || '#0A0A09';
    try { if (slug) { if (bg) localStorage.setItem('yc_bt:' + slug, t); else localStorage.removeItem('yc_bt:' + slug); } } catch (_) {}
  },
  // 撥號連結：分機（#12、轉 12、分機 12、ext 12）用「,」隔開，接通後停一下再按；原本黏在號碼後面，會打到別的地方
  tel(p) {
    const s = String(p), at = s.search(/[#＃轉分eE]/), d = (x) => x.replace(/[^0-9+]/g, '');
    const ext = at < 0 ? '' : d(s.slice(at));
    return 'tel:' + d(at < 0 ? s : s.slice(0, at)) + (ext ? ',' + ext : '');
  },
  esc(s) { return String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c])); },
};
