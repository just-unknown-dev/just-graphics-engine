#version 460 core

// Impostors: a model far away drawn as one card turned to the camera,
// showing the pictures of it taken from the three directions nearest the
// one it is seen from (an octahedral grid of directions over the
// hemisphere above it), blended. Slot 0 holds the card's corners (±1 in
// x, y), slot 1 one model matrix and one normal matrix per copy (a copy's
// place, turn and size, as its mesh's).
//
// Each picture is an orthographic view of the model's bounding sphere
// along its direction; a corner of the card is found in each by following
// the view ray through it to that picture's plane, so the three line up
// as the view turns between them.

in vec3 position;

in vec4 model_0;
in vec4 model_1;
in vec4 model_2;
in vec4 model_3;
in vec4 normal_0;
in vec4 normal_1;
in vec4 normal_2;

#include "shaders/core/frame.glsl"

uniform Impostor {
  vec4 params;   // x: pictures a side, y: the model's radius, z: half a texel (picture units)
  vec4 centre;   // xyz: the middle of the model's bounding sphere, in its own space
  vec4 tint;     // rgb: multiplies its colour (the LOD debug view's)
} impostor;

out vec3 v_world;
// Where the fragment is in each of the three pictures (0..1 across it).
out vec4 v_local_ab;
out vec2 v_local_c;
// Which pictures (column, row) and how much of each.
flat out vec4 v_cell_ab;
flat out vec2 v_cell_c;
flat out vec3 v_weights;
// The copy's normal matrix: the pictures' own-space normals into the world.
flat out vec3 v_normal_x;
flat out vec3 v_normal_y;
flat out vec3 v_normal_z;
flat out float v_fade;

// A direction above the model (up is -Y) as a point of the hemi-octahedral
// square, -1..1 each way; below the horizon, the horizon's.
vec2 hemi_oct(vec3 d) {
  float up = max(-d.y, 0.0);
  vec2 p = vec2(d.x, d.z) / (abs(d.x) + abs(d.z) + up);
  return vec2(p.x + p.y, p.x - p.y);
}

vec3 hemi_oct_direction(vec2 e) {
  vec2 t = vec2(e.x + e.y, e.x - e.y) * 0.5;
  vec3 v = vec3(t.x, t.y, 1.0 - abs(t.x) - abs(t.y));
  return normalize(vec3(v.x, -v.z, v.y));
}

// A picture's right and up, seen from [d]: as the pictures were taken.
void basis(vec3 d, out vec3 right, out vec3 up) {
  vec3 ref = abs(d.y) > 0.999 ? vec3(0.0, 0.0, 1.0) : vec3(0.0, -1.0, 0.0);
  right = normalize(cross(ref, d));
  up = cross(d, right);
}

// Where [q] (own space, from the sphere's middle), seen along [view] (the
// way the camera looks, own space), lands in the picture taken from [d]:
// 0..1 across it, top row first.
vec2 local_uv(vec3 q, vec3 view, vec3 d, float radius) {
  vec3 right;
  vec3 up;
  basis(d, right, up);
  float along = dot(view, d);
  vec3 hit = q - view * (dot(q, d) / (abs(along) < 1e-4 ? -1e-4 : along));
  return vec2(0.5 + dot(hit, right) / (2.0 * radius),
              0.5 - dot(hit, up) / (2.0 * radius));
}

void main() {
  mat4 model = mat4(vec4(model_0.xyz, 0.0), model_1, model_2, model_3);
  mat3 normal_matrix = mat3(normal_0.xyz, normal_1.xyz, normal_2.xyz);
  float scale = max(length(model_0.xyz), max(length(model_1.xyz), length(model_2.xyz)));
  float radius = impostor.params.y;
  vec3 centre = (model * vec4(impostor.centre.xyz, 1.0)).xyz;

  // The card, turned to the camera, as wide as the sphere.
  vec3 to_camera = normalize(frame.camera_position.xyz - centre);
  vec3 right;
  vec3 up;
  basis(to_camera, right, up);
  vec3 world = centre + (right * position.x + up * position.y) * radius * scale;
  gl_Position = frame.view_projection * vec4(world, 1.0);
  v_world = world;

  // Its own space: the normal matrix is the turn over the scale, so its
  // transpose turns the world back (up to that scale).
  mat3 back = transpose(normal_matrix);
  vec3 seen = normalize(back * to_camera);
  vec3 q = back * (world - centre);

  // The three grid points round the direction it is seen from.
  float n = impostor.params.x;
  vec2 g = (hemi_oct(seen) * 0.5 + 0.5) * (n - 1.0);
  vec2 cell = clamp(floor(g), vec2(0.0), vec2(n - 2.0));
  vec2 f = clamp(g - cell, vec2(0.0), vec2(1.0));
  vec2 a;
  vec2 b;
  vec2 c;
  if (f.x + f.y <= 1.0) {
    a = cell;
    b = cell + vec2(1.0, 0.0);
    c = cell + vec2(0.0, 1.0);
    v_weights = vec3(1.0 - f.x - f.y, f.x, f.y);
  } else {
    a = cell + vec2(1.0, 1.0);
    b = cell + vec2(0.0, 1.0);
    c = cell + vec2(1.0, 0.0);
    v_weights = vec3(f.x + f.y - 1.0, 1.0 - f.x, 1.0 - f.y);
  }
  vec3 view = -seen;
  v_local_ab = vec4(local_uv(q, view, hemi_oct_direction(a / (n - 1.0) * 2.0 - 1.0), radius),
                    local_uv(q, view, hemi_oct_direction(b / (n - 1.0) * 2.0 - 1.0), radius));
  v_local_c = local_uv(q, view, hemi_oct_direction(c / (n - 1.0) * 2.0 - 1.0), radius);
  v_cell_ab = vec4(a, b);
  v_cell_c = c;
  v_normal_x = normal_matrix[0];
  v_normal_y = normal_matrix[1];
  v_normal_z = normal_matrix[2];
  v_fade = normal_0.w;
}
