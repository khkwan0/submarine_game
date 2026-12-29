varying highp vec2 var_texcoord0;
varying highp float var_depth;

uniform highp vec4 smoke_color;

void main()
{
    highp vec2 c = (var_texcoord0 - vec2(0.5)) * 2.0;
    highp float r = length(c);
    if (r > 1.0) {
        discard;
    }

    // Volumetric dark-gray smoke puff: soft billowing density + top-lit self-shadowing
    highp float sphere_z = sqrt(max(0.0, 1.0 - r * r));
    highp float density = smoothstep(1.0, 0.15, r) * (0.55 + 0.45 * sphere_z);
    highp float lit = clamp(0.45 + 0.55 * (0.5 * c.y + 0.5) * sphere_z, 0.25, 1.0);
    highp float alpha = clamp(density * smoke_color.a, 0.0, 1.0);
    highp vec3 col = smoke_color.rgb * lit;

    gl_FragColor = vec4(col, alpha);
}
