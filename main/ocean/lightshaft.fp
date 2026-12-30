varying highp vec3 var_position;
varying highp vec3 var_normal;
varying highp vec2 var_texcoord0;
varying highp vec3 var_sun_view;

uniform highp vec4 time;
uniform highp vec4 shaft_color;
uniform highp vec4 fade; // x: effective fade * intensity, y: shader detail, z: max_dist, w: style (0=classic, 1=soft)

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

void main()
{
    if (fade.x < 0.004) {
        discard;
    }

    highp float max_dist = max(fade.z, 180.0);
    highp float dist = length(var_position);
    if (dist > max_dist || dist < 18.0) {
        discard;
    }

    highp vec3 N = normalize(var_normal);
    highp vec3 V = -var_position / max(dist, 0.0001);

    highp float ndv = max(dot(N, V), 0.0);
    if (ndv < 0.02) {
        discard;
    }

    highp float detail = fade.y;
    highp float t = time.x;
    highp float u = var_texcoord0.x * 6.283185;
    highp vec2 ring = vec2(cos(u), sin(u));

    if (fade.w < 0.5) {
        // MODE 1: CONES CLASSIC (original baseline)
        highp float edge = pow(ndv, 2.5);
        highp float vfade = smoothstep(0.0, 0.50, var_texcoord0.y) * smoothstep(1.0, 0.85, var_texcoord0.y);
        highp float near_fade = smoothstep(18.0, 60.0, dist);
        highp float far_fade = exp(-0.0065 * max(dist - 40.0, 0.0));

        highp float caustic = 0.85;
        if (detail > 0.01) {
            highp float n1 = vnoise(ring * 2.2 + vec2(var_texcoord0.y * 3.5 - t * 0.22, t * 0.14));
            highp float n2 = vnoise(ring * 4.7 + vec2(-var_texcoord0.y * 5.0 + t * 0.31, -t * 0.19) + vec2(11.3, 7.1));
            caustic = mix(0.38, 1.18, n1 * 0.65 + n2 * 0.35);
            if (detail > 1.1) {
                highp float n3 = vnoise(ring * 8.5 + vec2(var_texcoord0.y * 9.0 + t * 0.48, t * 0.27));
                caustic *= mix(0.78, 1.18, n3);
            }
        }

        highp float intensity = edge * vfade * near_fade * far_fade * caustic * shaft_color.a * fade.x;
        gl_FragColor = vec4(shaft_color.rgb * intensity, intensity);
        return;
    }

    // MODE 2: CONES SOFT (parallel sun-aligned rays, dissolved edges, forward scatter, screen blend)
    highp float e = smoothstep(0.08, 0.94, ndv);
    highp float edge = e * e * e;
    if (edge < 0.002) {
        discard;
    }

    // Smooth top-to-bottom falloff: brighter toward the surface, fading softly downward
    highp float y = var_texcoord0.y;
    highp float vfade = smoothstep(0.0, 0.45, y) * smoothstep(1.0, 0.72, y) * mix(0.45, 1.18, y);
    highp float near_fade = smoothstep(28.0, 95.0, dist);
    highp float far_fade = exp(-0.0052 * max(dist - 45.0, 0.0));

    // Coherent beam-aligned streaks: very low vertical frequency so rays stay straight along the sun axis
    highp float streaks = 0.80;
    if (detail > 0.01) {
        highp float n1 = vnoise(ring * 2.4 + vec2(t * 0.16, y * 0.22 - t * 0.09));
        highp float n2 = vnoise(ring * 5.2 + vec2(-t * 0.21, -y * 0.34 + t * 0.13) + vec2(11.3, 7.1));
        highp float combined = n1 * 0.62 + n2 * 0.38;
        streaks = mix(0.28, 1.22, smoothstep(0.22, 0.86, combined));
        if (detail > 1.1) {
            highp float n3 = vnoise(ring * 9.0 + vec2(t * 0.26, y * 0.42 - t * 0.15) + vec2(3.7, 19.4));
            streaks *= mix(0.76, 1.16, n3);
        }
    }

    // View-dependent underwater Mie forward scattering
    highp vec3 ray_v = -V;
    highp float cos_sun = dot(ray_v, normalize(var_sun_view));
    highp float phase = mix(0.62, 1.38, pow(clamp(cos_sun * 0.5 + 0.5, 0.0, 1.0), 1.8));

    highp float intensity = clamp(edge * vfade * near_fade * far_fade * streaks * phase * shaft_color.a * 1.32 * fade.x, 0.0, 0.78);
    highp vec3 col = mix(vec3(0.20, 0.68, 0.88), shaft_color.rgb, clamp(y * 0.65 + streaks * 0.35, 0.0, 1.0));
    gl_FragColor = vec4(col * intensity, intensity);
}
