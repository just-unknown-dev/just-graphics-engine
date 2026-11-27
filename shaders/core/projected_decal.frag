#version 460 core

// Projected decals: where the box covers the screen, the scene's depth
// gives the point drawn there; one inside the box takes the decal's colour
// multiplied in (blended dst * src), as far as its alpha, the surface's
// facing and the box's depth allow.

in vec4 v_clip;
in vec4 v_inv_0;
in vec4 v_inv_1;
in vec4 v_inv_2;
in vec4 v_uv_rect;
in vec4 v_tint;
in vec4 v_facing;
in vec4 v_angles;

uniform ProjectedDecals {
  mat4 view_projection;          // already flipped for the GPU's clip space
  mat4 inverse_view_projection;  // the same, turned back
  vec4 options;                  // x: 1 = the texture holds sRGB the GPU samples undecoded
} decals;

#include "shaders/core/srgb.glsl"

uniform sampler2D decal_texture;
uniform sampler2D scene_depth;   // the clip z of what is drawn (r), 1e30 where nothing is

out vec4 frag_color;

void main() {
  vec2 ndc = v_clip.xy / v_clip.w;
  vec2 at = vec2(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5);
  float z = texture(scene_depth, at).r;
  if (z > 1e29) discard;
  // The ray through this pixel, and the point on it whose clip z is what
  // the scene drew there (clip z is linear along a ray).
  vec4 p0 = decals.inverse_view_projection * vec4(ndc, 0.0, 1.0);
  vec4 p1 = decals.inverse_view_projection * vec4(ndc, 0.5, 1.0);
  vec3 a = p0.xyz / p0.w;
  vec3 dir = p1.xyz / p1.w - a;
  mat4 m = decals.view_projection;
  vec4 row = vec4(m[0][2], m[1][2], m[2][2], m[3][2]);
  float s = (z - dot(row, vec4(a, 1.0))) / dot(row.xyz, dir);
  vec3 world = a + dir * s;
  // Into the box (-0.5..0.5 each way).
  vec4 w = vec4(world, 1.0);
  vec3 local = vec3(dot(v_inv_0, w), dot(v_inv_1, w), dot(v_inv_2, w));
  if (any(greaterThan(abs(local), vec3(0.5)))) discard;
  // The surface's facing, from how the point moves across the pixel,
  // turned back along the ray.
  vec3 n = cross(dFdx(world), dFdy(world));
  float l = length(n);
  n = l > 1e-12 ? n / l : -normalize(dir);
  if (dot(n, dir) > 0.0) n = -n;
  float facing = smoothstep(v_angles.y, v_angles.x, dot(n, v_facing.xyz));
  float depth_fade = 1.0 - smoothstep(v_facing.w, 1.0, abs(local.z) * 2.0);
  vec2 uv = mix(v_uv_rect.xy, v_uv_rect.zw, vec2(local.x + 0.5, 0.5 - local.y));
  vec4 decal = texture(decal_texture, uv);
  if (decals.options.x > 0.5) decal.rgb = srgb_to_linear(decal.rgb);
  float alpha = decal.a * v_tint.a * facing * depth_fade;
  frag_color = vec4(mix(vec3(1.0), decal.rgb * v_tint.rgb, alpha), 1.0);
}
