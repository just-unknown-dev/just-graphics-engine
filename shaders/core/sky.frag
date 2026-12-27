#version 460 core

// What is behind everything: a gradient, the air lit by the sun and moon
// (sky_view.frag's picture) with their discs and the stars, or a skybox;
// then the clouds over it, and the fog the scene fades to. Drawn at the
// far plane, only where no geometry wrote depth. +Y is down in the engine,
// so "up" is -Y.

in vec2 v_clip;
in vec2 v_texcoord;

uniform Sky {
  mat4 inverse_view_projection;  // of the flipped view-projection
  vec4 camera_position;
  vec4 zenith;
  vec4 horizon;
  vec4 ground;
  vec4 options;                  // x: exposure, y: 1 = tonemapped sRGB, z: seconds
  vec4 fog;                      // rgb: fog colour; a: how much the horizon fogs
  vec4 skybox;                   // x: 1 = draw the environment map, 2 = the air, y: its level (blur), z: the alpha
  vec4 fog_shape;                // x: what fog that thins upward hides straight up (0: even fog), y: how the sun shows in it
  vec4 sun;                      // xyz: toward it; w: cosine of its radius
  vec4 sun_light;                // rgb: its disc's light; a: the sky's brightness
  vec4 moon;                     // xyz: toward it; w: its radius (0: none)
  vec4 moon_light;               // rgb: its lit face's light; a: how bright the stars are
  vec4 night;                    // rgb: what glows without a sun
  vec4 star_turn;                // the stars' turning (a quaternion)
  vec4 clouds;                   // the layer: xy added, z per metre, w its threshold (1 or more: none)
  vec4 cloud_shape;              // x: metres up, y: how soft its edges are, z: how deep it is, metres, w: how dense
  vec4 cloud_sun;                // rgb: the light shining on it
  vec4 cloud_way;                // xyz: toward that light; w: how much of the sky high wisps cover
  vec4 cloud_sky;                // rgb: the light from the rest of the sky; w: steps through it
} sky;

// The surroundings, when there is a skybox.
uniform samplerCube environment_texture;
// The air's light (sky_view.frag).
uniform sampler2D sky_view;
// WorldNoiseData.sky.
uniform sampler2D sky_noise;

out vec4 frag_color;

#include "shaders/core/sky_map.glsl"
#include "shaders/core/clouds.glsl"

vec3 aces(vec3 x) {
  return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);
}

vec3 to_srgb(vec3 linear) {
  return mix(linear * 12.92, 1.055 * pow(linear, vec3(1.0 / 2.4)) - 0.055,
             step(vec3(0.0031308), linear));
}

float hash(vec3 p) {
  p = fract(p * vec3(0.1031, 0.1130, 0.0973));
  p += dot(p, p.yzx + 33.33);
  return fract((p.x + p.y) * p.z);
}

// One star at most in each cell of a grid the sky passes through, as wide
// as a pixel or so.
vec3 stars(vec3 dir, float pixel) {
  vec4 q = sky.star_turn;
  dir += 2.0 * cross(q.xyz, cross(q.xyz, dir) + q.w * dir);
  const float cells = 70.0;
  vec3 cell = floor(dir * cells);
  float seed = hash(cell);
  if (seed < 0.8) return vec3(0.0);
  vec3 at = normalize(cell + 0.25 + 0.5 * vec3(hash(cell + 7.1), hash(cell + 3.7), hash(cell + 5.3)));
  // Only where all of it lies in its cell, or it would be cut off.
  vec3 inside = abs(at * cells - cell - 0.5);
  if (max(inside.x, max(inside.y, inside.z)) > 0.36) return vec3(0.0);
  float off = length(dir - at);
  float size = clamp(pixel * 0.7, 0.0006, 0.0016);
  float bright = pow(hash(cell + 11.9), 7.0) * 1.4 + 0.012;
  float glint = 0.8 + 0.2 * sin(sky.options.z * (2.0 + 5.0 * hash(cell + 2.2)) + seed * 40.0);
  vec3 tint = mix(vec3(1.0, 0.82, 0.65), vec3(0.72, 0.84, 1.0), hash(cell + 9.4));
  // Dimmed as it is spread over a pixel wider than it is.
  return tint * (bright * glint * exp(-off * off / (size * size)) * min(1.0, 0.0009 / size));
}

// The moon's face, lit from where the sun really is.
vec3 moon_disc(vec3 dir, out float cover) {
  cover = 0.0;
  float radius = sky.moon.w;
  if (radius <= 0.0 || dot(dir, sky.moon.xyz) < cos(radius)) return vec3(0.0);
  vec3 side = normalize(cross(sky.moon.xyz, abs(sky.moon.y) > 0.99 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0)));
  vec3 over = cross(side, sky.moon.xyz);
  vec2 p = vec2(dot(dir, side), dot(dir, over)) / sin(radius);
  float r2 = dot(p, p);
  if (r2 >= 1.0) return vec3(0.0);
  vec3 n = side * p.x + over * p.y - sky.moon.xyz * sqrt(1.0 - r2);
  float lit = clamp(dot(n, sky.sun.xyz) * 1.6, 0.0, 1.0);
  float seas = textureLod(sky_noise, p * 0.12 + 0.4, 1.0).a;
  cover = 1.0 - smoothstep(0.92, 1.0, r2);
  return sky.moon_light.rgb * (lit * (0.55 + 0.45 * seas) + 0.012);
}

