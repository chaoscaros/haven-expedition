shader_type spatial;
render_mode blend_mix, depth_prepass_alpha, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D surface_noise : filter_linear_mipmap, repeat_enable;
uniform mat4 rest_pose = mat4(1.0);
varying vec3 surface_position;

void vertex() {
    surface_position = (rest_pose * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
    float fresnel = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), 4.0);
    vec2 glass_uv = vec2(surface_position.x + surface_position.z * 0.6, surface_position.y);
    vec3 grain = texture(surface_noise, glass_uv * vec2(2.3, 0.85)).rgb;
    float lower_dust = (1.0 - smoothstep(1.69, 1.77, surface_position.y)) * 0.055;
    float upper_condensation = smoothstep(2.12, 2.19, surface_position.y) * 0.035;
    float haze = lower_dust + upper_condensation;
    ALBEDO = mix(vec3(0.13, 0.16, 0.17), vec3(0.19, 0.20, 0.18), haze);
    METALLIC = 0.0;
    SPECULAR = 0.50;
    ROUGHNESS = 0.09 + haze * 0.65 + grain.r * 0.006;
    // The authored candidate uses one pane, not two overlapping solidify faces.
    ALPHA = clamp(0.14 + fresnel * 0.40 + haze, 0.14, 0.64);
}
