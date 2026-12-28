#version 460 core

// Skinned lit meshes where float textures can't be read in the vertex
// stage: the palette (at most 64 joints, three rows each) comes in a
// uniform block, one instance per draw.

in vec3 position;
in vec2 texcoord;
in vec3 bits;   // normal, tangent and colour (vertex.glsl)

in vec4 joint_bits;   // four joints and their weights (vertex.glsl)

in vec4 model_0;
in vec4 model_1;
in vec4 model_2;
in vec4 model_3;
in vec4 normal_0;
in vec4 normal_1;
in vec4 normal_2;

#include "shaders/core/frame.glsl"

uniform Skin {
  vec4 rows[192];   // 64 joints x 3 rows
} skin_palette;

out vec3 v_world;
out vec3 v_normal;
out vec4 v_tangent;
out vec2 v_texcoord;
out vec4 v_color;
// A level of detail's screen-door fade (normal_0.w): above 0 fading in,
// below 0 fading out, 0 whole.
flat out float v_fade;
// Where rain on it is kept (instance_place).
flat out vec4 v_place;

#include "shaders/core/instance.glsl"

#include "shaders/core/vertex.glsl"

void main() {
  uvec4 influences = joint_words(joint_bits);
  ivec4 joints = vertex_joints(influences);
  vec4 weights = vertex_weights(influences);
  uvec3 words = vertex_words(bits);
  vec3 normal = vertex_normal(words);
  vec4 tangent = vertex_tangent(words);
  vec4 color = vertex_color(words);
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
  mat3 joint3 = mat3(r0.x, r1.x, r2.x, r0.y, r1.y, r2.y, r0.z, r1.z, r2.z);

  mat4 model = mat4(model_0, model_1, model_2, model_3);
  mat3 normal_matrix = mat3(normal_0.xyz, normal_1.xyz, normal_2.xyz);
  vec4 world = model * vec4(skinned, 1.0);
  gl_Position = frame.view_projection * world;
  v_world = world.xyz;
  v_normal = normal_matrix * (joint3 * normal);
  v_tangent = vec4(mat3(model) * (joint3 * tangent.xyz), tangent.w);
  v_texcoord = texcoord;
  v_color = vec4(color.rgb * instance_tint(normal_1.w), color.a);
  v_fade = normal_0.w;
  v_place = instance_place(model);
}
