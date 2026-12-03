shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled;
// A dry, compacted gravel lane. Only the feathered shoulders are translucent;
// terrain/collision topology remains the original road ribbon.
uniform sampler2D gravel_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D gravel_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D gravel_rough : filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 world_position;
varying vec3 world_normal;
void vertex() {
 world_position=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;
 world_normal=normalize(MODEL_NORMAL_MATRIX*NORMAL);
}
void fragment() {
 vec2 p=world_position.xz;
 vec3 scan=texture(gravel_color,p*0.44).rgb;
 float grains=dot(scan,vec3(0.299,0.587,0.114));
 // World-space variation breaks the ruler-straight painted tracks without
 // changing where the actual drivable road or contact surface is located.
 float patch=sin(p.x*0.23+p.y*0.11)*sin(p.y*0.19-p.x*0.07);
 float shoulder=abs(UV.x*2.0-1.0);
 float track=abs(abs(UV.x-0.5)-0.205-patch*0.025);
 float rut=1.0-smoothstep(0.032,0.087,track+(grains-0.45)*0.045);
 float worn=0.60+0.20*sin(p.x*0.41-p.y*0.31)+patch*0.12;
 float compacted=rut*worn;
 // The source scan is warm; a neutral mineral component keeps the lane from
 // reading as an orange painted ribbon across the surrounding cold soil.
 vec3 mineral=mix(scan,vec3(grains),0.48);
 vec3 dry=mineral*vec3(0.51,0.53,0.51);
 vec3 pressed=mineral*vec3(0.44,0.46,0.44);
 ALBEDO=mix(dry,pressed,compacted)*(0.97+patch*0.055);
 // No water film is present. Damp wheel tracks stay rough enough that the
 // sky reflection cannot wash them into a broad white stripe at grazing angles.
 ROUGHNESS=0.96-compacted*0.10;
 SPECULAR=0.12+compacted*0.035;
 float near_detail=1.0-smoothstep(14.0,30.0,length(VERTEX));
 if(near_detail>0.01) {
  float rough=texture(gravel_rough,p*0.44).r;
  ROUGHNESS=clamp(ROUGHNESS+(rough-0.7)*0.10*near_detail,0.83,1.0);
  vec3 n=normalize(world_normal);
  vec3 t=normalize(vec3(1.0,-n.x/max(n.y,0.1),0.0));
  vec3 b=normalize(cross(t,n));
  vec3 relief=texture(gravel_normal,p*0.44).rgb*2.0-1.0;
  float strength=mix(0.45,0.22,compacted)*near_detail;
  NORMAL=normalize((VIEW_MATRIX*vec4(t*relief.x*strength+b*relief.y*strength+n*max(relief.z,0.65),0.0)).xyz);
 }
 float grain_edge=(grains-0.48)*0.25+patch*0.045;
 ALPHA=1.0-smoothstep(0.70,1.0,shoulder+grain_edge);
}
