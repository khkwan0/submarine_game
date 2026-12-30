varying highp vec4 var_position;
varying highp vec3 var_local_pos;
varying highp vec3 var_local_normal;
varying highp vec3 var_world_pos;
varying highp vec3 var_world_normal;
varying highp vec2 var_texcoord0;
varying highp vec3 var_normal;
varying highp vec4 var_light;

uniform highp mat4 mtx_normal;
uniform highp vec4 base_color;
uniform highp vec4 ambient_light;
uniform highp vec4 time;
uniform highp vec4 cam_pos;
uniform highp vec4 depth_light; // x: sunlight multiplier, y: caustics detail [0..1.35]
uniform highp vec4 ping_wave;   // xyz: ping origin, w: current dramatic scan radius (<0 = off)

// Lightweight 3D hash & smooth value noise for hull-locked procedural weathering
highp float hash31(highp vec3 p)
{
    p = fract(p * 0.1031);
    p += dot(p, p.yzx + 33.33);
    return fract((p.x + p.y) * p.z);
}

highp float noise3(highp vec3 p)
{
    highp vec3 i = floor(p);
    highp vec3 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);

    highp float n000 = hash31(i + vec3(0.0, 0.0, 0.0));
    highp float n100 = hash31(i + vec3(1.0, 0.0, 0.0));
    highp float n010 = hash31(i + vec3(0.0, 1.0, 0.0));
    highp float n110 = hash31(i + vec3(1.0, 1.0, 0.0));
    highp float n001 = hash31(i + vec3(0.0, 0.0, 1.0));
    highp float n101 = hash31(i + vec3(1.0, 0.0, 1.0));
    highp float n011 = hash31(i + vec3(0.0, 1.0, 1.0));
    highp float n111 = hash31(i + vec3(1.0, 1.0, 1.0));

    highp float nx00 = mix(n000, n100, f.x);
    highp float nx10 = mix(n010, n110, f.x);
    highp float nx01 = mix(n001, n101, f.x);
    highp float nx11 = mix(n011, n111, f.x);

    highp float nxy0 = mix(nx00, nx10, f.y);
    highp float nxy1 = mix(nx01, nx11, f.y);
    return mix(nxy0, nxy1, f.z);
}

// Organic hull height: broad oil-canning plate waviness + ~23 ft circumferential hull section joints + fine velvety matte tooth
highp float hull_height(highp vec3 p, highp float ring_mask)
{
    // Widely spaced circumferential hull section joints (~23 ft / ~11.4 local units apart, like a real Virginia hull)
    highp float sec_freq = 0.088;
    highp float sec_f = fract(p.z * sec_freq + 0.35);
    highp float sec_d = min(sec_f, 1.0 - sec_f) / sec_freq;
    highp float ring_seam = (1.0 - smoothstep(0.04, 0.14, sec_d)) * ring_mask;

    // Gentle hull-plate crowning / oil-canning between structural frames
    highp float crown = sin(sec_f * 3.14159265) * 0.14 * ring_mask;
    highp float oil_can = noise3(vec3(p.x * 0.36, p.y * 0.36, p.z * 0.24)) * 0.55
                        + noise3(p * 0.85) * 0.28;
    // Very subtle velvety rubber micro-tooth (low amplitude so it never looks pitted)
    highp float micro = noise3(p * 3.40) * 0.065;

    return oil_can + crown + micro - ring_seam * 0.18;
}

