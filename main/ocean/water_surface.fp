varying highp vec3 var_world_pos;
varying highp vec4 var_view_pos;
varying highp vec2 var_texcoord0;

uniform highp vec4 time;       // x: elapsed, y: surface_y, z: quality detail [0..1.35]
uniform highp vec4 cam_pos;    // xyz: camera world pos, w: show_outline
uniform highp vec4 wake_sub;   // xy: sub (x, z), zw: sub forward (fx, fz)
uniform highp vec4 wake_sub_p; // x: depth_m, y: speed_kts, z: beam_size, w: half_len
uniform highp vec4 wake_torp;  // xy: torp (x, z), zw: torp forward (fx, fz)
uniform highp vec4 wake_torp_p;// x: depth_m, y: speed_kts, z: beam_size, w: half_len
uniform highp vec4 splash_ring;// xy: splash world (x, z), z: start_time, w: energy

// Fast non-periodic 2D value noise to break up repeating sine patterns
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
    highp float a = hash21(i);
    highp float b = hash21(i + vec2(1.0, 0.0));
    highp float c = hash21(i + vec2(0.0, 1.0));
    highp float d = hash21(i + vec2(1.0, 1.0));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

highp float fbm2(highp vec2 p)
{
    highp float v = vnoise(p) * 0.65;
    v += vnoise(p * 2.07 + vec2(17.3, -9.2)) * 0.35;
    return v;
}

// Multi-directional trochoidal ocean wave height & analytical gradient (x: h, yz: dh/dx, dh/dz)
highp vec3 ocean_waves(highp vec2 p, highp float t, highp float detail, highp float dist_atten, highp float chop_mask)
{
    highp float h = 0.0;
    highp vec2 g = vec2(0.0);

    // Gently attenuate primary swell gradients near the horizon to prevent parallel banding
    highp float swell_atten = mix(0.28, 1.0, dist_atten);

    // Wave 1: primary ocean swell (scaled for 1 Defold unit = 1 ft)
    highp vec2 d1 = normalize(vec2(0.86, 0.51));
    highp float ph1 = dot(p, d1) * 0.048 + t * 1.05;
    highp float s1 = sin(ph1);
    highp float c1 = cos(ph1);
    h += s1 * 0.48 * swell_atten;
    g += d1 * (c1 * 0.048 * 0.48 * 2.2 * swell_atten);

    // Wave 2: cross swell
    highp vec2 d2 = normalize(vec2(-0.42, 0.91));
    highp float ph2 = dot(p, d2) * 0.078 - t * 1.35;
    highp float s2 = sin(ph2);
    highp float c2 = cos(ph2);
    h += s2 * 0.32 * swell_atten;
    g += d2 * (c2 * 0.078 * 0.32 * 2.2 * swell_atten);

    // Wave 3: mid chop (domain-warped smoothly by swells & wind patches)
    highp vec2 pw = p + g * 12.0;
    highp float chop_scale = mix(0.65, 1.25, chop_mask);
    highp vec2 d3 = normalize(vec2(0.32, -0.95));
    highp float ph3 = dot(pw, d3) * 0.16 + t * 2.0;
    highp float a3 = 0.16 * dist_atten * chop_scale;
    h += sin(ph3) * a3;
    g += d3 * (cos(ph3) * 0.16 * a3 * 2.0);

    // Wave 4: secondary wind chop
    highp vec2 d4 = normalize(vec2(-0.88, -0.47));
    highp float ph4 = dot(pw, d4) * 0.28 - t * 2.6;
    highp float a4 = 0.095 * dist_atten * chop_scale;
    h += sin(ph4) * a4;
    g += d4 * (cos(ph4) * 0.28 * a4 * 2.0);

    // High-frequency capillary ripples on MEDIUM / HIGH / ULTRA
    if (detail > 0.2) {
        highp float hi_atten = dist_atten * dist_atten;
        highp vec2 d5 = normalize(vec2(0.64, -0.77));
        highp float ph5 = dot(pw, d5) * 0.56 + t * 3.4;
        highp float a5 = 0.042 * hi_atten * chop_scale;
        h += sin(ph5) * a5;
        g += d5 * (cos(ph5) * 0.56 * a5 * 1.8);

        highp vec2 d6 = normalize(vec2(-0.21, 0.98));
        highp float ph6 = dot(pw, d6) * 0.95 - t * 4.2;
        highp float a6 = 0.022 * hi_atten * chop_scale * min(detail, 1.35);
        h += sin(ph6) * a6;
        g += d6 * (cos(ph6) * 0.95 * a6 * 1.8);
    }

    return vec3(h, g.x, g.y);
}

