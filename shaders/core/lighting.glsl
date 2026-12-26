// The scene's light on a surface, shared by the lit fragment shaders (lit
// meshes, impostors): glTF metallic-roughness PBR (the BRDF Filament uses:
// GGX distribution, height-correlated Smith visibility, Schlick Fresnel,
// Lambert diffuse), lit by one directional sun with its shadow cascades,
// the point and spot lights that reach it (lights.glsl) with theirs, and a
// hemispherical ambient — or, given an environment map, its spherical
// harmonics and prefiltered reflections; then fog, and tonemapping where
// the target is not HDR.
//
// The including shader declares, before including this, the varying it
// reads: v_world (the surface's world position).
//
// World axes are the engine's: +Y is down, so "up" is -Y.

#include "shaders/core/frame.glsl"
#include "shaders/core/fog.glsl"
#include "shaders/core/weather.glsl"

#include "shaders/core/lights.glsl"
#include "shaders/core/shadows.glsl"
#include "shaders/core/scene_depth.glsl"

// The surroundings, each smaller level blurred for a rougher surface.
uniform samplerCube environment_texture;

// How open to the light from all round each point of the frame before was
// (r), and how far away it was (g): contact_shade.frag's.
uniform sampler2D contact_texture;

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

// A surface as the lights see it.
struct Surface {
  vec3 n;         // its normal, its bumps too
  vec3 off;       // the way off it, for looking shadows up
  vec3 v;         // to the camera
  vec3 diffuse;
  vec3 f0;
  float roughness;
};

// What one point or spot light, its members as in the Lights block, adds.
vec3 punctual(vec4 position_range, vec4 color, vec4 direction, vec4 cone, Surface s) {
  vec3 to_light = position_range.xyz - v_world;
  float distance_sq = max(dot(to_light, to_light), 1e-4);
  vec3 l = to_light * inversesqrt(distance_sq);
  float attenuation = 1.0 / distance_sq;
  float range = position_range.w;
  if (range > 0.0) {
    float r = distance_sq / (range * range);
    float window = clamp(1.0 - r * r, 0.0, 1.0);
    attenuation *= window * window;
  }
  if (direction.w > 0.5) {
    float cd = dot(normalize(direction.xyz), -l);
    float t = clamp((cd - cone.x) * cone.y, 0.0, 1.0);
    attenuation *= t * t;
  }
  if (attenuation <= 0.0 || dot(s.n, l) <= 0.0) return vec3(0.0);
  if (cone.z > 0.5) {
    attenuation *= mix(1.0, light_visibility(cone.z, cone.w > 0.5, v_world, -to_light, s.off), color.a);
  }
  return brdf(s.n, s.v, l, color.rgb * attenuation, s.diffuse, s.f0, s.roughness);
}

// How much of the ambient light reaches v_world past what stands close by:
// looked up where it was in the frame before, from what was as far away.
// 1 for what was not seen then.
float contact_shade() {
  if (frame.look.z <= 0.0) return 1.0;
  vec4 was = frame.previous_view_projection * vec4(v_world, 1.0);
  if (was.w <= 0.0) return 1.0;
  vec2 uv = was.xy / was.w * 0.5 + 0.5;
  if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) return 1.0;
  float depth = dot(frame.previous_forward, vec4(v_world, 1.0));
  ivec2 size = textureSize(contact_texture, 0);
  vec2 at = uv * vec2(size) - 0.5;
  vec2 first = floor(at);
  vec2 f = at - first;
  float tolerance = 0.02 * depth + 0.03;
  float sum = 0.0;
  float weight = 0.0;
  for (int i = 0; i < 4; i++) {
    ivec2 o = ivec2(i & 1, i >> 1);
    vec2 s = texelFetch(contact_texture, clamp(ivec2(first) + o, ivec2(0), size - 1), 0).rg;
    float w = (o.x == 0 ? 1.0 - f.x : f.x) * (o.y == 0 ? 1.0 - f.y : f.y) *
              max(1.0 - abs(s.g - depth) / tolerance, 0.0);
    sum += s.r * w;
    weight += w;
  }
  return weight > 1e-3 ? pow(max(sum / weight, 1e-3), frame.look.z) : 1.0;
}

