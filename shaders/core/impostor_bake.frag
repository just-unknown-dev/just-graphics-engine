#version 460 core

// Taking an impostor's pictures (see impostor_bake.vert): a part's colour
// (its material's colour, texture and vertex colour; cut out as its alpha
// says), square-rooted for precision in eight bits, or its own-space
// normal and roughness — one or the other, as bake.mode says.

in vec3 v_normal;
in vec2 v_texcoord;
in vec4 v_color;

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
  vec4 layers;         // layered: each layer's repeats per metre
} material;

uniform Bake {
  vec4 mode;           // x: 0 colour, 1 normal and roughness
} bake;

#include "shaders/core/srgb.glsl"

uniform sampler2D base_color_texture;
uniform sampler2D metallic_roughness_texture;

out vec4 frag_color;

vec2 transformed_uv() {
  float c = cos(material.uv_rotation.x);
  float s = sin(material.uv_rotation.x);
  mat3 translation = mat3(1.0, 0.0, 0.0, 0.0, 1.0, 0.0,
                          material.uv_transform.x, material.uv_transform.y, 1.0);
  mat3 rotation = mat3(c, s, 0.0, -s, c, 0.0, 0.0, 0.0, 1.0);
  mat3 scale = mat3(material.uv_transform.z, 0.0, 0.0,
                    0.0, material.uv_transform.w, 0.0, 0.0, 0.0, 1.0);
  return (translation * rotation * scale * vec3(v_texcoord, 1.0)).xy;
}

void main() {
  vec2 uv = transformed_uv();
  vec4 t = texture(base_color_texture, uv);
  if (material.uv_rotation.y > 0.5) t.rgb = srgb_to_linear(t.rgb);
  vec4 base = t * material.base_color * v_color;
  float alpha_mode = material.flags.y;
  // masked: as its cutoff says; blended: kept where mostly solid
  float cutoff = alpha_mode > 1.5 ? 0.5 : material.emissive.a;
  if (alpha_mode > 0.5 && base.a < cutoff) discard;
  if (bake.mode.x < 0.5) {
    frag_color = vec4(sqrt(clamp(base.rgb, 0.0, 1.0)), 1.0);
  } else {
    vec3 n = normalize(v_normal + vec3(1e-6));
    // a leaf's back, facing the picture: its face toward it
    if (!gl_FrontFacing) n = -n;
    float roughness = clamp(material.params.y * texture(metallic_roughness_texture, uv).g, 0.089, 1.0);
    frag_color = vec4(n * 0.5 + 0.5, roughness);
  }
}
