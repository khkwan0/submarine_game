varying highp vec3 var_position;
varying highp vec3 var_normal;
varying highp vec3 var_local_pos;
varying highp vec3 var_local_normal;
varying highp vec2 var_texcoord0;
varying highp vec4 var_flame_params; // x: phase, y: intensity [0..1+], z: flicker, w: unused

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

void main()
{
    highp float intensity = var_flame_params.y;
    if (intensity < 0.01) {
        discard;
    }

    highp float dist = length(var_position);
    if (dist > 1800.0) {
        discard;
    }

    highp float phase = var_flame_params.x;
    highp float flicker = 0.94 + 0.06 * var_flame_params.z;
    highp float far_fade = 1.0 - smoothstep(1000.0, 1800.0, dist);

    // End caps: discard tail cap; render incandescent white-gold throat on nozzle cap
    if (abs(var_local_normal.z) > 0.5) {
        if (var_local_pos.z > 0.5) {
            discard;
        }
        highp vec2 c = (var_texcoord0 - vec2(0.5)) * 2.0;
        highp float r = length(c);
        if (r > 1.0) {
            discard;
        }
        highp float throat = 1.0 - smoothstep(0.15, 1.0, r);
        highp vec3 tcol = mix(vec3(1.0, 0.78, 0.24), vec3(1.0, 0.99, 0.94), throat);
        gl_FragColor = vec4(tcol, clamp(throat * intensity * far_fade, 0.0, 0.98));
        return;
    }

    highp vec3 N = normalize(var_normal);
    highp vec3 V = -var_position / max(dist, 0.0001);
    highp float ndv = abs(dot(N, V));
    highp float safe_ndv = max(ndv, 0.0001);

    highp float t = clamp(var_local_pos.z, 0.0, 1.0); // 0 at nozzle -> 1 at tip
    highp float u = var_texcoord0.x * 6.283185;
    highp vec2 ring = vec2(cos(u), sin(u));

    // Supersonic exhaust plasma turbulence streaming rapidly aft
    highp float n1 = vnoise(ring * 2.0 + vec2(t * 6.5 - phase * 22.0, phase * 1.1));
    highp float n2 = vnoise(ring * 4.2 + vec2(t * 14.0 - phase * 36.0, -phase * 1.9) + vec2(4.7, 9.3));
    highp float turb = 0.78 + 0.22 * (n1 * 0.65 + n2 * 0.35);

    // Subtle shock-diamond pulsing near the upper exhaust
    highp float mach = 1.0 + 0.10 * sin(t * 28.0 - phase * 14.0) * smoothstep(0.55, 0.05, t);

    // Axial envelope: full blazing brightness from nozzle through 75% length, soft glowing tail
    highp float head_in = smoothstep(0.0, 0.025, t);
    highp float tail_out = smoothstep(1.0, 0.10, t);
    highp float core_tail = smoothstep(0.92, 0.25, t);

    // Radial temperature gradient from center (ndv=1) to outer glow sheath (ndv->0)
    // Because we render with true alpha blending (flame_pred), golden-yellow & amber edges
    // show vividly even against bright sky and bright cream smoke!
    highp float core_mask = smoothstep(0.42, 0.86, safe_ndv) * head_in * core_tail * mach;
    highp float mid_mask  = smoothstep(0.18, 0.68, safe_ndv) * head_in * tail_out * turb;
    highp float aura_mask = pow(safe_ndv, 1.15) * smoothstep(0.0, 0.06, t) * smoothstep(1.0, 0.02, t) * turb;

    // Nozzle-exit incandescent flash
    highp float throat_hot = exp(-t * 5.0) * smoothstep(0.25, 0.80, safe_ndv);

    // Blackbody temperature ramp: warm orange-amber outer aura -> bright golden-yellow sheath -> pure white core
    highp float heat = clamp(core_mask * 0.72 + mid_mask * 0.42 + throat_hot * 0.50, 0.0, 1.0);
    // Slightly warmer/more amber toward the lower flame tip
    heat *= mix(1.0, 0.52, smoothstep(0.55, 0.96, t));

    highp vec3 col_amber  = vec3(1.00, 0.62, 0.14);
    highp vec3 col_gold   = vec3(1.00, 0.86, 0.36);
    highp vec3 col_white  = vec3(1.00, 0.99, 0.94);

    highp vec3 col = mix(col_amber, col_gold, smoothstep(0.12, 0.52, heat));
    col = mix(col, col_white, smoothstep(0.50, 0.86, heat));

    // Smooth volumetric opacity: opaque incandescent spine, richly translucent golden aura at silhouette
    highp float alpha = clamp((core_mask * 0.95 + mid_mask * 0.55 + aura_mask * 0.48 + throat_hot * 0.60), 0.0, 0.98);
    alpha *= clamp(intensity, 0.0, 1.15) * flicker * far_fade;

    gl_FragColor = vec4(col, clamp(alpha, 0.0, 0.98));
}
