# 掌燈官網：字型只留頁面用到的字。改了 zhanggui.html 的文案、桌上 App 畫面的字就要重跑，不然新字會變成系統字型。
#   npm i --prefix /tmp/seed @fontsource/line-seed-tw@5.2.1 && pip install fonttools brotli && python3 fonts.py /tmp/seed
import os, re, sys
from fontTools import subset
from fontTools.ttLib import TTFont
H=os.path.dirname(os.path.abspath(__file__)); SEO=H+'/../seo/'; SRC=sys.argv[1]+'/node_modules/@fontsource/line-seed-tw/files/line-seed-tw-chinese-traditional-%d-normal.woff2'
t=open(SEO+'zhanggui.html',encoding='utf8').read(); t=re.sub(r'<div class="app .*?\n    </div>','',t,flags=re.S); t=re.sub(r'<style.*?</style>|/\*.*?\*/|(?<=\s)//[^\n]*','',t,flags=re.S)
t=t[t.index('<body'):]; js=''.join(re.findall(r'<script>.*?</script>',t,flags=re.S))
heads=set(re.sub(r'<[^>]+>','',''.join(re.findall(r'<h[12][^>]*>.*?</h[12]>',t,flags=re.S))))|set('0123456789NT$,.，。')   # 800 只給標題和價錢
text=lambda h: set(re.sub(r'<script.*?</script>|<[^>]+>','',h,flags=re.S))
base=set(js)|set('0123456789:.,$%+-–—…/()&@ abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ，。、「」？！：；（）')
chars=text(t)|base; bold=text(re.sub(r'(?<=</summary>)<p>.*?</p>','',t,flags=re.S))|base   # 常見問題的答案是 400，粗體不用放
for w in (400,700,800):
    f=TTFont(SRC%w); f.flavor=None; o=subset.Options(); o.layout_features=['kern','tnum','ccmp','locl','calt','liga']; o.name_IDs=[0,13,14]; o.notdef_outline=True; o.hinting=False
    s=subset.Subsetter(o); s.populate(unicodes=[ord(c) for c in {400:chars,700:bold,800:heads}[w]]); s.subset(f)
    for r in list(f['name'].names):   # 授權保留原字體名稱（LINE Seed TW），子集要改名
        if r.nameID not in (0,13,14): f['name'].removeNames(nameID=r.nameID)
    for i,v in ((1,'ZG Sans'),(2,'Regular'),(4,f'ZG Sans {w}'),(6,f'ZGSans-{w}')): f['name'].setName(v,i,3,1,0x409)
    f.flavor='woff2'; p=f'{SEO}zhangdeng/font/zg-{w}.woff2'; f.save(p); print(w,len(f.getGlyphOrder()),os.path.getsize(p)//1024,'KB')
# 桌上的 App 畫面（座位圖、班表、損益）用 App 自己的字型：英數 Geist、中文 Noto Sans TC（都是 OFL，assets/fonts 有授權全文）
h=open(SEO+'zhanggui.html',encoding='utf8').read(); app=''.join(re.findall(r'<div class="app .*?\n    </div>',h,flags=re.S)); assert app.count('class="app ')==3
app=set(re.sub(r'<[^>]+>','',app))|set(''.join(re.findall(r'data-who="(.*?)"',app)))|set('你併休V0123456789:$−,.%/')
for src,out,w,fam in (('Geist-Light','app-300',300,'ZG App Latin'),('Geist-Medium','app-500',500,'ZG App Latin'),('Geist-SemiBold','app-600',600,'ZG App Latin'),('NotoSansTC-Medium','app-tc-500',500,'ZG App TC'),('NotoSansTC-Bold','app-tc-700',700,'ZG App TC')):
    f=TTFont(f'{H}/../../assets/fonts/{src}.ttf'); have=f.getBestCmap(); latin=src[0]=='G'
    use={c for c in (set('$−-,.%0123456789') if w==300 else app) if ord(c) in have and (latin or ord(c)>0x2000)}
    o=subset.Options(); o.layout_features=['kern','tnum','lnum','liga','ccmp','mark']; o.name_IDs=[0,13,14]; o.notdef_outline=True; o.hinting=False
    s=subset.Subsetter(o); s.populate(unicodes=[ord(c) for c in use]); s.subset(f)
    for i,v in ((1,fam),(2,'Regular'),(4,f'{fam} {w}'),(6,f"{fam.replace(' ','')}-{w}")): f['name'].setName(v,i,3,1,0x409)
    f.flavor='woff2'; p=f'{SEO}zhangdeng/font/{out}.woff2'; f.save(p); print(out,len(use),os.path.getsize(p)//1024,'KB')
