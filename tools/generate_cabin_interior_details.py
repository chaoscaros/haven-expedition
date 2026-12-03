"""Complete room furnishings, executed inside generate_cabin_interior.py.

All positions are HearthHouse-local metres. Static meshes only. The assembled
furniture keeps the agreed collisions; the moved cupboard has an explicit hull.
"""

for key,color,metal,rough in [
    ('paint',(.37,.42,.40),0,.71),
    ('curtain',(.50,.49,.41),0,.94),
    ('curtain_border',(.18,.26,.28),0,.92),
    ('rug',(.28,.27,.22),0,.97),
    ('enamel',(.66,.65,.54),.12,.27),
]:
    m=bpy.data.materials.new(key);m.use_nodes=True;m.diffuse_color=(*color,1)
    p=m.node_tree.nodes.get('Principled BSDF');p.inputs['Base Color'].default_value=(*color,1)
    p.inputs['Metallic'].default_value=metal;p.inputs['Roughness'].default_value=rough
    palette[key]=m

# Move the provisions together, preserving their shelf heights. The former
# metal shelf intersected the work desk and extended through the side wall.
for o in list(root.children):
    if o.get('region')=='shelf':
        o.location.x-=4.35
        o.location.y+=.60

# Closed fitted bed carcass: old collider is still a solid storage bed.
timber('Solid fitted bed carcass',(-3.4,.30,-2.4),(2.4,.6,1.4),'bed',2)
# The familiar table gains joinery, lower apron and a visibly thick top. All
# parts stay in its original x/z footprint and below the existing top height.
for i in range(4):
    timber('Desk joined tabletop plank',(2.4, .94,-2.913+i*.275),(2.8,.16,.272),'desk_body',i)
for x in [1.224,3.576]:
    for z in [-2.896,-2.104]:
        timber('Desk tapered square leg',(x,.455,z),(.115,.91,.115),'desk_body',1)
        box('Desk leg metal shoe',(x,.14,z),(.125,.10,.125),'iron',.009,'desk_body')
for z in [-2.936,-2.064]:timber('Desk mortised long apron',(2.4,.79,z),(2.52,.20,.07),'desk_body',2)
for x in [1.19,3.61]:timber('Desk short apron',(x,.79,-2.5),(.07,.20,.84),'desk_body',1)
# One shallow drawer under the writing position, flush with the apron.
box('Desk drawer recessed face',(2.4,.785,-2.018),(.83,.15,.035),'paint',.012,'desk_body')
for x in [2.29,2.51]:rod('Desk pull stud',(x,.79,-1.997),(x,.79,-1.975),.012,'hardware','desk_body',10)
rod('Desk drawer handle',(2.29,.79,-1.973),(2.51,.79,-1.973),.011,'hardware','desk_body',12)
# Stool tucked under the desk; never introduces a new footprint in the aisle.
box('Tucked stool seat',(2.4,.53,-2.31),(.55,.07,.55),'leather',.045,'desk_body')
for x in [2.20,2.60]:
    for z in [-2.51,-2.11]:timber('Stool turned square leg',(x,.29,z),(.055,.49,.055),'desk_body',2)
box('Diary page block',(2.4,1.045,-2.5),(.65,.068,.45),'paper',.006,'desk')
box('Old enamel provision tin',(3.05,1.18,-2.6),(.28,.32,.24),'enamel',.017,'desk')

# A small domestic cupboard with panel doors and two open shelves. Rear-centre
# placement leaves both windows and the direct door-to-room route clear.
cx=-.25;cz=-3.40
for x in [cx-.86,cx+.86]:
    timber('Cupboard side', (x,1.13,cz),(.075,2.08,.72),'cabinet',1)
timber('Cupboard back',(cx,1.15,cz-.34),(1.70,2.04,.04),'cabinet',0)
for y in [.15,1.00,1.80,2.16]:
    timber('Cupboard shelf',(cx,y,cz),(1.80,.08,.72),'cabinet',2)
timber('Cupboard crown',(cx,2.22,cz),(1.91,.085,.80),'cabinet',3)
for x in [cx-.84,cx+.84]:
    box('Painted cupboard front stile',(x,1.14,cz+.365),(.07,2.10,.052),'paint',.009,'cabinet')
for x in [cx-.42,cx+.42]:
    box('Recessed lower door',(x,.56,cz+.350),(.77,.72,.038),'paint',.012,'cabinet')
    for dx in [-.33,.33]:box('Door applied stile',(x+dx,.56,cz+.380),(.045,.68,.025),'paint',.007,'cabinet')
    for y in [.24,.88]:box('Door applied rail',(x,y,cz+.380),(.67,.045,.025),'paint',.007,'cabinet')
    knob_x=x+(.27 if x<cx else -.27)
    rod('Cupboard brass knob stem',(knob_x,.73,cz+.39),(knob_x,.73,cz+.42),.013,'hardware','cabinet',12)
    rod('Cupboard brass knob',(knob_x,.73,cz+.42),(knob_x,.73,cz+.441),.026,'hardware','cabinet',16)
for x in [cx-.80,cx+.80]:
    for z in [cz-.27,cz+.27]:timber('Cupboard low foot',(x,.12,z),(.12,.10,.12),'cabinet',1)
# Provision tins occupy the upper left bay, complementing the moved boots and
# bottles; they stop short of the existing split wood on the right.
for i in range(3):
    x=cx-.59+i*.22
    lathe('Enamel food tin',(x,1.84,cz+.08),[(.085,0),(.089,.012),(.089,.26),(.092,.273)],'enamel','cabinet',16)
    rod('Food tin rolled lid',(x,2.112,cz+.08),(x,2.119,cz+.08),.094,'hardware','cabinet',16)

