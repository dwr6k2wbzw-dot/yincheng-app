# 掌燈官網：模型零件。座標用版面的 px（左上角原點，往下為正），100px = 1 單位
import bpy, math, random
from mathutils import Vector
U=100.0
def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
def srgb(h):
    h=h.lstrip('#'); c=[int(h[i:i+2],16)/255 for i in (0,2,4)]
    return tuple((x/12.92 if x<=.04045 else ((x+.055)/1.055)**2.4) for x in c)+(1,)
_m={}
def mat(name,color='#888888',rough=.5,metal=0,coat=0,coat_rough=.05,trans=0,sss=0,emit=0,ior=1.45,spec=.5):
    if name in _m and name in bpy.data.materials: return bpy.data.materials[name]
    m=bpy.data.materials.new(name); m.use_nodes=True
    b=m.node_tree.nodes.get('Principled BSDF')
    b.inputs['Base Color'].default_value=srgb(color)
    b.inputs['Roughness'].default_value=rough; b.inputs['Metallic'].default_value=metal
    b.inputs['IOR'].default_value=ior
    b.inputs['Coat Weight'].default_value=coat; b.inputs['Coat Roughness'].default_value=coat_rough
    b.inputs['Transmission Weight'].default_value=trans
    b.inputs['Subsurface Weight'].default_value=sss
    if sss: b.inputs['Subsurface Radius'].default_value=(.08,.05,.03)
    b.inputs['Specular IOR Level'].default_value=spec
    if emit:
        b.inputs['Emission Color'].default_value=srgb(color); b.inputs['Emission Strength'].default_value=emit
    _m[name]=1
    return m
def _add(o,m,bevel=0,seg=3,smooth=True):
    o.data.materials.append(m)
    if bevel:
        md=o.modifiers.new('b','BEVEL'); md.width=bevel/U; md.segments=seg; md.limit_method='ANGLE'
    if smooth:
        for p in o.data.polygons: p.use_smooth=True
        try:
            bpy.context.view_layer.objects.active=o; o.select_set(True); bpy.ops.object.shade_auto_smooth(angle=math.radians(40)); o.select_set(False)
        except Exception: pass
    return o
def box(x,y,w,h,z0,z1,m,bevel=1.5,rot=0):
    bpy.ops.mesh.primitive_cube_add(size=1,location=((x+w/2)/U,-(y+h/2)/U,(z0+z1)/2/U))
    o=bpy.context.object; o.scale=(w/U,h/U,(z1-z0)/U); o.rotation_euler[2]=math.radians(-rot)
    bpy.ops.object.transform_apply(location=False,rotation=False,scale=True)
    return _add(o,m,bevel)
def rbox(x,y,w,h,r,z0,z1,m,bevel=1.2,rot=0,seg=12):
    # 圓角矩形柱
    pts=[]
    for cx,cy,a0 in ((w/2-r,h/2-r,0),(-w/2+r,h/2-r,90),(-w/2+r,-h/2+r,180),(w/2-r,-h/2+r,270)):
        for i in range(seg+1):
            a=math.radians(a0+90*i/seg); pts.append(((cx+r*math.cos(a))/U,(cy+r*math.sin(a))/U))
    n=len(pts); v=[(p[0],p[1],z0/U) for p in pts]+[(p[0],p[1],z1/U) for p in pts]
    f=[tuple(range(n-1,-1,-1)),tuple(range(n,2*n))]+[(i,(i+1)%n,n+(i+1)%n,n+i) for i in range(n)]
    me=bpy.data.meshes.new('rb'); me.from_pydata(v,[],f); me.update()
    o=bpy.data.objects.new('rb',me); bpy.context.collection.objects.link(o)
    o.location=((x+w/2)/U,-(y+h/2)/U,0); o.rotation_euler[2]=math.radians(-rot)
    return _add(o,m,bevel)
