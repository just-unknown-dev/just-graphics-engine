#version 460 core

// Contact shade evened out: the 4x4 block round each pixel (whose lines
// were turned sixteen ways), only what lies about as far away.

in vec2 v_clip;
in vec2 v_texcoord;

uniform sampler2D source;   // r: how open, g: its depth

out vec4 frag_color;

void main() {
  ivec2 size = textureSize(source, 0);
  ivec2 at = ivec2(gl_FragCoord.xy);
  vec2 here = texelFetch(source, at, 0).rg;
  // How the depth runs across the surface, so a floor seen at a slant is
  // evened out as well as a wall.
  float right = texelFetch(source, min(at + ivec2(1, 0), size - 1), 0).g - here.g;
  float left = here.g - texelFetch(source, max(at - ivec2(1, 0), ivec2(0)), 0).g;
  float below = texelFetch(source, min(at + ivec2(0, 1), size - 1), 0).g - here.g;
  float above = here.g - texelFetch(source, max(at - ivec2(0, 1), ivec2(0)), 0).g;
  vec2 slope = vec2(abs(right) < abs(left) ? right : left, abs(below) < abs(above) ? below : above);
  float tolerance = 0.01 * here.g + 0.02;
  float sum = 0.0;
  float weight = 0.0;
  for (int y = -2; y < 2; y++) {
    for (int x = -2; x < 2; x++) {
      ivec2 p = clamp(at + ivec2(x, y), ivec2(0), size - 1);
      vec2 there = texelFetch(source, p, 0).rg;
      float expected = here.g + dot(slope, vec2(x, y));
      float w = max(1e-4, 1.0 - abs(there.g - expected) / tolerance);
      sum += there.r * w;
      weight += w;
    }
  }
  frag_color = vec4(clamp(sum / weight, 0.0, 1.0), here.g, 0.0, 1.0);
}
