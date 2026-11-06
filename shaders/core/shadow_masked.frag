#version 460 core

// Alpha-masked shadow casters: cut out where the base colour's alpha falls
// below the material's cutoff, as lit.frag cuts them out when drawn; then
// the depth, as shadow.frag writes it.

in float v_depth;
in vec2 v_texcoord;

uniform ShadowMask {
  vec4 uv_transform;  // offset.xy, scale.xy (KHR_texture_transform)
  vec4 options;       // x: alpha cutoff, y: base colour alpha, z: uv rotation
} mask;

uniform sampler2D base_color_texture;

out vec4 frag_color;

void main() {
  float c = cos(mask.options.z);
  float s = sin(mask.options.z);
  // KHR_texture_transform: offset · rotation · scale.
  mat3 translation = mat3(1.0, 0.0, 0.0, 0.0, 1.0, 0.0,
                          mask.uv_transform.x, mask.uv_transform.y, 1.0);
  mat3 rotation = mat3(c, s, 0.0, -s, c, 0.0, 0.0, 0.0, 1.0);
  mat3 scale = mat3(mask.uv_transform.z, 0.0, 0.0,
                    0.0, mask.uv_transform.w, 0.0, 0.0, 0.0, 1.0);
  vec2 uv = (translation * rotation * scale * vec3(v_texcoord, 1.0)).xy;
  float alpha = texture(base_color_texture, uv).a * mask.options.y;
  if (alpha < mask.options.x) discard;
  frag_color = vec4(v_depth, 0.0, 0.0, 1.0);
}
