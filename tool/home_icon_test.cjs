// node --test tool/home_icon_test.cjs
// 用合成像素和模擬 DOM 驗證實際注入的 JS，記錄每張 PNG 的取景位置、底色及安裝資訊。
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const boot = fs.readFileSync(__dirname + '/saas_boot.py', 'utf8');
const begin = boot.lastIndexOf('\n(function () {', boot.indexOf('window.ycPreviewHomeIcon'));
const code = boot.slice(begin, boot.indexOf('</script>', begin));

function pixels(draw) {
  const data = new Uint8ClampedArray(32 * 32 * 4);
  for (let y = 0; y < 32; y++) {
    for (let x = 0; x < 32; x++) {
      const rgb = draw(x, y);
      if (rgb) data.set([...rgb, 255], (y * 32 + x) * 4);
    }
  }
  return {naturalWidth: 32, naturalHeight: 32, data};
}
function badge(margin) {
  return pixels((x, y) => {
    const dx = Math.min(x, 31 - x) - margin, dy = Math.min(y, 31 - y) - margin;
    if (dx < 0 || dy < 0 || dx + dy < 3) return;
    return dx > 7 && dy > 7 ? [249, 211, 108] : [25, 65, 77];
  });
}
const word = rgb => pixels((x, y) => x >= 4 && x < 28 && x % 3 !== 0 && y >= 12 && y < 20 && rgb);
function deferred() {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return {promise, resolve};
}

function setup(options = {}) {
  const baseURI = 'https://unit.example/saas/';
  const touch = {href: 'touch.png'}, icon = {href: 'app.png'}, manifest = {href: 'manifest.json'};
  const title = {content: '掌燈'};
  const tags = {
    'link[rel="apple-touch-icon"]': touch, 'link[rel="icon"]': icon,
    'link[rel="manifest"]': manifest, 'meta[name="apple-mobile-web-app-title"]': title,
  };
  const frames = new Map(), blobs = new Map();
  const document = {
    title: title.content, baseURI, querySelector: key => tags[key],
    createElement(tag) {
      assert.equal(tag, 'canvas');
      const context = {
        fillRect(...area) { this.fill = area; },
        drawImage(image, ...args) { this.image = image; this.draw = args; },
        getImageData() { return this.image; },
      };
      return {
        getContext: () => context,
        toDataURL(type) {
          const uri = 'data:' + type + ';base64,' + frames.size;
          frames.set(uri, {size: this.width, color: context.fillStyle, fill: context.fill, draw: context.draw});
          return uri;
        },
      };
    },
  };
  class Image {
    set src(fixture) {
      Promise.resolve(fixture).then(frame => {
        if (frame === 'error') return this.onerror();
        Object.assign(this, frame);
        this.onload();
      });
    }
  }
  let serial = 0;
  class MockURL extends URL {
    static createObjectURL(blob) { const url = 'blob:' + serial++; blobs.set(url, blob); return url; }
    static revokeObjectURL(url) { blobs.delete(url); }
  }
  const location = {href: baseURI + (options.query || '')};
  const history = {state: {current: 1}, replaceState(state, _, href) {
    assert.equal(state, this.state);
    location.href = href;
  }};
  const window = {location, history};
  const base = {display: 'standalone', start_url: options.start || '.', icons: [{src: 'default.png'}]};
  const fetch = options.fetch || (async () => ({json: async () => base}));
  vm.runInNewContext(code, {window, document, Image, Blob, URL: MockURL, fetch, clearTimeout,
    setTimeout: options.setTimeout || setTimeout});
  const read = async () => JSON.parse(await blobs.get(manifest.href).text());
  return {set: window.ycSetHomeIcon, preview: window.ycPreviewHomeIcon, data: window.ycHomeIconData,
    document, location, read, touch, title, icon, manifest, frames, blobs, baseURI};
}

test('圓角和透明留邊都裁成滿版，iOS 與 Android 取景一致，兩參數呼叫仍可用', async () => {
  for (const margin of [0, 4]) {
    const d = setup();
    assert.equal(await d.set('  範例店  ', badge(margin)), true);
    const m = await d.read();
    assert.equal(m.name, '範例店');
    assert.equal(m.short_name, d.title.content);
    assert.equal(m.name, d.document.title);
    assert.equal(m.start_url, d.baseURI);
    assert.equal(m.id, undefined);
    assert.equal(m.scope, d.baseURI);
    assert.equal(d.data(), d.touch.href);
    assert.equal(m.icons[0].src, d.icon.href);
    assert.ok(m.icons.every(icon => icon.purpose.includes('maskable')));
    const sources = [d.touch.href, ...m.icons.map(icon => icon.src)];
    assert.deepEqual(sources.map(uri => d.frames.get(uri).size), [180, 192, 512]);
    for (const uri of sources) {
      const {size, color, draw, fill} = d.frames.get(uri);
      const w = 32 - 2 * margin;
      assert.equal(color, 'rgb(25,65,77)');
      assert.deepEqual(fill, [0, 0, size, size]);
      assert.deepEqual(draw, [margin, margin, w, w, 0, 0, size, size]);
    }
  }
});

