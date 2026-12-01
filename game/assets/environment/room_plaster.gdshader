shader_type spatial;
uniform sampler2D wear_map : filter_linear_mipmap, repeat_enable;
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
 vec3 tone=vec3(0.55,0.55,0.52)*(0.97+wear*0.06)*(1.0-edge*0.055);
 ALBEDO=OUTPUT_IS_SRGB?tone:pow(tone,vec3(2.2));
 ROUGHNESS=0.94;
 SPECULAR=0.12;
}
