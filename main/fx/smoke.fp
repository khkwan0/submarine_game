varying highp vec2 var_texcoord0;
varying highp float var_depth;
varying highp vec3 var_world_pos;
varying highp vec3 var_cam_right;
varying highp vec3 var_cam_up;
varying highp vec3 var_cam_back;
varying highp vec3 var_sun_tb;

uniform highp vec4 smoke_color;  // rgb: tint multiplier, a: per-puff opacity
uniform highp vec4 smoke_params; // x: seed [0..6.28], y: rot_rad, z: age_norm [0..1], w: macro_lit [0.6..1.15]
uniform highp vec4 flame_start;  // xyz: nozzle world pos, w: flame intensity [0..1+]
uniform highp vec4 flame_end;    // xyz: flame tip world pos, w: light falloff radius

// Sin-free 2D hash (avoids trig precision banding across GPUs)
highp float hash21(highp vec2 p)
{
    highp vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

highp float vnoise(highp vec2 p)
{
    highp vec2 i = floor(p);
    highp vec2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(
        mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
        mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x),
        f.y
    );
}

// Smooth isotropic 3-octave fBM with irrational inter-octave rotation (zero grid alignment or stripes)
highp float smooth_fbm(highp vec2 p)
{
    highp mat2 rot = mat2(0.80, -0.60, 0.60, 0.80);
    highp float f = 0.0;
    f += 0.56 * vnoise(p);
    p = rot * p * 2.03 + vec2(3.7, 1.9);
    f += 0.29 * vnoise(p);
    p = rot * p * 2.07 + vec2(7.1, 5.3);
    f += 0.15 * vnoise(p);
    return f;
}

// Soft pillowy radial sub-lobe
highp float eval_lobe(highp vec2 p, highp vec2 center, highp float rad)
{
    highp vec2 d = (p - center) / rad;
    highp float q = clamp(1.0 - dot(d, d), 0.0, 1.0);
    return q * q * (3.0 - 2.0 * q);
}

