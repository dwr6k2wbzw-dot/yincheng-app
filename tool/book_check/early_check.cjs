// 檢查網頁最前面那一段（tool/patch_index.py 的 yc-early）：一打開就一起下載的東西、網址帶正在跑的版本。
// App 所有的連線（含資料庫）都會經過它包的 fetch，壞了整個 App 打不開，所以每個 PR 都跑（test/release_test.dart）
// 跑法：node tool/book_check/early_check.cjs
const fs = require('fs');
const vm = require('vm');
const path = require('path');
const assert = require('assert');

const page = fs.readFileSync(path.join(__dirname, '..', 'patch_index.py'), 'utf8');
const SRC = page.match(/<script id="yc-early">([\s\S]*?)<\/script>/)[1];
const BASE = 'https://x.github.io/yincheng-app/';
const LIST = { engine: 'feed01', files: ['assets/FontManifest.json', 'assets/fonts/A.ttf'], db: 'https://abc.supabase.co' };

// 開一次網頁：v＝這一版的版本號（空的＝本機、功能許願的預覽，沒寫清單）、chrome＝哪一種瀏覽器
function open({ v = '', chrome = false, bad = () => false } = {}) {
  const asked = [], hints = [], scripts = [];
  let main = null; // 正在跑的主程式
  const window = {
    fetch(u, init) {
      asked.push([u, init]);
      return bad(u, asked) ? Promise.reject(new Error('offline')) : Promise.resolve({ ok: true, from: asked.length, u });
    },
  };
  const document = {
    baseURI: BASE,
    querySelector: () => main && { src: main },
    createElement: (tag) => ({ tag }),
    head: { appendChild: (e) => (e.tag === 'script' ? scripts : hints).push(e) },
  };
  const env = { window, document, URL, navigator: chrome ? { vendor: 'Google Inc.', userAgent: '' } : { vendor: 'Apple Computer, Inc.', userAgent: '' }, Intl: chrome ? { v8BreakIterator: 1, Segmenter: 1 } : { Segmenter: 1 } };
  if (chrome) env.ImageDecoder = 1;
  vm.runInNewContext(SRC.replace("/*yc-build*/''", `'${v}'`).replace('/*yc-early*/{}', v ? JSON.stringify(LIST) : '{}'), env);
  return { window, asked, hints, scripts, run: (ver) => { main = BASE + 'main.dart.js?v=' + ver; } };
}
const urls = (p) => p.asked.map((a) => a[0]);

