"""編譯前調整 web/index.html：標題、載入中提示、啟動錯誤顯示在畫面上（不再是一片空白）"""
import pathlib, re

p = pathlib.Path("web/index.html")
s = p.read_text(encoding="utf-8")
s = re.sub(r"<title>.*?</title>", "<title>小城外</title>", s, flags=re.S)
# 營運 App 是內部工具：不讓搜尋引擎收錄，也換掉 Flutter 預設的說明「A new Flutter project.」（2026-11-10）
s = re.sub(r'\s*<meta name="(description|robots)"[^>]*>', "", s)
s = s.replace("</title>", '</title>\n  <meta name="description" content="小城外・隱城 營運管理（內部使用）">\n  <meta name="robots" content="noindex">', 1)
# iPhone「加入主畫面」用的圖示（180×180）
s = re.sub(r'<link rel="apple-touch-icon"[^>]*>', '<link rel="apple-touch-icon" sizes="180x180" href="icons/xcw-touch-180-v2.png">', s)
# 網頁小圖示：換檔名避免 Safari 用舊的暫存
s = re.sub(r'<link rel="icon"[^>]*>', '<link rel="icon" type="image/png" href="icons/xcw-favicon-v2.png"/>', s)
# iPhone「加入主畫面」顯示的名稱
s = re.sub(r'<meta name="apple-mobile-web-app-title"[^>]*>', '<meta name="apple-mobile-web-app-title" content="小城外">', s)
if 'apple-mobile-web-app-title' not in s:
    s = s.replace("</head>", '  <meta name="apple-mobile-web-app-title" content="小城外">\n</head>', 1)
s = re.sub(r'<div id="boot".*?</div>', "", s, flags=re.S)
s = s.replace('<body style="background:#0F1115">', "<body>")
s = re.sub(r"<script id=\"boot-js\">.*?</script>", "", s, flags=re.S)

# 一打開就把一定會用到的檔案一起下載（老闆 2026-12-28「載入速度還有辦法加快嗎」）。
# 版本號、檔案清單由 tool/release.py 寫進兩個記號（yc-build、yc-early）；沒寫的（本機、功能許願的預覽）照原本的順序載入
early = r"""<script id="yc-early">
window.ycBuild = /*yc-build*/'';
// 正在跑的主程式是哪一版（手機可能先用上一版打開，跟 ycBuild 不一樣；sw.js）
window.ycRunning = function () {
  var s = document.querySelector('script[src*="main.dart.js?v="]'), m = s && s.src.match(/[?&]v=([0-9a-f]+)/);
  return m ? m[1] : '';
};
(function () {
  var list = /*yc-early*/{}, v = window.ycBuild, started = {}, real = window.fetch.bind(window);
  var full = function (u) { return new URL(u, document.baseURI).href; };
  var assets = full('assets/');
  // 字型、圖的網址帶上正在跑的版本：手機照那一版拿（sw.js），剛上新版也不會拿到瀏覽器暫存的舊檔案
  window.fetch = function (input, init) {
    if (typeof input !== 'string' || /^(data|blob):/.test(input)) return real(input, init);
    var u = full(input);
    if (u.indexOf(assets) === 0 && u.indexOf('?') < 0) {
      var run = window.ycRunning();
      if (run) u += '?v=' + run;
    }
    var got = started[u];
    if (!got) return real(u, init);
    delete started[u];
    return got.then(function (res) { return res.ok ? res : real(u, init); }, function () { return real(u, init); });
  };
  // 其他畫面的程式（main.dart.js_N.part.js，lib/later.dart）也帶上正在跑的版本
  window.dartDeferredLibraryLoader = function (uri, ok, fail) {
    var s = document.createElement('script'), run = window.ycRunning();
    s.src = run ? uri + (uri.indexOf('?') < 0 ? '?' : '&') + 'v=' + run : uri;
    s.onload = function () { ok(); };
    s.onerror = function () { fail(new Error('下載失敗')); };
    document.head.appendChild(s);
  };
  if (!v || !list.files) return;
  function hint(rel, href, as) {
    var l = document.createElement('link');
    l.rel = rel; l.href = href;
    if (as) l.as = as; else l.crossOrigin = 'anonymous';
    document.head.appendChild(l);
  }
  // 畫圖引擎：照 Flutter 載入程式（flutter.js）的規則，Chrome 系列用小一點的那一份
  var chrome = (navigator.vendor === 'Google Inc.' || navigator.userAgent.indexOf('Edg/') >= 0) &&
    typeof ImageDecoder !== 'undefined' && typeof Intl.v8BreakIterator !== 'undefined' && typeof Intl.Segmenter !== 'undefined';
  var engine = 'https://www.gstatic.com/flutter-canvaskit/' + list.engine + '/' + (chrome ? 'chromium/' : '');
  function start(u) {
    started[u] = real(u);
    started[u].catch(function () {});
  }
  start(engine + 'canvaskit.wasm');
  hint('preload', 'main.dart.js?v=' + v, 'script');
  hint('modulepreload', engine + 'canvaskit.js');
  if (list.db) hint('preconnect', list.db);
  list.files.forEach(function (f) { start(full(f + '?v=' + v)); });
})();
</script>"""
s = re.sub(r'<script id="yc-early">.*?</script>', "", s, flags=re.S)
s = s.replace('<meta charset="UTF-8">', '<meta charset="UTF-8">\n' + early, 1)
assert 'id="yc-early"' in s

