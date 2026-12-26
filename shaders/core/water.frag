#version 460 core

// Water's surface: the sky and the lights mirrored in it, what lies under
// it seen through its colour the shallower it is, and foam along the shore
// and on sharp crests. Blended premultiplied over the scene.

in vec3 v_world;
in vec2 v_flat;

#include "shaders/core/lighting.glsl"
#include "shaders/core/water.glsl"
#include "shaders/core/sky_map.glsl"

// WorldNoiseData.water: rg slopes, b height, a foam's lace.
uniform sampler2D water_noise;
// The air's light (sky_view.frag), where the sky is drawn from it.
uniform sampler2D sky_view;

out vec4 frag_color;

vec3 around(vec3 dir) {
  vec3 all = frame.ibl.z > 0.5 ? textureLod(environment_texture, dir, 0.0).rgb * frame.ibl.x : hemisphere(dir);
  if (frame.ibl.w <= 0.0) return all;
  // The clouds are in the surroundings only, spread over all of them.
  vec3 sky = textureLod(sky_view, sky_map(dir), 0.0).rgb * frame.ibl.w;
  return mix(sky, all, clamp(1.0 - frame.clouds.w, 0.0, 1.0));
}

// The picture's own way of reading a finer or coarser copy needs its
// neighbours to do the same, which Direct3D can't promise past a branch:
// how fast the water runs by, taken first, is given instead.
vec4 noise(vec2 at, vec4 run) { return textureGrad(water_noise, at, run.xy, run.zw); }

// The waves' slopes, up from the still water, and how much they bunch up.
vec3 waves(float away) {
  vec3 sum = vec3(0.0, 0.0, 1.0);
  int count = int(water.ripples.w);
  for (int i = 0; i < MAX_WAVES; i++) {
    if (i >= count) break;
    vec4 w = water.waves[i];
    // Too short to tell apart out there.
    float share = clamp(6.2832 / (w.z * away * 0.012) - 0.4, 0.0, 1.0);
    float a = dot(w.xy, v_flat) * w.z - water.motion[i].x;
    sum.xy += w.xy * (w.w * w.z * share * cos(a));
    sum.z -= water.motion[i].y * w.z * share * sin(a);
  }
  return sum;
}

// From below: the sky in a round window, beyond it the water's own dark.
vec4 from_below(vec3 n, vec3 v) {
  float c = -dot(n, v);
  float k = 1.0 - 1.33 * 1.33 * (1.0 - c * c);
  vec3 out_way = -v * 1.33 + n * (sqrt(max(k, 0.0)) - 1.33 * c);
  vec3 sky = around(normalize(vec3(out_way.x, min(out_way.y, -0.02), out_way.z)));
  vec3 color = mix(frame.fog.rgb, sky, smoothstep(0.0, 0.25, k) * 0.9);
  return vec4(finish(color, 1.0).rgb, 1.0);
}

vec4 from_above(vec3 n, vec3 v, float away, float bunch, vec4 run);

void main() {
  vec4 run = vec4(dFdx(v_flat), dFdy(v_flat));
  if (sliced_away()) discard;
  vec3 eye = frame.camera_position.xyz - v_world;
  float away = length(eye);
  vec3 v = eye / away;
  vec3 sum = waves(away);
  vec2 slope = sum.xy;
  float bunch = sum.z;
  vec2 uv = v_flat * water.ripples.y;
  float fine = clamp(1.0 - away / 350.0, 0.0, 1.0);
  vec4 r0 = noise(uv + water.drift.xy, run * water.ripples.y);
  vec4 r1 = noise(uv * 0.37 + water.drift.zw, run * (water.ripples.y * 0.37));
  slope += ((r0.xy - 0.5) * (0.4 + 0.6 * fine) + (r1.xy - 0.5)) * water.ripples.x;
  slope /= max(bunch, 0.35);
  vec3 n = normalize(vec3(-slope.x, -1.0, -slope.y));

  if (water.options.y > 0.5) {
    frag_color = from_below(n, v);
  } else {
    frag_color = from_above(n, v, away, bunch, run);
  }
}