// How much more cloud than none there has to be for some of it to be at
// [h], from the layer's underside (0) to its top (1): lumps narrow as they
// rise, and round off below.
float cloud_shape(float h) {
  float below = max(1.0 - h * 4.5, 0.0);
  return 0.32 * h * h + 0.11 * below * below;
}

// What a way through the cloud meets on average, 0 to 1, where the cloud
// goes evenly from [a] to [b] over its edge, and is whole at [soft]: with
// so much between two reads known, their steps don't show.
float cloud_between(float a, float b, float soft) {
  vec2 d = vec2(a, b);
  vec2 whole = max(d - soft, 0.0);
  vec2 sum = max(d, 0.0);
  sum = (sum * sum - whole * whole) / (2.0 * soft);
  float far = b - a;
  return abs(far) < 1e-3 ? clamp((a + b) * 0.5 / soft, 0.0, 1.0) : clamp((sum.y - sum.x) / far, 0.0, 1.0);
}

// Lays the clouds over [color] along [dir].
vec3 clouded(vec3 color, vec3 dir, float up) {
  // High wisps first, far behind.
  float wisps = sky.cloud_way.w;
  float height = sky.cloud_shape.x;
  float facing = dot(dir, sky.cloud_way.xyz);
  // Light goes on through a cloud more than back out of it.
  float ahead = 0.35 + 0.65 * pow(max(facing, 0.0), 4.0);
  // Where a way up at [up] meets a layer: the Earth is round, so it does
  // even near the horizon.
  const float earth = 6.36e6;
  float rise = earth * up;
  vec2 across = dir.xz;
  float fade = smoothstep(0.0, 0.07, up);
  if (fade <= 0.0) return color;
  if (wisps > 0.0) {
    float far = height * 4.0;
    float t = (2.0 * earth * far + far * far) / (rise + sqrt(rise * rise + 2.0 * earth * far + far * far));
    vec2 uv = (sky.camera_position.xz + across * t) * sky.clouds.z * 0.23 + sky.clouds.xy * 0.4;
    float w = smoothstep(1.0 - wisps, 1.6 - wisps, textureLod(sky_noise, uv, 0.0).b) * 0.55 * fade;
    color = mix(color, sky.cloud_sun.rgb * (0.10 + 0.25 * ahead) + sky.cloud_sky.rgb, w);
  }
  if (sky.clouds.w >= 1.0) return color;
  float t0 = (2.0 * earth * height + height * height) /
             (rise + sqrt(rise * rise + 2.0 * earth * height + height * height));
  // Through the layer, bottom to top: its lumps narrow as they rise.
  int steps = int(sky.cloud_sky.w);
  float deep = sky.cloud_shape.z;
  float slant = min(1.0 / max(up, 0.12), 3.0);
  float left = 1.0;
  vec3 sum = vec3(0.0);
  // The further each step goes, the softer what it meets, or the steps
  // would show.
  float level = clamp(log2(t0 / 9000.0) + 0.5 * log2(slant), 0.0, 4.0);
  float soft = sky.cloud_shape.y + 0.06 * (slant - 1.0);
  // Steps begun elsewhere in every pixel show no layers.
  float start = 0.25 + 0.5 * fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
  vec2 to_sun = sky.cloud_way.xz / max(-sky.cloud_way.y, 0.25) * deep * 0.35;
  vec4 place = sky.clouds;
  float density = sky.cloud_shape.w;
  // What light the sky gives them has some of the blue behind them.
  float grey = dot(sky.cloud_sky.rgb, vec3(0.2126, 0.7152, 0.0722));
  vec3 behind = min(color / max(dot(color, vec3(0.2126, 0.7152, 0.0722)), 1e-4), vec3(3.0));
  vec3 from_sky = mix(sky.cloud_sky.rgb, behind * grey, 0.35);
  vec2 at = sky.camera_position.xz + across * t0;
  vec2 along = across * (deep * slant);
  float h = 0.0;
  float over = textureLod(sky_noise, at * place.z + place.xy, level).r - place.w;
  float before = over - cloud_shape(0.0);
  for (int i = 0; i < 16; i++) {
    if (i >= steps || left < 0.06) break;
    float next = min((float(i) + start) / (float(steps) - 0.5), 1.0);
    vec2 there = at + along * next;
    float now = textureLod(sky_noise, there * place.z + place.xy, level).r - place.w - cloud_shape(next);
    float n = cloud_between(before, now, soft);
    float mid = (h + next) * 0.5;
    float part = next - h;
    before = now;
    h = next;
    if (n <= 0.0) continue;
    vec2 here = at + along * mid;
    // Its edges frayed.
    // Not the same all the way up, or its lumps would be columns.
    vec2 wind = abs(fract(mid * 1.4 + vec2(0.0, 0.25)) - 0.5);
    vec2 fine = here * place.z * 5.3 + place.xy * 6.0 + wind * 0.2;
    float frayed = textureLod(sky_noise, fine, level + 1.0).g;
    n = clamp(n - (1.0 - frayed) * 0.45 * (1.0 - n), 0.0, 1.0);
    float taken = 1.0 - exp(-n * density * slant * part * 7.0);
    // How much cloud the sun's light comes through to here: as deep as it
    // is heaped, with lumps.
    float heaped = textureLod(sky_noise, (here + to_sun * (1.0 - mid)) * place.z + place.xy, level + 0.5).r - place.w;
    heaped = max(heaped + (frayed - 0.5) * 0.30, 0.0);
    float top = min(sqrt(heaped / 0.32), 1.0);
    float through = max(top - mid, 0.0) * (0.55 + 1.4 * heaped) * (0.88 + 0.24 * frayed) * density;
    // Straight through, and what is thrown about in it.
    vec3 passed = exp(-through * vec3(3.0, 1.9, 0.7));
    float sunny = 0.90 * ahead * passed.x + 0.36 * passed.y + 0.10 / (1.0 + through);
    float open = (0.34 + 0.66 * mid) * (0.42 + 0.58 * passed.z);
    vec3 light = sky.cloud_sun.rgb * sunny + from_sky * open;
    sum += light * taken * left;
    left *= 1.0 - taken;
  }
  // What is all but solid is.
  if (left < 0.06) {
    sum /= 1.0 - left;
    left = 0.0;
  }
  // Far ones go into the air before them.
  float haze = exp(-t0 / 60000.0) * fade;
  return mix(color, color * left + sum, haze);
}

