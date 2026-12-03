shader_type spatial;
uniform sampler2D wear_map : filter_linear_mipmap, repeat_enable;
uniform sampler2D wallpaper : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 p_world;
varying vec3 n_world;
void vertex() {
 p_world=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz-vec3(-12.0,0.0,-12.0);
 n_world=normalize(MODEL_NORMAL_MATRIX*NORMAL);
}
void fragment() {
 vec2 plane=abs(n_world.x)>0.5?p_world.zy:p_world.xy;
 float wear=texture(wear_map,plane*0.23).r;
 float edge=1.0-smoothstep(0.91,1.18,p_world.y);
 vec3 paper=texture(wallpaper,plane*0.58).rgb;
 paper=OUTPUT_IS_SRGB?paper:pow(max(paper,vec3(0.0)),vec3(1.0/2.2));
 // The small print has a physical scale; upper gables remain plain plaster.
 vec3 tone=p_world.y<3.10?paper*vec3(0.87,0.89,0.89):vec3(0.65,0.65,0.60);
 float corner=min(4.86-abs(p_world.x),3.86-abs(p_world.z));
 // Use the coordinate running along this wall, not its own wall distance.
 corner=abs(n_world.x)>0.5?3.86-abs(p_world.z):4.86-abs(p_world.x);
 float shade=0.09*(1.0-smoothstep(0.0,0.32,corner))+edge*0.07;
 tone*=(0.98+wear*0.035)*(1.0-shade);
 ALBEDO=OUTPUT_IS_SRGB?tone:pow(tone,vec3(2.2));
 ROUGHNESS=0.94;
 SPECULAR=0.12;
}
