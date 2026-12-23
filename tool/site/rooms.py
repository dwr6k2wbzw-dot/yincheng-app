# 掌燈官網：七個房間 × 電腦、手機兩種平面圖。算圖：python3 rooms.py s2d,s3d 1.5 34 lm
#   第 1 個參數：哪幾間（s1d…s7d 電腦、s1m…s7m 手機）；第 2 個：放大倍數；第 3 個：取樣數；最後加 lm 會多算一張「哪裡曬得到太陽」
#   家具、門的位置要跟 tool/seo/zhanggui.html 裡的 WIDE／TALL、--x --y --w --h 一起改
import os, sys, time, random, math
from kit import *
from mathutils import Vector
import parts as H0
from shapely.ops import unary_union
def stone(nt, base='#b4afa5', scale=26.0, cover=.36, strength=.55):
    H0.terrazzo(nt, base=base, scale=scale, cover=cover, chips=(('#837f77',.0),('#d3ccbf',.36),('#9b968c',.66),('#b07a69',.965),('#b99b66',.985)))
    # 石子只留淡淡的顆粒
    for n in nt.nodes:
        if n.type=='MATH' and n.operation=='MULTIPLY' and abs(n.inputs[1].default_value-.82)<1e-3: n.inputs[1].default_value=strength
def base_floor(W,H,**k): plane(-600,-600,W+1200,H+1200,floor_mat('stone',lambda nt: stone(nt,**k)))
def strips(xs=(),ys=(),W=1440,H=836):   # 銅條：直的只到橫的那一條，下面留給標題
    b=mat('brass','#c79a4b',.32,1)
    for x in xs: box(x-.9,0,1.8,H,0,.25,b,0)
    for y in ys: box(0,y-.9,W,1.8,0,.25,b,0)
def setup(): reset(); H0.mats()
def quad(x,y,w,h,az): return H0.quad(x,y,w,h,az)
def screen_table(x,y,w,h,f=13,r=16,z=72):
    # 桌面＝App 畫面。x,y,w,h 是畫面本身（之後疊 HTML 截圖），外面一圈胡桃木
    wal=H0.walnut
    rbox(x-f,y-f,w+2*f,h+2*f,r,z-9,z,wal,1.8)
    rbox(x,y,w,h,max(4,r-f+4),z-1,z+.4,mat('scr','#0a0a09',.35,spec=.3),.3)
    for px in (x+16,x+w-26):
        for py in (y+16,y+h-26): box(px,py,10,10,0,z-9,H0.black,0)
def person(x,y,kind='guest',r=20,z=0):
    m={'guest':mat('guest','#f1e8d8',.22,coat=.7,sss=.1),'red':mat('red','#b9200e',.22,coat=.8,coat_rough=.08,spec=.35),'you':mat('lacq','#0f0d0c',.14,coat=1),'staff':mat('staff','#c98a22',.24,coat=.8,coat_rough=.08,spec=.35)}[kind]
    return pebble(x,y,r,z,m)
OUT=os.path.join(os.path.dirname(os.path.abspath(__file__)),'out','')
os.makedirs(OUT,exist_ok=True)
T=18
def walls(W,H,top=None,bot=None,left=None,right=None,h=90,lowleft=None,t=T,hb=60):
    # top/bot/left/right：門洞 (起, 迄)；None＝整面牆；'x'＝不蓋。上牆在畫面外，只留影子
    w=H0.wall
    def hw(y,gap,hh):
        if gap=='x': return
        if gap is None: box(-40,y,W+80,t,0,hh,w,1); return
        box(-40,y,gap[0]+40,t,0,hh,w,1); box(gap[1],y,W+40-gap[1],t,0,hh,w,1)
    def vw(x,gap,hh):
        if gap=='x': return
        if gap is None: box(x,-40,t,H+80,0,hh,w,1); return
        box(x,-40,t,gap[0]+40,0,hh,w,1); box(x,gap[1],t,H+40-gap[1],0,hh,w,1)
    hw(-t,top,hb); hw(H-t,bot,h)
    if lowleft: 
        g0=left[0] if left else lowleft; g1=left[1] if left else lowleft
        box(0,-40,t,g0+40,0,h,w,1)
        if g1<lowleft: box(0,g1,t,lowleft-g1,0,h,w,1)
        box(0,lowleft,t,H+40-lowleft,0,10,w,1)
    else: vw(0,left,h)
    vw(W-t,right,h)
