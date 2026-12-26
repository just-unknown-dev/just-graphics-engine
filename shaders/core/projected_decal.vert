#version 460 core

// Projected decals: each instance a box (the unit cube's corners in slot 0,
// the decal in slot 1) drawn over the scene; the fragment shader finds what
// lies in it from the scene's depth.

in vec3 corner;

in vec4 box_0;
in vec4 box_1;
in vec4 box_2;
in vec4 box_3;
in vec4 inv_0;
in vec4 inv_1;
in vec4 inv_2;
in vec4 uv_rect;
in vec4 tint;
in vec4 facing;     // xyz: its way out (world), w: where its depth fade starts
in vec4 angles;     // x: wholly shown above this cosine, y: gone below it

uniform ProjectedDecals {
  mat4 view_projection;          // already flipped for the GPU's clip space
  mat4 inverse_view_projection;  // the same, turned back
  vec4 options;                  // x: the fragment shader's (decoding its texture)
  vec4 depth;                    // its dot with a point: metres along the view
} decals;

out vec4 v_clip;
out vec4 v_inv_0;
out vec4 v_inv_1;
out vec4 v_inv_2;
out vec4 v_uv_rect;
out vec4 v_tint;
out vec4 v_facing;
out vec4 v_angles;

void main() {
  mat4 box = mat4(box_0, box_1, box_2, box_3);
  vec4 clip = decals.view_projection * (box * vec4(corner, 1.0));
  gl_Position = clip;
  v_clip = clip;
  v_inv_0 = inv_0;
  v_inv_1 = inv_1;
  v_inv_2 = inv_2;
  v_uv_rect = uv_rect;
  v_tint = tint;
  v_facing = facing;
  v_angles = angles;
}
