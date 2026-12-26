#version 460 core

// A skinned mesh's edges, posed: wire.vert with the skinning of
// lit_skinned.vert (palettes in the frame's joint texture).

in vec3 position;

in vec4 joint_bits;   // four joints and their weights (vertex.glsl)

in vec4 model_0;
in vec4 model_1;
in vec4 model_2;
in vec4 model_3;
in vec4 skin;   // x: first texel of this instance's palette

uniform Overlay {
  mat4 view_projection;   // already flipped for the GPU's clip space
  vec4 color;             // rgba, as written
  vec4 options;           // x: how far towards the eye, in clip depth
} overlay;

uniform sampler2D joint_texture;

out vec4 v_color;

#include "shaders/core/vertex.glsl"

vec4 joint_row(int texel, int width) {
  return texelFetch(joint_texture, ivec2(texel % width, texel / width), 0);
}

void main() {
  uvec4 influences = joint_words(joint_bits);
  ivec4 joints = vertex_joints(influences);
  vec4 weights = vertex_weights(influences);
  int width = textureSize(joint_texture, 0).x;
  int base = int(skin.x + 0.5);
  vec4 r0 = vec4(0.0);
  vec4 r1 = vec4(0.0);
  vec4 r2 = vec4(0.0);
  for (int i = 0; i < 4; i++) {
    float w = weights[i];
    if (w > 0.0) {
      int t = base + joints[i] * 3;
      r0 += joint_row(t, width) * w;
      r1 += joint_row(t + 1, width) * w;
      r2 += joint_row(t + 2, width) * w;
    }
  }
  vec4 p = vec4(position, 1.0);
  vec3 skinned = vec3(dot(r0, p), dot(r1, p), dot(r2, p));
  mat4 model = mat4(model_0, model_1, model_2, model_3);
  vec4 clip = overlay.view_projection * (model * vec4(skinned, 1.0));
  clip.z += overlay.options.x * clip.w;
  gl_Position = clip;
  v_color = overlay.color;
}