// What the point and spot lights that reach v_world, [view_depth] along
// the view, add to a surface.
vec3 other_lights(Surface surface, float view_depth) {
  vec3 color = vec3(0.0);
  int count = int(lights.count.x);
  for (int i = 0; i < MAX_LIGHTS; i++) {
    if (i >= count) break;
    color += punctual(lights.position_range[i], lights.color[i], lights.direction[i],
                      lights.cone[i], surface);
  }
  if (lights.count.y > 0.5) {
    int cell = light_cell(v_world, view_depth);
    float packed = light_texel(int(lights.count.z) + (cell >> 2))[cell & 3];
    float first = floor(packed / 64.0);
    int here = int(packed - first * 64.0);
    int at = int(first);
    for (int i = 0; i < MAX_CELL_LIGHTS; i++) {
      if (i >= here) break;
      int k = at + i;
      int light = int(light_texel(int(lights.count.w) + (k >> 2))[k & 3]) * 4;
      color += punctual(light_texel(light), light_texel(light + 1), light_texel(light + 2),
                        light_texel(light + 3), surface);
    }
  }
  return color;
}

// The light leaving a surface of [base] colour facing [n] at v_world toward
// the camera: the sun and the lights (their shadows too), and the ambient.
// [off] is the way off the surface, without its bumps.
vec3 shade(vec3 base, vec3 n, vec3 off, float metallic, float roughness, float occlusion) {
  wetten(base, n, roughness, off, metallic);
  vec3 diffuse_color = base * (1.0 - metallic);
  vec3 f0 = mix(vec3(0.04), base, metallic);
  vec3 v = normalize(frame.camera_position.xyz - v_world);
  float view_depth = dot(v_world - frame.camera_position.xyz, frame.camera_forward.xyz);

  vec3 color = vec3(0.0);
  if (frame.sun_direction.w > 0.5) {
    vec3 l = -normalize(frame.sun_direction.xyz);
    if (dot(n, l) > 0.0) {
      float open = sun_visibility(v_world, off, view_depth) * cloud_light(v_world);
      color += brdf(n, v, l, frame.sun_color.rgb * open, diffuse_color, f0, roughness);
    }
  }
  color += other_lights(Surface(n, off, v, diffuse_color, f0, roughness), view_depth);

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
  color += (ambient_diffuse + ambient_specular) * min(occlusion, contact_shade());
  return color;
}

// The alpha an opaque surface at v_world writes.
float surface_alpha() {
  if (frame.look.x < 0.5) return 1.0;
  if (frame.look.x > 1.5) return depth_code(0.0);
  return depth_code(dot(frame.camera_forward, vec4(v_world, 1.0)));
}

// [color] at v_world with the frame's fog over it, as written: linear HDR,
// or tonemapped sRGB where the target is not HDR.
vec4 finish(vec3 color, float alpha) {
  if (frame.fog.a > 0.0) {
    color = mix(color, fog_color(normalize(v_world - frame.camera_position.xyz)), fog_share(v_world));
  }
  if (frame.options.y > 0.5) color = to_srgb(aces(color * frame.options.x));
  return vec4(color, alpha);
}

// The same for something seen through: [color] is what it adds, over
// 1 - [alpha] of what lies behind it (premultiplied), and so is what this
// gives.
vec4 finish_over(vec3 color, float alpha) {
  if (frame.fog.a > 0.0) {
    color = mix(color, fog_color(normalize(v_world - frame.camera_position.xyz)) * alpha, fog_share(v_world));
  }
  if (frame.options.y > 0.5) {
    color = to_srgb(aces(color / max(alpha, 1e-3) * frame.options.x)) * alpha;
  }
  return vec4(color, alpha);
}
