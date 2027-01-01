varying highp vec4 var_position;
varying highp vec3 var_world_pos;
varying highp vec3 var_world_normal;
varying highp vec2 var_texcoord0;
varying highp vec3 var_normal;
varying highp vec4 var_light;

uniform highp sampler2D tex0;
uniform highp sampler2D shadow_map;
uniform highp vec4 shadow_r0;
uniform highp vec4 shadow_r1;
uniform highp vec4 shadow_r2;
uniform highp vec4 ambient_light;

highp float sample_shadow_depth(highp vec2 uv)
{
    highp vec2 rg = texture2D(shadow_map, uv).rg;
    return rg.x + rg.y / 255.0;
}

highp float eval_shadow(highp vec3 world_pos, highp float ndl)
{
    if (dot(shadow_r2.xyz, shadow_r2.xyz) < 1e-12) {
        return 1.0;
    }
    highp vec4 wp4 = vec4(world_pos, 1.0);
    highp vec2 uv = vec2(dot(shadow_r0, wp4), dot(shadow_r1, wp4)) * 0.5 + 0.5;
    highp float cur = dot(shadow_r2, wp4) * 0.5 + 0.5;
    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0 || cur > 1.0 || cur < 0.0) {
        return 1.0;
    }
    highp float bias = max(0.0008 * (1.0 - ndl), 0.0003);
    highp float texel = 1.0 / 4096.0;
    highp float lit = 0.0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            highp float d = sample_shadow_depth(uv + vec2(float(x), float(y)) * texel);
            lit += (cur - bias <= d) ? 1.0 : 0.0;
        }
    }
    return lit / 9.0;
}
uniform highp vec4 time;
uniform highp vec4 cam_pos;
uniform highp vec4 depth_light; // x: sunlight multiplier, y: caustics detail [0..1.35]
uniform highp vec4 ping_wave;   // xyz: ping origin, w: current dramatic scan radius (<0 = off)

highp float caustic_pattern(highp vec2 p, highp float t, highp float detail)
{
    highp float w1 = sin(p.x * 0.42 + t * 1.1 + sin(p.y * 0.31 - t * 0.8));
    highp float w2 = sin(p.y * 0.38 - t * 0.9 + sin(p.x * 0.29 + t * 0.7));
    highp float w3 = sin((p.x + p.y) * 0.26 + t * 0.65);
    highp float c = clamp((w1 * w2 + w3 * 0.5) * 0.5 + 0.5, 0.0001, 1.0);
    highp float base_c = pow(c, 3.0);
    if (detail > 1.1) {
        highp float w4 = sin(p.x * 0.85 - t * 1.6 + cos(p.y * 0.72 + t * 1.2));
        base_c += pow(clamp(w4 * 0.5 + 0.5, 0.0001, 1.0), 5.0) * 0.35;
    }
    return base_c;
}

