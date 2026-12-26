// Where what is seen at a pixel was on screen a frame ago: moved by the
// camera alone, or as the velocity pass says of what moves itself.

#ifndef MOTION_GLSL_
#define MOTION_GLSL_

#include "shaders/core/scene_depth.glsl"
#include "shaders/core/view_space.glsl"

uniform Motion {
  vec4 lens;         // view_space.glsl
  vec4 lens_offset;
  mat4 reproject;    // a point in this view -> the frame before's clip space (y down)
  vec4 options;      // x: 1 = the velocity texture is bound
} motion;

uniform sampler2D velocity_texture;

// uv: where on screen, depth: how far; at: its pixel in the velocity texture.
vec2 uv_before(vec2 uv, float depth, ivec2 at) {
  if (depth < DEPTH_HELD) return uv;
  if (motion.options.x > 0.5) {
    vec4 moved = texelFetch(velocity_texture, at, 0);
    if (moved.a > 0.5 && abs(moved.b - depth) < 0.03 * depth + 0.05) return uv + moved.rg;
  }
  vec4 clip = motion.reproject * vec4(view_point(uv, depth, motion.lens, motion.lens_offset), 1.0);
  return clip.w <= 0.0 ? vec2(-1.0) : clip.xy / clip.w * 0.5 + 0.5;
}

#endif
