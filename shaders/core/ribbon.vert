#version 460 core

// Particle trails: strips built on the CPU (ParticleRibbonDraw3D), facing
// the camera already, one vertex each — drawn with the particle fragment
// shader, so they blend, fog and tonemap as particles do.

in vec3 position;   // world, engine axes
in vec2 texcoord;   // u across the strip, v along it
in vec4 color;      // premultiplied linear rgb, alpha (0: added)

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

out vec2 v_texcoord;
out vec4 v_color;
out vec3 v_world;
out vec4 v_clip;
out float v_soft;

void main() {
  gl_Position = frame.view_projection * vec4(position, 1.0);
  v_texcoord = texcoord;
  v_color = color;
  v_world = position;
  v_clip = gl_Position;
  v_soft = 0.0;
}
