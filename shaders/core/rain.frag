#version 460 core

// A drop's streak, or a flake: premultiplied, fogged as the scene is.

in vec2 v_shape;
in vec4 v_color;
in vec3 v_world;

#include "shaders/core/frame.glsl"
#include "shaders/core/fog.glsl"

uniform Drops {
  vec4 options;  // x: 1 for snow
} drops;

out vec4 frag_color;

vec3 aces(vec3 x) {
  return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);
}

vec3 to_srgb(vec3 linear) {
  return mix(linear * 12.92, 1.055 * pow(linear, vec3(1.0 / 2.4)) - 0.055,
             step(vec3(0.0031308), linear));
}

void main() {
  float shape;
  if (drops.options.x > 0.5) {
    vec2 p = vec2(v_shape.x, v_shape.y * 2.0 - 1.0);
    shape = 1.0 - smoothstep(0.35, 1.0, length(p));
  } else {
    shape = (1.0 - v_shape.x * v_shape.x) * smoothstep(0.0, 0.15, v_shape.y) * (1.0 - smoothstep(0.5, 1.0, v_shape.y));
  }
  // Past a thin drop's edge, where a pixel's middle may lie, it would go
  // below nothing.
  float alpha = clamp(v_color.a * shape, 0.0, 1.0);
  vec3 rgb = v_color.rgb;
  if (frame.fog.a > 0.0) {
    rgb = mix(rgb, frame.fog.rgb, fog_share(v_world));
  }
  if (frame.options.y > 0.5) rgb = to_srgb(aces(rgb * frame.options.x));
  frag_color = vec4(rgb * alpha, alpha);
}
