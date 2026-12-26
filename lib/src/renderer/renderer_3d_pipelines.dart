import 'package:meta/meta.dart';

import '../assets/model_data.dart';
import '../gpu/gpu_formats.dart';
import '../gpu/pipeline_set.dart';
import 'instance_batch.dart';
import 'particle_draw.dart';
import 'projected_decal.dart';

// The pipelines and vertex layouts `Renderer3D` draws with: renderer
// plumbing, not exported.

const GpuVertexBufferLayout _vertices = GpuVertexBufferLayout(
  stride: VertexOffsets.stride,
  attributes: [
    GpuVertexAttribute(
      'position',
      GpuVertexFormat.float3,
      VertexOffsets.position,
    ),
    GpuVertexAttribute('normal', GpuVertexFormat.float3, VertexOffsets.normal),
    GpuVertexAttribute(
      'tangent',
      GpuVertexFormat.float4,
      VertexOffsets.tangent,
    ),
    GpuVertexAttribute('texcoord', GpuVertexFormat.float2, VertexOffsets.uv),
    GpuVertexAttribute('color', GpuVertexFormat.float4, VertexOffsets.color),
  ],
);

const GpuVertexBufferLayout _positions = GpuVertexBufferLayout(
  stride: VertexOffsets.stride,
  attributes: [
    GpuVertexAttribute(
      'position',
      GpuVertexFormat.float3,
      VertexOffsets.position,
    ),
  ],
);

/// Positions and texture coordinates: what an alpha-masked caster reads.
const GpuVertexBufferLayout _positionsUv = GpuVertexBufferLayout(
  stride: VertexOffsets.stride,
  attributes: [
    GpuVertexAttribute(
      'position',
      GpuVertexFormat.float3,
      VertexOffsets.position,
    ),
    GpuVertexAttribute('texcoord', GpuVertexFormat.float2, VertexOffsets.uv),
  ],
);

const GpuVertexBufferLayout _skin = GpuVertexBufferLayout(
  stride: kSkinFloats * 4,
  attributes: [
    GpuVertexAttribute('joints', GpuVertexFormat.float4, 0),
    GpuVertexAttribute('weights', GpuVertexFormat.float4, 16),
  ],
);

const List<GpuVertexAttribute> _model = [
  GpuVertexAttribute('model_0', GpuVertexFormat.float4, 0),
  GpuVertexAttribute('model_1', GpuVertexFormat.float4, 16),
  GpuVertexAttribute('model_2', GpuVertexFormat.float4, 32),
  GpuVertexAttribute('model_3', GpuVertexFormat.float4, 48),
];

const List<GpuVertexAttribute> _normalMatrix = [
  GpuVertexAttribute('normal_0', GpuVertexFormat.float4, 64),
  GpuVertexAttribute('normal_1', GpuVertexFormat.float4, 80),
  GpuVertexAttribute('normal_2', GpuVertexFormat.float4, 96),
];

const GpuVertexAttribute _paletteStart = GpuVertexAttribute(
  'skin',
  GpuVertexFormat.float4,
  112,
);

/// Floats per skinned instance: a static instance's
/// ([kBatchInstanceFloats]: a model matrix and a normal matrix), then where
/// its palette starts in the frame's joint texture.
@internal
const int kSkinnedInstanceFloats = 32;

const List<GpuVertexAttribute> _before = [
  GpuVertexAttribute('before_0', GpuVertexFormat.float4, 64),
  GpuVertexAttribute('before_1', GpuVertexFormat.float4, 80),
  GpuVertexAttribute('before_2', GpuVertexFormat.float4, 96),
  GpuVertexAttribute('before_3', GpuVertexFormat.float4, 112),
];

/// Floats per instance of the velocity pass: where it is and where it was.
@internal
const int kVelocityFloats = 32;

/// The same, then where its palettes (now, before) start.
@internal
const int kSkinnedVelocityFloats = 36;

const GpuVertexLayout _velocityLayout = GpuVertexLayout([
  _positions,
  GpuVertexBufferLayout(
    stride: kVelocityFloats * 4,
    perInstance: true,
    attributes: [..._model, ..._before],
  ),
]);

