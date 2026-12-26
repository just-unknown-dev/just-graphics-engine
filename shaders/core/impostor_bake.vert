#version 460 core

// Taking an impostor's pictures: a model's parts drawn once for every
// picture, each copy's model matrix carrying the part straight to its
// picture's square of the atlas (the part's place, the picture's view and
// orthographic lens, the square), its normal matrix the part's own (the
// pictures keep normals in the model's own space).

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

out vec3 v_normal;
out vec2 v_texcoord;
out vec4 v_color;

#include "shaders/core/vertex.glsl"

void main() {
  uvec3 words = vertex_words(bits);
  vec3 normal = vertex_normal(words);
  vec4 color = vertex_color(words);
  mat4 model = mat4(model_0, model_1, model_2, model_3);
  gl_Position = model * vec4(position, 1.0);
  v_normal = mat3(normal_0.xyz, normal_1.xyz, normal_2.xyz) * normal;
  v_texcoord = texcoord;
  v_color = color;
}
