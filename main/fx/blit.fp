varying highp vec2 var_texcoord0;
uniform lowp sampler2D scene_tex;

// x: blit mode (0=passthrough, 1=vol3d, 2=screen_rays, 3=hybrid)
// y: intensity [0..2], z: depth_light [0..1], w: elapsed time
uniform highp vec4 vol_params;
// xyz: camera world position, w: quality detail [0..1.35]
uniform highp vec4 cam_pos;
// xyz: camera world right, w: 1 / proj[0][0]
uniform highp vec4 cam_right;
// xyz: camera world up, w: 1 / proj[1][1]
uniform highp vec4 cam_up;
// xyz: camera world forward (-Z view), w: viewport aspect ratio
uniform highp vec4 cam_fwd;
// xyz: sun direction in view space, w: unused
uniform highp vec4 sun_view;

const highp vec3 SUN_WORLD = vec3(0.3038218, 0.8680623, 0.3906280); // normalize(0.35, 1.0, 0.45)

highp float hash21(highp vec2 p)
{
    p = fract(p * vec2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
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

// Interleaved gradient noise for clean band-free raymarch jitter
highp float ign(highp vec2 frag_xy)
{
    return fract(52.9829189 * fract(dot(frag_xy, vec2(0.06711056, 0.00583715))));
}

// Henyey-Greenstein underwater scattering phase with soft isotropic floor for broadside views
highp float scatter_phase(highp float cos_theta)
{
    highp float g = 0.46;
    highp float denom = max(1.0 + g * g - 2.0 * g * cos_theta, 0.08);
    highp float hg = (1.0 - g * g) / (4.0 * 3.14159265 * pow(denom, 1.5));
    return clamp(0.48 + hg * 1.45, 0.45, 1.65);
}

// Coherent surface-wave caustic beam field evaluated at the ocean surface entry point (y = 0)
highp float surface_beam_field(highp vec2 sp, highp float t, highp float detail)
{
    // Slow-drifting broad wave bundles carve wide sunlit shafts with rich dark water troughs
    highp vec2 warp = vec2(
        sin(sp.y * 0.011 + t * 0.24),
        cos(sp.x * 0.013 - t * 0.19)
    ) * 14.0;
    highp vec2 p = sp + warp;

    highp float broad = vnoise(p * 0.014 + vec2(t * 0.12, -t * 0.08));
    highp float med   = vnoise(p * 0.036 + vec2(-t * 0.21, t * 0.15) + vec2(17.3, 9.1));
    highp float f = broad * 0.62 + med * 0.38;

    if (detail > 0.85) {
        highp float fine = vnoise(p * 0.072 + vec2(t * 0.28, t * 0.20) + vec2(5.7, 23.4));
        f = f * 0.80 + fine * 0.20;
    }

    // Sharpen peaks while letting shadow lanes drop cleanly to 0 for crisp volumetric shafts
    highp float beam = smoothstep(0.40, 0.84, f);
    return beam * beam * (0.65 + 0.55 * smoothstep(0.56, 0.90, med));
}

// Singularity-free 2D screen-space march vector toward the sun direction (works across all 360 deg)
highp vec2 compute_sun_march_span(highp vec2 uv, highp vec2 ndc, highp float aspect, highp float max_span)
{
    highp vec3 v_ray = normalize(vec3(ndc.x * cam_right.w, ndc.y * cam_up.w, -1.0));
    highp vec3 v_next = v_ray + sun_view.xyz * 0.08;
    highp vec2 next_ndc = vec2(
        (v_next.x / max(-v_next.z, 0.05)) / cam_right.w,
        (v_next.y / max(-v_next.z, 0.05)) / cam_up.w
    );
    highp vec2 raw_dir = (next_ndc * 0.5 + 0.5) - uv;
    highp vec2 ac_dir = raw_dir * vec2(aspect, 1.0);
    highp float raw_len = length(ac_dir);
    if (raw_len < 0.0001) {
        return vec2(0.0);
    }
    highp vec2 span = (ac_dir / raw_len) * max_span / vec2(aspect, 1.0);

    // If the sun is in front of the camera, stop at the projected sun disc instead of overshooting
    if (sun_view.z < -0.15) {
        highp vec2 sun_ndc = vec2(
            (sun_view.x / (-sun_view.z)) / cam_right.w,
            (sun_view.y / (-sun_view.z)) / cam_up.w
        );
        highp vec2 to_sun = (sun_ndc * 0.5 + 0.5) - uv;
        highp float d_sun = length(to_sun * vec2(aspect, 1.0));
        if (d_sun < max_span) {
            span = to_sun;
        }
    }
    return span;
}

// Depth-aware 3D world-space volumetric raymarch along camera ray rd up to max_t
highp vec3 eval_volumetric_3d(highp vec3 rd, highp float max_t, highp float jitter, highp float t, highp float detail)
{
    highp float t_start = 10.0;
    highp float span = max_t - t_start;
    if (span <= 1.0) {
        return vec3(0.0);
    }

    int steps = 20;
    if (detail < 0.1) {
        steps = 12;
    } else if (detail < 0.9) {
        steps = 16;
    } else if (detail > 1.15) {
        steps = 24;
    }

    highp float inv_steps = 1.0 / float(steps);
    highp float accum = 0.0;
    highp float height_accum = 0.0;

    for (int i = 0; i < 24; i++) {
        if (i >= steps) {
            break;
        }
        highp float u = (float(i) + jitter) * inv_steps;
        // Quadratic-linear distribution concentrates samples near the submarine for smooth depth precision
        highp float frac_t = u * u * 0.62 + u * 0.38;
        highp float dt_du = (1.24 * u + 0.38) * span * inv_steps;
        highp float dist = t_start + span * frac_t;

        highp vec3 p = cam_pos.xyz + rd * dist;
        if (p.y > 0.0) {
            continue;
        }

        // Project sample point straight up the sun vector to where the beam entered the sea surface (y = 0)
        highp float s_dist = -p.y / SUN_WORLD.y;
        highp vec2 surf_p = p.xz + SUN_WORLD.xz * s_dist;

        highp float beam = surface_beam_field(surf_p, t, detail);

        // Beer-Lambert view extinction + gentle near fade + relative vertical brightness gradient
        highp float near_k = smoothstep(12.0, 52.0, dist);
        highp float ext = exp(-dist * 0.0042);
        highp float v_grad = exp(clamp((p.y - cam_pos.y) * 0.0028, -1.35, 0.72));

        highp float contrib = beam * near_k * ext * v_grad * (dt_du / 260.0);
        accum += contrib;
        height_accum += contrib * clamp((p.y - cam_pos.y) * 0.004 + 0.5, 0.0, 1.0);
    }

    highp float phase = scatter_phase(dot(rd, SUN_WORLD));
    highp float warm_mix = clamp(height_accum / max(accum, 0.0001), 0.0, 1.0);
    highp vec3 deep_col = vec3(0.11, 0.48, 0.72);
    highp vec3 top_col  = vec3(0.36, 0.86, 1.00);
    highp vec3 col = mix(deep_col, top_col, warm_mix);
    return col * (accum * phase * 0.62);
}

// Directional screen-space occlusion & crepuscular ray trace using scene_tex.a depth/occlusion mask
highp vec2 eval_screen_rays(highp vec2 uv, highp vec2 ndc, highp vec3 rd, highp float jitter, highp float t, highp float detail, int steps_override)
{
    highp float aspect = max(cam_fwd.w, 0.5);
    highp vec2 march_span = compute_sun_march_span(uv, ndc, aspect, 0.44);

    int steps = steps_override;
    highp float inv_steps = 1.0 / float(steps);

    highp float ray_light = 0.0;
    highp float occ_accum = 0.0;
    highp float weight_sum = 0.0;

    // Sample overhead wave-shaft field on a mid-water plane (~180 ft out) for coherent ocean sunbeams
    highp float mid_t = 180.0;
    if (rd.y > 0.02) {
        mid_t = min(mid_t, max(20.0, -cam_pos.y / rd.y));
    }

    for (int i = 0; i < 28; i++) {
        if (i >= steps) {
            break;
        }
        highp float u = (float(i) + jitter) * inv_steps;
        highp vec2 suv = uv + march_span * u;
        highp float decay = exp(-u * 1.45);

        // Pixels outside top/side borders are open sunlit water; bottom border fades gently
        highp float unoccluded = 1.0;
        if (suv.x >= 0.0 && suv.x <= 1.0 && suv.y >= 0.0 && suv.y <= 1.0) {
            highp float sa = texture2D(scene_tex, suv).a;
            unoccluded = smoothstep(0.90, 0.985, sa);
        } else if (suv.y < 0.0) {
            unoccluded = smoothstep(-0.15, 0.0, suv.y);
        }

        // Evaluate animated surface sunbeam pattern along each sample's world ray
        highp vec2 sndc = suv * 2.0 - 1.0;
        highp vec3 srd = normalize(
            cam_right.xyz * (sndc.x * cam_right.w) +
            cam_up.xyz    * (sndc.y * cam_up.w) +
            cam_fwd.xyz
        );
        highp vec3 sp3 = cam_pos.xyz + srd * mid_t;
        highp float s_dist = max(0.0, -sp3.y / SUN_WORLD.y);
        highp vec2 surf_p = sp3.xz + SUN_WORLD.xz * s_dist;
        highp float beam = 0.25 + 0.95 * surface_beam_field(surf_p, t, detail);

        ray_light += unoccluded * beam * decay;
        occ_accum += unoccluded * decay;
        weight_sum += decay;
    }

    highp float norm = 1.0 / max(weight_sum, 0.0001);
    return vec2(ray_light * norm, occ_accum * norm);
}

// Fast Approximate Anti-Aliasing (FXAA) for the final scene blit pass.
// level: 1 = LOW, 2 = MED, 3 = HIGH
highp vec3 eval_fxaa(highp vec2 uv, highp vec2 inv_res, highp float level)
{
    highp float span_max = (level < 1.5) ? 4.0 : ((level < 2.5) ? 6.0 : 8.0);
    highp float reduce_mul = (level < 1.5) ? (1.0 / 6.0) : ((level < 2.5) ? (1.0 / 8.0) : (1.0 / 12.0));
    highp float reduce_min = (level < 1.5) ? (1.0 / 64.0) : ((level < 2.5) ? (1.0 / 128.0) : (1.0 / 256.0));

    highp vec3 luma_w = vec3(0.299, 0.587, 0.114);
    highp vec3 rgb_nw = texture2D(scene_tex, uv + vec2(-1.0, -1.0) * inv_res).rgb;
    highp vec3 rgb_ne = texture2D(scene_tex, uv + vec2( 1.0, -1.0) * inv_res).rgb;
    highp vec3 rgb_sw = texture2D(scene_tex, uv + vec2(-1.0,  1.0) * inv_res).rgb;
    highp vec3 rgb_se = texture2D(scene_tex, uv + vec2( 1.0,  1.0) * inv_res).rgb;
    highp vec3 rgb_m  = texture2D(scene_tex, uv).rgb;

    highp float luma_nw = dot(rgb_nw, luma_w);
    highp float luma_ne = dot(rgb_ne, luma_w);
    highp float luma_sw = dot(rgb_sw, luma_w);
    highp float luma_se = dot(rgb_se, luma_w);
    highp float luma_m  = dot(rgb_m,  luma_w);

    highp float luma_min = min(luma_m, min(min(luma_nw, luma_ne), min(luma_sw, luma_se)));
    highp float luma_max = max(luma_m, max(max(luma_nw, luma_ne), max(luma_sw, luma_se)));

    highp vec2 dir;
    dir.x = -((luma_nw + luma_ne) - (luma_sw + luma_se));
    dir.y =  ((luma_nw + luma_sw) - (luma_ne + luma_se));

    highp float dir_reduce = max((luma_nw + luma_ne + luma_sw + luma_se) * (0.25 * reduce_mul), reduce_min);
    highp float rcp_dir_min = 1.0 / (min(abs(dir.x), abs(dir.y)) + dir_reduce);
    dir = clamp(dir * rcp_dir_min, vec2(-span_max), vec2(span_max)) * inv_res;

    highp vec3 rgb_a = 0.5 * (
        texture2D(scene_tex, uv + dir * (1.0 / 3.0 - 0.5)).rgb +
        texture2D(scene_tex, uv + dir * (2.0 / 3.0 - 0.5)).rgb
    );
    highp vec3 rgb_b = rgb_a * 0.5 + 0.25 * (
        texture2D(scene_tex, uv + dir * -0.5).rgb +
        texture2D(scene_tex, uv + dir *  0.5).rgb
    );

    highp float luma_b = dot(rgb_b, luma_w);
    if (luma_b < luma_min || luma_b > luma_max) {
        return rgb_a;
    }
    return rgb_b;
}

void main()
{
    highp float mode = vol_params.x;

    // Final blit copy pass (mode == 0): optionally apply FXAA (vol_params.z = 1..3)
    if (mode < 0.5) {
        highp float aa_level = vol_params.z;
        if (aa_level >= 0.5) {
            highp vec3 aa_col = eval_fxaa(var_texcoord0, sun_view.xy, aa_level);
            gl_FragColor = vec4(aa_col, 1.0);
        } else {
            highp vec4 scene = texture2D(scene_tex, var_texcoord0);
            gl_FragColor = vec4(scene.rgb, 1.0);
        }
        return;
    }

    highp vec4 scene = texture2D(scene_tex, var_texcoord0);
    highp float intensity = vol_params.y;
    highp float dl = vol_params.z;

    if (intensity < 0.005 || dl < 0.02 || cam_pos.y >= 0.0) {
        gl_FragColor = vec4(scene.rgb, 1.0);
        return;
    }

    highp float t = vol_params.w;
    highp float detail = cam_pos.w;
    highp float dl_sq = dl * dl;
    highp vec2 ndc = var_texcoord0 * 2.0 - 1.0;
    highp vec3 rd = normalize(
        cam_right.xyz * (ndc.x * cam_right.w) +
        cam_up.xyz    * (ndc.y * cam_up.w) +
        cam_fwd.xyz
    );
    highp float jitter = ign(gl_FragCoord.xy);

    // Decode linear camera distance from scene_tex.a (1.0 = open water, <0.99 = solid geometry)
    highp float is_open = smoothstep(0.985, 0.995, scene.a);
    highp float max_t = mix(scene.a * 600.0, 520.0, is_open);
    if (rd.y > 0.001) {
        highp float t_surf = max(0.0, -cam_pos.y / rd.y);
        max_t = min(max_t, t_surf);
    }

    highp vec3 scatter = vec3(0.0);

    if (mode < 1.5) {
        // MODE 3: VOLUMETRIC 3D (depth-aware 3D world-space raymarching)
        scatter = eval_volumetric_3d(rd, max_t, jitter, t, detail) * (dl_sq * intensity);
    } else if (mode < 2.5) {
        // MODE 4: SCREEN RAYS (crepuscular god rays with real submarine occlusion shadows)
        int rsteps = (detail < 0.1) ? 14 : ((detail < 0.9) ? 20 : 28);
        highp vec2 sr = eval_screen_rays(var_texcoord0, ndc, rd, jitter, t, detail, rsteps);
        highp float phase = scatter_phase(dot(rd, SUN_WORLD));
        highp float up_grad = smoothstep(-0.65, 0.55, rd.y);
        // Gentle light wrap across submarine hull edges while keeping dark anechoic hull contrast crisp
        highp float hull_keep = mix(mix(0.24, 0.62, clamp(scene.a * 1.45, 0.0, 1.0)), 1.0, is_open);
        highp vec3 ray_col = mix(vec3(0.14, 0.54, 0.78), vec3(0.38, 0.88, 1.00), up_grad);
        scatter = ray_col * (sr.x * phase * hull_keep * (0.40 + 0.35 * up_grad) * dl_sq * intensity);
    } else {
        // MODE 5: HYBRID (3D volumetric shafts + real submarine shadow carving)
        highp vec3 vol3d = eval_volumetric_3d(rd, max_t, jitter, t, detail);
        int ssteps = (detail < 0.1) ? 10 : ((detail < 0.9) ? 14 : 18);
        highp vec2 sr = eval_screen_rays(var_texcoord0, ndc, rd, jitter, t, detail, ssteps);

        // Carve real dark volumetric shadow shafts behind/below the submarine hull & sail
        highp float shadow_factor = mix(0.24, 1.0, sr.y);
        highp float shadow_apply = mix(0.55, 1.0, is_open);
        highp float occ_mod = mix(1.0, shadow_factor, shadow_apply);

        // Subtle crepuscular edge-glow where sunlit water peeks around the hull silhouette
        highp float phase = scatter_phase(dot(rd, SUN_WORLD));
        highp float hull_wrap = mix(0.16, 0.24, is_open);
        highp vec3 crep = vec3(0.28, 0.78, 0.96) * (sr.x * phase * hull_wrap);

        scatter = (vol3d * occ_mod * 0.92 + crep) * (dl_sq * intensity);
    }

    // Soft screen-like compositing preserves dark marine contrast and prevents harsh white clipping
    highp vec3 final_col = scene.rgb + scatter * (vec3(1.0) - scene.rgb * 0.82);
    gl_FragColor = vec4(final_col, 1.0);
}
