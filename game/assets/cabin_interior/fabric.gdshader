shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, cull_back;
uniform vec4 cloth_color : source_color = vec4(0.4,0.45,0.39,1.0);
uniform float weave_scale = 140.0;
uniform int weave_style = 1;
varying vec3 cloth_position;
varying vec3 cloth_normal;
void vertex() {
    cloth_position=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;
    cloth_normal=normalize(MODEL_NORMAL_MATRIX*NORMAL);
}
void fragment() {
    vec3 n=abs(normalize(cloth_normal));
    vec2 p=n.y>n.x && n.y>n.z ? cloth_position.xz : (n.z>n.x ? cloth_position.xy : cloth_position.zy);
    // Fine thread intersections fade before the pixel footprint can alias.
    // Broader yarn/twill variations remain visible from the normal camera;
    // this avoids the former completely flat swatch once micro-weave faded.
    vec2 q=p*weave_scale;
    float resolvable=1.0-smoothstep(0.12,0.42,max(fwidth(q.x),fwidth(q.y)));
    float warp=sin(q.x*6.2831853)*sin(q.y*6.2831853)*0.032*resolvable;
    vec2 yarn=p*(weave_style==3 ? 42.0 : 28.0);
    float yarn_visible=1.0-smoothstep(0.18,0.48,max(fwidth(yarn.x),fwidth(yarn.y)));
    float twill=(sin(yarn.x*6.2831853+yarn.y*3.1415927)*0.035+
                 sin(yarn.y*6.2831853)*0.022)*yarn_visible;
    float variation=sin(p.x*7.7+p.y*3.2)*sin(p.x*3.8-p.y*5.1)*0.022;
    float bands=0.0;
    if (weave_style==3) {
        // Muted woven horizontal bands, with a smaller alternating weft.
        bands=sin(p.y*6.2831853*3.1)*0.065+sin(p.y*6.2831853*9.3)*0.022;
    } else if (weave_style==2) {
        // Subtle woven curtain rib; geometric folds provide the silhouette.
        bands=sin(p.x*6.2831853*12.0)*0.018;
    }
    ALBEDO=cloth_color.rgb*(1.0+warp+twill+variation+bands);
    ROUGHNESS=clamp(0.96+warp*.5,0.91,1.0);
    METALLIC=0.0;
    SPECULAR=0.12;
}
