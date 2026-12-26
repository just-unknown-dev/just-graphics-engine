#version 460 core

// Auto-exposure: what the light is to be multiplied by, one pixel, moved
// from the frame before's toward what this frame needs, as an eye adapts.

in vec2 v_clip;
in vec2 v_texcoord;

uniform Exposure {
  vec4 range;   // x: the grey the middle of the picture is brought to, y, z: least and most, w: amount
  vec4 speed;   // x: share of the way this frame when it gets darker, y: brighter; z: 1 = at once
} exposure;

uniform sampler2D source;     // log2 of the light in each cell
uniform sampler2D previous;

out vec4 frag_color;

void main() {
  ivec2 size = textureSize(source, 0);
  float sum = 0.0;
  float weights = 0.0;
  for (int y = 0; y < size.y; y++) {
    for (int x = 0; x < size.x; x++) {
      vec2 off = (vec2(x, y) + 0.5) / vec2(size) * 2.0 - 1.0;
      // What is looked at counts for more than the edges.
      float w = 1.0 - 0.75 * min(dot(off, off), 1.0);
      sum += texelFetch(source, ivec2(x, y), 0).r * w;
      weights += w;
    }
  }
  float wanted = log2(exposure.range.x) - sum / weights;
  wanted = clamp(wanted, log2(exposure.range.y), log2(exposure.range.z)) * exposure.range.w;
  float was = log2(max(texelFetch(previous, ivec2(0), 0).r, 1e-5));
  // Less exposure is needed as it gets brighter.
  float share = exposure.speed.z > 0.5 ? 1.0 : (wanted < was ? exposure.speed.y : exposure.speed.x);
  frag_color = vec4(exp2(mix(was, wanted, share)), 0.0, 0.0, 1.0);
}