# 載入速度記錄（⋯ → 載入速度）：各階段完成時間＋最慢的檔案
timing = r"""<script id="yc-timing">
window.ycMarks = [];
window.ycMark = function (name) {
  for (var i = 0; i < window.ycMarks.length; i++) if (window.ycMarks[i][0] === name) return;
  window.ycMarks.push([name, performance.now()]);
};
window.addEventListener('flutter-first-frame', function () { window.ycMark('第一個畫面'); });
window.ycLoadReport = function () {
  var s = function (ms) { return (Math.round(ms / 100) / 10) + ' 秒'; };
  var out = ['打開後經過的時間：'];
  window.ycMarks.forEach(function (m) { out.push('・' + m[0] + '：' + s(m[1])); });
  try {
    var nav = performance.getEntriesByType('navigation')[0];
    if (nav) out.splice(1, 0, '・網頁本身：' + s(nav.responseEnd));
    var list = performance.getEntriesByType('resource').filter(function (r) { return r.duration > 150; })
      .sort(function (a, b) { return b.duration - a.duration; }).slice(0, 8).map(function (r) {
        var n = r.name.split('?')[0].split('/').slice(-2).join('/');
        return '・' + n + '  ' + s(r.duration) + '  ' + (r.transferSize ? Math.round(r.transferSize / 1024) + 'KB' : '快取');
      });
    if (list.length) { out.push(''); out.push('最慢的檔案／查詢：'); out = out.concat(list); }
  } catch (e) {}
  out.push('');
  out.push('網路：' + ((navigator.connection && navigator.connection.effectiveType) || '不明'));
  var q = window.ycQuietErrors || [];
  if (q.length) { out.push('打開之後的錯誤（沒跳出來）：' + q.length + ' 次'); out = out.concat(q.slice(-3)); }
  return out.join('\n');
};
</script>"""
s = re.sub(r'<script id="yc-timing">.*?</script>', "", s, flags=re.S)
s = s.replace("</head>", timing + "\n</head>", 1)

boot = r"""<div id="boot" style="position:fixed;inset:0;z-index:-1;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:22px;
padding:24px;text-align:center;white-space:pre-wrap;color:#D3B16E;background:#0A0A09;font:13px/1.6 -apple-system,sans-serif;letter-spacing:.3em">
<div style="display:flex;align-items:flex-end;gap:26px"><img src="assets/assets/logos/yincheng.png" alt="" style="height:84px">
<img src="assets/assets/logos/xcw.png" alt="" style="height:68px"></div><div>載入中</div></div>
<script id="yc-theme">
// 外觀（修改清單 #54，老闆 2026-12-07「兩家店也開」）：這台裝置選了淺色、或選跟手機而手機是淺色 → 載入畫面、瀏覽器上方也用米白，不會先黑一下。
// 兩家店沒選過＝深色。App 換配色時呼叫 ycThemeColor（lib/services/browser_theme_color.dart）；選擇存在 localStorage 'flutter.theme_choice'。
// 公版的載入畫面換成 tool/saas_boot.py 那一份，這段會拿掉（裡面有兩家店的 logo）。
(function () {
  window.ycThemeColor = function (hex) {
    var m = document.querySelector('meta[name="theme-color"]');
    if (!m) { m = document.createElement('meta'); m.name = 'theme-color'; document.head.appendChild(m); }
    m.content = hex;
    document.body.style.background = hex;
  };
  var c = '';
  try { c = JSON.parse(localStorage.getItem('flutter.theme_choice') || '""'); } catch (e) {}
  var light = c === 'light' || (c === 'system' && !!window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches);
  window.ycThemeColor(light ? '#F4EFE6' : '#0A0A09');
  if (!light) return;
  var b = document.getElementById('boot');
  if (b) {
    b.style.background = '#F4EFE6'; b.style.color = '#7D5E24';
    var img = b.querySelector('img'); if (img) img.src = 'assets/assets/logos/yincheng_light.png';
  }
})();
</script>
<script id="boot-js">
(function () {
  var t0 = Date.now(), rendered = false, failed = [];
  // 記錄下載失敗的網址（只記路徑，不含查詢參數），方便回報
  var origFetch = window.fetch;
  window.fetch = function (input, init) {
    var url = typeof input === 'string' ? input : (input && input.url) || '';
    return origFetch.apply(this, arguments).catch(function (e) {
      failed.push(String(url).split('?')[0]); throw e;
    });
  };
  function note(msg) {
    // App 已經畫出畫面：只在底部顯示一行小提示，不擋住操作
    var n = document.getElementById('boot-note');
    if (!n) {
      n = document.createElement('div'); n.id = 'boot-note';
      n.style.cssText = 'position:fixed;left:8px;right:8px;bottom:8px;z-index:9999;padding:8px 12px;border-radius:8px;' +
        'background:#232733;color:#FFB547;font:12px/1.5 -apple-system,sans-serif;white-space:pre-wrap';
      n.onclick = function () { n.remove(); };
      document.body.appendChild(n);
    }
    n.textContent = msg + '（點一下關閉）';
  }
  function res() {
    // 各檔案下載時間與大小（最慢的 6 個），判斷是網路慢還是檔案壞掉
    try {
      var list = performance.getEntriesByType('resource').map(function (r) {
        return r.name.split('?')[0].split('/').slice(-2).join('/') + '  ' + Math.round(r.duration / 100) / 10 + 's  ' +
          (r.transferSize ? Math.round(r.transferSize / 1024) + 'KB' : (r.responseEnd ? '快取' : '未完成'));
      });
      return '\n\n進度：' + (window.ycStage || 'Dart 尚未啟動') + '\n檔案：\n' + list.slice(-8).join('\n');
    } catch (e) { return ''; }
  }
  function show(msg) {
    var full = msg + (failed.length ? '\n\n下載失敗：\n' + failed.slice(-3).join('\n') : '') + res();
    if (rendered) { note(full); return; }
    var b = document.getElementById('boot'); if (!b) return;
    b.style.zIndex = '9999'; b.style.background = '#0A0A09'; b.style.color = '#FF5C6C'; b.style.letterSpacing = '0'; b.style.fontSize = '12px'; b.style.textAlign = 'left';
    b.textContent = '啟動失敗（請截圖給 Claude）\n\n' + full + '\n\n已等待 ' + Math.round((Date.now() - t0) / 1000) + ' 秒';
  }
  window.addEventListener('flutter-first-frame', function () {
    rendered = true; var b = document.getElementById('boot'); if (b) b.remove();
  });
  window.ycQuietErrors = [];
  window.addEventListener('error', function (e) {
    // App 打開之後：別的網站載入的程式（登入前的機器人驗證、Google 的繪圖引擎…）出錯，瀏覽器只給「Script error.」、
    // 沒有任何細節，看了也沒辦法修，不跳出來，只記下次數（⋯ → 載入速度看得到；老闆 2026-12-08）。
    // 打開途中的錯誤、我們自己程式的錯誤照樣顯示
    // 2026-12-09（兩份實測報告：從次頁按返回常跳出「Uncaught main.dart.js」黑框、蓋住下方分頁）：App 打開之後的錯誤
    // 一律不跳框，記下時間和訊息（⋯ → 載入速度看得到）；打開途中的錯誤照樣顯示（那時候畫面還沒出來，要知道卡在哪）
    var msg = (e.message || e.error || '未知錯誤') + (e.filename ? '\n' + e.filename.split('/').pop().split('?')[0] + ':' + e.lineno : '');
    if (rendered) {
      window.ycQuietErrors.push(new Date().toLocaleTimeString() + ' ' + String(msg).slice(0, 120));
      return;
    }
    show(msg);
  });
  window.addEventListener('unhandledrejection', function (e) {
    var r = e.reason, msg = r && (r.message || r.toString()) || '未知錯誤';
    if (rendered) {
      window.ycQuietErrors.push(new Date().toLocaleTimeString() + ' ' + String(msg).slice(0, 120));
      return;
    }
    show(msg);
  });
  setTimeout(function () {
    if (!rendered && !document.querySelector('flutter-view, flt-glass-pane')) show('載入超過 30 秒還沒完成');
  }, 30000);
})();
</script>"""
s = s.replace("<body>", "<body style=\"background:#0A0A09\">\n" + boot, 1)

