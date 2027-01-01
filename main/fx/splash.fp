varying highp vec2 var_texcoord0;
varying highp float var_depth;

uniform highp vec4 splash_color; // rgb: spray tint, a: per-particle alpha

void main()
{
    highp vec2 c = (var_texcoord0 - vec2(0.5)) * 2.0;
    highp float r2 = dot(c, c);
    if (r2 > 1.0) {
        discard;
    }

    // Tight droplet / torn spray sheet, not a soft bubble puff.
    highp float r = sqrt(r2);
    highp float ang = atan(c.y, c.x);
    highp float tear = 0.78 + 0.14 * sin(ang * 4.0 + r * 5.0) + 0.08 * cos(ang * 2.0 - r * 3.0);
    highp float body = 1.0 - smoothstep(0.08, tear, r);
    body = body * body;

    highp float shade = clamp(0.78 + 0.22 * (c.y * 0.7 + c.x * 0.25), 0.55, 1.0);
    highp vec3 col = mix(vec3(0.74, 0.82, 0.84), splash_color.rgb, shade);

    highp float far_fade = 1.0 - smoothstep(620.0, 1050.0, var_depth);
    highp float alpha = clamp(body * splash_color.a * far_fade, 0.0, 0.94);

    gl_FragColor = vec4(col, alpha);
}
