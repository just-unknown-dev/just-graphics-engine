// The scene's light on a surface, shared by the lit fragment shaders (lit
// meshes, impostors): glTF metallic-roughness PBR (the BRDF Filament uses:
// GGX distribution, height-correlated Smith visibility, Schlick Fresnel,
// Lambert diffuse), lit by one directional sun with its shadow cascades,
// up to MAX_LIGHTS point/spot lights and a hemispherical ambient — or,
// given an environment map, its spherical harmonics and prefiltered
// reflections; then fog, and tonemapping where the target is not HDR.
//
// The including shader declares, before including this, the varyings it
// reads: v_world (the surface's world position), v_shadow and v_shadow2
// (its place in each shadow cascade).
//
// World axes are the engine's: +Y is down, so "up" is -Y.

uniform Frame {
  mat4 view_projection;
  vec4 camera_position;
  vec4 sun_direction;   // xyz: the way the light travels; w: 1 when on
  vec4 sun_color;       // rgb * intensity
  vec4 ambient_sky;
  vec4 ambient_ground;
  vec4 options;         // x: exposure, y: 1 = tonemapped sRGB, z: 1 = unlit view
  mat4 light_view_projection;
  vec4 shadow;          // x: strength (0 = off), y: normal offset, z: texel (uv), w: bias
  vec4 fog;             // rgb: colour (linear); a: density per metre (0 = none)
  vec4 fog_params;      // x: where fog starts, metres from the camera
  mat4 light_view_projection_2;
  vec4 cascade;         // x: second cascade from (view depth), y: cascades, z/w: its offset, bias
  vec4 camera_forward;
  vec4 ibl;             // x: reflection strength (0 = the hemisphere), y: blurriest level, z: 1 = SH diffuse
  vec4 sh[9];           // diffuse light as spherical harmonics, rgb each
  vec4 clip_plane;      // a slice: xyz its normal, w how far; nothing beyond it is drawn (xyz 0: none)
} frame;

#define MAX_LIGHTS 8
uniform Lights {
  vec4 count;                        // x: lights in use
  vec4 position_range[MAX_LIGHTS];   // xyz, w: range (0 = unlimited)
  vec4 color[MAX_LIGHTS];            // rgb * intensity
  vec4 direction[MAX_LIGHTS];        // xyz: spot axis (light travels); w: 1 = spot
  vec4 cone[MAX_LIGHTS];             // x: cos(outer), y: 1 / (cos(inner) - cos(outer))
} lights;

// The sun's shadow map: depth (0..1 along the light) in red.
uniform sampler2D shadow_texture;
// The second cascade's (white when there is one cascade).
uniform sampler2D shadow_texture_2;
// The surroundings, each smaller level blurred for a rougher surface.
uniform samplerCube environment_texture;

const float PI = 3.14159265359;

float d_ggx(float n_dot_h, float a) {
  float a2 = a * a;
  float f = (n_dot_h * a2 - n_dot_h) * n_dot_h + 1.0;
  return a2 / (PI * f * f);
}

float v_smith_ggx_correlated(float n_dot_v, float n_dot_l, float a) {
  float a2 = a * a;
  float ggx_l = n_dot_v * sqrt((-n_dot_l * a2 + n_dot_l) * n_dot_l + a2);
  float ggx_v = n_dot_l * sqrt((-n_dot_v * a2 + n_dot_v) * n_dot_v + a2);
  return 0.5 / (ggx_v + ggx_l);
}

vec3 f_schlick(float u, vec3 f0) {
  float f = pow(1.0 - u, 5.0);
  return f + f0 * (1.0 - f);
}

vec3 brdf(vec3 n, vec3 v, vec3 l, vec3 radiance, vec3 diffuse_color,
          vec3 f0, float roughness) {
  vec3 h = normalize(v + l);
  float n_dot_v = abs(dot(n, v)) + 1e-5;
  float n_dot_l = clamp(dot(n, l), 0.0, 1.0);
  float n_dot_h = clamp(dot(n, h), 0.0, 1.0);
  float l_dot_h = clamp(dot(l, h), 0.0, 1.0);
  float a = roughness * roughness;
  vec3 specular = d_ggx(n_dot_h, a) * v_smith_ggx_correlated(n_dot_v, n_dot_l, a) *
                  f_schlick(l_dot_h, f0);
  return (diffuse_color / PI + specular) * radiance * n_dot_l;
}

