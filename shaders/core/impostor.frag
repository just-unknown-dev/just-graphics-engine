#version 460 core

// Impostors (see impostor.vert): the three nearest pictures of the model
// blended — colour premultiplied by how much of the pixel it covers, so
// edges blend clean — cut out where it covers less than half, and lit as
// lighting.glsl lights every surface, by the normals the pictures hold.

in vec3 v_world;
in vec4 v_local_ab;
in vec2 v_local_c;
flat in vec4 v_cell_ab;
flat in vec2 v_cell_c;
flat in vec3 v_weights;
flat in vec3 v_normal_x;
flat in vec3 v_normal_y;
flat in vec3 v_normal_z;
flat in float v_fade;

#include "shaders/core/lighting.glsl"

uniform Impostor {
  vec4 params;   // x: pictures a side, y: the model's radius, z: half a texel (picture units)
  vec4 centre;
  vec4 tint;     // rgb: multiplies its colour (the LOD debug view's)
} impostor;

// Each picture's colour (rgb: square-rooted, premultiplied; a: coverage).
uniform sampler2D albedo_texture;
// Each picture's own-space normal (rgb: 0..1, premultiplied) and roughness
// (a, premultiplied).
uniform sampler2D facing_texture;

out vec4 frag_color;

// The atlas's coordinates of [local] in the picture at [cell], kept off
// its edge so no sample reaches a neighbour.
vec2 atlas(vec2 cell, vec2 local) {
  float e = impostor.params.z;
  return (cell + clamp(local, vec2(e), vec2(1.0 - e))) / impostor.params.x;
}

void main() {
  if (screen_door(v_fade)) discard;
  if (sliced_away()) discard;
  vec2 ua = atlas(v_cell_ab.xy, v_local_ab.xy);
  vec2 ub = atlas(v_cell_ab.zw, v_local_ab.zw);
  vec2 uc = atlas(v_cell_c, v_local_c);
  vec4 albedo = texture(albedo_texture, ua) * v_weights.x +
                texture(albedo_texture, ub) * v_weights.y +
                texture(albedo_texture, uc) * v_weights.z;
  if (albedo.a < 0.5) discard;
  vec4 facing = texture(facing_texture, ua) * v_weights.x +
                texture(facing_texture, ub) * v_weights.y +
                texture(facing_texture, uc) * v_weights.z;
  vec3 encoded = albedo.rgb / albedo.a;
  vec3 base = encoded * encoded * impostor.tint.rgb;
  vec3 own = facing.rgb / albedo.a * 2.0 - 1.0;
  vec3 n = normalize(mat3(v_normal_x, v_normal_y, v_normal_z) * own + vec3(1e-6));
  float roughness = clamp(facing.a / albedo.a, 0.089, 1.0);
  vec3 color;
  if (frame.options.z > 0.5) {
    vec3 v = normalize(frame.camera_position.xyz - v_world);
    color = base * (0.55 + 0.45 * abs(dot(n, v)));
  } else {
    // Shadows looked up a little toward the camera, off the card.
    vec3 off = normalize(frame.camera_position.xyz - v_world);
    color = shade(base, n, off, 0.0, roughness, 1.0);
  }
  frag_color = finish(color, surface_alpha());
}