const GpuVertexLayout _velocitySkinnedLayout = GpuVertexLayout([
  _positions,
  _skin,
  GpuVertexBufferLayout(
    stride: kSkinnedVelocityFloats * 4,
    perInstance: true,
    attributes: [
      ..._model,
      ..._before,
      GpuVertexAttribute('skin', GpuVertexFormat.float4, 128),
    ],
  ),
]);

/// The vertex layout of every lit mesh: one vertex buffer
/// ([VertexOffsets]) and one per-instance buffer of a model matrix and a
/// normal matrix.
@internal
const GpuVertexLayout litLayout = GpuVertexLayout([
  _vertices,
  GpuVertexBufferLayout(
    stride: kBatchInstanceFloats * 4,
    perInstance: true,
    attributes: [..._model, ..._normalMatrix],
  ),
]);

/// Skinned lit meshes: vertices, joints and weights, then per instance the
/// matrices and the palette's first texel.
@internal
const GpuVertexLayout litSkinnedLayout = GpuVertexLayout([
  _vertices,
  _skin,
  GpuVertexBufferLayout(
    stride: kSkinnedInstanceFloats * 4,
    perInstance: true,
    attributes: [..._model, ..._normalMatrix, _paletteStart],
  ),
]);

const GpuVertexLayout _litSkinnedUniformLayout = GpuVertexLayout([
  _vertices,
  _skin,
  GpuVertexBufferLayout(
    stride: kSkinnedInstanceFloats * 4,
    perInstance: true,
    attributes: [..._model, ..._normalMatrix],
  ),
]);

/// Positions, then one model matrix per instance (of a lit instance's
/// buffer): shadow casters and lines.
const GpuVertexLayout _shadowLayout = GpuVertexLayout([
  _positions,
  GpuVertexBufferLayout(
    stride: kBatchInstanceFloats * 4,
    perInstance: true,
    attributes: _model,
  ),
]);

const GpuVertexLayout _shadowMaskedLayout = GpuVertexLayout([
  _positionsUv,
  GpuVertexBufferLayout(
    stride: kBatchInstanceFloats * 4,
    perInstance: true,
    attributes: _model,
  ),
]);

const GpuVertexLayout _shadowSkinnedLayout = GpuVertexLayout([
  _positions,
  _skin,
  GpuVertexBufferLayout(
    stride: kSkinnedInstanceFloats * 4,
    perInstance: true,
    attributes: [..._model, _paletteStart],
  ),
]);

const GpuVertexLayout _shadowSkinnedMaskedLayout = GpuVertexLayout([
  _positionsUv,
  _skin,
  GpuVertexBufferLayout(
    stride: kSkinnedInstanceFloats * 4,
    perInstance: true,
    attributes: [..._model, _paletteStart],
  ),
]);

const GpuVertexLayout _shadowSkinnedUniformLayout = GpuVertexLayout([
  _positions,
  _skin,
  GpuVertexBufferLayout(
    stride: kSkinnedInstanceFloats * 4,
    perInstance: true,
    attributes: _model,
  ),
]);

const GpuVertexLayout _shadowSkinnedUniformMaskedLayout = GpuVertexLayout([
  _positionsUv,
  _skin,
  GpuVertexBufferLayout(
    stride: kSkinnedInstanceFloats * 4,
    perInstance: true,
    attributes: _model,
  ),
]);

const GpuVertexLayout _fullscreenLayout = GpuVertexLayout([
  GpuVertexBufferLayout(
    stride: 8,
    attributes: [GpuVertexAttribute('position', GpuVertexFormat.float2, 0)],
  ),
]);

/// Particles: a quad's six corners, then one particle per instance
/// ([kParticleFloats] floats, see [ParticleDraw3D]).
const GpuVertexLayout _particleLayout = GpuVertexLayout([
  GpuVertexBufferLayout(
    stride: 8,
    attributes: [GpuVertexAttribute('corner', GpuVertexFormat.float2, 0)],
  ),
  GpuVertexBufferLayout(
    stride: kParticleFloats * 4,
    perInstance: true,
    attributes: [
      GpuVertexAttribute('center_width', GpuVertexFormat.float4, 0),
      GpuVertexAttribute('axis_height', GpuVertexFormat.float4, 16),
      GpuVertexAttribute('color', GpuVertexFormat.float4, 32),
      GpuVertexAttribute('uv_rect', GpuVertexFormat.float4, 48),
      GpuVertexAttribute('params', GpuVertexFormat.float4, 64),
    ],
  ),
]);