// Evaluate Kelvin V-wake + turbulent aerated prop-wash foam for a moving submerged/surfaced object
// Returns vec3(foam, grad_x, grad_z)
highp vec3 eval_wake(highp vec2 world_xz, highp vec4 obj_pose, highp vec4 obj_params, highp float t)
{
    highp float depth_m = obj_params.x;
    highp float speed_kts = abs(obj_params.y);
    highp float obj_size = obj_params.z;
    highp float half_len = obj_params.w;

    if (speed_kts < 1.0) {
        return vec3(0.0);
    }

    // Depth falloff proportional to object size (big sub disturbs surface deeper than small torpedo)
    highp float max_d = 4.0 + obj_size * 2.2;
    if (depth_m > max_d) {
        return vec3(0.0);
    }
    highp float depth_f = exp(-max(depth_m, 0.0) / (1.8 + obj_size * 0.85)) * smoothstep(max_d, max_d * 0.25, depth_m);
    highp float speed_f = smoothstep(1.5, 14.0, speed_kts) * clamp(speed_kts / 24.0, 0.25, 2.2);
    highp float strength = depth_f * speed_f;
    if (strength < 0.004) {
        return vec3(0.0);
    }

    highp vec2 fwd = normalize(obj_pose.zw);
    highp vec2 right = vec2(-fwd.y, fwd.x);
    highp vec2 delta = world_xz - obj_pose.xy;

    // along > 0 is behind the object center
    highp float along = dot(delta, -fwd);
    highp float across = dot(delta, right);
    highp float abs_a = abs(across);

    // Wake length scales with speed & object size
    highp float wake_len = (16.0 + obj_size * 11.5) * (0.45 + speed_kts * 0.055);
    highp float along_bow = along + half_len * 0.7;
    if (along_bow < -obj_size || along_bow > wake_len) {
        return vec3(0.0);
    }

    highp float tail_fade = smoothstep(0.0, max(2.0, obj_size * 0.7), along_bow)
                          * (1.0 - smoothstep(wake_len * 0.15, wake_len, along_bow));

    // 1. Kelvin V-wake arms (~19.5 deg half-angle)
    highp float arm_center = obj_size * 0.35 + max(along_bow, 0.0) * 0.34;
    highp float arm_width = obj_size * 0.38 + max(along_bow, 0.0) * 0.052;
    highp float dist_to_arm = abs(abs_a - arm_center);
    highp float arm_env = exp(-(dist_to_arm * dist_to_arm) / max(arm_width * arm_width, 0.08));

    highp float k_freq = 1.15 / (0.65 + obj_size * 0.12);
    highp float arm_phase = (along_bow - abs_a * 1.35) * k_freq - t * (2.6 + speed_kts * 0.08);
    highp float arm_crest = sin(arm_phase);
    highp float arm_slope = cos(arm_phase) * arm_env * tail_fade * strength;

    // Organic frothy noise along the Kelvin arms (breaks up comb-like stripes)
    highp float fn1 = vnoise(world_xz * 0.22 + vec2(t * 0.35, -t * 0.28));
    highp float fn2 = vnoise(world_xz * 0.65 - vec2(t * 0.55, t * 0.41));
    highp float foam_noise = clamp(0.28 + 0.55 * fn1 + 0.42 * fn2, 0.0, 1.0);
    highp float v_foam = arm_env * tail_fade * strength * (0.48 + 0.32 * max(arm_crest, 0.0)) * foam_noise;

    // 2. Turbulent aerated center prop-wash trail behind the stern
    highp float along_stern = along - half_len * 0.55;
    highp float core_foam = 0.0;
    if (along_stern > -obj_size * 0.8 && along_stern < wake_len * 0.92) {
        highp float core_fade = smoothstep(-obj_size * 0.8, max(1.2, obj_size * 0.5), along_stern)
                              * (1.0 - smoothstep(wake_len * 0.08, wake_len * 0.92, along_stern));
        highp float core_w = obj_size * 0.48 + max(along_stern, 0.0) * 0.048;
        highp float core_env = exp(-(abs_a * abs_a) / max(core_w * core_w, 0.06));
        highp float boil = clamp(0.52 + 0.42 * fn2 + 0.22 * sin(along_stern * 1.2 - t * 4.2 + across * 1.6), 0.0, 1.0);
        core_foam = core_env * core_fade * strength * boil * 0.95;
    }

    // Bow splash foam right at the leading edge when surfacing/skimming
    highp float bow_dist = length(vec2(along + half_len * 0.75, across));
    highp float bow_foam = exp(-(bow_dist * bow_dist) / max(obj_size * obj_size * 0.55, 0.15)) * strength * foam_noise * 0.75;

    highp float total_foam = clamp(v_foam + core_foam + bow_foam, 0.0, 1.0);

    // Perturb surface normal along the Kelvin V-crests
    highp vec2 arm_dir = normalize(right * sign(across + 0.0001) - fwd * 0.34);
    highp vec2 grad = arm_dir * (arm_slope * 0.28 * clamp(obj_size * 0.25 + 0.55, 0.5, 1.6));

    return vec3(total_foam, grad.x, grad.y);
}

