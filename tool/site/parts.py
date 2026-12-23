# 掌燈官網：店裡的東西（磨石子地板、椅子、桌子、酒瓶、咖啡機、窗光）
import random, math
from kit import *
from shapely.geometry import Polygon, box as sb
from shapely.ops import unary_union
AZ=152
def terrazzo(nt, base='#aca79d', scale=15.0, cover=.40, chips=(('#4a4845',.0),('#d9d2c4',.30),('#8c877f',.62),('#a3533f',.93),('#b98f4a',.975))):
    N=nt.nodes; L=nt.links; b=N['Principled BSDF']
    tc=N.new('ShaderNodeTexCoord'); vor=N.new('ShaderNodeTexVoronoi'); vor.feature='F1'; vor.inputs['Scale'].default_value=scale
    noi=N.new('ShaderNodeTexNoise'); noi.inputs['Scale'].default_value=scale*2.2; noi.inputs['Detail'].default_value=2
    mix=N.new('ShaderNodeMix'); mix.data_type='VECTOR'; mix.inputs['Factor'].default_value=.05
    L.new(tc.outputs['Object'],noi.inputs['Vector']); L.new(tc.outputs['Object'],mix.inputs[4]); L.new(noi.outputs['Color'],mix.inputs[5]); L.new(mix.outputs[1],vor.inputs['Vector'])
    sep=N.new('ShaderNodeSeparateColor'); L.new(vor.outputs['Color'],sep.inputs[0])
    size=N.new('ShaderNodeMath'); size.operation='MULTIPLY_ADD'; L.new(sep.outputs[1],size.inputs[0]); size.inputs[1].default_value=.46; size.inputs[2].default_value=cover-.46
    lt=N.new('ShaderNodeMath'); lt.operation='LESS_THAN'; L.new(vor.outputs['Distance'],lt.inputs[0]); L.new(size.outputs[0],lt.inputs[1])
    ramp=N.new('ShaderNodeValToRGB'); ramp.color_ramp.interpolation='CONSTANT'; e=ramp.color_ramp.elements
    while len(e)>1: e.remove(e[-1])
    e[0].position=0; e[0].color=srgb(chips[0][0])
    for c,p in chips[1:]:
        k=e.new(p); k.color=srgb(c)
    L.new(sep.outputs[0],ramp.inputs[0])
    # 細粉：讓底色不死板
    v2=N.new('ShaderNodeTexVoronoi'); v2.inputs['Scale'].default_value=scale*3.4; L.new(tc.outputs['Object'],v2.inputs['Vector'])
    s2=N.new('ShaderNodeSeparateColor'); L.new(v2.outputs['Color'],s2.inputs[0])
    n2=N.new('ShaderNodeTexNoise'); n2.inputs['Scale'].default_value=.6; n2.inputs['Detail'].default_value=6; L.new(tc.outputs['Object'],n2.inputs['Vector'])
    hsv=N.new('ShaderNodeHueSaturation'); hsv.inputs['Color'].default_value=srgb(base)
    mr=N.new('ShaderNodeMapRange'); L.new(n2.outputs['Fac'],mr.inputs[0]); mr.inputs[1].default_value=.3; mr.inputs[2].default_value=.7; mr.inputs[3].default_value=.92; mr.inputs[4].default_value=1.05
    ad=N.new('ShaderNodeMath'); ad.operation='MULTIPLY_ADD'; L.new(s2.outputs[0],ad.inputs[0]); ad.inputs[1].default_value=.10; L.new(mr.outputs[0],ad.inputs[2])
    L.new(ad.outputs[0],hsv.inputs['Value'])
    m=N.new('ShaderNodeMix'); m.data_type='RGBA'; f=N.new('ShaderNodeMath'); f.operation='MULTIPLY'; L.new(lt.outputs[0],f.inputs[0]); f.inputs[1].default_value=.82
    L.new(f.outputs[0],m.inputs[0]); L.new(hsv.outputs[0],m.inputs[6]); L.new(ramp.outputs[0],m.inputs[7])
    L.new(m.outputs[2],b.inputs['Base Color']); b.inputs['Roughness'].default_value=.42; b.inputs['Specular IOR Level'].default_value=.3
def mats():
    g=globals()
    g['brass']=mat('brass','#c79a4b',.32,1); g['black']=mat('black','#171412',.55); g['wall']=mat('wall','#12100e',.75)
    g['ivory']=mat('ivory','#efe7d8',.3,coat=.35); g['walnut']=wood('walnut','#4a2f1f','#7a5236'); g['dark']=wood('darkw','#1e1712','#352820',.5)
    g['seat']=mat('seat','#74452a',.46,coat=.2); g['steel']=mat('steel','#b9bbbb',.3,1); g['leg']=mat('leg','#1a1613',.5)
    g['glass']=mat('glass','#ffffff',.02,trans=1)
def stool(x,y,h=44,r=20):   # 皮面圓凳，外圈一條細銅邊：從上面看才不會跟黑球「你」搞混
    cyl(x,y,r*.62,0,h-6,leg,0); cyl(x,y,r,h-9,h-1,walnut,1.2); cyl(x,y,r*.86,h-4,h+1.6,seat,2.6); ring(x,y,r*.93,r*.045,h-.6,brass)