void main()
{
    highp vec3 N = normalize(var_normal);
    highp vec3 WN = normalize(var_world_normal);
    highp float dist_raw = length(var_position.xyz);
    highp vec3 V = -var_position.xyz / max(dist_raw, 0.0001);
    highp vec3 L = normalize(var_light.xyz);
    highp float dl = depth_light.x;
    highp float detail = depth_light.y;

    highp float ndl = max(dot(N, L), 0.0);
    highp vec3 sun_color = vec3(0.68, 1.05, 1.25) * dl;
    highp vec3 diffuse = sun_color * ndl;

    highp vec3 H = normalize(L + V);
    highp float spec = pow(max(dot(N, H), 0.0001), 16.0) * 0.38 * smoothstep(0.0, 0.25, ndl) * dl;
    highp vec3 specular = vec3(0.55, 0.92, 1.12) * spec;

    highp float hemi = WN.y * 0.5 + 0.5;
    highp vec3 ambient = mix(vec3(0.015, 0.045, 0.085), ambient_light.rgb * dl, hemi);

    highp vec3 caustic_light = vec3(0.0);
    if (detail > 0.01 && WN.y > 0.02) {
        highp float up_mask = pow(WN.y, 1.6);
        highp float caustic_fade = exp(-0.0012 * dist_raw) * dl * dl;
        highp float caustics = caustic_pattern(var_world_pos.xz, time.x, detail) * up_mask * caustic_fade;
        caustic_light = vec3(0.18, 0.58, 0.75) * caustics * (0.48 * detail);
    }

    highp float rim = pow(max(1.0 - max(dot(N, V), 0.0), 0.0001), 3.0) * 0.32 * (0.35 + 0.65 * hemi) * max(dl, 0.50);
    highp vec3 rim_light = vec3(0.16, 0.58, 0.80) * rim;

    highp vec3 tex_col = texture2D(tex0, var_texcoord0).rgb;
    highp vec3 hull_base = max(tex_col, vec3(0.010, 0.014, 0.018));
    highp vec3 final_color = hull_base * (ambient + diffuse) + specular + rim_light + caustic_light;

    highp float surface_y = time.y;
    if (var_world_pos.y >= surface_y) {
        // Above water (breaching): crisp open-air sunlight without underwater caustics
        highp vec3 air_amb = mix(vec3(0.14, 0.16, 0.18), vec3(0.36, 0.39, 0.42), hemi);
        highp float shadow_f = eval_shadow(var_world_pos, ndl);
        highp vec3 air_diff = vec3(1.0, 0.96, 0.88) * ndl * 1.35 * shadow_f;
        highp float air_spec = pow(max(dot(N, H), 0.0001), 28.0) * 0.65 * smoothstep(0.0, 0.2, ndl) * shadow_f;
        final_color = hull_base * (air_amb + air_diff) + vec3(1.0, 0.97, 0.90) * air_spec;
    } else if (cam_pos.y >= surface_y) {
        // Above-water camera viewing underwater torpedo:
        // Completely obfuscate any underwater object beyond 40 meters (131.23 ft)
        if (dist_raw > 131.23 && cam_pos.w < 0.5) {
            discard;
        }

        highp vec3 ray_to_frag = var_world_pos - cam_pos.xyz;
        highp float t_hit = clamp((cam_pos.y - surface_y) / max(cam_pos.y - var_world_pos.y, 0.001), 0.0, 1.0);
        highp vec3 hit_pos = cam_pos.xyz + ray_to_frag * t_hit;
        highp float water_depth = surface_y - var_world_pos.y;

        // Animated refraction shimmer through moving surface waves
        highp float t_w = time.x;
        highp float wx = sin(hit_pos.x * 0.45 + t_w * 2.2 + cos(hit_pos.z * 0.35 - t_w * 1.6));
        highp float wz = cos(hit_pos.z * 0.48 - t_w * 1.9 + sin(hit_pos.x * 0.38 + t_w * 1.4));
        highp float ripple = sin((hit_pos.x - hit_pos.z) * 0.85 + t_w * 3.1);

        highp vec2 refr_uv = var_world_pos.xz + vec2(wx, wz) * (1.5 + min(water_depth, 20.0) * 0.22);
        highp float refr_c = caustic_pattern(refr_uv, t_w * 1.3, max(detail, 0.85));
        highp float shimmer = clamp(0.72 + 0.38 * wx * wz + 0.22 * ripple, 0.40, 1.40);
        final_color = final_color * vec3(0.45, 0.85, 0.96) * shimmer
                    + vec3(0.10, 0.42, 0.56) * refr_c * 0.55;

        // Smooth fade into deep water color approaching the 40m (131.23 ft) cutoff
        highp float fade40 = smoothstep(40.0, 131.23, dist_raw);
        final_color = mix(final_color, vec3(0.015, 0.095, 0.165), fade40);
    }

    // Dramatic 3D spherical sonar wavefront intersection slicing across the torpedo
    if (ping_wave.w > 0.0) {
        highp float d_wave = length(var_world_pos - ping_wave.xyz);
        highp float delta = ping_wave.w - d_wave;
        highp float lead_ring = exp(-(delta * delta) / 2.2);
        highp float trail = 0.0;
        if (delta > 0.0 && delta < 16.0) {
            highp float fres = pow(clamp(1.0 - max(dot(N, V), 0.0), 0.0, 1.0), 1.8);
            trail = exp(-delta * 0.22) * (0.30 + 0.70 * fres);
        }
        highp vec3 wave_col = mix(vec3(0.12, 0.85, 0.96), vec3(0.82, 1.0, 0.98), lead_ring);
        final_color += wave_col * (lead_ring * 1.65 + trail * 0.75);
    }

    // Tactical Fresnel outline highlight when holding Shift or lit by a sonar ping (cam_pos.w in 0..1)
    if (cam_pos.w > 0.01) {
        highp float outline = smoothstep(0.45, 0.78, 1.0 - max(dot(N, V), 0.0));
        highp vec3 outline_color = vec3(0.22, 1.0, 0.82);
        highp float k = clamp(cam_pos.w, 0.0, 1.0);
        final_color = mix(final_color, outline_color, max(outline, 0.18) * k);
    }

    highp float vol_depth = clamp(dist_raw / 600.0, 0.005, 0.98);
    gl_FragColor = vec4(final_color, vol_depth);
}