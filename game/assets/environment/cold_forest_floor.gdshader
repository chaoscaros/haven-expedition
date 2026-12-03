shader_type spatial;
// Two albedo reads at distance, plus one packed normal/roughness read nearby.
// COLOR is a static terrain control map (moss / gravel / frost tendency / road),
// independent of photographic colour. One cheap interpolated hash breaks frost
// into world-space islands; it is not thresholded from the 10m triangle grid.
uniform sampler2D forest_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D gravel_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D forest_detail : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 world_position;
varying vec3 world_normal;

float patch_hash(vec2 p) {
 vec3 q=fract(vec3(p.x,p.y,p.x)*0.1031);
 q+=dot(q,q.yzx+33.33);
 return fract((q.x+q.y)*q.z);
}

float frost_islands(vec2 p) {
 vec2 cell=floor(p);
 vec2 blend=fract(p);
 blend=blend*blend*(3.0-2.0*blend);
 return mix(mix(patch_hash(cell),patch_hash(cell+vec2(1.0,0.0)),blend.x),
            mix(patch_hash(cell+vec2(0.0,1.0)),patch_hash(cell+vec2(1.0,1.0)),blend.x),blend.y);
}

float yard_apron(vec2 p,float irregularity) {
 // Cleared service/parking pad beside the existing road. Material only: the
 // original flat physical grade, construction space and wheel contact remain.
 vec2 d=abs(p-vec2(6.0,3.0))-vec2(5.3,8.0);
 float edge=length(max(d,vec2(0.0)))+min(max(d.x,d.y),0.0);
 return 1.0-smoothstep(-0.3,1.35,edge+irregularity*0.75);
}

void vertex() {
 world_position=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;
 world_normal=normalize(MODEL_NORMAL_MATRIX*NORMAL);
}

void fragment() {
 vec2 uv=world_position.xz*0.42;
 vec3 litter=texture(forest_color,uv).rgb;
 vec3 stone=texture(gravel_color,world_position.xz*0.52).rgb;
 // Compatibility executes user material code in sRGB, then converts ALBEDO
 // to linear in scene.glsl. Normalize this mask calculation to sRGB in every
 // renderer instead of applying a linear 0.13 threshold to a ~0.4 scan.
 if(!OUTPUT_IS_SRGB) {
  litter=pow(max(litter,vec3(0.0)),vec3(1.0/2.2));
  stone=pow(max(stone,vec3(0.0)),vec3(1.0/2.2));
 }
 float grain=dot(litter,vec3(0.299,0.587,0.114));
 float moss=smoothstep(0.20,0.86,COLOR.r+(grain-0.42)*0.8);
 float gravel=smoothstep(0.18,0.92,COLOR.g+(grain-0.42)*0.9);
 float island=frost_islands(world_position.xz*0.115+vec2(18.4,-9.1));
 float apron=yard_apron(world_position.xz,island-0.5);
 gravel=max(gravel,apron);
 moss*=1.0-apron;
 float frost=smoothstep(0.63,0.84,island+(grain-0.42)*0.55)*(1.0-COLOR.a*0.94);
 frost*=0.86+COLOR.b*0.14;
 frost*=1.0-apron*0.9;
 float damp=(1.0-moss)*(1.0-gravel)*(1.0-frost);
 vec3 organic=litter*mix(vec3(0.64,0.70,0.67),vec3(0.56,0.66,0.48),moss*0.48);
 organic*=(1.0-damp*0.10)*mix(0.93,1.07,island);
 // The scanned gravel remains warm grey; small frost patches sit over its relief.
 float mineral=dot(stone,vec3(0.299,0.587,0.114));
 vec3 gravel_tone=mix(stone,vec3(mineral),0.35)*vec3(0.54,0.55,0.51);
 vec3 surface=mix(organic,gravel_tone,max(gravel*0.66,apron*0.92));
 vec3 frost_color=vec3(0.34,0.40,0.42)*clamp(grain/0.42,0.78,1.10);
 ALBEDO=mix(surface,frost_color,frost*0.50);
 if(!OUTPUT_IS_SRGB) ALBEDO=pow(ALBEDO,vec3(2.2));
 ROUGHNESS=mix(0.96,0.84,damp);
 ROUGHNESS=mix(ROUGHNESS,0.98,frost);
 SPECULAR=mix(0.12,0.17,damp);
 float near_detail=1.0-smoothstep(17.0,40.0,length(VERTEX));
 if(near_detail>0.01) {
  vec4 detail=texture(forest_detail,uv);
  ROUGHNESS=clamp(ROUGHNESS+(detail.a-0.7)*0.10*near_detail,0.80,1.0);
  vec3 n=normalize(world_normal);
  vec3 t=normalize(vec3(1.0,-n.x/max(n.y,0.1),0.0));
  vec3 b=normalize(cross(t,n));
  vec3 relief=detail.rgb*2.0-1.0;
  float relief_strength=mix(0.56,0.24,frost)*mix(1.0,0.65,gravel)*near_detail;
  NORMAL=normalize((VIEW_MATRIX*vec4(t*relief.x*relief_strength+b*relief.y*relief_strength+n*max(relief.z,0.6),0.0)).xyz);
 }
}
