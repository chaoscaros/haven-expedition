"""Original compact expedition workshop. Run with Blender --background --python.
Authoring coordinates are Godot: metres, Y up, forward -Z. No downloaded assets.
"""
import bpy, math, os, json, sys, struct, hashlib, argparse
import numpy as np
from mathutils import Vector, Matrix

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
parser=argparse.ArgumentParser()
parser.add_argument('--output',default=os.path.join(ROOT,'evidence','vehicle-v0124-candidate-r1'))
parser.add_argument('--preview',action='store_true')
args=parser.parse_args(sys.argv[sys.argv.index('--')+1:] if '--' in sys.argv else [])
OUT = os.path.abspath(args.output)
if os.path.normcase(OUT)==os.path.normcase(os.path.join(ROOT,'game','assets','vehicle')):
    raise RuntimeError('Generate a candidate, validate it, then publish explicitly; never overwrite the live vehicle.')
os.makedirs(OUT, exist_ok=True)
bpy.ops.object.select_all(action='SELECT')
bpy.ops.object.delete(use_global=False)

def cv(v): return (v[0], -v[2], v[1])
def mat(name, color, metal=0, rough=.5, emission=0):
    m=bpy.data.materials.new(name); m.diffuse_color=(*color[:3],color[3] if len(color)>3 else 1)
    m.use_nodes=True; p=m.node_tree.nodes.get('Principled BSDF')
    p.inputs['Base Color'].default_value=m.diffuse_color
    p.inputs['Metallic'].default_value=metal; p.inputs['Roughness'].default_value=rough
    if emission:
        p.inputs['Emission Color'].default_value=(*color[:3],1)
        p.inputs['Emission Strength'].default_value=emission
    return m
olive=mat('Warm olive powdercoat',(.29,.31,.23),.50,.46)
olive_light=mat('Cab upper sun faded paint',(.38,.40,.30),.40,.43)
steel=mat('Graphite steel',(.075,.09,.09),.72,.36)
edge=mat('Worn machined edges',(.32,.36,.35),.8,.3)
rubber=mat('Rubber and seals',(.025,.031,.029),.02,.82)
glass=mat('Blue smoke cab glazing',(.064,.13,.16),.62,.13)
orange=mat('Safety ochre',(.92,.34,.065),.32,.4)
canvas=mat('Khaki canvas',(.24,.27,.20),.02,.86)
seat=mat('Charcoal cloth seats',(.055,.067,.06),.0,.91)
light=mat('Warm headlamp lens',(.95,.82,.51),.1,.22,1.5)
red=mat('Red rear lens',(.6,.04,.025),.1,.2,.7)
blue=mat('Charge indicator',(.09,.6,.78),.1,.25,1.8)
stencil=mat('Fleet stencil paint',(.55,.53,.43),.02,.74)

def finish(obj,name,material,parent=None,bevel=0):
    obj.name=name
    if parent: obj.parent=parent
    if material: obj.data.materials.append(material)
    if bevel:
        # A duplicate slot tags only newly manufactured bevel faces. It is folded
        # back into one surface after baking the original edge-wear vertex mask.
        obj.data.materials.append(material)
        m=obj.modifiers.new('Soft manufactured edge','BEVEL'); m.width=bevel; m.segments=1
        m.affect='EDGES'
        m.material=1
        m=obj.modifiers.new('Weighted corner normals','WEIGHTED_NORMAL')
    return obj
def empty(name,loc=(0,0,0),parent=None):
    obj=bpy.data.objects.new(name,None); bpy.context.collection.objects.link(obj)
    obj.location=cv(loc)
    if parent: obj.parent=parent
    return obj
def box(name,loc,size,material,parent=None,bevel=.025):
    bpy.ops.mesh.primitive_cube_add(size=1,location=cv(loc)); obj=bpy.context.object
    obj.dimensions=(size[0],size[2],size[1]); bpy.ops.object.transform_apply(location=False,rotation=False,scale=True)
    return finish(obj,name,material,parent,bevel)
def cyl(name,loc,radius,depth,material,parent=None,axis='Y',vertices=24):
    bpy.ops.mesh.primitive_cylinder_add(vertices=vertices,radius=radius,depth=depth,location=cv(loc))
    obj=bpy.context.object
    if axis=='X': obj.rotation_euler[1]=math.pi/2
    elif axis=='Z': obj.rotation_euler[0]=math.pi/2
    for p in obj.data.polygons: p.use_smooth=len(p.vertices)==4
    return finish(obj,name,material,parent,.008)
