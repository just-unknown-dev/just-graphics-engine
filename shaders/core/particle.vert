#version 460 core

// Particles: one quad per instance, built here from its centre, size, axis
// and facing. Slot 0 holds the quad's six corners (-0.5..0.5), slot 1 one
// particle each (ParticleDraw3D, 20 floats).

in vec2 corner;

in vec4 center_width;   // xyz centre (world), w width
in vec4 axis_height;    // xyz axis (world), w height
in vec4 color;          // premultiplied linear rgb, alpha (0: added)
in vec4 uv_rect;        // u0 v0 u1 v1
in vec4 params;         // x turn (radians), y facing (0 camera, 1 stretched, 2 flat), z softness (metres)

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
  vec4 options;        // x: 1 = the scene's depth is bound (soft particles), y: metres per unit of clip z
} particles;

out vec2 v_texcoord;
out vec4 v_color;
out vec3 v_world;
out vec4 v_clip;
out float v_soft;

void main() {
  vec3 center = center_width.xyz;
  float width = center_width.w;
  float height = axis_height.w;
  float facing = params.y;
  float s = sin(params.x);
  float c = cos(params.x);
  vec3 right;
  vec3 up;
  vec2 at = corner;
  if (facing < 0.5) {
    // At the camera, turned in its plane.
    vec3 r = particles.camera_right.xyz;
    vec3 u = particles.camera_y.xyz;
    right = r * c + u * s;
    up = u * c - r * s;
  } else if (facing < 1.5) {
    // At the camera, long along the axis: the head at the centre, the tail
    // trailing back along the axis as long as it is.
    float tail = length(axis_height.xyz);
    vec3 along = tail > 1e-6 ? axis_height.xyz / tail : particles.camera_y.xyz;
    vec3 to_eye = frame.camera_position.xyz - center;
    vec3 side = cross(along, to_eye);
    float side_length = length(side);
    right = side_length > 1e-6 ? side / side_length : particles.camera_right.xyz;
    up = along;
    float full = height + tail;
    center -= along * (tail * 0.5);
    height = full;
  } else {
    // Flat in the plane the axis is the normal of.
    vec3 n = normalize(axis_height.xyz + vec3(0.0, 0.0, 1e-9));
    vec3 helper = abs(n.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
    vec3 t = normalize(cross(n, helper));
    vec3 b = cross(n, t);
    right = t * c + b * s;
    up = b * c - t * s;
  }
  vec3 world = center + right * (at.x * width) + up * (at.y * height);
  gl_Position = frame.view_projection * vec4(world, 1.0);
  v_clip = gl_Position;
  v_soft = params.z;
  v_texcoord = mix(uv_rect.xy, uv_rect.zw, at + vec2(0.5));
  v_color = color;
  v_world = world;
}
