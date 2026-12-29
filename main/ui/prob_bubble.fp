varying highp vec2 var_texcoord0;
varying lowp vec4 var_color;

uniform lowp sampler2D texture_sampler;
uniform highp vec4 prob_time; // x: elapsed seconds

highp float hash31(highp vec3 p)
{
    p = fract(p * 0.1031);
    p += dot(p, p.yzx + 33.33);
    return fract((p.x + p.y) * p.z);
}

highp float noise3(highp vec3 x)
{
    highp vec3 i = floor(x);
    highp vec3 f = fract(x);
    f = f * f * (3.0 - 2.0 * f);

    highp float n000 = hash31(i + vec3(0.0, 0.0, 0.0));
    highp float n100 = hash31(i + vec3(1.0, 0.0, 0.0));
    highp float n010 = hash31(i + vec3(0.0, 1.0, 0.0));
    highp float n110 = hash31(i + vec3(1.0, 1.0, 0.0));
    highp float n001 = hash31(i + vec3(0.0, 0.0, 1.0));
    highp float n101 = hash31(i + vec3(1.0, 0.0, 1.0));
    highp float n011 = hash31(i + vec3(0.0, 1.0, 1.0));
    highp float n111 = hash31(i + vec3(1.0, 1.0, 1.0));

    highp float nx00 = mix(n000, n100, f.x);
    highp float nx10 = mix(n010, n110, f.x);
    highp float nx01 = mix(n001, n101, f.x);
    highp float nx11 = mix(n011, n111, f.x);

    highp float nxy0 = mix(nx00, nx10, f.y);
    highp float nxy1 = mix(nx01, nx11, f.y);
    return mix(nxy0, nxy1, f.z);
}

highp float fbm3(highp vec3 p)
{
    highp float v = 0.0;
    highp float a = 0.5;
    for (int k = 0; k < 3; k++) {
        v += a * noise3(p);
        p = p * 2.07 + vec3(13.1, -7.4, 5.7);
        a *= 0.5;
    }
    return v;
}

void main()
{
    // Sample bound 2x2 white texture so Defold preserves texcoord0 on the GUI quad
    lowp vec4 tex = texture2D(texture_sampler, var_texcoord0.xy);

    highp vec2 p = (var_texcoord0 - vec2(0.5)) * 2.0;
    highp float r2 = dot(p, p);
    if (r2 >= 1.0) {
        discard;
    }

    highp float r = sqrt(r2);
    highp float z = sqrt(max(0.0, 1.0 - r2));
    highp vec3 N0 = vec3(p.x, p.y, z);

    highp vec3 tint = var_color.rgb;
    highp float conf = clamp(var_color.a, 0.0, 1.0);
    highp float t = prob_time.x;
    highp float phase = dot(tint, vec3(7.3, 19.1, 31.7));

    // Slowly rotate the 3D sphere surface coordinates so patterns flow around a real 3D globe
    highp float ay = t * 0.32 + phase;
    highp float cy = cos(ay);
    highp float sy = sin(ay);
    highp vec3 S = vec3(N0.x * cy + N0.z * sy, N0.y, -N0.x * sy + N0.z * cy);

    highp float ax = 0.28 + 0.14 * sin(t * 0.21 + phase);
    highp float cx = cos(ax);
    highp float sx = sin(ax);
    S = vec3(S.x, S.y * cx - S.z * sx, S.y * sx + S.z * cx);

    // Random domain-warped 3D surface turbulence + luminous energy filaments
    highp float turb_spd = 0.22 + (1.0 - conf) * 0.28;
    highp vec3 q = S * 2.6 + vec3(t * turb_spd, -t * turb_spd * 0.8, t * 0.15);
    highp float n1 = fbm3(q);
    highp float n2 = fbm3(S * 3.8 + vec3(n1 * 1.45, -n1 * 1.15, t * 0.35));
    highp float ridge = pow(clamp(1.0 - abs(n2 * 2.0 - 1.0), 0.0, 1.0), 3.2);
    highp float micro = noise3(S * 10.5 + vec3(0.0, t * 0.85, -t * 0.65));

    // Subtle back-hemisphere swirl seen through the transparent front shell for 3D volume
    highp vec3 S_back = vec3(S.x, S.y, -S.z);
    highp float back_swirl = noise3(S_back * 3.1 - vec3(t * 0.18, t * 0.22, 0.0));

    // Perturb sphere normal from the 3D noise gradient so lighting shimmers across the surface
    highp float eps = 0.06;
    highp float gx = fbm3(q + vec3(eps, 0.0, 0.0)) - n1;
    highp float gy = fbm3(q + vec3(0.0, eps, 0.0)) - n1;
    highp vec3 N = normalize(N0 + vec3(gx, gy, 0.0) * 0.65);

    // 3D glassy / holographic sphere lighting
    highp vec3 V = vec3(0.0, 0.0, 1.0);
    highp float ndv = clamp(dot(N, V), 0.0, 1.0);
    highp float fresnel = pow(1.0 - ndv, 2.25);
    highp float rim_shell = pow(clamp(1.0 - N0.z, 0.0, 1.0), 3.6);

    highp vec3 L1 = normalize(vec3(-0.45, 0.68, 0.58));
    highp vec3 H1 = normalize(L1 + V);
    highp float diff = clamp(dot(N, L1) * 0.5 + 0.5, 0.0, 1.0);
    highp float spec1 = pow(max(dot(N, H1), 0.0), 44.0);

    highp vec3 L2 = normalize(vec3(0.62, -0.52, 0.28));
    highp vec3 H2 = normalize(L2 + V);
    highp float spec2 = pow(max(dot(N, H2), 0.0), 16.0) * 0.32;

    // Color composition: tinted translucent shell + bright glowing filaments + crisp specular glints
    highp vec3 hot_col = mix(tint, vec3(0.86, 0.97, 1.0), 0.62);
    highp vec3 deep_col = tint * (0.45 + 0.55 * diff);
    highp vec3 surf_col = mix(deep_col, hot_col, clamp(fresnel * 0.65 + ridge * 0.55 + micro * 0.12, 0.0, 1.0));
    surf_col += tint * back_swirl * 0.14 * (1.0 - fresnel);

    // Smooth anti-aliased sphere silhouette
    highp float edge_aa = smoothstep(1.0, 0.92, r);
    highp float conf_vis = smoothstep(0.0, 0.25, conf) * (0.62 + 0.38 * conf);

    // Transparent hollow center with subtle Fresnel rim and delicate glowing surface energy
    highp float body_alpha = (0.008 + 0.02 * n1 + 0.045 * ridge + 0.01 * back_swirl) * (0.6 + 0.4 * diff);
    highp float rim_alpha = fresnel * 0.20 + rim_shell * 0.18;
    highp float alpha = clamp((body_alpha + rim_alpha) * edge_aa * conf_vis * tex.a, 0.0, 0.32);

    // Specular highlight stays crisp even over transparent areas (premultiplied alpha output)
    highp vec3 spec_glow = mix(tint, vec3(1.0), 0.78) * (spec1 * 0.28 + spec2 * 0.32) * edge_aa * conf_vis;
    highp vec3 premul_rgb = surf_col * alpha + spec_glow;

    gl_FragColor = vec4(premul_rgb, clamp(alpha + (spec1 * 0.14 + spec2 * 0.06) * edge_aa * conf_vis, 0.0, 0.42));
}
