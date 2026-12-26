// How far along the view what is drawn at a pixel is, as the HDR picture's
// alpha carries it: written by every opaque surface for nothing, so what
// comes after the scene (contact shade, temporal anti-aliasing, depth of
// field, motion blur) needs no pass of its own to know it. A half float
// has 11 bits a step; metres are spread by octave over nearly all of its
// range, both signs, so what is read back is within a hundredth of a
// percent. It grows with the distance: an average of two (a multisampled
// edge) lies between them.

#ifndef SCENE_DEPTH_GLSL_
#define SCENE_DEPTH_GLSL_

// 6 cm to 8 km.
const float DEPTH_FIRST_OCTAVE = -4.0;
const float DEPTH_OCTAVES = 17.0;
// Nothing drawn, and what moves with the camera (first-person hands).
const float DEPTH_FAR = 8000.0;
const float DEPTH_HELD = 0.065;

float depth_code(float metres) {
  float t = clamp((log2(max(metres, 1e-6)) - DEPTH_FIRST_OCTAVE) / DEPTH_OCTAVES, 0.0, 1.0);
  float s = t * 2.0 - 1.0;
  return (s < 0.0 ? -1.0 : 1.0) * exp2(abs(s) * 28.0 - 14.0);
}

float coded_depth(float code) {
  float s = clamp((log2(max(abs(code), 6.2e-5)) + 14.0) / 28.0, 0.0, 1.0);
  float t = (code < 0.0 ? -s : s) * 0.5 + 0.5;
  return exp2(t * DEPTH_OCTAVES + DEPTH_FIRST_OCTAVE);
}

#endif
