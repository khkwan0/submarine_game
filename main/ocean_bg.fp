varying mediump vec3 var_dir;

uniform mediump vec4 depth_light; // x: sunlight multiplier, y: shader detail, z: elapsed time

void main()
{
    vec3 dir = normalize(var_dir);
    vec3 sun_dir = normalize(vec3(0.35, 1.0, 0.45));
    float dl = depth_light.x;
    float detail = depth_light.y;
    float t = depth_light.z;

    vec3 abyss_color   = vec3(0.005, 0.022, 0.052) * max(dl, 0.45);
    vec3 horizon_color = vec3(0.018, 0.095, 0.175) * dl;
    vec3 zenith_color  = vec3(0.045, 0.220, 0.340) * dl;

    float up = clamp(dir.y, -1.0, 1.0);
    vec3 col = (up >= 0.0)
        ? mix(horizon_color, zenith_color, pow(max(up, 0.0001), 0.65))
        : mix(horizon_color, abyss_color, pow(max(-up, 0.0001), 0.55));

    float sun_dot = max(dot(dir, sun_dir), 0.0001);
    float scatter = pow(sun_dot, 5.0) * 0.18 + pow(sun_dot, 24.0) * 0.22;

    // Subtle animated surface-wave shimmer in overhead Snell's window on HIGH / ULTRA
    float ripple = 1.0;
    if (detail > 0.8 && up > 0.25) {
        vec2 sky_uv = dir.xz / max(up, 0.25);
        float w = sin(sky_uv.x * 5.0 + t * 0.9) * cos(sky_uv.y * 4.5 - t * 0.7);
        ripple = 1.0 + w * 0.14 * smoothstep(0.25, 0.75, up) * min(detail, 1.35);
    }

    col += vec3(0.16, 0.52, 0.64) * scatter * ripple * smoothstep(-0.15, 0.35, up) * dl * dl;
    gl_FragColor = vec4(col, 1.0);
}
