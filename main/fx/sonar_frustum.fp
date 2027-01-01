varying highp vec3 var_position;
varying highp vec3 var_local_pos;
varying highp vec3 var_local_normal;
varying highp vec2 var_uv;

// x: alpha [0..1], y: time, z: digital receive beam count, w: clamped warning [0 or 1]
uniform highp vec4 frustum_params;

void main()
{
    highp float alpha = frustum_params.x;
    if (alpha < 0.004) {
        discard;
    }

    highp float cam_dist = length(var_position);
    highp float dist_fade = smoothstep(24500.0, 4200.0, cam_dist);

    highp float rx_n = clamp(frustum_params.z, 1.0, 64.0);
    highp float is_far = step(0.999, var_uv.y);
    highp float depth_t = mix(var_uv.y, 1.0, is_far);
    highp float u = var_uv.x;
    highp float v_far = var_uv.y - 1.0;

    // Bright corner wireframe rays along the 4 slanted frustum edges + far rectangle border
    highp float edge_u = smoothstep(0.032, 0.0, min(u, 1.0 - u));
    highp float edge_far = smoothstep(0.035, 0.0, min(v_far, 1.0 - v_far)) * is_far;
    highp float edge_end = smoothstep(0.965, 1.0, depth_t) * (1.0 - is_far);
    highp float frame = max(edge_u, max(edge_far, edge_end));

    // Subtle multi-beam digital receive frustum dividers along top, bottom, and far planes
    highp float is_horiz_face = max(step(0.3, abs(var_local_normal.y)), is_far);
    highp float beam_grid = smoothstep(0.94, 1.0, abs(cos(u * rx_n * 3.14159265))) * is_horiz_face * 0.22;

    // Gentle forward-moving range tick rings from the bow sonar dome
    highp float sweep = smoothstep(0.92, 1.0, sin(depth_t * 28.0 - frustum_params.y * 3.0)) * (1.0 - is_far) * 0.16;

    // Soft volumetric fill that fades out smoothly toward the far end and right at the dome apex
    highp float apex_fade = smoothstep(0.0, 0.06, depth_t);
    highp float tail_fade = mix(1.0 - depth_t * 0.65, 0.28, is_far);
    highp float fill = 0.065 * apex_fade * tail_fade;

    highp float intensity = (fill + frame * 0.42 * apex_fade + beam_grid * tail_fade + sweep * apex_fade) * alpha * dist_fade;

    // Cyan-teal when freely aimed; warm amber tint when clamped against swivel stop
    highp vec3 base_col = mix(vec3(0.12, 0.80, 0.96), vec3(1.0, 0.62, 0.16), frustum_params.w);
    highp vec3 rim_col  = mix(vec3(0.62, 1.0, 0.98), vec3(1.0, 0.88, 0.48), frustum_params.w);
    highp vec3 col = mix(base_col, rim_col, clamp(frame + beam_grid, 0.0, 1.0));
    gl_FragColor = vec4(col * intensity, intensity);
}
