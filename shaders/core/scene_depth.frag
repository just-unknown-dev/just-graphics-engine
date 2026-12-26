#version 460 core

// How far away what the picture shows is, at half size, for the next
// frame's water: contact_shade.frag's picture without the shade (r: 1,
// g: metres along the view).

in vec2 v_clip;
in vec2 v_texcoord;

uniform sampler2D scene;

out vec4 frag_color;

#include "shaders/core/scene_depth.glsl"

void main() {
  ivec2 size = textureSize(scene, 0);
  ivec2 at = clamp(ivec2(v_texcoord * vec2(size) - 0.75), ivec2(0), size - 1);
  frag_color = vec4(1.0, coded_depth(texelFetch(scene, at, 0).a), 0.0, 1.0);
}
