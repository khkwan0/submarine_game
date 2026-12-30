varying highp vec4 var_position;
varying highp vec3 var_world_pos;
varying highp vec3 var_world_normal;
varying highp vec2 var_texcoord0;
varying highp vec3 var_normal;
varying highp vec4 var_light;

uniform highp sampler2D tex0;
uniform highp vec4 ambient_light;
uniform highp vec4 time;
uniform highp vec4 cam_pos;
uniform highp vec4 depth_light;

highp float caustic_pattern(highp vec2 p, highp float t, highp float detail)
{
    highp float w1 = sin(p.x * 0.42 + t * 1.1 + sin(p.y * 0.31 - t * 0.8));
    highp float w2 = sin(p.y * 0.38 - t * 0.9 + sin(p.x * 0.29 + t * 0.7));
    highp float w3 = sin((p.x + p.y) * 0.26 + t * 0.65);
    highp float c = clamp((w1 * w2 + w3 * 0.5) * 0.5 + 0.5, 0.0001, 1.0);
    return pow(c, 3.0);
}

void main()
{
    highp vec4 tex = texture2D(tex0, var_texcoord0);
    if (tex.a < 0.08) {
        discard;
    }

    highp vec3 N = normalize(var_normal);
    highp vec3 WN = normalize(var_world_normal);
    highp float dist_raw = length(var_position.xyz);
    highp vec3 V = -var_position.xyz / max(dist_raw, 0.0001);
    highp vec3 L = normalize(var_light.xyz);
    highp float dl = depth_light.x;
    highp float detail = depth_light.y;

    highp float ndl = max(dot(N, L), 0.0);
    highp vec3 diffuse = vec3(0.68, 1.05, 1.25) * dl * ndl;
    highp float hemi = WN.y * 0.5 + 0.5;
    highp vec3 ambient = mix(vec3(0.08, 0.14, 0.20), ambient_light.rgb * dl, hemi);

    highp vec3 final_color = tex.rgb * (ambient + diffuse);

    highp float surface_y = time.y;
    if (var_world_pos.y >= surface_y) {
        // Above water: overcast maritime sky, matching the hull's air lighting
        highp vec3 air_amb = mix(vec3(0.12, 0.16, 0.18), vec3(0.58, 0.63, 0.66), hemi);
        highp vec3 air_diff = vec3(0.88, 0.91, 0.92) * ndl * 0.98;
        final_color = tex.rgb * (air_amb + air_diff);
    } else if (cam_pos.y >= surface_y) {
        // Above-water camera viewing underwater markings
        if (dist_raw > 131.23 && cam_pos.w < 0.5) {
            discard;
        }

        highp vec3 ray_to_frag = var_world_pos - cam_pos.xyz;
        highp float t_hit = clamp((cam_pos.y - surface_y) / max(cam_pos.y - var_world_pos.y, 0.001), 0.0, 1.0);
        highp vec3 hit_pos = cam_pos.xyz + ray_to_frag * t_hit;
        highp float water_depth = surface_y - var_world_pos.y;

        highp float t_w = time.x;
        highp float wx = sin(hit_pos.x * 0.45 + t_w * 2.2 + cos(hit_pos.z * 0.35 - t_w * 1.6));
        highp float wz = cos(hit_pos.z * 0.48 - t_w * 1.9 + sin(hit_pos.x * 0.38 + t_w * 1.4));
        highp float ripple = sin((hit_pos.x - hit_pos.z) * 0.85 + t_w * 3.1);

        highp vec2 refr_uv = var_world_pos.xz + vec2(wx, wz) * (1.5 + min(water_depth, 20.0) * 0.22);
        highp float refr_c = caustic_pattern(refr_uv, t_w * 1.3, max(detail, 0.85));
        highp float shimmer = clamp(0.72 + 0.38 * wx * wz + 0.22 * ripple, 0.40, 1.40);
        final_color = final_color * vec3(0.52, 0.78, 0.80) * shimmer
                    + vec3(0.08, 0.24, 0.26) * refr_c * 0.45;

        highp float fade40 = smoothstep(40.0, 131.23, dist_raw);
        final_color = mix(final_color, vec3(0.056, 0.095, 0.102), fade40);
    }

    if (cam_pos.w > 0.01) {
        highp float outline = smoothstep(0.45, 0.78, 1.0 - max(dot(N, V), 0.0));
        highp float k = clamp(cam_pos.w, 0.0, 1.0);
        final_color = mix(final_color, vec3(0.22, 1.0, 0.82), max(outline, 0.18) * k);
    }

    highp float vol_depth = clamp(dist_raw / 600.0, 0.005, 0.98);
    gl_FragColor = vec4(final_color, vol_depth);
}