/// Rain: a drop's strip, then where each drop starts.
const GpuVertexLayout _rainLayout = GpuVertexLayout([
  GpuVertexBufferLayout(
    stride: 8,
    attributes: [GpuVertexAttribute('position', GpuVertexFormat.float2, 0)],
  ),
  GpuVertexBufferLayout(
    stride: 16,
    perInstance: true,
    attributes: [GpuVertexAttribute('seed', GpuVertexFormat.float4, 0)],
  ),
]);

/// Projected decals: a box's 36 corners (the unit cube, −0.5..0.5), then
/// one decal per instance ([kProjectedDecalFloats] floats, see
/// [ProjectedDecal3D.writeInto]).
const GpuVertexLayout _projectedDecalLayout = GpuVertexLayout([
  GpuVertexBufferLayout(
    stride: 12,
    attributes: [GpuVertexAttribute('corner', GpuVertexFormat.float3, 0)],
  ),
  GpuVertexBufferLayout(
    stride: kProjectedDecalFloats * 4,
    perInstance: true,
    attributes: [
      GpuVertexAttribute('box_0', GpuVertexFormat.float4, 0),
      GpuVertexAttribute('box_1', GpuVertexFormat.float4, 16),
      GpuVertexAttribute('box_2', GpuVertexFormat.float4, 32),
      GpuVertexAttribute('box_3', GpuVertexFormat.float4, 48),
      GpuVertexAttribute('inv_0', GpuVertexFormat.float4, 64),
      GpuVertexAttribute('inv_1', GpuVertexFormat.float4, 80),
      GpuVertexAttribute('inv_2', GpuVertexFormat.float4, 96),
      GpuVertexAttribute('uv_rect', GpuVertexFormat.float4, 112),
      GpuVertexAttribute('tint', GpuVertexFormat.float4, 128),
      GpuVertexAttribute('facing', GpuVertexFormat.float4, 144),
      GpuVertexAttribute('angles', GpuVertexFormat.float4, 160),
    ],
  ),
]);

/// Particle trails: a vertex each, built on the CPU (see
/// [ParticleRibbonDraw3D]).
const GpuVertexLayout _ribbonLayout = GpuVertexLayout([
  GpuVertexBufferLayout(
    stride: kRibbonVertexFloats * 4,
    attributes: [
      GpuVertexAttribute('position', GpuVertexFormat.float3, 0),
      GpuVertexAttribute('texcoord', GpuVertexFormat.float2, 12),
      GpuVertexAttribute('color', GpuVertexFormat.float4, 20),
    ],
  ),
]);

/// Impostors: a card's corners (positions), then a copy's model and normal
/// matrices (a batch's instances).
const GpuVertexLayout _impostorLayout = GpuVertexLayout([
  _positions,
  GpuVertexBufferLayout(
    stride: kBatchInstanceFloats * 4,
    perInstance: true,
    attributes: [..._model, ..._normalMatrix],
  ),
]);

/// Taking an impostor's pictures: a mesh's vertices but its tangents,
/// then a picture's matrix and the part's normal matrix per copy.
const GpuVertexLayout _impostorBakeLayout = GpuVertexLayout([
  GpuVertexBufferLayout(
    stride: VertexOffsets.stride,
    attributes: [
      GpuVertexAttribute(
        'position',
        GpuVertexFormat.float3,
        VertexOffsets.position,
      ),
      GpuVertexAttribute('normal', GpuVertexFormat.float3, VertexOffsets.normal),
      GpuVertexAttribute('texcoord', GpuVertexFormat.float2, VertexOffsets.uv),
      GpuVertexAttribute('color', GpuVertexFormat.float4, VertexOffsets.color),
    ],
  ),
  GpuVertexBufferLayout(
    stride: kBatchInstanceFloats * 4,
    perInstance: true,
    attributes: [..._model, ..._normalMatrix],
  ),
]);

/// The pipelines `Renderer3D` draws with.
@internal
abstract final class Renderer3DPipelines {
  /// Lit meshes.
  static const lit = PipelineSpec(
    'LitVertex',
    'LitFragment',
    layout: litLayout,
  );