def cyl(x,y,r,z0,z1,m,bevel=1.2,v=64):
    bpy.ops.mesh.primitive_cylinder_add(radius=r/U,depth=(z1-z0)/U,location=(x/U,-y/U,(z0+z1)/2/U),vertices=v)
    return _add(bpy.context.object,m,bevel)
def ring(x,y,r,t,z0,m):
    bpy.ops.mesh.primitive_torus_add(major_radius=r/U,minor_radius=t/U,location=(x/U,-y/U,z0/U),major_segments=64,minor_segments=12)
    return _add(bpy.context.object,m)
def pebble(x,y,r,z0,m,flat=.62):
    bpy.ops.mesh.primitive_uv_sphere_add(radius=r/U,location=(x/U,-y/U,(z0+r*flat)/U),segments=96,ring_count=48)
    o=bpy.context.object; o.scale=(1,1,flat); return _add(o,m)
def lathe(x,y,prof,m,seg=48,z=0):
    v=[];f=[]
    for i in range(seg):
        a=2*math.pi*i/seg
        for r,h in prof: v.append((r*math.cos(a)/U,r*math.sin(a)/U,h/U))
    k=len(prof)
    for i in range(seg):
        for j in range(k-1):
            f.append((i*k+j,((i+1)%seg)*k+j,((i+1)%seg)*k+j+1,i*k+j+1))
    me=bpy.data.meshes.new('l'); me.from_pydata(v,[],f); me.update()
    o=bpy.data.objects.new('l',me); bpy.context.collection.objects.link(o); o.location=(x/U,-y/U,z/U)
    return _add(o,m)
def floor_mat(name,nodes_fn):
    m=bpy.data.materials.new(name); m.use_nodes=True; nodes_fn(m.node_tree); return m
def plane(x,y,w,h,m,z=0):
    bpy.ops.mesh.primitive_plane_add(size=1,location=((x+w/2)/U,-(y+h/2)/U,z/U))
    o=bpy.context.object; o.scale=(w/U,h/U,1); bpy.ops.object.transform_apply(location=False,rotation=False,scale=True)
    o.data.materials.append(m); return o
def gobo(z,openings,span=(-3000,-3000,8000,8000)):
    # 看不見的遮光板：開窗的地方才有陽光。openings 為 (x,y,w,h) 在板子上的 px
    import bmesh
    x0,y0,W,H=span; xs=sorted({x0,x0+W}|{a for o in openings for a in (o[0],o[0]+o[2])}); ys=sorted({y0,y0+H}|{a for o in openings for a in (o[1],o[1]+o[3])})
    v=[];f=[];idx={}
    def vi(x,y):
        if (x,y) not in idx: idx[(x,y)]=len(v); v.append((x/U,-y/U,z/U))
        return idx[(x,y)]
    for i in range(len(xs)-1):
        for j in range(len(ys)-1):
            cx=(xs[i]+xs[i+1])/2; cy=(ys[j]+ys[j+1])/2
            if any(o[0]<cx<o[0]+o[2] and o[1]<cy<o[1]+o[3] for o in openings): continue
            f.append((vi(xs[i],ys[j]),vi(xs[i+1],ys[j]),vi(xs[i+1],ys[j+1]),vi(xs[i],ys[j+1])))
    me=bpy.data.meshes.new('g'); me.from_pydata(v,[],f); me.update()
    o=bpy.data.objects.new('g',me); bpy.context.collection.objects.link(o)
    o.data.materials.append(mat('gobo','#000000',1))
    o.visible_camera=False; o.visible_diffuse=False; o.visible_glossy=False; o.visible_transmission=False
    return o
def sun(az,el,strength,angle,color='#fff1dc'):
    # az：光從哪個方位來（度，0＝右、90＝上、135＝左上）
    l=bpy.data.lights.new('sun','SUN'); l.energy=strength; l.angle=math.radians(angle); l.color=srgb(color)[:3]
    o=bpy.data.objects.new('sun',l); bpy.context.collection.objects.link(o)
    d=Vector((math.cos(math.radians(az))*math.cos(math.radians(el)),math.sin(math.radians(az))*math.cos(math.radians(el)),math.sin(math.radians(el))))
    o.rotation_euler=d.to_track_quat('Z','Y').to_euler(); return o
