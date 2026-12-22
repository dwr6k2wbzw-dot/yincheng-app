# 掌燈官網：字型只留頁面用到的字。改了 zhanggui.html 的文案就要重跑，不然新字會變成系統字型。
#   npm i --prefix /tmp/seed @fontsource/line-seed-tw && pip install fonttools brotli && python3 fonts.py /tmp/seed
import os, re, sys
from fontTools import subset
from fontTools.ttLib import TTFont
H=os.path.dirname(os.path.abspath(__file__)); SEO=H+'/../seo/'; SRC=sys.argv[1]+'/node_modules/@fontsource/line-seed-tw/files/line-seed-tw-chinese-traditional-%d-normal.woff2'
t=open(SEO+'zhanggui.html',encoding='utf8').read(); t=re.sub(r'<style.*?</style>|/\*.*?\*/|(?<=\s)//[^\n]*','',t,flags=re.S)
heads=set(re.sub(r'<[^>]+>','',''.join(re.findall(r'<h[12][^>]*>.*?</h[12]>',t,flags=re.S))))|set('0123456789NT$,.，。')   # 800 只給標題和價錢
chars=set(t)|set('0123456789:.,$%+-–—…/()&@ abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ，。、「」？！：；（）')
for w in (400,700,800):
    f=TTFont(SRC%w); f.flavor=None; o=subset.Options(); o.layout_features=['*']; o.name_IDs=[0,13,14]; o.notdef_outline=True; o.hinting=False
    s=subset.Subsetter(o); s.populate(unicodes=[ord(c) for c in (heads if w==800 else chars)]); s.subset(f)
    for r in list(f['name'].names):   # 授權保留原字體名稱（LINE Seed TW），子集要改名
        if r.nameID not in (0,13,14): f['name'].removeNames(nameID=r.nameID)
    for i,v in ((1,'ZG Sans'),(2,'Regular'),(4,f'ZG Sans {w}'),(6,f'ZGSans-{w}')): f['name'].setName(v,i,3,1,0x409)
    f.flavor='woff2'; p=f'{SEO}zhangdeng/font/zg-{w}.woff2'; f.save(p); print(w,len(f.getGlyphOrder()),os.path.getsize(p)//1024,'KB')