def panes(x,y,cols,rows,w,h,az,gx=10,gy=12):
    # 一扇窗曬進來的光：cols×rows 格
    s=math.tan(math.radians(180-az)); return [quad(x+c*(w+gx),y+c*(w+gx)*s+r*(h+gy),w,h,az) for r in range(rows) for c in range(cols)]
def light(lit,az,el,s,ang,col,wc,ws,z=620):
    gobo_poly(z,unary_union(lit),az,el); sun(az,el,s,ang,col); world(wc,ws)
def crate(x,y,cols,rows,seed,c='#8a6238',rr=11.5,fill=1.0,tall=1.0):   # tall：手機那套東西小，瓶子也要矮，影子才不會太長
    rnd=random.Random(seed); p=rr*2+4; w=cols*p+10; h=rows*p+10; m=wood('cr'+str(seed),'#6d4b2a',c,.6)
    box(x,y,w,h,0,5,m,.5)
    for a in ((x,y,w,5),(x,y+h-5,w,5),(x,y,5,h),(x+w-5,y,5,h)): box(*a,0,46*tall,m,1)
    cols_=['#7a3a10','#34562f','#9a5414','#25394a','#c39434','#46693f']
    for i in range(cols):
        for j in range(rows):
            if rnd.random()>fill: continue
            cx=x+5+p*(i+.5); cy=y+5+p*(j+.5); k=rnd.choice(cols_)
            lathe(cx,cy,[(r,5+(z-5)*tall) for r,z in ((0,5),(rr-1,5),(rr-1,52),(rr*.85,62),(rr*.4,78),(rr*.38,96),(rr*.45,97),(rr*.45,104),(0,104))],mat('b'+k,k,.1,coat=1),36)
            q=rnd.choice('gkwr'); cyl(cx,cy,rr*.46,5+95*tall,5+102*tall,mat('cap'+q,{'g':'#c8a050','k':'#1a1715','w':'#e8e0d0','r':'#a02a1c'}[q],.35),.5,20)
    return w,h
def carton(x,y,w,h,z=60,rot=0):
    m=mat('ctn','#b98f5f',.8); box(x,y,w,h,0,z,m,1,rot); box(x+w/2-6,y,12,h,z,z+.6,mat('tape','#a37a4a',.4),0,rot)
# ------------------------------------------------ 1 首頁
def s1d():
    W,H=1440,836; AZ,EL=152,40; setup(); base_floor(W,H); strips((360,720,1080),(562,),W,562)
    walls(W,H,bot=(700,840),left=(86,206),lowleft=430); ivory=H0.ivory; black=H0.black
    box(0,-60,W,42,0,60,H0.wall,1); box(T,206,108,7,0,86,H0.dark,1)
    box(640,8,W-T-640,42,0,120,H0.dark,1); H0.bottles(654,1186,29,120,seed=11)
    box(648,196,640,58,0,96,black,1); rbox(640,188,656,72,5,96,102,ivory,1.6)
    box(1232,58,56,140,0,96,black,1); rbox(1228,58,64,136,4,96,101,ivory,1.4); H0.espresso_v(1234,66)
    for i in range(6): H0.stool(694+i*98,302,66)
    H0.bell(1000,212); H0.tumbler(1112,214,7,102)
    H0.rtable(286,262,60,4,45); H0.cup(262,238,7.5,72,150); H0.cup(312,290,7.5,72,-20); H0.candle(286,262)
    H0.qtable(520,398,244,80)
    for i in range(3):
        for yy in (372,504): H0.stool(562+i*80,yy)
    for x,y,c in ((562,419,None),(642,419,-18),(562,457,24),(642,457,None)): H0.dish(x,y,cake=c)
    H0.tumbler(596,416,7); H0.tumbler(676,460,7,72,60); H0.candle(722,438)
    plant(1352,452,92,3,n=20)
    s=math.tan(math.radians(180-AZ)); lit=panes(60,16,3,2,140,120,AZ)
    lit+=[quad(560+c*196,-120,184,330,AZ) for c in range(4)]+[quad(-440+c*320,424,308,1200,AZ) for c in range(7)]
    light(lit,AZ,EL,5.0,1.3,'#ffe9cb','#a3b6c8',1.08); return W,H
