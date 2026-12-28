import '../gpu/backends/null_gpu_device.dart';

/// The renderer's shaders' uniform blocks as reflection reports them, for a
/// [NullGpuDevice] standing in for a GPU: `NullGpuDevice(shaders:
/// rendererNullShaders)` can create a `Renderer3D`, which then runs its
/// whole CPU side (culling, sorting, batching, uniform packing) and draws
/// nothing. A GPU test checks these against the real reflection.
final Map<String, Map<String, NullUniformBlock>> rendererNullShaders = {
  'LitVertex': {'Frame': _frame},
  'LitSkinnedVertex': {'Frame': _frame},
  'LitSkinnedUniformVertex': {'Frame': _frame, 'Skin': _skin},
  'LitFragment': {
    'Frame': _frame,
    'Lights': _lights,
    'Material': _material,
  },
  'ShadowVertex': {'Shadow': _shadow},
  'ShadowSkinnedVertex': {'Shadow': _shadowSkinned},
  'ShadowSkinnedUniformVertex': {'Shadow': _shadowSkinned, 'Skin': _skin},
  'ShadowFragment': const {},
  'ShadowMaskedVertex': {'Shadow': _shadow},
  'ShadowSkinnedMaskedVertex': {'Shadow': _shadowSkinned},
  'ShadowSkinnedUniformMaskedVertex': {'Shadow': _shadowSkinned, 'Skin': _skin},
  'ShadowMaskedFragment': {
    'ShadowMask': const NullUniformBlock('ShadowMask', 32, {
      'uv_transform': 0,
      'options': 16,
    }),
  },
  'FarFragment': const {},
  'FullscreenVertex': const {},
  'SkyFragment': {
    'Sky': const NullUniformBlock('Sky', 384, {
      'inverse_view_projection': 0,
      'camera_position': 64,
      'zenith': 80,
      'horizon': 96,
      'ground': 112,
      'options': 128,
      'fog': 144,
      'skybox': 160,
      'fog_shape': 176,
      'sun': 192,
      'sun_light': 208,
      'moon': 224,
      'moon_light': 240,
      'night': 256,
      'star_turn': 272,
      'clouds': 288,
      'cloud_shape': 304,
      'cloud_sun': 320,
      'cloud_way': 336,
      'cloud_sky': 352,
    }),
  },
  'TonemapFragment': {
    'Tonemap': const NullUniformBlock('Tonemap', 112, {
      'options': 0,
      'balance': 16,
      'lift': 32,
      'gamma': 48,
      'gain': 64,
      'lens': 80,
      'film': 96,
    }),
  },
  'BloomDownFragment': {
    'BloomDown': const NullUniformBlock('BloomDown', 32, {
      'texel': 0,
      'options': 16,
    }),
  },
  'BloomUpFragment': {
    'BloomUp': const NullUniformBlock('BloomUp', 32, {
      'texel': 0,
      'options': 16,
    }),
  },
  'FxaaFragment': {
    'Fxaa': const NullUniformBlock('Fxaa', 16, {'texel': 0}),
  },
  'WireVertex': {'Overlay': _overlay},
  'WireSkinnedVertex': {'Overlay': _overlay},
  'WireSkinnedUniformVertex': {'Overlay': _overlay, 'Skin': _skin},
  'ColorFragment': const {},
  'ParticleVertex': {'Frame': _frame, 'Particles': _particles},
  'ParticleFragment': {'Frame': _frame, 'Particles': _particles},
  'RibbonVertex': {'Frame': _frame},
  'ProjectedDecalVertex': {'ProjectedDecals': _projectedDecals},
  'ProjectedDecalFragment': {'ProjectedDecals': _projectedDecals},
  'ImpostorVertex': {'Frame': _frame, 'Impostor': _impostor},
  'ImpostorFragment': {
    'Frame': _frame,
    'Lights': _lights,
    'Impostor': _impostor,
  },
  'ImpostorBakeVertex': const {},
  'ImpostorBakeFragment': {
    'Material': _material,
    'Bake': const NullUniformBlock('Bake', 16, {'mode': 0}),
  },
  'ContactShadeFragment': {
    'ContactShade': const NullUniformBlock('ContactShade', 64, {
      'lens': 0,
      'lens_offset': 16,
      'size': 32,
      'options': 48,
    }),
  },
  'ContactBlurFragment': const {},
  'VelocityVertex': {'Velocity': _velocity},
  'VelocitySkinnedVertex': {'Velocity': _velocity},
  'VelocityFragment': const {},
  'TemporalFragment': {
    'Motion': _motion,
    'Temporal': const NullUniformBlock('Temporal', 48, {
      'size': 0,
      'options': 16,
      'jitter': 32,
    }),
  },
  'MotionBlurFragment': {
    'Motion': _motion,
    'MotionBlur': const NullUniformBlock('MotionBlur', 32, {
      'options': 0,
      'size': 16,
    }),
  },
  'FocusDownFragment': {'Focus': _focus},
  'FocusBlurFragment': {'Focus': _focus},
  'FocusMixFragment': {'Focus': _focus},
  'LuminanceFragment': const {},
  'ExposureFragment': {
    'Exposure': const NullUniformBlock('Exposure', 32, {
      'range': 0,
      'speed': 16,
    }),
  },
  'SkyViewFragment': {
    'SkyView': const NullUniformBlock('SkyView', 64, {
      'sun': 0,
      'sun_light': 16,
      'moon': 32,
      'moon_light': 48,
    }),
  },
  'SceneDepthFragment': const {},
  'RainVertex': {
    'Frame': _frame,
    'Rain': const NullUniformBlock('Rain', 64, {
      'box': 0,
      'moved': 16,
      'way': 32,
      'color': 48,
    }),
  },
  'RainFragment': {
    'Frame': _frame,
    'Drops': const NullUniformBlock('Drops', 16, {'options': 0}),
  },
  'SplashVertex': {
    'Frame': _frame,
    'Splash': const NullUniformBlock('Splash', 48, {
      'box': 0,
      'moved': 16,
      'color': 32,
    }),
  },
  'SplashFragment': {'Frame': _frame},
  'WaterVertex': {'Frame': _frame, 'Water': _water},
  'WaterFragment': {'Frame': _frame, 'Lights': _lights, 'Water': _water},
};

