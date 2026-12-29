varying highp vec3 var_position;
varying highp vec3 var_normal;
varying highp vec3 var_local_normal;
varying highp vec2 var_texcoord0;
varying highp vec4 var_clip_pos;

uniform lowp sampler2D scene_tex;
uniform highp vec4 shock_params; // x: phase, y: intensity (0..1), z: unused, w: unused

highp float hash21(highp vec2 p)
{
    p = fract(p * vec2(127.1, 311.7));
    p += dot(p, p + 34.23);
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

void main()
{
    highp float intensity = shock_params.y;
    if (intensity < 0.01) {
        discard;
    }

    highp float dist = length(var_position);
    if (dist > 1400.0) {
        discard;
    }

    highp vec3 N = normalize(var_normal);
    highp vec3 V = -var_position / max(dist, 0.0001);
    highp float ndv = abs(dot(N, V));

    highp float phase = shock_params.x;
    highp float y = var_texcoord0.y; // 0 at nose apex -> 1 at trailing rim
    highp float u = var_texcoord0.x * 6.283185;

    // Fresnel limb highlight feathered at the silhouette edge so the cone boundary softens naturally
    highp float edge_feather = smoothstep(0.0, 0.28, ndv);
    highp float limb = pow(clamp(1.0 - ndv, 0.0, 1.0), 1.45) * edge_feather;
    highp float lead_band = smoothstep(0.0, 0.09, y) * smoothstep(1.0, 0.35, y);
    highp float lip = exp(-pow((y - 0.12) * 5.0, 2.0)) * edge_feather;
    highp float far_fade = 1.0 - smoothstep(700.0, 1400.0, dist);

    // High-speed aerodynamic pressure ripples sweeping rearward along the cone
    highp vec2 ring = vec2(cos(u), sin(u));
    highp float n1 = vnoise(ring * 3.5 + vec2(y * 10.0 - phase * 5.5, phase * 0.6));
    highp float n2 = vnoise(ring * 7.5 + vec2(y * 18.0 - phase * 9.0, -phase * 0.9) + vec2(4.2, 9.7));
    highp float ripple = sin(y * 28.0 - phase * 14.0) * 0.5 + 0.5;

    highp float mask = (limb * 0.85 + lip * 0.45) * lead_band * far_fade * intensity;
    if (mask < 0.004) {
        discard;
    }

    // Screen-space refraction offset bends air radially outward across the shock front
    highp vec2 screen_uv = (var_clip_pos.xy / max(var_clip_pos.w, 0.0001)) * 0.5 + 0.5;
    highp vec2 bend_dir = normalize(N.xy + vec2(0.0001, 0.0001));
    highp float dist_scale = clamp(120.0 / max(dist, 18.0), 0.35, 1.65);
    highp float refract_mag = (0.011 + 0.012 * lip + 0.006 * ripple) * mask * dist_scale;
    highp vec2 jitter = vec2(n1 - 0.5, n2 - 0.5) * (0.010 * mask * dist_scale);
    highp vec2 offset = bend_dir * refract_mag + jitter;

    highp vec2 uv_r = clamp(screen_uv + offset * 1.08, vec2(0.001), vec2(0.999));
    highp vec2 uv_g = clamp(screen_uv + offset,        vec2(0.001), vec2(0.999));
    highp vec2 uv_b = clamp(screen_uv + offset * 0.92, vec2(0.001), vec2(0.999));

    highp vec3 refracted = vec3(
        texture2D(scene_tex, uv_r).r,
        texture2D(scene_tex, uv_g).g,
        texture2D(scene_tex, uv_b).b
    );

    // Subtle feathered Prandtl-Glauert vapor sheen along the shock lip
    highp float vapor = clamp((limb * 0.35 + lip * 0.45) * (0.65 + 0.35 * n1) * lead_band * intensity * far_fade, 0.0, 0.22);
    highp vec3 col = mix(refracted, vec3(0.86, 0.93, 1.0), vapor);

    gl_FragColor = vec4(col, clamp(mask * 1.1, 0.0, 0.65));
}
