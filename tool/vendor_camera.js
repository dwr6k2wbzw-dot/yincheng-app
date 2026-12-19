// 由 patch_index.py 內嵌。只在使用者開啟翻單後取用鏡頭。取樣和 OCR 都留在裝置內。
(function () {
  'use strict';

  const SIDE = 128;
  const STEP = 180;
  const STILL = 650;
  const EMPTY = 900;
  let active = null;

  // 以中央區域判斷紙張、文字線條與移動。實際辨識則保留預覽的完整範圍。
  function measure(video, ctx) {
    const w = video.videoWidth, h = video.videoHeight;
    ctx.drawImage(video, w * .08, h * .08, w * .84, h * .84, 0, 0, SIDE, SIDE);
    const rgba = ctx.getImageData(0, 0, SIDE, SIDE).data;
    const gray = new Uint8Array(SIDE * SIDE);
    let sum = 0, squares = 0, edges = 0;
    for (let i = 0; i < gray.length; i++) {
      const k = i * 4;
      const v = gray[i] = (rgba[k] + 2 * rgba[k + 1] + rgba[k + 2]) >> 2;
      sum += v;
      squares += v * v;
      if ((i % SIDE && Math.abs(v - gray[i - 1]) > 24) ||
          (i >= SIDE && Math.abs(v - gray[i - SIDE]) > 24)) edges++;
    }
    const mean = sum / gray.length;
    const variance = squares / gray.length - mean * mean;
    return {
      gray, mean,
      paper: mean >= 110 && edges > gray.length * .012,
      // 反光、蓋住鏡頭全黑、移動中的紙或直接疊放另一張，都不能算空桌。
      empty: mean >= 15 && mean <= 155 && variance < 18 ** 2 && edges < gray.length * .004,
    };
  }

  // 和穩定期的第一幀比，避免每幀只動一點點卻累積成整張移動。
  function stable(a, b) {
    if (!a || Math.abs(a.mean - b.mean) > 6) return false;
    let changes = 0, total = 0;
    for (let i = 0; i < b.gray.length; i++) {
      const d = Math.abs(a.gray[i] - b.gray[i]);
      total += d;
      if (d > 20) changes++;
    }
    return total < b.gray.length * 6 && changes < b.gray.length * .025;
  }

  function release(stream) {
    if (stream) for (const track of stream.getTracks()) track.stop();
  }

  function terminate(worker) {
    if (worker) void worker.terminate().catch(() => {});
  }

  window.ycVendorCamera = function (video, report) {
    if (active) active.close('background');
    let stream, worker, timer, timeout, probe, shot;
    let closed = false, busy = false, frameId = 0, revision = 0;
    let reference = null, since = 0, pending = null;
    let locked = false, priorMean = 0, lastTime = -1, lastFresh = 0;
    let frameRequest, presented = 0, sampled = 0;
    const remove = [];
    const session = { stop: () => close(), close };
    active = session;

    function listen(node, event, callback) {
      node.addEventListener(event, callback);
      remove.push(() => node.removeEventListener(event, callback));
    }

    function close(reason) {
      if (closed) return;
      closed = true;
      if (active === session) active = null;
      clearInterval(timer);
      clearTimeout(timeout);
      if (frameRequest != null) video.cancelVideoFrameCallback(frameRequest);
      for (const unregister of remove) unregister();
      release(stream);
      video.pause();
      video.srcObject = null;
      terminate(worker);
      if (shot) shot.width = shot.height = 0;
      if (probe) probe.width = probe.height = 0;
      pending = reference = stream = worker = null;
      if (reason) report('closed', 0, '', 0, reason);
      report = null;
    }

    function watch(reason, ms) {
      clearTimeout(timeout);
      timeout = setTimeout(() => close(reason), ms);
    }

    function alive() {
      if (document.hidden) close('background');
      if (navigator.onLine === false) close('offline');
      return !closed;
    }

    function reset() {
      if (reference) {
        revision++;
        reference = pending = null;
        report('interrupt', 0, '', 0, '');
      }
    }

    // 支援影格通知的瀏覽器直接數新影格，避免直播時時間軸有走但畫面已凍結。
    function onFrame() {
      if (closed) return;
      presented++;
      frameRequest = video.requestVideoFrameCallback(onFrame);
    }

    async function recognize(token) {
      busy = true;
      watch('ocr', 45000);
      try {
        const w = video.videoWidth, h = video.videoHeight;
        const scale = Math.min(1, 1920 / Math.max(w, h));
        shot.width = Math.round(w * scale);
        shot.height = Math.round(h * scale);
        shot.getContext('2d').drawImage(video, 0, 0, shot.width, shot.height);
        const {data} = await worker.recognize(shot);
        if (!alive() || revision !== token) return;
        // 還要等下一個新影格通過穩定檢查，才把文字交回畫面。
        // 有單詞分數時，再擋整頁平均分數很高、局部單號或金額卻讀不清的情況。
        const uncertain = Array.isArray(data.words) && data.words.some(word =>
          /[A-Za-z0-9一-龥]/.test(word.text) && word.confidence < 65);
        pending = {
          text: data.text || '',
          confidence: !uncertain && Number.isFinite(data.confidence) ? data.confidence : 0,
        };
      } catch (_) {
        close('ocr');
      } finally {
        clearTimeout(timeout);
        shot.width = shot.height = 0;
        busy = false;
      }
    }

    function sample() {
      if (!alive()) return;
      if (!video.isConnected || video.paused || stream.getVideoTracks().some(t => t.readyState !== 'live' || t.muted)) {
        return close('camera');
      }
      const now = performance.now();
      // 冷凍畫面或背景分頁的補發計時都不算第二次取樣。
      if (now - lastFresh > 5000) return close('camera');
      if (now - lastFresh > 700) reset();
      if (closed || !video.videoWidth || !video.videoHeight || video.readyState < 2) return;
      if (frameRequest != null ? presented === sampled : video.currentTime === lastTime) return;
      sampled = presented;
      lastTime = video.currentTime;
      lastFresh = now;
      const frame = measure(video, probe.getContext('2d', {willReadFrequently: true}));
      if (locked) {
        if (reference && !stable(reference, frame)) {
          if (reference.empty) reference = null;
          else reset();
        }
        if (closed || !frame.empty || frame.mean > priorMean - 40) {
          if (reference && reference.empty) reference = null;
          return;
        }
        if (!reference) {
          reference = frame;
          since = now;
        } else if (now - since >= EMPTY) {
          locked = false;
          reference = null;
          report('pageLeft', 0, '', 0, '');
        }
        return;
      }
      if (!frame.paper || !stable(reference, frame)) {
        reset();
        if (!closed && frame.paper) {
          reference = frame;
          since = now;
        }
        return;
      }
      if (busy || now - since < STILL) return;
      if (pending) {
        const result = pending;
        pending = null;
        // Dart 以兩次獨立取樣的欄位比對。回傳 true 後，在紙張移開之前不再送樣。
        locked = report('sample', ++frameId, result.text, result.confidence, '') === true;
        priorMean = frame.mean;
        since = now;
        return;
      }
      report('reading', 0, '', 0, '');
      if (alive()) void recognize(revision);
    }

    async function open() {
      let failure = 'camera';
      try {
        if (!alive()) return;
        if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) return close('unsupported');
        watch('permission', 45000);
        const media = await navigator.mediaDevices.getUserMedia({
          audio: false,
          video: {facingMode: {ideal: 'environment'}, width: {ideal: 1920}, height: {ideal: 1440}},
        });
        if (!alive()) return release(media);
        stream = media;
        watch('camera', 15000);
        const tracks = stream.getVideoTracks();
        if (!tracks.length || tracks.some(t => t.readyState !== 'live')) return close('camera');
        for (const track of tracks) {
          listen(track, 'ended', () => close('camera'));
          listen(track, 'mute', () => close('camera'));
        }
        video.muted = true;
        video.playsInline = true;
        video.autoplay = true;
        Object.assign(video.style, {
          width: '100%', height: '100%', objectFit: 'contain', pointerEvents: 'none',
        });
        video.srcObject = stream;
        await video.play();
        if (!alive()) return;
        listen(video, 'pause', () => close('background'));
        failure = 'ocr';
        watch('ocr', 90000);
        const engine = await window.ycLoadTesseract();
        if (!alive()) return;
        const local = await engine.createWorker(['chi_tra', 'eng'], 1, {
          errorHandler: () => close('ocr'),
        });
        if (!alive()) return terminate(local);
        worker = local;
        clearTimeout(timeout);
        probe = document.createElement('canvas');
        probe.width = probe.height = SIDE;
        shot = document.createElement('canvas');
        if (video.requestVideoFrameCallback && video.cancelVideoFrameCallback) {
          frameRequest = video.requestVideoFrameCallback(onFrame);
        }
        lastFresh = performance.now();
        timer = setInterval(() => {
          try { sample(); } catch (_) { close('camera'); }
        }, STEP);
        report('ready', 0, '', 0, '');
      } catch (error) {
        close(error && error.name === 'NotAllowedError' ? 'permission' : failure);
      }
    }

    listen(document, 'visibilitychange', alive);
    listen(window, 'pagehide', () => close('background'));
    listen(window, 'offline', () => close('offline'));
    listen(document, 'freeze', () => close('background'));
    listen(video, 'error', () => close('camera'));
    // 讓 Dart 先拿到可取消的 session，包含權限提示尚未回來的時間。
    Promise.resolve().then(open);
    return session;
  };
})();
