# 掌燈官網：會走動的球（客人、店員、掌燈、你），每一種算「曬到太陽」和「在陰影裡」兩張。python3 balls.py
import numpy as np
from PIL import Image
from rooms import *
IMG=os.path.join(os.path.dirname(os.path.abspath(__file__)),'..','seo','zhangdeng','img','')
AZ,EL=152,38
def one(kind,r,mode):
    setup(); F=5*r; c=1.9*r   # 畫框 5r 見方，球心在 (1.9r,1.9r)
    m=floor_mat('catch',lambda nt: None); p=plane(-400,-400,F+800,F+800,m); p.is_shadow_catcher=True
    person(c,c,kind,r,0)
    if mode=='lit': sun(AZ,EL,5.0,1.3,'#ffe6c4'); world('#a3b6c8',1.08)
    else: world('#a9b9c8',.98); area(c-r*7,c-r*6,r*9,r*7,(r/20)**2*11,'#eef2f5')
    f=OUT+f'p_{kind}_{mode}.png'; camera(0,0,F,F); render(f,F,F,600/F,96,transparent=True); return f
def tidy(f,kind,mode,s):
    a=np.asarray(Image.open(f).convert('RGBA')).astype(np.float32); h,w=a.shape[:2]
    yy,xx=np.mgrid[0:h,0:w]; c=w*1.9/5; r=w/5; ball=np.clip(r+1.2-np.hypot(xx-c,yy-c),0,1)
    al=a[...,3]/255; rim=max(al[0].max(),al[-1].max(),al[:,0].max(),al[:,-1].max())
    sh=np.clip((al-rim)/(1-rim),0,1)*np.clip(np.minimum.reduce([xx,yy,w-1-xx,h-1-yy])/(w*.08),0,1)   # 影子在畫框邊緣收乾淨
    a[...,3]=(ball*al+(1-ball)*sh)*255
    for ch,v in enumerate((22,19,17)): a[...,ch]=np.where(ball>.02,a[...,ch],v)
    if kind=='guest' and mode=='shade':   # 陰影裡的客人提亮一點，才像象牙白不像灰
        g=1.20-.16*((xx-c)+(yy-c))/(2*r); lit=np.clip(a[...,:3]*g[...,None]*np.array([1.03,1.0,.96]),0,255); b=ball[...,None]; a[...,:3]=a[...,:3]*(1-b)+lit*b
    Image.fromarray(a.astype(np.uint8),'RGBA').resize((s,s),Image.LANCZOS).save(IMG+f'p-{kind}-{mode}.webp',quality=90,method=6,alpha_quality=95)
if __name__=='__main__':
    for kind,r,s in (('guest',20,300),('staff',20,300),('red',42,440),('you',30,340)):
        for mode in ('lit','shade'): tidy(one(kind,r,mode),kind,mode,s)
