"""Sparse, directional cloth compression on existing skinned vertices.
No new seam objects, body-wide noise, baked lighting, or production writes.
All geometry is authored in the anatomical bind pose and deforms with its skin.
"""
import bpy, math, json
from mathutils import Vector

def ridge(distance, width):
    q=distance/width
    return math.exp(-.5*q*q)-.38*math.exp(-.5*(q/1.9)**2)
def smoothstep(low,high,value):
    t=max(0,min(1,(value-low)/(high-low)))
    return t*t*(3-2*t)
def apply_directional_folds(arm):
    bones=arm.data.bones
    records={}
    for name in ('JacketFull','FPArms','PantsLower'):
        ob=bpy.data.objects[name];changed=0;maximum=0.0
        for v in ob.data.vertices:
            point=v.co.copy();amount=0.0
            if name in ('JacketFull','FPArms'):
                for side in ('L','R'):
                    shoulder=bones['UpperArm_'+side].head_local
                    elbow=bones['Forearm_'+side].head_local
                    wrist=bones['Hand_'+side].head_local
                    upper=(elbow-shoulder).normalized();lower=(wrist-elbow).normalized()
                    axis=(upper+lower).normalized();inside=(lower-upper).normalized();across=axis.cross(inside).normalized()
                    d=point-elbow;a=d.dot(axis);r=d.dot(inside);s=d.dot(across)
                    mask=smoothstep(.004,.035,r)*math.exp(-(s/.055)**4)*math.exp(-(a/.075)**4)
                    # Two asymmetric compression folds at the inside elbow.
                    amount+=mask*(.0048*ridge(a+.024+s*.27,.010)-.0036*ridge(a-.018-s*.16,.014))
                    # A rolled cuff and one short gather above it, away from the palm.
                    w=point-wrist;along=w.dot(lower);radius=(w-lower*along).length
                    cuff_mask=math.exp(-((radius-.035)/.017)**4)*math.exp(-((along+.026)/.038)**4)
                    amount+=cuff_mask*(.0018*ridge(along+.021,.006)-.0011*ridge(along+.044,.008))
                if name=='JacketFull':
                    side_mask=smoothstep(.105,.158,abs(point.x))*math.exp(-((point.z-1.06)/.125)**4)*math.exp(-(point.y/.13)**4)
                    # Waist side folds follow fabric pulled toward the hip and pocket.
                    amount+=side_mask*(.0038*ridge(point.z-1.074+.33*point.y,.011)-.0027*ridge(point.z-.995-.28*point.y,.014))
            else:
                for side in ('L','R'):
                    hip=bones['Thigh_'+side].head_local;knee=bones['Shin_'+side].head_local;ankle=bones['Foot_'+side].head_local
                    axis=((knee-hip).normalized()+(ankle-knee).normalized()).normalized()
                    back=Vector((0,-1,0));back=(back-axis*axis.dot(back)).normalized();across=axis.cross(back).normalized()
                    d=point-knee;a=d.dot(axis);r=d.dot(back);s=d.dot(across)
                    mask=smoothstep(.005,.033,r)*math.exp(-(s/.052)**4)*math.exp(-(a/.080)**4)
                    # Two low folds on the knee back; front silhouette remains smooth.
                    amount+=mask*(.0043*ridge(a+.022+s*.18,.013)-.0031*ridge(a-.024-s*.12,.016))
                    front_mask=smoothstep(.005,.033,-r)*math.exp(-(s/.065)**4)*math.exp(-(a/.105)**4)
                    amount+=front_mask*(.0048*ridge(a+.061+s*.20,.016)-.0037*ridge(a-.048-s*.18,.014))
            amount=max(-.005,min(.005,amount))
            if abs(amount)>.00005:
                v.co+=v.normal*amount;changed+=1;maximum=max(maximum,abs(amount))
        ob.data.update()
        records[name]={'changed_vertices':changed,'max_displacement_m':maximum,'triangles':sum(len(p.vertices)-2 for p in ob.data.polygons)}
    return records
