#version 460 core

// Where raindrops hit: little crowns of water thrown up from whatever lies
// highest at a spot (cover_texture): the ground, a roof, a car. Each
// instance is one splash after another, every one at a spot of its own;
// nothing is kept or moved on the CPU.

in vec2 position;  // across -1..1, up 0..1
in vec4 seed;

#include "shaders/core/frame.glsl"

uniform Splash {
  vec4 box;      // x: metres across the square they fall in, y: how high one goes, metres,
                 // z: how many come a second in one place, w: how far off they are seen, metres
  vec4 moved;    // xy: where the camera is, in boxes
  vec4 color;    // rgb: their light; a: how much of it is seen
} splash;

uniform sampler2D cover_texture;

out vec2 v_shape;
out vec4 v_color;
out vec3 v_world;
flat out vec2 v_life;  // x: how far along it is, 0..1; y: which one it is

// The height of what lies at [uv] of the cover map; w: 1 where that is one
// surface, not the edge of something.
vec2 ground_at(vec2 uv) {
  ivec2 size = textureSize(cover_texture, 0);
  vec2 at = uv * vec2(size) - 0.5;
  ivec2 first = ivec2(floor(at));
  vec2 f = at - floor(at);
  float a = texelFetch(cover_texture, first, 0).r;
  float b = texelFetch(cover_texture, first + ivec2(1, 0), 0).r;
  float c = texelFetch(cover_texture, first + ivec2(0, 1), 0).r;
  float d = texelFetch(cover_texture, first + ivec2(1, 1), 0).r;
  float low = max(max(a, b), max(c, d));
  float high = min(min(a, b), min(c, d));
  float one = low < 0.999 && (low - high) * COVER_DEEP < 0.2 ? 1.0 : 0.0;
  return vec2(mix(mix(a, b, f.x), mix(c, d, f.x), f.y) * COVER_DEEP + frame.cover_map.w, one);
}

void main() {
  float beat = frame.wind.y * splash.box.z * (0.8 + 0.4 * seed.w) + seed.z * 61.0;
  float turn = floor(beat);
  // Every splash of an instance somewhere else; still in the world while it
  // lasts, however the camera moves.
  vec2 spot = fract(seed.xy + fract(turn * vec2(0.7548777, 0.5698403)) - splash.moved.xy) - 0.5;
  vec3 world = frame.camera_position.xyz;
  world.xz += spot * splash.box.x;
  vec2 uv = (world.xz - frame.cover_map.xy) * frame.cover_map.z;
  vec2 ground = vec2(0.0);
  if (all(greaterThan(uv, vec2(0.01))) && all(lessThan(uv, vec2(0.99)))) ground = ground_at(uv);
  world.y = ground.x;
  vec3 toward = world - frame.camera_position.xyz;
  float away = max(length(toward), 1e-3);
  toward /= away;
  float seen = ground.y * (1.0 - smoothstep(0.6, 1.0, away / splash.box.w)) * smoothstep(0.3, 0.8, away);
  float size = splash.box.y * (0.55 + 0.9 * seed.w * seed.w);
  vec3 side = normalize(cross(toward, vec3(0.0, 1.0, 0.0)) + vec3(1e-4, 0.0, 0.0));
  // Upright (up is -Y), but turned to an eye that looks down on it.
  vec3 over = normalize(mix(vec3(0.0, -1.0, 0.0), cross(toward, side), toward.y * toward.y));
  if (over.y > 0.0) over = -over;
  world += side * (position.x * size) + over * ((position.y * 1.15 - 0.15) * size);
  gl_Position = seen > 0.0 ? frame.view_projection * vec4(world, 1.0) : vec4(0.0, 0.0, -2.0, 1.0);
  v_shape = vec2(position.x, position.y * 1.15 - 0.15);
  v_color = vec4(splash.color.rgb, splash.color.a * seen);
  v_world = world;
  v_life = vec2(beat - turn, seed.w + turn * 0.618034);
}
