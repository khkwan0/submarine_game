varying highp vec2 var_texcoord0;
uniform lowp sampler2D scene_tex;

void main()
{
    gl_FragColor = texture2D(scene_tex, var_texcoord0);
}
