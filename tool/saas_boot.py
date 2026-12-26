"""公版（掌燈）的載入畫面：logo＋進度條＋現在在做什麼（公版試用報告 2026-12-02：載入時只有「載入中」三個字）。

用法：python3 tool/saas_boot.py <輸出資料夾>/index.html
deploy.yml 的公版、tool/build_demo.sh 的示範版和預覽，建置完都跑這一支（兩邊才會一樣）。
換掉 tool/patch_index.py 放的載入畫面（那是兩家店的 logo），另外接一段小程式讓進度條跟著 App 啟動的階段走：
下載程式（最久，照時間慢慢往前）→ 程式開始執行 → 連線 → 開始畫畫面；第一個畫面出來就拿掉整個載入畫面。
注意：這裡的文字、註解都會進 index.html，不要寫兩家店的名字（tool/saas_check.py 會檢查）。
"""
import re
import sys

BOOT = (
    '<div id="boot" style="position:fixed;inset:0;z-index:-1;display:flex;flex-direction:column;align-items:center;'
    'justify-content:center;padding:24px;text-align:center;white-space:pre-wrap;color:#9C968A;background:#0A0A09;'
    "font:13px/1.6 -apple-system,BlinkMacSystemFont,'PingFang TC','Noto Sans TC',sans-serif;letter-spacing:.08em\">"
    '<img src="assets/assets/logos/zhangdeng.png" alt="掌燈" width="132" height="104" style="width:132px;height:auto">'
    '<div role="progressbar" aria-label="載入進度" style="margin-top:30px;width:132px;height:2px;border-radius:2px;'
    'background:rgba(239,231,216,.12);overflow:hidden">'
    '<i id="boot-fill" style="display:block;height:100%;width:6%;border-radius:2px;background:#D3B16E;'
    'transition:width .4s cubic-bezier(.2,.8,.2,1)"></i></div>'
    '<div id="boot-stage" aria-live="polite" style="margin-top:14px;min-height:21px">正在下載程式</div></div>'
)

