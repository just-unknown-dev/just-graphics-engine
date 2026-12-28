#version 460 core

// Skinned lit meshes. Slot 0 holds the mesh's vertices, slot 1 each
// vertex's four joints and weights, slot 2 per instance a model matrix, a
// normal matrix and where its joint palette starts in joint_texture. Each
// joint is three texels: the top three rows of its skinning matrix. One
// texture holds every palette of the frame, so characters sharing a mesh
// and material stay one instanced draw.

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
in vec4 skin;   // x: first texel of this instance's palette

#include "shaders/core/frame.glsl"

uniform sampler2D joint_texture;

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

#include "shaders/core/vertex.glsl"

vec4 joint_row(int texel, int width) {
  return texelFetch(joint_texture, ivec2(texel % width, texel / width), 0);
}

#include "shaders/core/instance.glsl"

void main() {
  uvec4 influences = joint_words(joint_bits);
  ivec4 joints = vertex_joints(influences);
  vec4 weights = vertex_weights(influences);
  uvec3 words = vertex_words(bits);
  vec3 normal = vertex_normal(words);
  vec4 tangent = vertex_tangent(words);
  vec4 color = vertex_color(words);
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
  // The blended matrix's upper 3x3, by columns.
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
