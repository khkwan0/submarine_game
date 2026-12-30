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
        // Above water: realistic overcast maritime sky + seamless misty horizon matching water_surface.fp
        highp vec3 sky_horizon = vec3(0.77, 0.80, 0.81);
        highp vec3 sky_mid     = vec3(0.57, 0.62, 0.66);
        highp vec3 sky_zenith  = vec3(0.41, 0.47, 0.53);
        highp vec3 col;
        if (up >= 0.0) {
            col = mix(sky_horizon, sky_mid, smoothstep(0.0, 0.30, up));
            col = mix(col, sky_zenith, smoothstep(0.22, 0.88, up));
            // Subtle drifting marine stratus cloud shading
            highp vec2 c_uv = dir.xz / max(up + 0.18, 0.18);
            highp float stratus = sin(c_uv.x * 1.4 + t * 0.006 + sin(c_uv.y * 1.1 - t * 0.004)) * 0.5 + 0.5;
            highp float stratus2 = sin(c_uv.y * 2.3 - c_uv.x * 0.9 - t * 0.005) * 0.5 + 0.5;
            col += vec3(0.045, 0.048, 0.050) * ((stratus * 0.6 + stratus2 * 0.4) - 0.5) * smoothstep(0.04, 0.38, up);
            // Soft broad diffused sun glow behind overcast clouds (matches water_surface.fp eval_sky)
            highp float diffuse_glow = pow(sun_dot, 3.0) * 0.13 + pow(sun_dot, 14.0) * 0.12;
            col += vec3(0.94, 0.96, 0.95) * diffuse_glow * (0.55 + 0.45 * (1.0 - up));
        } else {
            // Exact horizon mist color behind the 3D ocean disc so the sea melts seamlessly into the sky
            col = mix(sky_horizon, vec3(0.56, 0.61, 0.64), smoothstep(0.0, 0.35, -up));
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
