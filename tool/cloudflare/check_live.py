#!/usr/bin/env python3
"""放上 Cloudflare 之後，打開網站跟剛建好的檔案一個一個比（.github/workflows/zhangdeng.yml）。

用法：python3 tool/cloudflare/check_live.py <資料夾> <網址>
- 真的換成這一版了（換過去要幾秒，最多等 3 分鐘）。
- 短網址（zhangdeng.app/ig…，tool/build_zhangdeng.sh）都轉得到：社群和貼文放的是這個，壞了就全部連不到。
- 內容一個字都沒有被改：Cloudflare 有些功能會自己在網頁裡加程式（流量統計、Email 遮罩），那樣手機照指紋就存不了新版的 App，
  客人頁的安全規則也會擋它。比對不過就到 Cloudflare 後台把那個功能關掉。
"""
import sys
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

TEXT = {'.html', '.js', '.json', '.css', '.txt', '.xml'}
WAIT = 180


def get(url):
    req = urllib.request.Request(url, headers={'User-Agent': 'Mozilla/5.0 (zhangdeng deploy check)', 'Cache-Control': 'no-cache'})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, r.geturl(), r.read()
    except urllib.error.HTTPError as e:
        return e.code, url, e.read()
    except OSError as e:  # 還沒有這個網域、連不上
        return 0, url, str(e).encode()


def problem(folder, base, path):
    url = base + path.removesuffix('index.html')
    status, final, body = get(url)
    if status != 200 or final != url:
        return f'{url} 回 {status}' + (f'、轉到 {final}' if final != url else '') + (f'（{body.decode()[:120]}）' if not status else '')
    if body != (folder / path).read_bytes():
        return f'{url} 的內容跟剛建好的不一樣'
    return None


def main(folder, base):
    # 畫圖引擎（canvaskit/）App 是跟 Google 拿的，不比；404.html 平常打不到，下面另外看
    paths = sorted(str(p.relative_to(folder)) for p in folder.rglob('*') if p.suffix in TEXT and p.is_file())
    paths = [p for p in paths if 'canvaskit/' not in p and p != '404.html']
    if 'index.html' not in paths:
        sys.exit(f'::error::{folder} 裡沒有網頁')
    short = [x.split()[:2] for x in (folder / '_redirects').read_text().splitlines() if '?from=' in x]
    start = time.time()
    while True:
        with ThreadPoolExecutor(8) as pool:
            bad = [x for x in pool.map(lambda p: problem(folder, base, p), paths) if x]
        if not bad and get(base + 'no-such-page')[0] != 404:
            bad = [base + 'no-such-page 應該要回 404']
        if not bad:
            bad = [f'{base}{a[1:]} 沒有轉到 {b}' for a, b in short if get(base + a[1:])[:2] != (200, base + b[1:])]
        if not bad:
            print(f'{base} 是這一版，{len(paths)} 個檔案一個字都沒有變（{time.time() - start:.0f} 秒）')
            return
        if time.time() - start > WAIT:
            sys.exit('::error title=' + base + '::' + '%0A'.join(bad[:20]))
        time.sleep(5)


if __name__ == '__main__':
    main(Path(sys.argv[1]), sys.argv[2])
