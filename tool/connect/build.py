#!/usr/bin/env python3
"""接到我的 AI 的同意頁（tool/connect/index.html）換成某個環境的設定，寫到 <輸出資料夾>/index.html。
用法：python3 tool/connect/build.py <輸出資料夾> <Supabase 網址> <公開金鑰> <品牌名稱> <App 網址>
放的位置一定要在 App 的範圍外面（Mac 加入 Dock 的 App 才不會把這頁搶走）：
  兩家店 booking.barcitynorth.com/connect/、公版 …/yincheng-app/connect/（deploy.yml）。"""
import os
import re
import sys

out, url, key, brand, app = sys.argv[1:6]
assert re.match(r'^https://[a-z0-9]+\.supabase\.co$', url), url
assert re.match(r'^sb_publishable_[A-Za-z0-9_-]+$', key), 'only publishable keys'
assert app.startswith('https://') or app.startswith('../'), app  # 公版用相對網址 ../saas/（網址裡的 repo 名稱不能出現在公版的頁面）
src = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'index.html')
h = open(src, encoding='utf-8').read()
for k, v in (('__SB_URL__', url), ('__SB_KEY__', key), ('__BRAND__', brand), ('__APP__', app)):
    assert h.count(k) == 1, k
    h = h.replace(k, v.replace("'", "\\'"))
h = re.sub(r'<!--.*?-->\n?', '', h, flags=re.S)  # 說明註解不放上網（公版那一份不能有兩家店的網址）
os.makedirs(out, exist_ok=True)
open(os.path.join(out, 'index.html'), 'w', encoding='utf-8').write(h)
print('connect page ->', os.path.join(out, 'index.html'))
