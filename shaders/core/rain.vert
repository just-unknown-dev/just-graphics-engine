#version 460 core

// Rain and snow: a box of drops round the camera, each an instance with a
// place of its own (seed) that falls and comes back in at the top. Nothing
// is kept or moved on the CPU. Drops under something (cover_texture, the
// highest thing at each spot) are not drawn.

in vec2 position;  // across -1..1, along 0..1
in vec4 seed;

#include "shaders/core/frame.glsl"

uniform Rain {
  vec4 box;      // xyz: its size, metres; w: half a drop's width
  vec4 moved;    // xyz: how far they have fallen, in boxes
  vec4 way;      // xyz: a drop's streak, metres; w: 1 for snow
  vec4 color;    // rgb: its light; a: how much of it is seen
} rain;

uniform sampler2D cover_texture;

// Nearer than this, metres, a streak is drawn no bigger than one this far
// off, and fainter: at its own size, one right before the eye is a long
// white line.
const float NEAR = 6.0;

out vec2 v_shape;
out vec4 v_color;
out vec3 v_world;

void main() {
  vec3 local = (fract(seed.xyz + rain.moved.xyz) - 0.5) * rain.box.xyz;
  float snow = rain.way.w;
  if (snow > 0.5) {
    // Flakes swing as they come down.
    float t = frame.wind.y;
    local.xz += 0.35 * vec2(sin(t * (0.7 + seed.w) + seed.w * 40.0), cos(t * (0.9 + seed.w) + seed.w * 23.0));
  }
  vec3 world = frame.camera_position.xyz + local;
  float away = length(local);
  vec3 toward = local / max(away, 1e-3);
  // How big a streak is drawn, of its own size.
  float size = min(away / NEAR, 1.0);
  // Fading in from the box's edge, and out right before the eye.
  vec3 edge = abs(local) / (0.5 * rain.box.xyz);
  float seen = (1.0 - smoothstep(0.75, 1.0, max(edge.x, max(edge.y, edge.z)))) *
               (snow > 0.5 ? smoothstep(0.4, 1.5, away) : smoothstep(0.1, 1.0, size));
  if (frame.wet.w > 0.5) {
    vec2 uv = (world.xz - frame.cover_map.xy) * frame.cover_map.z;
    if (all(greaterThan(uv, vec2(0.0))) && all(lessThan(uv, vec2(1.0)))) {
      float top = texelFetch(cover_texture, ivec2(uv * vec2(textureSize(cover_texture, 0))), 0).r *
                      COVER_DEEP + frame.cover_map.w;
      if (world.y > top + 0.1) seen = 0.0;
    }
  }
  vec3 along = rain.way.xyz;
  vec3 side;
  // At least a pixel wide (there are about 0.0009 metres a metre away in
  // one), fainter for it.
  float width = rain.box.w * (0.7 + 0.6 * seed.w);
  float least = away * 0.0009;
  if (snow < 0.5) width *= size;
  float drawn = max(width, least);
  if (snow > 0.5) {
    side = normalize(cross(toward, vec3(0.0, 1.0, 0.0)) + vec3(1e-4, 0.0, 0.0));
    vec3 over = cross(side, toward);
    world += (side * position.x + over * (position.y * 2.0 - 1.0)) * drawn;
  } else {
    side = normalize(cross(toward, normalize(along)) + vec3(1e-4, 0.0, 0.0));
    world += side * (position.x * drawn) - along * (position.y * (0.6 + 0.8 * seed.w) * size);
  }
  gl_Position = seen > 0.0 ? frame.view_projection * vec4(world, 1.0) : vec4(0.0, 0.0, -2.0, 1.0);
  v_shape = position;
  v_color = vec4(rain.color.rgb, rain.color.a * seen * min(1.0, width / least));
  v_world = world;
}
