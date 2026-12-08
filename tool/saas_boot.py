"""公版（掌櫃）的載入畫面：logo＋進度條＋現在在做什麼（公版試用報告 2026-12-02：載入時只有「載入中」三個字）。

用法：python3 tool/saas_boot.py <輸出資料夾>/index.html
deploy.yml 的公版、tool/build_demo.sh 的示範版和預覽，建置完都跑這一支（兩邊才會一樣）。
換掉 tool/patch_index.py 放的載入畫面（那是兩家店的 logo），另外接一段小程式讓進度條跟著 App 啟動的階段走：
下載程式（最久，照時間慢慢往前）→ 程式開始執行 → 連線 → 開始畫畫面；第一個畫面出來就拿掉整個載入畫面。
注意：這裡的文字、註解都會進 index.html，不要寫兩家店的名字（tool/saas_check.py 會檢查）。
"""
import re
import sys

BOOT = (
    '<div id="boot" style="position:fixed;inset:0;z-index:-1;display:flex;flex-direction:column;align-items:center;'
    'justify-content:center;padding:24px;text-align:center;white-space:pre-wrap;color:#9C968A;background:#0A0A09;'
    "font:13px/1.6 -apple-system,BlinkMacSystemFont,'PingFang TC','Noto Sans TC',sans-serif;letter-spacing:.08em\">"
    '<img src="assets/assets/logos/zhanggui.png" alt="掌櫃" width="132" height="104" style="width:132px;height:auto">'
    '<div role="progressbar" aria-label="載入進度" style="margin-top:30px;width:132px;height:2px;border-radius:2px;'
    'background:rgba(239,231,216,.12);overflow:hidden">'
    '<i id="boot-fill" style="display:block;height:100%;width:6%;border-radius:2px;background:#D3B16E;'
    'transition:width .4s cubic-bezier(.2,.8,.2,1)"></i></div>'
    '<div id="boot-stage" aria-live="polite" style="margin-top:14px;min-height:21px">正在下載程式</div></div>'
)

SCRIPT = r"""<script id="zg-boot">
(function () {
  // 外觀（修改清單 #54）：這台裝置選了淺色、或跟手機而手機是淺色 → 載入畫面、瀏覽器上方的顏色也用米白，不會先黑一下。
  // App 換配色時呼叫 ycThemeColor（lib/services/theme_pref.dart）；SharedPreferences 存在 localStorage 'flutter.saas_theme_choice'（JSON 字串；跟兩家店分開，lib/services/theme_pref.dart）
  window.ycThemeColor = function (hex) {
    var m = document.querySelector('meta[name="theme-color"]');
    if (!m) { m = document.createElement('meta'); m.name = 'theme-color'; document.head.appendChild(m); }
    m.content = hex;
    document.body.style.background = hex;
  };
  var c = '';
  try { c = JSON.parse(localStorage.getItem('flutter.saas_theme_choice') || '""'); } catch (e) {}
  var light = c === 'light' || (c === 'system' && !!window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches); // 沒選過＝深色（老闆 2026-12-08）
  window.ycThemeColor(light ? '#F4EFE6' : '#0A0A09');
  if (!light) return;
  var b = document.getElementById('boot'), f = document.getElementById('boot-fill');
  if (b) {
    b.style.background = '#F4EFE6'; b.style.color = '#655E52';
    var img = b.querySelector('img'); if (img) img.src = 'assets/assets/brand/zhanggui_light.png';
  }
  if (f) { f.style.background = '#7D5E24'; f.parentNode.style.background = 'rgba(30,27,22,.10)'; }
})();
(function () {
  var t0 = Date.now();
  function tick() {
    var fill = document.getElementById('boot-fill'), stage = document.getElementById('boot-stage');
    if (!fill || !stage) return; // 第一個畫面出來、或啟動失敗改顯示錯誤訊息時就停
    var t = (Date.now() - t0) / 1000, s = window.ycStage || '', p, msg;
    if (s.indexOf('開始畫畫面') >= 0) { p = 95; msg = '快好了'; }
    else if (s.indexOf('Supabase') >= 0) { p = 88; msg = '正在連線'; }
    else if (s) { p = 80; msg = '正在準備'; }
    else { p = 8 + 64 * (1 - Math.exp(-t / 5)); msg = t > 7 ? '正在下載程式・第一次打開會久一點' : '正在下載程式'; }
    fill.style.width = p.toFixed(1) + '%';
    if (stage.textContent !== msg) stage.textContent = msg;
    setTimeout(tick, 160);
  }
  tick();
})();
</script>"""


def main(path: str) -> None:
    s = open(path, encoding='utf-8').read()
    s, n = re.subn(r'<div id="boot" .*?<div>載入中</div></div>', lambda _: BOOT, s, count=1, flags=re.S)
    if n != 1:
        sys.exit('::error::載入畫面換不到（tool/patch_index.py 的 boot 改過了？）')
    # 兩家店的外觀小程式（裡面有兩家店的 logo；公版用下面 SCRIPT 自己的那一段）
    s, n = re.subn(r'<script id="yc-theme">.*?</script>\n?', '', s, count=1, flags=re.S)
    if n != 1:
        sys.exit('::error::找不到 yc-theme（tool/patch_index.py 改過了？）')
    if 'id="zg-boot"' in s:
        sys.exit('::error::載入畫面的進度程式已經放過了')
    s, n = re.subn(r'(<script id="boot-js">.*?</script>)', lambda m: m.group(1) + '\n' + SCRIPT, s, count=1, flags=re.S)
    if n != 1:
        sys.exit('::error::找不到 boot-js（tool/patch_index.py 改過了？）')
    open(path, 'w', encoding='utf-8').write(s)


if __name__ == '__main__':
    main(sys.argv[1])
