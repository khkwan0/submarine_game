varying highp vec3 var_world_pos;
varying highp float var_depth;

void main()
{
    if (var_world_pos.y < -0.5) {
        discard;
    }
    highp float d = clamp(var_depth, 0.0, 1.0);
    highp float hi = floor(d * 255.0) / 255.0;
    highp float lo = fract(d * 255.0);
    gl_FragColor = vec4(hi, lo, 0.0, 1.0);
}
