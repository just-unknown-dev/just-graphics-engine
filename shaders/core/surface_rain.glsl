// Rain on what it falls on, over whatever material that has: drops that
// stand on what is smooth, drops that run down what is steep and leave a
// trail, and rings where they hit what is wet. Included by weather.glsl.
//
// All of it is worked out in a plane laid on the surface, in metres, a
// drop at most to each square (or column) of it, so nothing is looked up
// next door. The planes go along with the instance they lie on
// (instance_place), so a car takes its drops with it.

#ifndef SURFACE_RAIN_GLSL_
#define SURFACE_RAIN_GLSL_

// Whose surface it is: its place (xyz) and its turn about the upright (w).
// The including shader sets it before shade(); else the world's own.
vec4 rain_place = vec4(0.0);

// How much of the pixel is a drop, after shade(): one shows on glass where
// the glass itself hardly does.
float rain_drop = 0.0;

// Three numbers 0..1 for a square, the same every time (pcg3d: Jarzynski
// and Olano, "Hash Functions for GPU Rendering").
vec3 rain_random(ivec3 square) {
  uvec3 v = uvec3(square) * 1664525u + 1013904223u;
  v.x += v.y * v.z;
  v.y += v.z * v.x;
  v.z += v.x * v.y;
  v ^= v >> 16u;
  v.x += v.y * v.z;
  v.y += v.z * v.x;
  v.z += v.x * v.y;
  return vec3(v >> 8u) / 16777215.0;
}

// How much is left of something [size] metres across where a pixel is
// [pixel] wide: less than two pixels of it would only glitter.
float rain_seen(float size, float pixel) {
  return 1.0 - smoothstep(0.35, 0.9, pixel / size);
}

// Drops standing at [p], one at most to a square of [cell] metres, [many]
// of the squares with one. xy: how far the water leans there (1 at a
// drop's edge), z: how much of it is water.
vec3 rain_beads(vec2 p, float cell, float many, float raining, float pixel, int layer) {
  vec2 at = p / cell;
  vec2 square = floor(at);
  vec3 r = rain_random(ivec3(ivec2(square), layer));
  float kind = fract(r.z * 41.0);
  float full = mix(0.13, 0.38, r.z * r.z);
  // In rain a drop grows until it runs off, and another starts.
  float age = fract(frame.wind.y * (0.07 + 0.11 * kind) + r.x * 7.0);
  float grown = smoothstep(0.0, 0.4, age) * (1.0 - smoothstep(0.96, 1.0, age));
  float radius = max(full * mix(1.0, grown, raining), 0.02);
  vec2 d = at - square - 0.5 - (r.xy - 0.5) * (0.96 - 2.0 * full);
  // No two are quite round.
  d *= vec2(1.0 + 0.3 * kind, 1.3 - 0.3 * kind);
  float l = length(d) / radius;
  float soft = clamp(pixel / (radius * cell), 0.08, 0.6);
  float water = (1.0 - smoothstep(1.0 - soft, 1.0 + soft * 0.2, l)) * step(kind, many) *
                rain_seen(2.0 * radius * cell, pixel);
  return vec3(d / radius * water, water);
}

