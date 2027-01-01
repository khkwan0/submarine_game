#version 140

in vec4 var_position;
in vec3 var_local_pos;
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
    vec4 ambient_light;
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
    // Normal-offset bias eliminates grazing-angle shadow acne / diagonal sawtooth bands
    float normal_off = mix(1.1, 0.22, clamp(ndl, 0.0, 1.0));
    vec4 wp4 = vec4(world_pos + world_normal * normal_off, 1.0);
    vec2 uv = vec2(dot(shadow_r0, wp4), dot(shadow_r1, wp4)) * 0.5 + 0.5;
    float cur = dot(shadow_r2, wp4) * 0.5 + 0.5;
    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0 || cur > 1.0 || cur < 0.0) {
        return 1.0;
    }
    float bias = max(0.00055 * (1.0 - ndl), 0.00018);
    // Smooth bilinear-weighted 3x3 PCF (16 unique texels) eliminates nearest-neighbor stair-stepping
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

float caustic_pattern(vec2 p, float t, float detail)
{
    float w1 = sin(p.x * 0.42 + t * 1.1 + sin(p.y * 0.31 - t * 0.8));
    float w2 = sin(p.y * 0.38 - t * 0.9 + sin(p.x * 0.29 + t * 0.7));
    float w3 = sin((p.x + p.y) * 0.26 + t * 0.65);
    float c = clamp((w1 * w2 + w3 * 0.5) * 0.5 + 0.5, 0.0001, 1.0);
    float base_c = pow(c, 3.0);
    if (detail > 1.1) {
        float w4 = sin(p.x * 0.85 - t * 1.6 + cos(p.y * 0.72 + t * 1.2));
        base_c += pow(clamp(w4 * 0.5 + 0.5, 0.0001, 1.0), 5.0) * 0.35;
    }
    return base_c;
}

float hash21(vec2 p)
{
    p = fract(p * vec2(127.1, 311.7));
    p += dot(p, p.yx + 34.53);
    return fract(p.x * p.y);
}