# 把 App 存在手機裡（tool/sw.js，部署時複製並換上版本號；老闆 2026-10-16）
s = re.sub(r'<script id="yc-sw">.*?</script>', "", s, flags=re.S)
sw = r"""<script id="yc-sw">
if ('serviceWorker' in navigator && location.protocol === 'https:') {
  window.addEventListener('load', function () {
    navigator.serviceWorker.register('sw.js', { updateViaCache: 'none' }).catch(function () {});
  });
  // 這次是先用手機裡的上一版打開、新版已經在背景存好（tool/sw.js）：當成有新版，App 沒人操作時自己換（2026-12-09）
  navigator.serviceWorker.addEventListener('message', function (e) {
    if (e.data && e.data.type === 'yc-stale') window.ycBuild = 'stale';
  });
  // 第一個畫面出來之後，把這一版整套存進手機（老闆 2026-12-28）：第一次打開時檔案還沒經過 sw.js，不存的話第二次又要全部下載
  window.addEventListener('flutter-first-frame', function () {
    setTimeout(function () {
      navigator.serviceWorker.ready.then(function (reg) {
        var v = window.ycRunning();
        if (!v || !reg.active) return;
        var also = performance.getEntriesByType('resource').map(function (r) { return r.name; }).filter(function (n) {
          return n.indexOf('https://www.gstatic.com/flutter-canvaskit/') === 0 || n.indexOf('https://fonts.gstatic.com/') === 0;
        });
        reg.active.postMessage({ type: 'yc-prefetch', v: v, keep: v, also: also });
      });
    }, 1000);
  });
}
</script>"""
s = s.replace("</head>", sw + "\n</head>", 1)