def area(x,y,z,size,power,color='#ffffff',size_y=None,vis=False):
    l=bpy.data.lights.new('a','AREA'); l.energy=power; l.size=size/U; l.color=srgb(color)[:3]
    if size_y: l.shape='RECTANGLE'; l.size_y=size_y/U
    o=bpy.data.objects.new('a',l); bpy.context.collection.objects.link(o); o.location=(x/U,-y/U,z/U); o.visible_camera=vis; return o
def world(color,strength):
    w=bpy.data.worlds.new('w'); bpy.context.scene.world=w; w.use_nodes=True
    b=w.node_tree.nodes['Background']; b.inputs[0].default_value=srgb(color); b.inputs[1].default_value=strength
def camera(x,y,w,h):
    c=bpy.data.cameras.new('c'); c.type='ORTHO'; c.ortho_scale=max(w,h)/U; c.clip_end=200
    o=bpy.data.objects.new('c',c); bpy.context.collection.objects.link(o); o.location=((x+w/2)/U,-(y+h/2)/U,60)
    bpy.context.scene.camera=o
def render(path,w,h,scale=1.0,spp=64,transparent=False,look='AgX - Medium High Contrast',view='AgX',exposure=0,fmt='PNG'):
    s=bpy.context.scene; s.render.engine='CYCLES'; s.cycles.device='CPU'; s.cycles.samples=spp
    s.cycles.use_adaptive_sampling=True; s.cycles.adaptive_threshold=.02
    s.cycles.use_denoising=True
    try: s.cycles.denoiser='OPENIMAGEDENOISE'
    except Exception as e: print('denoiser',e)
    s.cycles.max_bounces=8; s.cycles.diffuse_bounces=3; s.cycles.glossy_bounces=4; s.cycles.transmission_bounces=8
    s.cycles.sample_clamp_indirect=4; s.cycles.caustics_reflective=False; s.cycles.caustics_refractive=False
    s.render.resolution_x=int(w*scale); s.render.resolution_y=int(h*scale); s.render.resolution_percentage=100
    s.render.film_transparent=transparent
    s.view_settings.view_transform=view
    try: s.view_settings.look=look
    except Exception: s.view_settings.look='None'
    s.view_settings.exposure=exposure
    s.render.image_settings.file_format=fmt; s.render.image_settings.color_mode='RGBA' if transparent else 'RGB'
    s.render.filepath=path; s.render.threads_mode='AUTO'
    bpy.ops.render.render(write_still=True)

# ---------- 進階零件 ----------
import numpy as np
def light_dir(az,el):
    a=math.radians(az); e=math.radians(el)
    return (math.cos(a)*math.cos(e), math.sin(a)*math.cos(e), math.sin(e))
def gobo_poly(z,lit,az,el,span=(-4000,-4000,9500,9500)):
    # lit：想要曬到太陽的地面形狀（shapely，px）。反推到高度 z 的遮光板上開洞
    from shapely.geometry import box as sbox
    from shapely.affinity import translate
    from shapely.ops import triangulate
    import mapbox_earcut as ec
    dx,dy,dz=light_dir(az,el); k=z/dz
    hole=translate(lit,dx*k,-dy*k)
    P=sbox(span[0],span[1],span[0]+span[2],span[1]+span[3]).difference(hole)
    polys=[P] if P.geom_type=='Polygon' else list(P.geoms)
    v=[];f=[]
    for p in polys:
        rings=[np.array(p.exterior.coords)[:-1]]+[np.array(r.coords)[:-1] for r in p.interiors]
        pts=np.concatenate(rings).astype(np.float64); ends=np.cumsum([len(r) for r in rings]).astype(np.uint32)
        tri=ec.triangulate_float64(pts,ends).reshape(-1,3)
        b=len(v); v+=[(q[0]/U,-q[1]/U,z/U) for q in pts]; f+=[(b+int(t[0]),b+int(t[1]),b+int(t[2])) for t in tri]
    me=bpy.data.meshes.new('gp'); me.from_pydata(v,[],f); me.update()
    o=bpy.data.objects.new('gp',me); bpy.context.collection.objects.link(o)
    o.data.materials.append(mat('gobo','#000000',1))
    o.visible_camera=False; o.visible_diffuse=False; o.visible_glossy=False; o.visible_transmission=False
    return o