def s1m():
    W,H=390,820; AZ,EL=150,42; setup(); base_floor(W,H,scale=30.0); strips((195,),(334,),W,334)
    walls(W,H,bot='x',left=(150,214),lowleft=300,t=8,h=52,hb=40); ivory=H0.ivory; black=H0.black
    box(110,0,W-118,22,0,70,H0.dark,1); H0.bottles(118,374,11,70,seed=5,rmin=5.5,rmax=8)
    box(114,94,268,30,0,60,black,1); rbox(108,88,282,42,4,60,64,ivory,1.2)
    for i in range(4): H0.stool(146+i*62,160,41,13)
    st=lambda x,y: H0.stool(x,y,27,13)
    H0.cup(82,244,5,46,150); H0.cup(105,268,5,46,-20)
    for x,y,c in ((240,248,None),(280,248,-18),(240,268,24),(280,268,None)): H0.dish(x,y,8,46,c)
    H0.tumbler(259,246,4.4,46); H0.tumbler(299,269,4.4,46,60); H0.candle(326,258,4,46); H0.bell(296,102,5,64)
    cyl(92,256,30,42,46,H0.walnut,1.2,96); cyl(92,256,5,0,42,black,0)
    for a in (45,135,225,315): st(92+47*math.cos(math.radians(a)),256+47*math.sin(math.radians(a)))
    rbox(216,236,128,44,4,42,46,H0.walnut,1.2)
    for px in (224,332):
        for py in (243,269): box(px,py,4,4,0,42,black,0)
    for xx in (240,280,320): st(xx,218); st(xx,298)
    lit=panes(14,8,2,2,86,80,AZ,7,8)+[quad(96+c*122,-60,114,166,AZ) for c in range(3)]+[quad(-120+c*150,268,143,900,AZ) for c in range(5)]+panes(236,170,1,1,120,56,AZ)
    light(lit,AZ,EL,5.0,1.3,'#ffe9cb','#a3b6c8',1.1,z=360); return W,H
# ------------------------------------------------ 2 訂位
SC2=(676,108,690,600); SC2m=(20,214,350,380)
def s2d():
    W,H=1440,836; AZ,EL=150,33; setup(); base_floor(W,H)
    walls(W,H,top=(700,840),bot=(96,236),lowleft=300); screen_table(*SC2)
    for i in range(4): H0.stool(640,206+i*132)
    person(470,688,'red',34)
    lit=panes(20,40,2,2,250,150,AZ,14,16)+[quad(-300+c*330,430,318,900,AZ) for c in range(7)]+panes(560,-60,3,1,250,190,AZ,14,16)
    light(lit,AZ,EL,5.4,1.2,'#ffdfb8','#9fb3c8',1.08); return W,H
def s2m():
    W,H=390,766; AZ,EL=150,36; setup(); base_floor(W,H,scale=30.0)
    walls(W,H,top=(282,350),bot=(40,108),lowleft=160,t=8,h=52,hb=40); screen_table(*SC2m,f=9,r=12,z=46)
    person(300,664,'red',24)
    lit=panes(0,-30,2,2,150,96,AZ,8,9)+[quad(-150+c*170,420,162,700,AZ) for c in range(6)]
    light(lit,AZ,EL,5.4,1.2,'#ffdfb8','#9fb3c8',1.12,z=360); return W,H
# ------------------------------------------------ 3 進貨
SLIP=False   # True＝把叫貨單放進去一起算，剪下來當那張紙（paper.py）
SC3=(312,58,305,660); SC3m=(86,196,218,472)
def s3d():
    W,H=1440,836; AZ,EL=154,27; setup(); base_floor(W,H)
    walls(W,H,top=(96,236),bot=(1204,1344),lowleft=260); screen_table(*SC3)
    crate(1000,596,4,3,3); crate(1132,588,4,3,8,fill=.8); crate(1264,602,3,3,5,fill=.35); carton(1216,440,120,92,64,0); carton(1240,332,96,84,52,0)
    person(822,716,'red',34); person(1120,734,'staff',20)
    if SLIP: rbox(660,464,292,196,2,1.2,1.8,mat('note','#efe6d6',.8),.2,3)
    lit=panes(-60,20,3,2,250,170,AZ,14,16)+[quad(620+c*330,-80,316,360,AZ) for c in range(3)]+[quad(-300+c*330,470,318,900,AZ) for c in range(7)]
    light(lit,AZ,EL,5.8,1.2,'#ffd6a4','#9cb0c6',1.08); return W,H
