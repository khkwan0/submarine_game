varying mediump vec2 var_texcoord0;
varying mediump float var_depth;

uniform mediump vec4 snow_color;

void main()
{
    vec2 c = var_texcoord0 - vec2(0.5);
    float d2 = dot(c, c) * 4.0;
    if (d2 > 1.0) {
        discard;
    }
    float circle = 1.0 - smoothstep(0.09, 1.0, d2);

    float near_fade = smoothstep(3.0, 12.0, var_depth);
    float far_fade = 1.0 - smoothstep(50.0, 110.0, var_depth);

    float alpha = circle * near_fade * far_fade * snow_color.a;
    gl_FragColor = vec4(snow_color.rgb * alpha, alpha);
}
