#!/usr/bin/env bash
# 建置公版示範版（DEMO＋SELF_SIGNUP：公版畫面＋內建虛構資料，不連任何資料庫、不用帳號）
# deploy.yml 的示範版（…/demo/）和 saas-preview.yml 的預覽（…/preview/<名稱>/）共用這一支，兩邊建出來才會一樣。
# 用法：bash tool/build_demo.sh <base-href> <輸出資料夾> <版本號>
# 要在 web/ 已經產生、tool/patch_index.py 跑過、flutter pub get 之後執行（同 deploy.yml 前面幾步）。
set -uo pipefail
base="$1"; out="$2"; v="$3"
flutter build web --release --pwa-strategy=none --base-href "$base" --output "$out" \
  --dart-define=DEMO=true --dart-define=SELF_SIGNUP=true > build-demo.txt 2>&1
rc=$?
cat build-demo.txt
if [ $rc -ne 0 ]; then
  msg=$(grep -iE "error" build-demo.txt | head -60 | sed 's/%/%25/g' | awk '{printf "%s%%0A", $0}')
  echo "::error title=demo build::${msg}"
  exit $rc
fi
set -e
name="掌櫃（示範版）"
sed -i "s#<title>[^<]*</title>#<title>$name</title>#; s#content=\"小城外\"#content=\"$name\"#g; s#小城外・隱城 營運管理（內部使用）#$name#" "$out/index.html"
sed -i "s/\"name\": \"[^\"]*\"/\"name\": \"$name\"/; s/\"short_name\": \"[^\"]*\"/\"short_name\": \"掌櫃示範\"/" "$out/manifest.json"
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
