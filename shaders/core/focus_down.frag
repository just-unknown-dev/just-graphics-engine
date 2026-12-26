#version 460 core

// Depth of field, first: the picture at half its size, how blurred each
// pixel is in the alpha.

in vec2 v_clip;
in vec2 v_texcoord;

#include "shaders/core/scene_depth.glsl"
#include "shaders/core/focus.glsl"

uniform sampler2D source;

out vec4 frag_color;

// A multisampled edge is a mix of what is before and what is behind it, and
// its depth lies between: it goes with the nearer.
float depth_round(ivec2 at, float own) {
  ivec2 last = textureSize(source, 0) - 1;
  float nearer = own;
  for (int i = 0; i < 4; i++) {
    ivec2 o = i < 2 ? ivec2(i * 2 - 1, 0) : ivec2(0, i * 2 - 5);
    nearer = min(nearer, coded_depth(texelFetch(source, clamp(at + o, ivec2(0), last), 0).a));
  }
  return nearer < own * 0.9 ? nearer : own;
}

void main() {
  ivec2 size = textureSize(source, 0);
  ivec2 at = ivec2(v_texcoord * vec2(size) - 0.5);
  vec3 sum = vec3(0.0);
  float weight = 0.0;
  float most = 0.0;
  for (int i = 0; i < 4; i++) {
    ivec2 o = ivec2(i & 1, i >> 1);
    ivec2 p = clamp(at + o, ivec2(0), size - 1);
    vec4 s = texelFetch(source, p, 0);
    float b = blur_of(depth_round(p, coded_depth(s.a)));
    // Glints count for less, or each would become a flickering disc.
    float w = (1e-3 + abs(b)) / (1.0 + max(s.r, max(s.g, s.b)) * 0.25);
    sum += s.rgb * w;
    weight += w;
    if (abs(b) > abs(most)) most = b;
  }
  frag_color = vec4(sum / weight, most);
}
