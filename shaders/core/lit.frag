#version 460 core

// glTF metallic-roughness PBR lit meshes: their material's colour, normal,
// metal-rough, occlusion and emissive maps (or four colour layers weighed
// by the vertex colour), lit as lighting.glsl lights every surface. Writes
// linear HDR, or tonemapped sRGB when frame.options.y is set (devices
// without an HDR target).
//
// World axes are the engine's: +Y is down, so "up" is -Y.

in vec3 v_world;
in vec3 v_normal;
in vec4 v_tangent;
in vec2 v_texcoord;
in vec4 v_color;
flat in float v_fade;
flat in vec4 v_place;

#include "shaders/core/lighting.glsl"
#include "shaders/core/srgb.glsl"

uniform Material {
  vec4 base_color;     // linear rgba
  vec4 emissive;       // rgb * strength; a: alpha cutoff
  vec4 params;         // metallic, roughness, normal scale, occlusion strength
  vec4 flags;          // x: unlit, y: alpha mode (0 opaque, 1 mask, 2 blend), z: double sided,
                       // w: 0 mesh UVs, 1 world UVs, 2 layered
  vec4 uv_transform;   // offset.xy, scale.xy (KHR_texture_transform)
  vec4 uv_rotation;    // x: rotation; y: 1 = the colour map (layered: layer 1) holds sRGB
                       // the GPU samples undecoded; z: the same for the emissive map;
                       // w: for layers 2-4
  vec4 layers;         // layered: each layer's repeats per metre; else x: 1 = its emissive glows by night only
} material;

uniform sampler2D base_color_texture;
uniform sampler2D metallic_roughness_texture;
uniform sampler2D normal_texture;
uniform sampler2D occlusion_texture;
uniform sampler2D emissive_texture;

out vec4 frag_color;

vec2 transformed_uv() {
  float c = cos(material.uv_rotation.x);
  float s = sin(material.uv_rotation.x);
  // KHR_texture_transform: offset · rotation · scale.
  mat3 translation = mat3(1.0, 0.0, 0.0, 0.0, 1.0, 0.0,
                          material.uv_transform.x, material.uv_transform.y, 1.0);
  mat3 rotation = mat3(c, s, 0.0, -s, c, 0.0, 0.0, 0.0, 1.0);
  mat3 scale = mat3(material.uv_transform.z, 0.0, 0.0,
                    0.0, material.uv_transform.w, 0.0, 0.0, 0.0, 1.0);
  return (translation * rotation * scale * vec3(v_texcoord, 1.0)).xy;
}

// A point in the world seen along the main axis of n: texture coordinates
// that tile the same on every face, whatever its size (+Y is down: the
// ground is read as x, z).
vec2 planar(vec3 p, vec3 n) {
  vec3 a = abs(n);
  if (a.y >= a.x && a.y >= a.z) return p.xz;
  if (a.x >= a.z) return p.zy;
  return p.xy;
}

// A tangent frame from screen-space derivatives, for meshes without
// tangents (Schüler, "Followup: Normal Mapping Without Precomputed Tangents").
mat3 cotangent_frame(vec3 n, vec3 p, vec2 uv) {
  vec3 dp1 = dFdx(p);
  vec3 dp2 = dFdy(p);
  vec2 duv1 = dFdx(uv);
  vec2 duv2 = dFdy(uv);
  vec3 dp2_perp = cross(dp2, n);
  vec3 dp1_perp = cross(n, dp1);
  vec3 t = dp2_perp * duv1.x + dp1_perp * duv2.x;
  vec3 b = dp2_perp * duv1.y + dp1_perp * duv2.y;
  float inv_max = inversesqrt(max(max(dot(t, t), dot(b, b)), 1e-12));
  return mat3(t * inv_max, b * inv_max, n);
}

