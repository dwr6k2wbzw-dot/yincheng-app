# 掌燈官網的圖和字型怎麼來

頁面是 `tool/seo/zhanggui.html`，它用的檔案都在 `tool/seo/zhangdeng/`。這個資料夾放產生那些檔案的程式，部署時用不到。

## 改文案

改完 `zhanggui.html` 要重跑字型，不然新字會變成系統字型：

```
npm i --prefix /tmp/seed @fontsource/line-seed-tw
pip install fonttools brotli
python3 tool/site/fonts.py /tmp/seed
```

字型是 LINE Seed TW 的子集，授權（OFL）不准沿用原名，所以叫 ZG Sans；授權全文在 `zhangdeng/font/OFL.txt`。

## 換 App 截圖（`ui-*.webp`）

從示範版（`…/demo/`）截圖，只用示範資料。長寬比要跟頁面上那張桌子一樣（`.ui` 的 `--w`／`--h`，手機是 `--mw`／`--mh`），店名、人名不能是兩家店的。
庫存那張右上角的「小掌櫃」拿掉了：助理的新名字還沒定，App 改名後重截一張。

## 改店裡的樣子

圖用 Blender 算（`pip install bpy shapely`，Python 3.13），座標跟頁面同一套：電腦 1440 寬、手機 390 寬，左上角是原點。

```
cd tool/site
python3 rooms.py s2d,s3d,s4d,s5d 1.5 34 lm     # 房間（最後的 lm 會多算光照表用的圖；s6、s7 是晚上，不用加）
python3 rooms.py s2m,s3m,s4m,s5m 2.6 30 lm     # 手機版；首頁 s1d 用 2 倍、s1m 用 3 倍
python3 balls.py                               # 會走動的球
python3 images.py                              # 轉成網頁用的 webp
python3 light.py                               # 哪裡曬得到太陽，球照它變亮變暗
```

桌椅、門的位置改了，頁面裡的 `WIDE`／`TALL`（座位、走動路線、會撞到的東西）和 `--x --y --w --h` 要一起改，不然球會走進桌子裡。