float nonskid_grain(vec2 p)
{
    vec2 cell = floor(p);
    vec2 f = fract(p);
    float a = hash21(cell);
    float b = hash21(cell + vec2(1.0, 0.0));
    float c = hash21(cell + vec2(0.0, 1.0));
    float d = hash21(cell + vec2(1.0, 1.0));
    vec2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

void main()
{
    vec3 N = normalize(var_normal);
    vec3 WN = normalize(var_world_normal);
    float dist_raw = length(var_position.xyz);
    vec3 V = -var_position.xyz / max(dist_raw, 0.0001);
    vec3 L = normalize(var_light.xyz);
    float dl = depth_light.x;
    float detail = depth_light.y;

    vec3 tex_col = texture(tex0, var_texcoord0).rgb;
    vec3 hull_base = max(tex_col, vec3(0.010, 0.014, 0.018));
    float lum = dot(hull_base, vec3(0.299, 0.587, 0.114));
    float deck_up = smoothstep(0.72, 0.92, WN.y);
    float nonskid = deck_up * (1.0 - smoothstep(0.045, 0.090, lum));
    float deck_paint = deck_up * smoothstep(0.55, 0.78, lum);

    float grain = nonskid_grain(var_local_pos.xz * 7.5);
    float grain_fine = nonskid_grain(var_local_pos.xz * 23.0 + 17.0);
    float rough = mix(grain, grain_fine, 0.45);
    hull_base *= mix(1.0, 0.78 + 0.38 * rough, nonskid);

    // Rough non-skid breaks the lighting; painted deck lines stay matte.
    float ndl_raw = max(dot(N, L), 0.0);
    float ndl = mix(ndl_raw, ndl_raw * (0.72 + 0.40 * rough), nonskid);
    float hemi = WN.y * 0.5 + 0.5;

    vec3 sun_color = vec3(0.68, 1.05, 1.25) * dl;
    vec3 diffuse = sun_color * ndl;
    vec3 H = normalize(L + V);
    float spec_pow = mix(18.0, 6.0, nonskid);
    float spec_amt = mix(0.22, 0.015, max(nonskid, deck_paint));
    float spec = pow(max(dot(N, H), 0.0001), spec_pow) * spec_amt * smoothstep(0.0, 0.25, ndl) * dl;
    vec3 specular = vec3(0.55, 0.92, 1.12) * spec;

    vec3 ambient = mix(vec3(0.015, 0.045, 0.085), ambient_light.rgb * dl, hemi);
    vec3 caustic_light = vec3(0.0);
    if (detail > 0.01 && WN.y > 0.02) {
        float up_mask = pow(WN.y, 1.6);
        float caustic_fade = exp(-0.0012 * dist_raw) * dl * dl;
        float caustics = caustic_pattern(var_world_pos.xz, time.x, detail) * up_mask * caustic_fade;
        caustic_light = vec3(0.18, 0.58, 0.75) * caustics * (0.48 * detail);
    }
    float rim = pow(max(1.0 - max(dot(N, V), 0.0), 0.0001), 3.0) * 0.32 * (0.35 + 0.65 * hemi) * max(dl, 0.50);
    vec3 rim_light = vec3(0.16, 0.58, 0.80) * rim;
    vec3 final_color = hull_base * (ambient + diffuse) + specular + rim_light + caustic_light;

    float surface_y = time.y;
    if (var_world_pos.y >= surface_y) {
        vec3 air_amb = mix(vec3(0.14, 0.16, 0.18), vec3(0.36, 0.39, 0.42), hemi);
        float shadow_f = eval_shadow(var_world_pos, WN, ndl_raw);
        vec3 air_diff = vec3(1.0, 0.96, 0.88) * ndl * 1.35 * shadow_f;
        float air_spec_pow = mix(28.0, 8.0, nonskid);
        float air_spec_amt = mix(0.28, 0.02, max(nonskid, deck_paint));
        float air_spec = pow(max(dot(N, H), 0.0001), air_spec_pow) * air_spec_amt * smoothstep(0.0, 0.2, ndl) * shadow_f;
        final_color = hull_base * (air_amb + air_diff) + vec3(1.0, 0.97, 0.90) * air_spec;
    } else if (cam_pos.y >= surface_y) {
        if (dist_raw > 131.23 && cam_pos.w < 0.5) {
            discard;
        }
        vec3 ray_to_frag = var_world_pos - cam_pos.xyz;
        float t_hit = clamp((cam_pos.y - surface_y) / max(cam_pos.y - var_world_pos.y, 0.001), 0.0, 1.0);
        vec3 hit_pos = cam_pos.xyz + ray_to_frag * t_hit;
        float water_depth = surface_y - var_world_pos.y;
        float t_w = time.x;
        float wx = sin(hit_pos.x * 0.45 + t_w * 2.2 + cos(hit_pos.z * 0.35 - t_w * 1.6));
        float wz = cos(hit_pos.z * 0.48 - t_w * 1.9 + sin(hit_pos.x * 0.38 + t_w * 1.4));
        float ripple = sin((hit_pos.x - hit_pos.z) * 0.85 + t_w * 3.1);
        vec2 refr_uv = var_world_pos.xz + vec2(wx, wz) * (1.5 + min(water_depth, 20.0) * 0.22);
        float refr_c = caustic_pattern(refr_uv, t_w * 1.3, max(detail, 0.85));
        float shimmer = clamp(0.72 + 0.38 * wx * wz + 0.22 * ripple, 0.40, 1.40);
        final_color = final_color * vec3(0.45, 0.85, 0.96) * shimmer
                    + vec3(0.10, 0.42, 0.56) * refr_c * 0.55;
        float fade40 = smoothstep(40.0, 131.23, dist_raw);
        final_color = mix(final_color, vec3(0.015, 0.095, 0.165), fade40);
    }

    if (cam_pos.y < surface_y) {
        vec3 uw_fog_col = vec3(0.04, 0.16, 0.26) * max(dl, 0.35);
        if (var_world_pos.y >= surface_y) {
            // Viewing above-water hull/island from beneath the surface (Snell's window + surface haze)
            vec3 ray_up = normalize(var_world_pos - cam_pos.xyz);
            float snell = smoothstep(0.56, 0.78, ray_up.y);
            float shimmer = 0.85 + 0.15 * sin(var_world_pos.x * 0.18 + time.x * 2.1) * cos(var_world_pos.z * 0.16 - time.x * 1.7);
            final_color = final_color * vec3(0.32, 0.68, 0.82) * shimmer;
            final_color = mix(uw_fog_col * 1.15, final_color, snell * 0.75);
        }
        // Underwater absorption & distance scattering (red attenuates fastest)
        vec3 absorb = exp(-vec3(0.0042, 0.0020, 0.0014) * dist_raw);
        float fog_t = 1.0 - exp(-dist_raw * 0.0026);
        final_color = mix(final_color * absorb, uw_fog_col, clamp(fog_t, 0.0, 0.92));
    }

    if (ping_wave.w > 0.0) {
        float d_wave = length(var_world_pos - ping_wave.xyz);
        float delta = ping_wave.w - d_wave;
        float lead_ring = exp(-(delta * delta) / 2.2);
        float trail = 0.0;
        if (delta > 0.0 && delta < 16.0) {
            float fres = pow(clamp(1.0 - max(dot(N, V), 0.0), 0.0, 1.0), 1.8);
            trail = exp(-delta * 0.22) * (0.30 + 0.70 * fres);
        }
        vec3 wave_col = mix(vec3(0.12, 0.85, 0.96), vec3(0.82, 1.0, 0.98), lead_ring);
        final_color += wave_col * (lead_ring * 1.65 + trail * 0.75);
    }

    if (cam_pos.w > 0.01) {
        float outline = smoothstep(0.45, 0.78, 1.0 - max(dot(N, V), 0.0));
        float k = clamp(cam_pos.w, 0.0, 1.0);
        final_color = mix(final_color, vec3(0.22, 1.0, 0.82), max(outline, 0.18) * k);
    }

    float vol_depth = clamp(dist_raw / 600.0, 0.005, 0.98);
    color_out = vec4(final_color, vol_depth);
}
