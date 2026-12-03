shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, cull_back;

// Original packed, tileable procedural texture: R=grime, G=grain, B=scratches.
// Triplanar rest-pose mapping: no new UV unwrap and no texture swimming in motion.
uniform sampler2D surface_noise : filter_linear_mipmap, repeat_enable;
uniform vec4 base_color : source_color = vec4(0.44, 0.46, 0.36, 1.0);
uniform vec4 exposed_color : source_color = vec4(0.32, 0.35, 0.34, 1.0);
uniform vec4 mud_color : source_color = vec4(0.19, 0.20, 0.17, 1.0);
uniform vec4 dust_color : source_color = vec4(0.30, 0.31, 0.26, 1.0);
uniform vec4 emission_color : source_color = vec4(1.0, 0.79, 0.44, 1.0);
uniform float emission_strength = 0.0;
uniform float metalness = 0.35;
uniform float base_roughness = 0.58;
uniform float dirt_amount = 0.0;
uniform float wear_amount = 0.0;
uniform float bump_amount = 0.0014;
uniform float grain_scale = 2.6;
uniform float color_variation = 0.15;
uniform bool authored_edge_mask = false;
uniform bool rubber_surface = false;
uniform bool cloth_surface = false;
uniform bool seat_surface = false;
uniform vec4 seat_inset_color : source_color = vec4(0.57,0.53,0.44,1.0);
uniform float surface_specular = 0.42;
uniform mat4 rest_pose = mat4(1.0);
varying vec3 surface_position;
varying vec3 surface_normal;

void vertex() {
    surface_position = (rest_pose * vec4(VERTEX, 1.0)).xyz;
    surface_normal = normalize(mat3(rest_pose) * NORMAL);
}

vec3 triplanar_noise(vec3 point, vec3 weights) {
    return texture(surface_noise, point.yz).rgb * weights.x
         + texture(surface_noise, point.xz).rgb * weights.y
         + texture(surface_noise, point.xy).rgb * weights.z;
}

void fragment() {
    float upholstery_relief = 0.0;
    vec3 weights = pow(abs(normalize(surface_normal)), vec3(5.0));
    weights /= max(dot(weights, vec3(1.0)), 0.0001);
    vec3 coarse = triplanar_noise(surface_position * 0.47, weights);
    // Road film settles around the sill and underbody, not across the whole cab.
    // Keep the pattern low frequency so wear reads as use rather than camouflage.
    float lower_body = 1.0 - smoothstep(0.46, 1.24, surface_position.y + (coarse.r - 0.5) * 0.16);
    float splash = smoothstep(0.32, 0.78, coarse.r);
    float dirt = clamp(dirt_amount * lower_body * (0.64 + splash * 0.36), 0.0, 0.60);
    float edge = authored_edge_mask ? COLOR.r : 0.0;
    float chips = edge * wear_amount * smoothstep(0.46, 0.80, coarse.r);
    vec3 paint = base_color.rgb * (1.0 + (coarse.r - 0.5) * color_variation);
    paint = mix(paint, exposed_color.rgb, clamp(chips, 0.0, 0.42));
    // Original COLOR.g distinguishes tread faces, sidewalls, and recessed rubber.
    // It is rigidly attached to each wheel and never swims as the wheel rolls.
    if (rubber_surface) {
        float retained_dust = authored_edge_mask ? COLOR.g : 0.12;
        dirt = dirt_amount * retained_dust * (0.86 + coarse.r * 0.14);
    }
    vec3 soil = mix(mud_color.rgb, dust_color.rgb, coarse.r * 0.45);
    ALBEDO = mix(paint, soil, dirt);
    ROUGHNESS = clamp(base_roughness + (coarse.r - 0.5) * 0.025 + dirt * 0.18 - chips * 0.04, 0.18, 0.98);
    METALLIC = mix(mix(metalness, 0.72, chips), 0.0, dirt);
    SPECULAR = surface_specular;
    if (cloth_surface) ROUGHNESS = max(0.88, ROUGHNESS);
    if (seat_surface) {
        // Match the actual 0.33 m insert between the manufactured bolsters.
        float across = abs(abs(surface_position.x) - 0.44);
        float center = 1.0 - smoothstep(0.15, 0.175, across);
        float back = smoothstep(1.245,1.275,surface_position.y) * (1.0-smoothstep(1.68,1.715,surface_position.y));
        back *= 1.0-smoothstep(-0.835,-0.80,surface_position.z);
        float cushion = smoothstep(1.24,1.252,surface_position.y) * (1.0-smoothstep(1.265,1.28,surface_position.y));
        cushion *= smoothstep(-1.26,-1.24,surface_position.z) * (1.0-smoothstep(-0.84,-0.82,surface_position.z));
        // The headrest has the same cloth face, with vinyl wrapping its sides.
        // Masks follow the authored geometry, rather than painting stripes on it.
        float front_face = smoothstep(0.55,0.9,-surface_normal.z);
        float headrest = smoothstep(1.75,1.775,surface_position.y) * (1.0-smoothstep(1.89,1.92,surface_position.y));
        headrest *= 1.0-smoothstep(0.115,0.145,across);
        headrest *= front_face;
        float insert = clamp(max(center * max(back,cushion),headrest),0.0,1.0);
        float piping = (1.0-smoothstep(0.0018,0.0045,abs(across-0.15))) * back * front_face;
        float channels = min(abs(surface_position.y-1.37),abs(surface_position.y-1.56));
        float seam = (1.0-smoothstep(0.0014,0.0048,channels)) * back * center * front_face;
        ALBEDO = mix(base_color.rgb,seat_inset_color.rgb,insert);
        ALBEDO *= 1.0-seam*0.24;
        ALBEDO = mix(ALBEDO,seat_inset_color.rgb*1.10,piping*0.58);
        ROUGHNESS = mix(0.62,0.93,insert);
        SPECULAR = mix(0.33,0.21,insert);
        upholstery_relief = -0.0011*seam + 0.00065*piping;
    }
    AO = 1.0 - dirt * 0.13;
    AO_LIGHT_AFFECT = 0.0;
    EMISSION = emission_color.rgb * emission_strength;
    // UV-independent surface-gradient bump; no normal-map tangent dependency.
    float micro_fade = 1.0 - smoothstep(1.5, 4.0, length(VERTEX));
    if ((bump_amount > 0.0 || seat_surface) && micro_fade > 0.0) {
    vec3 detail = triplanar_noise(surface_position * grain_scale, weights);
    float height = (detail.g * bump_amount + dirt * coarse.r * bump_amount * 0.7 + upholstery_relief) * micro_fade;
    vec3 qx = dFdx(VERTEX);
    vec3 qy = dFdy(VERTEX);
    vec3 rx = cross(qy, NORMAL);
    vec3 ry = cross(NORMAL, qx);
    float surface_det = dot(qx, rx);
    if (abs(surface_det) > 0.0000001) {
        vec3 gradient = sign(surface_det) * (dFdx(height) * rx + dFdy(height) * ry);
        NORMAL = normalize(abs(surface_det) * NORMAL - gradient);
    }
    }
}
