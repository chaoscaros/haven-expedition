shader_type sky;
// Same photographic background; retain directional radiance for 3D shading.
uniform sampler2D panorama : source_color, filter_linear_mipmap, repeat_enable;
uniform float weather = 0.0;
uniform float sky_rotation = 0.43;
uniform bool directional_ambient = true;
void sky() {
    vec3 photo=texture(panorama,vec2(fract(SKY_COORDS.x+sky_rotation),SKY_COORDS.y)).rgb;
    if (AT_CUBEMAP_PASS && directional_ambient) {
        float raw_luma=dot(photo,vec3(0.2126,0.7152,0.0722));
        vec3 overcast=raw_luma*vec3(0.74,0.85,1.0);
        vec3 radiance=mix(photo,overcast,weather*0.75)*mix(0.32,0.27,weather);
        COLOR=mix(vec3(0.10,0.12,0.13),min(radiance,vec3(2.0)),smoothstep(-0.12,0.12,EYEDIR.y));
    } else {
        // Preserve the original visible-sky compression, brightness and weather.
        photo=photo*0.42/(vec3(1.0)+photo*0.42);
        float luminance=dot(photo,vec3(0.2126,0.7152,0.0722));
        vec3 cold_cloud=luminance*vec3(0.68,0.80,0.94);
        vec3 color=mix(photo,cold_cloud,weather*0.88)*mix(0.72,0.29,weather);
        COLOR=mix(vec3(0.16,0.20,0.22),color,smoothstep(-0.08,0.025,EYEDIR.y));
    }
}
