#version 460 core

// A splash: a few drops thrown up and out, and the ring they leave behind,
// seen from the side. Premultiplied, fogged as the scene is.

in vec2 v_shape;
in vec4 v_color;
in vec3 v_world;
flat in vec2 v_life;

#include "shaders/core/frame.glsl"
#include "shaders/core/fog.glsl"

out vec4 frag_color;

vec3 aces(vec3 x) {
  return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);
}

vec3 to_srgb(vec3 linear) {
  return mix(linear * 12.92, 1.055 * pow(linear, vec3(1.0 / 2.4)) - 0.055,
             step(vec3(0.0031308), linear));
}

void main() {
  float life = v_life.x;
  float shape = 0.0;
  for (int i = 0; i < 7; i++) {
    vec2 r = fract(vec2(0.7548777, 0.5698403) * (float(i) * 3.0 + v_life.y * 17.0) + 0.5);
    // Up and down again, the outer ones lower.
    float out_ = (float(i) - 3.0) / 3.0 * (0.6 + 0.4 * r.x);
    float high = (0.5 + 0.5 * r.y) * (1.0 - 0.45 * out_ * out_);
    vec2 at = vec2(out_ * (0.12 + 0.75 * life), 4.0 * high * life * (1.0 - life));
    // Drawn out along their way.
    vec2 way = normalize(vec2(out_ * 0.75, 4.0 * high * (1.0 - 2.0 * life)) + vec2(1e-4, 0.0));
    vec2 d = v_shape - at;
    d = vec2(dot(d, way) * 0.45, dot(d, vec2(-way.y, way.x)));
    float radius = mix(0.075, 0.03, life) * (0.6 + 0.8 * r.x);
    shape = max(shape, (1.0 - smoothstep(0.2, 1.0, length(d) / radius)) * (0.5 + 0.5 * r.y));
  }
  // The ring on the ground, low and wide.
  vec2 ring = vec2(v_shape.x, v_shape.y * 6.0) / (0.15 + 0.75 * life);
  shape = max(shape, 0.6 * (1.0 - smoothstep(0.0, 0.3, abs(length(ring) - 0.85))) * (1.0 - life));
  // At first its drops all lie on one another, a white blot.
  float alpha = clamp(v_color.a * shape * smoothstep(0.0, 0.22, life) * (1.0 - 0.6 * life), 0.0, 1.0);
  vec3 rgb = v_color.rgb;
  if (frame.fog.a > 0.0) {
    rgb = mix(rgb, frame.fog.rgb, fog_share(v_world));
  }
  if (frame.options.y > 0.5) rgb = to_srgb(aces(rgb * frame.options.x));
  frag_color = vec4(rgb * alpha, alpha);
}
