#version 460 core

// Shadow casters, seen from the sun or from a light: only positions and
// model matrices. The depth is written as a colour (Flutter GPU can't
// sample depth textures): a light's clip z, or metres along the camera's
// view (the scene's depth), which both grow evenly with the distance.

in vec3 position;

in vec4 model_0;
in vec4 model_1;
in vec4 model_2;
in vec4 model_3;

uniform Shadow {
  mat4 light_view_projection;   // already flipped for the GPU's clip space
  vec4 depth;                   // what is written: its dot with a point in the world
  vec4 wind;                    // the frame's (sway.glsl)
} shadow;

#include "shaders/core/sway.glsl"

out float v_depth;

void main() {
  mat4 model = mat4(vec4(model_0.xyz, 0.0), model_1, model_2, model_3);
  vec4 world = model * vec4(position, 1.0);
  world.xyz = swayed(world.xyz, model_3.xyz, model_0.w, shadow.wind);
  vec4 clip = shadow.light_view_projection * world;
  gl_Position = clip;
  // In 0..1 from the sun, where w is 1; from a light, metres scaled and
  // moved (its projection's z row).
  v_depth = dot(shadow.depth, world);
}