def wood(name,c1,c2,rough=.42,scale=1.0,axis='X',coat=.15):
    m=bpy.data.materials.new(name); m.use_nodes=True; nt=m.node_tree; N=nt.nodes; L=nt.links; b=N['Principled BSDF']
    tc=N.new('ShaderNodeTexCoord'); mp=N.new('ShaderNodeMapping'); L.new(tc.outputs['Object'],mp.inputs[0])
    mp.inputs['Scale'].default_value=(.35*scale,7*scale,3) if axis=='X' else (7*scale,.35*scale,3)
    n=N.new('ShaderNodeTexNoise'); n.inputs['Scale'].default_value=2.2; n.inputs['Detail'].default_value=8; n.inputs['Roughness'].default_value=.62; n.inputs['Distortion'].default_value=.6; L.new(mp.outputs[0],n.inputs['Vector'])
    r=N.new('ShaderNodeValToRGB'); r.color_ramp.elements[0].position=.32; r.color_ramp.elements[0].color=srgb(c1); r.color_ramp.elements[1].position=.72; r.color_ramp.elements[1].color=srgb(c2)
    L.new(n.outputs['Fac'],r.inputs[0]); L.new(r.outputs[0],b.inputs['Base Color']); b.inputs['Roughness'].default_value=rough; b.inputs['Coat Weight'].default_value=coat
    return m
def leaf(cx,cy,ang,length,width,z0,lift,droop,m,rnd):
    n=14; v=[];f=[]
    for i in range(n+1):
        t=i/n; w=width*math.sin(math.pi*min(1,t*1.02)**.75)*(1-.15*t); r=length*(t-.10*t*t); z=z0+lift*math.sin(t*1.9)-droop*t*t
        for j,s in enumerate((-1,-.5,0,.5,1)):
            q=s*w; zz=z-abs(s)*w*.35*(1-t*.4)+(3 if j==2 else 0)*-1
            x=r*math.cos(ang)-q*math.sin(ang); y=r*math.sin(ang)+q*math.cos(ang)
            v.append(((cx+x)/U,-(cy+y)/U,zz/U))
    for i in range(n):
        for j in range(4):
            a=i*5+j; f.append((a,a+1,a+6,a+5))
    me=bpy.data.meshes.new('lf'); me.from_pydata(v,[],f); me.update()
    o=bpy.data.objects.new('lf',me); bpy.context.collection.objects.link(o)
    return _add(o,m)
def plant(cx,cy,R,seed=1,pot='#e9e1d2',h=110,n=17):
    rnd=random.Random(seed); g=[mat('g1','#27452c',.42,coat=.25),mat('g2','#35593a',.4,coat=.25),mat('g3','#1d3524',.45,coat=.2)]
    lathe(cx,cy,[(0,0),(R*.30,0),(R*.36,h*.42),(R*.34,h*.42),(R*.32,h*.36),(0,h*.36)],mat('pot'+pot,pot,.5))
    cyl(cx,cy,R*.315,h*.30,h*.37,mat('soil','#2a1e16',.9),0)
    for i in range(n):
        k=i/n; a=i*2.399+rnd.uniform(-.2,.2); L_=R*(1.06-.55*k)*rnd.uniform(.88,1.1)
        leaf(cx,cy,a,L_,R*.155*(1-.25*k)*rnd.uniform(.9,1.15),h*(.4+.35*k),h*(.45+.65*k),h*(.75-.45*k),rnd.choice(g),rnd)
