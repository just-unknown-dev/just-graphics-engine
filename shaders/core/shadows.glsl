// Shadows: how much of a light reaches a surface, by comparing its depth
// with the nearest one drawn into the light's shadow map. Every map is a
// square of an atlas: the sun's cascades in one, two a row; the point and
// spot lights' faces in the other. Depths are drawn into a colour texture
// (Flutter GPU can't sample a depth texture) that is not filtered, so the
// texels are read and weighed here.

uniform sampler2D shadow_texture;        // the sun's cascades
uniform sampler2D light_shadow_texture;  // the point and spot lights'

// Nine texels, each lit or not.
float shadow_quick(sampler2D atlas, vec2 at, vec2 lo, vec2 hi, float depth) {
  float lit = 0.0;
  for (int y = -1; y <= 1; y++) {
    for (int x = -1; x <= 1; x++) {
      vec2 t = clamp(floor(at) + vec2(float(x), float(y)), lo, hi);
      lit += step(depth, texelFetch(atlas, ivec2(t), 0).r);
    }
  }
  return lit / 9.0;
}

// Sixteen texels, weighed by where [at] is between them: an edge three
// texels wide with no steps in it.
float shadow_soft(sampler2D atlas, vec2 at, vec2 lo, vec2 hi, float depth) {
  vec2 base = floor(at - 0.5);
  vec2 f = at - 0.5 - base;
  float lit = 0.0;
  for (int y = 0; y < 4; y++) {
    float wy = y == 0 ? 1.0 - f.y : (y == 3 ? f.y : 1.0);
    for (int x = 0; x < 4; x++) {
      float wx = x == 0 ? 1.0 - f.x : (x == 3 ? f.x : 1.0);
      vec2 t = clamp(base + vec2(float(x), float(y)) - 1.0, lo, hi);
      lit += step(depth, texelFetch(atlas, ivec2(t), 0).r) * wx * wy;
    }
  }
  return lit / 9.0;
}

