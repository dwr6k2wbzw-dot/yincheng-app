#!/usr/bin/env bash
# 掌燈的新網址（老闆 2026-12-30 買 zhangdeng.app，放在 Cloudflare）：同一個提交另外建一份，每次發佈一起更新（.github/workflows/zhangdeng.yml）。
# 舊網址（deploy.yml 的 …/yincheng-app/saas/）照舊：原本的店家不用重新登入、不用重新加到桌面。兩邊連同一個資料庫。
#   app.zhangdeng.app  → <輸出資料夾>/app ：App。條款也放一份，App 裡的條款連結照自己的網址找
#   zhangdeng.app      → <輸出資料夾>/site：官網、訂位頁 book/、點餐頁 order/、叫號螢幕 call/、條款 legal/、接到我的 AI 同意頁 connect/、示範版 demo/
# 客人看的頁面跟 App 分在兩個網址：客人頁萬一有漏洞，也碰不到 App 的登入。
# 用法：bash tool/build_zhangdeng.sh <輸出資料夾> <版本號>
# 要在 web/ 已經產生、tool/patch_index.py 跑過、flutter pub get 之後執行（同 deploy.yml 前面幾步）。
set -euo pipefail
out="$1"; v="$2"
export SAAS_SITE=https://zhangdeng.app/
app=https://app.zhangdeng.app/
rm -rf "$out"; mkdir -p "$out/site"
bash tool/build_saas.sh / "$out/app" "$v" "$out/site/connect" "$app"
python3 tool/release.py "$out/app"
mv "$out/app/book" "$out/app/order" "$out/app/call" "$out/site/"
cp -r "$out/app/legal" "$out/site/legal"
bash tool/build_demo.sh /demo/ "$out/site/demo" "$v"

# 官網（tool/seo/zhanggui.html）放在最上層，連結換成新網址
sed "s#\./saas/legal/#./legal/#g; s#\./saas/icons/#./icons/#g; s#\"\./saas/\"#\"$app\"#g; s#\"\./saas/?start=1\"#\"$app?start=1\"#g" tool/seo/zhanggui.html > "$out/site/index.html"
cp -r tool/seo/zhangdeng "$out/site/zhangdeng"
mkdir -p "$out/site/icons" && cp "$out/app/icons/zg-touch-180.png" "$out/site/icons/"
cp tool/seo/google*.html "$out/site/" # Google Search Console 的驗證檔，跟舊網址同一個帳號
cat > "$out/site/sitemap.xml" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url><loc>$SAAS_SITE</loc></url>
</urlset>
XML
printf 'User-agent: *\nAllow: /\nSitemap: %ssitemap.xml\n' "$SAAS_SITE" > "$out/site/robots.txt"

# 給 Cloudflare 看的規則：$1 哪一份；後面＝每個檔案另外要帶的標頭
rules() {
  local d="$out/$1" cache='Cache-Control: public, max-age=0, must-revalidate'; shift
  cp tool/cloudflare/404.html "$d/"
  # Cloudflare 照檔名給檔案、不自己轉址（tool/cloudflare/wrangler.jsonc）：資料夾要打開哪一頁，一個一個寫清楚
  (cd "$d" && find . -name index.html | sort | sed 's#^\.##; s#index\.html$##' | while read -r p; do
    echo "$p ${p}index.html 200"
    if [ "$p" != / ]; then echo "${p%/} $p 301"; fi
  done > _redirects)
  # no-transform：不准 Cloudflare 在網頁裡加東西。它會自己塞一段流量統計的程式，網頁跟指紋對不上，手機就存不了新版的 App。
  # 不是網頁的不會被塞，照平常讓它壓縮（no-transform 的不壓縮）
  {
    echo '/*'
    printf '  %s\n' 'X-Content-Type-Options: nosniff' "$@" '! Cache-Control' "$cache, no-transform"
    for x in js css json ttf otf wasm xml txt; do printf '/*.%s\n  ! Cache-Control\n  %s\n' "$x" "$cache"; done
  } > "$d/_headers"
}
rules app 'X-Frame-Options: DENY' # 不准被別的網站包在裡面；同意頁也是（騙人按「允許」）
rules site
printf '/connect/*\n  X-Frame-Options: DENY\n' >> "$out/site/_headers"

# 每個放網址的地方各一個短網址（zhangdeng.app/ig…），才分得出試用的店從哪裡來（老闆 2027-01-02）：轉到首頁帶 ?from=。
# 代號的中文名稱在 tool/seo/zg-admin.html 的 FROM；多一個就兩邊一起加（test/signup_from_test.dart 會對）
for x in ig fb yt line th; do printf '/%s /?from=%s 302\n/%s/ /?from=%s 302\n' "$x" "$x" "$x" "$x"; done >> "$out/site/_redirects"

# 新網址的頁面不能還連到舊網址
if grep -rnIoE '.{0,60}(dwr6k2wbzw-dot|yincheng-app|"\./saas/).{0,40}' "$out" --include='*.html' --include='*.js' --include='*.json' --include='*.xml' --include='*.txt'; then
  echo "::error::新網址的檔案裡還有舊網址（tool/build_zhangdeng.sh）"; exit 1
fi
cat "$out/app/_redirects" "$out/site/_redirects"
echo "掌燈新網址建好了：App $(find "$out/app" -type f | wc -l) 個檔案、網站 $(find "$out/site" -type f | wc -l) 個檔案"
