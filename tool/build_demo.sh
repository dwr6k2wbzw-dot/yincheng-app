#!/usr/bin/env bash
# 建置公版示範版（DEMO＋SELF_SIGNUP：公版畫面＋內建虛構資料，不連任何資料庫、不用帳號）
# deploy.yml 的示範版（…/demo/）和 saas-preview.yml 的預覽（…/preview/<名稱>/）共用這一支，兩邊建出來才會一樣。
# 用法：bash tool/build_demo.sh <base-href> <輸出資料夾> <版本號>
# 要在 web/ 已經產生、tool/patch_index.py 跑過、flutter pub get 之後執行（同 deploy.yml 前面幾步）。
set -uo pipefail
base="$1"; out="$2"; v="$3"
# 公版（含示範版）不打包兩家店的 logo（試用報告 2026-12-02：公開網址下載得到 assets/logos/xcw.png、yincheng.png）：
# 建置時 pubspec 只列掌櫃的 logo，建完放回原樣
pub_bak=$(mktemp); cp pubspec.yaml "$pub_bak"
trap 'cp "$pub_bak" pubspec.yaml' EXIT
sed -i 's#^    - assets/logos/$#    - assets/logos/zhanggui.png#' pubspec.yaml
grep -q '^    - assets/logos/zhanggui.png$' pubspec.yaml || { echo "::error::pubspec 的 logo 設定改不到（tool/build_demo.sh）"; exit 1; }
flutter build web --release --pwa-strategy=none --base-href "$base" --output "$out" \
  --dart-define=DEMO=true --dart-define=SELF_SIGNUP=true > build-demo.txt 2>&1
rc=$?
cp "$pub_bak" pubspec.yaml
cat build-demo.txt
if [ $rc -ne 0 ]; then
  msg=$(grep -iE "error" build-demo.txt | head -60 | sed 's/%/%25/g' | awk '{printf "%s%%0A", $0}')
  echo "::error title=demo build::${msg}"
  exit $rc
fi
set -e
name="掌櫃（示範版）"
# 網頁說明、安裝成 App 時的說明與底色（試用報告 2026-12-02：說明只是名稱、安裝的說明還是 Flutter 預設的英文、底色是 Flutter 藍）
desc="掌櫃示範版：一個人，也能把店顧好。不用註冊，資料是虛構的範例，重新整理就重來。"
sed -i "s#<title>[^<]*</title>#<title>$name</title>#; s#content=\"小城外\"#content=\"$name\"#g; s#小城外・隱城 營運管理（內部使用）#$desc#" "$out/index.html"
# 啟動失敗的訊息：公版的店家不知道 Claude 是誰
sed -i "s#啟動失敗（請截圖給 Claude）#啟動失敗：請重新整理再試一次；還是不行，請把這個畫面截圖給我們#" "$out/index.html"
# 載入畫面換成掌櫃：logo＋進度條＋現在在做什麼（原本是兩家店的 logo；試用報告 2026-12-02：只有「載入中」三個字）
python3 tool/saas_boot.py "$out/index.html"
sed -i "s/\"name\": \"[^\"]*\"/\"name\": \"$name\"/; s/\"short_name\": \"[^\"]*\"/\"short_name\": \"掌櫃示範\"/; s/\"description\": \"[^\"]*\"/\"description\": \"$desc\"/; s/\"background_color\": \"[^\"]*\"/\"background_color\": \"#0A0A09\"/; s/\"theme_color\": \"[^\"]*\"/\"theme_color\": \"#0A0A09\"/" "$out/manifest.json"
# 公版的圖示（掌櫃 logo，tool/icons/saas；原始向量檔 tool/brand）：換掉小城外的圖示
cp tool/icons/saas/Icon-*.png "$out/icons/" && cp tool/icons/saas/favicon.png "$out/favicon.png"
cp tool/icons/saas/apple-touch-icon.png "$out/icons/zg-touch-180.png" && cp tool/icons/saas/favicon.png "$out/icons/zg-favicon.png"
rm -f "$out/icons/xcw-"*
sed -i 's#icons/xcw-touch-180-v2.png#icons/zg-touch-180.png#; s#icons/xcw-favicon-v2.png#icons/zg-favicon.png#' "$out/index.html"
if grep -q 'xcw-' "$out/index.html"; then echo "::error::公版的 index.html 還有小城外的圖示"; exit 1; fi
sed -i "s#src=\"flutter_bootstrap.js\"#src=\"flutter_bootstrap.js?v=$v\"#" "$out/index.html"
sed -i "s#\"mainJsPath\":\"main.dart.js\"#\"mainJsPath\":\"main.dart.js?v=$v\"#" "$out/flutter_bootstrap.js"
echo "$v" > "$out/version.txt"
sed "s/__V__/$v/" tool/sw.js > "$out/sw.js"
sed -i "s#</head>#<script>window.ycBuild='$v';</script>\n</head>#" "$out/index.html"
# 示範訂位頁（公版試用報告 2026-12-02：「打開看看」要開得出訂位頁）：同一套訂位頁，連線換成 tool/book_demo/demo.js
# （不連資料庫；店家設定由示範版 App 寫在這個瀏覽器）。不放 GA、分享卡、專屬網址、影片。
# 兩家店的 logo、封面照、分享圖、開場動畫（anim.js）、節慶樣式（theme.js）都不放（試用報告 2026-12-02）
rm -rf "$out/book" && mkdir -p "$out/book"
cp tool/book/index.html tool/book/cancel.html tool/book/common.js tool/book/i18n.js tool/book/style.css \
   tool/book_demo/demo.js "$out/book/"