void main()
{
    if (smoke_color.a < 0.005) {
        discard;
    }

    highp vec2 c = (var_texcoord0 - vec2(0.5)) * 2.0;
    highp float r2 = dot(c, c);
    if (r2 > 1.0) {
        discard;
    }
    highp float r = sqrt(r2);

    highp float seed = smoke_params.x;
    highp float rot = smoke_params.y;
    highp float age_norm = clamp(smoke_params.z, 0.0, 1.0);
    highp float macro_lit = clamp(smoke_params.w, 0.55, 1.20);

    highp float cs = cos(rot);
    highp float sn = sin(rot);
    highp vec2 rc = vec2(c.x * cs - c.y * sn, c.x * sn + c.y * cs);
    highp vec2 soff = vec2(cos(seed) * 3.8 + 5.1, sin(seed) * 3.8 + 2.7);

    // Gentle turbulent ruffling so puffs dissolve seamlessly into one continuous cloud mass
    highp float n_lo = smooth_fbm(rc * 1.95 + soff);
    highp float n_hi = smooth_fbm(rc * 3.85 + soff + vec2(6.4, 2.9));
    highp vec2 warp_rc = rc + vec2(n_lo - 0.5, n_hi - 0.5) * 0.28;

    // 7-lobe full-bodied cottony cumulus cluster (full core + fluffy scalloped rim, safely inside r <= 0.96)
    highp float a0 = seed;
    highp float a1 = seed + 1.05 + 0.22 * sin(seed * 2.1);
    highp float a2 = seed + 2.10 + 0.22 * cos(seed * 1.7);
    highp float a3 = seed + 3.14 + 0.22 * sin(seed * 2.9);
    highp float a4 = seed + 4.19 + 0.22 * cos(seed * 2.3);
    highp float a5 = seed + 5.24 + 0.22 * sin(seed * 1.5);

    highp vec2 c0 = vec2(0.0, 0.0);
    highp vec2 c1 = vec2(cos(a0), sin(a0)) * (0.28 + 0.07 * sin(seed * 3.1));
    highp vec2 c2 = vec2(cos(a1), sin(a1)) * (0.32 + 0.06 * cos(seed * 2.4));
    highp vec2 c3 = vec2(cos(a2), sin(a2)) * (0.29 + 0.07 * sin(seed * 1.9));
    highp vec2 c4 = vec2(cos(a3), sin(a3)) * (0.33 + 0.06 * cos(seed * 3.5));
    highp vec2 c5 = vec2(cos(a4), sin(a4)) * (0.27 + 0.07 * sin(seed * 2.7));
    highp vec2 c6 = vec2(cos(a5), sin(a5)) * (0.31 + 0.06 * cos(seed * 1.3));

    highp float l0 = eval_lobe(warp_rc, c0, 0.68);
    highp float l1 = eval_lobe(warp_rc, c1, 0.46);
    highp float l2 = eval_lobe(warp_rc, c2, 0.44);
    highp float l3 = eval_lobe(warp_rc, c3, 0.47);
    highp float l4 = eval_lobe(warp_rc, c4, 0.43);
    highp float l5 = eval_lobe(warp_rc, c5, 0.45);
    highp float l6 = eval_lobe(warp_rc, c6, 0.42);

    highp float lobe_max = max(l0, max(max(max(l1, l2), max(l3, l4)), max(l5, l6)));
    highp float lobe_sum = l0 + l1 + l2 + l3 + l4 + l5 + l6;
    highp float cloud = mix(lobe_max, clamp(lobe_sum * 0.45, 0.0, 1.0), 0.42);

    // Wide vaporous edge feathering so puffs dissolve seamlessly into wispy atmospheric smoke
    highp float edge_guard = 1.0 - smoothstep(0.32, 0.98, r);
    highp float wisp_noise = (n_lo - 0.5) * 0.34 + (n_hi - 0.5) * 0.20;
    highp float density = (cloud * 0.92 + wisp_noise) * edge_guard;

    highp float erode = 0.02 + age_norm * 0.46;
    highp float softness = 0.66 + age_norm * 0.38;
    highp float core_mask = smoothstep(erode, erode + softness, density);
    if (core_mask < 0.004) {
        discard;
    }
    // Convex power (> 1.0) feathers the outer edge softly and softens further as the cloud disperses,
    // plus a delicate wispy mist halo around each lobe silhouette.
    highp float soft_core = pow(max(core_mask, 0.0001), 1.42 + age_norm * 0.35);
    highp float outer_mist = smoothstep(erode * 0.5, erode + softness * 1.15, density) * (0.20 + 0.16 * n_hi) * (1.0 - age_norm);
    highp float puff_mask = clamp(soft_core + outer_mist * (1.0 - soft_core), 0.0, 1.0);

    // Smooth blended 3D dome normal across lobes (silky vapor shading, zero hard seams)
    highp float wsum = max(lobe_sum, 0.001);
    highp vec2 avg_center_r = (c0 * l0 + c1 * l1 + c2 * l2 + c3 * l3 + c4 * l4 + c5 * l5 + c6 * l6) / wsum;
    highp vec2 local_r = rc - avg_center_r;
    highp vec2 local_tb = vec2(local_r.x * cs + local_r.y * sn, -local_r.x * sn + local_r.y * cs);
    highp vec2 soft_n = vec2(
        c.x * 0.58 + local_tb.x * 0.72 + (n_lo - 0.5) * 0.24,
        c.y * 0.58 + local_tb.y * 0.72 + (n_hi - 0.5) * 0.24
    );
    highp float dome_z = sqrt(max(0.08, 1.0 - clamp(dot(soft_n, soft_n), 0.0, 0.92)));
    highp vec3 N_tb = normalize(vec3(soft_n, dome_z));
    highp vec3 N_world = normalize(
        var_cam_right * N_tb.x +
        var_cam_up    * N_tb.y +
        var_cam_back  * N_tb.z
    );

    // 1. Bright daylight sunlit off-white/cream rocket exhaust with soft cumulus self-shadowing
    highp float sun_ndotl = dot(N_tb, var_sun_tb);
    // Strong multiple-scattering wrap light keeps white rocket smoke luminous (brighter than sky)
    highp float sun_wrap = clamp(sun_ndotl * 0.44 + 0.58, 0.0, 1.0);
    highp float soft_ao = mix(0.84, 1.04, clamp(lobe_max * 0.70 + n_lo * 0.30, 0.0, 1.0));
    highp float lit_factor = clamp(sun_wrap * soft_ao * macro_lit, 0.0, 1.0);

    // Soft silver-taupe shadows (cool ocean tint underneath) -> bright sunlit cream/ivory crests
    highp float under_sky = clamp(-N_world.y * 0.5 + 0.5, 0.0, 1.0);
    highp vec3 shadow_col = mix(vec3(0.63, 0.62, 0.59), vec3(0.55, 0.61, 0.67), under_sky * 0.45);
    highp vec3 lit_col = vec3(0.95, 0.93, 0.88);
    highp vec3 col = mix(shadow_col, lit_col, lit_factor) * smoke_color.rgb;

    // 2. Warm golden-yellow internal glow & subsurface bounce from the rocket exhaust flame
    highp float flame_int = flame_start.w;
    if (flame_int > 0.005) {
        highp vec3 ab = flame_end.xyz - flame_start.xyz;
        highp float ab2 = max(dot(ab, ab), 0.001);
        highp float seg_t = clamp(dot(var_world_pos - flame_start.xyz, ab) / ab2, 0.0, 1.0);
        highp vec3 closest = flame_start.xyz + ab * seg_t;
        highp vec3 to_flame = closest - var_world_pos;
        highp float fdist = length(to_flame);
        highp vec3 fdir = to_flame / max(fdist, 0.001);

        highp float light_rad = max(flame_end.w, 1.0);
        highp float norm_d = fdist / light_rad;
        highp float atten = flame_int / (1.0 + norm_d * norm_d * 1.45);
        highp float wide_warm = flame_int / (1.0 + norm_d * norm_d * 0.35);

        highp float f_face = clamp(dot(N_world, fdir) * 0.55 + 0.45, 0.0, 1.0);
        highp float sss = mix(1.15, 0.85, puff_mask);

        // Warm golden-cream bounce on inner billows facing the rocket spear
        highp vec3 near_gold = vec3(1.00, 0.88, 0.52);
        highp vec3 mid_amber = vec3(1.00, 0.72, 0.28);
        highp vec3 f_col = mix(mid_amber, near_gold, smoothstep(0.22, 0.85, atten));

        highp float warm_mix = clamp(atten * (0.48 + 0.58 * f_face) * sss * 0.78, 0.0, 0.82);
        col = mix(col, f_col, warm_mix * 0.55) + f_col * (warm_mix * 0.32) + vec3(1.00, 0.86, 0.58) * (wide_warm * 0.12 * f_face);
    }

    col = clamp(col, vec3(0.0), vec3(0.98));

    // Smooth camera near-plane dissolve & far distance fade
    highp float near_fade = smoothstep(2.0, 6.5, var_depth);
    highp float far_fade = 1.0 - smoothstep(1100.0, 2200.0, var_depth);
    highp float alpha = clamp(puff_mask * smoke_color.a * near_fade * far_fade, 0.0, 0.90);

    gl_FragColor = vec4(col, alpha);
}