vec4 from_above(vec3 n, vec3 v, float away, float bunch, vec4 run) {
  vec3 up = vec3(0.0, -1.0, 0.0);
  if (dot(n, v) < 0.02) n = normalize(n + v * (0.02 - dot(n, v) + 0.02));
  // How deep it is here, from how far off the frame before saw what lies
  // behind this point.
  float deep = 1e3;
  float path = 1e3;
  if (water.options.x > 0.5) {
    vec4 was = frame.previous_view_projection * vec4(v_world, 1.0);
    vec2 at = was.xy / max(was.w, 1e-3) * 0.5 + 0.5;
    if (was.w > 0.0 && all(greaterThan(at, vec2(0.0))) && all(lessThan(at, vec2(1.0)))) {
      ivec2 size = textureSize(contact_texture, 0);
      vec2 p = at * vec2(size) - 0.5;
      vec2 f = fract(p);
      ivec2 first = ivec2(floor(p));
      float depth = dot(frame.previous_forward, vec4(v_world, 1.0));
      float sum = 0.0;
      float weight = 0.0;
      for (int i = 0; i < 4; i++) {
        ivec2 o = ivec2(i & 1, i >> 1);
        float g = texelFetch(contact_texture, clamp(first + o, ivec2(0), size - 1), 0).g;
        // What stood before the water says nothing of it.
        if (g < depth - 0.05) continue;
        float w = (o.x == 0 ? 1.0 - f.x : f.x) * (o.y == 0 ? 1.0 - f.y : f.y) + 1e-3;
        sum += g * w;
        weight += w;
      }
      if (weight > 0.0) {
        path = max(sum / weight - depth, 0.0) * away / max(depth, 1e-3);
        deep = path * abs(v.y);
      }
    }
  }
  float clear = exp(-2.3 * path / max(water.body.a, 1e-3));
  // Light comes up through a thin crest.
  float thin = clamp((water.place.y - v_world.y) * 0.8, 0.0, 1.0);
  vec3 body = water.body.rgb * (1.0 + 0.6 * thin);

  float rough = clamp(water.ripples.z + away * 0.0004, 0.05, 0.4);
  // The lights and the body's own colour; the sky's mirror apart.
  Surface s = Surface(n, up, v, body * (1.0 - clear), vec3(0.02), rough);
  float view_depth = dot(v_world - frame.camera_position.xyz, frame.camera_forward.xyz);
  float sunny = 0.0;
  vec3 color = vec3(0.0);
  if (frame.sun_direction.w > 0.5) {
    vec3 l = -normalize(frame.sun_direction.xyz);
    sunny = sun_visibility(v_world, up, view_depth) * cloud_light(v_world);
    // Scattered in it, not off a flat face: the sun's height counts more
    // than the wave's slope.
    float facing = clamp(mix(dot(n, l), -l.y, 0.6), 0.0, 1.0);
    color += s.diffuse / PI * frame.sun_color.rgb * sunny * facing;
    vec3 h = normalize(v + l);
    float a = rough * rough;
    float n_l = clamp(dot(n, l), 0.0, 1.0);
    float glint = d_ggx(clamp(dot(n, h), 0.0, 1.0), a) * v_smith_ggx_correlated(abs(dot(n, v)) + 1e-5, n_l, a);
    color += min(glint * n_l, 60.0) * f_schlick(clamp(dot(l, h), 0.0, 1.0), s.f0) * frame.sun_color.rgb * sunny;
  }
  color += other_lights(s, view_depth);
  vec3 ambient = frame.ibl.z > 0.5 ? sh_irradiance(up) : hemisphere(up);
  color += s.diffuse * ambient;
  // Waves too small to see flatten the mirror's edge far off.
  float n_v = clamp(dot(n, v), 0.0, 1.0);
  float mirror = 0.02 + 0.98 * pow(1.0 - n_v, 5.0) / (1.0 + 12.0 * rough);
  vec3 r = reflect(-v, n);
  r.y = -abs(r.y) - 0.01;
  color += around(normalize(r)) * mirror;

  // Foam: along the shore, coming and going, and where crests fold.
  float amount = 0.0;
  if (water.foam.a > 0.0) {
    float lace = 0.6 * noise(v_flat * water.foam_shape.z + water.drift.xy * 0.5, run * water.foam_shape.z).a +
                 0.4 * noise(v_flat * water.foam_shape.z * 2.3 - water.drift.zw * 0.7, run * (water.foam_shape.z * 2.3)).a;
    if (deep < water.foam_shape.x) {
      float near = 1.0 - deep / water.foam_shape.x;
      float swash = 0.75 + 0.25 * sin(near * 9.0 + water.motion[0].x);
      amount = smoothstep(1.0 - near * swash, 1.15 - near * swash, lace + 0.25 * near);
    }
    float fold = clamp((water.foam_shape.y - bunch) * 2.5, 0.0, 1.0);
    amount = max(amount, fold * smoothstep(0.35, 0.8, lace));
    amount *= water.foam.a;
    vec3 white = water.foam.rgb * (frame.sun_color.rgb * sunny * clamp(-(-normalize(frame.sun_direction.xyz)).y, 0.0, 1.0) / PI + ambient);
    color = mix(color, white, amount);
  }
  float alpha = max(1.0 - clear * (1.0 - mirror), amount);
  // Where it is a film, it ends softly.
  if (water.options.x > 0.5) {
    float film = smoothstep(0.0, 0.06, deep);
    color *= film;
    alpha *= film;
  }
  return finish_over(color, alpha);
}