// Drops running down at [p] (x across the surface, y down it), one path to
// a column of [cell] metres, drops [thick] metres from middle to edge, their
// paths [winding] so much.
// xy: how far the water leans, z: how much of it is water, w: how wet the
// path is, wider than the water; ridge: how far that leans across.
vec4 rain_runs(vec2 p, float cell, float thick, float winding, float many, float pixel, int layer,
               out float ridge) {
  float column = floor(p.x / cell);
  vec3 r = rain_random(ivec3(int(column), 7, layer));
  // Each slides and stands by turns.
  float t = frame.wind.y;
  float pace = 0.5 + 0.7 * r.y;
  float down = (0.05 + 0.2 * r.x) * (t + 0.85 * sin(t * pace + r.z * 6.2832) / pace);
  float apart = cell * (9.0 + 9.0 * r.y);
  float along = (p.y - down) / apart + r.z * 97.0;
  float row = floor(along);
  vec3 own = rain_random(ivec3(int(column), int(row), layer + 1));
  // Metres above the drop; below it, less than nothing.
  float behind = (0.9 - (along - row)) * apart;
  // The path stays where it is: every drop in the column takes it.
  float wander = (r.x - 0.5) * 0.4 + winding * (0.14 * sin(p.y / (cell * 1.1) + r.y * 40.0) +
                                                0.06 * sin(p.y / (cell * 0.37) + r.z * 40.0));
  float x = p.x - (column + 0.5 + wander) * cell;
  float w = thick * (0.75 + 0.5 * own.x);
  float soft = clamp(pixel / w, 0.1, 0.8);
  // The drop, drawn out upward.
  vec2 d = vec2(x, -behind * (behind > 0.0 ? 0.5 : 1.0)) / w;
  float head = 1.0 - smoothstep(1.0 - soft, 1.0 + soft * 0.2, length(d));
  // What it leaves: a thread that thins and breaks into drops.
  float age = max(behind, 0.0) / (apart * (0.35 + 0.4 * own.y));
  float left = step(0.0, behind) * (1.0 - smoothstep(0.75, 1.0, age));
  float thin = w * mix(0.7, 0.3, min(age, 1.0));
  float thread = (1.0 - smoothstep(0.6, 1.2, abs(x) / thin)) * (1.0 - smoothstep(0.1, 0.45, age));
  float bead = p.y / (w * 3.4);
  vec2 b = vec2(x, (fract(bead) - 0.5) * w * 3.4) / (w * 0.55);
  float beads = (1.0 - smoothstep(1.0 - soft, 1.0 + soft * 0.2, length(b))) * smoothstep(0.15, 0.5, age);
  vec3 trail = vec3(vec2(x / thin, 0.0) * thread, thread);
  trail = mix(trail, vec3(b, 1.0), beads) * left;
  vec3 water = mix(trail, vec3(d, 1.0), head);
  float there = step(own.z, many);
  // Some wide, some narrow, some hardly there, none ending all at once.
  float path = (1.0 - smoothstep(0.2, 2.0 + 3.0 * own.y, abs(x) / w)) * (0.35 + 0.65 * own.x) *
               smoothstep(-1.5 * w, 6.0 * w, behind) * (1.0 - smoothstep(0.0, 1.4, age));
  path *= there * rain_seen(6.0 * w, pixel);
  ridge = clamp(x / (2.0 * w), -1.0, 1.0) * path;
  return vec4(water * there * rain_seen(2.0 * w, pixel), path);
}

// How the rings of drops hitting water at [p] tilt it (xy), and how high it
// stands there (z), one at a time to a square of [cell] metres, [many] of
// the squares with one.
vec3 rain_rings(vec2 p, float cell, float many, float pixel, int layer) {
  vec2 at = p / cell;
  vec2 square = floor(at);
  vec3 r = rain_random(ivec3(ivec2(square), layer));
  float beat = frame.wind.y * (1.3 + 0.7 * r.x) + r.y * 29.0;
  float turn = floor(beat);
  float life = beat - turn;
  vec3 hit = rain_random(ivec3(ivec2(square), layer + 64 * int(turn + 1.0)));
  vec2 d = at - square - 0.5 - (hit.xy - 0.5) * 0.34;
  float l = length(d);
  float wide = 0.035 + 0.03 * life;
  // Out to where the square ends, and gone by then.
  float x = (l - 0.27 * sqrt(life)) / wide;
  float slope = sin(x * 2.6) * exp(-x * x * 0.8) * (1.0 - life) * (1.0 - life);
  return vec3(d / max(l, 1e-4), 1.0) * slope * step(hit.z, many) * rain_seen(3.0 * wide * cell, pixel);
}