# 手機推播（修改清單 #56、ops 0212；只在公版有開關）：通知權限、訂閱、點通知回到 App（tool/sw.js 收推播、顯示通知）
s = re.sub(r'<script id="yc-push">.*?</script>', "", s, flags=re.S)
push = r"""<script id="yc-push">
window.ycPushInfo = function () {
  var ios = /iPad|iPhone|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  var home = window.navigator.standalone === true || (window.matchMedia && window.matchMedia('(display-mode: standalone)').matches);
  var ok = location.protocol === 'https:' && 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window;
  if (!ok) return ios && !home ? 'ios-home' : 'unsupported';
  if (Notification.permission === 'denied') return ios ? 'ios-denied' : 'denied';
  return ios ? 'ios-ok' : 'ok';
};
window.ycPushReg = function () {
  return Promise.race([navigator.serviceWorker.ready,
    new Promise(function (_, no) { setTimeout(function () { no(new Error('通知服務還沒準備好，請重新整理再試')); }, 10000); })]);
};
window.ycPushCurrent = async function () {
  try {
    var reg = await navigator.serviceWorker.getRegistration();
    var s = reg && await reg.pushManager.getSubscription();
    return s ? JSON.stringify(s.toJSON()) : '';
  } catch (e) { return ''; }
};
// 要在使用者點下去的當下叫（iPhone 一定要）：先問權限，再訂閱；公開金鑰換過就先退掉舊的
window.ycPushSubscribe = async function (key) {
  var p = await Notification.requestPermission();
  if (p !== 'granted') throw new Error(p === 'denied' ? '通知被擋掉了' : '沒有允許通知');
  var t = key.replace(/-/g, '+').replace(/_/g, '/');
  var raw = atob(t + '==='.slice((t.length + 3) % 4));
  var k = new Uint8Array(raw.length);
  for (var i = 0; i < raw.length; i++) k[i] = raw.charCodeAt(i);
  var reg = await window.ycPushReg();
  var old = await reg.pushManager.getSubscription();
  if (old) {
    var ok = old.options && old.options.applicationServerKey &&
      new Uint8Array(old.options.applicationServerKey).join() === k.join();
    if (ok) return JSON.stringify(old.toJSON());
    await old.unsubscribe();
  }
  var s = await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: k });
  return JSON.stringify(s.toJSON());
};
window.ycPushUnsubscribe = async function () {
  var reg = await navigator.serviceWorker.getRegistration();
  var s = reg && await reg.pushManager.getSubscription();
  if (!s) return '';
  var e = s.endpoint;
  await s.unsubscribe();
  return e;
};
// 點通知時 App 已經開著：service worker 送訊息過來，交給 App 切到那家店的班表
if ('serviceWorker' in navigator) {
  navigator.serviceWorker.addEventListener('message', function (e) {
    var d = e.data || {};
    if (d.type !== 'yc-open' || !d.url) return;
    if (window.ycOnPushOpen) window.ycOnPushOpen(d.url); else window.ycPushPendingUrl = d.url;
  });
}
</script>"""
s = s.replace("</head>", push + "\n</head>", 1)

# 加到手機桌面（老闆 2026-12-08，兩家店和公版都有）：Android 接住安裝提示、按 App 裡的按鈕才跳；
# iPhone 只能從分享選單加（Safari 不給網站跳安裝），App 裡照 ycInstallInfo 教步驟；
# LINE 裡打開的改用手機瀏覽器（openExternalBrowser=1，LINE 官方的參數），網址上的這個參數一進來就拿掉，
# 加到桌面時才不會帶著它
s = re.sub(r'<script id="yc-install">.*?</script>', "", s, flags=re.S)
install = r"""<script id="yc-install">
window.ycInstallEvt = null;
window.addEventListener('beforeinstallprompt', function (e) { e.preventDefault(); window.ycInstallEvt = e; });
window.addEventListener('appinstalled', function () { window.ycInstallEvt = null; window.ycInstalled = true; });
(function () {
  try {
    var u = new URL(location.href);
    if (u.searchParams.has('openExternalBrowser')) {
      u.searchParams.delete('openExternalBrowser');
      history.replaceState(history.state, '', u.toString());
    }
  } catch (e) {}
})();
// installed 已經從桌面打開／prompt 安卓可以一鍵裝／ios、ios-other iPhone 從分享選單加／line、inapp 在 App 裡的瀏覽器／
// android 安卓但還不能一鍵（照瀏覽器選單加）／desktop 電腦
window.ycInstallInfo = function () {
  var ua = navigator.userAgent || '';
  var home = window.ycInstalled === true || window.navigator.standalone === true ||
    (window.matchMedia && (window.matchMedia('(display-mode: standalone)').matches ||
      window.matchMedia('(display-mode: fullscreen)').matches));
  if (home) return 'installed';
  if (/ Line\//i.test(ua)) return 'line';
  if (/FBAN|FBAV|FB_IAB|FBIOS|Instagram|Messenger|MicroMessenger/i.test(ua)) return 'inapp';
  var ios = /iPad|iPhone|iPod/.test(ua) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  if (ios) return /CriOS|FxiOS|EdgiOS/.test(ua) ? 'ios-other' : 'ios';
  if (/Android/i.test(ua)) return window.ycInstallEvt ? 'prompt' : 'android';
  return 'desktop';
};
// 要在使用者點下去的當下叫：跳出手機的安裝框，回 accepted／dismissed／unavailable
window.ycInstallPrompt = async function () {
  var e = window.ycInstallEvt;
  if (!e) return 'unavailable';
  window.ycInstallEvt = null;
  e.prompt();
  try { var r = await e.userChoice; return r.outcome; } catch (err) { return 'dismissed'; }
};
// LINE 裡：同一個網址加上 openExternalBrowser=1 再打開一次，LINE 會改用手機的瀏覽器
window.ycOpenInBrowser = function () {
  var u = new URL(location.href);
  u.searchParams.set('openExternalBrowser', '1');
  location.href = u.toString();
};
</script>"""
s = s.replace("</head>", install + "\n</head>", 1)

