shader_type spatial;
// The same scanned grain controls exposed timber, worn paint and roughness.
// Explicit per-board UVs sample one plank, so grain never becomes square tiles.
uniform sampler2D wood_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D wood_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D wood_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 paint_color : source_color = vec3(0.247,0.302,0.259);
void fragment() {
    vec3 timber = texture(wood_color, UV).rgb;
    float grain = dot(timber,vec3(0.299,0.587,0.114));
    float worn = smoothstep(0.08,0.28,grain)*0.45;
    ALBEDO = mix(paint_color*(0.70+grain*0.75), timber*0.92, worn);
    METALLIC = 0.0;
    ROUGHNESS = mix(0.84,texture(wood_roughness,UV).r,0.25+worn);
    NORMAL_MAP = texture(wood_normal,UV).rgb;
    NORMAL_MAP_DEPTH = 0.27;
}
