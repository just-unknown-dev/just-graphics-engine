// Points of the scene from where they are on screen and how far along the
// view: x right, y down, z ahead, in metres. From the projection's own
// numbers, so any lens works, an orthographic one too.

#ifndef VIEW_SPACE_GLSL_
#define VIEW_SPACE_GLSL_

// lens: the projection's x and y scale, and its x and y shift by depth;
// lens_offset: its constant x and y, w's share of depth and its constant.
vec3 view_point(vec2 uv, float depth, vec4 lens, vec4 lens_offset) {
  vec2 ndc = uv * 2.0 - 1.0;
  float w = lens_offset.z * depth + lens_offset.w;
  return vec3((ndc * w - lens.zw * depth - lens_offset.xy) / lens.xy, depth);
}

// Interleaved gradient noise (Jimenez): 0..1 a pixel, even over any 4x4.
float pixel_noise(vec2 pixel) {
  return fract(52.9829189 * fract(dot(pixel, vec2(0.06711056, 0.00583715))));
}

#endif
