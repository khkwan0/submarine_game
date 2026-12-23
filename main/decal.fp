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
    if (var_world_pos.y < surface_y && cam_pos.y >= surface_y) {
        if (dist_raw > 131.23 && cam_pos.w < 0.5) {
            discard;
        }
        highp float fade40 = smoothstep(40.0, 131.23, dist_raw);
        final_color = mix(final_color, vec3(0.015, 0.095, 0.165), fade40);
    }

    if (cam_pos.w > 0.01) {
        highp float outline = smoothstep(0.45, 0.78, 1.0 - max(dot(N, V), 0.0));
        highp float k = clamp(cam_pos.w, 0.0, 1.0);
        final_color = mix(final_color, vec3(0.22, 1.0, 0.82), max(outline, 0.18) * k);
    }

    gl_FragColor = vec4(final_color, 1.0);
}