(async () => {
  // 沒寫清單的：什麼都不先下載；資料庫的連線原封不動
  {
    const p = open(), init = { method: 'POST', body: 'x' };
    assert.strictEqual(p.asked.length + p.hints.length, 0);
    await p.window.fetch('https://abc.supabase.co/rest/v1/x?select=%2A', init);
    await p.window.fetch('data:text/plain,hi');
    await p.window.fetch({ url: 'request 物件' });
    assert.strictEqual(p.asked[0][0], 'https://abc.supabase.co/rest/v1/x?select=%2A');
    assert.strictEqual(p.asked[0][1], init);
    assert.strictEqual(p.asked[1][0], 'data:text/plain,hi');
    assert.strictEqual(p.asked[2][0].url, 'request 物件');
  }
  // 有清單的：畫圖引擎、主程式、字型一起開始，App 來要的時候用已經在下載的那一份，不會下載兩次
  {
    const p = open({ v: 'aaaaaaaa' });
    assert.deepStrictEqual(urls(p), ['https://www.gstatic.com/flutter-canvaskit/feed01/canvaskit.wasm', BASE + 'assets/FontManifest.json?v=aaaaaaaa', BASE + 'assets/fonts/A.ttf?v=aaaaaaaa']);
    assert.deepStrictEqual(p.hints.map((h) => [h.rel, h.href]), [['preload', 'main.dart.js?v=aaaaaaaa'], ['modulepreload', 'https://www.gstatic.com/flutter-canvaskit/feed01/canvaskit.js'], ['preconnect', 'https://abc.supabase.co']]);
    p.run('aaaaaaaa');
    assert.strictEqual((await p.window.fetch('assets/FontManifest.json')).from, 2);
    assert.strictEqual((await p.window.fetch('https://www.gstatic.com/flutter-canvaskit/feed01/canvaskit.wasm')).from, 1);
    assert.strictEqual(p.asked.length, 3, '沒有重新下載');
    await p.window.fetch('assets/FontManifest.json');
    assert.strictEqual(p.asked.length, 4, '第二次要就再拿一次');
    await p.window.fetch('assets/logo.png');
    assert.strictEqual(p.asked[4][0], BASE + 'assets/logo.png?v=aaaaaaaa');
  }
  // Chrome 用小一點的那一份畫圖引擎（跟 Flutter 自己的載入程式同一個規則，不然會下載兩份）
  assert.ok(urls(open({ v: 'aaaaaaaa', chrome: true }))[0].endsWith('/feed01/chromium/canvaskit.wasm'));
  // 先用上一版的程式打開：字型照正在跑的那一版要
  {
    const p = open({ v: 'bbbbbbbb' });
    p.run('aaaaaaaa');
    assert.strictEqual((await p.window.fetch('assets/fonts/A.ttf')).u, BASE + 'assets/fonts/A.ttf?v=aaaaaaaa');
  }
  // 先下載的那一份斷線了：App 要的時候再拿一次
  {
    const p = open({ v: 'aaaaaaaa', bad: (u, asked) => u.includes('A.ttf') && asked.length < 4 });
    p.run('aaaaaaaa');
    assert.strictEqual((await p.window.fetch('assets/fonts/A.ttf')).ok, true);
    assert.strictEqual(p.asked.length, 4);
  }
  // 其他畫面的程式帶正在跑的版本；下載好、失敗都有回
  {
    const p = open({ v: 'aaaaaaaa' }), got = [];
    p.run('aaaaaaaa');
    p.window.dartDeferredLibraryLoader(BASE + 'main.dart.js_1.part.js', () => got.push('ok'), (e) => got.push(String(e)));
    p.window.dartDeferredLibraryLoader(BASE + 'main.dart.js_1.part.js?dart2jsRetry=1', () => got.push('ok'), (e) => got.push(String(e)));
    assert.deepStrictEqual(p.scripts.map((s) => s.src), [BASE + 'main.dart.js_1.part.js?v=aaaaaaaa', BASE + 'main.dart.js_1.part.js?dart2jsRetry=1&v=aaaaaaaa']);
    p.scripts[0].onload(); p.scripts[1].onerror();
    assert.deepStrictEqual(got, ['ok', 'Error: 下載失敗']);
  }
  // 有沒有新版：看正在跑的主程式，不看網頁（網頁是新版、啟動檔剛好拿不到，先用上一版打開的那一次；GPT 複驗 SP30）
  {
    const src = page.match(/window\.ycCheckUpdate = (async function \(\) \{[\s\S]*?\n\});/)[1];
    const check = (build, running, site) => {
      const p = open({ v: 'bbbbbbbb' });
      if (running) p.run(running);
      p.window.ycBuild = build;
      return vm.runInNewContext(`(${src})`, { window: p.window, Date, fetch: async () => ({ ok: true, text: async () => site + '\n' }) })();
    };
    assert.strictEqual(await check('bbbbbbbb', 'bbbbbbbb', 'bbbbbbbb'), false);
    assert.strictEqual(await check('bbbbbbbb', 'aaaaaaaa', 'bbbbbbbb'), true, '網頁是新的，跑的是舊的');
    assert.strictEqual(await check('stale', 'aaaaaaaa', 'bbbbbbbb'), true);
    assert.strictEqual(await check('aaaaaaaa', 'aaaaaaaa', 'bbbbbbbb'), true);
    assert.strictEqual(await check('bbbbbbbb', '', 'bbbbbbbb'), false, '主程式的網址不帶版本號（本機）');
  }
  console.log('early_check OK');
  finished = true;
})().catch((e) => { console.error(e); process.exit(1); });
// 等不到的東西會讓 node 安靜地結束、結束碼是 0：沒跑到最後一行就算沒過
let finished = false;
process.on('exit', () => { if (!finished && !process.exitCode) { console.error('early_check 沒有跑完'); process.exitCode = 1; } });
