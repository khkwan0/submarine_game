varying mediump vec4 var_position;
varying mediump vec3 var_world_pos;
varying mediump vec3 var_world_normal;
varying mediump vec2 var_texcoord0;
varying mediump vec3 var_normal;
varying mediump vec4 var_light;

uniform mediump vec4 base_color;
uniform mediump vec4 ambient_light;
uniform mediump vec4 fog_params; // x: density, y: start, z: unused, w: unused
uniform mediump vec4 time;
uniform mediump vec4 cam_pos;
uniform mediump vec4 depth_light; // x: sunlight multiplier, y: caustics detail [0..1.35]

float caustic_pattern(vec2 p, float t, float detail)
{
    float w1 = sin(p.x * 0.42 + t * 1.1 + sin(p.y * 0.31 - t * 0.8));
    float w2 = sin(p.y * 0.38 - t * 0.9 + sin(p.x * 0.29 + t * 0.7));
    float w3 = sin((p.x + p.y) * 0.26 + t * 0.65);
    float c = clamp((w1 * w2 + w3 * 0.5) * 0.5 + 0.5, 0.0001, 1.0);
    float base_c = pow(c, 3.0);
    // Extra high-frequency caustic shimmer on HIGH / ULTRA
    if (detail > 1.1) {
        float w4 = sin(p.x * 0.85 - t * 1.6 + cos(p.y * 0.72 + t * 1.2));
        base_c += pow(clamp(w4 * 0.5 + 0.5, 0.0001, 1.0), 5.0) * 0.35;
    }
    return base_c;
}

vec3 ocean_gradient(vec3 dir, float dl)
{
    vec3 sun_dir = normalize(vec3(0.35, 1.0, 0.45));
    vec3 abyss_color   = vec3(0.005, 0.022, 0.052) * max(dl, 0.45);
    vec3 horizon_color = vec3(0.018, 0.095, 0.175) * dl;
    vec3 zenith_color  = vec3(0.045, 0.220, 0.340) * dl;

    float up = clamp(dir.y, -1.0, 1.0);
    vec3 col = (up >= 0.0)
        ? mix(horizon_color, zenith_color, pow(max(up, 0.0001), 0.65))
        : mix(horizon_color, abyss_color, pow(max(-up, 0.0001), 0.55));

    float sun_dot = max(dot(dir, sun_dir), 0.0001);
    float scatter = pow(sun_dot, 5.0) * 0.18 + pow(sun_dot, 24.0) * 0.22;
    col += vec3(0.16, 0.52, 0.64) * scatter * smoothstep(-0.15, 0.35, up) * dl * dl;
    return col;
}

void main()
{
    vec3 N = normalize(var_normal);
    vec3 WN = normalize(var_world_normal);
    vec3 V = normalize(-var_position.xyz);
    vec3 L = normalize(var_light.xyz);
    float dl = depth_light.x;
    float detail = depth_light.y;

    float ndl = max(dot(N, L), 0.0);
    vec3 sun_color = vec3(0.42, 0.78, 0.92) * dl;
    vec3 diffuse = sun_color * ndl;

    vec3 H = normalize(L + V);
    float spec = pow(max(dot(N, H), 0.0001), 14.0) * 0.20 * smoothstep(0.0, 0.25, ndl) * dl;
    vec3 specular = vec3(0.45, 0.80, 0.92) * spec;

    float hemi = WN.y * 0.5 + 0.5;
    vec3 ambient = mix(vec3(0.01, 0.03, 0.06), ambient_light.rgb * dl, hemi);

    float dist_raw = length(var_position.xyz);
    vec3 caustic_light = vec3(0.0);
    if (detail > 0.01 && WN.y > 0.02) {
        float up_mask = pow(WN.y, 1.6);
        float caustic_fade = exp(-0.004 * dist_raw) * dl * dl;
        float caustics = caustic_pattern(var_world_pos.xz, time.x, detail) * up_mask * caustic_fade;
        caustic_light = vec3(0.10, 0.34, 0.44) * caustics * (0.28 * detail);
    }

    float rim = pow(max(1.0 - max(dot(N, V), 0.0), 0.0001), 3.2) * 0.22 * (0.35 + 0.65 * hemi) * max(dl, 0.45);
    vec3 rim_light = vec3(0.10, 0.40, 0.56) * rim;

    vec3 hull_base = max(base_color.rgb, vec3(0.012, 0.016, 0.020));
    vec3 lit = hull_base * (ambient + diffuse) + specular + rim_light + caustic_light;

    vec3 view_ray_world = normalize(var_world_pos - cam_pos.xyz);
    vec3 matched_fog = ocean_gradient(view_ray_world, dl);
    float dist = max(dist_raw - fog_params.y, 0.0);
    float fog_factor = clamp(1.0 - exp(-fog_params.x * dist), 0.0, 0.92);

    vec3 final_color = mix(lit, matched_fog, fog_factor);
    gl_FragColor = vec4(final_color, base_color.a);
}
