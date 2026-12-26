// A body of water: its place, waves and look. Shared by water.vert and
// water.frag; lib/src/renderer/water.dart works the same waves out for a
// game to float on.

#ifndef WATER_GLSL_
#define WATER_GLSL_

const int MAX_WAVES = 8;

uniform Water {
  vec4 place;            // xyz: its middle, y its level; w: how far the sheet reaches
  vec4 shape;            // xy: cosine and sine of its turning; zw: half its size (0: endless)
  vec4 waves[MAX_WAVES];   // xy: which way, z: 2 pi / length, w: height from its middle
  vec4 motion[MAX_WAVES];  // x: where in its swing, y: how far crests lean (metres)
  vec4 body;             // rgb: its colour; a: metres you see into it
  vec4 foam;             // rgb: its colour; a: how much
  vec4 foam_shape;       // x: how deep the shore's foam reaches, y: how sharp a crest foams, z: per metre
  vec4 ripples;          // x: how strong, y: per metre, z: roughness, w: how many waves
  vec4 drift;            // xy, zw: where its two layers of ripples are
  vec4 options;          // x: 1 = how deep it is is known, y: 1 = the eye is under it
} water;

// How much of wave [i] is drawn [away] metres off, where the sheet's
// points lie further apart.
float wave_share(int i, float away) {
  return clamp(6.2832 / (water.waves[i].z * max(away * 0.09, 0.05)) - 0.6, 0.0, 1.0);
}

#endif
