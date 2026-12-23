varying highp vec2 var_texcoord0;

uniform highp vec4 ping_params; // x: alpha [0..1], y: time, z: radius

void main()
{
    highp float alpha = ping_params.x;
    if (alpha < 0.005) {
        discard;
    }

    highp vec2 c = (var_texcoord0 - vec2(0.5)) * 2.0;
    highp float r = length(c);
    if (r > 1.0 || r < 0.84) {
        discard;
    }

    // Crisp thin translucent sonar ring: bright leading outer edge, soft inner trail
    highp float outer = smoothstep(1.0, 0.96, r);
    highp float inner = smoothstep(0.84, 0.965, r);
    highp float ring = outer * (inner * inner) * 0.72 * alpha;

    highp vec3 col = mix(vec3(0.14, 0.80, 0.92), vec3(0.58, 1.0, 0.95), inner);
    gl_FragColor = vec4(col * ring, ring);
}