vec3 hemisphere(vec3 dir) {
  float t = clamp(0.5 - 0.5 * dir.y, 0.0, 1.0);  // up is -Y
  return mix(frame.ambient_ground.rgb, frame.ambient_sky.rgb, t);
}

// The diffuse light facing n, from the environment's spherical harmonics
// (already scaled for a Lambert surface).
vec3 sh_irradiance(vec3 n) {
  vec3 c = frame.sh[0].rgb * 0.282095
         + frame.sh[1].rgb * (0.488603 * n.y)
         + frame.sh[2].rgb * (0.488603 * n.z)
         + frame.sh[3].rgb * (0.488603 * n.x)
         + frame.sh[4].rgb * (1.092548 * n.x * n.y)
         + frame.sh[5].rgb * (1.092548 * n.y * n.z)
         + frame.sh[6].rgb * (0.315392 * (3.0 * n.z * n.z - 1.0))
         + frame.sh[7].rgb * (1.092548 * n.x * n.z)
         + frame.sh[8].rgb * (0.546274 * (n.x * n.x - n.y * n.y));
  return max(c, vec3(0.0));
}

// The split sum's environment BRDF, by Karis' analytic fit (no lookup
// table).
vec3 env_brdf(vec3 f0, float roughness, float n_dot_v) {
  const vec4 c0 = vec4(-1.0, -0.0275, -0.572, 0.022);
  const vec4 c1 = vec4(1.0, 0.0425, 1.04, -0.04);
  vec4 r = roughness * c0 + c1;
  float a004 = min(r.x * r.x, exp2(-9.28 * n_dot_v)) * r.x + r.y;
  vec2 ab = vec2(-1.04, 1.04) * a004 + r.zw;
  return f0 * ab.x + ab.y;
}

// How much sunlight reaches this fragment: 1 lit, 0 in shadow. 3x3
// percentage-closer filtering over the shadow map's texels.
float shadow_lookup(vec4 position, float bias, bool second) {
  vec3 p = position.xyz / position.w;
  // Engine clip space has y down; texture v = 0 is the top row.
  vec2 uv = p.xy * 0.5 + 0.5;
  if (uv.x <= 0.0 || uv.x >= 1.0 || uv.y <= 0.0 || uv.y >= 1.0 || p.z >= 1.0) {
    return 1.0;
  }
  float depth = p.z - bias;
  float lit = 0.0;
  for (int y = -1; y <= 1; y++) {
    for (int x = -1; x <= 1; x++) {
      vec2 at = uv + vec2(float(x), float(y)) * frame.shadow.z;
      float stored = second ? texture(shadow_texture_2, at).r : texture(shadow_texture, at).r;
      lit += depth <= stored ? 1.0 : 0.0;
    }
  }
  return lit / 9.0;
}

float sun_visibility() {
  if (frame.shadow.x <= 0.0) return 1.0;
  float view_depth = dot(v_world - frame.camera_position.xyz, frame.camera_forward.xyz);
  bool second = frame.cascade.y > 1.5 && view_depth > frame.cascade.x;
  float lit = second
      ? shadow_lookup(v_shadow2, frame.cascade.w, true)
      : shadow_lookup(v_shadow, frame.shadow.w, false);
  return mix(1.0, lit, frame.shadow.x);
}

vec3 aces(vec3 x) {
  return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);
}

vec3 to_srgb(vec3 linear) {
  return mix(linear * 12.92, 1.055 * pow(linear, vec3(1.0 / 2.4)) - 0.055,
             step(vec3(0.0031308), linear));
}

// A 4x4 ordered-dither threshold in [0, 1) for the pixel at [p].
float bayer4(vec2 p) {
  vec2 a = floor(p);
  vec2 b = floor(a * 0.5);
  float inner = fract(dot(a, vec2(0.5, a.y * 0.75)));
  float outer = fract(dot(b, vec2(0.5, b.y * 0.75)));
  return outer * 0.25 + inner;
}

