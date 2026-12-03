shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, cull_back;
uniform sampler2D gravel_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D earth_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D gravel_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float edge_strength = 0.52;
varying vec3 world_position;
void vertex() { world_position=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz; }

float patch_hash(vec2 p) {
    vec3 q=fract(vec3(p.xyx)*.1031);
    q+=dot(q,q.yzx+33.33);
    return fract((q.x+q.y)*q.z);
}
float patch_noise(vec2 p) {
    vec2 cell=floor(p);
    vec2 f=fract(p);
    f=f*f*(3.0-2.0*f);
    return mix(mix(patch_hash(cell),patch_hash(cell+vec2(1.0,0.0)),f.x),
               mix(patch_hash(cell+vec2(0.0,1.0)),patch_hash(cell+vec2(1.0,1.0)),f.x),f.y);
}
void fragment() {
    vec2 metres=world_position.xz;
    vec3 stone=texture(gravel_color,metres*.43).rgb;
    vec3 earth=texture(earth_color,metres*.30).rgb;
    // Independent world-space scales break both the silhouette and coverage.
    // No moving noise, hard scissor pixels or continuous bright shoulder band.
    float broad=patch_noise(metres*.43+vec2(19.7,-8.3));
    float crumbs=patch_noise(metres*3.1+vec2(-4.2,27.1));
    float edge_distance=min(UV.x,1.0-UV.x);
    float broken_edge=edge_distance+(broad-.5)*.31+(crumbs-.5)*.14;
    float edge=smoothstep(.10,.40,broken_edge);
    float patches=smoothstep(.24,.68,broad)*(.58+.42*crumbs);
    float end_fade=smoothstep(0.0,.075,UV.y)*smoothstep(0.0,.075,1.0-UV.y);
    vec3 source=mix(earth,stone,.64);
    float value=dot(source,vec3(.2126,.7152,.0722));
    // Retain photographed gravel contrast, remove its golden sand cast, and
    // bring it close to the existing grey-brown ground before alpha blending.
    ALBEDO=mix(source,vec3(value),.86)*vec3(.66,.65,.62);
    NORMAL_MAP=texture(gravel_normal,metres*.43).rgb;
    NORMAL_MAP_DEPTH=.22;
    ROUGHNESS=.96;
    SPECULAR=.08;
    ALPHA=edge*patches*end_fade*edge_strength;
}