highp vec3 eval_sky(highp vec3 dir, highp vec3 sun_dir)
{
    highp float up = clamp(dir.y, 0.0, 1.0);
    highp vec3 sky_zenith  = vec3(0.11, 0.34, 0.68);
    highp vec3 sky_mid     = vec3(0.28, 0.56, 0.82);
    highp vec3 sky_horizon = vec3(0.64, 0.80, 0.90);
    highp vec3 col = mix(sky_horizon, sky_mid, smoothstep(0.0, 0.28, up));
    col = mix(col, sky_zenith, smoothstep(0.20, 0.88, up));

    highp float sun_dot = max(dot(dir, sun_dir), 0.0001);
    highp float halo = pow(sun_dot, 8.0) * 0.28 + pow(sun_dot, 64.0) * 0.75;
    highp float disc = smoothstep(0.9985, 0.9996, sun_dot) * 2.2;
    col += vec3(1.0, 0.94, 0.82) * (halo + disc);
    return col;
}

void main()
{
    highp float t = time.x;
    highp float surface_y = time.y;
    highp float detail = time.z;
    highp vec3 sun_dir = normalize(vec3(0.35, 1.0, 0.45));

    highp vec3 to_frag = var_world_pos - cam_pos.xyz;
    highp float dist_cam = length(to_frag);
    highp vec3 view_ray = to_frag / max(dist_cam, 0.0001);
    highp vec3 V = -view_ray;

    // Smoothly attenuate high-frequency waves at distance to prevent horizon aliasing
    highp float dist_atten = 1.0 / (1.0 + dist_cam * 0.0045);
    // Broad wind-patch variation breaks up calm vs. choppy ocean zones
    highp float patch_n = fbm2(var_world_pos.xz * 0.0038 + vec2(t * 0.015, -t * 0.011));
    highp vec3 w = ocean_waves(var_world_pos.xz, t, detail, dist_atten, patch_n);

    // Combine submarine and torpedo wakes
    highp vec3 wk_sub  = eval_wake(var_world_pos.xz, wake_sub,  wake_sub_p,  t);
    highp vec3 wk_torp = eval_wake(var_world_pos.xz, wake_torp, wake_torp_p, t);
    highp float foam = clamp(wk_sub.x + wk_torp.x, 0.0, 1.0);
    highp vec2 total_grad = w.yz + wk_sub.yz + wk_torp.yz;

    // Expanding impact foam ring & concentric ripples from recent breach / water-entry splash
    highp float sp_energy = splash_ring.w;
    highp float sp_age = t - splash_ring.z;
    if (sp_energy > 0.01 && sp_age >= 0.0 && sp_age < 6.5) {
        highp vec2 sp_delta = var_world_pos.xz - splash_ring.xy;
        highp float sp_r = length(sp_delta);
        highp float ring_radius = 1.2 * sp_energy + sp_age * (4.2 + sp_energy * 2.1);
        highp float ring_w = 1.2 + sp_energy * 1.1 + sp_age * 0.65;
        highp float life_fade = (1.0 - smoothstep(0.4, 6.5, sp_age));
        highp float ring_env = exp(-((sp_r - ring_radius) * (sp_r - ring_radius)) / max(ring_w * ring_w, 0.25));
        highp float core_boil = exp(-(sp_r * sp_r) / max((ring_w * 1.4) * (ring_w * 1.4), 0.4)) * (1.0 - smoothstep(0.0, 2.8, sp_age));
        highp float sp_noise = clamp(0.62 + 0.38 * sin(sp_r * 2.2 - t * 6.0) * cos(atan(sp_delta.y, sp_delta.x) * 5.0 + t * 2.0), 0.0, 1.0);
        highp float sp_foam = (ring_env * 0.85 + core_boil * 0.95) * life_fade * sp_noise * clamp(sp_energy * 0.55, 0.35, 1.0);
        foam = clamp(foam + sp_foam, 0.0, 1.0);
        if (sp_r > 0.05) {
            highp vec2 sp_dir = sp_delta / sp_r;
            highp float wave_slope = cos((sp_r - ring_radius) * (2.6 / (0.6 + sp_energy * 0.2))) * ring_env * life_fade * 0.35;
            total_grad += sp_dir * wave_slope;
        }
    }

    // Natural wind whitecaps clustered by noise instead of evenly spaced bands
    highp float slope_mag = length(w.yz);
    highp float cap_noise = vnoise(var_world_pos.xz * 0.045 + vec2(t * 0.08, -t * 0.05));
    highp float wind_cap = smoothstep(0.22, 0.42, slope_mag)
                         * smoothstep(0.28, 0.72, w.x)
                         * smoothstep(0.35, 0.75, patch_n * 0.7 + cap_noise * 0.5)
                         * 0.42 * dist_atten;
    foam = clamp(foam + wind_cap, 0.0, 1.0);

    highp vec3 N = normalize(vec3(-total_grad.x, 1.0, -total_grad.y));

    if (cam_pos.y >= surface_y) {
        // --- ABOVE WATER VIEW ---
        highp float ndv = clamp(dot(N, V), 0.001, 1.0);
        highp float fresnel = 0.02 + 0.98 * pow(1.0 - ndv, 5.0);

        highp vec3 R = reflect(view_ray, N);
        R.y = max(R.y, 0.01);
        highp vec3 sky_refl = eval_sky(normalize(R), sun_dir);

        // Deep ocean water body with subtle large-scale indigo/teal variation + subsurface crest scatter
        highp vec3 deep_water = mix(vec3(0.008, 0.058, 0.125), vec3(0.014, 0.092, 0.155), patch_n);
        highp float crest_scatter = pow(max(dot(sun_dir, view_ray), 0.0), 2.0) * smoothstep(-0.1, 0.65, w.x) * (1.0 - ndv * 0.5);
        highp vec3 water_col = deep_water + vec3(0.03, 0.24, 0.30) * (0.28 + crest_scatter * 1.4);

        // Crisp sun glitter specular on wave facets
        highp vec3 H = normalize(sun_dir + V);
        highp float spec_tight = pow(max(dot(N, H), 0.0001), 160.0) * 1.4;
        highp float spec_broad = pow(max(dot(N, H), 0.0001), 24.0) * 0.18;
        highp vec3 sun_spec = vec3(1.0, 0.96, 0.86) * (spec_tight + spec_broad);

        highp vec3 col = mix(water_col, sky_refl, clamp(fresnel * 1.15, 0.04, 0.96)) + sun_spec;

        // Blend bright aerated sea foam from wakes & whitecaps
        highp vec3 foam_col = vec3(0.84, 0.93, 0.97) * (0.78 + 0.22 * max(dot(N, sun_dir), 0.0));
        col = mix(col, foam_col, foam);

        // Seamless atmospheric horizon mist matching ocean_bg.fp sky horizon all the way to the 2450 ft disc edge
        highp float horizon_fog = clamp(1.0 - exp(-0.00075 * max(dist_cam - 200.0, 0.0)), 0.0, 1.0);
        horizon_fog = max(horizon_fog, smoothstep(1300.0, 2320.0, dist_cam));
        highp vec3 horizon_col = vec3(0.64, 0.80, 0.90);
        col = mix(col, horizon_col, horizon_fog);

        // Transparency: translucent up close, reaching 100% opaque by 40 meters (131.23 ft)
        highp float dist_opaque = smoothstep(30.0, 131.23, dist_cam);
        highp float alpha = clamp(max(max(dist_opaque, fresnel * 0.88), foam * 0.95), 0.32, 1.0);
        // If holding Shift tactical outline mode, keep slightly transparent so outlines remain crisp
        if (cam_pos.w > 0.5) {
            alpha = min(alpha, 0.55);
        }

        gl_FragColor = vec4(col, alpha);
    } else {
        // --- UNDERWATER LOOKING UP AT THE SURFACE (Snell's Window) ---
        highp vec3 N_down = -N;
        highp float cos_t = clamp(dot(N_down, V), 0.0, 1.0);
        // Critical angle for water->air is ~48.6 deg (cos ~ 0.66)
        highp float snell = smoothstep(0.56, 0.78, cos_t);

        highp vec3 sky_up = vec3(0.28, 0.72, 0.88) + vec3(0.55, 0.75, 0.70) * pow(max(dot(view_ray, sun_dir), 0.0001), 10.0);
        highp vec3 tir_col = vec3(0.014, 0.085, 0.155) + vec3(0.02, 0.09, 0.14) * max(w.x, 0.0);
        highp vec3 col = mix(tir_col, sky_up, snell);

        // Churning white wake visible from underneath
        col = mix(col, vec3(0.65, 0.88, 0.95), foam * 0.85);

        highp float far_fade = 1.0 - smoothstep(420.0, 1500.0, dist_cam);
        highp float alpha = clamp((0.35 + 0.55 * snell + foam * 0.5) * far_fade, 0.0, 0.92);
        gl_FragColor = vec4(col, alpha);
    }
}