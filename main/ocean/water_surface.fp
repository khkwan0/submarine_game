#version 140

in highp vec3 var_world_pos;
in highp vec4 var_view_pos;
in highp vec2 var_texcoord0;

out highp vec4 color_out;

uniform sampler2D shadow_map;

uniform fragment_inputs
{
    highp vec4 time;       // x: elapsed, y: surface_y, z: quality detail [0..1.35], w: sea_state 0..6
    highp vec4 cam_pos;    // xyz: camera world pos, w: show_outline
    highp vec4 wake0;      // xy: world (x, z), zw: forward (fx, fz)
    highp vec4 wake0_p;    // x: depth_m, y: speed_kts, z: beam_ft, w: half_len_ft
    highp vec4 wake0_q;    // x: foam, y: persist, z: turn, w: screws
    highp vec4 wake1;
    highp vec4 wake1_p;
    highp vec4 wake1_q;
    highp vec4 wake2;
    highp vec4 wake2_p;
    highp vec4 wake2_q;
    highp vec4 wake3;
    highp vec4 wake3_p;
    highp vec4 wake3_q;
    highp vec4 wake_s0;    // xy: stamp (x, z), z: birth time, w: energy
    highp vec4 wake_s1;
    highp vec4 wake_s2;
    highp vec4 wake_s3;
    highp vec4 wake_s4;
    highp vec4 wake_s5;
    highp vec4 wake_s6;
    highp vec4 wake_s7;
    highp vec4 wake_s8;
    highp vec4 wake_s9;
    highp vec4 wake_s10;
    highp vec4 wake_s11;
    highp vec4 wake_s12;
    highp vec4 wake_s13;
    highp vec4 wake_s14;
    highp vec4 wake_s15;
    highp vec4 splash_r0;  // xy: splash world (x, z), z: start_time, w: energy
    highp vec4 splash_r1;
    highp vec4 splash_r2;
    highp vec4 splash_r3;
    highp vec4 splash_r4;
    highp vec4 splash_r5;
    highp vec4 splash_r6;
    highp vec4 splash_r7;
    highp vec4 shadow_r0;
    highp vec4 shadow_r1;
    highp vec4 shadow_r2;
};

