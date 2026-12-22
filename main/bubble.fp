varying mediump vec2 var_texcoord0;
varying mediump float var_depth;

uniform mediump vec4 bubble_color;

void main()
{
    vec2 c = (var_texcoord0 - vec2(0.5)) * 2.0;
    float r = length(c);
    if (r > 1.0) {
        discard;
    }

    // Translucent glassy micro-bubble: bright rim + soft specular glint + faint interior
    float rim = smoothstep(0.45, 0.92, r) * (1.0 - smoothstep(0.88, 1.0, r));
    float body = (1.0 - r * r) * 0.35;
    float spec = pow(max(1.0 - length(c - vec2(0.28, 0.32)) * 2.2, 0.0001), 3.0) * 0.85;

    float far_fade = 1.0 - smoothstep(85.0, 190.0, var_depth);
    float alpha = clamp((rim * 0.78 + body + spec) * bubble_color.a * far_fade, 0.0, 1.0);
    vec3 col = bubble_color.rgb + vec3(0.35, 0.40, 0.42) * spec;

    gl_FragColor = vec4(col, alpha);
}
