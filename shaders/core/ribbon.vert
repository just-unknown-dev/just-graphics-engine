#version 460 core

// Particle trails: strips built on the CPU (ParticleRibbonDraw3D), facing
// the camera already, one vertex each — drawn with the particle fragment
// shader, so they blend, fog and tonemap as particles do.

in vec3 position;   // world, engine axes
in vec2 texcoord;   // u across the strip, v along it
in vec4 color;      // premultiplied linear rgb, alpha (0: added)

#include "shaders/core/frame.glsl"

out vec2 v_texcoord;
out vec4 v_color;
out vec3 v_world;
out vec4 v_clip;
out float v_soft;

void main() {
  gl_Position = frame.view_projection * vec4(position, 1.0);
  v_texcoord = texcoord;
  v_color = color;
  v_world = position;
  v_clip = gl_Position;
  v_soft = 0.0;
}
