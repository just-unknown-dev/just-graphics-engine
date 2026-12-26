#version 460 core

// As far as can be, over a square of a shadow atlas about to be drawn
// again: the rest of the atlas keeps what it holds.

out vec4 frag_color;

void main() {
  frag_color = vec4(1e30, 0.0, 0.0, 1.0);
}
