#version 460 core

// velocity.vert for a skinned mesh: posed as it is, and as it was.

in vec3 position;

in vec4 joints;
in vec4 weights;

in vec4 model_0;
in vec4 model_1;
in vec4 model_2;
in vec4 model_3;
in vec4 before_0;
in vec4 before_1;
in vec4 before_2;
in vec4 before_3;
in vec4 skin;   // the first texel of its palette (x), and of the frame before's (y)

uniform Velocity {
  mat4 view_projection;
  mat4 now;
  mat4 before;
  vec4 depth;
} velocity;

uniform sampler2D joint_texture;

out vec4 v_now;
out vec4 v_before;
out float v_depth;

vec4 joint_row(int texel, int width) {
  return texelFetch(joint_texture, ivec2(texel % width, texel / width), 0);
}

vec3 posed(int base, int width) {
  vec4 p = vec4(position, 1.0);
  vec3 at = vec3(0.0);
  for (int i = 0; i < 4; i++) {
    float w = weights[i];
    if (w > 0.0) {
      int t = base + int(joints[i] + 0.5) * 3;
      at += vec3(dot(joint_row(t, width), p), dot(joint_row(t + 1, width), p),
                 dot(joint_row(t + 2, width), p)) * w;
    }
  }
  return at;
}

void main() {
  int width = textureSize(joint_texture, 0).x;
  vec4 world = mat4(model_0, model_1, model_2, model_3) * vec4(posed(int(skin.x + 0.5), width), 1.0);
  vec4 was = mat4(before_0, before_1, before_2, before_3) * vec4(posed(int(skin.y + 0.5), width), 1.0);
  gl_Position = velocity.view_projection * world;
  v_now = velocity.now * world;
  v_before = velocity.before * was;
  v_depth = dot(velocity.depth, world);
}
