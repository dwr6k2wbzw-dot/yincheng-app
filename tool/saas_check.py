#!/usr/bin/env python3
"""公版那一份（…/saas/、示範版 …/demo/、預覽）建置後的整理與檢查：不留兩家店的痕跡。

試用報告 2026-12-02（美工、網管分析、行銷三人都列「給外部店家試用前一定要修」）：
公開的網址下載得到兩家店的 logo，程式檔裡看得到兩家店的品名、地址、員工名字、官網網域。

用法（deploy.yml 的公版那一步、tool/build_demo.sh 都會跑）：
  python3 tool/saas_check.py book <訂位頁資料夾>     # 拿掉「兩家店專用」區塊和註解，再檢查
  python3 tool/saas_check.py bundle <網頁輸出資料夾>  # 檢查 App 編譯出來的程式（main.dart.js 與分割檔）
  python3 tool/saas_check.py legal <條款頁資料夾>    # 條款頁（tool/legal/）：只准出現收款公司的名稱

訂位頁（tool/book/）兩家店和公版共用同一份：兩家店才用得到的程式用標記包起來，公版建置時整段拿掉：
  JS／CSS：/* 兩家店專用 ↓ */ … /* 兩家店專用 ↑ */
  HTML：   <!-- 兩家店專用 ↓ --> … <!-- 兩家店專用 ↑ -->
App 的 Dart 程式則用 AppConfig.selfSignup（編譯時就決定）讓公版那一份根本不編進去。
找到任何一個字就讓建置失敗，列出在哪個檔案、前後是什麼。
"""
import glob
import os
import re
import sys

# 兩家店的店名、地址、品名、員工、廠商、網域、圖檔名（看到就算沒清乾淨）
FORBIDDEN = [
    '隱城', '小城外', '有戲創藝', '無镹不歡', '無欵不歡',
    '信義路', '民生西路', '大稻埕', 'barcitynorth', 'citynorth', 'hidden-city',
    '茶徑', '梅園', '煙波', '月會日', '老爺鐘', '蒂芬妮', '電影院', '王家衛',
    'Perry', 'Eason', '杜龍豪', '蔡佳勳',
    '德哥', '阿德水果', '欣利', '大倉捷', '喝酒生活', '花都', '布布', '小郭',
    'yfulcyeoqavqarpfnznw', 'sb_publishable_qRkNUf71em4UTxNaUuJ4DA',
    'logo-xcw', 'logo-yincheng', 'hero-xcw', 'hero-yincheng', 'og-xcw', 'og-yincheng',
    'assets/logos/xcw', 'assets/logos/yincheng',
]
# 訂位頁另外查代號（App 的程式裡有 repo 名稱 yincheng-app 的網址，不查這兩個）
BOOK_EXTRA = ['xcw', 'yincheng']

# 條款頁要寫明提供服務、收款的公司（老闆 2026-12-03 決定用這家公司收款），只有這裡准出現
LEGAL_ALLOWED = ['無欵不歡', '無镹不歡']
# 條款頁的公司登記地址、聯絡 Email（老闆 2026-12-08 提供）：只准這兩串完整出現，其他地方照擋
LEGAL_FIXED = ['台北市大安區信義路三段160號', 'yincheng2020@gmail.com']

JS_REGION = re.compile(r'/\*\s*兩家店專用\s*↓\s*\*/.*?/\*\s*兩家店專用\s*↑\s*\*/', re.S)
HTML_REGION = re.compile(r'<!--\s*兩家店專用\s*↓\s*-->.*?<!--\s*兩家店專用\s*↑\s*-->', re.S)
BLOCK_COMMENT = re.compile(r'/\*.*?\*/', re.S)
HTML_COMMENT = re.compile(r'<!--(?!\[).*?-->', re.S)
# 一整行的 // 註解；行尾的 // 註解（前面是空白、後面是空白：不會是網址的 https://）
LINE_COMMENT = re.compile(r'^[ \t]*//[^\n]*\n', re.M)
TRAIL_COMMENT = re.compile(r'(?<=[;,{}()\[\]\'"`\w])[ \t]+//[ \t][^\n]*')


def strip(text: str, kind: str) -> str:
    """拿掉兩家店專用的區塊和註解（註解裡常寫「例：小城外…」）。"""
    if kind == 'html':
        text = HTML_REGION.sub('', text)
        text = HTML_COMMENT.sub('', text)
    text = JS_REGION.sub('', text)
    if kind in ('js', 'css', 'html'):
        text = BLOCK_COMMENT.sub('', text)
    if kind in ('js', 'html'):
        text = LINE_COMMENT.sub('', text)
        text = TRAIL_COMMENT.sub('', text)
    return text