  /// Skinned lit meshes, palettes in a texture.
  static const litSkinned = PipelineSpec(
    'LitSkinnedVertex',
    'LitFragment',
    layout: litSkinnedLayout,
  );

  /// Skinned lit meshes, palette in a uniform block.
  static const litSkinnedUniform = PipelineSpec(
    'LitSkinnedUniformVertex',
    'LitFragment',
    layout: _litSkinnedUniformLayout,
  );

  /// Shadow casters.
  static const shadow = PipelineSpec(
    'ShadowVertex',
    'ShadowFragment',
    layout: _shadowLayout,
  );

  /// Skinned shadow casters, palettes in a texture.
  static const shadowSkinned = PipelineSpec(
    'ShadowSkinnedVertex',
    'ShadowFragment',
    layout: _shadowSkinnedLayout,
  );

  /// Skinned shadow casters, palette in a uniform block.
  static const shadowSkinnedUniform = PipelineSpec(
    'ShadowSkinnedUniformVertex',
    'ShadowFragment',
    layout: _shadowSkinnedUniformLayout,
  );

  /// Alpha-masked shadow casters: cut out where their base colour's alpha
  /// is below the material's cutoff, as they are drawn.
  static const shadowMasked = PipelineSpec(
    'ShadowMaskedVertex',
    'ShadowMaskedFragment',
    layout: _shadowMaskedLayout,
  );

  /// Skinned alpha-masked casters, palettes in a texture.
  static const shadowSkinnedMasked = PipelineSpec(
    'ShadowSkinnedMaskedVertex',
    'ShadowMaskedFragment',
    layout: _shadowSkinnedMaskedLayout,
  );

  /// Skinned alpha-masked casters, palette in a uniform block.
  static const shadowSkinnedUniformMasked = PipelineSpec(
    'ShadowSkinnedUniformMaskedVertex',
    'ShadowMaskedFragment',
    layout: _shadowSkinnedUniformMaskedLayout,
  );

  /// As far as can be, over a square of a shadow atlas about to be drawn
  /// again.
  static const far = PipelineSpec(
    'FullscreenVertex',
    'FarFragment',
    layout: _fullscreenLayout,
  );

  /// The gradient sky.
  static const sky = PipelineSpec(
    'FullscreenVertex',
    'SkyFragment',
    layout: _fullscreenLayout,
  );

  /// HDR to the display.
  static const tonemap = PipelineSpec(
    'FullscreenVertex',
    'TonemapFragment',
    layout: _fullscreenLayout,
  );

  /// Bloom: bright pass and halving.
  static const bloomDown = PipelineSpec(
    'FullscreenVertex',
    'BloomDownFragment',
    layout: _fullscreenLayout,
  );

  /// Bloom: blurring back up.
  static const bloomUp = PipelineSpec(
    'FullscreenVertex',
    'BloomUpFragment',
    layout: _fullscreenLayout,
  );

  /// Edge smoothing after tonemapping.
  static const fxaa = PipelineSpec(
    'FullscreenVertex',
    'FxaaFragment',
    layout: _fullscreenLayout,
  );

  /// Lines over the scene: edges for a wireframe or a highlight. Reads the
  /// same buffers a shadow draw does (positions, model matrices).
  static const wire = PipelineSpec(
    'WireVertex',
    'ColorFragment',
    layout: _shadowLayout,
  );

  /// A skinned mesh's edges, posed: palettes in a texture.
  static const wireSkinned = PipelineSpec(
    'WireSkinnedVertex',
    'ColorFragment',
    layout: _shadowSkinnedLayout,
  );

  /// A skinned mesh's edges, posed: palette in a uniform block.
  static const wireSkinnedUniform = PipelineSpec(
    'WireSkinnedUniformVertex',
    'ColorFragment',
    layout: _shadowSkinnedUniformLayout,
  );

  /// Particles: quads from their instance data, premultiplied.
  static const particle = PipelineSpec(
    'ParticleVertex',
    'ParticleFragment',
    layout: _particleLayout,
  );

  /// Particle trails: strips built on the CPU, drawn as particles are.
  static const ribbon = PipelineSpec(
    'RibbonVertex',
    'ParticleFragment',
    layout: _ribbonLayout,
  );

  /// Projected decals: boxes over the scene, multiplied into what lies in
  /// them.
  static const projectedDecal = PipelineSpec(
    'ProjectedDecalVertex',
    'ProjectedDecalFragment',
    layout: _projectedDecalLayout,
  );

