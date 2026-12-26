// The point and spot lights. Up to MAX_LIGHTS stand in the uniform block
// and light every fragment; the rest are in light_data, a texture of
// floats, found through a grid over the view: 16 columns, 9 rows and 24
// slices of depth, each cell listing the lights that reach it (built each
// frame on the CPU, light_grid.dart). light_data also holds where each
// shadowed light's maps are in the light shadow atlas.

#define MAX_LIGHTS 8
#define MAX_CELL_LIGHTS 63

uniform Lights {
  vec4 count;                        // x: lights in this block, y: 1 = the grid holds more,
                                     // z: the grid's first texel, w: the lists'
  vec4 slices;                       // a depth's slice: log2(depth) * x + y
  vec4 clip_x;                       // the view's clip x, y and w of a world point (dot products)
  vec4 clip_y;
  vec4 clip_w;
  vec4 position_range[MAX_LIGHTS];   // xyz, w: range (0 = unlimited)
  vec4 color[MAX_LIGHTS];            // rgb * intensity; a: how strong its shadows are
  vec4 direction[MAX_LIGHTS];        // xyz: spot axis (light travels); w: 1 = spot
  vec4 cone[MAX_LIGHTS];             // x: cos(outer), y: 1 / (cos(inner) - cos(outer)),
                                     // z: its first shadow face's texel (0 = no shadows), w: 1 = six faces
} lights;

// 256 texels a row: lights (four texels each, as the block's members), then
// shadow faces (five each), the grid and its lists (four numbers a texel).
uniform sampler2D light_data;

vec4 light_texel(int i) {
  return texelFetch(light_data, ivec2(i & 255, i >> 8), 0);
}

// The grid cell the point [p] is in, seen at [depth] along the view.
int light_cell(vec3 p, float depth) {
  vec4 q = vec4(p, 1.0);
  vec2 ndc = vec2(dot(lights.clip_x, q), dot(lights.clip_y, q)) / max(dot(lights.clip_w, q), 1e-4);
  ivec2 tile = ivec2(clamp((ndc * 0.5 + 0.5) * vec2(16.0, 9.0), vec2(0.0), vec2(15.0, 8.0)));
  int slice = int(clamp(log2(max(depth, 1e-4)) * lights.slices.x + lights.slices.y, 0.0, 23.0));
  return (slice * 9 + tile.y) * 16 + tile.x;
}
