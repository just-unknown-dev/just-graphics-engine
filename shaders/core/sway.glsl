// The wind in what grows: a point of something rooted at [root] leaning
// with it, further the higher it is, gusts passing over with the wind.
// [sway] is how many metres a metre of it leans in a strong wind (0:
// nothing moves). [wind]: xz its direction times its strength, y seconds,
// w how gusty. Every shader that places an instance's vertices asks here,
// so shadows and depth follow.

#ifndef SWAY_GLSL_
#define SWAY_GLSL_

vec3 swayed(vec3 world, vec3 root, float sway, vec4 wind) {
  float strength = length(wind.xz);
  if (sway <= 0.0 || strength <= 1e-4) return world;
  float h = max(root.y - world.y, 0.0);  // up is -Y
  // Stiff at the foot.
  float reach = sway * h * h / (h + 0.25);
  float t = wind.y;
  vec2 way = wind.xz / strength;
  float along = dot(world.xz, way);
  float own = fract(dot(root.xz, vec2(0.1731, 0.2917))) * 6.2832;
  float gust = 1.0 - wind.w + wind.w * (0.5 + 0.5 * sin(t * 0.9 - along * 0.12 + sin(t * 0.23) * 2.0));
  float swing = 0.75 + 0.25 * sin(t * (1.6 + 0.4 * sin(own)) + own);
  vec2 push = wind.xz * (reach * gust * swing);
  // Leaves tremble by themselves.
  float tremble = reach * strength * 0.12;
  push += tremble * vec2(sin(t * 7.1 + dot(world, vec3(2.3, 1.7, 1.1))),
                         sin(t * 6.3 + dot(world, vec3(1.3, 2.9, 2.1))));
  world.xz += push;
  // As long as it was, so its top comes down.
  world.y += dot(push, push) / (2.0 * max(h, 0.25));
  return world;
}

#endif
