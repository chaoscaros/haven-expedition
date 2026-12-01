shader_type spatial;
// Metre-sized boards cut from individual planks in the existing CC0 scan.
// The room's new surfaces do not inherit the world's triplanar square tiling.
uniform sampler2D wood_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D wood_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D wood_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform int finish = 0; // floor / lower wall / ceiling / trim
uniform float board_width = 0.19;
varying vec3 p_world;
varying vec3 n_world;
void vertex() {
 p_world=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz-vec3(-12.0,0.0,-12.0);
 n_world=normalize(MODEL_NORMAL_MATRIX*NORMAL);
}
void fragment() {
 vec3 n=normalize(n_world);
 bool horizontal=abs(n.y)>0.65;
 bool side=abs(n.x)>0.65;
 vec2 metre=horizontal?p_world.xz:(side?p_world.zy:p_world.xy);
 float board=floor(metre.x/board_width);
 float across=fract(metre.x/board_width);
 float lane=mod(board,8.0);
 float shift=fract(board*0.6180339)*0.82;
 vec2 uv=vec2(0.075+lane*0.111+across*0.083,metre.y/3.4+shift);
 // A rail/rafter is one continuous piece. Its own box UV follows the piece
 // through rotations instead of slicing it into world-space board-width blocks.
 if(finish==3) uv=vec2(0.42+UV.x*0.07,UV.y*1.7);
 vec3 timber=texture(wood_color,uv).rgb;
 vec3 srgb=OUTPUT_IS_SRGB?timber:pow(max(timber,vec3(0.0)),vec3(1.0/2.2));
 vec3 tone=srgb*vec3(1.10,1.05,0.94);
 if(finish==1) tone=srgb*vec3(1.32,1.22,1.06);
 if(finish==2) tone=mix(vec3(0.57,0.58,0.52),srgb*1.18,0.26);
 if(finish==3) tone=mix(vec3(0.43,0.46,0.40),srgb*vec3(1.26,1.20,1.08),0.28);
 float width_aa=max(fwidth(metre.x/board_width),0.004);
 float seam=1.0-smoothstep(0.006,0.006+width_aa,min(across,1.0-across));
 float end_coordinate=fract(metre.y/3.4+mod(board,3.0)*0.3333);
 float end_aa=max(fwidth(metre.y/3.4),0.0008);
 float end_seam=horizontal?1.0-smoothstep(0.0008,0.0008+end_aa,min(end_coordinate,1.0-end_coordinate)):0.0;
 float seam_contrast=finish==3?0.0:(finish==2?0.10:0.28);
 tone*=1.0-max(seam,end_seam)*seam_contrast;
 ALBEDO=OUTPUT_IS_SRGB?tone:pow(max(tone,vec3(0.0)),vec3(2.2));
 ROUGHNESS=clamp(texture(wood_roughness,uv).r*0.22+0.61,0.65,0.95);
 if(finish==2) ROUGHNESS=0.91;
 SPECULAR=0.18;
 vec3 relief=texture(wood_normal,uv).rgb*2.0-1.0;
 vec3 tangent=side?vec3(0.0,0.0,1.0):vec3(1.0,0.0,0.0);
 tangent=normalize(tangent-n*dot(n,tangent));
 vec3 bitangent=normalize(cross(tangent,n));
 NORMAL=normalize((VIEW_MATRIX*vec4(n*max(relief.z,0.8)+tangent*relief.x*0.15+bitangent*relief.y*0.15,0.0)).xyz);
}
