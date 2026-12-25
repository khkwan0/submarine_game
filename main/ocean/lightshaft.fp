varying highp vec3 var_position;
varying highp vec3 var_normal;
varying highp vec2 var_texcoord0;

uniform highp vec4 time;
uniform highp vec4 shaft_color;
uniform highp vec4 fade; // x: effective fade, y: shader detail, z: max_dist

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
    if (fade.x < 0.005) {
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
    highp float edge = pow(ndv, 2.5);

    highp float vfade = smoothstep(0.0, 0.50, var_texcoord0.y) * smoothstep(1.0, 0.85, var_texcoord0.y);
    highp float near_fade = smoothstep(18.0, 60.0, dist);
    highp float far_fade = exp(-0.0065 * max(dist - 40.0, 0.0));

    // Scale caustic shimmer complexity with quality preset
    highp float detail = fade.y;
    highp float caustic = 0.85;
    if (detail > 0.01) {
        highp float t = time.x;
        highp float u = var_texcoord0.x * 6.283185;
        // Seamless circular noise coords around the cone so streaks vary organically with no seam
        highp vec2 ring = vec2(cos(u), sin(u));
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
}
