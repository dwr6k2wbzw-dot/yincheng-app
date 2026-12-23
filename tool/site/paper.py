# 掌燈官網：進貨那一間滑出來的叫貨單。跟房間一起算光影，再把紙剪下來轉正（網頁上用 CSS 轉 3 度放回去）。python3 paper.py
import os
from PIL import Image
import rooms
from kit import camera, render
IMG=os.path.join(os.path.dirname(os.path.abspath(__file__)),'..','seo','zhangdeng','img','')
rooms.SLIP=True
curve=[min(255,round(255*(v/255)**.80*1.03)) for v in range(256)]*3   # 紙提亮一點，字才清楚
for name,room,(x,y,w,h),k in (('note-d',rooms.s3d,(660,464,292,196),2),('note-m',rooms.s3m,(98,692,186,122),3)):
    room(); cx,cy=x+w/2,y+h/2; W,H=round(w*1.1),round(h*1.2); camera(cx-W/2,cy-H/2,W,H); f=rooms.OUT+name+'.png'; render(f,W,H,k,48)
    im=Image.open(f).convert('RGB').rotate(3,Image.BICUBIC); m=1.5*k   # 邊緣各收 1.5px，不要剪到地板
    im.crop((round(im.width/2-w*k/2+m),round(im.height/2-h*k/2+m),round(im.width/2+w*k/2-m),round(im.height/2+h*k/2-m))).point(curve).save(IMG+name+'.webp',quality=88,method=6); print(name,im.size,flush=True)
