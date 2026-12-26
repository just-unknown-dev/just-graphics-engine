#version 460 core

// How bright the picture is, in a few cells (log2 of the light in each):
// what auto-exposure adapts to.

in vec2 v_clip;
in vec2 v_texcoord;

uniform sampler2D source;

out vec4 frag_color;

void main() {
  vec2 cell = vec2(dFdx(v_texcoord.x), dFdy(v_texcoord.y));
  float sum = 0.0;
  for (int y = 0; y < 6; y++) {
    for (int x = 0; x < 6; x++) {
      vec2 off = (vec2(x, y) + 0.5) / 6.0 - 0.5;
      vec3 c = textureLod(source, v_texcoord + off * cell, 0.0).rgb;
      sum += log2(clamp(dot(c, vec3(0.2126, 0.7152, 0.0722)), 1e-4, 1e4));
    }
  }
  frag_color = vec4(sum / 36.0, 0.0, 0.0, 1.0);
}