def rod(name,a,b,r,material,parent=None,vertices=12):
    a=Vector(cv(a)); b=Vector(cv(b)); d=b-a
    bpy.ops.mesh.primitive_cylinder_add(vertices=vertices,radius=r,depth=d.length,location=(a+b)/2)
    obj=bpy.context.object; obj.rotation_euler=d.to_track_quat('Z','Y').to_euler()
    for p in obj.data.polygons: p.use_smooth=len(p.vertices)==4
    return finish(obj,name,material,parent)
def mesh(name,verts,faces,material,parent=None,bevel=0):
    me=bpy.data.meshes.new(name); me.from_pydata([cv(v) for v in verts],[],faces); me.update()
    obj=bpy.data.objects.new(name,me); bpy.context.collection.objects.link(obj)
    return finish(obj,name,material,parent,bevel)
def profile(name,points,width,material,parent=None,bevel=.025):
    # counter-clockwise outline in the Godot Z/Y plane
    n=len(points); verts=[(s*width/2,y,z) for s in (-1,1) for z,y in points]
    faces=[tuple(range(n-1,-1,-1)),tuple(range(n,2*n))]
    faces += [(i,(i+1)%n,(i+1)%n+n,i+n) for i in range(n)]
    return mesh(name,verts,faces,material,parent,bevel)
def panel(name,verts,material,parent=None):
    # A glass pane is a single two-sided surface. Solidify previously stacked
    # two transparent layers and obscured the driver even at frontal angles.
    obj=mesh(name,verts,[tuple(range(len(verts)))],material,parent)
    if material!=glass:
        sol=obj.modifiers.new('Panel thickness','SOLIDIFY'); sol.thickness=.016
    return obj

def seat_part(name,loc,size,material=seat,bevel=.025):
    ob=box(name,loc,size,material,root,bevel)
    for modifier in ob.modifiers:
        if modifier.type=='BEVEL': modifier.segments=3
    ob['seat_contract']=True
    return ob

def gauge(x,y,radius):
    # All dial surfaces sit behind the original steering rim and hand volume.
    cyl('InstrumentBezel',(x,y,-1.652),radius+.006,.010,edge,root,'Z',24)
    cyl('InstrumentFace',(x,y,-1.644),radius,.006,rubber,root,'Z',24)
    for tick in range(9):
        a=math.radians(135-tick*270/8)
        rr=radius*.83
        length=.007 if tick%2==0 else .004
        rod('InstrumentTick',(x-math.sin(a)*(rr-length),y+math.cos(a)*(rr-length),-1.638),
            (x-math.sin(a)*rr,y+math.cos(a)*rr,-1.638),.0014,stencil,root,vertices=4)

def text_mesh(name,text,loc,size,normal):
    bpy.ops.object.text_add(location=cv(loc))
    ob=bpy.context.object; ob.name=name
    ob.data.body=text; ob.data.align_x='CENTER'; ob.data.align_y='CENTER'
    ob.data.size=size; ob.data.extrude=0; ob.data.resolution_u=2
    n=Vector(cv(normal)); up=Vector(cv((0,1,0))); right=up.cross(n)
    ob.rotation_euler=Matrix((right,up,n)).transposed().to_euler()
    ob.data.materials.append(stencil)
    bpy.ops.object.convert(target='MESH'); ob=bpy.context.object; ob.parent=root
    return ob

