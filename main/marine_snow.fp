varying highp vec2 var_texcoord0;
varying highp float var_depth;

uniform highp vec4 snow_color;

void main()
{
    highp vec2 c = var_texcoord0 - vec2(0.5);
    highp float d2 = dot(c, c) * 4.0;
    if (d2 > 1.0) {
        discard;
    }
    highp float circle = 1.0 - smoothstep(0.09, 1.0, d2);

    highp float near_fade = smoothstep(3.0, 12.0, var_depth);
    highp float far_fade = 1.0 - smoothstep(50.0, 110.0, var_depth);

    highp float alpha = circle * near_fade * far_fade * snow_color.a;
    gl_FragColor = vec4(snow_color.rgb * alpha, alpha);
}
