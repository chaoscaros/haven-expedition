shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, cull_back;
uniform vec4 cloth_color : source_color = vec4(0.4,0.45,0.39,1.0);
uniform float weave_scale = 140.0;
varying vec3 cloth_position;
varying vec3 cloth_normal;
void vertex() {
    cloth_position=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;
    cloth_normal=normalize(MODEL_NORMAL_MATRIX*NORMAL);
}
void fragment() {
    vec3 n=abs(normalize(cloth_normal));
    vec2 p=n.y>n.x && n.y>n.z ? cloth_position.xz : (n.z>n.x ? cloth_position.xy : cloth_position.zy);
    // A low-contrast weave fades before the pixel footprint can alias.
    vec2 q=p*weave_scale;
    float resolvable=1.0-smoothstep(0.12,0.42,max(fwidth(q.x),fwidth(q.y)));
    float warp=sin(q.x*6.2831853)*sin(q.y*6.2831853)*0.018*resolvable;
    ALBEDO=cloth_color.rgb*(1.0+warp);
    ROUGHNESS=0.94+warp;
    METALLIC=0.0;
    SPECULAR=0.20;
}