test('去背文字自動選對比色，預覽可指定底色，不變更當下安裝資訊', async () => {
  const d = setup();
  await d.set('範例店', badge(0), '', 'one');
  const active = [d.data(), d.manifest.href, d.location.href];
  const dark = word([0, 0, 0]), light = word([255, 255, 255]);
  const a = d.frames.get(await d.preview(dark, 'invalid'));
  assert.equal(a.color, '#F4EFE6');
  assert.equal(a.size, 512);
  assert.deepEqual(a.draw.slice(0, 4), [4, 12, 23, 8]);
  assert.ok(Math.hypot(a.draw[6], a.draw[7]) <= 0.8 * a.size + 1e-8);
  assert.equal(d.frames.get(await d.preview(light)).color, '#20353B');
  const custom = d.frames.get(await d.preview(light, '#325E45'));
  assert.equal(custom.color, '#325E45');
  await assert.rejects(d.preview(pixels(() => null)), /Empty logo/);
  assert.deepEqual([d.data(), d.manifest.href, d.location.href], active);
  assert.equal((await d.read()).name, '範例店');
  await d.set('範例店', light, '#325E45', 'one');
  assert.deepEqual(d.frames.get((await d.read()).icons[1].src), custom);
});

test('同名店各有啟動網址，有無圖皆適用。安裝清單不包含其他網址資料，分享連結保留原參數', async () => {
  const d = setup({query: '?auto=1&open=report&homeStore=old#page', start: './?discard=1#discard'});
  await d.set('範例店', badge(0), '', 'one');
  const first = await d.read(), oldBlob = d.manifest.href;
  assert.equal(first.id, d.baseURI + '?homeStore=one');
  assert.equal(first.start_url, first.id + '&auto=1');
  assert.equal(first.scope, d.baseURI);
  assert.equal(await d.set('範例店', '', '', 'two'), true);
  const second = await d.read();
  assert.equal(second.id, d.baseURI + '?homeStore=two');
  assert.equal(second.start_url, second.id + '&auto=1');
  assert.equal(second.icons[0].src, d.baseURI + 'default.png');
  assert.equal(d.location.href, d.baseURI + '?auto=1&open=report&homeStore=two#page');
  assert.equal(d.blobs.has(oldBlob), false);
  await d.set('', '');
  assert.equal(d.location.href, d.baseURI + '?auto=1&open=report#page');
  assert.equal(d.manifest.href, 'manifest.json');
  assert.equal(d.blobs.size, 0);
});

test('切店立即清掉舊圖，舊要求晚完成或新圖讀不到都不會帶回前店資料', async () => {
  const d = setup(), slow = deferred();
  await d.set('甲', badge(0));
  const old = d.set('乙', slow.promise, '', 'two');
  assert.equal(d.data(), 'touch.png');
  assert.equal(d.icon.href, 'app.png');
  assert.equal(d.manifest.href, 'manifest.json');
  for (const bad of ['error', pixels(() => null)]) {
    assert.equal(await d.set('丙', bad, '', 'three'), false);
    assert.equal(d.data(), 'touch.png');
  }
  slow.resolve(badge(4));
  assert.equal(await old, false);
  assert.equal(d.title.content, '丙');
  assert.equal((await d.read()).name, '丙');
  assert.equal((await d.read()).start_url, d.baseURI + '?homeStore=three');
});

test('登出後才下載完的安裝清單不會覆蓋預設值', async () => {
  const slow = deferred();
  const d = setup({fetch: () => slow.promise});
  const old = d.set('甲', '', '', 'one');
  await d.set('', '');
  slow.resolve({json: async () => ({name: '舊資料'})});
  assert.equal(await old, false);
  assert.equal(d.blobs.size, 0);
  assert.equal(d.manifest.href, 'manifest.json');
  assert.equal(d.title.content, '掌燈');
  assert.equal(d.location.href, d.baseURI);
});

test('離線讀取安裝清單逾時仍有店名圖示，下一次連線可重試', async () => {
  let calls = 0;
  const d = setup({fetch: async () => ++calls === 1 ? new Promise(() => {}) : {json: async () => ({lang: 'zh'})},
    setTimeout: fn => setTimeout(fn, 1)});
  assert.equal(await d.set('甲', badge(0), '', 'one'), true);
  assert.equal((await d.read()).name, '甲');
  assert.equal(await d.set('乙', badge(4)), true);
  assert.equal((await d.read()).lang, 'zh');
});

test('圖片與清單都逾時，仍可用預設圖示安裝到指定店家', async () => {
  const blocked = new Promise(() => {});
  const d = setup({fetch: () => blocked, setTimeout: fn => setTimeout(fn, 1)});
  assert.equal(await d.set('甲店', blocked, '', 'one'), false);
  const m = await d.read();
  assert.equal(m.name, '甲店');
  assert.equal(m.id, d.baseURI + '?homeStore=one');
  assert.deepEqual(m.icons.map(i => i.src), [d.baseURI + 'icons/Icon-192.png', d.baseURI + 'icons/Icon-512.png']);
  assert.equal(d.data(), 'touch.png');
  await assert.rejects(d.preview(blocked), /timeout/);
});
