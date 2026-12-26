// The clouds' layer: how thick it is over a spot, from the noise in
// sky_noise's red (WorldNoiseData.sky), spread so that a share s of the sky
// lies above 1 - s. Included after a sampler2D sky_noise.

#ifndef CLOUDS_GLSL_
#define CLOUDS_GLSL_

// 0 (open sky) to 1 at [at] (metres on the ground plane, the layer moved
// and scaled by [place]: xy added, z per metre, w the threshold), its edges
// [soft] wide, read at level [level].
float cloud_at(vec2 at, vec4 place, float soft, float level) {
  float n = textureLod(sky_noise, at * place.z + place.xy, level).r;
  return smoothstep(place.w, place.w + soft, n);
}

#endif