def make_original_surface_texture():
    # Seeded multiscale value noise + sparse scratches, entirely generated here.
    # One 512px packed texture supplies every painted/metal/rubber/canvas surface.
    rng=np.random.default_rng(294107)
    side=512
    def noise(cells):
        g=rng.random((cells,cells)).astype(np.float32)
        t=np.arange(side,dtype=np.float32)*cells/side
        idx=np.floor(t).astype(np.int32); f=t-idx; f=f*f*(3-2*f)
        a=g[idx[:,None]%cells,idx[None,:]%cells]
        b=g[idx[:,None]%cells,(idx[None,:]+1)%cells]
        c=g[(idx[:,None]+1)%cells,idx[None,:]%cells]
        d=g[(idx[:,None]+1)%cells,(idx[None,:]+1)%cells]
        return (a*(1-f[None,:])+b*f[None,:])*(1-f[:,None])+(c*(1-f[None,:])+d*f[None,:])*f[:,None]
    broad=noise(7)*.55+noise(17)*.27+noise(43)*.18
    broad=np.clip((broad-.25)*1.85,0,1)
    grain=noise(117)*.45+rng.random((side,side))*.55
    scratches=noise(53)*.70+noise(139)*.30
    for i in range(140):
        x=int(rng.integers(side)); y=int(rng.integers(side)); length=int(rng.integers(3,33))
        for j in range(length):
            scratches[(y+j//8)%side,(x+j)%side]=rng.uniform(.85,1.0)
    rgba=np.ones((side,side,4),dtype=np.float32)
    rgba[:,:,0]=broad; rgba[:,:,1]=grain; rgba[:,:,2]=scratches
    im=bpy.data.images.new('Original vehicle weathering packed channels',width=side,height=side,alpha=True)
    im.colorspace_settings.name='Non-Color'
    im.pixels.foreach_set(rgba.ravel())
    im.filepath_raw=os.path.join(OUT,'vehicle_surface_noise.png'); im.file_format='PNG'; im.save()

root=empty('ExpeditionTruck')
# Ladder chassis, suspension, axles and a compact cab-over-engine silhouette.
for sx in (-1,1):
    box('ChassisRail',(.53*sx,.56,0),( .14,.21,4.03),steel,root)
for z in (-1.4,1.3):
    cyl('LiveAxle',(0,.48,z),.10,1.9,steel,root,'X')
    cyl('Differential',(0,.48,z),.19,.33,steel,root,'X')
    for sx in (-1,1):
        box('LeafSpring',(.62*sx,.63,z),(.10,.07,.84),steel,root,.01)
        rod('Damper',(.72*sx,.55,z-.12),(.69*sx,.99,z+.16),.045,edge,root)
for z in (-1.9,-.3,.8,1.9): box('CrossMember',(0,.64,z),(1.38,.10,.13),steel,root)
box('EngineSump',(0,.72,-1.1),(.7,.42,.8),steel,root)
# Lower front footwells beside the engine tunnel, with the original rear seat
# plinth retained. The former full-height slab left only 17cm below the seats.
box('CabFloor',(0,.80,-1.55),(1.84,.12,1.06),olive,root,.04)
box('SeatPlinth',(0,1.00,-.82),(1.84,.19,.60),olive,root,.04)
box('EngineTunnel',(0,1.00,-1.55),(.28,.19,1.06),rubber,root,.045)
for sx in (-1,1):
    box('FootwellInnerSill',(sx*.87,.96,-1.55),(.10,.27,1.06),rubber,root,.025)
profile('SlopingFrontArmor',[(-2.08,1.02),(-2.16,1.48),(-2.03,1.70),(-1.84,1.70),(-1.84,1.02)],1.84,olive_light,root)
box('CabBack',(0,1.62,-.57),(1.86,1.26,.12),olive,root,.055)
profile('CabRoof',[(-1.88,2.20),(-1.82,2.30),(-.52,2.30),(-.50,2.20)],1.97,olive_light,root)
# Windshield: inset glazing, heavy perimeter seals, wipers, and central divider.
wind=[(-.83,1.68,-2.045),(.83,1.68,-2.045),(.83,2.16,-1.86),(-.83,2.16,-1.86)]
panel('PanoramicWindshield',wind,glass,root)
for i in range(4): rod('WindshieldSeal',wind[i],wind[(i+1)%4],.035,rubber,root)
rod('WindshieldCenterPillar',(0,1.67,-2.055),(0,2.17,-1.865),.022,steel,root)
for x in (-.43,.43):
    rod('WiperArm',(x-.16,1.69,-2.08),(x+.10,1.81,-2.04),.007,steel,root)
    rod('WiperBlade',(x-.15,1.81,-2.045),(x+.28,1.81,-2.045),.0105,rubber,root)
box('Dashboard',(0,1.60,-1.81),(1.60,.14,.30),rubber,root)
gauge(-.43,1.60,.052)
gauge(-.285,1.60,.032)
text_mesh('SpeedUnits','km/h',(-.43,1.576,-1.637),.012,(0,0,1))
for x,yy,txt in ((-.471,1.562,'0'),(-.43,1.639,'60'),(-.389,1.562,'120')):
    text_mesh('SpeedMark',txt,(x,yy,-1.637),.011,(0,0,1))
# Fuel/temperature are unlabelled auxiliary trim; no invented resource readings.
box('InstrumentSwitchBank',(.08,1.60,-1.650),(.20,.095,.016),steel,root,.008)
for i in range(3):
    box('InstrumentSwitch',(.025+i*.053,1.61,-1.636),(.028,.039,.018),rubber,root,.004)
    box('InstrumentSwitchIndex',(.025+i*.053,1.619,-1.625),(.012,.003,.002),stencil,root,.0005)
box('PassengerVent',(.52,1.61,-1.652),(.25,.075,.016),steel,root,.009)
for j in range(5):
    box('PassengerVentSlat',(.52,1.584+j*.013,-1.637),(.22,.005,.009),rubber,root,.001)
for sx in (-1,1):
    x=sx*.94
    profile_obj=profile('LowerDoor',[(-1.98,1.04),(-2.02,1.55),(-1.78,1.69),(-.62,1.69),(-.62,1.04)],.045,olive_light,root)
    profile_obj.location.x=x
    win=[(x,1.72,-1.90),(x,2.17,-1.73),(x,2.17,-.67),(x,1.72,-.67)]
    panel('DoorGlass',win,glass,root)
    for i in range(4): rod('DoorWindowSeal',win[i],win[(i+1)%4],.027,rubber,root)
    rod('DoorRearPillar',(x,1.05,-.61),(x,2.22,-.61),.042,olive,root)
    rod('DoorFrontPillar',(x,1.51,-2.04),(x,2.22,-1.79),.043,olive_light,root)
    box('DoorHandle',(sx*.975,1.58,-.80),(.045,.055,.17),steel,root,.018)
    # Quiet fleet identification, stamped lower-door seams, and a foot scuff plate.
    text_mesh('FleetDoorStencil','H-07',(sx*.968,1.38,-1.29),.115,(sx,0,0))
    for zz in (-1.73,-.79):
        rod('DoorStampSeam',(sx*.971,1.10,zz),(sx*.971,1.26,zz),.007,steel,root,vertices=6)
    rod('DoorStampLower',(sx*.971,1.10,-1.73),(sx*.971,1.10,-.79),.007,steel,root,vertices=6)
    box('DoorScuffPlate',(sx*.974,1.065,-1.27),(.012,.06,.75),steel,root,.005)
    # Continuous shut line and handle recess, inside the existing cab envelope.
    # All additions join existing material batches rather than adding draw calls.
    shut=[(-1.95,1.09),(-1.98,1.53),(-1.76,1.66),(-.66,1.66),(-.66,1.09)]
    for i,(zz,yy) in enumerate(shut):
        nz,ny=shut[(i+1)%len(shut)]
        rod('DoorShutLine',(sx*.966,yy,zz),(sx*.966,ny,nz),.005,rubber,root,vertices=6)
    box('DoorHandleRecess',(sx*.967,1.58,-.80),(.012,.083,.216),rubber,root,.012)
    text_mesh('ServiceDesignation','FIELD SERVICE',(sx*.971,1.26,-1.31),.038,(sx,0,0))
    # Small two-tone safety tab is paint, never emissive trim.
    box('DoorSafetyTab',(sx*.973,1.54,-1.75),(.008,.025,.13),stencil,root,.002)
    box('DoorSafetyTabOchre',(sx*.978,1.54,-1.73),(.006,.025,.035),orange,root,.002)
    for z in (-1.82,-.67): box('DoorHinge',(sx*.976,1.24,z),(.045,.12,.05),edge,root,.01)
    box('CabStep',(sx*.91,.79,-.86),(.37,.09,.61),steel,root)
    for z in (-1.03,-.89,-.75): box('StepGrating',(sx*1.02,.845,z),(.20,.012,.018),edge,root,.003)
    rod('MirrorBracket',(sx*.97,1.78,-1.63),(sx*1.12,1.80,-1.55),.022,steel,root)
    box('SideMirror',(sx*1.12,1.88,-1.55),(.105,.29,.13),rubber,root,.045)
    box('MirrorGlass',(sx*1.12,1.88,-1.47),(.074,.235,.012),edge,root,.015)
    seat_part('SeatBase',(sx*.44,1.1775,-1.03),(.54,.125,.53),seat,.045)
    seat_part('SeatCushion',(sx*.44,1.236,-1.04),(.33,.048,.43),seat,.019)
    seat_part('SeatBack',(sx*.44,1.48,-.73),(.54,.56,.08),seat,.035)
    seat_part('SeatBackInsert',(sx*.44,1.48,-.79),(.33,.46,.12),seat,.035)
    for edge_side in (-1,1):
        seat_part('SeatBaseBolster',(sx*.44+edge_side*.222,1.22,-1.03),(.095,.09,.46),seat,.033)
        seat_part('SeatBackBolster',(sx*.44+edge_side*.22,1.48,-.79),(.10,.52,.12),seat,.038)
        # Recessed stitch line on the inset, not raised wire over the cushion.
        rod('SeatSeam',(sx*.44+edge_side*.15,1.30,-.851),(sx*.44+edge_side*.15,1.66,-.851),.0016,canvas,root,vertices=5)
    seat_part('SeatHeadrest',(sx*.44,1.83,-.77),(.32,.19,.14),seat,.050)
    rod('Seatbelt',(sx*.44-.18,1.22,-.94),(sx*.44+.18,1.72,-.86),.018,rubber,root)
rod('SteeringColumn',(-.43,1.39,-1.65),(-.43,1.62,-1.40),.03,steel,root)
bpy.ops.mesh.primitive_torus_add(major_radius=.17,minor_radius=.018,major_segments=24,minor_segments=8,location=cv((-.43,1.64,-1.41)),rotation=(math.pi/2-.5,0,0))
finish(bpy.context.object,'SteeringWheel',rubber,root)
# Front grille, inset lamps, protective bull bar, tow points.
box('FrontGrille',(0,1.30,-2.174),(.69,.24,.035),steel,root)
# The cab-over service cover follows the actual sloping nose, not an upright box.
def nose_z(y): return -2.16+(y-1.48)*(.13/.22)-.008
lid=[(-.73,1.515),(.73,1.515),(.73,1.645),(-.73,1.645)]
for i,(x,y) in enumerate(lid):
    nx,ny=lid[(i+1)%len(lid)]
    rod('FrontServiceCoverSeal',(x,y,nose_z(y)),(nx,ny,nose_z(ny)),.005,rubber,root,vertices=6)
for sx in (-1,1):
    for yy in (1.535,1.625):
        cyl('ServiceCoverQuarterTurn',(sx*.69,yy,nose_z(yy)-.006),.012,.008,edge,root,'Z',8)
    # Discrete louvres and a metal maker plate leave the central paint field calm.
    for i in range(4):
        xx=sx*(.37+i*.064)
        rod('CabIntakeLouvre',(xx,1.55,nose_z(1.55)-.005),(xx,1.61,nose_z(1.61)-.005),.006,steel,root,vertices=6)
badge=box('CabSerialPlate',(0,1.578,nose_z(1.578)-.004),(.245,.060,.006),steel,root,.004)
badge.rotation_euler.x=math.atan(.13/.22)
text_mesh('CabSerialType','H / 07',(0,1.578,nose_z(1.578)-.012),.038,(0,.13/.22,-1))
for x in (-.26,-.17,-.08,.01,.10,.19,.28): box('GrilleSlot',(x,1.30,-2.198),(.025,.16,.012),rubber,root,.004)
for sx in (-1,1):
    box('HeadlightHousing',(sx*.66,1.37,-2.13),(.37,.25,.12),rubber,root,.045)
    box('HeadlightLens',(sx*.66,1.37,-2.201),(.28,.16,.025),light,root,.035)
    box('TurnSignal',(sx*.88,1.36,-2.195),(.07,.12,.023),orange,root,.015)
    for xoff in (-.07,0,.07): box('LensFlute',(sx*.66+xoff,1.37,-2.218),(.009,.13,.004),edge,root,.001)
box('SteelBumper',(0,.98,-2.16),(2.04,.20,.26),steel,root,.06)
for sx in (-1,1):
    box('BumperWearPlate',(sx*.78,.985,-2.302),(.34,.12,.016),edge,root,.01)
    rod('BullBarUpright',(sx*.46,1.02,-2.32),(sx*.46,1.31,-2.32),.036,steel,root)
    cyl('FrontTowEye',(sx*.68,.83,-2.15),.075,.055,orange,root,'Z',16)
rod('BullBarTop',(-.46,1.31,-2.32),(.46,1.31,-2.32),.036,steel,root)
box('FrontSkidPlate',(0,.74,-1.98),(.75,.10,.51),edge,root,.03)
# Four independently articulated wheel assemblies. Radius .48 m.
for side,sx in [('L',-1),('R',1)]:
    for axle,z in [('F',-1.40),('R',1.30)]:
        name='Wheel_'+axle+side
        pivot=empty(name,(sx*.94,.49,z),root)
        spin=empty(name+'_Spin',(0,0,0),pivot)
        cyl(name+'_Tire',(0,0,0),.445,.31,rubber,spin,'X',32)
        for sign in (-1,1):
            cyl(name+'_Sidewall',(sign*.149,0,0),.40,.024,rubber,spin,'X',32)
            cyl(name+'_Rim',(sign*.166,0,0),.257,.024,edge,spin,'X',24)
            cyl(name+'_Recess',(sign*.182,0,0),.202,.016,steel,spin,'X',24)
            cyl(name+'_Hub',(sign*.197,0,0),.112,.05,olive,spin,'X',16)
            for j in range(6):
                a=j*math.tau/6
                cyl(name+'_Lug',(sign*.209,math.cos(a)*.15,math.sin(a)*.15),.023,.028,edge,spin,'X',6)
        for j in range(28):
            a=j*math.tau/28
            for row in (-1,1):
                # True 0.49m outer contact radius, matching the animation contract.
                ob=box(name+'_Tread',(row*.083,math.cos(a)*.451,math.sin(a)*.451),(.145,.078,.075),rubber,spin,.009)
                ob.rotation_euler[0]=a
        # Raised arch, attached to body, leaves tire visible.
        pts=[(z-.59,.92),(z-.49,1.11),(z+.45,1.11),(z+.60,.91)]
        for i in range(3):
            rod('WheelArch',(sx*1.04,pts[i][1],pts[i][0]),(sx*1.04,pts[i+1][1],pts[i+1][0]),.065,steel,root)
        box('MudFlap',(sx*.95,.62,z+.48),(.33,.43,.045),rubber,root,.009)
# Rear open workshop bed. Workstations retain a fixed cargo body when deployed.
box('CargoBed',(0,1.03,.79),(1.94,.16,2.55),olive,root,.035)
box('BedRubberDeck',(0,1.125,.79),(1.80,.026,2.42),rubber,root,.008)
box('RearTailgate',(0,1.31,2.04),(1.94,.45,.08),olive,root,.025)
for sx in (-1,1):
    box('UnderbedLocker',(sx*.67,.80,.67),(.48,.38,1.20),olive,root,.03)
    for z in (.24,1.08):
        box('LockerSeam',(sx*.918,.80,z),(.014,.29,.012),steel,root,.001)
        box('LockerLatch',(sx*.928,.88,z+.18),(.025,.065,.12),edge,root,.008)
    for yy in (.65,.95):
        rod('LockerPanelFold',(sx*.916,yy,.10),(sx*.916,yy,1.23),.006,steel,root,vertices=6)
    for zz in (.15,1.19):
        cyl('LockerFastener',(sx*.924,.71,zz),.012,.008,edge,root,'X',8)
    box('TailLamp',(sx*.76,1.04,2.10),(.27,.13,.05),red,root,.015)
    box('RearBumperCap',(sx*.70,.78,2.09),(.52,.16,.20),steel,root,.03)
    for z in (-.30,.64,1.70):
        rod('RackUpright',(sx*.87,1.13,z),(sx*.87,2.28,z),.033,steel,root)
    rod('RackTopRail',(sx*.87,2.28,-.35),(sx*.87,2.28,1.77),.032,steel,root)
for z in (-.35,1.77): rod('RackCrossRail',(-.87,2.28,z),(.87,2.28,z),.032,steel,root)
box('WorkshopBackboard',(-.68,1.68,.78),(.12,.94,1.96),steel,root,.02)
for z in (-.05,.18,.41,.64,.87,1.10,1.33,1.56):
    for y in (1.33,1.47,1.61,1.75,1.89,2.03):
        cyl('PegboardHole',(-.608,y,z),.012,.006,rubber,root,'X',6)
for z,yy in ((-.03,1.74),(.25,1.80),(.55,1.76),(.83,1.80),(1.10,1.74)):
    rod('HangingTool',(-.588,yy-.21,z),(-.588,yy+.11,z),.018,edge,root)
    cyl('ToolHead',(-.575,yy+.12,z),.052,.022,edge,root,'X',8)
box('FixedWorkbench',(0,1.34,.80),(1.12,.065,1.96),edge,root,.018)
box('ToolChest',(-.03,1.56,.15),(.62,.40,.48),orange,root,.028)
for y in (1.43,1.55,1.67):
    box('ToolDrawer',(.288,y,.15),(.014,.085,.40),orange,root,.006)
    rod('DrawerPull',(.31,y,.02),(.31,y,.28),.012,steel,root)
box('StorageCrate',(-.05,1.60,1.25),(.64,.47,.63),canvas,root,.045)
for z in (1.02,1.48): box('CrateStrap',(-.05,1.843,z),(.66,.025,.045),steel,root,.007)
box('RoofRack',(0,2.34,-1.17),(1.83,.08,1.22),steel,root,.02)
for sx in (-1,1): rod('RoofRail',(sx*.87,2.45,-1.75),(sx*.87,2.45,-.60),.025,steel,root)
for z in (-1.75,-.60): rod('RoofEndRail',(-.87,2.45,z),(.87,2.45,z),.025,steel,root)
box('RoofCase',(-.30,2.53,-1.17),(.94,.29,.72),canvas,root,.06)
box('RecoveryCase',(.52,2.50,-1.14),(.43,.25,.66),orange,root,.035)
for x in (-.61,.01): box('RoofCaseBand',(x,2.68,-1.17),(.045,.024,.73),steel,root,.008)
for sx in (-1,1):
    for z in (-.28,1.71): box('RackCornerReflector',(sx*.91,2.24,z),(.06,.10,.09),orange,root,.01)
rod('Exhaust',(-.71,.68,.14),(-.71,.69,1.90),.055,steel,root)
rod('CabAntenna',(.81,2.31,-.65),(.83,2.91,-.62),.007,steel,root,vertices=6)
# Small fasteners communicate assembly without turning the truck into a prop box.
for x in (-.79,-.39,.39,.79):
    cyl('FrontPanelBolt',(x,1.56,-2.115),.017,.014,edge,root,'Z',6)
for x in (-.83,0,.83): cyl('TailgateBolt',(x,1.34,2.09),.02,.013,edge,root,'Z',6)
text_mesh('TailgateFleetStencil','HAVEN  /  07',(0,1.32,2.091),.115,(0,0,1))

# Apply bevels before export; keep every wheel node and material name readable.
bpy.context.view_layer.objects.active=root
bpy.ops.object.select_all(action='DESELECT')
for obj in bpy.context.scene.objects:
    if obj.type=='MESH':
        bpy.context.view_layer.objects.active=obj
        for mod in list(obj.modifiers):
            try: bpy.ops.object.modifier_apply(modifier=mod.name)
            except RuntimeError: pass
        # COLOR_0.r is authored bevel wear. Keep it independent of UVs and animation.
        attribute=obj.data.color_attributes.new(name='VehicleSurfaceMask',type='BYTE_COLOR',domain='CORNER')
        for poly in obj.data.polygons:
            wear=1.0 if poly.material_index==1 else 0.0
            # Mask only, no geometry changes: less dust on running tread than in
            # grooves; sidewalls stay quiet charcoal instead of mottled ochre.
            retention=.12
            if '_Tire' in obj.name: retention=.72
            elif '_Sidewall' in obj.name: retention=.23
            elif '_Tread' in obj.name: retention=.10
            for loop_id in poly.loop_indices: attribute.data[loop_id].color=(wear,retention,1.0,1.0)
            poly.material_index=0
        original_material=obj.data.materials[0]
        obj.data.materials.clear(); obj.data.materials.append(original_material)
        obj.data.color_attributes.active_color=attribute
        obj.select_set(True)
# Record actual post-bevel interior bounds before material batching loses names.
seat_contract=[]
instrument_contract=[]
def game_point(v): return [v.x,v.z,-v.y]
for ob in bpy.context.scene.objects:
    if ob.type!='MESH': continue
    if not (ob.get('seat_contract') or ob.name.startswith(('Instrument','Speed','PassengerVent'))): continue
    points=[game_point(ob.matrix_world@v.co) for v in ob.data.vertices]
    record={'name':ob.name,'bounds':[[min(p[k] for p in points) for k in range(3)],[max(p[k] for p in points) for k in range(3)]]}
    if ob.get('seat_contract'): seat_contract.append(record)
    else: instrument_contract.append(record)
# Batch by material within each articulation group: typically < 60 draw surfaces.
parents=[root]+[o for o in bpy.context.scene.objects if o.name.endswith('_Spin')]
for par in parents:
    groups={}
    for obj in list(par.children):
        if obj.type=='MESH': groups.setdefault(obj.data.materials[0].name,[]).append(obj)
    for material_name, objs in groups.items():
        bpy.ops.object.select_all(action='DESELECT')
        for obj in objs: obj.select_set(True)
        bpy.context.view_layer.objects.active=objs[0]
        if len(objs)>1: bpy.ops.object.join()
        objs[0].name=par.name+'_'+material_name.replace(' ','_')
root.select_set(True)
bpy.ops.export_scene.gltf(filepath=os.path.join(OUT,'expedition_truck.glb'),export_format='GLB',use_selection=False,export_yup=True,export_apply=False,export_cameras=False,export_lights=False,export_vertex_color='ACTIVE')
make_original_surface_texture()
triangles=sum(sum(len(p.vertices)-2 for p in o.data.polygons) for o in bpy.context.scene.objects if o.type=='MESH')
with open(os.path.join(OUT,'expedition_truck.glb'),'rb') as f: glb=f.read()
with open(os.path.join(OUT,'vehicle_surface_noise.png'),'rb') as f: texture_sha256=hashlib.sha256(f.read()).hexdigest()
glb_json=json.loads(glb[20:20+struct.unpack_from('<I',glb,12)[0]])
with open(os.path.join(OUT,'asset_manifest.json'),'w',encoding='utf-8') as f:
    json.dump({'asset':'expedition_truck.glb','revision':'0.1.24-candidate','original':True,'provenance':'Original procedural project artwork and texture, including upholstered seat inserts and bolsters, instrument bezels and ticks, single-layer glazing, service panels and original wheel geometry; no third-party imagery or model inputs.','units':'metres','forward':'-Z','triangles':triangles,'mesh_count':len(glb_json['meshes']),'material_count':len(glb_json['materials']),'surface_count':sum(len(m['primitives']) for m in glb_json['meshes']),'glb_bytes':len(glb),'glb_sha256':hashlib.sha256(glb).hexdigest(),'previous_budget':{'revision':'0.1.23','triangles':35792,'meshes':28,'materials':12,'surfaces':28,'glb_bytes':2391412},'texture':{'file':'vehicle_surface_noise.png','sha256':texture_sha256,'size':[512,512],'channels':{'R':'multiscale grime','G':'micro grain','B':'reserved sparse scratches (not used for broad color)'},'seed':294107,'source':'generated by make_original_surface_texture, no photographic inputs'},'vertex_colors':'COLOR_0.r = bevel wear; COLOR_0.g = rubber dust retention (.10 tread/.23 sidewall/.72 groove); RGB is mask data, not albedo','wheel_radius':.49,'wheel_pivots':['Wheel_FL','Wheel_FR','Wheel_RL','Wheel_RR'],'spins':['Wheel_FL_Spin','Wheel_FR_Spin','Wheel_RL_Spin','Wheel_RR_Spin'],'interior_contract':{'seat_parts':seat_contract,'instrument_parts':instrument_contract,'instrument_max_z':-1.624,'steering_center':[-.43,1.64,-1.41],'steering_ring_unchanged':True},'notes':'Original mesh bounds and every wheel vertex/pivot are preserved. Triplanar road film is confined to sills/underbody; matte rubber, dielectric paint and clear glass have separate responses. No additional material or draw surfaces.'},f,ensure_ascii=False,indent=2)
print('VEHICLE_EXPORTED triangles='+str(triangles))
if args.preview:
    scene=bpy.context.scene
    scene.render.engine='CYCLES'; scene.cycles.samples=24
    scene.cycles.use_denoising=True
    scene.render.resolution_x=1024; scene.render.resolution_y=1024; scene.render.resolution_percentage=100
    scene.world.color=(.24,.24,.24)
    ground=mat('Preview ground',(.075,.085,.09),.1,.8)
    box('PreviewFloor',(0,-.07,0),(200,.1,200),ground)
    def area(name,location,energy,size):
        data=bpy.data.lights.new(name,'AREA'); data.energy=energy; data.shape='DISK'; data.size=size
        ob=bpy.data.objects.new(name,data); bpy.context.collection.objects.link(ob); ob.location=cv(location)
        ob.rotation_euler=(Vector(cv((0,1,0)))-ob.location).to_track_quat('-Z','Y').to_euler()
    area('Key',(4,7,-4),1800,5)
    area('Fill',(-4,4,-1),1200,4)
    area('Rim',(1,6,5),2200,3)
    bpy.ops.object.camera_add(location=cv((6.0,4.3,-6.6)))
    camera=bpy.context.object; camera.rotation_euler=(Vector(cv((0,1.3,0)))-camera.location).to_track_quat('-Z','Y').to_euler()
    camera.data.type='ORTHO'; camera.data.ortho_scale=6.2; scene.camera=camera
    scene.render.filepath=os.path.join(OUT,'preview_front.png')
    bpy.ops.render.render(write_still=True)