highp float sample_shadow_depth(highp vec2 uv)
{
    highp vec2 rg = texture(shadow_map, uv).rg;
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
    highp float bias = max(0.0012 * (1.0 - ndl), 0.0005);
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

// Fast non-periodic 2D hash
highp float hash21(highp vec2 p)
{
    p = fract(p * vec2(127.1, 311.7));
    p += dot(p, p.yx + 34.53);
    return fract(p.x * p.y);
}

// Smooth C2 quintic value noise with exact analytical gradient: vec3(val, dval/dx, dval/dy)
highp vec3 vnoise_d(highp vec2 p)
{
    highp vec2 i = floor(p);
    highp vec2 f = fract(p);
    highp vec2 u  = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    highp vec2 du = 30.0 * f * f * (f * (f - 2.0) + 1.0);

    highp float a = hash21(i);
    highp float b = hash21(i + vec2(1.0, 0.0));
    highp float c = hash21(i + vec2(0.0, 1.0));
    highp float d = hash21(i + vec2(1.0, 1.0));

    highp float k0 = a;
    highp float k1 = b - a;
    highp float k2 = c - a;
    highp float k3 = a - b - c + d;

    highp float val = k0 + k1 * u.x + k2 * u.y + k3 * u.x * u.y;
    highp vec2 grad = du * vec2(k1 + k3 * u.y, k2 + k3 * u.x);
    return vec3(val, grad.x, grad.y);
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

// Multi-octave organic FBM for wind patches and frothy foam lace
highp float fbm3(highp vec2 p)
{
    highp float v = vnoise(p) * 0.54;
    highp vec2 p2 = mat2(0.80, -0.60, 0.60, 0.80) * p * 2.07 + vec2(17.3, -9.2);
    v += vnoise(p2) * 0.30;
    highp vec2 p3 = mat2(0.80, 0.60, -0.60, 0.80) * p2 * 2.13 + vec2(-11.7, 23.4);
    v += vnoise(p3) * 0.16;
    return v;
}

// Evaluates an anisotropic rotated noise octave in world XZ and returns vec3(val, d/dx, d/dz)
highp vec3 aniso_octave(highp vec2 p, highp mat2 rot, highp vec2 scale, highp vec2 drift)
{
    highp vec2 q = (rot * p) * scale + drift;
    highp vec3 n = vnoise_d(q);
    highp vec2 g_scaled = n.yz * scale;
    // Transpose of rot = inverse of orthonormal 2D rotation
    highp vec2 g_world = vec2(
        rot[0][0] * g_scaled.x + rot[0][1] * g_scaled.y,
        rot[1][0] * g_scaled.x + rot[1][1] * g_scaled.y
    );
    return vec3(n.x - 0.5, g_world.x, g_world.y);
}

// Pixel footprint along a wave direction. Grazing views stretch this ellipse,
// so unresolved crests fade while detail across the view stays sharper.
highp float aniso_wave_fade(highp float wavelength, highp vec2 dir, highp vec2 fp_dx, highp vec2 fp_dy)
{
    highp float fx = dot(fp_dx, dir);
    highp float fy = dot(fp_dy, dir);
    highp float footprint = sqrt(fx * fx + fy * fy);
    return 1.0 - smoothstep(wavelength * 0.10, wavelength * 0.28, footprint);
}

highp float aniso_noise_fade(highp float wavelength, highp vec2 fp_dx, highp vec2 fp_dy)
{
    highp float footprint = max(length(fp_dx), length(fp_dy));
    return 1.0 - smoothstep(wavelength * 0.10, wavelength * 0.28, footprint);
}

// Mirror build_water_surface.py radial bands and SEGMENTS = 1024.
highp float mesh_spacing(highp float radius_ft)
{
    highp float radial = 6.0;
    radial = mix(radial, 12.0, smoothstep(200.0, 280.0, radius_ft));
    radial = mix(radial, 18.0, smoothstep(640.0, 760.0, radius_ft));
    radial = mix(radial, 22.0, smoothstep(1700.0, 1900.0, radius_ft));
    radial = mix(radial, 32.0, smoothstep(4300.0, 4700.0, radius_ft));
    radial = mix(radial, 56.0, smoothstep(8600.0, 9400.0, radius_ft));
    radial = mix(radial, 90.0, smoothstep(15400.0, 16600.0, radius_ft));
    highp float angular = radius_ft * 0.0061359; // 2 * sin(pi / 1024)
    return max(radial, angular);
}

// Drop a geometric train once the camera-centered rings can no longer carry it.
// Undersampled rings otherwise beat against the swell in one distance band.
highp float mesh_wave_fade(highp float wavelength, highp float radius_ft)
{
    highp float samples = wavelength / max(mesh_spacing(radius_ft), 0.001);
    return smoothstep(2.4, 4.0, samples);
}

// Multi-scale realistic ocean wave height & analytical gradient: vec3(h, dh/dx, dh/dz)
// Combines phase-warped trochoidal swells + multi-octave anisotropic capillary ripples
// large_keep scales the two longest swells; geometric displacement now carries those silhouettes.
highp vec3 ocean_waves(highp vec2 p, highp float t, highp float detail, highp float dist_cam, highp float graze_atten, highp float chop_mask, highp float large_keep, highp vec2 fp_dx, highp vec2 fp_dy)
{
    highp float h = 0.0;
    highp vec2 g = vec2(0.0);

    // Separate frequency-band distance attenuation to eliminate horizon moire & sparkle
    highp float atten_swell = (1.0 / (1.0 + dist_cam * 0.0012)) * mix(0.24, 1.0, graze_atten);
    highp float atten_mid   = (1.0 / (1.0 + dist_cam * 0.0034)) * mix(0.16, 1.0, graze_atten);
    highp float atten_cap   = (1.0 / (1.0 + dist_cam * 0.0078)) * mix(0.10, 1.0, graze_atten);
    highp float atten_micro = (1.0 / (1.0 + dist_cam * 0.0170)) * mix(0.06, 1.0, graze_atten);

    highp float chop_scale = mix(0.62, 1.35, chop_mask);

    // Strong low-frequency phase warp so shaded swells bend instead of repeating as straight stripes
    highp float warp1 = (vnoise(p * 0.0062 + vec2(t * 0.022, -t * 0.015)) - 0.5) * 6.8;
    highp float warp2 = (vnoise(p * 0.0094 + vec2(-t * 0.018, t * 0.026)) - 0.5) * 5.6;
    highp float break_a = mix(0.38, 1.18, vnoise(p * 0.0041 + vec2(t * 0.010, -t * 0.007)));
    highp float break_b = mix(0.34, 1.16, vnoise(p * 0.0053 + vec2(-t * 0.008, t * 0.012)));

    // 1. Primary broad North Atlantic / Pacific rolling swell (~115 ft wavelength)
    {
        highp vec2 d1 = vec2(0.841, 0.541);
        highp float k1 = 0.054;
        highp float ph = dot(p, d1) * k1 + warp1 + t * 0.92;
        highp float s = sin(ph);
        highp float c = cos(ph);
        highp float a = 0.62 * atten_swell * large_keep * break_a * aniso_wave_fade(6.2831853 / k1, d1, fp_dx, fp_dy);
        h += (s + 0.18 * (s * s - 0.5)) * a;
        g += d1 * (c * (1.0 + 0.36 * s) * k1 * a * 3.10);
    }

    // 2. Secondary cross swell (~68 ft wavelength)
    {
        highp vec2 d2 = vec2(0.391, 0.920);
        highp float k2 = 0.092;
        highp float ph = dot(p, d2) * k2 + warp2 - t * 1.18;
        highp float s = sin(ph);
        highp float c = cos(ph);
        highp float a = 0.38 * atten_swell * large_keep * break_b * aniso_wave_fade(6.2831853 / k2, d2, fp_dx, fp_dy);
        h += (s + 0.18 * (s * s - 0.5)) * a;
        g += d2 * (c * (1.0 + 0.36 * s) * k2 * a * 3.00);
    }

    // 3. Mid rolling chop (~38 ft wavelength, advected slightly by primary swell slopes)
    highp vec2 pw = p + g * 11.0;
    {
        highp vec2 d3 = vec2(0.958, -0.287);
        highp float k3 = 0.165;
        highp float ph = dot(pw, d3) * k3 + warp1 * 0.7 + t * 1.68;
        highp float s = sin(ph);
        highp float c = cos(ph);
        highp float a = 0.12 * atten_mid * chop_scale * break_a * aniso_wave_fade(6.2831853 / k3, d3, fp_dx, fp_dy);
        h += (s + 0.22 * (s * s - 0.5)) * a;
        g += d3 * (c * (1.0 + 0.44 * s) * k3 * a * 2.85);
    }

    // 4. Short opposing wind chop (~22 ft wavelength)
    {
        highp vec2 d4 = vec2(-0.342, 0.940);
        highp float k4 = 0.285;
        highp float ph = dot(pw, d4) * k4 - warp2 * 0.8 - t * 2.25;
        highp float s = sin(ph);
        highp float c = cos(ph);
        highp float a = 0.07 * atten_mid * chop_scale * break_b * aniso_wave_fade(6.2831853 / k4, d4, fp_dx, fp_dy);
        h += (s + 0.22 * (s * s - 0.5)) * a;
        g += d4 * (c * (1.0 + 0.44 * s) * k4 * a * 2.75);
    }

    // --- NON-PERIODIC ANISOTROPIC WIND WAVELETS & CAPILLARY RIPPLES ---
    // Two cross-angled drifting noise fields create organic interfering ocean wavelets with zero tiling
    highp mat2 r1 = mat2( 0.841, -0.541,  0.541,  0.841); // aligned with wind
    highp mat2 r2 = mat2( 0.470, -0.883,  0.883,  0.470); // ~28 deg off-wind
    highp mat2 r3 = mat2( 0.966,  0.259, -0.259,  0.966); // ~-35 deg cross-wind
    highp mat2 r4 = mat2(-0.225, -0.974,  0.974, -0.225); // fine capillary cross

    // Octave A: irregular mid wavelets (~11 ft across, ~6 ft along wind)
    {
        highp vec3 n1 = aniso_octave(pw, r1, vec2(0.155, 0.082), vec2(t * 0.42, -t * 0.16));
        highp float a = 0.88 * atten_mid * chop_scale * aniso_noise_fade(1.0 / max(0.155, 0.082), fp_dx, fp_dy);
        h += n1.x * a * 0.22;
        g += n1.yz * (a * 1.95);
    }

    // Octave B: cross-drifting choppy facets (~5.5 ft)
    {
        highp vec3 n2 = aniso_octave(pw, r2, vec2(0.310, 0.165), vec2(-t * 0.58, t * 0.31));
        highp float a = 0.56 * atten_cap * chop_scale * aniso_noise_fade(1.0 / max(0.310, 0.165), fp_dx, fp_dy);
        h += n2.x * a * 0.16;
        g += n2.yz * (a * 1.75);
    }

    // Higher quality presets add crisp capillary shimmer & fine foreground wind ripples
    if (detail > 0.2) {
        // Octave C: crisp wind-blown capillary ripples (~2.4 ft)
        highp vec3 n3 = aniso_octave(pw, r3, vec2(0.680, 0.340), vec2(t * 0.92, t * 0.48));
        highp float a3 = 0.30 * atten_cap * chop_scale * aniso_noise_fade(1.0 / max(0.680, 0.340), fp_dx, fp_dy);
        h += n3.x * a3 * 0.09;
        g += n3.yz * (a3 * 1.55);

        // Octave D: fine foreground micro-ripples (~1.1 ft) on HIGH / ULTRA
        if (detail > 0.85) {
            highp vec3 n4 = aniso_octave(pw, r4, vec2(1.420, 0.720), vec2(-t * 1.35, -t * 0.62));
            highp float a4 = 0.145 * atten_micro * chop_scale * min(detail, 1.35) * aniso_noise_fade(1.0 / max(1.420, 0.720), fp_dx, fp_dy);
            g += n4.yz * (a4 * 1.40);
        }
    }

    return vec3(h, g.x, g.y);
}

highp float sea_sig_height_ft(highp float ss)
{
    ss = clamp(ss, 0.0, 6.0);
    return 0.45 + 0.55 * ss + 0.48 * ss * ss;
}

highp float sea_peak_wavelength_ft(highp float ss)
{
    ss = clamp(ss, 0.0, 6.0);
    return 34.0 + 10.0 * ss + 7.4 * ss * ss;
}

void swell_train_grad(highp vec2 p, highp vec2 world_xz, highp float t, highp float hs, highp float lp, highp float dist_cam, highp vec2 dir, highp float amp_k, highp float wl_k, highp float min_wl, highp vec2 env_drift, highp vec2 phase_drift, highp float fade_k, highp vec2 fp_dx, highp vec2 fp_dy, inout highp vec3 warped_hg, inout highp vec2 env_grad)
{
    highp float wavelength = max(lp * wl_k, min_wl);
    highp float fade = (1.0 / (1.0 + dist_cam * fade_k)) * aniso_wave_fade(wavelength, dir, fp_dx, fp_dy) * mesh_wave_fade(wavelength, dist_cam);
    highp vec3 env_n = vnoise_d(world_xz * 0.0029 + env_drift + vec2(t * 0.009, -t * 0.007));
    highp vec3 ph_n = vnoise_d(p * 0.0037 + phase_drift + vec2(-t * 0.006, t * 0.008));
    highp float env = 0.10 + 0.90 * env_n.x;
    highp vec2 denv = 0.90 * env_n.yz * 0.0029;
    highp float phase_off = (ph_n.x - 0.5) * 9.2;
    highp vec2 dphase = ph_n.yz * 0.0037 * 9.2;

    highp float amp = amp_k * hs * env * fade;
    highp float k = 6.2831853 / max(wavelength, 1.0);
    highp float omega = sqrt(32.174 * k);
    highp float phase = k * dot(dir, p) - omega * t + phase_off;
    highp float s = sin(phase);
    highp float c = cos(phase);
    warped_hg.x += amp * s;
    warped_hg.y += amp * c * (dir.x * k + dphase.x);
    warped_hg.z += amp * c * (dir.y * k + dphase.y);
    env_grad += amp_k * hs * fade * denv * s;
}

// Same sea-state swell as water_surface.vp, returned as vec3(height_ft, dH/dx, dH/dz)
highp vec3 sea_swell(highp vec2 world_xz, highp float t, highp float sea_state, highp float dist_cam, highp vec2 fp_dx, highp vec2 fp_dy)
{
    highp float hs = sea_sig_height_ft(sea_state);
    highp float lp = sea_peak_wavelength_ft(sea_state);
    highp float warp_amp = 0.34 * lp;
    highp vec3 n1 = vnoise_d(world_xz * 0.00215 + vec2(t * 0.010, -t * 0.008));
    highp vec3 n2 = vnoise_d(world_xz * 0.00215 + vec2(17.2, 9.4) + vec2(-t * 0.007, t * 0.011));
    highp vec2 p = world_xz + vec2(n1.x - 0.5, n2.x - 0.5) * warp_amp;
    // Jacobian of the domain warp: columns are d(warp)/dx and d(warp)/dz
    highp vec2 dwarp_dx = vec2(n1.y, n2.y) * 0.00215 * warp_amp;
    highp vec2 dwarp_dz = vec2(n1.z, n2.z) * 0.00215 * warp_amp;

    highp vec3 warped = vec3(0.0);
    highp vec2 env_grad = vec2(0.0);
    swell_train_grad(p, world_xz, t, hs, lp, dist_cam, vec2( 0.841,  0.541), 0.24, 1.000, 30.0, vec2( 2.1, -4.7), vec2( 8.3,  1.6), 0.00020, fp_dx, fp_dy, warped, env_grad);
    swell_train_grad(p, world_xz, t, hs, lp, dist_cam, vec2( 0.390,  0.921), 0.16, 0.793, 28.0, vec2(-6.4,  3.2), vec2(-2.7,  9.1), 0.00028, fp_dx, fp_dy, warped, env_grad);
    swell_train_grad(p, world_xz, t, hs, lp, dist_cam, vec2( 0.958, -0.287), 0.12, 1.271, 34.0, vec2( 5.8,  7.5), vec2( 4.4, -6.8), 0.00018, fp_dx, fp_dy, warped, env_grad);
    swell_train_grad(p, world_xz, t, hs, lp, dist_cam, vec2(-0.342,  0.940), 0.11, 0.617, 26.0, vec2(-3.3, -8.2), vec2( 7.6,  2.9), 0.00040, fp_dx, fp_dy, warped, env_grad);
    swell_train_grad(p, world_xz, t, hs, lp, dist_cam, vec2( 0.200,  0.980), 0.08, 0.463, 26.0, vec2( 9.0, -1.4), vec2(-5.5, -3.8), 0.00062, fp_dx, fp_dy, warped, env_grad);
    swell_train_grad(p, world_xz, t, hs, lp, dist_cam, vec2(-0.700,  0.714), 0.07, 0.358, 24.0, vec2(-8.1,  6.0), vec2( 1.2,  8.7), 0.00090, fp_dx, fp_dy, warped, env_grad);

    highp vec2 g_w = warped.yz;
    highp vec2 g = vec2(
        g_w.x * (1.0 + dwarp_dx.x) + g_w.y * dwarp_dx.y,
        g_w.x * dwarp_dz.x + g_w.y * (1.0 + dwarp_dz.y)
    ) + env_grad;
    return vec3(warped.x, g.x, g.y);
}

highp float sea_chop_scale(highp float sea_state)
{
    highp float ss = clamp(sea_state, 0.0, 6.0);
    highp float chop = mix(0.30, 1.0, smoothstep(0.0, 2.0, ss));
    return chop * mix(1.0, 1.70, smoothstep(2.0, 6.0, ss));
}

// Evaluate one surface object's hull-water interaction.
// obj_extra: x foam gain, y persist scale, z turn amount, w screw count.
// Returns vec4(white_foam, sub_foam, grad_x, grad_z) and writes local hull sky-occlusion into out_hull_ao
highp vec4 eval_wake(highp vec2 world_xz, highp vec4 obj_pose, highp vec4 obj_params, highp vec4 obj_extra, highp float t, out highp float out_hull_ao)
{
    out_hull_ao = 0.0;

    highp float depth_m = obj_params.x;
    highp float signed_kts = obj_params.y;
    highp float speed_kts = abs(signed_kts);
    highp float obj_size = obj_params.z;
    highp float half_len = obj_params.w;
    highp float foam_gain = max(obj_extra.x, 0.0);
    highp float persist = clamp(obj_extra.y, 0.45, 2.2);
    highp float turn_amt = clamp(obj_extra.z, 0.0, 1.5);
    highp float screws = max(obj_extra.w, 1.0);

    // Depth falloff proportional to vessel size
    highp float max_d = 4.5 + obj_size * 2.2;
    if (depth_m > max_d) {
        return vec4(0.0);
    }

    // Surfaced hull-presence factor (strong when hull pierces waterline, fades smoothly when submerged)
    highp float surfaced_f = exp(-max(depth_m, 0.0) / max(1.6, obj_size * 0.24)) * (1.0 - smoothstep(0.2, max(5.5, obj_size * 0.9), depth_m));
    highp float depth_f = exp(-max(depth_m, 0.0) / (2.0 + obj_size * 0.85)) * (1.0 - smoothstep(max_d * 0.22, max_d, depth_m));
    highp float speed_f = smoothstep(0.6, 13.5, speed_kts) * clamp(0.18 + speed_kts / 18.0, 0.18, 1.85);
    highp float move_strength = depth_f * speed_f;

    if ((move_strength < 0.003 && surfaced_f < 0.01) || foam_gain < 0.01) {
        return vec4(0.0);
    }

    highp vec2 fwd = normalize(obj_pose.zw);
    highp vec2 right = vec2(-fwd.y, fwd.x);
    highp vec2 delta = world_xz - obj_pose.xy;

    // along = -half_len at bow tip, 0 at amidships, +half_len at stern, > +half_len astern
    highp float along = dot(delta, -fwd);
    highp float across = dot(delta, right);
    highp float abs_a = abs(across);

    // Scale up wake length, persistence, and intensity for large surface ships (carriers)
    // without affecting submarine (obj_size ~10.5) or torpedo (~1.15) wakes.
    highp float large_ship = smoothstep(30.0, 60.0, obj_size);

    // Wake length scales with speed, object size, and persist. Carriers keep a long slick.
    highp float wake_len = (28.0 + obj_size * 18.0) * (0.45 + speed_kts * 0.068) * mix(1.0, 8.0, large_ship) * persist;
    highp float along_bow = along + half_len;
    highp float ahead_limit = obj_size * 2.8;
    highp float astern_limit = wake_len + half_len * 2.0;
    if (along_bow < -ahead_limit || along_bow > astern_limit) {
        return vec4(0.0);
    }
    highp float wake_window = smoothstep(-ahead_limit, -ahead_limit * 0.72, along_bow)
                            * (1.0 - smoothstep(astern_limit - max(8.0, half_len * 0.35), astern_limit, along_bow));

    // Approximate realistic teardrop waterline hull half-width at normalized station u in [-1, 1]
    highp float u = along / max(half_len, 1.0);
    highp float bow_taper = sqrt(clamp(smoothstep(-1.02, -0.64, u), 0.0, 1.0));
    highp float stern_taper = pow(max(1.0 - smoothstep(0.36, 1.03, u), 0.0001), 0.72);
    highp float hull_w = obj_size * 0.84 * bow_taper * stern_taper;
    highp float on_hull_len = smoothstep(-1.08, -0.96, u) * (1.0 - smoothstep(0.90, 1.06, u));
    highp float dist_hull = abs_a - hull_w;

    // --- 0. Local Hull Reflection Occlusion (dark glossy shadow on water hugging the dark hull) ---
    if (surfaced_f > 0.01 && on_hull_len > 0.01) {
        highp float ao_reach = max(3.0, obj_size * 2.4);
        highp float ao_side = exp(-max(dist_hull, 0.0) / ao_reach) * smoothstep(-obj_size * 0.4, 0.5, dist_hull);
        out_hull_ao = clamp(ao_side * on_hull_len * surfaced_f * 0.68, 0.0, 0.68);
    }

    // Foam churns aft in world space so the slick shears instead of riding the hull as a rigid stamp.
    highp float aft_drift = t * (0.55 + min(speed_kts, 28.0) * 0.085);
    highp vec2 flow_uv = world_xz - fwd * aft_drift;
    highp vec2 cross_uv = world_xz + vec2(-fwd.y, fwd.x) * (t * 0.31);
    highp float fn_coarse = fbm3(flow_uv * 0.072 + vec2(t * 0.11, -t * 0.08));
    highp float fn_med    = fbm3(flow_uv * 0.210 - cross_uv * 0.035 + vec2(-t * 0.28, t * 0.19));
    highp float fn_fine   = vnoise(flow_uv * 0.740 + vec2(t * 0.62, -t * 0.47));
    highp float froth_tex = clamp(fn_coarse * 0.42 + fn_med * 0.36 + fn_fine * 0.30, 0.0, 1.0);
    highp float boil = fbm3(vec2(dot(world_xz, -fwd) * 0.045 - t * 0.55, dot(world_xz, vec2(-fwd.y, fwd.x)) * 0.22));

    highp float white_foam = 0.0;
    highp float sub_foam = 0.0;
    highp vec2 grad = vec2(0.0);

    // --- 1. Stationary / Low-Speed Waterline Lap Collar (keeps surfaced sub grounded even at All Stop) ---
    if (surfaced_f > 0.01 && on_hull_len > 0.01) {
        highp float lap_w = 0.8 + obj_size * 0.16;
        highp float lap_band = exp(-(dist_hull * dist_hull) / max(lap_w * lap_w, 0.25)) * on_hull_len;
        highp float lap_lace = smoothstep(0.36, 0.74, fn_med * 0.65 + fn_fine * 0.35);
        white_foam += lap_band * lap_lace * surfaced_f * 0.34;
        sub_foam   += exp(-(dist_hull * dist_hull) / max((lap_w * 2.8) * (lap_w * 2.8), 0.6)) * on_hull_len * surfaced_f * 0.22;
    }

    if (move_strength > 0.003) {
        highp float ahead_f = smoothstep(-1.5, 2.5, signed_kts);

        // --- 2. Bow Wave Cushion, Peeling Crest & Thick Churning Hull-Side Foam Sheath ---
        if (ahead_f > 0.01) {
            // Foam belt expands naturally from tight at the bow nose to thick frothy shoulders along forward/mid hull
            highp float shoulder_profile = smoothstep(-1.02, -0.78, u) * mix(1.0, 0.42, smoothstep(-0.15, 0.92, u));
            highp float belt_out = (obj_size * 0.48 + shoulder_profile * obj_size * 1.15) * clamp(0.45 + speed_kts * 0.045, 0.45, 1.35);

            // Slight outward flare as bow foam peels off the hull shoulders
            highp float flare_shift = smoothstep(-0.98, 0.65, u) * obj_size * 0.42 * clamp(speed_kts / 18.0, 0.3, 1.2);
            highp float d_sheath = dist_hull - flare_shift * 0.35;

            // Asymmetric envelope: crisp inner edge against hull, feathery lacy outer dispersal
            highp float sheath_env = (d_sheath < 0.0)
                ? exp(-(d_sheath * d_sheath) / max(obj_size * obj_size * 0.16, 0.25))
                : exp(-(d_sheath * d_sheath) / max(belt_out * belt_out, 0.35));

            // Turbulent churning froth density (solid white core near hull, lacy tendrils at outer edge)
            highp float core_mask = exp(-max(d_sheath, 0.0) / max(belt_out * 0.36, 0.4));
            highp float lace_cut = smoothstep(0.24, 0.72, froth_tex + core_mask * 0.34);
            highp float sheath_strength = move_strength * ahead_f * mix(0.32, 1.0, surfaced_f);

            // Bow nose cushion right around u = -0.96 .. -0.72, eased in ahead of the stem
            highp float bow_lead_u = max(0.12, (obj_size * 1.85) / max(half_len, 1.0));
            highp float bow_lead = smoothstep(-1.0 - bow_lead_u, -0.97, u);
            highp float bow_u = (u + 0.92) * 5.2;
            highp float bow_zone = exp(-(bow_u * bow_u)) * exp(-(max(dist_hull, 0.0) * max(dist_hull, 0.0)) / max(obj_size * obj_size * 0.85, 0.4));
            highp float bow_foam = bow_zone * bow_lead * smoothstep(0.22, 0.66, froth_tex + 0.22) * sheath_strength * mix(1.15, 1.75, large_ship);

            highp float side_foam = sheath_env * shoulder_profile * on_hull_len * lace_cut * sheath_strength * mix(0.95, 1.45, large_ship);
            white_foam += bow_foam + side_foam;

            // Wide milky sea-green subsurface bubble cloud surrounding and trailing the hull sheath
            highp float sub_w = belt_out * 2.15;
            highp float sub_env = exp(-(max(d_sheath, 0.0) * max(d_sheath, 0.0)) / max(sub_w * sub_w, 0.8))
                                * smoothstep(-obj_size * 0.5, 0.2, dist_hull);
            sub_foam += sub_env * smoothstep(-1.02, -0.82, u) * on_hull_len * (0.45 + 0.55 * fn_coarse) * sheath_strength * 0.88;

            // Glassy bow wave ridge slope pushing water outward off the bow shoulders
            highp float bow_ridge_d = (dist_hull - obj_size * 0.22) / max(obj_size * 0.65, 1.0);
            highp float bow_ridge = exp(-(bow_ridge_d * bow_ridge_d)) * smoothstep(-1.06, -0.86, u) * (1.0 - smoothstep(-0.82, -0.25, u));
            highp vec2 out_dir = normalize(right * sign(across + 0.0001) + fwd * 0.42);
            grad += out_dir * (-bow_ridge_d * bow_ridge * bow_lead * sheath_strength * 0.42);
        }

        // --- 3. Kelvin Diverging V-Wake, transverse waves, and feathered arms ---
        if (along_bow > 0.0 && along_bow < wake_len) {
            highp float tail_fade = smoothstep(0.0, max(4.0, obj_size * 1.2), along_bow)
                                  * (1.0 - smoothstep(wake_len * mix(0.18, 0.42, large_ship), wake_len, along_bow));
            highp float arm_center = obj_size * 0.72 + along_bow * (0.36 + turn_amt * 0.04);
            highp float arm_width  = obj_size * mix(0.38, 0.64, large_ship) + along_bow * mix(0.078, 0.095, large_ship);
            highp float dist_to_arm = abs(abs_a - arm_center);
            highp float arm_env = exp(-(dist_to_arm * dist_to_arm) / max(arm_width * arm_width, 0.15));

            highp float k_freq = 0.92 / (0.65 + obj_size * 0.09);
            highp float arm_phase = (along_bow - abs_a * 1.42) * k_freq - t * (2.6 + speed_kts * 0.09);
            highp float arm_crest = sin(arm_phase);
            highp float arm_slope = cos(arm_phase) * arm_env * tail_fade * move_strength;

            highp float arm_lace = smoothstep(mix(0.38, 0.22, large_ship), 0.78, froth_tex + 0.22 * max(arm_crest, 0.0) + boil * 0.08);
            white_foam += arm_env * tail_fade * move_strength * arm_lace * mix(0.42, 0.82, large_ship);
            sub_foam   += arm_env * tail_fade * move_strength * (0.35 + 0.45 * fn_coarse) * mix(0.42, 0.84, large_ship);

            highp vec2 arm_dir = normalize(right * sign(across + 0.0001) - fwd * 0.34);
            grad += arm_dir * (arm_slope * mix(0.32, 0.46, large_ship) * clamp(obj_size * 0.16 + 0.45, 0.45, 1.45));

            // Transverse waves inside the Kelvin wedge, strongest just astern and fading with distance.
            highp float wedge = 1.0 - smoothstep(arm_center * 0.15, arm_center * 0.92, abs_a);
            highp float t_phase = along_bow * (0.11 + 1.4 / max(obj_size, 2.0)) - t * (1.8 + speed_kts * 0.05);
            highp float t_wave = sin(t_phase + froth_tex * 1.4);
            highp float t_fade = tail_fade * wedge * (1.0 - smoothstep(wake_len * 0.22, wake_len * 0.70, along_bow));
            grad += (-fwd) * (t_wave * t_fade * move_strength * mix(0.10, 0.18, large_ship));
            white_foam += t_fade * move_strength * smoothstep(0.55, 0.88, froth_tex + max(t_wave, 0.0) * 0.2) * 0.16;
        }

        // --- 4. Turbulent stern wash that widens, twists, and breaks into patches ---
        highp float along_stern = along - half_len * 0.72;
        if (along_stern > -obj_size * 1.2 && along_stern < wake_len * 1.15) {
            highp float core_fade = smoothstep(-obj_size * 1.2, max(2.5, obj_size * 0.9), along_stern)
                                  * (1.0 - smoothstep(wake_len * mix(0.10, 0.48, large_ship), wake_len * 1.12, along_stern));
            // Turns throw the wash wider; the far slick spreads instead of staying a constant stripe.
            highp float spread = 0.085 + turn_amt * 0.06 + large_ship * 0.01;
            highp float core_w = obj_size * mix(0.62, 1.05, large_ship)
                               + max(along_stern, 0.0) * spread
                               + turn_amt * obj_size * 0.35;
            highp float meander = (boil - 0.5) * core_w * (0.18 + 0.22 * smoothstep(0.0, max(18.0, obj_size * 2.0), along_stern));
            highp float wash_a = abs_a - meander;
            highp float core_env = exp(-(wash_a * wash_a) / max(core_w * core_w, 0.12));

            highp float near_stern = 1.0 - smoothstep(0.0, wake_len * mix(0.28, 0.50, large_ship), along_stern);
            highp float helix = 0.5 + 0.5 * sin(along_stern * (0.16 + screws * 0.03) - t * (1.6 + speed_kts * 0.08) + across * 0.35);
            highp float streak_n = fbm3(vec2(along_stern * 0.048 - t * 0.62, across * 0.24 + helix * 0.55));
            // Farther aft the lace threshold rises so the slick opens into holes instead of a solid bar.
            highp float age_open = smoothstep(obj_size * 1.4, wake_len * 0.55, along_stern);
            highp float wash_lace = smoothstep(mix(0.28, 0.14, large_ship) - near_stern * 0.16 + age_open * 0.16, 0.78, streak_n * 0.52 + fn_fine * 0.28 + boil * 0.20);
            highp float wash_amt = mix(0.58, 0.98, large_ship) + mix(0.50, 0.62, large_ship) * near_stern;
            white_foam += core_env * core_fade * move_strength * wash_lace * wash_amt;

            highp float sub_core_w = core_w * 1.70;
            highp float sub_core_env = exp(-(wash_a * wash_a) / max(sub_core_w * sub_core_w, 0.25));
            sub_foam += sub_core_env * core_fade * move_strength * (0.40 + 0.60 * streak_n) * mix(0.78, 1.20, large_ship);

            highp vec2 boil_g = vec2(fn_med - 0.5, boil - 0.5) * (core_env * core_fade * move_strength * mix(0.28, 0.40, large_ship));
            grad += boil_g;
            // Prop wash pushes a low ridge along the slick that travels aft.
            highp float ridge = sin(along_stern * 0.09 - t * (1.4 + speed_kts * 0.06)) * core_env * near_stern;
            grad += (-fwd) * (ridge * move_strength * 0.08);
        }
    }

    white_foam *= wake_window * foam_gain;
    sub_foam *= wake_window * foam_gain;
    grad *= wake_window;
    out_hull_ao *= clamp(foam_gain, 0.0, 1.0);
    return vec4(clamp(white_foam, 0.0, 1.0), clamp(sub_foam, 0.0, 1.0), grad.x, grad.y);
}

// World-locked foam left behind a moving hull. Spreads, opens into holes, and dissolves.
void wake_stamp(highp vec2 p, highp vec4 stamp, highp float t, inout highp float white_foam, inout highp float sub_foam, inout highp vec2 total_grad)
{
    highp float energy = stamp.w;
    highp float age = t - stamp.z;
    if (energy < 0.02 || age < 0.0 || age > 36.0) {
        return;
    }
    highp vec2 d = p - stamp.xy;
    highp float r = length(d);
    highp float life = 10.0 + energy * 6.5;
    if (age > life) {
        return;
    }
    highp float fade = (1.0 - smoothstep(life * 0.18, life, age)) * exp(-age * 0.045);
    highp float rad = (5.5 + energy * 7.5) + age * (1.15 + energy * 0.55);
    highp float env = exp(-(r * r) / max(rad * rad, 0.6));
    if (env < 0.02) {
        return;
    }
    highp float n = fbm3(p * 0.11 + vec2(t * 0.07, -t * 0.05) + stamp.xy * 0.01);
    highp float holes = smoothstep(0.28 + age * 0.012, 0.74, n + env * 0.18);
    highp float foam = env * fade * holes * clamp(energy * 0.62, 0.22, 1.0);
    white_foam = clamp(white_foam + foam, 0.0, 1.0);
    sub_foam = clamp(sub_foam + foam * 0.72 + env * fade * 0.18, 0.0, 1.0);
    if (r > 0.08) {
        highp vec2 dir = d / r;
        highp float dh = -energy * 0.22 * fade * env * (2.0 * r / max(rad * rad, 0.6));
        total_grad += dir * dh;
    }
}

// Realistic overcast maritime sky dome (matches ocean_bg.fp seamlessly)
highp vec3 eval_sky(highp vec3 dir, highp vec3 sun_dir)
{
    highp float up = clamp(dir.y, 0.0, 1.0);
    highp vec3 sky_horizon = vec3(0.77, 0.80, 0.81);
    highp vec3 sky_mid     = vec3(0.57, 0.62, 0.66);
    highp vec3 sky_zenith  = vec3(0.41, 0.47, 0.53);

    highp vec3 col = mix(sky_horizon, sky_mid, smoothstep(0.0, 0.30, up));
    col = mix(col, sky_zenith, smoothstep(0.22, 0.88, up));

    // Soft overcast stratus brightness bands & broad diffused sun glow behind marine cloud deck
    highp float sun_dot = max(dot(dir, sun_dir), 0.0001);
    highp float diffuse_glow = pow(sun_dot, 3.0) * 0.13 + pow(sun_dot, 14.0) * 0.12;
    col += vec3(0.94, 0.96, 0.95) * diffuse_glow * (0.55 + 0.45 * (1.0 - up));
    return col;
}

void splash_surface(highp vec2 p, highp vec4 ring, highp float t, inout highp float white_foam, inout highp float sub_foam, inout highp vec2 total_grad)
{
    highp float energy = ring.w;
    highp float age = t - ring.z;
    if (energy < 0.02 || age < 0.0 || age > 7.0) {
        return;
    }
    highp vec2 d = p - ring.xy;
    highp float r = length(d);
    highp float fade = (1.0 - smoothstep(0.2, 7.0, age)) * exp(-age * 0.20);
    highp float speed = 16.0 + min(energy, 8.0) * 1.7;
    highp float rad = age * speed;
    highp float width = 3.6 + age * 1.9 + energy * 0.4;
    highp float env = exp(-((r - rad) * (r - rad)) / max(width * width, 0.4));
    highp float k = 6.2831853 / (18.0 + energy * 1.5);
    highp float amp = energy * 0.46 * fade;
    highp float core_r = 6.0 + energy * 1.9 + age * 4.2;
    highp float core = exp(-(r * r) / max(core_r * core_r, 1.0));
    highp float rebound = sin(age * 7.2) * exp(-age * 1.25);
    highp float n = fbm3(p * 0.22 + vec2(t * 0.25, -t * 0.2));
    highp float foam = (env * 0.9 + core * (1.0 - smoothstep(0.0, 2.4, age)) * 1.05) * fade * smoothstep(0.18, 0.7, n) * clamp(energy * 0.42, 0.28, 1.0);
    white_foam = clamp(white_foam + foam, 0.0, 1.0);
    sub_foam = clamp(sub_foam + foam * 0.7, 0.0, 1.0);
    if (r > 0.08) {
        highp vec2 dir = d / r;
        highp float d_env = env * (-2.0 * (r - rad) / max(width * width, 0.4));
        highp float phase = (r - rad) * k;
        highp float dh = amp * (d_env * sin(phase) + env * cos(phase) * k);
        highp float dcore = core * (-2.0 * r / max(core_r * core_r, 1.0));
        dh += -energy * 0.42 * fade * dcore * rebound;
        total_grad += dir * dh;
    }
}

void main()
{
    highp float t = time.x;
    highp float surface_y = time.y;
    highp float detail = time.z;
    highp float sea_state = time.w;
    highp vec3 sun_dir = normalize(vec3(0.35, 1.0, 0.45));

    highp vec3 to_frag = var_world_pos - cam_pos.xyz;
    highp float dist_cam = length(to_frag);
    highp vec3 view_ray = to_frag / max(dist_cam, 0.0001);
    highp vec3 V = -view_ray;

    highp float graze_atten = clamp(abs(view_ray.y) * 4.2, 0.0, 1.0);
    highp vec2 fp_dx = dFdx(var_world_pos.xz);
    highp vec2 fp_dy = dFdy(var_world_pos.xz);
    highp float major_fp = max(length(fp_dx), length(fp_dy));
    highp float dist_atten = (1.0 / (1.0 + dist_cam * 0.0075)) * mix(0.16, 1.0, graze_atten);

    // Broad organic wind-gust & ocean color patches (creates subtle dark-slate vs pale sea-green ocean variation)
    highp float patch_wind = fbm3(var_world_pos.xz * 0.0032 + vec2(t * 0.012, -t * 0.009));
    highp float patch_tint = vnoise(var_world_pos.xz * 0.0019 + vec2(-t * 0.006, t * 0.008));

    highp float chop_scale = sea_chop_scale(sea_state);
    highp vec3 w = ocean_waves(var_world_pos.xz, t, detail, dist_cam, graze_atten, patch_wind, 0.0, fp_dx, fp_dy);
    w *= chop_scale;
    highp float horiz_dist = length(var_world_pos.xz - cam_pos.xz);
    highp vec3 swell = sea_swell(var_world_pos.xz, t, sea_state, horiz_dist, fp_dx, fp_dy);
    w.x += swell.x * 0.08;
    w.y += swell.y * 0.85;
    w.z += swell.z * 0.85;

    // Parameterized hull wakes from surface_wake.lua, plus world-locked foam stamps.
    highp float hull_ao_0 = 0.0;
    highp float hull_ao_1 = 0.0;
    highp float hull_ao_2 = 0.0;
    highp float hull_ao_3 = 0.0;
    highp vec4 wk0 = eval_wake(var_world_pos.xz, wake0, wake0_p, wake0_q, t, hull_ao_0);
    highp vec4 wk1 = eval_wake(var_world_pos.xz, wake1, wake1_p, wake1_q, t, hull_ao_1);
    highp vec4 wk2 = eval_wake(var_world_pos.xz, wake2, wake2_p, wake2_q, t, hull_ao_2);
    highp vec4 wk3 = eval_wake(var_world_pos.xz, wake3, wake3_p, wake3_q, t, hull_ao_3);
    highp float white_foam = clamp(wk0.x + wk1.x + wk2.x + wk3.x, 0.0, 1.0);
    highp float sub_foam   = clamp(wk0.y + wk1.y + wk2.y + wk3.y, 0.0, 1.0);
    highp float hull_ao    = clamp(hull_ao_0 + hull_ao_1 + hull_ao_2 + hull_ao_3, 0.0, 0.72);
    highp vec2 total_grad  = w.yz + wk0.zw + wk1.zw + wk2.zw + wk3.zw;

    wake_stamp(var_world_pos.xz, wake_s0,  t, white_foam, sub_foam, total_grad);
    wake_stamp(var_world_pos.xz, wake_s1,  t, white_foam, sub_foam, total_grad);
    wake_stamp(var_world_pos.xz, wake_s2,  t, white_foam, sub_foam, total_grad);
    wake_stamp(var_world_pos.xz, wake_s3,  t, white_foam, sub_foam, total_grad);
    wake_stamp(var_world_pos.xz, wake_s4,  t, white_foam, sub_foam, total_grad);
    wake_stamp(var_world_pos.xz, wake_s5,  t, white_foam, sub_foam, total_grad);
    wake_stamp(var_world_pos.xz, wake_s6,  t, white_foam, sub_foam, total_grad);
    wake_stamp(var_world_pos.xz, wake_s7,  t, white_foam, sub_foam, total_grad);
    wake_stamp(var_world_pos.xz, wake_s8,  t, white_foam, sub_foam, total_grad);
    wake_stamp(var_world_pos.xz, wake_s9,  t, white_foam, sub_foam, total_grad);
    wake_stamp(var_world_pos.xz, wake_s10, t, white_foam, sub_foam, total_grad);
    wake_stamp(var_world_pos.xz, wake_s11, t, white_foam, sub_foam, total_grad);
    wake_stamp(var_world_pos.xz, wake_s12, t, white_foam, sub_foam, total_grad);
    wake_stamp(var_world_pos.xz, wake_s13, t, white_foam, sub_foam, total_grad);
    wake_stamp(var_world_pos.xz, wake_s14, t, white_foam, sub_foam, total_grad);
    wake_stamp(var_world_pos.xz, wake_s15, t, white_foam, sub_foam, total_grad);

    // Expanding impact ripples and foam from hull slaps and returning spray.
    splash_surface(var_world_pos.xz, splash_r0, t, white_foam, sub_foam, total_grad);
    splash_surface(var_world_pos.xz, splash_r1, t, white_foam, sub_foam, total_grad);
    splash_surface(var_world_pos.xz, splash_r2, t, white_foam, sub_foam, total_grad);
    splash_surface(var_world_pos.xz, splash_r3, t, white_foam, sub_foam, total_grad);
    splash_surface(var_world_pos.xz, splash_r4, t, white_foam, sub_foam, total_grad);
    splash_surface(var_world_pos.xz, splash_r5, t, white_foam, sub_foam, total_grad);
    splash_surface(var_world_pos.xz, splash_r6, t, white_foam, sub_foam, total_grad);
    splash_surface(var_world_pos.xz, splash_r7, t, white_foam, sub_foam, total_grad);

    // Subtle organic open-ocean wind whitecaps only on the steepest wind-gust crests
    highp float slope_mag = length(w.yz);
    highp float cap_noise = fbm3(var_world_pos.xz * 0.095 + vec2(t * 0.08, -t * 0.06));
    highp float storm_foam = mix(0.12, 1.0, smoothstep(1.0, 3.2, sea_state))
                           * mix(1.0, 2.35, smoothstep(3.2, 6.0, sea_state));
    highp float wind_cap = smoothstep(0.32, 0.56, slope_mag)
                         * smoothstep(0.34, 0.80, w.x)
                         * smoothstep(0.52, 0.82, patch_wind * 0.55 + cap_noise * 0.65)
                         * 0.28 * dist_atten * storm_foam * aniso_noise_fade(1.0 / 0.095, fp_dx, fp_dy);
    white_foam = clamp(white_foam + wind_cap, 0.0, 1.0);

    // Flatten capillary micro-slopes slightly under thick aerated foam so froth looks creamy & foamy
    total_grad *= mix(1.0, 0.42, white_foam * 0.75);
    highp vec3 N = normalize(vec3(-total_grad.x, 1.0, -total_grad.y));

    if (cam_pos.y >= surface_y) {
        // --- ABOVE WATER VIEW: REALISTIC OVERCAST MARITIME OCEAN ---
        highp float ndv = clamp(dot(N, V), 0.001, 1.0);

        // Micro-facet roughness increases gently in wind gusts & far distance (silky overcast sheen)
        highp float dist_rough = max(smoothstep(140.0, 1100.0, dist_cam), smoothstep(0.45, 6.0, major_fp));
        highp float sea_rough = mix(0.0, 0.10, smoothstep(2.0, 6.0, sea_state));
        highp float roughness = clamp(0.16 + 0.10 * patch_wind + 0.34 * dist_rough + sea_rough, 0.14, 0.64);

        // Physically plausible Schlick Fresnel softened slightly by micro-facet wind roughness
        highp float fres_pow = mix(4.6, 3.2, roughness);
        highp float fresnel = 0.025 + 0.975 * pow(max(1.0 - ndv, 0.0001), fres_pow);
        fresnel = clamp(fresnel * mix(1.04, 0.86, roughness * 0.5), 0.03, 0.95);

        highp vec3 R = reflect(view_ray, N);
        R.y = max(R.y, 0.015);
        highp vec3 sky_refl = eval_sky(normalize(R), sun_dir);
        // Roughness blurs the reflected sky gently toward the overcast hemisphere mean
        highp vec3 overcast_mean = vec3(0.65, 0.69, 0.71);
        sky_refl = mix(sky_refl, overcast_mean, roughness * 0.42);

        // Local dark submarine hull occludes bright overcast sky reflections right beside the hull
        sky_refl *= mix(1.0, 0.48, hull_ao);

        // Realistic muted North Atlantic / Pacific seawater volume (slate grey-green-blue, zero neon cyan)
        highp vec3 deep_slate = vec3(0.044, 0.074, 0.092);
        highp vec3 deep_green = vec3(0.068, 0.114, 0.112);
        highp vec3 water_col = mix(deep_slate, deep_green, smoothstep(0.22, 0.78, patch_tint * 0.7 + patch_wind * 0.3));

        // Subtle muted sea-glass subsurface glow in thin wave crests
        highp float crest_sss = smoothstep(-0.08, 0.62, w.x) * (1.0 - ndv * 0.45) * dist_atten;
        water_col += vec3(0.028, 0.062, 0.060) * crest_sss;

        // Layer 1 wake: subsurface aerated jade-green bubble cloud sits BELOW the sky reflection
        highp vec3 bubble_cloud_col = vec3(0.25, 0.40, 0.39);
        water_col = mix(water_col, bubble_cloud_col, sub_foam * 0.78);

        // Soft diffused overcast sky sheen on wave facets (replaces harsh sunny pinpoint sparkle)
        highp vec3 H = normalize(sun_dir + V);
        highp float ndh = max(dot(N, H), 0.0001);
        highp float spec_exp = mix(42.0, 14.0, roughness);
        highp float spec_sheen = (pow(ndh, spec_exp) * 0.22 + pow(ndh, 7.0) * 0.055) * (1.0 - hull_ao * 0.85);
        highp vec3 overcast_spec = vec3(0.86, 0.90, 0.91) * spec_sheen * mix(0.45, 1.0, dist_atten);

        highp vec3 col = mix(water_col, sky_refl, fresnel) + overcast_spec;

        // Cast shadows from all objects above the water surface
        highp float shadow_f = eval_shadow(var_world_pos, max(dot(N, sun_dir), 0.0));
        col *= mix(0.42, 1.0, shadow_f);

        // Layer 2 wake: frothy bubbly white surface foam with realistic cool overcast shading
        highp float foam_lit = clamp(0.68 + 0.32 * max(dot(N, sun_dir), 0.0) + 0.10 * w.x, 0.55, 1.0);
        highp vec3 foam_shadow = vec3(0.57, 0.65, 0.67);
        highp vec3 foam_crest  = vec3(0.90, 0.93, 0.94);
        highp vec3 foam_col = mix(foam_shadow, foam_crest, smoothstep(0.18, 0.82, white_foam * 0.70 + foam_lit * 0.42));
        col = mix(col, foam_col, white_foam);

        // Seamless hazy maritime horizon mist matching ocean_bg.fp all the way to the 24500 ft disc edge
        // Let strong carrier wake foam cut slightly through the mist so it stays visible toward the horizon.
        highp float horizon_fog = clamp(1.0 - exp(-0.000095 * max(dist_cam - 1700.0, 0.0)), 0.0, 1.0);
        horizon_fog = max(horizon_fog, smoothstep(11500.0, 23200.0, dist_cam));
        horizon_fog *= mix(1.0, 0.68, clamp(white_foam * 0.85 + sub_foam * 0.45, 0.0, 1.0) * (1.0 - smoothstep(19000.0, 24000.0, dist_cam)));
        highp vec3 horizon_col = vec3(0.77, 0.80, 0.81);
        col = mix(col, horizon_col, horizon_fog);

        // Transparency: slightly translucent close up, reaching 100% opaque by 40 meters (131.23 ft)
        highp float dist_opaque = smoothstep(28.0, 131.23, dist_cam);
        highp float foam_opaque = clamp(white_foam * 0.96 + sub_foam * 0.52, 0.0, 1.0);
        highp float alpha = clamp(max(max(dist_opaque, fresnel * 0.90), foam_opaque), 0.38, 1.0);
        // Keep slightly transparent in tactical Shift outline mode so outlines remain crisp
        if (cam_pos.w > 0.5) {
            alpha = min(alpha, 0.55);
        }

        color_out = vec4(col, alpha);
    } else {
        // --- UNDERWATER LOOKING UP AT THE SURFACE (Snell's Window) ---
        highp vec3 N_down = -N;
        highp float cos_t = clamp(dot(N_down, V), 0.0, 1.0);
        // Critical angle for water->air is ~48.6 deg (cos ~ 0.66)
        highp float snell = smoothstep(0.56, 0.78, cos_t);

        highp vec3 sky_up = vec3(0.36, 0.64, 0.74) + vec3(0.42, 0.58, 0.58) * pow(max(dot(view_ray, sun_dir), 0.0001), 8.0);
        highp vec3 tir_col = vec3(0.016, 0.078, 0.135) + vec3(0.022, 0.082, 0.118) * max(w.x, 0.0);
        highp vec3 col = mix(tir_col, sky_up, snell);

        // Churning white & aerated wake visible from underneath
        highp float under_foam = clamp(white_foam + sub_foam * 0.45, 0.0, 1.0);
        col = mix(col, vec3(0.68, 0.84, 0.88), under_foam * 0.85);

        highp float far_fade = 1.0 - smoothstep(420.0, 1500.0, dist_cam);
        highp float alpha = clamp((0.35 + 0.55 * snell + under_foam * 0.5) * far_fade, 0.0, 0.92);
        color_out = vec4(col, alpha);
    }
}
