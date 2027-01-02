// 驗收版才有：預覽平常不啟動 sw.js，這裡打開；畫面左下角顯示照片真的下載了幾次、手機裡存了幾張
(function () {
  var old = new URLSearchParams(location.search).get('old') === '1', K = 'qa_photo_' + (old ? 'old' : 'new'), s = { n: 0, b: 0 }, saved = 0;
  try { s = JSON.parse(localStorage.getItem(K)) || s; } catch (e) {}
  var d = document.createElement('div');
  d.id = 'qa';
  d.style.cssText = 'position:fixed;left:8px;bottom:92px;z-index:9999;background:rgba(20,60,120,.94);color:#fff;border-radius:10px;padding:6px 10px;font:600 12px/1.5 -apple-system,BlinkMacSystemFont,sans-serif';
  var t = document.createElement('span'), b = document.createElement('button');
  b.textContent = '歸零'; b.style.cssText = 'margin-left:8px;font:inherit;color:#fff;background:transparent;border:1px solid #fff;border-radius:6px;padding:2px 8px';
  b.onclick = function () { s = { n: 0, b: 0 }; keep(); };
  d.appendChild(t); d.appendChild(b); document.body.appendChild(d);
  function keep() { try { localStorage.setItem(K, JSON.stringify(s)); } catch (e) {} draw(); }
  function draw() { t.textContent = (old ? '改之前' : '改之後') + '：下載 ' + s.n + ' 次・' + (s.b / 1048576).toFixed(1) + ' MB｜手機裡存 ' + saved + ' 張'; }
  if ('serviceWorker' in navigator) {
    navigator.serviceWorker.register('sw.js', { updateViaCache: 'none' }).catch(function (e) { t.textContent = '存不了：' + e; });
    navigator.serviceWorker.addEventListener('message', function (e) { if (e.data && e.data.type === 'yc-qa') { s.n++; s.b += e.data.n; keep(); } });
  } else { t.textContent = '這個瀏覽器不能用'; }
  setInterval(async function () {
    try {
      if (!(await caches.keys()).includes('yc-photos')) saved = 0;
      else saved = (await (await caches.open('yc-photos')).keys()).filter(function (r) { return r.url.includes('/qa/storage/'); }).length;
      draw();
    } catch (e) {}
  }, 700);
  draw();
})();
