varying highp vec3 var_position;
varying highp vec3 var_normal;
varying highp vec3 var_local_pos;

uniform highp vec4 ping_params;  // x: alpha [0..1], y: time, z: radius, w: 0=friendly cyan, 1=enemy red
uniform highp vec4 ping_frustum; // x: tan(hfov/2), y: tan(vfov/2), z: rx beams, w: 1=directional frustum, 0=omni

void main()
{
    highp float alpha = ping_params.x;
    if (alpha < 0.004) {
        discard;
    }

    highp float cam_dist = length(var_position);
    highp float dist_fade = smoothstep(24500.0, 5500.0, cam_dist);

    if (ping_frustum.w > 0.5) {
        // Directional camera-frustum spherical wavefront propagating along local +Z
        if (var_local_pos.z <= 0.002) {
            discard;
        }
        highp float fx = var_local_pos.x / var_local_pos.z;
        highp float fy = var_local_pos.y / var_local_pos.z;
        highp float th = max(0.005, ping_frustum.x);
        highp float tv = max(0.005, ping_frustum.y);
        highp float nx = abs(fx) / th;
        highp float ny = abs(fy) / tv;
        if (nx > 1.0 || ny > 1.0) {
            discard;
        }

        // Bright glowing slanted frustum boundary frame
        highp float edge = smoothstep(0.84, 1.0, max(nx, ny));
        // Subtle vertical digital receive-beam subdivisions across the horizontal arc
        highp float u = (fx / th) * 0.5 + 0.5;
        highp float rx_n = clamp(ping_frustum.z, 1.0, 32.0);
        highp float rx_lines = smoothstep(0.92, 1.0, abs(cos(u * rx_n * 3.14159265))) * 0.28;
        // Animated acoustic wavefront shimmer across the spherical cap
        highp float pulse = 0.24 + 0.12 * sin((ny * 10.0 + nx * 10.0) - ping_params.y * 14.0);
        highp float intensity = (edge * 1.15 + rx_lines + pulse) * alpha * dist_fade;

        highp vec3 friendly_a = vec3(0.14, 0.82, 0.98);
        highp vec3 friendly_b = vec3(0.68, 1.0, 0.98);
        highp vec3 enemy_a    = vec3(1.0, 0.26, 0.14);
        highp vec3 enemy_b    = vec3(1.0, 0.72, 0.42);
        highp vec3 c_a = mix(friendly_a, enemy_a, ping_params.w);
        highp vec3 c_b = mix(friendly_b, enemy_b, ping_params.w);
        highp vec3 col = mix(c_a, c_b, clamp(edge + rx_lines, 0.0, 1.0));
        gl_FragColor = vec4(col * intensity, intensity);
        return;
    }

    highp vec3 N = normalize(var_normal);
    highp vec3 V = normalize(-var_position);
    highp float ndv = abs(dot(N, V));

    // Translucent 3D omnidirectional acoustic wavefront sphere with smooth far-plane fade
    highp float rim = pow(clamp(1.0 - ndv, 0.0, 1.0), 2.5);
    highp float interior = 0.14 + 0.08 * sin(var_local_pos.y * 22.0 - ping_params.y * 8.0);
    highp float intensity = (rim * 1.15 + interior) * alpha * dist_fade;

    highp vec3 c_a = mix(vec3(0.14, 0.78, 0.94), vec3(1.0, 0.28, 0.18), ping_params.w);
    highp vec3 c_b = mix(vec3(0.58, 1.0, 0.94),  vec3(1.0, 0.70, 0.45), ping_params.w);
    highp vec3 col = mix(c_a, c_b, clamp(rim, 0.0, 1.0));
    gl_FragColor = vec4(col * intensity, intensity);
}
