varying highp vec3 var_position;
varying highp vec3 var_normal;
varying highp vec3 var_local_normal;
varying highp vec2 var_texcoord0;
varying highp vec4 var_clip_pos;

uniform lowp sampler2D scene_tex;
uniform highp vec4 distort_params; // x: phase, y: intensity (0..1), z: spin_dir, w: speed_norm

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
    highp float intensity = distort_params.y;
    if (intensity < 0.005) {
        discard;
    }

    highp float dist = length(var_position);
    if (dist > 950.0) {
        discard;
    }

    highp vec3 N = normalize(var_normal);
    highp vec3 V = -var_position / max(dist, 0.0001);
    highp float ndv = max(dot(N, V), 0.0);
    if (ndv < 0.01) {
        discard;
    }

    highp float phase = distort_params.x;
    highp float spin_dir = distort_params.z;
    highp float far_fade = 1.0 - smoothstep(450.0, 950.0, dist);

    highp float mask;
    highp vec2 wave;

    if (abs(var_local_normal.z) < 0.5) {
        // Side wall of the wake cylinder
        highp float edge = smoothstep(0.02, 0.42, ndv);
        highp float y = var_texcoord0.y; // 0 right behind rotor -> 1 at tail
        highp float vfade = smoothstep(0.0, 0.04, y) * smoothstep(1.0, 0.12, y);
        mask = edge * vfade * far_fade;

        highp float u = var_texcoord0.x * 6.283185;
        highp float twist = u + y * 4.5 * spin_dir - phase * 1.4 * spin_dir;
        highp vec2 ring = vec2(cos(twist), sin(twist));

        // Smooth multi-scale water turbulence scrolling backward from the rotor
        highp float n1 = vnoise(ring * 2.2 + vec2(y * 6.5 - phase * 2.1, phase * 0.45));
        highp float n2 = vnoise(ring * 4.6 + vec2(y * 11.5 - phase * 3.2, -phase * 0.7) + vec2(7.3, 13.1));
        highp float w1 = sin(u * 2.0 + y * 11.0 - phase * 3.8 * spin_dir);
        highp float w2 = cos(u * 3.0 - y * 15.0 - phase * 4.8 * spin_dir);

        wave = vec2(
            (n1 - 0.5) * 1.8 + w1 * 0.28,
            (n2 - 0.5) * 1.8 + w2 * 0.28
        );
    } else {
        // End caps: smooth rotated Cartesian turbulence (no atan center singularity/pinching)
        highp vec2 c = (var_texcoord0 - vec2(0.5)) * 2.0;
        highp float r = length(c);
        highp float rfade = 1.0 - smoothstep(0.25, 1.0, r);
        highp float cap_angle = smoothstep(0.25, 0.78, ndv);
        highp float cap_weight = (var_local_normal.z > 0.0) ? 0.85 : 0.55;
        mask = rfade * cap_angle * cap_weight * far_fade;

        highp float theta = -phase * 0.85 * spin_dir + r * 1.4 * spin_dir;
        highp float cs = cos(theta);
        highp float sn = sin(theta);
        highp vec2 rot_c = vec2(c.x * cs - c.y * sn, c.x * sn + c.y * cs);

        highp float n1 = vnoise(rot_c * 2.8 + vec2(phase * 0.9, -phase * 0.7));
        highp float n2 = vnoise(rot_c * 5.2 - vec2(phase * 1.4, phase * 1.1) + vec2(5.1, 9.4));

        wave = vec2(n1 - 0.5, n2 - 0.5) * 2.0;
    }

    if (mask < 0.004) {
        discard;
    }

    // Perspective-correct screen UV
    highp vec2 screen_uv = (var_clip_pos.xy / max(var_clip_pos.w, 0.0001)) * 0.5 + 0.5;

    // Volume path weight: slightly stronger looking down the wake axis than abeam,
    // while keeping the spinning propeller & hub clearly recognizable behind the ripples.
    highp float path_weight = (abs(var_local_normal.z) > 0.5) ? 0.62 : 0.42;
    highp float dist_scale = clamp(180.0 / max(dist, 35.0), 0.40, 1.50);
    highp float strength = (0.00495 + 0.01265 * intensity) * mask * dist_scale * path_weight;
    highp vec2 offset = wave * strength;

    // Very subtle underwater dispersion (avoids rainbow pixel speckling)
    highp vec2 uv_r = clamp(screen_uv + offset * 1.02, vec2(0.001), vec2(0.999));
    highp vec2 uv_g = clamp(screen_uv + offset,        vec2(0.001), vec2(0.999));
    highp vec2 uv_b = clamp(screen_uv + offset * 0.98, vec2(0.001), vec2(0.999));

    highp vec3 refracted = vec3(
        texture2D(scene_tex, uv_r).r,
        texture2D(scene_tex, uv_g).g,
        texture2D(scene_tex, uv_b).b
    );

    gl_FragColor = vec4(refracted, clamp(mask * 1.35, 0.0, 1.0));
}
