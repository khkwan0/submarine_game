varying highp vec2 var_texcoord0;
varying highp float var_depth;

uniform highp vec4 bubble_color;

void main()
{
    highp vec2 c = (var_texcoord0 - vec2(0.5)) * 2.0;
    highp float r = length(c);
    if (r > 1.0) {
        discard;
    }

    // Translucent glassy micro-bubble: bright rim + soft specular glint + faint interior
    highp float rim = smoothstep(0.45, 0.92, r) * (1.0 - smoothstep(0.88, 1.0, r));
    highp float body = (1.0 - r * r) * 0.35;
    highp float spec = pow(max(1.0 - length(c - vec2(0.28, 0.32)) * 2.2, 0.0001), 3.0) * 0.85;

    highp float far_fade = 1.0 - smoothstep(140.0, 320.0, var_depth);
    highp float alpha = clamp((rim * 0.78 + body + spec) * bubble_color.a * far_fade, 0.0, 1.0);
    highp vec3 col = bubble_color.rgb + vec3(0.35, 0.40, 0.42) * spec;

    gl_FragColor = vec4(col, alpha);
}
