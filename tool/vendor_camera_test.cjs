// node --test tool/vendor_camera_test.cjs
// 不取用真實鏡頭、單據或網路。模擬播放器、權限、灰階畫面與本機 OCR 回應。
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const driver = fs.readFileSync(__dirname + '/vendor_camera.js', 'utf8');
const patch = fs.readFileSync(__dirname + '/patch_index.py', 'utf8');
const load = patch.slice(patch.indexOf('var ycTesseractDownload;'), patch.indexOf('</script>', patch.indexOf('window.ycOcr =')));
const flush = () => new Promise(resolve => setImmediate(resolve));
const deferred = () => {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return {promise, resolve};
};

function scene(background, ink = 0) {
  const data = new Uint8ClampedArray(128 * 128 * 4);
  for (let i = 0; i < data.length / 4; i++) {
    const line = (Math.floor(i / 128) + ink) % 12 === 0 && i % 128 < 110;
    const v = ink && line ? 32 : background;
    data.set([v, v, v, 255], i * 4);
  }
  return {data};
}
const paper = scene(219, 1), other = scene(227, 5);
const table = scene(80), glare = scene(255), covered = scene(0);

function setup(options = {}) {
  const events = [], shots = [], timers = new Set();
  let now = 0, frame = paper, reads = 0, workers = 0, released = 0, stopped = 0, requested = 0;
  const track = Object.assign(new EventTarget(), {
    readyState: 'live', muted: false, stop() { stopped++; },
  });
  const stream = {getTracks: () => [track], getVideoTracks: () => [track]};
  const video = Object.assign(new EventTarget(), {
    style: {}, isConnected: true, videoWidth: 1920, videoHeight: 1080,
    readyState: 4, currentTime: 0, paused: true,
    async play() { this.paused = false; },
    pause() { this.paused = true; },
  });
  const worker = {
    async recognize(canvas) {
      reads++;
      shots.push(canvas);
      assert.equal(canvas.width, 1920);
      if (options.recognize) return options.recognize(reads);
      return {data: {text: '範例單號 123', confidence: 95}};
    },
    async terminate() { released++; },
  };
  const window = new EventTarget();
  window.Tesseract = {
    async createWorker(langs) {
      workers++;
      assert.deepEqual([...langs], ['chi_tra', 'eng']);
      if (options.startWorker) await options.startWorker;
      return worker;
    },
  };
  const navigator = {mediaDevices: {
    async getUserMedia(constraints) {
      requested++;
      assert.equal(constraints.audio, false);
      assert.equal(constraints.video.facingMode.ideal, 'environment');
      if (options.permission) await options.permission();
      return stream;
    },
  }};
  const document = Object.assign(new EventTarget(), {
    hidden: false,
    createElement(name) {
      assert.equal(name, 'canvas');
      return {getContext: () => ({drawImage() {}, getImageData: () => frame})};
    },
  });
  function schedule(fn, ms, repeat = false) {
    const it = {fn, ms, repeat, deadline: now + ms};
    timers.add(it);
    return it;
  }
  const cancel = it => timers.delete(it);
  vm.runInNewContext(load + '\n' + driver, {
    window, navigator, document, performance: {now: () => now},
    setInterval: (fn, ms) => schedule(fn, ms, true), clearInterval: cancel,
    setTimeout: schedule, clearTimeout: cancel,
  });
  const start = () => window.ycVendorCamera(video, (kind, id, text, confidence, reason) => {
    events.push({kind, id, text, confidence, reason});
    return kind === 'sample' && id % 2 === 0;
  });
  const count = kind => events.filter(e => e.kind === kind).length;
  return {
    track, video, document, window, navigator, events, shots, count, start,
    stats: () => ({requested, stopped, workers, released, reads, timers: timers.size}),
    async tick(scene, steps = 1, frozen = false) {
      frame = scene;
      for (let i = 0; i < steps; i++) {
        now += 180;
        if (!frozen) video.currentTime += .18;
        for (const task of [...timers]) {
          if (task.deadline > now || !timers.has(task)) continue;
          if (task.repeat) task.deadline = now + task.ms;
          else timers.delete(task);
          task.fn();
        }
        await flush();
      }
    },
  };
}

test('只在啟動後開後鏡頭，兩次取樣共用本機 worker，穩定看到空桌才能翻第二張', async () => {
  const env = setup();
  assert.equal(env.stats().requested, 0);
  const session = env.start();
  await flush();
  assert.ok(env.video.srcObject);
  assert.ok(env.video.playsInline && env.video.muted);
  for (let i = 0; i < 10; i++) await env.tick(i % 2 ? paper : other);
  assert.equal(env.stats().reads, 0);
  await env.tick(paper, 18);
  assert.deepEqual(env.events.filter(e => e.kind === 'sample').map(e => e.id), [1, 2]);
  assert.equal(env.stats().reads, 2);
  // 反光、短暫移開、遮住鏡頭或直接換一張都不可解鎖。
  await env.tick(glare, 8);
  await env.tick(table, 4);
  await env.tick(covered, 8);
  await env.tick(other, 12);
  assert.equal(env.count('pageLeft'), 0);
  assert.equal(env.stats().reads, 2);
  await env.tick(table, 7);
  assert.equal(env.count('pageLeft'), 1);
  await env.tick(other, 13);
  assert.equal(env.count('sample'), 4);
  assert.equal(env.stats().workers, 1);
  session.stop();
  session.stop();
  assert.equal(env.video.srcObject, null);
  assert.ok(env.shots.every(canvas => canvas.width === 0 && canvas.height === 0));
  assert.deepEqual(env.stats(), {requested: 1, stopped: 1, workers: 1, released: 1, reads: 4, timers: 0});
});