def hits(text: str, words) -> list:
    out = []
    for w in words:
        i = text.find(w)
        if i >= 0:
            out.append((w, text.count(w), text[max(0, i - 60):i + 60].replace('\n', ' ')))
    return out


def book(folder: str) -> int:
    bad = 0
    for f in sorted(glob.glob(os.path.join(folder, '*'))):
        ext = f.rsplit('.', 1)[-1].lower()
        if ext not in ('html', 'js', 'css'):
            # 圖片之類：兩家店的圖一律不該出現在公版的訂位頁
            name = os.path.basename(f)
            for w in FORBIDDEN + BOOK_EXTRA:
                if w in name:
                    print(f'::error::公版訂位頁不該有兩家店的檔案：{name}')
                    bad += 1
                    break
            continue
        s = open(f, encoding='utf-8').read()
        s2 = strip(s, ext)
        if s2 != s:
            open(f, 'w', encoding='utf-8').write(s2)
        for w, n, ctx in hits(s2, FORBIDDEN + BOOK_EXTRA):
            print(f'::error::公版訂位頁 {os.path.basename(f)} 還有「{w}」{n} 處：…{ctx}…')
            bad += 1
    return bad


def legal(folder: str) -> int:
    bad = 0
    words = [w for w in FORBIDDEN if w not in LEGAL_ALLOWED] + BOOK_EXTRA
    files = sorted(glob.glob(os.path.join(folder, '*')))
    if not any(f.endswith('.html') for f in files):
        print(f'::error::條款頁資料夾沒有 html：{folder}')
        return 1
    for f in files:
        s = open(f, encoding='utf-8').read()
        for x in LEGAL_FIXED:
            s = s.replace(x, '')
        for w, n, ctx in hits(s, words):
            print(f'::error::公版條款頁 {os.path.basename(f)} 還有「{w}」{n} 處：…{ctx}…')
            bad += 1
    return bad


def decode_js(s: str) -> str:
    # dart2js 把中文寫成 \\uXXXX：先換回字才找得到
    s = re.sub(r'\\u([0-9a-fA-F]{4})', lambda m: chr(int(m.group(1), 16)), s)
    return ''.join(ch if not 0xD800 <= ord(ch) <= 0xDFFF else '?' for ch in s)


def bundle(folder: str) -> int:
    bad = 0
    files = [os.path.join(folder, 'main.dart.js')] + sorted(glob.glob(os.path.join(folder, 'main.dart.js_*.part.js')))
    if not os.path.exists(files[0]):
        print(f'::error::找不到 {files[0]}')
        return 1
    for f in files:
        s = decode_js(open(f, encoding='utf-8', errors='replace').read())
        for w, n, ctx in hits(s, FORBIDDEN):
            print(f'::error::公版的程式 {os.path.basename(f)} 還有「{w}」{n} 處：…{ctx}…')
            bad += 1
    # 網頁本身、安裝成 App 的說明（載入畫面的 logo、說明文字都在這兩個檔；試用報告 2026-12-02）
    for name in ('index.html', 'manifest.json'):
        f = os.path.join(folder, name)
        if not os.path.exists(f):
            continue
        # 網址路徑裡的 GitHub 專案名稱（<base href="/yincheng-app/saas/">）不算：換自有網域之前一定在
        s = open(f, encoding='utf-8', errors='replace').read().replace('/yincheng-app/', '/')
        for w, n, ctx in hits(s, FORBIDDEN + BOOK_EXTRA):
            print(f'::error::公版的 {name} 還有「{w}」{n} 處：…{ctx}…')
            bad += 1
    for name in ('xcw.png', 'yincheng.png'):
        p = os.path.join(folder, 'assets', 'assets', 'logos', name)
        if os.path.exists(p):
            print(f'::error::公版打包了兩家店的 logo：assets/logos/{name}')
            bad += 1
    for man in glob.glob(os.path.join(folder, 'assets', 'AssetManifest*')):
        s = open(man, 'rb').read()
        if b'logos/xcw' in s or b'logos/yincheng' in s:
            print(f'::error::公版的 {os.path.basename(man)} 還列著兩家店的 logo')
            bad += 1
    return bad


def main() -> int:
    if len(sys.argv) != 3 or sys.argv[1] not in ('book', 'bundle', 'legal'):
        print(__doc__)
        return 2
    bad = {'book': book, 'bundle': bundle, 'legal': legal}[sys.argv[1]](sys.argv[2])
    if bad:
        print(f'公版還有 {bad} 處兩家店的痕跡（見上面）')
        return 1
    print('公版檢查通過：沒有兩家店的痕跡')
    return 0


if __name__ == '__main__':
    sys.exit(main())