// Whether a level of detail fading ([fade]: above 0 the share drawn, below
// 0 the share left out, 0 whole) leaves this pixel out: the one coming
// keeps the pixels under its share, the one going the rest, so together
// they cover each pixel once.
bool screen_door(float fade) {
  if (fade == 0.0) return false;
  float t = bayer4(gl_FragCoord.xy);
  return fade > 0.0 ? t >= fade : t < -fade;
}

// Whether the editor's slice leaves this fragment out.
bool sliced_away() {
  return dot(frame.clip_plane.xyz, frame.clip_plane.xyz) > 0.0 &&
         dot(v_world, frame.clip_plane.xyz) > frame.clip_plane.w;
}

// The light leaving a surface of [base] colour facing [n] at v_world toward
// the camera: the sun (its shadow too), the lights, and the ambient.
vec3 shade(vec3 base, vec3 n, float metallic, float roughness, float occlusion) {
  vec3 diffuse_color = base * (1.0 - metallic);
  vec3 f0 = mix(vec3(0.04), base, metallic);
  vec3 v = normalize(frame.camera_position.xyz - v_world);

  vec3 color = vec3(0.0);
  if (frame.sun_direction.w > 0.5) {
    color += brdf(n, v, -normalize(frame.sun_direction.xyz),
                  frame.sun_color.rgb * sun_visibility(), diffuse_color, f0, roughness);
  }
  int count = int(lights.count.x);
  for (int i = 0; i < MAX_LIGHTS; i++) {
    if (i >= count) break;
    vec3 to_light = lights.position_range[i].xyz - v_world;
    float distance_sq = max(dot(to_light, to_light), 1e-4);
    vec3 l = to_light * inversesqrt(distance_sq);
    float attenuation = 1.0 / distance_sq;
    float range = lights.position_range[i].w;
    if (range > 0.0) {
      float r = distance_sq / (range * range);
      float window = clamp(1.0 - r * r, 0.0, 1.0);
      attenuation *= window * window;
    }
    if (lights.direction[i].w > 0.5) {
      float cd = dot(normalize(lights.direction[i].xyz), -l);
      float t = clamp((cd - lights.cone[i].x) * lights.cone[i].y, 0.0, 1.0);
      attenuation *= t * t;
    }
    color += brdf(n, v, l, lights.color[i].rgb * attenuation, diffuse_color, f0, roughness);
  }

  float n_dot_v = clamp(dot(n, v), 0.0, 1.0);
  vec3 irradiance = frame.ibl.z > 0.5 ? sh_irradiance(n) : hemisphere(n);
  vec3 ambient_diffuse = irradiance * diffuse_color;
  vec3 ambient_specular;
  if (frame.ibl.x > 0.0) {
    // Image-based: the surroundings blurred for this roughness.
    vec3 prefiltered = textureLod(environment_texture, reflect(-v, n), roughness * frame.ibl.y).rgb;
    ambient_specular = prefiltered * env_brdf(f0, roughness, n_dot_v) * frame.ibl.x;
  } else {
    ambient_specular = hemisphere(reflect(-v, n)) * f_schlick(n_dot_v, f0) *
                       (1.0 - roughness) * 0.5;
  }
  color += (ambient_diffuse + ambient_specular) * occlusion;
  return color;
}

// [color] at v_world with the frame's fog over it, as written: linear HDR,
// or tonemapped sRGB where the target is not HDR.
vec4 finish(vec3 color, float alpha) {
  // Distance fog: exponential beyond its start.
  if (frame.fog.a > 0.0) {
    float d = max(distance(v_world, frame.camera_position.xyz) - frame.fog_params.x, 0.0);
    color = mix(color, frame.fog.rgb, 1.0 - exp(-frame.fog.a * d));
  }
  if (frame.options.y > 0.5) color = to_srgb(aces(color * frame.options.x));
  return vec4(color, alpha);
}
