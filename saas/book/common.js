window.YC = {
  url: 'https://jturaszyuupfxtsehuxw.supabase.co',
  key: 'sb_publishable_HdhjoAtSnj5LIUt8bHQ-vQ_V15Px36t',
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
      const e = new Error('連線失敗，請稍後再試');
      e.net = true;
      throw e;
    }
    const body = await r.json().catch(() => null);
    if (!r.ok) {
      const e = new Error((body && body.message) || '連線失敗，請稍後再試');
      e.code = body && body.code;
      if (r.status >= 500 || r.status === 408 || !body || !body.message) e.net = true;
      throw e;
    }
    if (fn === 'book_reservation' && (!body || typeof body.token !== 'string' || !body.token.trim() ||
        !body.date || !body.time || !Number.isInteger(body.party) || !body.name)) {
      throw Object.assign(new Error('無法確認訂位結果'), { net: true });
    }
    return body;
  },
  async mail(token, kind) {
    try {
      const r = await fetch(this.url + '/functions/v1/reservation-email', {
        method: 'POST',
        headers: { apikey: this.key, 'Content-Type': 'application/json' },
        body: JSON.stringify({ token, kind }),
      });
      if (!r.ok) return false;
      const b = await r.json().catch(() => ({}));
      return b && b.skipped && !b.sent ? (b.sending ? 'sending' : false) : true;
    } catch (e) { return false; }
  },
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
  arrival(iso, t, cutoff) {
    if (!iso || !t || t >= (cutoff || '06:00')) return iso;
    return new Date(Date.parse(iso + 'T00:00:00Z') + 864e5).toISOString().slice(0, 10);
  },
  dateLabel(iso) {
    const d = new Date(iso + 'T00:00:00');
    return (d.getMonth() + 1) + '/' + d.getDate() + '（週' + this.week[d.getDay()] + '）';
  },
  asset(f) {
    if (/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/(logo|hero)-[a-z0-9]{6,40}\.(png|jpe?g|webp)$/.test(f)) {
      return this.url + '/storage/v1/object/public/booking-assets/' + f;
    }
    if (/^[a-z0-9][a-z0-9-]*\.(png|jpe?g|webp)$/.test(f)) return f + (window.YC_V ? '?v=' + window.YC_V : '');
    return /^https:\/\/[^\s"'<>]+$/.test(f) ? f : '';
  },
  themes: { light: '#F4EFE6', forest: '#111A16', wine: '#170D10' },
  applyTheme(slug, t) {
    const h = document.documentElement, bg = Object.prototype.hasOwnProperty.call(this.themes, t) ? this.themes[t] : null;
    for (const k of Object.keys(this.themes)) h.classList.remove('bt-' + k);
    if (bg) h.classList.add('bt-' + t);
    const m = document.querySelector('meta[name="theme-color"]');
    if (m) m.content = bg || '#0A0A09';
    try { if (slug) { if (bg) localStorage.setItem('yc_bt:' + slug, t); else localStorage.removeItem('yc_bt:' + slug); } } catch (_) {}
  },
  tel(p) {
    const s = String(p), at = s.search(/[#＃轉分eE]/), d = (x) => x.replace(/[^0-9+]/g, '');
    const ext = at < 0 ? '' : d(s.slice(at));
    return 'tel:' + d(at < 0 ? s : s.slice(0, at)) + (ext ? ',' + ext : '');
  },
  esc(s) { return String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c])); },
};