def s3m():
    W,H=390,850; AZ,EL=154,30; setup(); base_floor(W,H,scale=30.0)
    walls(W,H,top=(40,108),bot=(282,350),lowleft=140,t=8,h=52,hb=40); screen_table(*SC3m,f=9,r=12,z=46)
    crate(16,690,3,3,3,rr=7.5,tall=.42); crate(18,764,3,3,8,rr=7.5,fill=.35,tall=.42); person(43,612,'red',24)
    if SLIP: rbox(98,692,186,122,1.5,1,1.5,mat('note','#efe6d6',.8),.2,3)
    lit=panes(-20,-20,2,2,170,90,AZ,8,9)+[quad(-150+c*170,300,162,900,AZ) for c in range(6)]
    light(lit,AZ,EL,5.8,1.2,'#ffd6a4','#9cb0c6',1.12,z=360); return W,H
# ------------------------------------------------ 4 班表
SC4=(291,268,858,514); SC4m=(20,172,350,550)
def s4d():
    W,H=1440,900; AZ,EL=158,21; setup(); base_floor(W,H)
    walls(W,H,top=(1204,1344),bot=(96,236),lowleft=230); screen_table(*SC4)
    for x in (420,570,720,870,1020): H0.stool(x,228)
    person(150,512,'red',34)
    lit=panes(-60,-20,4,1,330,150,AZ,16,16)+[quad(-300+c*380,380,364,900,AZ) for c in range(6)]+[quad(900+c*300,-90,286,240,AZ) for c in range(2)]
    light(lit,AZ,EL,6.4,1.1,'#ffc98c','#93a9c2',1.12); return W,H
def s4m():
    W,H=390,864; AZ,EL=158,24; setup(); base_floor(W,H,scale=30.0)
    walls(W,H,top=(282,350),bot=(40,108),lowleft=130,t=8,h=52,hb=40); screen_table(*SC4m,f=9,r=12,z=46)
    for x in (144,190,236,282): H0.stool(x,748,27,13)
    person(338,796,'red',24)
    lit=panes(-20,-10,2,1,190,96,AZ,8,9)+[quad(-150+c*190,230,182,900,AZ) for c in range(6)]
    light(lit,AZ,EL,6.4,1.1,'#ffc98c','#93a9c2',1.16,z=360); return W,H
# ------------------------------------------------ 5 損益（最後一道光）
SC5=(690,140,690,521); SC5m=(20,214,350,264)
def s5d():
    W,H=1440,836; AZ,EL=164,13; setup(); base_floor(W,H)
    walls(W,H,top=(96,236),bot=(1204,1344),lowleft=300,h=60); screen_table(*SC5)
    H0.stool(1014,738); person(1372,738,'red',34)
    lit=panes(-100,322,5,1,360,250,AZ,16,16)
    light(lit,AZ,EL,7.6,.9,'#ffa95c','#6f8fb2',.50); return W,H
def s5m():
    W,H=390,640; AZ,EL=164,16; setup(); base_floor(W,H,scale=30.0)
    walls(W,H,top=(40,108),bot=(282,350),lowleft=150,t=8,h=40,hb=40); screen_table(*SC5m,f=9,r=12,z=46)
    H0.stool(196,540,27,13); person(262,548,'red',24)
    lit=panes(-60,330,3,1,200,150,AZ,8,9)
    light(lit,AZ,EL,7.6,.9,'#ffa95c','#6f8fb2',.55,z=360); return W,H
