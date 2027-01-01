#version 140

in vec4 var_position;
in vec3 var_world_pos;
in vec3 var_world_normal;
in vec3 var_normal;
in vec2 var_texcoord0;
in vec4 var_light;

out vec4 color_out;

uniform sampler2D tex0;
uniform sampler2D shadow_map;

uniform fragment_inputs
{
    vec4 time;
    vec4 cam_pos;
    vec4 depth_light;
    vec4 ping_wave;
    vec4 shadow_r0;
    vec4 shadow_r1;
    vec4 shadow_r2;
};

float sample_shadow_depth(vec2 uv)
{
    vec2 rg = texture(shadow_map, uv).rg;
    return rg.x + rg.y / 255.0;
}

float eval_shadow(vec3 world_pos, vec3 world_normal, float ndl)
{
    if (dot(shadow_r2.xyz, shadow_r2.xyz) < 1e-12) {
        return 1.0;
    }
    float normal_off = mix(1.1, 0.22, clamp(ndl, 0.0, 1.0));
    vec4 wp4 = vec4(world_pos + world_normal * normal_off, 1.0);
    vec2 uv = vec2(dot(shadow_r0, wp4), dot(shadow_r1, wp4)) * 0.5 + 0.5;
    float cur = dot(shadow_r2, wp4) * 0.5 + 0.5;
    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0 || cur > 1.0 || cur < 0.0) {
        return 1.0;
    }
    float bias = max(0.00055 * (1.0 - ndl), 0.00018);
    const float SM_SIZE = 4096.0;
    const float TEXEL = 1.0 / SM_SIZE;
    vec2 tc = uv * SM_SIZE - 0.5;
    vec2 base = floor(tc);
    vec2 f = tc - base;
    vec4 wx = vec4(1.0 - f.x, 1.0, 1.0, f.x);
    vec4 wy = vec4(1.0 - f.y, 1.0, 1.0, f.y);
    float lit = 0.0;
    for (int iy = 0; iy < 4; iy++) {
        float row_lit = 0.0;
        float v = (base.y + float(iy) - 0.5) * TEXEL;
        for (int ix = 0; ix < 4; ix++) {
            float u = (base.x + float(ix) - 0.5) * TEXEL;
            float d = sample_shadow_depth(vec2(u, v));
            row_lit += ((cur - bias <= d) ? 1.0 : 0.0) * wx[ix];
        }
        lit += row_lit * wy[iy];
    }
    return lit / 9.0;
}

void main()
{
    vec4 tex = texture(tex0, var_texcoord0);
    if (tex.a < 0.08) {
        discard;
    }

    vec3 N = normalize(var_normal);
    vec3 WN = normalize(var_world_normal);
    float dist_raw = length(var_position.xyz);
    vec3 V = -var_position.xyz / max(dist_raw, 0.0001);
    vec3 L = normalize(var_light.xyz);
    float ndl = max(dot(N, L), 0.0);
    float hemi = WN.y * 0.5 + 0.5;
    float dl = depth_light.x;
    float shadow_f = 1.0;
    if (var_world_pos.y >= time.y) {
        shadow_f = eval_shadow(var_world_pos, WN, ndl);
    }

    vec3 air_amb = mix(vec3(0.16, 0.18, 0.20), vec3(0.42, 0.45, 0.48), hemi) * dl;
    vec3 air_diff = vec3(1.0, 0.96, 0.88) * ndl * 1.15 * shadow_f * dl;
    vec3 final_color = tex.rgb * (air_amb + air_diff);
    // Keep ping_wave bound: ford.script pushes the shared hull uniforms to this model.
    final_color += vec3(0.0) * max(ping_wave.w, 0.0);

    if (cam_pos.w > 0.01) {
        float outline = smoothstep(0.45, 0.78, 1.0 - max(dot(N, V), 0.0));
        float k = clamp(cam_pos.w, 0.0, 1.0);
        final_color = mix(final_color, vec3(0.22, 1.0, 0.82), max(outline, 0.18) * k);
    }

    float vol_depth = clamp(dist_raw / 600.0, 0.005, 0.98);
    color_out = vec4(final_color, vol_depth);
}
