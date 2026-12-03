"""Color-only UV triangle transfer using copied arrays after UV-layer edits.
This is an asset-pipeline remap of the licensed source pixels, not image synthesis.
No lighting, normal, AO, or shading information participates in the export.
"""
import bpy, numpy as np

def export_head_atlas(mesh, source_uv_coordinates, target_uv_coordinates, source_image, output, size=2048):
    source=np.empty(len(source_image.pixels),dtype=np.float32)
    source_image.pixels.foreach_get(source)
    sw,sh=source_image.size
    source=source.reshape((sh,sw,4))
    old=np.array(source_uv_coordinates,dtype=np.float64)
    new=np.array(target_uv_coordinates,dtype=np.float64)
    result=np.zeros((size,size,4),dtype=np.float32);result[:,:,3]=1
    valid=np.zeros((size,size),dtype=bool)
    mesh.calc_loop_triangles()
    triangles=0
    for triangle in mesh.loop_triangles:
        indices=list(triangle.loops);uv=new[indices];original=old[indices]
        edge1=uv[1]-uv[0];edge2=uv[2]-uv[0]
        det=edge1[0]*edge2[1]-edge1[1]*edge2[0]
        if abs(det)<1e-12:continue
        lo=np.maximum(0,np.floor(uv.min(axis=0)*size-.5).astype(int))
        hi=np.minimum(size-1,np.ceil(uv.max(axis=0)*size-.5).astype(int))
        if np.any(hi<lo):continue
        yy,xx=np.mgrid[lo[1]:hi[1]+1,lo[0]:hi[0]+1]
        dx=(xx+.5)/size-uv[0,0];dy=(yy+.5)/size-uv[0,1]
        b=(dx*edge2[1]-dy*edge2[0])/det
        c=(edge1[0]*dy-edge1[1]*dx)/det;a=1-b-c
        inside=(a>=-1e-8)&(b>=-1e-8)&(c>=-1e-8)
        if not inside.any():continue
        u=a*original[0,0]+b*original[1,0]+c*original[2,0]
        v=a*original[0,1]+b*original[1,1]+c*original[2,1]
        sx=np.clip(u*sw-.5,0,sw-1);sy=np.clip(v*sh-.5,0,sh-1)
        x0=sx.astype(int);y0=sy.astype(int);x1=np.minimum(x0+1,sw-1);y1=np.minimum(y0+1,sh-1)
        wx=(sx-x0)[:,:,None];wy=(sy-y0)[:,:,None]
        color=(source[y0,x0]*(1-wx)+source[y0,x1]*wx)*(1-wy)+(source[y1,x0]*(1-wx)+source[y1,x1]*wx)*wy
        result[yy[inside],xx[inside]]=color[inside];valid[yy[inside],xx[inside]]=True;triangles+=1
    mapped=int(valid.sum())
    # Eight texels of edge padding, generated only from neighboring valid head pixels.
    for _ in range(8):
        accum=np.zeros_like(result);count=np.zeros((size,size),dtype=np.float32)
        for dy,dx in [(0,1),(0,-1),(1,0),(-1,0)]:
            mask=np.roll(valid,(dy,dx),(0,1));accum+=np.roll(result,(dy,dx),(0,1))*mask[:,:,None];count+=mask
        expanded=(~valid)&(count>0)
        result[expanded]=accum[expanded]/count[expanded,None];valid|=expanded
    result[~valid]=np.array([.0,.0,.0,1],dtype=np.float32)
    result[:,:,3]=1
    image=bpy.data.images.new('SurvivorHeadAtlas',width=size,height=size,alpha=False)
    image.colorspace_settings.name=source_image.colorspace_settings.name
    image.pixels.foreach_set(result.ravel());image.filepath_raw=str(output/'head_atlas.png');image.file_format='PNG';image.save()
    return image,{'method':'UV barycentric bilinear source-pixel transfer','triangles_mapped':triangles,'mapped_pixels':mapped,'image_size':[size,size],'edge_padding_pixels':8,'source_colorspace':source_image.colorspace_settings.name}
