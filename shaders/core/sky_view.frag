#version 460 core

// The sky as the air makes it of the sun's and the moon's light, all round
// (sky_map.glsl), without their discs: a march through the atmosphere with
// the tables of AtmosphereTables (lib/src/assets/atmosphere.dart), whose
// radianceInto this follows step by step. Drawn again when the sun has
// moved. +Y is down; lengths are kilometres.

in vec2 v_clip;
in vec2 v_texcoord;

uniform SkyView {
  vec4 sun;          // xyz: toward it; w: the eye's height
  vec4 sun_light;    // rgb; w: haze
  vec4 moon;         // xyz: toward it; w: 1 when it lights the sky
  vec4 moon_light;   // rgb
} view;

uniform sampler2D through_texture;    // light that gets through, by direction and height
uniform sampler2D scattered_texture;  // light scattered more than once

out vec4 frag_color;

#include "shaders/core/sky_map.glsl"

const float GROUND = 6360.0;
const float TOP = 6460.0;
const float RIM = 1132.2543;  // sqrt(TOP^2 - GROUND^2)
const vec3 RAYLEIGH = vec3(5.802e-3, 13.558e-3, 33.1e-3);
const vec3 OZONE = vec3(0.650e-3, 1.881e-3, 0.085e-3);
const float MIE = 3.996e-3;
const float MIE_LOST = 4.40e-3;
const int STEPS = 24;

float to_top(float r, float mu) {
  return max(-r * mu + sqrt(max(r * r * (mu * mu - 1.0) + TOP * TOP, 0.0)), 0.0);
}

float to_ground(float r, float mu) {
  if (mu >= 0.0) return -1.0;
  float d = r * r * (mu * mu - 1.0) + GROUND * GROUND;
  return d < 0.0 ? -1.0 : max(-r * mu - sqrt(d), 0.0);
}

// Texel centres lie at 0 and 1.
vec3 read(sampler2D table, vec2 at) {
  vec2 size = vec2(textureSize(table, 0));
  return texture(table, (clamp(at, 0.0, 1.0) * (size - 1.0) + 0.5) / size).rgb;
}

vec3 through(float r, float mu) {
  float rho = sqrt(max(r * r - GROUND * GROUND, 0.0));
  float near = TOP - r;
  float far = rho + RIM;
  return read(through_texture, vec2((to_top(r, mu) - near) / max(far - near, 1e-6), rho / RIM));
}

float dust_phase(float facing) {
  const float g = 0.8;
  const float k = 3.0 / (8.0 * SKY_PI) * (1.0 - g * g) / (2.0 + g * g);
  return k * (1.0 + facing * facing) / pow(1.0 + g * g - 2.0 * g * facing, 1.5);
}

// What light toward [light] gives at a point: once scattered by [once].
vec3 lit(float r, float at, float t, float mu, float facing, float light_mu, vec3 air, float dust,
         vec3 color) {
  float there = (r * light_mu + t * facing) / at;
  vec3 once = to_ground(at, there) < 0.0
      ? through(at, there) * (air * (3.0 / (16.0 * SKY_PI) * (1.0 + facing * facing)) +
                              dust * dust_phase(facing))
      : vec3(0.0);
  vec3 more = read(scattered_texture, vec2(there * 0.5 + 0.5, (at - GROUND) / (TOP - GROUND)));
  return (once + more * (air + dust)) * color;
}

void main() {
  vec3 dir = sky_direction(v_texcoord);
  float r = GROUND + max(view.sun.w, 0.001);
  float mu = -dir.y;
  float hit = to_ground(r, mu);
  float way = hit >= 0.0 ? hit : to_top(r, mu);
  float sun_facing = dot(dir, view.sun.xyz);
  float moon_facing = dot(dir, view.moon.xyz);
  vec3 sum = vec3(0.0);
  vec3 left = vec3(1.0);
  float before = 0.0;
  for (int i = 0; i < STEPS; i++) {
    float s = float(i + 1) / float(STEPS);
    float end = way * s * s;
    float t = (before + end) * 0.5;
    float dt = end - before;
    before = end;
    float at = sqrt(r * r + t * t + 2.0 * r * mu * t);
    float height = max(at - GROUND, 0.0);
    vec3 air = RAYLEIGH * exp(-height / 8.0);
    float thick = exp(-height / 1.2) * view.sun_light.w;
    float dust = MIE * thick;
    vec3 lost = air + (MIE + MIE_LOST) * thick + OZONE * max(1.0 - abs(height - 25.0) / 15.0, 0.0);
    vec3 gone = exp(-lost * dt);
    vec3 share = (1.0 - gone) / max(lost, vec3(1e-9)) * left;
    vec3 light = lit(r, at, t, mu, sun_facing, -view.sun.y, air, dust, view.sun_light.rgb);
    if (view.moon.w > 0.5) {
      light += lit(r, at, t, mu, moon_facing, -view.moon.y, air, dust, view.moon_light.rgb);
    }
    sum += light * share;
    left *= gone;
  }
  frag_color = vec4(sum, 1.0);
}
