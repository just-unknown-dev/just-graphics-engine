#version 460 core

// Lit meshes. Every draw is instanced: slot 0 holds the mesh's vertices,
// slot 1 one model matrix and one normal matrix per instance.

in vec3 position;
in vec2 texcoord;
in vec3 bits;   // normal, tangent and colour (vertex.glsl)

in vec4 model_0;
in vec4 model_1;
in vec4 model_2;
in vec4 model_3;
in vec4 normal_0;
in vec4 normal_1;
in vec4 normal_2;

#include "shaders/core/frame.glsl"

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
#include "shaders/core/sway.glsl"

#include "shaders/core/vertex.glsl"

void main() {
  uvec3 words = vertex_words(bits);
  vec3 normal = vertex_normal(words);
  vec4 tangent = vertex_tangent(words);
  vec4 color = vertex_color(words);
  // model_0.w: how far it sways.
  mat4 model = mat4(vec4(model_0.xyz, 0.0), model_1, model_2, model_3);
  mat3 normal_matrix = mat3(normal_0.xyz, normal_1.xyz, normal_2.xyz);
  vec4 world = model * vec4(position, 1.0);
  world.xyz = swayed(world.xyz, model_3.xyz, model_0.w, frame.wind);
  gl_Position = frame.view_projection * world;
  v_world = world.xyz;
  v_normal = normal_matrix * normal;
  v_tangent = vec4(mat3(model) * tangent.xyz, tangent.w);
  v_texcoord = instance_uv(normal_2.w, texcoord, position, normal, model);
  v_color = vec4(color.rgb * instance_tint(normal_1.w), color.a);
  v_fade = normal_0.w;
  v_place = instance_place(model);
}
