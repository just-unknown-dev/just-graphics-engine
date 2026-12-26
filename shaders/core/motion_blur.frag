#version 460 core

// Motion blur: the picture smeared along the way each pixel moved while a
// shutter was open.

in vec2 v_clip;
in vec2 v_texcoord;

#include "shaders/core/motion.glsl"

uniform MotionBlur {
  vec4 options;   // x: the share of the frame's movement, y: the longest smear (of the height),
                  // z: width / height
  vec4 size;      // xy: the velocity texture's
} blur;

uniform sampler2D source;

out vec4 frag_color;

// [here], smeared along [way].
vec4 smeared(vec4 here, vec2 way) {
  float noise = pixel_noise(gl_FragCoord.xy) - 0.5;
  vec3 sum = here.rgb;
  float weight = 1.0;
  const int TAPS = 9;
  for (int i = 0; i < TAPS; i++) {
    float t = (float(i) + 0.5 + noise) / float(TAPS) - 0.5;
    vec4 s = textureLod(source, v_texcoord + way * t, 0.0);
    // Hands held before the camera leave no smear.
    float w = coded_depth(s.a) < DEPTH_HELD ? 0.0 : 1.0;
    sum += s.rgb * w;
    weight += w;
  }
  return vec4(sum / weight, here.a);
}

void main() {
  vec4 here = texture(source, v_texcoord);
  float depth = coded_depth(here.a);
  vec2 before = uv_before(v_texcoord, depth, ivec2(v_texcoord * blur.size.xy));
  vec2 way = (v_texcoord - before) * blur.options.x;
  float l = length(way * vec2(blur.options.z, 1.0));
  // No return in main: Direct3D's compiler can crash on one.
  bool still = before.x < -0.5 || depth < DEPTH_HELD || l < 0.0008;
  frag_color = still ? here : smeared(here, way * min(1.0, blur.options.y / max(l, 1e-6)));
}
