# 掌燈官網：每個房間「哪裡曬得到太陽」壓成一小張查表（0 陰影、f 全亮），走動的球照它變亮變暗。python3 light.py
import json, os
from PIL import Image
H=os.path.dirname(os.path.abspath(__file__)); D={}
SIZE={'s1d':(1440,836),'s2d':(1440,836),'s3d':(1440,836),'s4d':(1440,900),'s5d':(1440,836),'s1m':(390,820),'s2m':(390,690),'s3m':(390,820),'s4m':(390,864),'s5m':(390,640)}
for n,(W,Ht) in SIZE.items():
    w=96 if n[2]=='d' else 44; h=round(w*Ht/W); im=Image.open(f'{H}/out/{n}_lm.png').convert('L').resize((w,h),Image.BOX)
    D[n[2]+n[1]]=dict(W=W,H=Ht,w=w,h=h,d=''.join('%x'%min(15,round(v/255*15)) for v in im.tobytes()))
open(H+'/../seo/zhangdeng/light.js','w',encoding='utf8').write('// 由 tool/site/light.py 產生：每個房間曬到太陽的地方（0 陰影、f 全亮）\nwindow.LIGHT = '+json.dumps(D,separators=(',',':')).replace('},"','},\n"')+';\n')
