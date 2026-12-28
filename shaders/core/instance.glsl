// What an instance says of its look beside its material, in the two numbers
// its normal matrix leaves free: normal_1.w its tint, normal_2.w 1 for
// texture coordinates in metres. Included by the lit vertex shaders.

#include "shaders/core/srgb.glsl"

// The colour (linear) an instance multiplies its material's by, from 0 for
// none or 1 + an sRGB colour's 24 bits.
vec3 instance_tint(float code) {
  if (code < 0.5) return vec3(1.0);
  float rgb = code - 1.0;
  float r = floor(rgb / 65536.0);
  float gb = rgb - r * 65536.0;
  float g = floor(gb / 256.0);
  return srgb_to_linear(vec3(r, g, gb - g * 256.0) / 255.0);
}

// The texture coordinates of the point p, facing n along one axis (a box's
// or a plane's, in its own space): the mesh's own, or a metre each metre of
// the world, as MeshBuilder.planar lays them.
vec2 instance_uv(float metres, vec2 own, vec3 p, vec3 n, mat4 model) {
  if (metres < 0.5) return own;
  p *= vec3(length(model[0].xyz), length(model[1].xyz), length(model[2].xyz));
  if (abs(n.y) >= 0.9) return n.y < 0.0 ? vec2(p.x, -p.z) : vec2(-p.x, -p.z);
  return vec2(p.z * n.x - p.x * n.z, p.y);
}

// Where what lies on an instance is kept: its place (xyz), and its turn
// about the upright (w), told by the axis of its own that lies most level,
// so a wheel that spins does not turn it.
vec4 instance_place(mat4 model) {
  vec3 x = model[0].xyz / max(length(model[0].xyz), 1e-6);
  vec3 z = model[2].xyz / max(length(model[2].xyz), 1e-6);
  vec2 way = x.xz;
  if (abs(z.y) < 0.5) {
    // The same way, whichever axis tells it.
    vec2 other = vec2(z.z, -z.x);
    if (dot(way, other) < 0.0) way = -way;
    if (abs(z.y) < abs(x.y) - 0.2) way = other;
  }
  return vec4(model[3].xyz, atan(way.y, way.x + 1e-6));
}
