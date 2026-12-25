varying highp vec3 var_position;
varying highp vec3 var_normal;
varying highp vec3 var_local_pos;

uniform highp vec4 ping_params; // x: alpha [0..1], y: time, z: radius

void main()
{
    highp float alpha = ping_params.x;
    if (alpha < 0.004) {
        discard;
    }

    highp vec3 N = normalize(var_normal);
    highp vec3 V = normalize(-var_position);
    highp float ndv = abs(dot(N, V));

    // Translucent 3D acoustic wavefront sphere with smooth far-plane fade (prevents abrupt pop/flash at far_z)
    highp float cam_dist = length(var_position);
    highp float dist_fade = smoothstep(2450.0, 550.0, cam_dist);
    highp float rim = pow(clamp(1.0 - ndv, 0.0, 1.0), 2.5);
    highp float interior = 0.14 + 0.08 * sin(var_local_pos.y * 22.0 - ping_params.y * 8.0);
    highp float intensity = (rim * 1.15 + interior) * alpha * dist_fade;

    highp vec3 col = mix(vec3(0.14, 0.78, 0.94), vec3(0.58, 1.0, 0.94), clamp(rim, 0.0, 1.0));
    gl_FragColor = vec4(col * intensity, intensity);
}