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

    // Soft billowing sea-spray puff with organic turbulent edges
    highp float r = sqrt(r2);
    highp float ang = atan(c.y, c.x);
    highp float wobble = 0.84 + 0.16 * sin(ang * 3.0 + r * 4.0) * cos(ang * 2.0 - r * 3.0);
    highp float puff = (1.0 - smoothstep(0.15, wobble, r));
    puff = puff * puff;

    // Bright overcast crest on upper-right side of spray cloud, cool sea-foam shadow below
    highp float shade = clamp(0.72 + 0.28 * (c.y * 0.75 + c.x * 0.35), 0.45, 1.0);
    highp vec3 col = mix(vec3(0.62, 0.70, 0.72), splash_color.rgb, shade);

    // Gentle distance fade only very far away so big breaches stay visible across the ocean
    highp float far_fade = 1.0 - smoothstep(550.0, 950.0, var_depth);
    highp float alpha = clamp(puff * splash_color.a * far_fade, 0.0, 0.92);

    gl_FragColor = vec4(col, alpha);
}