for f in index.html cancel.html; do
  sed -i 's#<script src="i18n.js"></script>#<script src="i18n.js"></script>\n<script src="demo.js"></script>#; s#<!--PRE-->#<meta name="robots" content="noindex"><script>window.YC_SAAS=1;</script>#; s#<!--OG-->##; s#<!--GA-->##' "$out/book/$f"
  grep -q 'src="demo.js"' "$out/book/$f" || { echo "::error::示範訂位頁 $f 沒有接上 demo.js"; exit 1; }
done
# 連線都由 demo.js 接手；保險起見把兩家店資料庫的網址、金鑰換掉，萬一有漏接的呼叫也連不到正式資料
sed -i "s#https://yfulcyeoqavqarpfnznw.supabase.co#https://demo.invalid#g; s#sb_publishable_qRkNUf71em4UTxNaUuJ4DA_iu_KyN6Y#demo#g" "$out/book/common.js" "$out/book/index.html" "$out/book/cancel.html"
if grep -rq 'yfulcyeoqavqarpfnznw\|sb_publishable_' "$out/book"; then echo "::error::示範訂位頁還連到兩家店的資料庫"; exit 1; fi
sed -i -E "s#(href|src)=\"(style\.css|common\.js|i18n\.js|demo\.js)\"#\1=\"\2?v=$v\"#g" "$out/book/index.html" "$out/book/cancel.html"
# 拿掉訂位頁裡兩家店專用的程式和註解，再檢查 App 和訂位頁都沒有兩家店的痕跡（店名、地址、品名、員工、網域、圖檔）
python3 tool/saas_check.py book "$out/book"
python3 tool/saas_check.py bundle "$out"
# 條款頁：示範版的同意畫面也連得到（跟公版同一份）
rm -rf "$out/legal" && cp -r tool/legal "$out/legal"
python3 tool/saas_check.py legal "$out/legal"
# 示範點餐頁（ops 0274、0278）：同一份 tool/order，不連資料庫，用頁面裡內建的範例菜單（…/order/?k=demo）
rm -rf "$out/order" && mkdir -p "$out/order" && cp tool/order/index.html "$out/order/"
sed -i "s#__SUPABASE_URL__#demo#; s#__SUPABASE_KEY__#demo#" "$out/order/index.html"
python3 tool/saas_check.py legal "$out/order"
# 示範叫號螢幕（ops 0285）：讀示範版 App 寫在這台瀏覽器的號碼（…/call/?k=<示範代號>）
rm -rf "$out/call" && mkdir -p "$out/call" && cp tool/call/index.html "$out/call/"
sed -i "s#__SUPABASE_URL__#demo#; s#__SUPABASE_KEY__#demo#" "$out/call/index.html"
python3 tool/saas_check.py legal "$out/call"
# 只給預覽：平台後台「掌櫃商圈」頁接假資料（…/zg-admin-demo.html?p=community）
sed -e 's#<script src="https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.49.4/dist/umd/supabase.min.js"></script>#<script src="zg_admin_mock.js"></script>#' \
    -e "s#var ADMIN_VERSION = '[^']*';#var ADMIN_VERSION = 'preview';#" -e 's#location.replace(#void(#' tool/seo/zg-admin.html > "$out/zg-admin-demo.html"
cp tool/preview/zg_admin_mock.js "$out/"
grep -q 'zg_admin_mock.js' "$out/zg-admin-demo.html" || { echo "::error::預覽後台沒接上假資料"; exit 1; }
