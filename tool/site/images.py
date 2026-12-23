# 掌燈官網：out/*.png → 網頁用的 webp（電腦兩種寬度、手機一種）。python3 images.py [s2d,s3d]
import os, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter
H=os.path.dirname(os.path.abspath(__file__)); O=H+'/out/'; D=H+'/../seo/zhangdeng/img/'
PAPER={'s6d':(700,128,640,560),'s6m':(24,316,342,470)}      # 劃單的紙提亮，字和紅勾才清楚
LIFT={'s4d':20,'s4m':22,'s2m':15,'s3m':14}                  # 陰影提亮，字才讀得清楚
BALL={'s6d':(420,694,34),'s6m':(330,852,24)}                                   # 燈照不太到的掌燈，紅色提回標誌的紅
curve=lambda f: [min(255,max(0,round(f(v)))) for v in range(256)]
for n in (sys.argv[1].split(',') if len(sys.argv)>1 else [f's{i}{d}' for d in 'dm' for i in range(1,8)]):
    if not os.path.exists(O+n+'.png'): print('還沒算',n); continue
    im=Image.open(O+n+'.png').convert('RGB'); k=im.width/(1440 if n[2]=='d' else 390)
    if n in LIFT: im=im.point(curve(lambda v: v+LIFT[n]*np.sin(np.pi*min(1,max(0,(v-24)/231))**.75)**1.4)*3)
    if n in PAPER:
        x,y,w,h=PAPER[n]; b=[round(v*k) for v in (x,y,x+w,y+h)]; p=im.crop(b).point(curve(lambda v: 255*(v/255)**.62*1.06)*3)
        m=Image.new('L',p.size,0); ImageDraw.Draw(m).rounded_rectangle([1,1,p.width-2,p.height-2],4*k,fill=255); im.paste(p,b[:2],m.filter(ImageFilter.GaussianBlur(.8)))
    if n in BALL:
        x,y,r=[v*k for v in BALL[n]]; b=[round(v) for v in (x-r-6,y-r-6,x+r+6,y+r+6)]; p=im.crop(b)
        q=p.point(curve(lambda v: 255*(v/255)**.62)+curve(lambda v: v+(12 if v<60 else 0))+curve(lambda v: v+(8 if v<60 else 0)))
        m=Image.new('L',p.size,0); ImageDraw.Draw(m).ellipse([6.5,6.5,5.5+2*r,5.5+2*r],fill=255); im.paste(q,b[:2],m.filter(ImageFilter.GaussianBlur(1.2)))
    im.save(D+n+'.webp',quality=91,method=6)
    if n[2]=='d': im.resize((1440,round(1440*im.height/im.width)),Image.LANCZOS).save(D+n+'-1440.webp',quality=90,method=6)
    print(n,im.size,os.path.getsize(D+n+'.webp')//1024,'KB')
