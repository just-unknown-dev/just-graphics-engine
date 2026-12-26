#version 460 core

// Water, raised by its waves (Gerstner's: each point goes round in a
// circle, so crests are sharp and troughs wide). A sea without end is a
// round sheet about the camera, its rings wider apart the further out; a
// lake is a grid over its rectangle, closest by the camera.

in vec2 position;  // in a circle of 1, or a square of -1..1

#include "shaders/core/frame.glsl"
#include "shaders/core/water.glsl"

out vec3 v_world;
out vec2 v_flat;   // where the point lies when the water is still

void main() {
  vec2 c = vec2(water.shape.x, water.shape.y);
  vec2 eye = frame.camera_position.xz;
  vec2 at = eye + position * water.place.w;
  if (water.shape.z > 0.0) {
    vec2 d = eye - water.place.xz;
    vec2 own = clamp(vec2(d.x * c.x + d.y * c.y, -d.x * c.y + d.y * c.x), -water.shape.zw, water.shape.zw);
    vec2 way = sign(position);
    own += way * pow(abs(position), vec2(2.5)) * (water.shape.zw - way * own);
    at = water.place.xz + vec2(own.x * c.x - own.y * c.y, own.x * c.y + own.y * c.x);
  }
  vec3 world = vec3(at.x, water.place.y, at.y);
  float away = distance(at, eye);
  int count = int(water.ripples.w);
  for (int i = 0; i < MAX_WAVES; i++) {
    if (i >= count) break;
    vec4 w = water.waves[i];
    float share = wave_share(i, away);
    float a = dot(w.xy, at) * w.z - water.motion[i].x;
    world.y -= w.w * share * sin(a);
    world.xz += w.xy * (water.motion[i].y * share * cos(a));
  }
  v_world = world;
  v_flat = at;
  gl_Position = frame.view_projection * vec4(world, 1.0);
  // To the horizon, whatever the camera's far plane (depth 0).
  gl_Position.z = max(gl_Position.z, 1e-7 * gl_Position.w);
}