// Noise that changes from pixel to pixel but looks even (Jimenez).
float shadow_noise(vec2 p) {
  return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

// The [i]th of [n] points spread evenly over a disk of radius 1, turned by
// [turn] radians.
vec2 disk_point(int i, float n, float turn) {
  float a = float(i) * 2.39996323 + turn;
  return vec2(cos(a), sin(a)) * sqrt((float(i) + 0.5) / n);
}

// Sharp where the caster touches what it shadows, wider the further it is
// behind: the sun is not a point. [slope]: how much deeper the surface gets
// a texel aside; [reach]: the widest blur, texels; [spread]: texels of blur
// for all of the depth range.
float shadow_contact(sampler2D atlas, vec2 at, vec2 lo, vec2 hi, float depth,
                     float slope, float reach, float spread) {
  float turn = shadow_noise(gl_FragCoord.xy) * 6.2831853;
  float blockers = 0.0;
  float total = 0.0;
  for (int i = 0; i < 12; i++) {
    vec2 o = disk_point(i, 12.0, turn) * reach;
    float stored = texelFetch(atlas, ivec2(clamp(floor(at + o), lo, hi)), 0).r;
    if (stored < depth - length(o) * slope) {
      blockers += 1.0;
      total += stored;
    }
  }
  if (blockers < 0.5) return shadow_soft(atlas, at, lo, hi, depth);
  float radius = min((depth - total / blockers) * spread, reach);
  if (radius < 2.0) return shadow_soft(atlas, at, lo, hi, depth);
  float lit = 0.0;
  for (int i = 0; i < 20; i++) {
    vec2 o = disk_point(i, 20.0, turn) * radius;
    float stored = texelFetch(atlas, ivec2(clamp(floor(at + o), lo, hi)), 0).r;
    lit += step(depth - length(o) * slope, stored);
  }
  return lit / 20.0;
}

// How much sunlight reaches [p], at [view_depth] metres along the view: 1
// lit, 0 in shadow. [off] is the way off its surface.
float sun_visibility(vec3 p, vec3 off, float view_depth) {
  float strength = frame.shadow.x *
      (1.0 - clamp((view_depth - frame.shadow_fade.x) * frame.shadow_fade.y, 0.0, 1.0));
  if (strength <= 0.0) return 1.0;
  int count = int(frame.cascade_map.y);
  int c = 0;
  if (count > 1 && view_depth > frame.cascade_split.x) c = 1;
  if (count > 2 && view_depth > frame.cascade_split.y) c = 2;
  if (count > 3 && view_depth > frame.cascade_split.z) c = 3;
  float size = frame.cascade_map.x;
  float edge = 2.0 / size;
  // The last tenth of a cascade turns into the next.
  float end = frame.cascade_split[c];
  float next = c < count - 1 ? clamp((view_depth - end * 0.9) / (end * 0.1), 0.0, 1.0) : 0.0;
  float share = 1.0;  // of the answer still to find
  float lit = 0.0;
  for (int k = 0; k < 4; k++) {
    if (c >= count || share < 0.004) break;
    vec4 q = frame.cascade_projection[c] * vec4(p + off * frame.cascade_offset[c], 1.0);
    // Engine clip space has y down; texel row 0 is the top one.
    vec2 uv = q.xy * 0.5 + 0.5;
    // A cascade drawn some frames ago may not reach this far any more.
    if (all(greaterThan(uv, vec2(edge))) && all(lessThan(uv, vec2(1.0 - edge))) && q.z < 1.0) {
      vec2 lo = vec2(float(c & 1), float(c >> 1)) * size;
      vec2 hi = lo + size - 1.0;
      vec2 at = lo + uv * size;
      float depth = q.z - frame.cascade_bias[c];
      float here;
      if (frame.shadow.y < 0.5) {
        here = shadow_quick(shadow_texture, at, lo, hi, depth);
      } else if (frame.shadow.y < 1.5) {
        here = shadow_soft(shadow_texture, at, lo, hi, depth);
      } else {
        float texel = frame.cascade_width[c] / size;  // metres
        float down = clamp(abs(dot(off, frame.sun_direction.xyz)), 0.2, 1.0);
        float slope = sqrt(1.0 - down * down) / down * texel / frame.cascade_depth[c];
        here = shadow_contact(shadow_texture, at, lo, hi, depth, slope,
                              min(frame.shadow.w / texel, 24.0),
                              frame.shadow.z * frame.cascade_depth[c] / texel);
      }
      float part = share * (1.0 - next);
      lit += here * part;
      share -= part;
    }
    next = 0.0;
    c++;
  }
  // What no map answers is as the rest (all of it: lit).
  lit = share > 0.996 ? 1.0 : lit / (1.0 - share);
  return mix(1.0, lit, strength);
}

// How much of a point or spot light reaches [p], [from] the light to it:
// its shadow faces start at texel [first] of light_data. A point light's
// six look along +x, -x, +y, -y, +z and -z.
float light_visibility(float first, bool six, vec3 p, vec3 from, vec3 off) {
  int face = int(first);
  if (six) {
    vec3 a = abs(from);
    int k;
    if (a.x >= a.y && a.x >= a.z) {
      k = from.x > 0.0 ? 0 : 1;
    } else if (a.y >= a.z) {
      k = from.y > 0.0 ? 2 : 3;
    } else {
      k = from.z > 0.0 ? 4 : 5;
    }
    face += k * 5;
  }
  vec4 ahead = light_texel(face + 2);
  vec4 tile = light_texel(face + 3);   // xy: its corner, z: its size (texels), w: moved off a metre away
  vec4 depths = light_texel(face + 4); // stored depth = metres * x + y; z: bias, metres
  float d = dot(ahead, vec4(p, 1.0));
  if (d <= 0.0) return 1.0;
  vec4 q = vec4(p + off * tile.w * d, 1.0);
  d = max(dot(ahead, q), 1e-4);
  vec2 ndc = vec2(dot(light_texel(face), q), dot(light_texel(face + 1), q)) / d;
  if (abs(ndc.x) > 1.0 || abs(ndc.y) > 1.0) return 1.0;
  vec2 at = tile.xy + (ndc * 0.5 + 0.5) * tile.z;
  vec2 hi = tile.xy + tile.z - 1.0;
  float depth = (d - depths.z) * depths.x + depths.y;
  return frame.shadow.y < 0.5
      ? shadow_quick(light_shadow_texture, at, tile.xy, hi, depth)
      : shadow_soft(light_shadow_texture, at, tile.xy, hi, depth);
}
