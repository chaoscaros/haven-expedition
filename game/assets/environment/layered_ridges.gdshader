shader_type spatial;
render_mode unshaded, fog_disabled;
uniform vec4 ridge_color : source_color = vec4(0.259,0.302,0.329,1.0);
void fragment() {
 // Distant atmosphere is represented once, as it was for the old silhouette.
 // Different slopes and distances remain legible without increasing scene fog.
 vec3 haze=ridge_color.rgb*1.28+vec3(0.015,0.025,0.030);
 vec3 layer=mix(ridge_color.rgb,haze,COLOR.r*0.65);
 float slope=mix(0.91,1.08,COLOR.b)*mix(0.95,1.02,COLOR.g);
 ALBEDO=layer*slope;
}
