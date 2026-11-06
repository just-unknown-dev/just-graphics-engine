#version 460 core

// Alpha-masked shadow casters (a leaf card, a fence): shadow.vert, passing
// the texture coordinate on for shadow_masked.frag's cutout.

in vec3 position;
in vec2 texcoord;

in vec4 model_0;
in vec4 model_1;
in vec4 model_2;
in vec4 model_3;

uniform Shadow {
  mat4 light_view_projection;   // already flipped for the GPU's clip space
} shadow;

out float v_depth;
out vec2 v_texcoord;

void main() {
  mat4 model = mat4(model_0, model_1, model_2, model_3);
  vec4 clip = shadow.light_view_projection * (model * vec4(position, 1.0));
  gl_Position = clip;
  v_depth = clip.z;
  v_texcoord = texcoord;
}
