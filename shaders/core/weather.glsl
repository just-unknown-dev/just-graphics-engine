// What the weather does to a surface: clouds' shadows over the land, and
// rain that darkens it, makes it shine and stands on it in puddles.
// Included by lighting.glsl, after frame.glsl.

#ifndef WEATHER_GLSL_
#define WEATHER_GLSL_

// WorldNoiseData.sky: r clouds, a where water gathers.
uniform sampler2D sky_noise;
// How high the highest thing at each spot round the camera is, seen from
// straight above (frame.cover_map): what is under it stays dry.
uniform sampler2D cover_texture;

#include "shaders/core/clouds.glsl"
#include "shaders/core/surface_rain.glsl"

// The share of the sun's light the clouds let through to [world].
float cloud_light(vec3 world) {
  if (frame.cloud_shadow.z <= 0.0) return 1.0;
  vec3 l = -normalize(frame.sun_direction.xyz);
  // Up is -Y; a low sun's clouds would lie too far off to matter.
  float way = (frame.cloud_shadow.x + world.y) / max(-l.y, 0.12);
  return 1.0 - frame.cloud_shadow.z *
                   cloud_at(world.xz + l.xz * way, frame.clouds, frame.cloud_shadow.y + 0.1, 2.0);
}

// 1 where nothing is above a surface at [world] that faces [off], 0 under
// a roof.
float under_sky(vec3 world, vec3 off) {
  if (frame.wet.w < 0.5) return 1.0;
  // A wall is as wet as the ground before it: rain slants in under a ledge.
  vec2 uv = (world.xz + off.xz * 1.3 - frame.cover_map.xy) * frame.cover_map.z;
  if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) return 1.0;
  vec2 size = vec2(textureSize(cover_texture, 0));
  vec2 at = uv * size - 0.5;
  vec2 first = floor(at);
  vec2 f = at - first;
  // The map is coarse, so what lies level may be a little under its own top;
  // before a wall a ledge is a ledge however low.
  float slack = mix(0.5, 0.05, min(length(off.xz), 1.0));
  float sum = 0.0;
  for (int i = 0; i < 4; i++) {
    ivec2 o = ivec2(i & 1, i >> 1);
    float top = texelFetch(cover_texture, clamp(ivec2(first) + o, ivec2(0), ivec2(size) - 1), 0).r *
                    COVER_DEEP + frame.cover_map.w;
    sum += (world.y - top < slack ? 1.0 : 0.0) *
           (o.x == 0 ? 1.0 - f.x : f.x) * (o.y == 0 ? 1.0 - f.y : f.y);
  }
  return sum;
}

// Wets a surface: water in what is rough darkens it, a film on it shines,
// and level ground holds puddles, still as a mirror but for the rain.
// Close by, the drops themselves show (surface_rain.glsl).
void wetten(inout vec3 base, inout vec3 n, inout float roughness, vec3 off, float metallic) {
  if (frame.wet.x <= 0.0) return;
  float pixel = sqrt(length(dFdx(v_world)) * length(dFdy(v_world)));
  float open = under_sky(v_world, off);
  float up = clamp(-off.y, 0.0, 1.0);
  float wet = frame.wet.x * open;
  float level = smoothstep(0.94, 0.995, up);
  // Read at the level its distance asks for.
  float away = distance(v_world, frame.camera_position.xyz);
  float deep = textureLod(sky_noise, v_world.xz * 0.03125 + 0.31, clamp(log2(away * 0.02), 0.0, 6.0)).a;
  float edge = 1.0 - frame.wet.y;
  float pool = level * open * smoothstep(edge, edge + 0.08, deep) * step(1e-3, frame.wet.y);
  float dry = roughness;
  base *= mix(1.0, 0.5, wet * roughness * (1.0 - metallic) * (0.45 + 0.55 * up));
  roughness = mix(roughness, max(roughness * 0.45, 0.12), wet * (0.35 + 0.65 * up));
  roughness = mix(roughness, 0.089, pool);
  n = normalize(mix(n, off, pool * 0.97));
  float near = 1.0 - smoothstep(0.7, 1.0, away / max(frame.rain_shape.y, 1e-3));
  if (wet * near > 0.01) rain_on(base, n, roughness, off, metallic, dry, wet * near, pool * near, pixel);
}

#endif