# 拍照辨識送貨單（免費文字辨識 Tesseract.js，在手機上執行；辨識程式與語言資料第一次使用時才下載）
s = re.sub(r'<script id="yc-scan">.*?</script>', "", s, flags=re.S)
scan = r"""<script id="yc-scan">
// 照片縮小成長邊 2000 的 JPEG（老闆 2026-10-29：安卓手機拍照上傳失敗）
//   安卓相機原圖動輒 5000 萬～2 億畫素，整張解開再畫到畫布，記憶體不夠就會失敗。
//   先用 createImageBitmap 直接解成小圖（只指定一邊，比例自動維持），失敗才退回舊做法。
window.ycShrinkImage = async function (f) {
  var max = 2000;
  var url = URL.createObjectURL(f);
  try {
    var img = new Image();
    img.decoding = 'async';
    await new Promise(function (ok, bad) {
      img.onload = ok;
      img.onerror = function () { bad(new Error('照片讀取失敗（格式不支援或檔案太大）')); };
      img.src = url;
    });
    var w = img.naturalWidth, h = img.naturalHeight;
    var k = Math.min(1, max / Math.max(w, h));
    var src = img;
    if (window.createImageBitmap && k < 1) {
      try {
        src = await createImageBitmap(f, w >= h
          ? { resizeWidth: Math.round(w * k), resizeQuality: 'high' }
          : { resizeHeight: Math.round(h * k), resizeQuality: 'high' });
      } catch (e) { src = img; }
    }
    var cw = src === img ? Math.round(w * k) : src.width;
    var ch = src === img ? Math.round(h * k) : src.height;
    var c = document.createElement('canvas');
    c.width = cw; c.height = ch;
    c.getContext('2d').drawImage(src, 0, 0, cw, ch);
    if (src.close) src.close();
    var out = c.toDataURL('image/jpeg', 0.85);
    if (!out || out.length < 100) throw new Error('照片讀取失敗（手機記憶體不足，請重拍或從相簿選）');
    return out;
  } finally {
    URL.revokeObjectURL(url);
  }
};
window.ycPickImage = function (fromLibrary) {
  return new Promise(function (resolve, reject) {
    var isAndroid = /Android/i.test(navigator.userAgent || '');
    var input = document.createElement('input');
    input.type = 'file';
    input.accept = 'image/*';
    // fromLibrary：直接開相簿（班表照片，老闆 2026-10-12）；否則 iPhone 直接開相機（送貨單、交接）
    // 安卓不直接開相機（老闆 2026-10-29）：系統會讓人選「相機」或「相簿」。
    //   安卓開相機時，瀏覽器可能被系統關掉，回來時 App 重新載入、照片就不見了；能從相簿選才有退路。
    if (!fromLibrary && !isAndroid) input.setAttribute('capture', 'environment');
    input.style.cssText = 'position:fixed;left:-9999px;top:0;width:1px;height:1px;opacity:0';
    document.body.appendChild(input);
    var finished = false, cancelTimer = null;
    function finish(v, err) {
      if (finished) return;
      finished = true;
      clearTimeout(cancelTimer);
      setTimeout(function () { input.remove(); }, 0);
      if (err) reject(err); else resolve(v);
    }
    // 有些安卓手機從相機回來時，會先送「取消」再送「選好了」：取消先等一下，選好了就照常處理
    input.addEventListener('cancel', function () {
      clearTimeout(cancelTimer);
      cancelTimer = setTimeout(function () { finish(null); }, 1500);
    });
    input.addEventListener('change', function () {
      clearTimeout(cancelTimer);
      var f = input.files && input.files[0];
      if (!f) { finish(null); return; }
      window.ycShrinkImage(f).then(function (v) { finish(v); }, function (e) { finish(null, e); });
    });
    input.click();
  });
};
// 訂位頁的 logo、封面照（ops 0145，公版階段 2 第 2 步）：從相簿選，縮小後回傳 data URL。
//   logo：長邊最多 800、存 PNG（保留透明背景），太大改 WebP；封面照：長邊最多 2400、JPEG 85%。
//   公開檔案區一張最多 3MB，這裡壓到 2.8MB 以內才回傳。
window.ycPickBrandImage = function (kind) {
  return new Promise(function (resolve, reject) {
    var input = document.createElement('input');
    input.type = 'file';
    input.accept = 'image/png,image/jpeg,image/webp';
    input.style.cssText = 'position:fixed;left:-9999px;top:0;width:1px;height:1px;opacity:0';
    document.body.appendChild(input);
    var finished = false, cancelTimer = null;
    function finish(v, err) {
      if (finished) return;
      finished = true;
      clearTimeout(cancelTimer);
      setTimeout(function () { input.remove(); }, 0);
      if (err) reject(err); else resolve(v);
    }
    input.addEventListener('cancel', function () {
      clearTimeout(cancelTimer);
      cancelTimer = setTimeout(function () { finish(null); }, 1500);
    });
    input.addEventListener('change', async function () {
      clearTimeout(cancelTimer);
      var f = input.files && input.files[0];
      if (!f) { finish(null); return; }
      var url = URL.createObjectURL(f);
      try {
        var img = new Image();
        await new Promise(function (ok, bad) {
          img.onload = ok;
          img.onerror = function () { bad(new Error('圖片讀取失敗（請選 PNG、JPG 或 WebP）')); };
          img.src = url;
        });
        var logo = kind === 'logo', item = kind === 'item'; // item：點單餐點照片（ops 0285，一張最多 2MB）
        var max = logo ? 800 : (item ? 1200 : 2400);
        var w = img.naturalWidth, h = img.naturalHeight;
        if (w < 64 || h < 64) throw new Error('圖片太小了，請選大一點的圖');
        var k = Math.min(1, max / Math.max(w, h));
        var c = document.createElement('canvas');
        c.width = Math.round(w * k); c.height = Math.round(h * k);
        var g = c.getContext('2d');
        g.imageSmoothingQuality = 'high';
        g.drawImage(img, 0, 0, c.width, c.height);
        var limit = (item ? 1.8 : 2.8) * 1024 * 1024 * 4 / 3; // data URL 的 base64 長度
        var out = logo ? c.toDataURL('image/png') : c.toDataURL('image/jpeg', 0.85);
        if (out.length > limit) out = c.toDataURL('image/webp', 0.9);
        if (out.length > limit || out.indexOf('data:image/') !== 0) out = c.toDataURL('image/jpeg', 0.8);
        if (out.length > limit) throw new Error('圖片太大了，請換一張');
        finish(out);
      } catch (e) {
        finish(null, e);
      } finally {
        URL.revokeObjectURL(url);
      }
    });
    input.click();
  });
};
// 選一個檔案（訂位搬家，ops 0148）：回 JSON 字串 {"name":檔名,"data":"data:…;base64,…"}；取消回 null。最多 5MB。
window.ycPickFile = function (accept, maxMb) {
  var limit = (maxMb || 5) * 1024 * 1024;
  return new Promise(function (resolve, reject) {
    var input = document.createElement('input');
    input.type = 'file';
    input.accept = accept || '';
    input.style.cssText = 'position:fixed;left:-9999px;top:0;width:1px;height:1px;opacity:0';
    document.body.appendChild(input);
    var finished = false, cancelTimer = null;
    function finish(v, err) {
      if (finished) return;
      finished = true;
      clearTimeout(cancelTimer);
      setTimeout(function () { input.remove(); }, 0);
      if (err) reject(err); else resolve(v);
    }
    input.addEventListener('cancel', function () {
      clearTimeout(cancelTimer);
      cancelTimer = setTimeout(function () { finish(null); }, 1500);
    });
    input.addEventListener('change', function () {
      clearTimeout(cancelTimer);
      var f = input.files && input.files[0];
      if (!f) { finish(null); return; }
      if (f.size > limit) { finish(null, new Error('檔案太大了（最多 ' + (maxMb || 5) + 'MB）')); return; }
      var rd = new FileReader();
      rd.onload = function () { finish(JSON.stringify({ name: f.name, data: rd.result })); };
      rd.onerror = function () { finish(null, new Error('檔案讀取失敗，請再選一次')); };
      rd.readAsDataURL(f);
    });
    input.click();
  });
};
// 語音（ops 0176 文件庫）：說話轉文字（瀏覽器的語音辨識，iPhone Safari 也有）、把回答唸出來（手機內建語音，免費）
window.ycSpeechOk = function () { return !!(window.SpeechRecognition || window.webkitSpeechRecognition); };
window.ycListen = function (lang) {
  return new Promise(function (resolve, reject) {
    var R = window.SpeechRecognition || window.webkitSpeechRecognition;
    if (!R) { reject(new Error('這支手機不支援語音輸入，請用鍵盤上的麥克風')); return; }
    var r = new R();
    r.lang = lang || 'zh-TW'; r.interimResults = false; r.maxAlternatives = 1; r.continuous = false;
    var done = false, text = '';
    r.onresult = function (e) {
      for (var i = e.resultIndex; i < e.results.length; i++) { if (e.results[i].isFinal) text += e.results[i][0].transcript; }
    };
    r.onerror = function (e) {
      if (done) return; done = true;
      reject(new Error(e.error === 'not-allowed' || e.error === 'service-not-allowed' ? '沒有麥克風權限，請到手機設定允許'
        : e.error === 'no-speech' ? '沒有聽到聲音，請再說一次' : '語音辨識失敗，請再試一次'));
    };
    r.onend = function () { if (done) return; done = true; resolve(text.trim()); };
    window.ycListenStop = function () { try { r.stop(); } catch (e) {} };
    try { r.start(); } catch (e) { done = true; reject(new Error('語音辨識啟動失敗，請再試一次')); }
  });
};
window.ycListenStop = function () {};
window.ycSpeak = function (text) {
  try {
    var s = window.speechSynthesis;
    if (!s || !window.SpeechSynthesisUtterance) return false;
    s.cancel();
    var u = new SpeechSynthesisUtterance(text);
    u.lang = 'zh-TW'; u.rate = 1.05;
    var vs = s.getVoices() || [], v = null;
    for (var i = 0; i < vs.length; i++) { if (/zh[-_]TW/i.test(vs[i].lang)) { v = vs[i]; break; } }
    if (!v) { for (var j = 0; j < vs.length; j++) { if (/^zh/i.test(vs[j].lang)) { v = vs[j]; break; } } }
    if (v) u.voice = v;
    s.speak(u);
    return true;
  } catch (e) { return false; }
};
window.ycSpeakStop = function () { try { window.speechSynthesis.cancel(); } catch (e) {} };
window.ycIsSpeaking = function () { try { return !!window.speechSynthesis.speaking; } catch (e) { return false; } };
// 螢幕不要自己關（全螢幕的點單，老闆 2026-12-22：平板放店裡取代出單機）。切到別的 App 再回來，瀏覽器會自己放掉，要再要一次
(function () {
  var want = false, lock = null;
  function ask() {
    if (!want || lock || document.hidden || !navigator.wakeLock) return;
    navigator.wakeLock.request('screen').then(function (l) {
      lock = l;
      l.addEventListener('release', function () { if (lock === l) lock = null; });
      if (!want) { try { l.release(); } catch (e) {} }
    }, function () {});
  }
  window.ycWakeLock = function (on) {
    want = !!on;
    if (want) { ask(); return; }
    if (lock) { try { lock.release(); } catch (e) {} lock = null; }
  };
  document.addEventListener('visibilitychange', ask);
})();
// App 新版本檢查（小鈴鐺）：發佈時會寫入 window.ycBuild 與 version.txt（tool/release.py），跟正在跑的不同就代表有新版。
// 看正在跑的主程式，不看網頁：網頁是新版、程式剛好拿不到而先用上一版打開的（tool/sw.js 的 boot），也要知道還沒換到（GPT 複驗 SP30）
window.ycCheckUpdate = async function () {
  try {
    if (!window.ycBuild) return false;
    var r = await fetch('version.txt?t=' + Date.now(), { cache: 'no-store' });
    if (!r.ok) return false;
    var v = (await r.text()).trim();
    if (!/^[0-9a-f]{6,40}$/.test(v)) return false;
    window.ycLatest = v;
    return v !== (window.ycRunning() || window.ycBuild);
  } catch (e) { return false; }
};
// 網址帶著要換成哪一版：手機已經整套存好那一版，就直接打開、不等網路（tool/sw.js 的 page）
window.ycReload = function () {
  location.replace(location.pathname + '?u=' + Date.now() + (window.ycLatest ? '.' + window.ycLatest : '') + location.hash);
};
// 重新載入前記下現在的分頁、要換成哪一版（載入後 ycTakeUpdated 讀回來切回那一頁；2026-12-16 起不再提示「已更新到最新版」）
window.ycMarkUpdated = function (tab) {
  try { sessionStorage.setItem('yc_updated', JSON.stringify({ tab: tab || '', v: window.ycLatest || '' })); } catch (e) {}
};
window.ycTakeUpdated = function () {
  try {
    var s = sessionStorage.getItem('yc_updated');
    if (s === null) return null;
    sessionStorage.removeItem('yc_updated');
    var o = JSON.parse(s) || {};
    return JSON.stringify({ tab: o.tab || '', ok: !!o.v && o.v === window.ycBuild });
  } catch (e) { return null; }
};
// 打開就換新版（老闆 2026-12-16「為什麼 App 一直更新」）：重新載入前先請 service worker（tool/sw.js 的 yc-prefetch）
// 把新版整套（網頁、程式、字型、圖）下載存好，載回來就是新版、只換一次，而且全部從手機裡讀（2026-12-28）。
// 沒有 service worker、舊的 service worker 不認得（3 秒內沒回「收到」）就馬上回，照舊重新載入；下載最多等 2 分鐘。
window.ycPrepareUpdate = function () {
  return new Promise(function (resolve) {
    var done = false, ackT = null, allT = null;
    function end(ok) { if (done) return; done = true; clearTimeout(ackT); clearTimeout(allT); resolve(ok); }
    try {
      var v = window.ycLatest, sw = navigator.serviceWorker && navigator.serviceWorker.controller;
      if (!v || !sw) { end(false); return; }
      var ch = new MessageChannel();
      ch.port1.onmessage = function (e) {
        var d = e.data || {};
        if (d.ack) { clearTimeout(ackT); return; }
        end(!!d.ok);
      };
      ackT = setTimeout(function () { end(false); }, 3000);
      allT = setTimeout(function () { end(false); }, 120000);
      sw.postMessage({ type: 'yc-prefetch', v: v, keep: window.ycRunning() || window.ycBuild || '' }, [ch.port2]);
    } catch (e) { end(false); }
  });
};
// 自動更新（老闆 2026-12-08「不要手動按更新」）：什麼時候換由 App 判斷（lib/widgets/auto_updater.dart）。
// 同一個新版 30 分鐘內只自動換一次：萬一載回來還是舊版（手機暫存、網路慢），不會一直重新整理，改由小鈴鐺提醒
window.ycAutoReload = function (tab) {
  try {
    var v = window.ycLatest || '', k = 'yc_auto_reload', last = (localStorage.getItem(k) || '').split('|');
    if (!v || (last[0] === v && Date.now() - (+last[1] || 0) < 30 * 60 * 1000)) return false;
    localStorage.setItem(k, v + '|' + Date.now());
  } catch (e) { return false; }
  window.ycMarkUpdated(tab);
  window.ycReload();
  return true;
};
// 存檔（所有匯出共用）：手機用分享選單（可選「儲存到檔案」），電腦和不支援分享的瀏覽器直接下載。
// 電腦（用滑鼠、觸控板的裝置）不跳分享選單（老闆 2026-12-13：Mac 上匯出損益表跳出 AirDrop，選了 iPhone 一直「等待中」，
// 檔案沒拿到）——macOS 的 Safari、Chrome 都支援分享檔案，原本會走分享選單，電腦上要的其實是存到「下載項目」。
window.ycIsDesktop = function () {
  try { return !!(window.matchMedia && window.matchMedia('(hover: hover) and (pointer: fine)').matches); }
  catch (e) { return false; }
};
window.ycSaveFile = async function (bytes, name, mime) {
  var file = new File([bytes], name, { type: mime });
  if (!window.ycIsDesktop() && navigator.canShare && navigator.share) {
    try {
      if (navigator.canShare({ files: [file] })) {
        await navigator.share({ files: [file], title: name });
        return 'shared';
      }
    } catch (e) {
      if (e && e.name === 'AbortError') return 'cancel';
    }
  }
  var url = URL.createObjectURL(file);
  var a = document.createElement('a');
  a.href = url; a.download = name; a.style.display = 'none';
  document.body.appendChild(a); a.click(); a.remove();
  setTimeout(function () { URL.revokeObjectURL(url); }, 30000);
  return 'downloaded';
};
// 另開一頁 HTML（點單的桌子 QR 列印，ops 0278）：開不了（被擋掉）回 false，App 改成存檔
window.ycOpenHtml = function (html) {
  try {
    var url = URL.createObjectURL(new Blob([html], { type: 'text/html;charset=utf-8' }));
    var w = window.open(url, '_blank');
    setTimeout(function () { URL.revokeObjectURL(url); }, 120000);
    return !!w;
  } catch (e) { return false; }
};
// 登入／註冊前的機器人驗證（公版，Cloudflare Turnstile；2026-12-02）。只有公版那一份 App 建置時有給 site key，
// Dart 才會呼叫；其他建置不會載入 Cloudflare 的程式。大部分人看不到任何畫面（自動通過），
// 需要確認時才跳出 Cloudflare 的小框。回傳一次性 token；按取消、逾時、載入失敗都丟錯（訊息是中文）。
window.ycCaptcha = function (siteKey) {
  return new Promise(function (ok, bad) {
    var done = false, wid = null;
    var wrap = document.createElement('div');
    wrap.style.cssText = 'position:fixed;inset:0;z-index:2147483000;display:flex;align-items:center;justify-content:center;background:rgba(10,10,9,.72)';
    var box = document.createElement('div');
    box.style.cssText = 'background:#16150F;border:1px solid #3A3426;border-radius:14px;padding:18px 18px 12px;color:#E9E4D8;font:15px/1.5 system-ui,sans-serif;text-align:center;min-width:300px';
    box.innerHTML = '<div style="margin-bottom:10px">確認你不是機器人…</div><div id="yc-cf"></div>';
    var cancel = document.createElement('button');
    cancel.textContent = '取消';
    cancel.style.cssText = 'margin-top:8px;background:none;border:0;color:#B9B2A2;font:inherit;padding:10px 16px;cursor:pointer';
    box.appendChild(cancel); wrap.appendChild(box); document.body.appendChild(wrap);
    function end(err, token) {
      if (done) return; done = true; clearTimeout(timer);
      try { if (wid !== null && window.turnstile) window.turnstile.remove(wid); } catch (e) {}
      wrap.remove();
      if (err) bad(new Error(err)); else ok(token);
    }
    cancel.onclick = function () { end('已取消'); };
    var timer = setTimeout(function () { end('驗證逾時，請再試一次'); }, 90000);
    function render() {
      if (done) return;
      wid = window.turnstile.render('#yc-cf', {
        sitekey: siteKey, action: 'auth', theme: 'dark', language: 'zh-tw',
        callback: function (t) { end(null, t); },
        'error-callback': function () { end('驗證沒有通過，請再試一次'); },
        'expired-callback': function () { end('驗證逾時，請再試一次'); }
      });
    }
    if (window.turnstile) { render(); return; }
    window.ycCaptchaReady = render;
    var sc = document.createElement('script');
    sc.src = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit&onload=ycCaptchaReady';
    sc.async = true;
    sc.onerror = function () { end('驗證程式下載失敗，請檢查網路'); };
    document.head.appendChild(sc);
  });
};
// 單張拍照與連續翻單共用下載，失敗後可重試。相機頁關閉時不會停止其他頁的單張辨識。
var ycTesseractDownload;
window.ycLoadTesseract = function () {
  if (window.Tesseract) return Promise.resolve(window.Tesseract);
  if (!ycTesseractDownload) {
    ycTesseractDownload = new Promise(function (ok, bad) {
      var sc = document.createElement('script');
      sc.src = 'https://cdn.jsdelivr.net/npm/tesseract.js@5.1.1/dist/tesseract.min.js';
      // 內容的指紋：外面那個網站的檔案被換掉就不執行（換版本要一起換；資安檢查 2026-12-22）
      sc.integrity = 'sha384-GJqSu7vueQ9qN0E9yLPb3Wtpd7OrgK8KmYzC8T1IysG1bcvxvIO4qtYR/D3A991F';
      sc.crossOrigin = 'anonymous';
      function fail() {
        clearTimeout(timeout);
        sc.remove();
        bad(new Error('辨識程式下載失敗，請檢查網路'));
      }
      var timeout = setTimeout(fail, 45000);
      sc.onload = function () {
        clearTimeout(timeout);
        if (window.Tesseract) ok(window.Tesseract);
        else fail();
      };
      sc.onerror = fail;
      document.head.appendChild(sc);
    }).catch(function (error) {
      ycTesseractDownload = null;
      throw error;
    });
  }
  return ycTesseractDownload;
};
window.ycOcr = async function (dataUrl) {
  var engine = await window.ycLoadTesseract();
  var worker = await engine.createWorker(['chi_tra', 'eng']);
  try {
    var r = await worker.recognize(dataUrl);
    return r.data.text || '';
  } finally {
    await worker.terminate();
  }
};
</script>"""
s = s.replace("</body>", scan + "\n</body>", 1)

# 同一份驅動也由 Node 測試。內嵌在 index，避免 App 更新後讀到舊版的相機腳本。
camera = pathlib.Path(__file__).with_name("vendor_camera.js").read_text(encoding="utf-8")
s = re.sub(r'<script id="yc-vendor-camera">.*?</script>', "", s, flags=re.S)
s = s.replace("</body>", '<script id="yc-vendor-camera">\n' + camera + '\n</script>\n</body>', 1)

p.write_text(s, encoding="utf-8")
print("index.html patched")