// Lays the rain on a surface already wet: [off] is the way off it, [dry]
// how rough it was before that, [wet] how wet it is, [pool] how much of it
// stands under water and [pixel] how wide a pixel is there, metres.
void rain_on(inout vec3 base, inout vec3 n, inout float roughness, vec3 off, float metallic,
             float dry, float wet, float pool, float pixel) {
  float c = cos(rain_place.w), s = sin(rain_place.w);
  // Across and along the instance, on the level.
  vec3 ax = vec3(c, 0.0, s), az = vec3(-s, 0.0, c);
  vec3 q = v_world - rain_place.xyz;
  vec3 p = vec3(dot(q, ax), q.y, dot(q, az)) / frame.rain_shape.x;
  vec2 face = vec2(dot(off, ax), dot(off, az));
  float drawn = pixel / frame.rain_shape.x;
  float raining = frame.rain.z;
  // Water stands up on what is smooth; what is rough drinks it, or lets it
  // run down in sheets.
  float slick = 1.0 - smoothstep(0.35, 0.65, dry * (1.0 - 0.35 * metallic));
  float up = -off.y;
  float over = smoothstep(-0.35, 0.0, up);  // nothing on what faces down
  float steep = smoothstep(0.2, 0.45, length(face)) * over;
  bool flat_lying = abs(off.y) > 0.6;
  bool along_x = abs(face.x) > abs(face.y);

  vec3 drops = vec3(0.0);
  vec3 across = ax, down = az;
  if (slick * frame.rain.x > 0.0) {
    vec2 at = p.xz;
    if (!flat_lying) {
      at = along_x ? p.zy : p.xy;
      across = along_x ? az : ax;
      down = vec3(0.0, 1.0, 0.0);
    }
    float many = frame.rain.x * wet;
    vec3 fine = rain_beads(at, 0.018, many * 0.8, raining, drawn, 11);
    drops = rain_beads(at + 0.013, 0.034, many * 0.7, raining, drawn, 12);
    drops = mix(fine, drops, drops.z) * slick * over;
  }
  vec3 lean = across * drops.x + down * drops.y;
  float water = drops.z;
  float path = 0.0;
  // Rain that has stopped has run off.
  float running = steep * wet * raining;
  if (running * frame.rain.y > 0.0) {
    // The way down: the side it falls away to, or straight down a wall.
    float side = along_x ? face.x : face.y;
    vec2 at = vec2(along_x ? p.z : p.x, p.y);
    across = along_x ? az : ax;
    down = vec3(0.0, 1.0, 0.0);
    if (flat_lying) {
      at.y = (along_x ? p.x : p.z) * sign(side);
      down = (along_x ? ax : az) * sign(side);
    }
    float many = frame.rain.y * running;
    float ridge, fine_ridge;
    vec4 broad = rain_runs(at, 0.12, 0.0085, mix(0.25, 1.0, slick), many * 0.85, drawn, 21, ridge);
    if (slick > 0.0) {
      vec4 fine = rain_runs(at, 0.045, 0.0046, 1.0, many * 0.85, drawn, 31, fine_ridge);
      ridge = (ridge + fine_ridge * (1.0 - broad.z)) * slick;
      broad = mix(vec4(fine.xyz * slick, max(fine.w, broad.w)), broad, broad.z);
    }
    lean = mix(lean + across * (0.45 * ridge * slick), across * broad.x + down * broad.y, broad.z);
    water = max(water, broad.z * mix(0.4, 1.0, slick));
    path = broad.w;
  }

  // The path is wetter than the rest; what is rough shows it dark, and in
  // broad bands too, which carry across a street.
  float dark = 0.5 * path;
  if (running * frame.rain.y * (1.0 - slick) > 0.0 && !flat_lying) {
    float x = (along_x ? p.z : p.x) / 0.55;
    vec3 band = rain_random(ivec3(int(floor(x)), 3, 51));
    float side = abs(fract(x) - 0.3 - 0.4 * band.x + 0.03 * sin(p.y * 1.7 + band.y * 40.0));
    float flow = 0.65 + 0.35 * sin(p.y * (0.8 + band.z) - frame.wind.y * (0.6 + band.y) + band.x * 40.0);
    dark += 0.4 * (1.0 - smoothstep(0.02, 0.1 + 0.2 * band.y, side)) * step(band.z, 0.75) * flow *
            running * frame.rain.y;
  }
  base *= 1.0 - dark * (1.0 - slick) * (1.0 - metallic);
  base += 0.03 * path * slick;
  roughness = mix(roughness, max(roughness * 0.55, 0.1), path);
  // A drop gathers the light from above at its lower side.
  float low = max(dot(lean, vec3(0.0, 1.0, 0.0)), 0.0);
  base *= 1.0 + water * (1.3 * low - 0.15);
  base += water * slick * (0.02 + 0.14 * low * low);
  // Sharper than its pixels, it would glitter as the camera moves.
  roughness = mix(roughness, 0.09 + 0.25 * clamp(drawn / 0.004, 0.0, 1.0), water);
  n = normalize(mix(n, off, water) + lean * 1.2);

  // Rings on puddles and on the film that lies on wet ground; on what is
  // smooth, small ones where drops hit.
  float level = smoothstep(0.7, 0.95, up) * raining * frame.rain.w;
  if (level > 0.0) {
    float film = max(pool, 0.7 * wet * (1.0 - slick));
    vec2 at = v_world.xz / frame.rain_shape.x;
    vec3 tilt = (rain_rings(at, 0.31, raining, drawn, 41) +
                 rain_rings(at + 0.17, 0.23, raining, drawn, 42)) * film;
    if (slick * (1.0 - pool) > 0.0) {
      vec3 hit = rain_rings(p.xz, 0.075, raining * 0.5, drawn, 43) * slick * (1.0 - pool) * wet;
      tilt += vec3(ax.xz * hit.x + az.xz * hit.y, hit.z);
    }
    tilt *= level;
    n = normalize(n + vec3(tilt.x, 0.0, tilt.y) * 0.9);
    // Under an even sky a tilt hardly shows: the crest takes the light.
    base = max(base * (1.0 + 1.6 * tilt.z) + 0.1 * tilt.z, vec3(0.0));
  }
  rain_drop = water;
}

#endif
