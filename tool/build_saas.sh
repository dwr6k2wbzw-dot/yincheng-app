#!/usr/bin/env bash
# 建置公版（掌燈）那一份：App、客人訂位頁、點餐頁、叫號螢幕、條款頁、接到我的 AI 同意頁，連公版的資料庫 citynorth-saas（2026-12-02）。
# 舊網址（deploy.yml 的 …/saas/）和新網址（tool/build_zhangdeng.sh 的 zhangdeng.app，老闆 2026-12-30）共用這一支，兩邊建出來才會一樣。
# 用法：bash tool/build_saas.sh <base-href> <輸出資料夾> <版本號> <同意頁的輸出資料夾> <同意頁連回 App 的網址>
# 環境變數（都可以不給）：SAAS_TURNSTILE、SAAS_SENTRY_DSN；SAAS_SITE、SAAS_APP＝新網址（lib/config.dart），不給就是舊網址
# 要在 web/ 已經產生、tool/patch_index.py 跑過、flutter pub get 之後執行（同 deploy.yml 前面幾步）。
base="$1"; out="$2"; v="$3"; connect="$4"; app="$5"
# 公版專案的網址與公開金鑰（publishable，本來就放在網頁裡）
SAAS_URL=https://jturaszyuupfxtsehuxw.supabase.co
SAAS_KEY=sb_publishable_HdhjoAtSnj5LIUt8bHQ-vQ_V15Px36t
# 公版不打包兩家店的 logo（試用報告 2026-12-02）：建置時 pubspec 只列掌櫃的 logo，建完放回原樣（同 tool/build_demo.sh）
pub_bak=$(mktemp); cp pubspec.yaml "$pub_bak"
sed -i 's#^    - assets/logos/$#    - assets/logos/zhangdeng.png#' pubspec.yaml
grep -q '^    - assets/logos/zhangdeng.png$' pubspec.yaml || { echo "::error::pubspec 的 logo 設定改不到"; exit 1; }
flutter build web --release --pwa-strategy=none --base-href "$base" --output "$out" \
  --dart-define=SELF_SIGNUP=true --dart-define=SUPABASE_URL=$SAAS_URL --dart-define=SUPABASE_KEY=$SAAS_KEY \
  ${SAAS_SITE:+--dart-define=SAAS_SITE=$SAAS_SITE} ${SAAS_APP:+--dart-define=SAAS_APP=$SAAS_APP} \
  --dart-define=TURNSTILE_SITE_KEY=$SAAS_TURNSTILE --dart-define=SENTRY_DSN=$SAAS_SENTRY_DSN > build-saas.txt 2>&1
rc=$?
cp "$pub_bak" pubspec.yaml
cat build-saas.txt
if [ $rc -ne 0 ]; then
  msg=$(grep -iE "error" build-saas.txt | head -60 | sed 's/%/%25/g' | awk '{printf "%s%%0A", $0}')
  echo "::error title=saas build::${msg}"
  exit $rc