void main() {
  vec4 far_point = sky.inverse_view_projection * vec4(v_clip, 0.0, 1.0);
  vec3 dir = normalize(far_point.xyz / far_point.w - sky.camera_position.xyz);
  float up = -dir.y;
  vec3 color;
  if (sky.skybox.x > 1.5) {
    // Below the horizon lies whatever the scene's own ground ends at: its
    // haze, darker the nearer.
    vec3 over = up < 0.0015 ? normalize(vec3(dir.x, -0.0015, dir.z)) : dir;
    color = (texture(sky_view, sky_map(over)).rgb * sky.sun_light.a + sky.night.rgb) *
            mix(1.0, 0.3, smoothstep(0.0, 0.5, -up));
    float pixel = length(fwidth(dir));
    if (up > -0.02) {
      float above = smoothstep(-0.02, 0.02, up);
      // The brighter the sky, the fewer stars.
      float dark = clamp(1.0 - dot(color, vec3(8.0)), 0.0, 1.0);
      float cover;
      vec3 disc = moon_disc(dir, cover);
      if (sky.moon_light.a > 0.0 && dark > 0.0) {
        color += stars(dir, pixel) * (sky.moon_light.a * dark * above * smoothstep(0.0, 0.25, up) * (1.0 - cover));
      }
      color += disc * cover * above;
      float edge = max(pixel * 0.5, 1e-5);
      float round_it = acos(clamp(dot(dir, sky.sun.xyz), -1.0, 1.0)) - acos(sky.sun.w);
      float seen = 1.0 - smoothstep(-edge, edge, round_it);
      color += sky.sun_light.rgb * (seen * above);
    }
  } else if (sky.skybox.x > 0.5) {
    color = textureLod(environment_texture, dir, sky.skybox.y).rgb;
  } else {
    color = up >= 0.0
        ? mix(sky.horizon.rgb, sky.zenith.rgb, pow(up, 0.6))
        : mix(sky.horizon.rgb, sky.ground.rgb, pow(-up, 0.4));
  }
  if (up > 0.0 && (sky.clouds.w < 1.0 || sky.cloud_way.w > 0.0)) color = clouded(color, dir, up);
  // The horizon disappears into the fog the scene fades to.
  float hidden = sky.fog_shape.x > 0.0
      ? sky.fog.a * (up > 0.0 ? 1.0 - exp(-sky.fog_shape.x / max(up, 1e-3)) : 1.0)
      : sky.fog.a * (1.0 - smoothstep(0.0, 0.3, abs(up)));
  if (hidden > 0.0) {
    vec3 fog = sky.fog.rgb;
    if (sky.fog_shape.y > 0.0) {
      float f = clamp(dot(dir, sky.cloud_way.xyz), 0.0, 1.0);
      float f2 = f * f;
      fog += sky.cloud_sun.rgb * (sky.fog_shape.y * 0.08 * (f2 * f2 * f2 * f2 + 0.25 * f2));
    }
    color = mix(color, fog, hidden);
  }
  color *= sky.options.x;
  if (sky.options.y > 0.5) color = to_srgb(aces(color));
  frag_color = vec4(color, sky.skybox.z);
}
