shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, cull_back;
uniform vec4 garment_color : source_color = vec4(.45,.40,.31,1.0);
uniform float garment_roughness = .92;
uniform float garment_intensity = 1.0;
uniform float pattern_scale = 25.0;
varying vec3 fabric_position;
varying vec3 fabric_normal;
void vertex() {
    fabric_position=VERTEX;
    fabric_normal=NORMAL;
}
void fragment() {
    vec3 n=abs(normalize(fabric_normal));
    vec2 p=n.y>n.x && n.y>n.z ? fabric_position.xz : (n.x>n.z ? fabric_position.zy : fabric_position.xy);
    vec2 yarn=p*pattern_scale;
    float visible=1.0-smoothstep(.18,.48,max(fwidth(yarn.x),fwidth(yarn.y)));
    float weave=(sin(yarn.x*6.2831853+yarn.y*3.1415927)*.043+sin(yarn.y*6.2831853)*.028)*visible;
    float dye=sin(p.x*31.0+p.y*17.0)*sin(p.x*18.0-p.y*26.0)*.038;
    // Gentle cloth form response retains curvature in the existing uniform
    // ambient-light mode. It adds no emission, extra light or screen-space pass.
    float form=.84+.16*abs(normalize(fabric_normal).z);
    ALBEDO=garment_color.rgb*COLOR.rgb*(1.0+weave+dye)*form*garment_intensity;
    ROUGHNESS=clamp(garment_roughness+weave*.3,.84,1.0);
    METALLIC=0.0;
    SPECULAR=.18;
}
