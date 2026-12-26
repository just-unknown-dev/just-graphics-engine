// A mesh's vertices as VertexPacking packs them: normal, tangent and colour
// in three words of 31 bits, joints and weights in four. A word travels in a
// float's bits: Impeller's OpenGL ES takes no whole numbers for vertices.
// Bit 30 of the float is what bit 29 is not, so it is never a NaN, an
// infinity or a denormal, which a GPU may change on the way.

uvec3 vertex_words(vec3 bits) {
  uvec3 b = floatBitsToUint(bits);
  return (b & 0x3FFFFFFFu) | ((b >> 1) & 0x40000000u);
}

uvec4 joint_words(vec4 bits) {
  uvec4 b = floatBitsToUint(bits);
  return (b & 0x3FFFFFFFu) | ((b >> 1) & 0x40000000u);
}

vec3 unfolded(vec2 e) {
  vec3 v = vec3(e, 1.0 - abs(e.x) - abs(e.y));
  float under = max(-v.z, 0.0);
  v.x += v.x >= 0.0 ? -under : under;
  v.y += v.y >= 0.0 ? -under : under;
  return normalize(v);
}

// Two signed numbers of 15 bits.
vec3 vertex_normal(uvec3 words) {
  ivec2 e = ivec2(int(words.x << 17) >> 17, int(words.x << 2) >> 17);
  return unfolded(vec2(e) / 16383.0);
}

// Two signed numbers of 12 and 11 bits. w: its handedness, the normal's
// spare bit. All zero where there is no tangent.
vec4 vertex_tangent(uvec3 words) {
  if ((words.y & 0xFFFu) == 0x800u) return vec4(0.0);
  ivec2 e = ivec2(int(words.y << 20) >> 20, int(words.y << 9) >> 21);
  return vec4(unfolded(vec2(e) / vec2(2047.0, 1023.0)),
              (words.x & 0x40000000u) != 0u ? -1.0 : 1.0);
}

vec4 vertex_color(uvec3 words) {
  vec4 c = vec4(float((words.y >> 23) & 0xFFu), float(words.z & 0xFFu),
                float((words.z >> 8) & 0xFFu), float((words.z >> 16) & 0xFFu)) /
           255.0;
  return vec4(c.rgb * c.rgb, c.a);
}

ivec4 vertex_joints(uvec4 words) {
  return ivec4(int(words.x & 0x7FFFu), int(words.x >> 15),
               int(words.y & 0x7FFFu), int(words.y >> 15));
}

vec4 vertex_weights(uvec4 words) {
  return vec4(float(words.z & 0x7FFFu), float(words.z >> 15),
              float(words.w & 0x7FFFu), float(words.w >> 15)) /
         32767.0;
}
