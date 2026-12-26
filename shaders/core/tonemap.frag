#version 460 core

// HDR → display: sharpening, exposure (the camera's and the eye's), white
// balance, ACES (Narkowicz fit), then the grade (lift, gamma and gain,
// contrast, saturation, a lookup table), a vignette and film grain, and
// sRGB encoding for a target that does not encode by itself.

in vec2 v_clip;
in vec2 v_texcoord;

uniform Tonemap {
  vec4 options;   // x: exposure, y: 1 = encode sRGB in the shader, z: bloom, w: sharpening
  vec4 balance;   // rgb: multiplied into the light; w: 1 = graded (what follows is not neutral)
  vec4 lift;      // rgb: added to the shadows; w: saturation
  vec4 gamma;     // rgb: the middle's power; w: contrast
  vec4 gain;      // rgb: multiplied into the highlights; w: how much of the lookup table
  vec4 lens;      // x: vignette, y: where it starts, z: how far it takes, w: width / height
  vec4 film;      // x: grain, y: its seed, z: the lookup table's cells
} tonemap;

uniform sampler2D hdr_texture;
// Half-resolution bloom, added before exposure (black when bloom is off).
uniform sampler2D bloom_texture;
// Auto-exposure (one white pixel when off).
uniform sampler2D exposure_texture;
// A lookup table: its blue slices side by side, sRGB in and out.
uniform sampler2D lut_texture;

out vec4 frag_color;

vec3 aces(vec3 x) {
  return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);
}

vec3 to_srgb(vec3 linear) {
  return mix(linear * 12.92, 1.055 * pow(linear, vec3(1.0 / 2.4)) - 0.055,
             step(vec3(0.0031308), linear));
}

vec3 to_linear(vec3 srgb) {
  return mix(srgb / 12.92, pow((srgb + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), srgb));
}

vec3 looked_up(vec3 c, float cells) {
  float slice = c.b * (cells - 1.0);
  float low = floor(slice);
  vec2 uv = vec2((c.r * (cells - 1.0) + 0.5) / (cells * cells), (c.g * (cells - 1.0) + 0.5) / cells);
  vec3 a = texture(lut_texture, uv + vec2(low / cells, 0.0)).rgb;
  vec3 b = texture(lut_texture, uv + vec2(min(low + 1.0, cells - 1.0) / cells, 0.0)).rgb;
  return mix(a, b, slice - low);
}

void main() {
  vec3 light = texture(hdr_texture, v_texcoord).rgb;
  if (tonemap.options.w > 0.0) {
    // Sharpened against its four neighbours, never past them.
    vec2 texel = 1.0 / vec2(textureSize(hdr_texture, 0));
    vec3 a = texture(hdr_texture, v_texcoord + vec2(texel.x, 0.0)).rgb;
    vec3 b = texture(hdr_texture, v_texcoord - vec2(texel.x, 0.0)).rgb;
    vec3 c = texture(hdr_texture, v_texcoord + vec2(0.0, texel.y)).rgb;
    vec3 d = texture(hdr_texture, v_texcoord - vec2(0.0, texel.y)).rgb;
    vec3 low = min(light, min(min(a, b), min(c, d)));
    vec3 high = max(light, max(max(a, b), max(c, d)));
    light = clamp(light + (light - (a + b + c + d) * 0.25) * tonemap.options.w, low, high);
  }
  light += texture(bloom_texture, v_texcoord).rgb * tonemap.options.z;
  light *= tonemap.options.x * texture(exposure_texture, vec2(0.5)).r;
  bool graded = tonemap.balance.w > 0.5;
  if (graded) light *= tonemap.balance.rgb;
  if (tonemap.lens.x > 0.0) {
    vec2 off = (v_texcoord - 0.5) * vec2(tonemap.lens.w, 1.0) * 2.0 / length(vec2(tonemap.lens.w, 1.0));
    light *= 1.0 - tonemap.lens.x * smoothstep(tonemap.lens.y, tonemap.lens.y + tonemap.lens.z, length(off));
  }
  vec3 color = aces(light);
  bool encode = tonemap.options.y > 0.5;
  if (graded || tonemap.film.x > 0.0) {
    color = to_srgb(color);
    if (graded) {
      color = color * tonemap.gain.rgb + tonemap.lift.rgb * (1.0 - color);
      color = pow(max(color, vec3(0.0)), tonemap.gamma.rgb);
      color = (color - 0.5) * tonemap.gamma.w + 0.5;
      color = mix(vec3(dot(color, vec3(0.2126, 0.7152, 0.0722))), color, tonemap.lift.w);
      color = clamp(color, 0.0, 1.0);
      if (tonemap.gain.w > 0.0) color = mix(color, looked_up(color, tonemap.film.z), tonemap.gain.w);
    }
    if (tonemap.film.x > 0.0) {
      vec2 at = floor(gl_FragCoord.xy) + tonemap.film.y;
      float grain = fract(52.9829189 * fract(dot(at, vec2(0.06711056, 0.00583715)))) +
                    fract(52.9829189 * fract(dot(at.yx + 47.0, vec2(0.06711056, 0.00583715)))) - 1.0;
      float lit = dot(color, vec3(0.2126, 0.7152, 0.0722));
      color = clamp(color + grain * tonemap.film.x * (1.0 - 0.6 * lit), 0.0, 1.0);
    }
    if (!encode) color = to_linear(color);
  } else if (encode) {
    color = to_srgb(color);
  }
  frag_color = vec4(color, 1.0);
}
