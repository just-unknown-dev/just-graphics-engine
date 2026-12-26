#version 460 core

// What moves of its own accord: where it is and where it was a frame ago.

in vec3 position;

in vec4 model_0;
in vec4 model_1;
in vec4 model_2;
in vec4 model_3;
in vec4 before_0;
in vec4 before_1;
in vec4 before_2;
in vec4 before_3;

uniform Velocity {
  mat4 view_projection;   // as the scene was drawn (its jitter too), for the GPU's clip space
  mat4 now;               // without the jitter, the engine's clip space (y down)
  mat4 before;            // the frame before's
  vec4 depth;             // its dot with a point: metres along the view
} velocity;

out vec4 v_now;
out vec4 v_before;
out float v_depth;

void main() {
  vec4 world = mat4(vec4(model_0.xyz, 0.0), model_1, model_2, model_3) * vec4(position, 1.0);
  vec4 was = mat4(before_0, before_1, before_2, before_3) * vec4(position, 1.0);
  gl_Position = velocity.view_projection * world;
  v_now = velocity.now * world;
  v_before = velocity.before * was;
  v_depth = dot(velocity.depth, world);
}