fi
set -e
# 接到我的 AI（ops 0238）：App 的說明給外面的 AI 讀（雲端程式 mcp 的 app_help）
dart run tool/help/export_help.dart "$out/help.json"
# 名稱：公版的產品名稱「掌櫃」（老闆 2026-12-02 選）
name="掌燈"
# 網頁說明、安裝成 App 時的說明與底色（試用報告 2026-12-02：說明只是名稱、安裝的說明還是 Flutter 預設的英文）
desc="掌燈：一個人，也能把店顧好。營收、進貨、班表、訂位都在這裡。"
sed -i "s#<title>[^<]*</title>#<title>$name</title>#; s#content=\"小城外\"#content=\"$name\"#g; s#小城外・隱城 營運管理（內部使用）#$desc#" "$out/index.html"
# 啟動失敗的訊息：公版的店家不知道 Claude 是誰
sed -i "s#啟動失敗（請截圖給 Claude）#啟動失敗：請重新整理再試一次；還是不行，請把這個畫面截圖給我們#" "$out/index.html"
# 載入畫面換成掌櫃：logo＋進度條＋現在在做什麼（原本是兩家店的 logo；試用報告 2026-12-02：只有「載入中」三個字）
python3 tool/saas_boot.py "$out/index.html"
sed -i "s/\"name\": \"[^\"]*\"/\"name\": \"$name\"/; s/\"short_name\": \"[^\"]*\"/\"short_name\": \"掌燈\"/; s/\"description\": \"[^\"]*\"/\"description\": \"$desc\"/; s/\"background_color\": \"[^\"]*\"/\"background_color\": \"#0A0A09\"/; s/\"theme_color\": \"[^\"]*\"/\"theme_color\": \"#0A0A09\"/" "$out/manifest.json"
# 公版的圖示（掌櫃 logo，tool/icons/saas；原始向量檔 tool/brand）：換掉小城外的圖示
cp tool/icons/saas/Icon-*.png "$out/icons/" && cp tool/icons/saas/favicon.png "$out/favicon.png"
cp tool/icons/saas/apple-touch-icon.png "$out/icons/zg-touch-180.png" && cp tool/icons/saas/favicon.png "$out/icons/zg-favicon.png"
rm -f "$out/icons/xcw-"*
sed -i 's#icons/xcw-touch-180-v2.png#icons/zg-touch-180.png#; s#icons/xcw-favicon-v2.png#icons/zg-favicon.png#' "$out/index.html"
if grep -q 'xcw-' "$out/index.html"; then echo "::error::公版的 index.html 還有小城外的圖示"; exit 1; fi
if grep -q '小城外' "$out/index.html"; then echo "::error::公版的 index.html 還有店名"; exit 1; fi
# 版本號（同上面正式版那一步）
sed -i "s#src=\"flutter_bootstrap.js\"#src=\"flutter_bootstrap.js?v=$v\"#" "$out/index.html"
sed -i "s#\"mainJsPath\":\"main.dart.js\"#\"mainJsPath\":\"main.dart.js?v=$v\"#" "$out/flutter_bootstrap.js"
grep -q "main.dart.js?v=$v" "$out/flutter_bootstrap.js"
echo "$v" > "$out/version.txt"
sed "s/__V__/$v/" tool/sw.js > "$out/sw.js"
sed -i "s#</head>#<script>window.ycBuild='$v';</script>\n</head>#" "$out/index.html"
# 公版的客人訂位頁：saas/book/?s=<代號>，連公版的資料庫；沒有店家快照、沒有 GA、沒有分享預覽卡
# 兩家店的 logo、封面照、分享圖、開場動畫、節慶樣式都不放（試用報告 2026-12-02）
rm -rf "$out/book" && mkdir -p "$out/book" && cp tool/book/index.html tool/book/cancel.html tool/book/common.js tool/book/i18n.js tool/book/style.css "$out/book/"
sed -i "s#https://yfulcyeoqavqarpfnznw.supabase.co#$SAAS_URL#; s#sb_publishable_qRkNUf71em4UTxNaUuJ4DA_iu_KyN6Y#$SAAS_KEY#" "$out/book/common.js"
sed -i "s#https://yfulcyeoqavqarpfnznw.supabase.co#$SAAS_URL#g" "$out/book/index.html"
sed -i -E "s#(href|src)=\"(style\.css|common\.js|i18n\.js)\"#\1=\"\2?v=$v\"#g" "$out/book/"*.html
sed -i "s#<!--PRE-->#<script>window.YC_V='$v';window.YC_PRE={};window.YC_SAAS=1;</script>#; s#<!--OG-->#<meta name=\"robots\" content=\"noindex\">#" "$out/book/"*.html
if grep -rq 'yfulcyeoqavqarpfnznw' "$out/book" "$out/main.dart.js"; then echo "::error::公版那一份還連到兩家店的資料庫"; exit 1; fi
grep -q "$SAAS_URL" "$out/book/common.js"
# 拿掉訂位頁裡兩家店專用的程式和註解，再檢查 App 和訂位頁都沒有兩家店的痕跡（tool/saas_check.py）
python3 tool/saas_check.py book "$out/book"
python3 tool/saas_check.py bundle "$out"
# 條款頁（服務條款、隱私權政策、資料處理約定；0188 的同意畫面連到這裡）
rm -rf "$out/legal" && cp -r tool/legal "$out/legal"
python3 tool/saas_check.py legal "$out/legal"
# 早餐店、小吃店的客人點餐頁（ops 0274、0275）：…/saas/order/?k=<店家代號>[&t=<桌子>]
rm -rf "$out/order" && mkdir -p "$out/order" && cp tool/order/index.html "$out/order/"
sed -i "s#__SUPABASE_URL__#$SAAS_URL#; s#__SUPABASE_KEY__#$SAAS_KEY#" "$out/order/index.html"
grep -q "$SAAS_URL" "$out/order/index.html"
python3 tool/saas_check.py legal "$out/order"
# 取餐叫號螢幕（ops 0285）：…/saas/call/?k=<店家代號>，店裡另一台平板或電視打開
rm -rf "$out/call" && mkdir -p "$out/call" && cp tool/call/index.html "$out/call/"
sed -i "s#__SUPABASE_URL__#$SAAS_URL#; s#__SUPABASE_KEY__#$SAAS_KEY#" "$out/call/index.html"
grep -q "$SAAS_URL" "$out/call/index.html"
python3 tool/saas_check.py legal "$out/call"
# 客人頁、同意頁都跟 App 同一個網址：只准執行頁面自己的程式（資安檢查 2026-12-22）。之後不能再改這幾個 HTML
python3 tool/csp.py "$out/book/index.html" "$out/book/cancel.html" "$out/order/index.html" "$out/call/index.html"
# 公版的接到我的 AI 同意頁：在公版 App 的範圍外面（tool/connect）
python3 tool/connect/build.py "$connect" "$SAAS_URL" "$SAAS_KEY" "掌燈" "$app" "$SAAS_TURNSTILE"
python3 tool/saas_check.py legal "$connect"
python3 tool/csp.py "$connect/index.html"
