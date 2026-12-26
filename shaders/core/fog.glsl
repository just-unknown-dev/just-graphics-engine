// The frame's fog between the eye and a point: even, or thinning upward
// from where it lies thickest, and bright toward the sun. Included after
// frame.glsl.

#ifndef FOG_GLSL_
#define FOG_GLSL_

// The share of what is at [world] the fog hides.
float fog_share(vec3 world) {
  vec3 ray = world - frame.camera_position.xyz;
  float whole = length(ray);
  float d = max(whole - frame.fog_params.x, 0.0);
  float thin = frame.fog_params.y;
  if (thin > 0.0 && d > 0.0) {
    // Its thickness summed along the way (+Y is down).
    float x = thin * -ray.y / max(whole, 1e-4) * d;
    float mean = abs(x) < 1e-3 ? 1.0 - 0.5 * x : (1.0 - exp(-x)) / x;
    d *= exp(-clamp(thin * (frame.fog_params.z - frame.camera_position.y), -3.0, 40.0)) * mean;
  }
  return 1.0 - exp(-frame.fog.a * d);
}

// Its colour seen along [dir].
vec3 fog_color(vec3 dir) {
  if (frame.fog_params.w <= 0.0) return frame.fog.rgb;
  float facing = clamp(-dot(dir, normalize(frame.sun_direction.xyz)), 0.0, 1.0);
  float f2 = facing * facing;
  float f8 = f2 * f2 * f2 * f2;
  return frame.fog.rgb + frame.sun_color.rgb * (frame.fog_params.w * 0.08 * (f8 + 0.25 * f2));
}

#endif
