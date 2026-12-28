// What a frame draws with: the view, the sun and its shadow cascades, the
// ambient light and the fog. One block for every shader that reads any of
// it, vertex and fragment stages alike.
//
// World axes are the engine's: +Y is down, so "up" is -Y.

#ifndef FRAME_GLSL_
#define FRAME_GLSL_

uniform Frame {
  mat4 view_projection;        // already flipped for the GPU's clip space
  vec4 camera_position;        // xyz
  vec4 sun_direction;          // xyz: the way the light travels; w: 1 when on
  vec4 sun_color;              // rgb * intensity
  vec4 ambient_sky;            // rgb
  vec4 ambient_ground;         // rgb
  vec4 options;                // x: exposure, y: 1 = tonemapped sRGB, z: 1 = unlit view
  // The sun's shadow cascades, nearest first: a component (or matrix) each.
  mat4 cascade_projection[4];  // world -> its shadow map (engine clip space)
  vec4 cascade_split;          // the view depth it ends at
  vec4 cascade_offset;         // how far a receiver is moved off its surface, metres
  vec4 cascade_bias;           // depth bias, of its depth range
  vec4 cascade_width;          // metres across its map
  vec4 cascade_depth;          // metres of its depth range
  vec4 cascade_map;            // x: texels across a map, y: cascades
  vec4 shadow;                 // x: strength (0 = off), y: 0 quick, 1 soft, 2 contact hardening,
                               // z: the sun's width (metres of blur a metre behind the caster),
                               // w: the widest blur, metres
  vec4 shadow_fade;            // x: the view depth shadows start to fade at, y: 1 / metres of fading
  vec4 fog;                    // rgb: colour (linear); a: density per metre (0 = none)
  vec4 fog_params;             // x: where fog starts, metres from the camera; y: how fast it thins upward, per metre
                               // (0: even), z: the world y it is as thick as fog.a at, w: how the sun shows in it
  vec4 camera_forward;         // xyz; w: its dot with a point (w 1) is how far along the view it is
  vec4 ibl;                    // x: reflection strength (0 = the hemisphere), y: blurriest level, z: 1 = SH diffuse,
                               // w: the brightness of sky_view.frag's picture (0: there is none)
  vec4 sh[9];                  // diffuse light as spherical harmonics, rgb each
  mat4 previous_view_projection;  // the frame before's (engine clip space, y down)
  vec4 previous_forward;       // its camera_forward
  vec4 look;                   // x: what an opaque surface's alpha carries: 0 nothing (1), 1 its depth
                               // (scene_depth.glsl), 2 that it is held before the camera;
                               // y: added to the textures' level; z: how strong contact shade is (0: none)
  vec4 clip_plane;             // a slice: xyz its normal, w how far; nothing beyond it is drawn (xyz 0: none)
  // The weather (clouds.glsl, weather.glsl, sway.glsl).
  vec4 clouds;                 // the layer: xy added, z per metre, w its threshold (1 or more: none)
  vec4 cloud_shadow;           // x: how high it is over world y 0, y: how soft its edges are, z: how dark its shadows are
  vec4 wet;                    // x: how wet surfaces are, y: the share of level ground under puddles,
                               // z: how much of what glows by night glows, w: 1 when cover_map is known
  vec4 cover_map;              // xy: the corner (world x, z) of the map of what lies under something, z: 1 / its metres across,
                               // w: the world y its 0 stands for (its 1: COVER_DEEP further down, or nothing there)
  vec4 wind;                   // xz: the way it blows times how strong it is, y: seconds, w: how gusty it is
  // Rain on surfaces (surface_rain.glsl).
  vec4 rain;                   // x: how many drops stand on what is smooth, y: how many run down, z: how hard it
                               // rains (0: snow, or none), w: how much shows where drops hit
  vec4 rain_shape;             // x: how big it is all drawn, of its own size, y: how far off it is seen, metres
} frame;

const float COVER_DEEP = 440.0;

#endif
