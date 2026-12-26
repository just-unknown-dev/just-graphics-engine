#version 460 core

// A skinned mesh's edges, posed, with the palette in a uniform block (the
// fallback, as lit_skinned_uniform.vert).

in vec3 position;

in vec4 joint_bits;   // four joints and their weights (vertex.glsl)

in vec4 model_0;
in vec4 model_1;
in vec4 model_2;
in vec4 model_3;

uniform Overlay {
  mat4 view_projection;
  vec4 color;
  vec4 options;
} overlay;

uniform Skin {
  vec4 rows[192];
} skin_palette;

out vec4 v_color;

#include "shaders/core/vertex.glsl"

void main() {
  uvec4 influences = joint_words(joint_bits);
  ivec4 joints = vertex_joints(influences);
  vec4 weights = vertex_weights(influences);
  vec4 r0 = vec4(0.0);
  vec4 r1 = vec4(0.0);
  vec4 r2 = vec4(0.0);
  for (int i = 0; i < 4; i++) {
    float w = weights[i];
    if (w > 0.0) {
      int t = joints[i] * 3;
      r0 += skin_palette.rows[t] * w;
      r1 += skin_palette.rows[t + 1] * w;
      r2 += skin_palette.rows[t + 2] * w;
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
