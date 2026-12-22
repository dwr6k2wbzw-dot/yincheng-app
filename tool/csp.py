#!/usr/bin/env python3
"""客人頁、同意頁、平台後台的安全規則（CSP，資安檢查 2026-12-22）

這些網頁會顯示店家、客人自己打的字，而且跟 App 在同一個網址：萬一哪一格漏了跳脫，別人塞進來的程式就能偷走 App 的登入。
所以每一頁最前面加一條規則，瀏覽器只准執行「頁面裡本來就有的程式」（用內容的指紋認）和自己網域的檔案，塞進來的一律不執行。

用法：python3 tool/csp.py <html…>
  放在所有改 HTML 的步驟之後（deploy.yml、tool/build_demo.sh 的最後）；頁面的程式再改過就要重跑，不然瀏覽器會擋自己的程式。
  不用設定：頁面用到的 Supabase 網址、機器人驗證（Turnstile）、Google 字型會自己找出來放行，沒用到的不放。
  兩家店的訂位頁沒有用（那裡有 GA、廣告的外部程式，內容也只有自己打的）。
檢查：node tool/book_check/csp_check.cjs
"""
import base64
import hashlib
import html
import re
import sys
from pathlib import Path

INLINE = re.compile(r'<script\b(?![^>]*\bsrc\s*=)([^>]*)>(.*?)</script>', re.S | re.I)
LOCAL_JS = re.compile(r'<script\b[^>]*\bsrc\s*=\s*"(?!https?:|//)([^"?]+)', re.I)
CHARSET = re.compile(r'<meta charset="?utf-8"?\s*/?>', re.I)
TURNSTILE = 'https://challenges.cloudflare.com'


def policy(text, js=''):
    """text＝這一頁的 HTML；js＝它載入的自己網域的程式（找連線網址用）"""
    if re.search(r'<[^>]+\son[a-z]+\s*=\s*["\']', re.sub(r'<script\b.*?</script>', '', text, flags=re.S | re.I)):
        raise SystemExit('頁面有寫在標籤上的程式（onclick= 之類），CSP 會擋掉；改用 addEventListener')
    hashes = []
    for attrs, body in INLINE.findall(text):
        if 'json' in attrs.lower():
            continue  # JSON-LD 不是程式
        hashes.append("'sha256-" + base64.b64encode(hashlib.sha256(body.encode('utf-8')).digest()).decode() + "'")
    everything = text + js
    turnstile = [TURNSTILE] if TURNSTILE in everything else []
    api = sorted(set(re.findall(r'https://[a-z0-9]+\.supabase\.co', everything)))
    fonts = 'fonts.googleapis.com' in text
    rules = {
        'default-src': ["'none'"],
        'script-src': ["'self'", *hashes, *turnstile],
        'style-src': ["'self'", "'unsafe-inline'", *(['https://fonts.googleapis.com'] if fonts else [])],
        'font-src': ["'self'", 'data:', *(['https://fonts.gstatic.com'] if fonts else [])],
        'img-src': ["'self'", 'data:', 'blob:', 'https:'],  # 店家的 logo、照片可以是外面的網址
        'media-src': ["'self'"],
        'connect-src': ["'self'", *api],
        'frame-src': turnstile or ["'none'"],
        'manifest-src': ["'self'"],
        'base-uri': ["'self'"],
        'form-action': ["'self'"],
        'object-src': ["'none'"],
    }
    return '; '.join(f"{k} {' '.join(v)}" for k, v in rules.items())


def apply(path):
    p = Path(path)
    text = p.read_text(encoding='utf-8')
    if 'http-equiv="Content-Security-Policy"' in text:
        raise SystemExit(f'{path} 已經有 CSP 了（跑了兩次？）')
    js = ''.join((p.parent / f).read_text(encoding='utf-8') for f in LOCAL_JS.findall(text) if (p.parent / f).is_file())
    m = CHARSET.search(text)
    first = re.search(r'<script\b', text, re.I)
    if not m or (first and first.start() < m.start()):
        raise SystemExit(f'{path} 的 <meta charset> 要在第一段程式前面')
    tag = f'<meta http-equiv="Content-Security-Policy" content="{html.escape(policy(text, js))}">'
    p.write_text(text[:m.end()] + '\n' + tag + text[m.end():], encoding='utf-8')
    print('CSP', path)


if __name__ == '__main__':
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    for f in sys.argv[1:]:
        apply(f)