# Shared orthonormal window frame; depth is positive towards the room.
# No alpha cloth: modelling the actual thickness avoids sorting artefacts.
def window_point(center,right,inward,u,y,d):
    return (center[0]+right[0]*u+inward[0]*d,y,center[2]+right[2]*u+inward[2]*d)

def window_box(name,center,right,inward,u,y,d,size,key):
    p=window_point(center,right,inward,u,y,d)
    dims=size if abs(right[0])>.5 else (size[2],size[1],size[0])
    return box(name,p,dims,key,.008,'windows')

for wi,(center,right,inward,width) in enumerate([
    ((-3.05,0,3.815),(1,0,0),(0,0,-1),2.65),
    (( 3.05,0,3.815),(1,0,0),(0,0,-1),2.65),
    ((-4.815,0,0),(0,0,1),(1,0,0),2.60),
    (( 4.815,0,0),(0,0,1),(-1,0,0),2.60),
]):
    h=width*.5
    # Three stepped layers give the trim a machined profile and real reveal.
    for side in [-1,1]:
        for offset,thick,depth in [(0,.095,.045),(.065,.033,.078)]:
            window_box('Profiled interior window stile',center,right,inward,side*(h+.04+offset),1.66,depth,(thick,1.70,.055),'paint')
    for y in [.855,2.465]:
        window_box('Profiled interior window rail',center,right,inward,0,y,.055,(width+.22,.10,.065),'paint')
    window_box('Window ledge rounded nose',center,right,inward,0,.815,.105,(width+.31,.075,.26),'paint')
    window_box('Window lower apron',center,right,inward,0,.744,.028,(width+.12,.065,.06),'paint')
    a=window_point(center,right,inward,-h-.24,2.67,.22)
    b=window_point(center,right,inward,h+.24,2.67,.22)
    rod('Curtain dark iron pole',a,b,.014,'iron','windows',12)
    for side in [-1,1]:
        rod('Curtain wall bracket',window_point(center,right,inward,side*(h+.11),2.65,0),window_point(center,right,inward,side*(h+.11),2.65,.24),.014,'hardware','windows',10)
        # Tied curtains narrow around y=1.05, fan towards the hem, and stay
        # above floor. Outer edge is safely inside room walls on front windows.
        vv=[];ff=[];rows=18;cols=12
        for j in range(rows+1):
            v=j/rows;y=.49+v*2.11
            tuck=math.exp(-((y-1.12)/.28)**2)
            panel_width=.52-.26*tuck
            inner=h-.22-panel_width*.5
            for k in range(cols+1):
                u=k/cols
                xx=side*(inner+u*panel_width)
                depth=.205+(.042-.020*tuck)*math.sin(u*math.pi*10+v*.5)
                yy=y+.013*math.sin(u*math.pi*4)*(1-v)
                vv.append(window_point(center,right,inward,xx,yy,depth))
        for j in range(rows):
            for k in range(cols):
                a=j*(cols+1)+k;face=(a,a+1,a+cols+2,a+cols+1)
                # Normal orientation varies per wall; cloth is double sided.
                ff.append(face)
        o=mesh('Tailored gathered curtain',vv,ff,'curtain','windows',smooth=True)
        sol=o.modifiers.new('Opaque cloth thickness','SOLIDIFY');sol.thickness=.004
        for k in [0,cols]:tube('Curtain stitched vertical hem',[vv[j*(cols+1)+k] for j in range(rows+1)],.004,'curtain_border','windows')
        for j in [1,3]:tube('Curtain woven lower border',[vv[j*(cols+1)+k] for k in range(cols+1)],.010,'curtain_border','windows')
        for k in range(0,cols+1,3):
            p=vv[rows*(cols+1)+k]
            rod('Curtain sewn hanging tab',p,(p[0],2.67,p[2]),.012,'curtain','windows',8)
        # A tangible tie band follows the gathered cloth rather than hovering.
        j=5;tube('Curtain tie-back band',[vv[j*(cols+1)+k] for k in range(cols+1)],.014,'curtain_border','windows')

# A flat woven rug breaks up the large floor without becoming a false obstacle.
box('Bound wool floor runner',(0,.102,.38),(1.65,.018,2.55),'rug',.008,'rug')
for x in [-.77,.77]:box('Runner long border',(x,.112,.38),(.043,.003,2.43),'curtain_border',.001,'rug')
for z in [-.83,1.59]:box('Runner end border',(0,.112,z),(1.52,.003,.043),'linen',.001,'rug')
# Sparse long threads create the cloth silhouette, without fine aliasing noise.
for i in range(24):
    x=-.75+i*1.50/23
    for z in [-.92,1.68]:rod('Runner knotted fringe',(x,.102,z),(x+.009,.10,z+(.045 if z>0 else -.045)),.003,'linen','rug',5)

# Interior sill objects on the right front window: broad glazed ceramic form
# and a restrained dry branch silhouette, away from doors and the stove.
lathe('Glazed stoneware vase',(3.74,.858,3.70),[(.07,0),(.11,.04),(.105,.19),(.053,.255),(.046,.29)],'enamel','windows',20)
for dx,dz,hh in [(-.07,0,.49),(.05,.025,.62),(0,-.04,.55)]:
    rod('Dried stem',(3.74,1.08,3.70),(3.74+dx,1.08+hh,3.70+dz),.004,'wood','windows',6)
    for sign in [-1,1]:rod('Dried twig',(3.74+dx*.65,1.08+hh*.65,3.70+dz*.65),(3.74+dx+sign*.07,1.08+hh*.83,3.70+dz+.025),.0025,'wood','windows',5)