  /// Impostors: a card turned to the camera, showing the model's three
  /// nearest pictures blended, lit as lit meshes are.
  static const impostor = PipelineSpec(
    'ImpostorVertex',
    'ImpostorFragment',
    layout: _impostorLayout,
  );

  /// Taking an impostor's pictures: a model's parts into the atlas.
  static const impostorBake = PipelineSpec(
    'ImpostorBakeVertex',
    'ImpostorBakeFragment',
    layout: _impostorBakeLayout,
  );

  /// Contact shade, at half size.
  static const contactShade = PipelineSpec(
    'FullscreenVertex',
    'ContactShadeFragment',
    layout: _fullscreenLayout,
  );

  /// Contact shade evened out.
  static const contactBlur = PipelineSpec(
    'FullscreenVertex',
    'ContactBlurFragment',
    layout: _fullscreenLayout,
  );

  /// The scene laid over the frames before.
  static const temporal = PipelineSpec(
    'FullscreenVertex',
    'TemporalFragment',
    layout: _fullscreenLayout,
  );

  /// The picture smeared along its movement.
  static const motionBlur = PipelineSpec(
    'FullscreenVertex',
    'MotionBlurFragment',
    layout: _fullscreenLayout,
  );

  /// Depth of field: the picture halved.
  static const focusDown = PipelineSpec(
    'FullscreenVertex',
    'FocusDownFragment',
    layout: _fullscreenLayout,
  );

  /// Depth of field: the blur.
  static const focusBlur = PipelineSpec(
    'FullscreenVertex',
    'FocusBlurFragment',
    layout: _fullscreenLayout,
  );

  /// Depth of field: laid over the sharp picture.
  static const focusMix = PipelineSpec(
    'FullscreenVertex',
    'FocusMixFragment',
    layout: _fullscreenLayout,
  );

  /// How bright the picture is, in a few cells.
  static const luminance = PipelineSpec(
    'FullscreenVertex',
    'LuminanceFragment',
    layout: _fullscreenLayout,
  );

  /// The exposure an eye would have.
  static const exposure = PipelineSpec(
    'FullscreenVertex',
    'ExposureFragment',
    layout: _fullscreenLayout,
  );

  /// How things that move by themselves moved.
  static const velocity = PipelineSpec(
    'VelocityVertex',
    'VelocityFragment',
    layout: _velocityLayout,
  );

  /// The same for skinned ones, palettes in a texture.
  static const velocitySkinned = PipelineSpec(
    'VelocitySkinnedVertex',
    'VelocityFragment',
    layout: _velocitySkinnedLayout,
  );

  /// The sky as the air makes it, all round.
  static const skyView = PipelineSpec(
    'FullscreenVertex',
    'SkyViewFragment',
    layout: _fullscreenLayout,
  );

  /// How far off what the scene shows is, kept for the next frame's water.
  static const sceneDepth = PipelineSpec(
    'FullscreenVertex',
    'SceneDepthFragment',
    layout: _fullscreenLayout,
  );

  /// Rain and snow: a strip a drop.
  static const rain = PipelineSpec(
    'RainVertex',
    'RainFragment',
    layout: _rainLayout,
  );

  /// Water: a sheet of points its vertex shader lays over it.
  static const water = PipelineSpec(
    'WaterVertex',
    'WaterFragment',
    layout: _fullscreenLayout,
  );

  /// All of them.
  static const all = [
    lit,
    litSkinned,
    litSkinnedUniform,
    shadow,
    shadowSkinned,
    shadowSkinnedUniform,
    shadowMasked,
    shadowSkinnedMasked,
    shadowSkinnedUniformMasked,
    far,
    sky,
    tonemap,
    bloomDown,
    bloomUp,
    fxaa,
    wire,
    wireSkinned,
    wireSkinnedUniform,
    particle,
    ribbon,
    projectedDecal,
    impostor,
    impostorBake,
    contactShade,
    contactBlur,
    temporal,
    motionBlur,
    focusDown,
    focusBlur,
    focusMix,
    luminance,
    exposure,
    velocity,
    velocitySkinned,
    skyView,
    sceneDepth,
    rain,
    water,
  ];
}
