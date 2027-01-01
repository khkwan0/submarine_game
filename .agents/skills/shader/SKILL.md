---
name: shader
description: >-
  Use when creating or changing a Defold shader, material, vertex program,
  fragment program, sampler, or material constant in Subgame. Covers the
  documented Defold shader and material workflow, including the modern
  #version 140 pipeline and uniform blocks.
---

# Defold Shaders and Materials

Read the Defold manuals before writing or changing a shader:

- Shader programs: https://defold.com/manuals/shader/
- Materials: https://defold.com/manuals/material/

Defold compiles shaders during the normal project build. Do not compile them with a separate Java, shaderc, or Bob shader-compiler call. Do not build, hot-reload, launch, or restart the project. The user builds and runs the game. Shader errors show up in the Defold editor console, including the material path.

## Pipeline

Defold picks the pipeline from the shader source:

- No `#version` line: legacy pipeline. ES2 GLSL with `attribute`, `varying`, `texture2D`, and `gl_FragColor`. Each non-opaque uniform is its own buffer.
- `#version 140` or newer: modern pipeline. SPIR-V compatible GLSL.

Write new shaders for the modern pipeline. Convert an existing legacy shader when it is being rewritten, or when its separate legacy uniforms no longer fit the target graphics API. Leave an untouched legacy shader on the legacy pipeline. A vertex program and its fragment program must use the same pipeline.

## Modern shader requirements

Follow the shader manual's migration rules:

- Start the `.vp` and `.fp` with `#version 140`.
- Vertex inputs use `in`, not `attribute`.
- Vertex outputs use `out`. Matching fragment inputs use `in`.
- Put every non-opaque uniform in a uniform block. Samplers stay outside the block as `uniform sampler2D`.
- Block members keep their own names. The material, `go.set`, `go.get`, and `render.constant_buffer` still address those names.
- Fragment output uses an `out` variable. Do not write `gl_FragColor`.
- Sample textures with `texture()`, not `texture2D`.

```glsl
#version 140

uniform vertex_inputs
{
    mat4 mtx_worldview;
    mat4 mtx_proj;
    vec4 tint;
};

in vec4 position;
in vec2 texcoord0;
out vec2 var_texcoord0;

void main()
{
    gl_Position = mtx_proj * mtx_worldview * position;
    var_texcoord0 = texcoord0;
}
```

```glsl
#version 140

in vec2 var_texcoord0;
out vec4 color_out;

uniform sampler2D tex0;

uniform fragment_inputs
{
    vec4 tint;
};

void main()
{
    color_out = texture(tex0, var_texcoord0) * tint;
}
```

Shared snippets go in `.glsl` files and are pulled in with `#include`. Use header guards when a snippet can be included more than once.

## Material

Create or edit the `.material` that binds the programs:

- `vertex_program` and `fragment_program` point at the `.vp` and `.fp`.
- Every uniform the shader uses needs a matching vertex or fragment constant, or a sampler with the same name.
- Engine matrices use the documented constant types, such as `CONSTANT_TYPE_WORLD`, `CONSTANT_TYPE_WORLDVIEW`, and `CONSTANT_TYPE_PROJECTION`.
- Custom `vec4` values use `CONSTANT_TYPE_USER`. Custom matrices use `CONSTANT_TYPE_USER_MATRIX4`.
- A constant that the shader does not use is stripped and cannot be set at runtime.
- Model components declare the attributes the mesh supplies, usually `position`, `texcoord0`, and `normal`.

Set a model or component constant from Lua with `go.set`. GUI nodes use `gui.set`. A render script can override constants for a draw with `render.constant_buffer()`.

## Subgame

- `main/ocean/water_surface.vp` and `water_surface.fp` use the modern pipeline. Their constants live in `vertex_inputs` and `fragment_inputs`. Keep the existing constant names (`time`, `cam_pos`, `wake0`, `wake_s0`, `splash_r0`, `shadow_r0`, and the rest) so `water_surface.script` and `surface_wake.lua` can keep setting them with `go.set`.
- The ocean surface is procedural, so sampler `max_anisotropy` does not filter it. `water_surface.fp` fades each wave and noise band from the screen-space footprint of `var_world_pos.xz`, using the footprint along the wave direction so grazing views filter anisotropically. Geometric swell in both `water_surface.vp` and `sea_swell` fades each train from the local camera-centered ring spacing, using horizontal radius so the two shaders stay matched. Keep that spacing function aligned with `build_water_surface.py`.
- `submarine.vp` is shared with decal, torpedo, and Tomahawk materials. Shared hull-shader constraints live in `.agents/skills/virginia-model/SKILL.md`.
- Shadow receivers bind the shadow map by the sampler name `shadow_map`.
- Ford hull, deck marks, and side numbers use the modern `ford.vp` / `ford.fp` and `ford_decal.vp` / `ford_decal.fp` shaders. Flight-deck fragments that face up and sample the black non-skid swatch get rough matte lighting.