highp float caustic_pattern(highp vec2 p, highp float t, highp float detail)
{
    highp float w1 = sin(p.x * 0.42 + t * 1.1 + sin(p.y * 0.31 - t * 0.8));
    highp float w2 = sin(p.y * 0.38 - t * 0.9 + sin(p.x * 0.29 + t * 0.7));
    highp float w3 = sin((p.x * 0.71 - p.y * 0.49) * 0.31 + t * 0.65);
    highp float c = clamp((w1 * w2 + w3 * 0.5) * 0.5 + 0.5, 0.0001, 1.0);
    highp float base_c = pow(c, 3.0);

    // Broad slow-moving dappled shadow/sunlight envelope to break up uniform stripes along the hull
    highp float patch1 = sin(p.x * 0.065 + p.y * 0.043 + t * 0.28);
    highp float patch2 = sin(p.x * 0.037 - p.y * 0.089 - t * 0.19);
    highp float envelope = smoothstep(-0.35, 0.85, patch1 * 0.6 + patch2 * 0.4);
    base_c *= mix(0.22, 1.15, envelope);

    // Extra high-frequency caustic shimmer on HIGH / ULTRA
    if (detail > 1.1) {
        highp float w4 = sin(p.x * 0.85 - t * 1.6 + cos(p.y * 0.72 + t * 1.2));
        base_c += pow(clamp(w4 * 0.5 + 0.5, 0.0001, 1.0), 5.0) * 0.28 * envelope;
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

    // Fade procedural bump & hull section seams gently with distance to prevent far-field aliasing
    highp float bump_fade = clamp(1.0 - smoothstep(180.0, 520.0, dist_raw), 0.0, 1.0);
    highp vec3 LN = normalize(var_local_normal);
    // Keep circumferential hull rings on the main hull/casing and smoothly off the clean dark sail
    highp float ring_mask = 1.0 - smoothstep(8.2, 10.8, var_local_pos.y);

    highp float sec_freq = 0.088;
    highp float sec_f = fract(var_local_pos.z * sec_freq + 0.35);
    highp float sec_d = min(sec_f, 1.0 - sec_f) / sec_freq;
    highp float ring_seam = (1.0 - smoothstep(0.04, 0.14, sec_d)) * ring_mask * bump_fade;
    highp float sec_id = floor(var_local_pos.z * sec_freq + 0.35);
    highp float sec_tone = hash31(vec3(sec_id, 13.7, 4.1));

    // Broad organic weathering clouds + fore-aft sea-spray streaks (zero brick/tile grid)
    highp float blotch = noise3(var_local_pos * 0.22) * 0.60 + noise3(var_local_pos * 0.58) * 0.40;
    highp float streak = noise3(vec3(var_local_pos.x * 1.15, var_local_pos.y * 1.15, var_local_pos.z * 0.22));
    highp float deck_wear = smoothstep(0.20, 0.85, LN.y) * ring_mask;
    highp float scuff = smoothstep(0.38, 0.78, blotch * 0.65 + streak * 0.35);
    highp float sheen_patch = clamp(1.0 - scuff * 0.68 - deck_wear * 0.20 + (sec_tone - 0.5) * 0.14, 0.06, 1.0);
    highp float rust_pocket = smoothstep(0.76, 0.90, noise3(var_local_pos * 0.45 + vec3(19.3, 7.1, 31.7)))
                            * smoothstep(-0.35, 0.55, LN.y) * ring_mask;

    if (bump_fade > 0.01) {
        highp float h0 = hull_height(var_local_pos, ring_mask);
        highp float eps = 0.06;
        highp vec3 grad_local = vec3(
            hull_height(var_local_pos + vec3(eps, 0.0, 0.0), ring_mask) - h0,
            hull_height(var_local_pos + vec3(0.0, eps, 0.0), ring_mask) - h0,
            hull_height(var_local_pos + vec3(0.0, 0.0, eps), ring_mask) - h0
        ) / eps;
        // Covector transform into view space so oil-canning & section seams stay locked to the hull
        highp vec3 grad_view = (mtx_normal * vec4(grad_local, 0.0)).xyz;
        grad_view -= N * dot(grad_view, N);
        N = normalize(N - grad_view * (0.34 * bump_fade));
    }

    highp float ndl = max(dot(N, L), 0.0);
    highp vec3 sun_color = vec3(0.68, 1.05, 1.25) * dl;
    highp vec3 diffuse = sun_color * ndl;

    highp vec3 H = normalize(L + V);
    highp float spec_exp = mix(6.5, 17.5, sheen_patch);
    highp float spec_amp = mix(0.11, 0.32, sheen_patch) * (1.0 - ring_seam * 0.75);
    highp float spec = pow(max(dot(N, H), 0.0001), spec_exp) * spec_amp * smoothstep(0.0, 0.25, ndl) * dl;
    highp vec3 specular = vec3(0.55, 0.92, 1.12) * spec;

    highp float hemi = WN.y * 0.5 + 0.5;
    highp vec3 ambient = mix(vec3(0.015, 0.045, 0.085), ambient_light.rgb * dl, hemi);

    highp vec3 caustic_light = vec3(0.0);
    if (detail > 0.01 && WN.y > 0.02) {
        highp float up_mask = pow(WN.y, 1.6);
        highp float caustic_fade = exp(-0.0012 * dist_raw) * dl * dl;
        highp float caustics = caustic_pattern(var_world_pos.xz, time.x, detail) * up_mask * caustic_fade;
        caustic_light = vec3(0.18, 0.58, 0.75) * caustics * (0.38 * detail);
    }

    highp float rim = pow(max(1.0 - max(dot(N, V), 0.0), 0.0001), 3.0) * 0.32 * (0.35 + 0.65 * hemi) * max(dl, 0.50);
    highp vec3 rim_light = vec3(0.16, 0.58, 0.80) * rim;

    // Charcoal-slate hull rubber with dusty dorsal scuffing, faint mineral pockets, and dark structural section seams
    highp vec3 hull_base = max(base_color.rgb, vec3(0.012, 0.015, 0.019));
    hull_base += vec3(0.012, 0.014, 0.016) * scuff * (0.45 + 0.75 * deck_wear);
    hull_base += vec3(0.014, 0.008, 0.003) * rust_pocket * 0.45;
    hull_base *= mix(0.95, 1.05, sec_tone) * (1.0 - ring_seam * 0.55);

    highp vec3 final_color = hull_base * (ambient + diffuse) + specular + rim_light + caustic_light;

    highp float surface_y = time.y;
    if (var_world_pos.y >= surface_y) {
        // Above water (surfaced / breaching): weathered charcoal-slate rubber under cool overcast maritime sky
        highp vec3 air_amb = mix(vec3(0.12, 0.16, 0.18), vec3(0.58, 0.63, 0.66), hemi);
        highp vec3 air_diff = vec3(0.88, 0.91, 0.92) * ndl * 0.98;
        highp vec3 air_hull = hull_base * 1.35 + vec3(0.022, 0.025, 0.028) * (0.30 + 0.70 * scuff * (0.5 + 0.5 * deck_wear));
        air_hull *= (1.0 - ring_seam * 0.55);
        highp float air_exp = mix(8.0, 24.0, sheen_patch);
        highp float air_amp = mix(0.16, 0.44, sheen_patch) * (1.0 - ring_seam * 0.75);
        highp float air_spec = pow(max(dot(N, H), 0.0001), air_exp) * air_amp * smoothstep(0.0, 0.2, ndl);
        highp float air_fres = pow(max(1.0 - max(dot(N, V), 0.0), 0.0001), 3.2) * mix(0.06, 0.20, sheen_patch) * (0.35 + 0.65 * hemi);
        final_color = air_hull * (air_amb + air_diff)
                    + vec3(0.84, 0.88, 0.90) * air_spec
                    + vec3(0.64, 0.70, 0.74) * air_fres;
    } else if (cam_pos.y >= surface_y) {
        // Above-water camera viewing underwater object:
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
        final_color = final_color * vec3(0.52, 0.78, 0.80) * shimmer
                    + vec3(0.08, 0.24, 0.26) * refr_c * 0.45;

        // Smooth fade into overcast seawater body color approaching the 40m (131.23 ft) cutoff
        highp float fade40 = smoothstep(40.0, 131.23, dist_raw);
        final_color = mix(final_color, vec3(0.056, 0.095, 0.102), fade40);
    }

    // Dramatic 3D spherical sonar wavefront intersection slicing across the hull
    if (ping_wave.w > 0.0) {
        highp float d_wave = length(var_world_pos - ping_wave.xyz);
        highp float delta = ping_wave.w - d_wave; // 0 right at the wavefront intersection
        // Razor-sharp incandescent leading ring wrapping around the 3D hull geometry
        highp float lead_ring = exp(-(delta * delta) / 28.0);
        // Trailing acoustic scan wake + fine harmonic ripples behind the leading edge
        highp float trail = 0.0;
        if (delta > 0.0 && delta < 95.0) {
            highp float fres = pow(clamp(1.0 - max(dot(N, V), 0.0), 0.0, 1.0), 1.8);
            highp float ripple = 0.60 + 0.40 * sin(delta * 0.85);
            trail = exp(-delta * 0.038) * (0.28 + 0.72 * fres) * ripple;
        }
        highp vec3 wave_col = mix(vec3(0.12, 0.85, 0.96), vec3(0.82, 1.0, 0.98), lead_ring);
        final_color += wave_col * (lead_ring * 1.65 + trail * 0.75);
    }

    // Tactical Fresnel outline highlight when holding Shift or lit by a torpedo sonar ping (cam_pos.w in 0..1)
    if (cam_pos.w > 0.01) {
        highp float outline = smoothstep(0.45, 0.78, 1.0 - max(dot(N, V), 0.0));
        highp vec3 outline_color = vec3(0.22, 1.0, 0.82);
        highp float k = clamp(cam_pos.w, 0.0, 1.0);
        final_color = mix(final_color, outline_color, max(outline, 0.18) * k);
    }

    // Encode linear camera distance in alpha for volumetric depth/occlusion (open water = 1.0)
    highp float vol_depth = clamp(dist_raw / 600.0, 0.005, 0.98);
    gl_FragColor = vec4(final_color, vol_depth);
}
