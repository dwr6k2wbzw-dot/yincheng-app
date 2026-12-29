"""發佈前最後一步：寫好這一版 App 的檔案清單，手機照清單整套存、一打開就一起下載（老闆 2026-12-28「載入速度還有辦法加快嗎」）。

用法：python3 tool/release.py <已經加好版本號的 App 資料夾>…

assemble_site.sh（正式版、公版）和 build_demo.sh（示範版、預覽）都用這一支。之後不能再改 App 的檔案：
內容跟清單對不上，手機就存不了新版（重跑一次會核對，不對就停）。

做的事：
1. 版本號（提交代號）後面加 4 碼內容的指紋：手機照版本號存，同一個版本號只能有一種內容。同一個提交重新發佈、內容卻不一樣
   （換了設定、套件），也要算新的一版，不然開著的舊分頁會拿到兩批混在一起的程式（GPT 複驗 SP30，2026-12-30）
2. index.html：寫進版本號、一打開就一起下載的檔案（yc-early，tool/patch_index.py 留的兩個記號）
3. flutter_bootstrap.js 最後一行：這一版的檔案清單 //yc-release {"v": 版本號, "t": 時間, "files": {檔名: 內容的指紋}}，
   sw.js 照它把一版整套存進手機，內容沒變的檔案不重新下載
4. sw.js：放不帶版本號的那一份。內容沒變，手機就不用每次上版都重裝一次
"""
import glob
import hashlib
import json
import os
import re
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
LIST = re.compile(r'\n//yc-release (\{.*\})\s*$')
SKIP = ('assets/NOTICES', 'assets/AssetManifest.bin')  # App 用不到的（授權文字 1.4MB；網頁版讀的是 AssetManifest.bin.json）


def read(path):
    with open(path, encoding='utf-8') as f:
        return f.read()


def write(path, text):
    with open(path, 'w', encoding='utf-8') as f:
        f.write(text)


def digest(path):
    with open(path, 'rb') as f:
        return hashlib.sha256(f.read()).hexdigest()[:16]


def app_files(out, index):
    """這一版 App 有哪些檔案（不含啟動檔：清單就寫在它裡面）"""
    files = ['index.html', 'main.dart.js', *(os.path.basename(p) for p in glob.glob(f'{out}/main.dart.js_*.part.js'))]
    for folder, _, names in os.walk(f'{out}/assets'):
        files += [os.path.relpath(f'{folder}/{n}', out).replace(os.sep, '/') for n in names]
    # 網頁上寫到的圖示、安裝成 App 用的設定
    files += re.findall(r'(?:href|src)="((?:icons/[^"?]+)|manifest\.json|favicon\.png)"', index)
    files = sorted({f for f in files if not f.startswith(SKIP) or f.endswith('.json')})
    odd = [f for f in files if not re.fullmatch(r'[\w./@-]+', f, re.A)]
    if odd:
        sys.exit(f'::error::App 的檔名只能用英文、數字（tool/release.py）：{odd}')
    return files


def early(out, boot):
    """一打開就一起下載的：畫圖引擎是哪一版、字型和兩份清單（App 啟動一定會要，原本等主程式跑起來才開始抓）、資料庫的網址（先接好連線）"""
    fonts = [f['asset'] for fam in json.loads(read(f'{out}/assets/FontManifest.json')) for f in fam['fonts']]
    db = set(re.findall(r'https://[a-z]{20}\.supabase\.co', read(f'{out}/main.dart.js')))
    return {
        'engine': re.search(r'"engineRevision":"([0-9a-f]+)"', boot)[1],
        'files': ['assets/FontManifest.json', 'assets/AssetManifest.bin.json', *(f'assets/{f}' for f in fonts)],
        **({'db': db.pop()} if len(db) == 1 else {}),
    }


def release(out):
    index, boot = read(f'{out}/index.html'), read(f'{out}/flutter_bootstrap.js')
    done = LIST.search(boot)
    if done:
        bad = [f for f, h in json.loads(done[1])['files'].items() if not os.path.exists(f'{out}/{f}') or digest(f'{out}/{f}') != h]
        if bad:
            sys.exit(f'::error::{out} 寫好清單之後又改到檔案，手機會存不了新版：{bad}')
        return
    if '/*yc-early*/{}' not in index:
        print(f'{out}：2026-12-28 以前建的，沒有清單')  # 剛合併、還沒重新發佈的時候放預覽會遇到
        return
    v = re.search(r'src="flutter_bootstrap\.js\?v=([0-9a-f]{6,40})"', index)
    if not v or f'"mainJsPath":"main.dart.js?v={v[1]}"' not in boot:
        sys.exit(f'::error::{out} 還沒加版本號（tool/release.py）')
    commit = v[1]
    index = index.replace('/*yc-early*/{}', json.dumps(early(out, boot), separators=(',', ':'))).replace("/*yc-build*/''", f"'{commit}'")
    parts = [(f, digest(f'{out}/{f}')) for f in app_files(out, index) if f != 'index.html']
    v = commit + hashlib.sha256(json.dumps([index, parts]).encode()).hexdigest()[:4]
    index = index.replace(f'flutter_bootstrap.js?v={commit}"', f'flutter_bootstrap.js?v={v}"')
    index = re.sub(rf"(window\.ycBuild ?= ?)'{commit}'", rf"\g<1>'{v}'", index)
    boot = boot.replace(f'"main.dart.js?v={commit}"', f'"main.dart.js?v={v}"')
    write(f'{out}/index.html', index)
    write(f'{out}/version.txt', f'{v}\n')
    files = {f: digest(f'{out}/{f}') for f in app_files(out, index)}
    info = json.dumps({'v': v, 't': int(time.time()), 'files': files}, separators=(',', ':'))
    write(f'{out}/flutter_bootstrap.js', f'{boot.rstrip()}\n//yc-release {info}\n')
    write(f'{out}/sw.js', read(f'{HERE}/sw.js'))
    print(f'{out}：版本 {v}，{len(files)} 個檔案，主程式 {os.path.getsize(f"{out}/main.dart.js") / 1e6:.1f}MB')


if __name__ == '__main__':
    for folder in sys.argv[1:]:
        release(folder)
