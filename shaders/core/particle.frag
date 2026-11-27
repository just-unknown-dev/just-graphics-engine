#version 460 core

// Particles and their trails: the sprite's alpha shapes the colour, which
// is premultiplied (blended src + dst * (1 - alpha), so light added —
// alpha 0 — and smoke laid over draw in one pass). Soft ones fade out
// before what is behind them, read from the scene's depth drawn into a
// colour target (Flutter GPU can't sample a depth texture). Fogged as the
// scene is; on a target without HDR, tonemapped here as the lit shader
// does.

in vec2 v_texcoord;
in vec4 v_color;
in vec3 v_world;
in vec4 v_clip;
in float v_soft;

uniform Frame {
  mat4 view_projection;        // already flipped for the GPU's clip space
  vec4 camera_position;
  vec4 sun_direction;
  vec4 sun_color;
  vec4 ambient_sky;
  vec4 ambient_ground;
  vec4 options;                // x: exposure, y: 1 = tonemapped sRGB, z: 1 = unlit view
  mat4 light_view_projection;
  vec4 shadow;
  vec4 fog;                    // rgb: colour (linear); a: density per metre (0 = none)
  vec4 fog_params;             // x: where fog starts, metres from the camera
  mat4 light_view_projection_2;
  vec4 cascade;
  vec4 camera_forward;
  vec4 ibl;
  vec4 sh[9];
  vec4 clip_plane;             // xyz its normal, w how far (xyz 0: none)
} frame;

uniform Particles {
  vec4 camera_right;   // xyz: the camera's x axis in the world
  vec4 camera_y;       // xyz: the camera's y axis in the world
  vec4 options;        // x: 1 = the scene's depth is bound (soft particles), y: metres per unit of clip z,
                       // z: 1 = the texture holds sRGB the GPU samples undecoded
} particles;

#include "shaders/core/srgb.glsl"

uniform sampler2D particle_texture;
uniform sampler2D scene_depth;   // the clip z of what is drawn (r), far where nothing is

out vec4 frag_color;

vec3 aces(vec3 x) {
  return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);
}

vec3 to_srgb(vec3 linear) {
  return mix(linear * 12.92, 1.055 * pow(linear, vec3(1.0 / 2.4)) - 0.055,
             step(vec3(0.0031308), linear));
}

void main() {
  if (dot(frame.clip_plane.xyz, frame.clip_plane.xyz) > 0.0 &&
      dot(v_world, frame.clip_plane.xyz) > frame.clip_plane.w) {
    discard;
  }
  vec4 sprite = texture(particle_texture, v_texcoord);
  if (particles.options.z > 0.5) sprite.rgb = srgb_to_linear(sprite.rgb);
  float shape = sprite.a;
  vec3 rgb = v_color.rgb * sprite.rgb * shape;
  float alpha = v_color.a * shape;
  if (particles.options.x > 0.5 && v_soft > 0.0) {
    // How far behind it the scene is, in metres along the view.
    vec2 ndc = v_clip.xy / v_clip.w;
    vec2 at = vec2(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5);
    float gap = (texture(scene_depth, at).r - v_clip.z) * particles.options.y;
    float fade = clamp(gap / v_soft, 0.0, 1.0);
    rgb *= fade;
    alpha *= fade;
  }
  if (frame.fog.a > 0.0) {
    float d = max(distance(v_world, frame.camera_position.xyz) - frame.fog_params.x, 0.0);
    float kept = exp(-frame.fog.a * d);
    // Light added fades away; what is laid over turns the fog's colour.
    rgb = rgb * kept + frame.fog.rgb * alpha * (1.0 - kept);
  }
  if (frame.options.y > 0.5) rgb = to_srgb(aces(rgb * frame.options.x));
  frag_color = vec4(rgb, alpha);
}
