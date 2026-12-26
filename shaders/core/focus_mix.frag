#version 460 core

// Depth of field, last: the blurred picture over the sharp one, as far as
// each pixel is out of focus.

in vec2 v_clip;
in vec2 v_texcoord;

#include "shaders/core/scene_depth.glsl"
#include "shaders/core/focus.glsl"

uniform sampler2D source;
uniform sampler2D blurred;
uniform sampler2D reduced;   // the picture halved: how blurred each of its pixels is in the alpha

out vec4 frag_color;

void main() {
  vec4 here = texture(source, v_texcoord);
  float b = blur_of(coded_depth(here.a));
  // Of the four half-size pixels round this one, those as blurred as it is:
  // a sharp thing leaves no halo in what is behind it.
  ivec2 size = textureSize(blurred, 0);
  vec2 at = v_texcoord * vec2(size) - 0.5;
  vec2 f = fract(at);
  vec3 sum = vec3(0.0);
  float near = 0.0;
  float weight = 0.0;
  for (int i = 0; i < 4; i++) {
    ivec2 o = ivec2(i & 1, i >> 1);
    ivec2 p = clamp(ivec2(floor(at)) + o, ivec2(0), size - 1);
    float w = (o.x == 0 ? 1.0 - f.x : f.x) * (o.y == 0 ? 1.0 - f.y : f.y);
    vec4 s = texelFetch(blurred, p, 0);
    near += s.a * w;
    w *= max(1.0 - 4.0 * abs(texelFetch(reduced, p, 0).a - b), 0.0) + 0.002;
    sum += s.rgb * w;
    weight += w;
  }
  vec4 soft = vec4(sum / weight, near);
  float amount = max(smoothstep(0.02, 0.25, b), max(soft.a, smoothstep(0.02, 0.25, -b)));
  frag_color = vec4(mix(here.rgb, soft.rgb, amount * focus.blur.z), here.a);
}
