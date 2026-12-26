#version 460 core

// How far what is drawn here moved across the screen since the frame
// before (rg: to where it was, of the picture's width and height), and how
// far away it is (b: metres), so whoever reads it knows whether it is what
// the scene shows.

in vec4 v_now;
in vec4 v_before;
in float v_depth;

out vec4 frag_color;

void main() {
  if (v_before.w <= 0.0) discard;
  frag_color = vec4((v_before.xy / v_before.w - v_now.xy / v_now.w) * 0.5, v_depth, 1.0);
}
