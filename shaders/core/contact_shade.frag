#version 460 core

// How much of the light from all round reaches each surface (ground-truth
// ambient occlusion, Jimenez 2016): the horizon looked for along two lines
// through each pixel, both ways, in the depth the scene's picture carries.
// At half its size, each pixel's lines turned a little further round than
// its neighbours'; contact_blur.frag evens a 4x4 block of them out.

in vec2 v_clip;
in vec2 v_texcoord;

#include "shaders/core/scene_depth.glsl"
#include "shaders/core/view_space.glsl"

uniform ContactShade {
  vec4 lens;         // view_space.glsl
  vec4 lens_offset;
  vec4 size;         // xy: the scene picture's, in pixels
  vec4 options;      // x: how far a surface shades another, metres; y: the depth it fades out by
} contact;

uniform sampler2D scene;

out vec4 frag_color;

const float HALF_PI = 1.57079632679;

// The point the scene drew in pixel [at]: its middle, as far away as it is.
vec3 point_in(ivec2 at) {
  at = clamp(at, ivec2(0), ivec2(contact.size.xy) - 1);
  float depth = coded_depth(texelFetch(scene, at, 0).a);
  return view_point((vec2(at) + 0.5) / contact.size.xy, depth, contact.lens, contact.lens_offset);
}

// How open the surface at [p], in pixel [at], is.
float open_at(ivec2 at, vec3 p) {
  float depth = p.z;
  float radius = contact.options.x, reach = contact.options.y;
  // The surface's facing, from the neighbour nearest in depth each way.
  vec3 right = point_in(at + ivec2(1, 0)) - p;
  vec3 left = p - point_in(at - ivec2(1, 0));
  vec3 below = point_in(at + ivec2(0, 1)) - p;
  vec3 above = p - point_in(at - ivec2(0, 1));
  vec3 dx = abs(right.z) < abs(left.z) ? right : left;
  vec3 dy = abs(below.z) < abs(above.z) ? below : above;
  vec3 n = normalize(cross(dy, dx));
  bool ortho = contact.lens_offset.z == 0.0;
  vec3 v = ortho ? vec3(0.0, 0.0, -1.0) : -normalize(p);
  if (dot(n, v) < 0.0) n = -n;
  // Off the surface a little: depth is known in steps.
  p += v * depth * 0.0008;

  float w = contact.lens_offset.z * depth + contact.lens_offset.w;
  // Its reach on screen, in pixels.
  vec2 span = min(abs(contact.lens.xy) * radius / w * 0.5, vec2(0.2)) * contact.size.xy;
  // Smaller than a pixel or two: nothing to find.
  if (span.y < 2.0) return 1.0;
  // Sixteen turns and four starts, each once in any 4x4 pixels, which the
  // blur then takes together.
  ivec2 cell = ivec2(gl_FragCoord.xy);
  float noise = float((((cell.x + cell.y) & 3) << 2) + (cell.x & 3)) / 16.0 + 1.0 / 32.0;
  float step_noise = float((cell.y - cell.x) & 3) / 4.0 + 0.125;
  float open = 0.0;
  const int SLICES = 2;
  const int STEPS = 4;
  for (int slice = 0; slice < SLICES; slice++) {
    float turn = (float(slice) + noise) * (3.14159265 / float(SLICES));
    vec2 way = vec2(cos(turn), sin(turn));
    vec3 along = vec3(way, 0.0);
    vec3 across = along - v * dot(along, v);
    vec3 axis = normalize(cross(along, v));
    vec3 flat_n = n - axis * dot(n, axis);
    float length_n = max(length(flat_n), 1e-4);
    float facing = clamp(dot(flat_n, v) / length_n, 0.0, 1.0);
    float tilt = (dot(across, flat_n) < 0.0 ? -1.0 : 1.0) * acos(facing);
    float arc = 0.0;
    for (int side = 0; side < 2; side++) {
      float sign_of = side == 0 ? -1.0 : 1.0;
      // The lowest a horizon can be: the surface's own plane.
      float floor_cos = cos(clamp(tilt + sign_of * HALF_PI, -3.1415926, 3.1415926));
      float horizon = floor_cos;
      for (int i = 0; i < STEPS; i++) {
        float t = (float(i) + step_noise) / float(STEPS);
        ivec2 there = at + ivec2(round(way * sign_of * (t * t * span + 1.5)));
        if (any(lessThan(there, ivec2(0))) || any(greaterThanEqual(there, ivec2(contact.size.xy)))) break;
        vec3 q = point_in(there);
        if (q.z < DEPTH_HELD) continue;
        vec3 d = q - p;
        float l = length(d);
        // Fading out over the last part of the reach.
        float near = clamp(2.5 - 2.5 * l / radius, 0.0, 1.0);
        float c = mix(floor_cos, dot(d, v) / max(l, 1e-5), near);
        // A thin thing hides less than a wall: what rises again after a
        // peak lowers the horizon a little.
        horizon = c > horizon ? c : mix(horizon, c, 0.06 * near);
      }
      float h = sign_of * acos(clamp(horizon, -1.0, 1.0));
      h = tilt + clamp(h - tilt, -HALF_PI, HALF_PI);
      arc += (facing + 2.0 * h * sin(tilt) - cos(2.0 * h - tilt)) * 0.25;
    }
    open += length_n * arc;
  }
  // Above 1 for some lines and below for others: only their average (the
  // blur after) is how open it is.
  open = max(open / float(SLICES), 0.0);
  open = mix(open, 1.0, smoothstep(reach * 0.7, reach, depth));
  return open;
}

void main() {
  // The first of the 2x2 pixels this one stands for.
  ivec2 at = ivec2(v_texcoord * contact.size.xy - 0.75);
  vec3 p = point_in(at);
  float reach = contact.options.y;
  // No return in main: Direct3D's compiler can crash on one.
  bool shaded = p.z >= DEPTH_HELD && p.z < reach;
  frag_color = vec4(shaded ? open_at(at, p) : 1.0, p.z, 0.0, 1.0);
}
