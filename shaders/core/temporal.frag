#version 460 core

// Temporal anti-aliasing and upscaling: each frame the scene is drawn a
// part of a pixel further on, and laid over what the frames before made of
// it, looked up where what is seen was then. What does not fit the colours
// round the pixel now (something came into view, a light went out) is
// pulled to them. The result may be larger than the scene was drawn.
// The alpha goes on carrying the depth.

in vec2 v_clip;
in vec2 v_texcoord;

#include "shaders/core/motion.glsl"

uniform Temporal {
  vec4 size;      // xy: the scene's, zw: this picture's, in pixels
  vec4 options;   // x: the new frame's share, y: 1 = there is a history, z: exposure to weigh colours by
  vec4 jitter;    // xy: how far the scene was moved, of its width and height
} temporal;

uniform sampler2D scene;
uniform sampler2D history;

out vec4 frag_color;

// Bright things weigh less, so one glint does not flicker for many frames.
vec3 squeeze(vec3 c) {
  c = max(c * temporal.options.z, vec3(0.0));
  return c / (1.0 + max(c.r, max(c.g, c.b)));
}

vec3 stretch(vec3 c) {
  c = clamp(c, vec3(0.0), vec3(0.9995));
  return c / ((1.0 - max(c.r, max(c.g, c.b))) * temporal.options.z);
}

vec3 to_ycocg(vec3 c) {
  return vec3(0.25 * c.r + 0.5 * c.g + 0.25 * c.b, 0.5 * c.r - 0.5 * c.b,
              -0.25 * c.r + 0.5 * c.g - 0.25 * c.b);
}

vec3 from_ycocg(vec3 c) {
  float t = c.x - c.z;
  return vec3(t + c.y, c.x + c.z, t - c.y);
}

// The history at uv, kept sharp: Catmull-Rom over 4x4 pixels in 5 reads.
vec3 history_at(vec2 uv) {
  vec2 size = temporal.size.zw;
  vec2 at = uv * size;
  vec2 middle = floor(at - 0.5) + 0.5;
  vec2 f = at - middle;
  vec2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
  vec2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
  vec2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
  vec2 w3 = f * f * (-0.5 + 0.5 * f);
  vec2 w12 = w1 + w2;
  vec2 p0 = (middle - 1.0) / size;
  vec2 p3 = (middle + 2.0) / size;
  vec2 p12 = (middle + w2 / w12) / size;
  float a = w12.x * w0.y, b = w0.x * w12.y, c = w12.x * w12.y, d = w3.x * w12.y, e = w12.x * w3.y;
  vec3 sum = textureLod(history, vec2(p12.x, p0.y), 0.0).rgb * a + textureLod(history, vec2(p0.x, p12.y), 0.0).rgb * b +
             textureLod(history, p12, 0.0).rgb * c + textureLod(history, vec2(p3.x, p12.y), 0.0).rgb * d +
             textureLod(history, vec2(p12.x, p3.y), 0.0).rgb * e;
  return max(sum / (a + b + c + d + e), vec3(0.0));
}

// [now], the colour of this frame, with what was drawn at [before] of the last.
vec3 with_history(vec2 before, vec3 now, vec3 mean, vec3 deviation, float closest, float spread) {
  vec3 was = to_ycocg(squeeze(history_at(before)));
  float speed = length((before - v_texcoord) * temporal.size.zw);
  // Clipped toward the middle of the colours round the pixel: tighter the
  // faster it moves.
  vec3 reach = deviation * mix(1.6, 1.0, clamp(speed * 0.25, 0.0, 1.0)) + 1e-4;
  vec3 off = was - mean;
  vec3 over = abs(off) / reach;
  float most = max(over.x, max(over.y, over.z));
  if (most > 1.0) was = mean + off / most;
  float share = temporal.options.x * mix(1.0, 1.8, clamp(speed * 0.05, 0.0, 1.0));
  // A sample far from the pixel's middle says little about it.
  share = clamp(share * mix(0.35, 1.0, closest) * (spread > 1.01 ? closest + 0.25 : 1.0), 0.02, 1.0);
  return mix(was, now, share);
}

void main() {
  vec2 size = temporal.size.xy;
  vec2 at = (v_texcoord + temporal.jitter.xy) * size;
  vec2 spread = temporal.size.zw / size;
  ivec2 middle = ivec2(floor(at));
  ivec2 last = ivec2(size) - 1;
  vec3 sum = vec3(0.0), mean = vec3(0.0), square = vec3(0.0);
  float weights = 0.0, closest = 0.0, nearest = 1e9, code = 0.0;
  ivec2 nearest_at = middle;
  for (int y = -1; y <= 1; y++) {
    for (int x = -1; x <= 1; x++) {
      ivec2 p = clamp(middle + ivec2(x, y), ivec2(0), last);
      vec4 s = texelFetch(scene, p, 0);
      vec3 c = to_ycocg(squeeze(s.rgb));
      vec2 d = (vec2(p) + 0.5 - at) * spread;
      float w = exp(-2.29 * dot(d, d));
      sum += c * w;
      weights += w;
      closest = max(closest, w);
      mean += c;
      square += c * c;
      float depth = coded_depth(s.a);
      if (depth < nearest) {
        nearest = depth;
        nearest_at = p;
        code = s.a;
      }
    }
  }
  vec3 now = sum / max(weights, 1e-5);
  mean /= 9.0;
  vec3 deviation = sqrt(max(square / 9.0 - mean * mean, vec3(0.0)));

  // The nearest thing round the pixel says how it moved, so an edge moves
  // with what is in front.
  vec2 before = uv_before(v_texcoord, nearest, nearest_at);
  bool known = temporal.options.y > 0.5 && all(greaterThanEqual(before, vec2(0.0))) &&
               all(lessThanEqual(before, vec2(1.0)));
  // No return in main: Direct3D's compiler can crash on one.
  vec3 mixed = known ? with_history(before, now, mean, deviation, closest, spread.x) : now;
  frag_color = vec4(stretch(from_ycocg(mixed)), code);
}
