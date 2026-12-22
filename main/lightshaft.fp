varying mediump vec3 var_position;
varying mediump vec3 var_normal;
varying mediump vec2 var_texcoord0;

uniform mediump vec4 time;
uniform mediump vec4 shaft_color;
uniform mediump vec4 fade; // x: effective fade, y: shader detail, z: max_dist

void main()
{
    if (fade.x < 0.005) {
        discard;
    }

    float max_dist = max(fade.z, 180.0);
    float dist = length(var_position);
    if (dist > max_dist || dist < 18.0) {
        discard;
    }

    vec3 N = normalize(var_normal);
    vec3 V = normalize(-var_position);

    float ndv = max(dot(N, V), 0.0);
    if (ndv < 0.02) {
        discard;
    }
    float edge = pow(ndv, 2.5);

    float vfade = smoothstep(0.0, 0.50, var_texcoord0.y) * smoothstep(1.0, 0.85, var_texcoord0.y);
    float near_fade = smoothstep(18.0, 60.0, dist);
    float far_fade = exp(-0.0085 * max(dist - 40.0, 0.0));

    // Scale caustic shimmer complexity with quality preset
    float detail = fade.y;
    float caustic = 0.85;
    if (detail > 0.01) {
        float t = time.x;
        float u = var_texcoord0.x * 6.283185;
        caustic = 0.70 + 0.30 * sin(u * 3.0 + var_texcoord0.y * 6.0 - t * 0.9)
                              * cos(u * 2.0 - t * 0.55 + var_texcoord0.y * 4.0);
        if (detail > 1.1) {
            caustic *= 0.88 + 0.12 * sin(u * 7.0 - var_texcoord0.y * 12.0 + t * 1.4);
        }
    }

    float intensity = edge * vfade * near_fade * far_fade * caustic * shaft_color.a * fade.x;
    gl_FragColor = vec4(shaft_color.rgb * intensity, intensity);
}