SCRIPT = r"""<script id="zg-boot">
(function () {
  // 外觀（修改清單 #54）：這台裝置選了淺色、或跟手機而手機是淺色 → 載入畫面、瀏覽器上方的顏色也用米白，不會先黑一下。
  // App 換配色時呼叫 ycThemeColor（lib/services/theme_pref.dart）；SharedPreferences 存在 localStorage 'flutter.saas_theme_choice'（JSON 字串；跟兩家店分開，lib/services/theme_pref.dart）
  window.ycThemeColor = function (hex) {
    var m = document.querySelector('meta[name="theme-color"]');
    if (!m) { m = document.createElement('meta'); m.name = 'theme-color'; document.head.appendChild(m); }
    m.content = hex;
    document.body.style.background = hex;
  };
  var c = '';
  try { c = JSON.parse(localStorage.getItem('flutter.saas_theme_choice') || '""'); } catch (e) {}
  var light = c === 'light' || (c === 'system' && !!window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches); // 沒選過＝深色（老闆 2026-12-08）
  window.ycThemeColor(light ? '#F4EFE6' : '#0A0A09');
  if (!light) return;
  var b = document.getElementById('boot'), f = document.getElementById('boot-fill');
  if (b) {
    b.style.background = '#F4EFE6'; b.style.color = '#655E52';
    var img = b.querySelector('img'); if (img) img.src = 'assets/assets/brand/zhangdeng_light.png';
  }
  if (f) { f.style.background = '#7D5E24'; f.parentNode.style.background = 'rgba(30,27,22,.10)'; }
})();
(function () {
  var t0 = Date.now();
  function tick() {
    var fill = document.getElementById('boot-fill'), stage = document.getElementById('boot-stage');
    if (!fill || !stage) return; // 第一個畫面出來、或啟動失敗改顯示錯誤訊息時就停
    var t = (Date.now() - t0) / 1000, s = window.ycStage || '', p, msg;
    if (s.indexOf('開始畫畫面') >= 0) { p = 95; msg = '快好了'; }
    else if (s.indexOf('Supabase') >= 0) { p = 88; msg = '正在連線'; }
    else if (s) { p = 80; msg = '正在準備'; }
    else { p = 8 + 64 * (1 - Math.exp(-t / 5)); msg = t > 7 ? '正在下載程式・第一次打開會久一點' : '正在下載程式'; }
    fill.style.width = p.toFixed(1) + '%';
    if (stage.textContent !== msg) stage.textContent = msg;
    setTimeout(tick, 160);
  }
  tick();
})();
(function () {
  // 加到手機桌面用店家自己的名字和 logo（老闆 2026-12-08：像獨立建置的那一份一樣）。
  // App 選到店之後呼叫 ycSetHomeIcon(店名, logo 網址, 選填底色, 店家 ID)；登出、沒有店叫 ycSetHomeIcon('', '') 回到掌燈。
  // iPhone 加到主畫面讀當下頁面上的 apple-touch-icon、apple-mobile-web-app-title；Android Chrome 讀 manifest（這裡換成產生的）。
  var orig = null, gen = 0, baseManifest = null;
  function head(sel, make) {
    var el = document.querySelector(sel);
    if (!el) { el = make(); document.head.appendChild(el); }
    return el;
  }
  function link(rel) { return head('link[rel="' + rel + '"]', function () { var l = document.createElement('link'); l.rel = rel; return l; }); }
  function meta(name) { return head('meta[name="' + name + '"]', function () { var m = document.createElement('meta'); m.name = name; return m; }); }
  function abs(u) { try { return new URL(u, document.baseURI).href; } catch (e) { return u; } }
  function remember() {
    if (orig) return;
    orig = { title: document.title, appTitle: meta('apple-mobile-web-app-title').content || document.title,
             touch: link('apple-touch-icon').href, icon: link('icon').href, manifest: link('manifest').href };
  }
  // 限制像素分析的記憶體用量。三種尺寸共用同一份取景。
  function layout(img, bg) {
    var scale = Math.min(1, 1024 / Math.max(img.naturalWidth, img.naturalHeight));
    var probe = document.createElement('canvas');
    var w = probe.width = Math.max(1, Math.round(img.naturalWidth * scale));
    var h = probe.height = Math.max(1, Math.round(img.naturalHeight * scale));
    var ctx = probe.getContext('2d');
    ctx.drawImage(img, 0, 0, w, h);
    var px = ctx.getImageData(0, 0, w, h).data;
    var left = w, right = -1, top = h, bottom = -1;
    var solid = 0, weight = 0, light = 0, low = 255, high = 0;
    for (var y = 0, i = 0; y < h; y++) {
      for (var x = 0; x < w; x++, i += 4) {
        var alpha = px[i + 3];
        if (alpha < 16) continue; // 排除透明區幾乎看不見的雜點
        left = Math.min(left, x); right = Math.max(right, x);
        top = Math.min(top, y); bottom = Math.max(bottom, y);
        var luma = 0.2126 * px[i] + 0.7152 * px[i+1] + 0.0722 * px[i+2];
        light += luma * alpha;
        weight += alpha;
        if (alpha >= 240) {
          solid++;
          low = Math.min(low, luma);
          high = Math.max(high, luma);
        }
      }
    }
    if (!weight) throw new Error('Empty logo');
    var width = right - left + 1, height = bottom - top + 1;

    // 有底色的矩形或圓角圖示放滿，從四條邊的中段找底色，避開透明圓角。
    // 單色圖案即使接近矩形也要保留對比，否則會和自己延伸出的背景融在一起。
    var full = solid === w * h || (solid >= width * height * 0.88 && high - low > 12);
    var color = /^#[0-9a-f]{6}$/i.test(bg) ? bg : '';
    if (full && !color) {
      var colors = new Map(), best = 0;
      function sample(x, y) {
        var i = 4 * (y * w + x);
        if (px[i + 3] < 240) return;
        var rgb = px[i] + ',' + px[i + 1] + ',' + px[i + 2];
        var count = (colors.get(rgb) || 0) + 1;
        colors.set(rgb, count);
        if (count > best) {
          best = count;
          color = 'rgb(' + rgb + ')';
        }
      }
      for (var k = 4; k <= 16; k++) {
        var sx = left + Math.round((width - 1) * k / 20);
        var sy = top + Math.round((height - 1) * k / 20);
        var dx = Math.floor(width / 50), dy = Math.floor(height / 50);
        sample(sx, top + dy); sample(sx, bottom - dy);
        sample(left + dx, sy); sample(right - dx, sy);
      }
    }
    // 去背的字、線條要落在 Android 圓形遮罩的安全區內（半徑 40%）。
    // 用實際圖案最遠點算大小，圓形圖案不會因外框四個空角而被縮得太小。
    var span = Math.max(width, height);
    if (!full) {
      var radius2 = 0, cx = (left + right) / 2, cy = (top + bottom) / 2;
      for (var y = top; y <= bottom; y++) {
        var dy = Math.abs(y - cy) + 0.5;
        for (var x = left; x <= right; x++) {
          if (px[(y * w + x) * 4 + 3] < 16) continue;
          var dx = Math.abs(x - cx) + 0.5;
          radius2 = Math.max(radius2, dx * dx + dy * dy);
        }
      }
      span = Math.sqrt(radius2) / 0.4;
    }
    return {
      image: probe, left: left, top: top, width: width, height: height,
      background: color || (light / weight < 130 ? '#F4EFE6' : '#20353B'),
      span: span
    };
  }

  function draw(box, size) {
    var c = document.createElement('canvas');
    c.width = c.height = size;
    var ctx = c.getContext('2d');
    ctx.fillStyle = box.background;
    ctx.fillRect(0, 0, size, size);
    ctx.imageSmoothingQuality = 'high';
    var scale = size / box.span;
    var w = box.width * scale, h = box.height * scale;
    ctx.drawImage(box.image, box.left, box.top, box.width, box.height,
                  (size - w) / 2, (size - h) / 2, w, h);
    return c.toDataURL('image/png');
  }
  function loadLogo(url) {
    return new Promise(function (resolve, reject) {
      if (!url) return reject(new Error('Missing logo'));
      var img = new Image();
      img.crossOrigin = 'anonymous';
      var timer = setTimeout(function () { reject(new Error('Logo timeout')); }, 10000);
      img.onload = function () { clearTimeout(timer); resolve(img); };
      img.onerror = function () { clearTimeout(timer); reject(new Error('Cannot load logo')); };
      img.src = url;
    });
  }
  // 預覽只回傳 PNG，不換頁面上的名稱、圖示或安裝清單。
  window.ycPreviewHomeIcon = async function (logoUrl, bg) {
    return draw(layout(await loadLogo(logoUrl), bg), 512);
  };
  window.ycHomeIconData = function () { return link('apple-touch-icon').href; };

  var manifestUrl = null;
  function resetIcons() {
    // 安裝提示可能仍指向前一份清單；等瀏覽器依新清單再次提供，期間由選單安裝。
    window.ycInstallEvt = null;
    link('apple-touch-icon').href = orig.touch;
    link('icon').href = orig.icon;
    link('manifest').href = orig.manifest;
    if (manifestUrl) URL.revokeObjectURL(manifestUrl);
    manifestUrl = null;
  }
  // iOS 加到主畫面可能直接使用目前網址，只換店家參數，保留頁面路徑、其他參數及錨點。
  function updateHomeStore(storeId) {
    try {
      var u = new URL(window.location.href);
      if (!storeId && !u.searchParams.has('homeStore')) return;
      if (storeId) u.searchParams.set('homeStore', storeId);
      else u.searchParams.delete('homeStore');
      if (u.href !== window.location.href) window.history.replaceState(window.history.state, '', u.href);
    } catch (e) { /* 嵌入頁面禁止修改網址時，仍更新圖示和安裝清單 */ }
  }
  async function readManifest() {
    var timeout;
    try {
      return await Promise.race([
        fetch(orig.manifest).then(function (r) { return r.json(); }),
        new Promise(function (_, reject) { timeout = setTimeout(reject, 5000); })
      ]);
    } finally { clearTimeout(timeout); }
  }
  async function setManifest(my, name, icons, storeId) {
    if (!baseManifest) baseManifest = readManifest().catch(function () {
      baseManifest = null;
      // 暫時讀不到清單時，沒有自訂圖示的店也要有完整的安裝資訊。
      return { display: 'standalone', icons: [
        { src: 'icons/Icon-192.png', sizes: '192x192', type: 'image/png' },
        { src: 'icons/Icon-512.png', sizes: '512x512', type: 'image/png' }
      ] };
    });
    var m = Object.assign({}, await baseManifest);
    if (my !== gen) return; // 等待原始清單時可能已切店或登出
    m.name = m.short_name = name;
    m.start_url = abs(m.start_url || '.'); m.scope = abs(m.scope || '.');
    if (storeId) {
      // 安裝網址只帶店家 ID，不能把邀請碼或登入回傳資料記進桌面捷徑。
      var start = new URL(m.start_url);
      start.search = start.hash = '';
      start.searchParams.set('homeStore', storeId);
      m.id = start.href;
      if (window.location && new URL(window.location.href).searchParams.get('auto') === '1') {
        start.searchParams.set('auto', '1'); // 示範版自動登入
      }
      m.start_url = start.href;
    }
    if (icons) m.icons = icons;
    else if (m.icons) m.icons = m.icons.map(function (i) { return Object.assign({}, i, { src: abs(i.src) }); });
    var blob = new Blob([JSON.stringify(m)], { type: 'application/manifest+json' });
    manifestUrl = URL.createObjectURL(blob);
    link('manifest').href = manifestUrl;
  }
  window.ycSetHomeIcon = async function (name, logoUrl, bg, storeId) {
    try {
      remember();
      var my = ++gen;
      name = (name || '').trim();
      storeId = name ? (storeId || '').trim() : '';
      updateHomeStore(storeId);
      resetIcons(); // 先清掉上家店的圖，避免新店名配到舊圖示
      document.title = name || orig.title;
      meta('apple-mobile-web-app-title').content = name || orig.appTitle;
      if (!name) return false;
      var icons = null;
      if (logoUrl) {
        try {
          var img = await loadLogo(logoUrl);
          if (my !== gen) return false;
          var box = layout(img, bg);
          var t180 = draw(box, 180), t192 = draw(box, 192), t512 = draw(box, 512);
          link('apple-touch-icon').href = t180;
          link('icon').href = t192;
          icons = [
            { src: t192, sizes: '192x192', type: 'image/png', purpose: 'any maskable' },
            { src: t512, sizes: '512x512', type: 'image/png', purpose: 'any maskable' }
          ];
        } catch (e) { /* 圖片讀不到或整張透明，保留預設圖示與目前的店名 */ }
      }
      if (my !== gen) return false;
      await setManifest(my, name, icons, storeId);
      // 未上傳 Logo 時，用預設圖示完成店名和網址設定也算成功。
      return my === gen && (!logoUrl || icons !== null);
    } catch (e) { return false; }
  };
})();
</script>"""


def main(path: str) -> None:
    s = open(path, encoding='utf-8').read()
    s, n = re.subn(r'<div id="boot" .*?<div>載入中</div></div>', lambda _: BOOT, s, count=1, flags=re.S)
    if n != 1:
        sys.exit('::error::載入畫面換不到（tool/patch_index.py 的 boot 改過了？）')
    # 兩家店的外觀小程式（裡面有兩家店的 logo；公版用下面 SCRIPT 自己的那一段）
    s, n = re.subn(r'<script id="yc-theme">.*?</script>\n?', '', s, count=1, flags=re.S)
    if n != 1:
        sys.exit('::error::找不到 yc-theme（tool/patch_index.py 改過了？）')
    if 'id="zg-boot"' in s:
        sys.exit('::error::載入畫面的進度程式已經放過了')
    s, n = re.subn(r'(<script id="boot-js">.*?</script>)', lambda m: m.group(1) + '\n' + SCRIPT, s, count=1, flags=re.S)
    if n != 1:
        sys.exit('::error::找不到 boot-js（tool/patch_index.py 改過了？）')
    open(path, 'w', encoding='utf-8').write(s)


if __name__ == '__main__':
    main(sys.argv[1])