# ------------------------------------------------ 6 價錢（點燈）
SC6=(700,128,640,560); SC6m=(24,316,342,470)
def lamp(x,y,z,p,size=60,col='#ffca8a'): area(x,y,z,size,p,col)
def spot(x,y,z,p,cone,soft,col='#ffdcb0',blend=1.0,to=None):   # 吊燈：光圈有柔邊，燈越大影子越軟
    l=bpy.data.lights.new('sp','SPOT'); l.energy=p; l.color=srgb(col)[:3]; l.spot_size=math.radians(cone); l.spot_blend=blend; l.shadow_soft_size=soft/U
    o=bpy.data.objects.new('sp',l); bpy.context.collection.objects.link(o); o.location=(x/U,-y/U,z/U)
    if to: o.rotation_euler=(Vector((x/U,-y/U,z/U))-Vector((to[0]/U,-to[1]/U,0))).to_track_quat('Z','Y').to_euler()
    return o
def tray(x,y,w,h,f=14,r=12,z=72):
    rbox(x-f,y-f,w+2*f,h+2*f,r,z-9,z,H0.walnut,1.8); rbox(x,y,w,h,4,z,z+1.2,mat('paper','#efe6d6',.8),.4)
def s6d():
    W,H=1440,836; setup(); base_floor(W,H)
    walls(W,H,top=(1204,1344),bot=(96,236),h=70); tray(*SC6)
    person(420,694,'red',34)
    spot(1000,380,1150,3400,64,130,to=(1000,400)); spot(320,470,1000,560,62,160,'#ffe0bd',to=(330,470)); world('#4a637f',.30); return W,H
def s6m():
    W,H=390,916; setup(); base_floor(W,H,scale=30.0)
    walls(W,H,top=(282,350),bot=(40,108),t=8,h=40,hb=40); tray(*SC6m,f=9,r=10,z=46)
    person(330,852,'red',24)
    spot(195,540,620,820,64,66,to=(195,556)); spot(170,150,620,240,60,80,'#ffe0bd',to=(170,150)); world('#4a637f',.32); return W,H
# ------------------------------------------------ 7 打烊：只剩檯面、一盞燈和掌燈
def red7(x,y,r): return pebble(x,y,r,0,mat('red7','#d92b17',.22,coat=.8,coat_rough=.08,spec=.35))
def s7d():
    W,H=1440,836; setup(); base_floor(W,H)
    walls(W,H,top=(96,236),bot=(650,790),h=70)
    box(476,292,488,58,0,96,H0.black,1); rbox(468,284,504,74,5,96,102,H0.ivory,1.6)
    red7(720,200,52)
    spot(700,150,1050,3000,46,130,'#ffe2c2',to=(720,236)); area(720,1010,90,150,30,'#9fc0ea'); world('#2c3647',.17); return W,H
def s7m():
    W,H=390,760; setup(); base_floor(W,H,scale=30.0)
    walls(W,H,top=(40,108),bot=(161,229),t=8,h=40,hb=40)
    box(74,250,242,34,0,52,H0.black,1); rbox(68,244,254,46,4,52,56,H0.ivory,1.2)
    red7(195,192,33)
    spot(186,170,620,1000,36,64,'#ffe2c2',to=(195,222)); area(195,860,60,80,8,'#9fc0ea'); world('#2c3647',.17); return W,H
def lightmap(path,W,H):
    # 只留太陽，地板換成白色：給會走動的棋子查「這裡有沒有曬到太陽」
    bpy.context.scene.world.node_tree.nodes['Background'].inputs[1].default_value=0
    for o in bpy.context.scene.objects:
        if o.type=='MESH' and o.data.materials and o.data.materials[0] and o.data.materials[0].name.startswith('stone'): o.data.materials[0]=mat('white','#ffffff',1,spec=0)
    render(path,W,H,200/max(W,H)*1.0,24,view='Standard',look='None')
if __name__=='__main__':
    names=sys.argv[1].split(','); sc=float(sys.argv[2]); spp=int(sys.argv[3]); lm=len(sys.argv)>4 and sys.argv[4]=='lm'
    for n in names:
        t=time.time(); W,H=globals()[n](); camera(0,0,W,H); render(OUT+n+'.png',W,H,sc,spp)
        if lm: lightmap(OUT+n+'_lm.png',W,H)
        print('DONE',n,W,H,round(time.time()-t),'s',flush=True)
