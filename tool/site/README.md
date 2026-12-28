# 掌燈官網的圖和字型怎麼來

頁面是 `tool/seo/zhanggui.html`，它用的檔案都在 `tool/seo/zhangdeng/`。這個資料夾放產生那些檔案的程式，部署時用不到。

## 改文案

改完 `zhanggui.html` 要重跑字型，不然新字會變成系統字型：

```
npm i --prefix /tmp/seed @fontsource/line-seed-tw@5.2.1   # 6.0.0 起中文檔沒有英數字，數字會變成系統字型
pip install fonttools brotli
python3 tool/site/fonts.py /tmp/seed
```

字型是 LINE Seed TW 的子集，授權（OFL）不准沿用原名，所以叫 ZG Sans；授權全文在 `zhangdeng/font/OFL.txt`。

## 桌上的 App 畫面

座位圖、班表、本月損益是用 HTML／SVG 照 App 的尺寸、顏色、字型排出來的（不是截圖），走到那一間才會當場做一次；關掉動畫、沒有 JS 的人直接看到最後的樣子。人名、數字都取自示範店：

- **座位圖** `#map`：每張桌一個 `.s`，`--c`／`--r` 是第幾欄、第幾列；`data-who` 誰、`data-n` 幾位、`data-hold` 訂幾點、`data-at` 幾點入座、`data-b` 第幾個接到的訂位。時間從 17:00 走到 20:42（`OPEN`、`NOW`）。點空位會先留給「你」。
- **班表** `#week`：按「重新排」由頁面自己排（`plan()`：正職一人休兩天、不同天；其他天缺幾個人，從那天能來的兼職裡挑班比較少的）。每天要幾個人是 `NEED`，兼職哪幾天能來是 `CAN`。
- **本月損益** `#month`：`REV`、`NET` 是示範店 12 月每天關帳後的累計營收和損益（把示範版的日期往前調，一天一天讀出來的），打平 401,809 在 12/19 那天過。手指或滑鼠在圖上左右移，看得到每一天。
- **庫存** `ui-stock.webp` 是示範版截圖（390×844、三倍，縮成 780 寬），店名、人名不能是兩家店的。旁邊滑出來的叫貨單是 HTML，紙的光影是 `paper.py` 算的（`note-*.webp`）。

App 的顏色照 `lib/theme.dart`，字型是 App 自己的 Geist 和 Noto Sans TC 子集（`fonts.py` 一起產生）。

## 改店裡的樣子

圖用 Blender 算（`pip install bpy shapely`，Python 3.13），座標跟頁面同一套：電腦 1440 寬、手機 390 寬，左上角是原點。

```
cd tool/site
python3 rooms.py s2d,s3d,s4d,s5d 1.5 34 lm     # 房間（最後的 lm 會多算光照表用的圖；s6、s7 是晚上，不用加）
python3 rooms.py s2m,s3m,s4m,s5m 2.6 30 lm     # 手機版；首頁 s1d 用 2 倍、s1m 用 3 倍
python3 balls.py                               # 會走動的球
python3 paper.py                               # 叫貨單的紙（s3 的光或家具改了才要）
python3 images.py                              # 轉成網頁用的 webp
python3 light.py                               # 哪裡曬得到太陽，球照它變亮變暗
```

桌椅、門的位置改了，頁面裡的 `WIDE`／`TALL`（座位、走動路線、會撞到的東西、第 2 間客人和第 4 間店員走到哪張椅子 `crew`）和 `--x --y --w --h` 要一起改，不然球會走進桌子裡。