void main() {
  // A level of detail fading: its share of the pixels.
  if (screen_door(v_fade)) discard;
  // A slice (the editor's): nothing beyond the plane.
  if (sliced_away()) discard;
  float mode = material.flags.w;
  bool layered = mode > 1.5;
  vec3 face = normalize(v_normal);
  vec2 uv = mode > 0.5 && !layered
      ? planar(v_world, face) * material.uv_transform.zw + material.uv_transform.xy
      : transformed_uv();
  vec4 base;
  if (layered) {
    // Four colour layers weighed by the vertex colour, each tiled per metre.
    vec2 p = planar(v_world, face);
    vec4 w = max(v_color, vec4(0.0));
    float sum = w.r + w.g + w.b + w.a;
    w = sum > 1e-4 ? w / sum : vec4(1.0, 0.0, 0.0, 0.0);
    vec4 l0 = texture(base_color_texture, p * material.layers.x, frame.look.y);
    vec4 l1 = texture(metallic_roughness_texture, p * material.layers.y, frame.look.y);
    vec4 l2 = texture(normal_texture, p * material.layers.z, frame.look.y);
    vec4 l3 = texture(occlusion_texture, p * material.layers.w, frame.look.y);
    if (material.uv_rotation.y > 0.5) l0.rgb = srgb_to_linear(l0.rgb);
    if (material.uv_rotation.w > 0.5) {
      l1.rgb = srgb_to_linear(l1.rgb);
      l2.rgb = srgb_to_linear(l2.rgb);
      l3.rgb = srgb_to_linear(l3.rgb);
    }
    base = (l0 * w.r + l1 * w.g + l2 * w.b + l3 * w.a) * material.base_color;
  } else {
    vec4 t = texture(base_color_texture, uv, frame.look.y);
    if (material.uv_rotation.y > 0.5) t.rgb = srgb_to_linear(t.rgb);
    base = t * material.base_color * v_color;
  }
  float alpha_mode = material.flags.y;
  if (alpha_mode > 0.5 && alpha_mode < 1.5 && base.a < material.emissive.a) discard;

  vec3 color;
  if (material.flags.x > 0.5) {
    color = base.rgb;
  } else if (frame.options.z > 0.5) {
    // The editor's unlit view: the colours, shaded a little by facing so
    // shapes still read.
    vec3 v = normalize(frame.camera_position.xyz - v_world);
    color = base.rgb * (0.55 + 0.45 * abs(dot(face, v)));
  } else {
    vec3 n = face;
    if (material.flags.z > 0.5 && !gl_FrontFacing) n = -n;
    float metallic;
    float roughness;
    float occlusion;
    if (layered) {
      // The maps hold layers: no normal map, metal-rough or occlusion.
      metallic = clamp(material.params.x, 0.0, 1.0);
      roughness = clamp(material.params.y, 0.089, 1.0);
      occlusion = 1.0;
    } else {
      vec3 tangent_normal = texture(normal_texture, uv, frame.look.y).xyz * 2.0 - 1.0;
      tangent_normal.xy *= material.params.z;
      mat3 tbn;
      if (dot(v_tangent.xyz, v_tangent.xyz) > 1e-8) {
        vec3 t = normalize(v_tangent.xyz - n * dot(n, v_tangent.xyz));
        vec3 b = cross(n, t) * (v_tangent.w < 0.0 ? -1.0 : 1.0);
        tbn = mat3(t, b, n);
      } else {
        tbn = cotangent_frame(n, v_world, uv);
      }
      n = normalize(tbn * tangent_normal);

      vec4 mr = texture(metallic_roughness_texture, uv, frame.look.y);
      metallic = clamp(material.params.x * mr.b, 0.0, 1.0);
      // 0.089 keeps the GGX lobe stable at half precision (Filament).
      roughness = clamp(material.params.y * mr.g, 0.089, 1.0);
      occlusion = mix(1.0, texture(occlusion_texture, uv, frame.look.y).r, material.params.w);
    }
    rain_place = v_place;
    color = shade(base.rgb, n, face, metallic, roughness, occlusion);
  }

  if (!layered) {
    vec3 e = texture(emissive_texture, uv, frame.look.y).rgb;
    if (material.uv_rotation.z > 0.5) e = srgb_to_linear(e);
    color += e * material.emissive.rgb * mix(1.0, frame.wet.z, material.layers.x);
  }

  float alpha = alpha_mode > 1.5 ? mix(base.a, 1.0, 0.5 * rain_drop) : surface_alpha();
  frag_color = finish(color, alpha);
}