const _water = NullUniformBlock('Water', 384, {
  'place': 0,
  'shape': 16,
  'waves': 32,
  'motion': 160,
  'body': 288,
  'foam': 304,
  'foam_shape': 320,
  'ripples': 336,
  'drift': 352,
  'options': 368,
});

const _motion = NullUniformBlock('Motion', 128, {
  'lens': 0,
  'lens_offset': 16,
  'reproject': 32,
  'options': 96,
});

const _velocity = NullUniformBlock('Velocity', 256, {
  'view_projection': 0,
  'now': 64,
  'before': 128,
  'depth': 192,
});

const _focus = NullUniformBlock('Focus', 32, {'range': 0, 'blur': 16});

const _impostor = NullUniformBlock('Impostor', 48, {
  'params': 0,
  'centre': 16,
  'tint': 32,
});

const _projectedDecals = NullUniformBlock('ProjectedDecals', 192, {
  'view_projection': 0,
  'inverse_view_projection': 64,
  'options': 128,
  'depth': 144,
});

const _particles = NullUniformBlock('Particles', 48, {
  'camera_right': 0,
  'camera_y': 16,
  'options': 32,
});

const _frame = NullUniformBlock('Frame', 1024, {
  'view_projection': 0,
  'camera_position': 64,
  'sun_direction': 80,
  'sun_color': 96,
  'ambient_sky': 112,
  'ambient_ground': 128,
  'options': 144,
  'cascade_projection': 160,
  'cascade_split': 416,
  'cascade_offset': 432,
  'cascade_bias': 448,
  'cascade_width': 464,
  'cascade_depth': 480,
  'cascade_map': 496,
  'shadow': 512,
  'shadow_fade': 528,
  'fog': 544,
  'fog_params': 560,
  'camera_forward': 576,
  'ibl': 592,
  'sh': 608,
  'previous_view_projection': 752,
  'previous_forward': 816,
  'look': 832,
  'clip_plane': 848,
  'clouds': 864,
  'cloud_shadow': 880,
  'wet': 896,
  'cover_map': 912,
  'wind': 928,
  'rain': 944,
  'rain_shape': 960,
});

const _shadow = NullUniformBlock('Shadow', 128, {
  'light_view_projection': 0,
  'depth': 64,
  'wind': 80,
});

// A skinned mesh does not sway.
const _shadowSkinned = NullUniformBlock('Shadow', 128, {
  'light_view_projection': 0,
  'depth': 64,
});

const _lights = NullUniformBlock('Lights', 592, {
  'count': 0,
  'slices': 16,
  'clip_x': 32,
  'clip_y': 48,
  'clip_w': 64,
  'position_range': 80,
  'color': 208,
  'direction': 336,
  'cone': 464,
});

const _material = NullUniformBlock('Material', 112, {
  'base_color': 0,
  'emissive': 16,
  'params': 32,
  'flags': 48,
  'uv_transform': 64,
  'uv_rotation': 80,
  'layers': 96,
});

const _skin = NullUniformBlock('Skin', 3072, {'rows': 0});

const _overlay = NullUniformBlock('Overlay', 128, {
  'view_projection': 0,
  'color': 64,
  'options': 80,
});
