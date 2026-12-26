#version 460 core

// Depth of field, the blur itself: a disc of samples round each pixel, each
// counted as far as its own blur reaches. What is behind something sharp
// does not spill over it; what is before it does. The alpha is how much of
// it comes from things before the focus.

in vec2 v_clip;
in vec2 v_texcoord;

#include "shaders/core/scene_depth.glsl"
#include "shaders/core/view_space.glsl"
#include "shaders/core/focus.glsl"

uniform sampler2D source;

out vec4 frag_color;

void main() {
  vec4 here = texture(source, v_texcoord);
  float reach = focus.blur.x * float(textureSize(source, 0).y);   // pixels
  vec2 texel = 1.0 / vec2(textureSize(source, 0));
  float mine = abs(here.a) * reach;
  vec3 sum = here.rgb;
  float count = 1.0;
  float before = here.a < 0.0 ? 1.0 : 0.0;
  float turn = pixel_noise(gl_FragCoord.xy) * 6.2831853;
  const int TAPS = 40;
  for (int i = 1; i <= TAPS; i++) {
    float r = sqrt(float(i) / float(TAPS)) * reach;
    float a = float(i) * 2.39996323 + turn;
    // Whole pixels: a mix of a sharp one and a blurred one is neither.
    vec4 s = textureLod(source, v_texcoord + vec2(cos(a), sin(a)) * r * texel, 0.0);
    float its = abs(s.a) * reach;
    if (s.a > here.a) its = min(its, mine * 2.0);
    float m = its < 0.5 && mine >= 0.5 ? 0.0 : smoothstep(r - 0.75, r + 0.75, its);
    sum += mix(sum / count, s.rgb, m);
    before += s.a < 0.0 ? m : 0.0;
    count += 1.0;
  }
  frag_color = vec4(sum / count, clamp(before / count * 2.5, 0.0, 1.0));
}
