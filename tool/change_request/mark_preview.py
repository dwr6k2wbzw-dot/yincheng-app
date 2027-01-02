"""預覽版的 index.html：加上「預覽版」標示、不註冊離線暫存（sw.js）。
用法：python3 mark_preview.py build/web/index.html [--demo]
--demo：示範版的預覽（公版預覽 saas-preview.yml，假資料、不連資料庫），標示改成「示範資料」。
"""
import pathlib
import sys

p = pathlib.Path(sys.argv[1])
demo = '--demo' in sys.argv[2:]
s = p.read_text(encoding="utf-8")
# 不註冊離線暫存：預覽版放在 preview/<代號>/，不要和正式版的暫存混在一起
s = s.replace("if ('serviceWorker' in navigator && location.protocol === 'https:')", "if (false)")
# 標示放在畫面最上面一條細條（修改清單 #47，老闆 2026-12-05）：原本浮在下方中間，會擋到按鈕和提示條。
# 細條只有 14px 高、壓在標題列最上緣的空白處，點得穿（pointer-events:none）；iPhone 加到主畫面時讓開瀏海。
banner = (
    '<div id="yc-preview" role="note" style="position:fixed;top:0;left:0;right:0;z-index:9998;'
    'pointer-events:none;padding:env(safe-area-inset-top,0px) 8px 0;background:rgba(255,181,71,.92);color:#111;'
    'text-align:center;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;'
    'font:600 10px/14px -apple-system,BlinkMacSystemFont,sans-serif;letter-spacing:.04em">'
    + ('預覽版・示範資料，重新整理會重來' if demo else '預覽版・資料是真的，請小心操作') + '</div>'
)
s = s.replace("</body>", banner + '\n<script src="qa.js"></script>\n</body>', 1)
# 對外白名單（CSP，健檢 2026-11-01，Codex 審查 PR #137）：預覽版跑的是「還沒經老闆核准」的程式、用的是真資料。
# check_patch.py 擋得住寫明的網址，擋不住用程式拼出來的；這裡讓瀏覽器本身只准跟這幾個地方往來。
# default-src 'self' 收掉所有沒列到的出口（圖片、字型、影音、內嵌頁、表單、prefetch…），
# 每一類只開 App 真的用到的：我們的 Supabase（API、即時連線、照片）、Flutter 引擎與字型（gstatic）、拍照辨識（jsdelivr）。
# 已知限制：CSP 管不到「整頁跳轉到別的網址」（瀏覽器不支援），這一點只能靠老闆核准前先看過改了什麼。
SB = "https://yfulcyeoqavqarpfnznw.supabase.co"
CSP = "; ".join([
    "default-src 'self'",
    "script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval' blob: https://www.gstatic.com https://cdn.jsdelivr.net",
    "worker-src 'self' blob: https://cdn.jsdelivr.net",
    "style-src 'self' 'unsafe-inline' https://fonts.googleapis.com",
    "font-src 'self' data: https://fonts.gstatic.com",
    f"img-src 'self' data: blob: {SB}",
    "media-src 'self' data: blob:",
    f"connect-src 'self' data: blob: {SB} wss://yfulcyeoqavqarpfnznw.supabase.co "
    "https://www.gstatic.com https://fonts.gstatic.com https://fonts.googleapis.com https://cdn.jsdelivr.net",
    "frame-src 'none'",
    "object-src 'none'",
    "base-uri 'self'",
    "form-action 'self'",
])
s = s.replace("<head>", '<head>\n<meta http-equiv="Content-Security-Policy" content="' + CSP + '">', 1)
p.write_text(s, encoding="utf-8")
print("preview marked")