def cup(x,y,r=7,z=72,turn=-35):   # 一杯咖啡：碟子、杯子、把手
    s=mat('ceramic','#f2ede3',.24,coat=.5); lathe(x,y,[(0,z),(r*.9,z),(r*1.62,z+2.2),(r*1.66,z+3),(r*.9,z+1.4),(0,z+1.4)],s,48)
    lathe(x,y,[(0,z+1.6),(r*.6,z+1.6),(r,z+9),(r*.9,z+9),(r*.62,z+4),(0,z+4)],s,48); cyl(x,y,r*.86,z+4,z+7.2,mat('coffee','#3a1f10',.12,coat=.6),0,48)
    a=math.radians(turn); hx=x+math.cos(a)*r*1.18; hy=y+math.sin(a)*r*1.18; box(hx-r*.28,hy-r*.12,r*.56,r*.24,z+3.4,z+6.4,s,.4,turn)
def tumbler(x,y,r=7.5,z=72,turn=20,c='#b8671d'):   # 威士忌杯：琥珀色、一塊大冰
    cyl(x,y,r*.92,z+.6,z+7,mat('amber'+c,c,.06,coat=1),0,48); ring(x,y,r,r*.11,z+11,mat('rimg','#e8eef0',.08,coat=1)); ring(x,y,r*.98,r*.08,z+1.2,mat('rimg','#e8eef0',.08,coat=1))
    box(x-r*.42,y-r*.42,r*.84,r*.84,z+5,z+10.5,mat('ice','#f3e3c6',.1,coat=1,sss=.3),1.1,turn)
def dish(x,y,r=13.5,z=72,cake=None):   # 盤子；cake＝角度，放一塊提拉米蘇
    lathe(x,y,[(0,z),(r*.6,z),(r*.97,z+3.4),(r,z+4),(r*.95,z+4),(r*.66,z+1.2),(0,z+1.2)],mat('ceramic','#f2ede3',.24,coat=.5),64); ring(x,y,r*.68,r*.035,z+1.5,mat('glaze','#b9ab93',.4))
    if cake is not None: box(x-r*.4,y-r*.32,r*.8,r*.64,z+1.2,z+7,mat('cream','#ecdcc0',.6),.5,cake); box(x-r*.4,y-r*.32,r*.8,r*.64,z+7,z+7.9,mat('cocoa','#4a2a18',.85),.4,cake)
def bell(x,y,r=8,z=102):   # 櫃檯鈴
    cyl(x,y,r,z,z+1.6,black,.4,48); lathe(x,y,[(r*.9,z+1.6),(r*.82,z+5),(r*.5,z+7.6),(0,z+8.4)],mat('bellb','#d8ab58',.18,1),48); cyl(x,y,r*.17,z+8,z+11,mat('bellb','#d8ab58',.18,1),.3,24)
def candle(x,y,r=6,z=72):
    cyl(x,y,r,z,z+2,brass,.6,48); ring(x,y,r*.95,r*.09,z+2,brass); cyl(x,y,r*.5,z+2,z+9,mat('wax','#efe3cd',.5,sss=.3),.6,32); cyl(x,y,r*.08,z+9,z+11,black,0,10)
def rtable(cx,cy,r,seats,off=0):
    cyl(cx,cy,r,66,72,walnut,1.6,128); cyl(cx,cy,8,0,66,black,0); cyl(cx,cy,r*.45,0,3,black,1)
    out=[]
    for i in range(seats):
        a=math.radians(off+360*i/seats); sx=cx+(r+26)*math.cos(a); sy=cy+(r+26)*math.sin(a); stool(sx,sy); out.append((sx,sy))
    return out
def qtable(x,y,w,h):
    rbox(x,y,w,h,6,66,72,walnut,1.4)
    for px in (x+14,x+w-20):
        for py in (y+12,y+h-18): box(px,py,6,6,0,66,black,0)
def bottles(x0,x1,y,z,seed=7,rmin=8,rmax=12.5):
    rnd=random.Random(seed); x=x0; cols=['#7a3a10','#34562f','#9a5414','#d9d4c6','#25394a','#8a1d14','#c39434','#46693f','#e6dcc4']
    while x<x1-2*rmin:
        r=rnd.uniform(rmin,rmax); c=rnd.choice(cols); yy=y+rnd.uniform(-5,5)
        lathe(x+r,yy,[(0,z),(r,z),(r,z+52),(r*.93,z+62),(r*.42,z+80),(r*.4,z+104),(r*.46,z+105),(r*.46,z+112),(0,z+112)],mat('b'+c,c,.1,coat=1),40)
        k=rnd.choice('gkwr'); cyl(x+r,yy,r*.47,z+108,z+116,mat('cap'+k,{'g':'#c8a050','k':'#1a1715','w':'#e8e0d0','r':'#a02a1c'}[k],.35),.5,24)
        x+=2*r+rnd.uniform(1.5,7)
def espresso_v(x,y,w=54,h=118,z=101):
    rbox(x,y,w,h,5,z,z+60,steel,2); box(x+16,y+7,w-24,h-14,z+60,z+62,mat('grate','#4a4a4a',.4,1),0)
    for i in range(4):
        for j in range(2):
            cx=x+25+j*14.5; cy=y+20+i*26; lathe(cx,cy,[(0,z+62),(5,z+62),(8,z+73),(7,z+73),(4.6,z+64),(0,z+64)],mat('cupw','#f3efe6',.25,coat=.5),32)
    for i in range(2): box(x-16,y+26+i*54,20,8,z+18,z+27,black,1.5); cyl(x-2,y+30+i*54,9,z+10,z+30,steel,1)
def quad(x,y,w,h,az=AZ):
    # 窗光：上下邊跟著光線方向斜，左右邊跟牆平行
    a=math.radians(180-az); s=math.tan(a)
    return Polygon([(x,y),(x+w,y+w*s),(x+w,y+w*s+h),(x,y+h)])
