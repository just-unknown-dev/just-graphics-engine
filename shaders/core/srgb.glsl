// sRGB-encoded colour to linear, for a texture the GPU samples without
// decoding it (GpuDevice.srgbDecode false: Impeller's OpenGL ES), as the
// renderer flags it. Included by the shaders that sample colour maps.

vec3 srgb_to_linear(vec3 c) {
  return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}
