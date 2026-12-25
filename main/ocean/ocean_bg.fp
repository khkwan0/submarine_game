varying highp vec3 var_dir;

uniform highp vec4 depth_light; // x: sunlight multiplier, y: shader detail, z: elapsed time, w: cam_y - surface_y

void main()
{
    highp vec3 dir = normalize(var_dir);
    highp vec3 sun_dir = normalize(vec3(0.35, 1.0, 0.45));
    highp float dl = depth_light.x;
    highp float detail = depth_light.y;
    highp float t = depth_light.z;
    highp float cam_alt = depth_light.w;
    highp float up = clamp(dir.y, -1.0, 1.0);
    highp float sun_dot = max(dot(dir, sun_dir), 0.0001);

    if (cam_alt >= 0.0) {
        // Above water: clean sunlit open-ocean sky + seamless horizon haze matching water_surface.fp
        highp vec3 sky_zenith  = vec3(0.11, 0.34, 0.68);
        highp vec3 sky_mid     = vec3(0.28, 0.56, 0.82);
        highp vec3 sky_horizon = vec3(0.64, 0.80, 0.90);
        highp vec3 deep_sea    = vec3(0.025, 0.14, 0.24);
        highp vec3 col;
        if (up >= 0.0) {
            col = mix(sky_horizon, sky_mid, smoothstep(0.0, 0.28, up));
            col = mix(col, sky_zenith, smoothstep(0.20, 0.88, up));
            highp float halo = pow(sun_dot, 8.0) * 0.28 + pow(sun_dot, 64.0) * 0.75;
            highp float disc = smoothstep(0.9985, 0.9996, sun_dot) * 2.2;
            col += vec3(1.0, 0.94, 0.82) * (halo + disc);
        } else {
            // Exact horizon haze color behind the 3D ocean disc so the sea blends seamlessly into the sky
            col = mix(sky_horizon, vec3(0.46, 0.66, 0.78), smoothstep(0.0, 0.35, -up));
        }
        gl_FragColor = vec4(col, 1.0);
        return;
    }

    // Underwater gradient
    highp vec3 abyss_color   = vec3(0.005, 0.022, 0.052) * max(dl, 0.45);
    highp vec3 horizon_color = vec3(0.018, 0.095, 0.175) * dl;
    highp vec3 zenith_color  = vec3(0.045, 0.220, 0.340) * dl;

    highp vec3 col = (up >= 0.0)
        ? mix(horizon_color, zenith_color, pow(max(up, 0.0001), 0.65))
        : mix(horizon_color, abyss_color, pow(max(-up, 0.0001), 0.55));

    highp float scatter = pow(sun_dot, 5.0) * 0.18 + pow(sun_dot, 24.0) * 0.22;

    // Subtle animated surface-wave shimmer in overhead Snell's window on HIGH / ULTRA
    highp float ripple = 1.0;
    if (detail > 0.8 && up > 0.25) {
        highp vec2 sky_uv = dir.xz / max(up, 0.25);
        highp float w = sin(sky_uv.x * 5.0 + t * 0.9) * cos(sky_uv.y * 4.5 - t * 0.7);
        ripple = 1.0 + w * 0.14 * smoothstep(0.25, 0.75, up) * min(detail, 1.35);
    }

    col += vec3(0.16, 0.52, 0.64) * scatter * ripple * smoothstep(-0.15, 0.35, up) * dl * dl;
    gl_FragColor = vec4(col, 1.0);
}
