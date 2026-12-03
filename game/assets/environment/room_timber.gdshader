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
// Fixed authored furniture: broad contact darkening has no extra draw calls
// or shadow lights. This is a material treatment, not a dynamic shadow.
float contact(vec2 p, vec2 center, vec2 half_size, float spread) {
 vec2 q=abs(p-center)-half_size;
 float d=length(max(q,vec2(0.0)))+min(max(q.x,q.y),0.0);
 return 1.0-smoothstep(-0.05,spread,d);
}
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
 if(finish==1) tone=mix(vec3(0.35,0.40,0.37),srgb*vec3(1.15,1.12,1.02),0.22);
 if(finish==2) tone=mix(vec3(0.66,0.65,0.59),srgb*1.18,0.17);
 if(finish==3) tone=mix(vec3(0.40,0.44,0.39),srgb*vec3(1.26,1.20,1.08),0.20);
 float width_aa=max(fwidth(metre.x/board_width),0.004);
 float seam=1.0-smoothstep(0.006,0.006+width_aa,min(across,1.0-across));
 float end_coordinate=fract(metre.y/3.4+mod(board,3.0)*0.3333);
 float end_aa=max(fwidth(metre.y/3.4),0.0008);
 float end_seam=horizontal?1.0-smoothstep(0.0008,0.0008+end_aa,min(end_coordinate,1.0-end_coordinate)):0.0;
 float seam_contrast=finish==3?0.0:(finish==2?0.10:0.28);
 tone*=1.0-max(seam,end_seam)*seam_contrast;
 if(finish==0 && horizontal) {
  float wall_distance=min(4.85-abs(p_world.x),3.85-abs(p_world.z));
  // The doorway stays free of a dark strip across the threshold.
  if(p_world.z>3.35 && abs(p_world.x)<1.10) wall_distance=1.0;
  float occlusion=0.19*(1.0-smoothstep(0.03,0.42,wall_distance));
  occlusion=max(occlusion,0.25*contact(p_world.xz,vec2(-3.4,-2.4),vec2(1.16,0.66),0.32));
  occlusion=max(occlusion,0.20*contact(p_world.xz,vec2(-0.25,-3.37),vec2(0.88,0.30),0.25));
  occlusion=max(occlusion,0.08*contact(p_world.xz,vec2(2.4,-2.5),vec2(1.34,0.50),0.40));
  tone*=1.0-occlusion;
 }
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
