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
  // App 選到店之後呼叫 ycSetHomeIcon(店名, logo 網址)；登出、沒有店叫 ycSetHomeIcon('', '') 回到掌櫃。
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
  // logo 四個角的顏色：都不透明就回那個顏色（拿來當底色、滿版不留黑邊），有透明的回 null（老闆 2026-12-08）
  function edgeColor(img) {
    var n = 64, c = document.createElement('canvas'); c.width = c.height = n;
    var x = c.getContext('2d');
    x.drawImage(img, 0, 0, n, n);
    var px = [[0, 0], [n - 1, 0], [0, n - 1], [n - 1, n - 1]].map(function (p) { return x.getImageData(p[0], p[1], 1, 1).data; });
    if (px.some(function (d) { return d[3] < 250; })) return null;
    var avg = [0, 1, 2].map(function (i) { return Math.round(px.reduce(function (a, d) { return a + d[i]; }, 0) / 4); });
    return 'rgb(' + avg.join(',') + ')';
  }
  function draw(img, size, edge) {
    var c = document.createElement('canvas'); c.width = c.height = size;
    var x = c.getContext('2d');
    // 不透明的 logo：底色用 logo 邊緣的顏色、整張放滿（長方形的上下或左右用同色補）；透明的 logo：深色底、放大到 84%
    x.fillStyle = edge || '#0A0A09'; x.fillRect(0, 0, size, size);
    var box = size * (edge ? 1 : 0.84), r = Math.min(box / img.naturalWidth, box / img.naturalHeight);
    var w = img.naturalWidth * r, h = img.naturalHeight * r;
    x.drawImage(img, (size - w) / 2, (size - h) / 2, w, h);
    return c.toDataURL('image/png');
  }
  function setManifest(name, icons) {
    var done = function (base) {
      var m = Object.assign({}, base || {});
      m.name = name || m.name; m.short_name = name || m.short_name;
      m.start_url = abs(m.start_url || '.'); m.scope = abs(m.scope || '.');
      if (icons) m.icons = icons;
      else if (m.icons) m.icons = m.icons.map(function (i) { return Object.assign({}, i, { src: abs(i.src) }); });
      var blob = new Blob([JSON.stringify(m)], { type: 'application/manifest+json' });
      link('manifest').href = URL.createObjectURL(blob);
    };
    if (baseManifest) return done(baseManifest);
    fetch(orig.manifest).then(function (r) { return r.json(); }).then(function (j) { baseManifest = j; done(j); }).catch(function () { done(null); });
  }
  window.ycSetHomeIcon = function (name, logoUrl) {
    try {
      remember();
      var my = ++gen;
      name = (name || '').trim();
      document.title = name || orig.title;
      meta('apple-mobile-web-app-title').content = name || orig.appTitle;
      if (!name) {
        link('apple-touch-icon').href = orig.touch; link('icon').href = orig.icon; link('manifest').href = orig.manifest;
        return;
      }
      var fallback = function () {
        if (my !== gen) return;
        link('apple-touch-icon').href = orig.touch; link('icon').href = orig.icon;
        setManifest(name, null);
      };
      if (!logoUrl) return fallback();
      var img = new Image();
      img.crossOrigin = 'anonymous';
      img.onload = function () {
        if (my !== gen) return;
        try {
          var edge = edgeColor(img);
          var t180 = draw(img, 180, edge), t192 = draw(img, 192, edge), t512 = draw(img, 512, edge);
          link('apple-touch-icon').href = t180; link('icon').href = t192;
          setManifest(name, [{ src: t192, sizes: '192x192', type: 'image/png' }, { src: t512, sizes: '512x512', type: 'image/png' }]);
        } catch (e) { fallback(); }
      };
      img.onerror = fallback;
      img.src = logoUrl;
    } catch (e) {}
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
