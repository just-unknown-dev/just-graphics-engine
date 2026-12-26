// Depth of field: how blurred something at a depth is, below 0 before what
// is in focus and above 0 behind it, at most 1.

uniform Focus {
  vec4 range;   // x: metres in focus, y: metres either way still sharp,
                // z: metres to wholly blurred before it (0: never blurred), w: behind it (0: never)
  vec4 blur;    // x: the widest blur, of the height; y: width / height; z: its strength
} focus;

float blur_of(float depth) {
  if (depth < DEPTH_HELD) return 0.0;
  float off = depth - focus.range.x;
  if (off < 0.0) {
    if (focus.range.z <= 0.0) return 0.0;
    return -clamp((-off - focus.range.y) / focus.range.z, 0.0, 1.0);
  }
  if (focus.range.w <= 0.0) return 0.0;
  return clamp((off - focus.range.y) / focus.range.w, 0.0, 1.0);
}