test('辨識時翻頁，舊頁的結果不得送回。低信心詞不會被全頁高分蓋掉', async () => {
  const late = deferred();
  const env = setup({recognize: n => n === 1 ? late.promise : {
    data: {text: 'B', confidence: 97, words: [{text: 'A-123', confidence: 50}]},
  }});
  env.start();
  await flush();
  await env.tick(paper, 6);
  await env.tick(other, 2);
  late.resolve({data: {text: 'A', confidence: 98}});
  await flush();
  await env.tick(other, 6);
  assert.equal(env.count('interrupt'), 1);
  assert.equal(env.count('sample'), 1);
  assert.equal(env.events.at(-1).text, 'B');
  assert.equal(env.events.at(-1).confidence, 0);
});

test('播放停格不算獨立取樣，逾時關鏡頭', async () => {
  const env = setup();
  env.start();
  await flush();
  await env.tick(paper, 6);
  await env.tick(paper, 30, true);
  assert.equal(env.count('sample'), 1);
  assert.equal(env.events.at(-1).reason, 'camera');
  assert.equal(env.stats().stopped, 1);
});

test('瀏覽器有提供影格通知時，單靠時間軸前進不算新影格，停止後取消通知', async () => {
  const env = setup();
  let notify, requested = 0, cancelled;
  env.video.requestVideoFrameCallback = fn => { notify = fn; return ++requested; };
  env.video.cancelVideoFrameCallback = id => { cancelled = id; };
  const session = env.start();
  await flush();
  await env.tick(paper, 8);
  assert.equal(env.stats().reads, 0);
  for (let i = 0; i < 6; i++) {
    notify();
    await env.tick(paper);
  }
  assert.equal(env.count('sample'), 1);
  await env.tick(paper, 8);
  assert.equal(env.count('sample'), 1);
  session.stop();
  assert.equal(cancelled, requested);
});

for (const [target, event] of [
  ['document', 'visibilitychange'], ['document', 'freeze'], ['window', 'pagehide'],
  ['window', 'offline'], ['track', 'ended'], ['track', 'mute'], ['video', 'pause'],
]) {
  test(event + ' 停止取樣，回到前景或遲到的 OCR 回覆都不會重新啟動', async () => {
    const late = deferred();
    const env = setup({recognize: () => late.promise});
    const session = env.start();
    await flush();
    await env.tick(paper, 6);
    if (event === 'visibilitychange') env.document.hidden = true;
    env[target].dispatchEvent(new Event(event));
    env.document.hidden = false;
    env.document.dispatchEvent(new Event('visibilitychange'));
    late.resolve({data: {text: 'A', confidence: 99}});
    await flush();
    await env.tick(paper, 20);
    session.stop();
    assert.equal(env.count('sample'), 0);
    assert.equal(env.count('closed'), 1);
    assert.deepEqual(env.stats(), {requested: 1, stopped: 1, workers: 1, released: 1, reads: 1, timers: 0});
  });
}

test('等待相機權限期間取消，遲到的串流會關掉', async () => {
  const gate = deferred();
  const env = setup({permission: () => gate.promise});
  const session = env.start();
  await flush();
  session.stop();
  gate.resolve();
  await flush();
  assert.equal(env.stats().stopped, 1);
  assert.equal(env.stats().workers, 0);
  assert.equal(env.events.length, 0);
});

test('拒絕權限和不支援相機會結束，不會開啟辨識', async () => {
  for (const reason of ['permission', 'unsupported']) {
    const env = setup({permission: () => { throw new DOMException('', 'NotAllowedError'); }});
    if (reason === 'unsupported') delete env.navigator.mediaDevices;
    env.start();
    await flush();
    assert.equal(env.events.at(-1).reason, reason);
    assert.equal(env.stats().timers, 0);
    assert.equal(env.stats().workers, 0);
  }
});

test('下載中的辨識引擎即使在停止後才備妥也會釋放', async () => {
  const gate = deferred();
  const env = setup({startWorker: gate.promise});
  const session = env.start();
  await flush();
  session.stop();
  gate.resolve();
  await flush();
  assert.equal(env.stats().stopped, 1);
  assert.equal(env.stats().released, 1);
  assert.equal(env.events.length, 0);
});

test('OCR 無回應超時會釋放相機與 worker', async () => {
  const env = setup({recognize: () => new Promise(() => {})});
  env.start();
  await flush();
  await env.tick(paper, 260);
  assert.equal(env.events.at(-1).reason, 'ocr');
  assert.equal(env.stats().stopped, 1);
  assert.equal(env.stats().released, 1);
});

test('連續開啟只允許一個 session，前一個延遲停止不影響新的', async () => {
  const env = setup();
  const a = env.start();
  await flush();
  const b = env.start();
  await flush();
  a.stop();
  await env.tick(paper, 12);
  assert.equal(env.count('sample'), 2);
  b.stop();
  assert.equal(env.stats().stopped, 2);
  assert.equal(env.stats().released, 2);
});

test('原單張拍照功能仍可使用。辨識下載共用、失敗可重試', async () => {
  const window = {}, scripts = [];
  const document = {createElement: () => ({remove() {}}), head: {appendChild: el => scripts.push(el)}};
  vm.runInNewContext(load, {window, document, setTimeout, clearTimeout});
  const a = window.ycLoadTesseract(), b = window.ycLoadTesseract();
  assert.equal(a, b);
  scripts[0].onerror();
  await assert.rejects(a);
  const photo = window.ycOcr('local-image');
  assert.equal(scripts.length, 2);
  let released = false;
  window.Tesseract = {createWorker: async () => ({
    recognize: async text => ({data: {text}}),
    terminate: async () => { released = true; },
  })};
  scripts[1].onload();
  assert.equal(await photo, 'local-image');
  assert.equal(released, true);
});
