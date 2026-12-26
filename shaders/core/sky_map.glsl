// Where a direction lies in the sky's picture (sky_view.frag's): all round
// across, from straight down to straight up down it, its rows closest at
// the horizon, where the sky changes most.

#ifndef SKY_MAP_GLSL_
#define SKY_MAP_GLSL_

const float SKY_PI = 3.14159265359;

vec2 sky_map(vec3 dir) {
  float across = atan(dir.z, dir.x) / (2.0 * SKY_PI) + 0.5;
  float height = asin(clamp(-dir.y, -1.0, 1.0)) / (0.5 * SKY_PI);
  return vec2(across, 0.5 - 0.5 * sign(height) * sqrt(abs(height)));
}

vec3 sky_direction(vec2 at) {
  float turn = (at.x - 0.5) * 2.0 * SKY_PI;
  float s = 1.0 - 2.0 * at.y;
  float height = s * abs(s) * 0.5 * SKY_PI;
  return vec3(cos(height) * cos(turn), -sin(height), cos(height) * sin(turn));
}

#endif
