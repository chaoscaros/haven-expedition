shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, cull_back;
uniform vec4 base_color : source_color = vec4(.3,.36,.32,1.0);
uniform float metalness = .4;
uniform float base_roughness = .72;
uniform float wear_strength = .22;
uniform sampler2D wear_texture : filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 position_world;
varying vec3 normal_world;
void vertex() {
    position_world=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;
    normal_world=normalize(MODEL_NORMAL_MATRIX*NORMAL);
}
void fragment() {
    vec3 n=abs(normalize(normal_world));
    vec2 p=n.y>n.x && n.y>n.z ? position_world.xz : (n.x>n.z ? position_world.zy : position_world.xy);
    // A scalar photographic roughness source supplies subtle wear, not a
    // stone photograph printed onto metal. Bevelled geometry catches light.
    float coarse=texture(wear_texture,p*.83).r;
    float fine=texture(wear_texture,p*5.1).r;
    float change=(coarse-.5)*wear_strength+(fine-.5)*.055;
    ALBEDO=base_color.rgb*(1.0+change);
    ROUGHNESS=clamp(base_roughness+(coarse-.5)*.16,.32,.98);
    METALLIC=metalness*(1.0-smoothstep(.72,.91,coarse)*.25);
}
