import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:just_dart/just_dart.dart';
import 'package:meta/meta.dart' show internal;

import '../assets/atmosphere.dart';
import '../assets/model_data.dart';
import '../assets/decal_atlas.dart';
import '../assets/particle_atlas.dart';
import '../assets/world_noise.dart';
import '../gpu/gl_context_gate.dart';
import '../gpu/gpu.dart';
import '../gpu/read_back.dart';
import 'aabb_tree.dart';
import 'batch_lod.dart';
import 'gpu_model.dart';
import 'texture_streaming.dart';
import 'impostor.dart';
import 'instance_batch.dart';
import 'light_grid.dart';
import 'lighting_3d.dart';
import 'lod_group.dart';
import 'look_settings.dart';
import 'occlusion.dart';
import 'overlay_draw.dart';
import 'particle_draw.dart';
import 'projected_decal.dart';
import 'render_3d_scene.dart';
import 'render_3d_view.dart';
import 'renderer_3d_pipelines.dart';
import 'skinning.dart';
import 'sun_shadows.dart';
import 'water.dart';
import 'world_settings.dart';

part 'batch_draws.dart';
part 'draw_lists.dart';
part 'draw_queue.dart';
part 'editor_lines.dart';
part 'frame_uniforms.dart';
part 'impostor_bake.dart';
part 'joint_palettes.dart';
part 'light_pass.dart';
part 'light_shadows.dart';
part 'look_pass.dart';
part 'occlusion_pass.dart';
part 'scene_index.dart';
part 'particle_pass.dart';
part 'post_process_3d.dart';
part 'projected_decal_pass.dart';
part 'shadow_pass.dart';
part 'velocity_pass.dart';
part 'view_past.dart';
part 'world_pass.dart';

/// How the renderer draws the scene: as it looks, flat-lit to read shapes
/// by, or as lines only.
enum Render3DViewMode {
  /// Lit, shadowed, as the game draws it.
  lit,

  /// Colours only, shaded a little by facing so shapes read: no lights or
  /// shadows.
  unlit,

  /// Every edge, nothing filled.
  wireframe,
}

/// The glow around bright things (HDR only).
final class BloomSettings {
  /// Whether it is drawn. Off by default: it costs a chain of small passes.
  bool enabled = false;

  /// How bright (linear, before exposure) light must be to glow.
  double threshold = 1.0;

  /// How gently light past the threshold starts to glow, 0..1.
  double knee = 0.5;

  /// How strong the glow is.
  double intensity = 0.6;

  /// How many halvings the blur goes through (how wide it spreads), 1..8.
  int levels = 5;
}

/// Hears what a frame's drawing is at, piece within piece: a profiler, set
/// as [Renderer3D.trace].
abstract interface class RenderTrace {
  /// [name] begins, inside whatever has begun and not ended.
  void begin(String name);

  /// What began last ends. A frame that fails leaves pieces open.
  void end();
}

/// What the last frame did.
final class Render3DStats {
  /// Draw calls issued, the shadow pass's included.
  int drawCalls = 0;

  /// Draw calls of the shadow pass.
  int shadowDrawCalls = 0;

  /// Draw calls that tell how things moved ([TemporalSettings.objects],
  /// motion blur).
  int velocityDrawCalls = 0;

  /// Instances drawn.
  int instances = 0;

  /// Of [instances], how many were skinned.
  int skinnedInstances = 0;

  /// Instances drawn into the shadow map.
  int shadowCasters = 0;

  /// Triangles drawn (not counting the shadow pass).
  int triangles = 0;

  /// Instances skipped by frustum culling.
  int culled = 0;

  /// Instance batches drawn (each one call, its instances counted in
  /// [instances]).
  int batches = 0;

  /// Point and spot lights used.
  int lights = 0;

  /// How many times a light was left out of a part of the view that
  /// already had as many as it may ([LightSettings3D.maxPerCell]).
  int lightsDropped = 0;

  /// Point and spot lights with shadows.
  int shadowedLights = 0;

  /// Their shadow maps drawn (a point light has six); the others were kept.
  int shadowFaces = 0;

  /// The sun's shadow maps drawn; the others were kept.
  int shadowCascades = 0;

  /// Joints uploaded.
  int joints = 0;

  /// Particles drawn.
  int particles = 0;

  /// Splashes of rain drawn.
  int splashes = 0;

  /// Decal meshes drawn.
  int decals = 0;

  /// Projected decals drawn ([Render3DScene.projectedDecals]).
  int projectedDecals = 0;

  /// Particle trail triangles drawn.
  int ribbonTriangles = 0;

  /// Models ([LodGroup]s) drawn at each level of detail: index 0 is their
  /// own, 1 the first level after; a model with no levels counts at 0.
  final List<int> lodLevels = List<int>.filled(8, 0);

  /// Models not drawn: too small or too far ([LodGroup.culled]).
  int lodCulled = 0;

  /// Models fading between two levels (each drawn twice meanwhile) or
  /// fading away at their cull size or draw distance; and batch copies
  /// fading so.
  int lodFading = 0;

  /// Batches with levels of detail drawn a copy at a time this frame (the
  /// rest drawn whole at one level).
  int lodBatchesSplit = 0;

  /// Copies drawn as impostors.
  int impostors = 0;

  /// HLOD clusters showing their proxy (wholly or fading), and the
  /// instances they hide.
  int hlodProxies = 0;

  /// Instances an HLOD cluster's proxy stands for this frame.
  int hlodHidden = 0;

  /// Occluders drawn into the occlusion image.
  int occluders = 0;

  /// Their triangles.
  int occluderTriangles = 0;

  /// What occlusion hid: instances, batches' copies and decals.
  int occluded = 0;

  /// Microseconds occlusion took on the CPU (drawing and testing).
  int occlusionMicros = 0;

  /// ... of which drawing its occluders (the culler's own work).
  int occluderMicros = 0;

  /// Copies found hidden but drawn anyway: too few of their batch to be
  /// worth drawing it a copy at a time.
  int occludedNotSplit = 0;

  /// Parts of models left out at a coarse level ([GpuPrimitive.atLevel]
  /// null).
  int lodPartsDropped = 0;

  /// Shadows of models' parts left out: the model culled, too small or too
  /// far to cast.
  int lodShadowsDropped = 0;

  /// Draws into the scene's depth for soft particles
  /// ([Renderer3D.softParticles]) and projected decals, within
  /// [drawCalls].
  int depthDrawCalls = 0;

  @override
  String toString() =>
      'Render3DStats(draws $drawCalls (shadow $shadowDrawCalls), instances '
      '$instances (skinned $skinnedInstances), casters $shadowCasters, '
      'triangles $triangles, culled $culled, batches $batches, lights $lights '
      '(shadowed $shadowedLights, faces $shadowFaces), cascades $shadowCascades, '
      'joints $joints, particles $particles, ribbon triangles '
      '$ribbonTriangles, depth draws $depthDrawCalls, decals $decals, '
      'projected decals $projectedDecals, lod ${lodLevels.join('/')} culled '
      '$lodCulled fading $lodFading dropped $lodPartsDropped shadows dropped '
      '$lodShadowsDropped, batches split $lodBatchesSplit, impostors $impostors, '
      'occluders $occluders ($occluderTriangles triangles) hid $occluded in $occlusionMicros µs, $occluderMicros drawing)';
}


/// The uniforms and textures every lit draw of a frame binds.
final class _LitBindings {
  _LitBindings(
    this.frame,
    this.lights,
    this.shadowMap,
    this.lightShadowMap,
    this.lightData,
    this.joints,
    this.environment,
    this.contact,
  );

  final GpuBufferView frame;
  final GpuBufferView lights;

  /// The sun's cascades, the lights' faces and the lights themselves (white
  /// where there are none).
  final GpuTexture shadowMap;
  final GpuTexture lightShadowMap;
  final GpuTexture lightData;

  /// The environment cube (a black one when there is none).
  final GpuTexture environment;

  /// The contact shade of the frame before (white when there is none).
  final GpuTexture contact;
  final GpuTexture? joints;
}

/// A batch's instances as uploaded by one renderer, and of which revision.
final class _BatchUpload {
  _BatchUpload(this.buffer, this.revision);

  final GpuBuffer buffer;
  final int revision;
}

/// Forward renderer for [Render3DScene]s: physically based lighting from a
/// sun (with up to four cascades of shadow maps), hundreds of point and spot
/// lights (some with shadows of their own) and a hemisphere ambient; skinned meshes; a gradient sky; HDR with 4x MSAA and
/// ACES tonemapping where the device can.
///
/// The passes live in parts of this library: the draw lists
/// (`draw_lists.dart`), the lights (`light_pass.dart`), the shadow passes
/// (`shadow_pass.dart` and `light_shadows.dart`), joint
/// palettes (`joint_palettes.dart`), uniform blocks (`frame_uniforms.dart`),
/// bloom, tonemapping and FXAA (`post_process_3d.dart`) and an editor's
/// lines (`editor_lines.dart`).
final class Renderer3D {
  Renderer3D._(this.device, this._pipelines, this.defaults)
    : targets = RenderTargetPool(device),
      uploader = ModelUploader(device, defaults)..streaming = TextureStreaming(),
      skinning = device.caps.floatTextures
          ? SkinningMode.texture
          : SkinningMode.uniforms,
      _hdr = device.caps.hdrRenderTarget,
      _fullscreen = device.createBuffer(
        Float32List.fromList([-1, -1, 3, -1, -1, 3]).buffer.asByteData(),
      );

  /// Creates a renderer on [device], loading and creating every pipeline
  /// up front.
  ///
  /// On a GPU, it first draws a texture of sRGB colour and reads it back:
  /// where sampling did not decode it (Impeller's OpenGL ES), it sets
  /// [GpuDevice.srgbDecode] false and its shaders decode colour maps
  /// themselves.
  ///
  /// On Android's OpenGL ES it waits until Flutter can draw (while the app
  /// is in the background, until it is back), and tries the float formats
  /// it draws into, which not every such device can: without `rgba16f` it
  /// draws straight to the 8-bit image, as where
  /// [GpuCaps.hdrRenderTarget] is false, and without `r32f` it draws no
  /// shadows, soft particles or projected decals.
  static Future<Renderer3D> create(GpuDevice device) async {
    final pipelines = await PipelineSet.load(
      device,
      'core.shaderbundle',
      Renderer3DPipelines.all,
    );
    final renderer = Renderer3D._(device, pipelines, DefaultTextures(device));
    if (device.srgbDecode && device.caps.backend == 'flutter_gpu') {
      device.srgbDecode = await renderer._samplingDecodesSrgb();
    }
    if (renderer._gate != null) {
      renderer._hdr =
          renderer._hdr &&
          await renderer._drawsInto(
            GpuFormat.rgba16f,
            samples: device.caps.msaa ? 4 : 1,
          );
      renderer._depthMaps = await renderer._drawsInto(GpuFormat.r32f);
    }
    return renderer;
  }

  /// Whether sampling a texture made in an sRGB format decodes it here: a
  /// 4 × 4 texture of sRGB 128 (linear 0.216, 55 of 255) drawn into a plain
  /// 8-bit target and read back. True when it can't tell.
  Future<bool> _samplingDecodesSrgb() async {
    final red = await _drawnRed(_flatGrey(GpuFormat.rgba8Srgb));
    return red == null || red < 92;
  }

  /// Whether [format] can be drawn into, with [samples] a pixel, and then
  /// sampled: flat grey drawn through it comes out as it went in. Flutter
  /// GPU says yes to every format, whatever the device's OpenGL ES can do.
  Future<bool> _drawsInto(GpuFormat format, {int samples = 1}) async {
    final red = await _drawnRed(
      _flatGrey(GpuFormat.rgba8),
      through: format,
      samples: samples,
    );
    return red != null && (red - 128).abs() <= 3;
  }

  /// 4 × 4 pixels of 128 grey, in [format].
  GpuTexture _flatGrey(GpuFormat format) =>
      device.createTexture(
        GpuTextureDesc(
          width: 4,
          height: 4,
          format: format,
          storage: GpuStorage.host,
        ),
      )..upload(
        Uint8List.fromList([
          for (var i = 0; i < 16; i++) ...[128, 128, 128, 255],
        ]).buffer.asByteData(),
      );

  /// [source], 4 × 4 pixels of one colour, drawn into a plain 8-bit target
  /// — [through] a target of that format first, with [samples] a pixel —
  /// and its red read back; null when it can't be. Each step is the FXAA
  /// pass, which leaves a flat image as it is.
  Future<int?> _drawnRed(
    GpuTexture source, {
    GpuFormat? through,
    int samples = 1,
  }) async {
    try {
      await _gate?.open();
      GpuTexture target(GpuFormat format, {int samples = 1}) =>
          device.createTexture(
            GpuTextureDesc(
              width: 4,
              height: 4,
              format: format,
              samples: samples,
              renderTarget: true,
              shaderRead: samples == 1,
            ),
          );
      final fx = _pipelines[Renderer3DPipelines.fxaa];
      final block = fx.uniformBlock('Fxaa')!;
      final w = _writers.of(block)
        ..vec4(block.offsetOf('texel')!, 0.25, 0.25, 0, 0);
      final uniforms = device.frameData(w.bytes);
      final commands = device.commands();
      void draw(GpuTexture from, GpuColorTarget to) =>
          commands.beginPass(GpuRenderTargets([to]))
            ..setPipeline(fx)
            ..setUniforms('Fxaa', uniforms)
            ..setTexture('source', from, sampler: GpuSampler.nearestClamp)
            ..setVertexBuffer(0, _fullscreen.view())
            ..setDepth(test: false, write: false)
            ..setCull(GpuCull.none)
            ..draw(3);

      var from = source;
      if (through != null) {
        final middle = target(through);
        draw(
          from,
          samples > 1
              ? GpuColorTarget(
                  target(through, samples: samples),
                  resolve: middle,
                  store: GpuStore.resolve,
                )
              : GpuColorTarget(middle),
        );
        from = middle;
      }
      final out = target(GpuFormat.rgba8);
      draw(from, GpuColorTarget(out, load: GpuLoad.dontCare));
      if (!await commands.submit()) return null;
      final pixels = await readBack(out);
      return pixels == null || pixels.length < 4 ? null : pixels[0];
    } on Object {
      return null;
    }
  }

  /// Whether the shaders decode [texture] themselves: it holds sRGB colour
  /// and the GPU samples it undecoded.
  bool _rawSrgb(GpuTexture texture) => !device.srgbDecode && texture.desc.format.isSrgb;

  /// A renderer on [device], or on this platform's GPU when that is null —
  /// or null, after telling [onUnsupported] why, where there is no Flutter
  /// GPU (see [createGpuDevice]) or the renderer fails to start.
  ///
  /// ```dart
  /// String? reason;
  /// final renderer = await Renderer3D.tryCreate(onUnsupported: (r) => reason = r);
  /// ```
  static Future<Renderer3D?> tryCreate({
    GpuDevice? device,
    void Function(String reason)? onUnsupported,
  }) async {
    final gpu = device ?? createGpuDevice(onUnsupported: onUnsupported);
    if (gpu == null) return null;
    try {
      return await create(gpu);
    } on Object catch (error) {
      onUnsupported?.call('The 3D renderer could not start: $error');
      return null;
    }
  }

  /// The device it draws with.
  final GpuDevice device;

  /// Intermediate targets, reused frame to frame.
  final RenderTargetPool targets;

  /// Stand-ins for missing material maps.
  final DefaultTextures defaults;

  /// Uploads models for this renderer.
  final ModelUploader uploader;

  /// Texture mip streaming: off until switched on (before models are
  /// uploaded); see [TextureStreaming].
  TextureStreaming get textureStreaming => uploader.streaming!;

  // What holds drawing back here (Android's OpenGL ES), if anything does.
  late final GlContextGate? _gate = switch (device) {
    GatedGpuDevice(:final gate) => gate,
    _ => null,
  };

  // Whether the scene is drawn in `rgba16f`, and whether depth can be
  // drawn into `r32f` (shadow maps, the scene's depth).
  bool _hdr;
  bool _depthMaps = true;

  final PipelineSet _pipelines;
  final GpuBuffer _fullscreen;

  /// Whether the scene is drawn in high dynamic range: what bloom,
  /// [contactShade], [temporal] and most of [post] need.
  bool get hdr => _hdr;

  /// What the last [render] did.
  final Render3DStats stats = Render3DStats();

  /// Told what each frame's drawing is at, on the UI thread; null (the
  /// default) for nobody.
  RenderTrace? trace;

  /// Whether to multisample (when the device can).
  bool msaa = true;

  /// The sun's shadows.
  final ShadowSettings shadows = ShadowSettings();

  /// How many point and spot lights are drawn.
  final LightSettings3D lights = LightSettings3D();

  /// The shadows of the point and spot lights that cast them.
  final LightShadowSettings lightShadows = LightShadowSettings();

  /// Glow around bright things.
  final BloomSettings bloom = BloomSettings();

  /// Smooths edges after tonemapping (HDR only): for devices that draw
  /// without MSAA ([msaa] off, or not supported).
  bool fxaa = false;

  /// Darkening where surfaces meet (ambient occlusion).
  final ContactShadeSettings contactShade = ContactShadeSettings();

  /// Temporal anti-aliasing and upscaling.
  final TemporalSettings temporal = TemporalSettings();

  /// What is done to every view's finished picture (exposure, colours,
  /// focus), unless the view has its own ([Render3DView.post]).
  final PostSettings3D post = PostSettings3D();

  /// How the scene is drawn: lit, as the game draws it; unlit, to read
  /// shapes by; or as edges only (an editor's views).
  Render3DViewMode viewMode = Render3DViewMode.lit;

  /// A slice through the scene: nothing on the far side of the plane —
  /// (normal x, y, z, distance along it) — is drawn. Null for none.
  (double, double, double, double)? clipPlane;

  /// The colour [Render3DViewMode.wireframe] draws edges in.
  (double, double, double, double) wireColor = (0.78, 0.82, 0.88, 0.85);

  /// How joint palettes reach the GPU: a texture where the device can read
  /// float textures in the vertex stage, else uniform blocks.
  SkinningMode skinning;

  /// Joints per row of the joint texture (three texels each).
  static const int jointsPerRow = 256;

  /// How many frames may be submitted and not yet finished by the GPU
  /// before [isBusy]: a caller drawing every vsync skips a frame while it
  /// is, so a GPU that falls behind doesn't queue frames (each holding a
  /// surface texture and its frame data) without end.
  int maxFramesInFlight = 2;

  /// Frames [render] submitted that the GPU has not finished.
  int get framesInFlight => _inFlight;

  /// Whether any of [group] was in view in the last frame drawn.
  bool sees(LodGroup group) => group.seenFrame == _lodFrame;

  /// Whether [maxFramesInFlight] frames are on the GPU: draw again once
  /// one finishes (show the last image meanwhile). [render] itself does not
  /// refuse then.
  ///
  /// On Android's OpenGL ES also while the app is in the background, and
  /// for a moment once it is back: Flutter can't draw then, and [render]
  /// draws nothing.
  bool get isBusy => _inFlight >= maxFramesInFlight || _held;

  bool get _held => !(_gate?.isOpen ?? true);

  // What each surface's view left for its next frame, and how far this
  // frame is moved within a pixel, of the picture's width and height.
  final Expando<_ViewPast> _pasts = Expando('views');
  double _jitterX = 0, _jitterY = 0;
  final Matrix4 _reproject = Matrix4.identity();
  // Displayed frames, counted one by one: the clock movement is told by;
  // what moved since the last, and where its palette of then is.
  int _movesFrame = 0;
  int? _movesOf;
  final List<MeshInstance> _movers = [];
  final Map<SkinPalette, int> _previousTexels = Map.identity();
  Float32List _velocityData = Float32List(kVelocityFloats * 16);

  // Scratch, reused every frame.
  final Matrix4 _engineViewProjection = Matrix4.identity();
  final Matrix4 _gpuProjection = Matrix4.identity();
  final Matrix4 _gpuViewProjection = Matrix4.identity();
  final Matrix4 _gpuViewmodelProjection = Matrix4.identity();
  final Matrix4 _gpuViewmodelViewProjection = Matrix4.identity();
  final Matrix4 _gpuShadowProjection = Matrix4.identity();
  final Matrix4 _gpuShadowViewProjection = Matrix4.identity();
  final Matrix4 _inverse = Matrix4.identity();
  final Frustum _frustum = Frustum();
  final Vector3 _centre = Vector3.zero();
  final ShadowFitter _fitter = ShadowFitter();
  final ShadowFit _sunFit = ShadowFit();
  // The sun's maps where every one is drawn each frame, those of a view
  // that keeps some, and the ones this frame uses.
  final _SunMaps _sharedSun = _SunMaps();
  final Expando<_SunMaps> _keptSun = Expando('sun shadow maps');
  late _SunMaps _sun = _sharedSun;
  final _FrameLights _lights = _FrameLights();
  final _LightShadows _lightShadows = _LightShadows();
  final List<_DrawQueue> _faceCasters = [];
  final List<List<_BatchDraw>> _faceBatches = [];
  final Vector3 _way = Vector3.zero();
  final Aabb3 _reachBox = Aabb3();
  // The sky and the weather.
  final _WorldState _world = _WorldState();
  WindSettings3D _wind = WindSettings3D();
  final Aabb3 _waterBox = Aabb3();
  final Float64List _skyKey = Float64List(16);
  final List<GpuTexture> _bloomLevels = [];
  int _cascades = 0;
  final _DrawQueue _opaque = _DrawQueue();
  final _DrawQueue _transparent = _DrawQueue();
  final _DrawQueue _decals = _DrawQueue();
  final _DrawQueue _viewmodelOpaque = _DrawQueue();
  final _DrawQueue _viewmodelTransparent = _DrawQueue();
  final List<_DrawQueue> _casters = [for (var i = 0; i < 4; i++) _DrawQueue()];
  // Materials and primitives are numbered afresh each frame, the frame
  // counted over every renderer: two may draw the same ones.
  static int _sortFrames = 0;
  int _sortFrame = -1;
  int _materialsNumbered = 0, _primitivesNumbered = 0;
  final List<_BatchDraw> _batches = [];
  final List<List<_BatchDraw>> _batchCasters = [[], [], [], []];
  // Impostors in view this frame, a draw a batch (or a level's share).
  final List<_BatchDraw> _impostorDraws = [];
  // Batch draws, made once and handed out again each frame.
  final List<_BatchDraw> _batchDrawPool = [];
  int _batchDrawsUsed = 0;
  // Batches with levels of detail, split a copy at a time this frame.
  final Expando<_BatchSplit> _batchSplits = Expando('batch levels');
  // Each scene's spatial index, and this frame's model groups, viewmodel
  // instances and instances in view.
  final Expando<_SceneIndex> _sceneIndices = Expando('scene index');
  final List<LodGroup> _frameGroups = [];
  final List<MeshInstance> _frameViewmodels = [];
  final List<MeshInstance> _inView = [];
  // Hidden instances in view that still block (shapes a batch draws).
  final List<MeshInstance> _hiddenOccluders = [];
  // Occlusion: this frame's occluders by size, the boxes tested and their
  // answers, a batch's copies' answers, what hidden things are drawn with.
  final List<(double, double, MeshInstance)> _occluderPicks = [];
  final List<InstanceBatch> _batchCandidates = [];
  Float32List _occlusionBoxes = Float32List(6 * 256);
  Uint8List _occlusionSeen = Uint8List(256);
  Uint8List _copiesVisible = Uint8List(256);
  GpuMaterial? _hiddenTint;
  final LodPick _pickNear = LodPick(), _pickFar = LodPick();
  // Streamed batches' instances in this frame's memory, copied once each.
  final Map<InstanceBatch, GpuBufferView> _streamedViews = Map.identity();
  // Soft particles: where on screen they are (clip space), and the draws
  // behind them that the scene's depth is drawn from.
  double _softX0 = -1, _softY0 = -1, _softX1 = 1, _softY1 = 1;
  final Matrix4 _softCrop = Matrix4.identity();
  final Matrix4 _softViewProjection = Matrix4.identity();
  final Frustum _softFrustum = Frustum();
  final _DrawQueue _softCasters = _DrawQueue();
  final List<_BatchDraw> _softBatches = [];
  // Projected decals in view this frame, packed for their pass.
  Float32List _projectedData = Float32List(kProjectedDecalFloats * 16);
  int _projectedCount = 0;
  final Matrix4 _projectedInverse = Matrix4.identity();
  GpuBuffer? _projectedBox;
  final Float32List _single = Float32List(kSkinnedInstanceFloats);
  Float32List _instanceData = Float32List(kBatchInstanceFloats * 256);
  Float32List _skinnedData = Float32List(kSkinnedInstanceFloats * 16);
  final _UniformWriters _writers = _UniformWriters();

  // Renderer bookkeeping kept off the objects it draws, so two renderers
  // (two devices) never mix theirs: a material's uniform block, a batch's
  // uploaded instances.
  final Expando<GpuBuffer> _materialUniforms = Expando('material uniforms');
  final Expando<_BatchUpload> _batchUploads = Expando('batch instances');

  // The frame's joint palettes and where each starts in the joint texture.
  final List<SkinPalette> _palettes = [];
  final Map<SkinPalette, int> _paletteTexels = Map.identity();
  Float32List _jointData = Float32List(0);
  // Joint textures the GPU has finished drawing with, free to write again:
  // a frame takes one and gives it back once drawn. Frames drawn faster
  // than the GPU runs them (an editor's views, each a frame) each have
  // their own.
  final List<GpuTexture> _spareJoints = [];
  // Light textures, the same way.
  final List<GpuTexture> _spareLightData = [];
  int _inFlight = 0;

  /// Where [render] leaves its frames instead of submitting them, each to be
  /// submitted by the call, in order: so that the GPU's time on several can
  /// be told from the time recording them took.
  @internal
  List<void Function()>? keptBack;

  /// Whether particles with a softness fade out before what is behind
  /// them. Soft particles cost a pass of their own: the frame's opaque
  /// draws and batches drawn again into a depth target (about as many draw
  /// calls as they are, at [softParticleScale] of the pixels) — on only in
  /// frames that hold a soft particle. Off, they draw with hard edges.
  bool softParticles = true;

  /// The share of the view's width and height the scene's depth is drawn
  /// at for soft particles (0.125–1): half by default, enough for a fade.
  double softParticleScale = 0.5;

  /// Whether [Render3DScene.projectedDecals] are drawn. They read the
  /// scene's depth, drawn for them at full size in frames that have one in
  /// view: a pass of about as many draw calls as the opaque meshes and
  /// batches behind them — for desktops, not phones.
  bool projectedDecals = true;

  /// How levels of detail are picked ([LodGroup]): a bias (a phone's
  /// lower), the coarsest level, a level forced on everything, the margin
  /// against flicker, cross-fades, culling and shadows by size, and the
  /// debug view.
  final LodSettings3D lod = LodSettings3D();

  /// Occlusion culling: what hides what lies behind big blockers, each
  /// frame on the CPU (just_occlusion's `NativeOcclusionCuller`); null:
  /// none. Shadows are not touched.
  OcclusionCuller? occlusion;

  /// What occlusion culling draws as occluders, and what it hides.
  final OcclusionSettings3D occlusionSettings = OcclusionSettings3D();

  /// How impostors asked for without settings of their own are made: how
  /// many pictures and how big ([ImpostorSettings.phone] on a phone).
  ImpostorSettings impostorSettings = ImpostorSettings.desktop;

  // Impostors made or asked for, by model and settings; those not yet
  // made; the card they are drawn on.
  final Map<(Object, ImpostorSettings), ImpostorSlot> _impostors = {};
  final List<_PendingImpostor> _pendingImpostors = [];
  GpuPrimitive? _impostorQuad;

  /// Takes impostors' smaller mip levels from their full-size pictures read
  /// back, as on OpenGL ES (where a texture's smaller levels can't be drawn
  /// into), even where they could be drawn: for tests of that path.
  @internal
  bool impostorMipsByReadback = false;

  /// The impostor of the model [key] names, made of its [parts] (each a
  /// primitive, its material and where it is in the model's own space):
  /// its pictures are taken at the start of the next frame drawn, on the
  /// GPU, and the slot filled then; every ask after gets the same slot.
  ImpostorSlot impostorOf(
    Object key,
    List<(GpuPrimitive, GpuMaterial, Matrix4)> parts, {
    ImpostorSettings? settings,
  }) {
    final chosen = settings ?? impostorSettings;
    return _impostors[(key, chosen)] ??= () {
      final slot = ImpostorSlot();
      _pendingImpostors.add(_PendingImpostor(slot, List.of(parts), chosen));
      return slot;
    }();
  }

  /// What [LodSettings3D.debugView] draws each level with (level 0 first;
  /// the last for any coarser): flat colours an engine makes. Null: the
  /// debug view draws nothing different.
  List<GpuMaterial>? lodDebugMaterials;

  // Levels of detail: a count of frames drawn, and the clock fades run by.
  int _lodFrame = 0;
  double _lodTime = 0;
  final Stopwatch _lodClock = Stopwatch()..start();

  /// The scene's depth where nothing is drawn, metres: far beyond any
  /// fade.
  static const double _farDepth = 1e30;

  /// What the HDR picture's alpha holds where nothing is drawn
  /// (scene_depth.glsl's furthest).
  static const double _farCode = 16384;

  // Particles: the built-in sprites (made on first use, or by
  // [warmParticles]), the quad every particle is drawn from, and the view
  // the frame is seen from (its rows are the camera's axes).
  ParticleAtlasData? _particleAtlasData;
  GpuTexture? _particleAtlas;
  GpuBuffer? _particleQuad;
  Matrix4 _viewForParticles = Matrix4.identity();

  // Decals: the built-in ones (made on first use, or by [warmDecals]).
  DecalAtlasData? _decalAtlasData;
  (GpuTexture, GpuTexture, GpuTexture)? _decalTextures;

  /// The built-in decals, made the first time asked.
  DecalAtlasData get decalAtlas => _decalAtlasData ??= DecalAtlasData.build(
    maxLevels: device.maxMipLevels(
      DecalAtlasData.cells * 128,
      DecalAtlasData.cells * 128,
    ),
  );

  /// The built-in decals' textures — colour (sRGB), metal-rough and normal
  /// — made the first time asked: what a decal's material draws with.
  (GpuTexture color, GpuTexture surface, GpuTexture normal) decalTextures() {
    final made = _decalTextures;
    if (made != null) return made;
    final data = decalAtlas;
    GpuTexture upload(List<Uint8List> levels, GpuFormat format) {
      final texture = device.createTexture(
        GpuTextureDesc(
          width: data.size,
          height: data.size,
          format: format,
          storage: GpuStorage.host,
          mipLevels: levels.length,
        ),
      );
      for (var level = 0; level < levels.length; level++) {
        final pixels = levels[level];
        texture.upload(
          pixels.buffer.asByteData(pixels.offsetInBytes, pixels.lengthInBytes),
          mipLevel: level,
        );
      }
      return texture;
    }

    return _decalTextures = (
      upload(data.color, GpuFormat.rgba8Srgb),
      upload(data.surface, GpuFormat.rgba8),
      upload(data.normal, GpuFormat.rgba8),
    );
  }

  /// The air of [Environment.atmosphere], once it has been worked out
  /// ([prepareWorld], or a moment after a frame first asks for it): for the
  /// light it lets through.
  AtmosphereTables? get air => _world.air;

  /// Makes now what a sky of air ([Environment.atmosphere], as [haze] says),
  /// clouds, puddles and water are drawn from, rather than when a frame
  /// first wants them: until then the gradient sky is drawn, without
  /// clouds. Made on other isolates, a quarter of a second or so.
  Future<void> prepareWorld({double haze = 1}) => Future.wait([
    if (_hdr && _world.air?.haze != haze) _makeAir(haze),
    if (_world.sky == null) _makeNoise(),
  ]);

  /// Makes the built-in decals' textures now, rather than when the first
  /// decal's material asks.
  void warmDecals() => decalTextures();

  /// The built-in particle sprites, made the first time asked.
  ParticleAtlasData get particleAtlas =>
      _particleAtlasData ??= ParticleAtlasData.build(
        maxLevels: device.maxMipLevels(
          ParticleAtlasData.cells * 128,
          ParticleAtlasData.cells * 128,
        ),
      );

  /// Makes the built-in particle sprites' texture now, rather than when the
  /// first particle is drawn (a stall of a few milliseconds mid-game).
  void warmParticles() => _particleAtlasTexture();

  GpuTexture _particleAtlasTexture() {
    final made = _particleAtlas;
    if (made != null) return made;
    final data = particleAtlas;
    final texture = device.createTexture(
      GpuTextureDesc(
        width: data.size,
        height: data.size,
        storage: GpuStorage.host,
        mipLevels: data.levels.length,
      ),
    );
    for (var level = 0; level < data.levels.length; level++) {
      final pixels = data.levels[level];
      texture.upload(
        pixels.buffer.asByteData(pixels.offsetInBytes, pixels.lengthInBytes),
        mipLevel: level,
      );
    }
    return _particleAtlas = texture;
  }

  GpuBuffer _particleQuadBuffer() => _particleQuad ??= device.createBuffer(
    Float32List.fromList([
      -0.5, -0.5, 0.5, -0.5, 0.5, 0.5, //
      -0.5, -0.5, 0.5, 0.5, -0.5, 0.5,
    ]).buffer.asByteData(),
  );

  bool _skinned(MeshInstance i) => i.skin != null && i.primitive.skin != null;

  /// Draws [scene] seen from [view] into a new frame of [surface] and
  /// presents it. Completes when the GPU has finished.
  ///
  /// [frame] names the displayed frame the view is drawn in (an engine's
  /// frame number): views drawn in one displayed frame share it, so the
  /// intermediate targets they use are kept for
  /// [RenderTargetPool.keepFrames] displayed frames, not renders.
  ///
  /// If recording fails, the frame is given back unpresented, what it held
  /// is let go of, and the error is rethrown.
  ///
  /// On Android's OpenGL ES, it draws nothing and completes with false
  /// while Flutter can't draw ([isBusy]).
  Future<bool> render(
    Render3DScene scene,
    Render3DView view,
    GpuSurface surface, {
    int? frame,
  }) {
    if (_held) return Future.value(false);
    final hdr = _hdr;
    final width = math.max(1, view.width), height = math.max(1, view.height);
    if (surface.width != width || surface.height != height) {
      surface.resize(width, height);
    }

    final trace = this.trace;
    trace?.begin('Prepare');
    device.beginFrame();
    _resetStats();
    _bakePendingImpostors();
    _engineViewProjection.setProduct(view.projection, view.view);
    _frustum.setFromViewProjection(_engineViewProjection);
    _wind = scene.environment.wind;
    _beginWorld(scene, view);
    final past = _beginPast(scene, view, surface);
    if (frame == null || frame != _movesOf) _movesFrame++;
    _movesOf = frame;
    final scale = hdr ? view.sceneScale.clamp(0.25, 1.0) : 1.0;
    final sceneWidth = math.max(1, (width * scale).round());
    final sceneHeight = math.max(1, (height * scale).round());
    _pickJitter(past, sceneWidth, sceneHeight, scale);
    ClipFixup.flipY(view.projection, _gpuProjection);
    ClipFixup.reverseDepth(_gpuProjection);
    _jitter(_gpuProjection);
    _gpuViewProjection.setProduct(_gpuProjection, view.view);
    _viewmodelViewProjection(view);

    trace
      ?..end()
      ..begin('Find what is seen');
    _collect(scene, view);
    // what was seen too small read in, what was not needed dropped
    textureStreaming.update(
      _lodFrame,
      (t, levels) => uploader.textureOf(levels, srgb: t.format.isSrgb),
    );
    trace
      ?..end()
      ..begin('Lights and shadows');
    _pickLights(scene, view);
    _fitShadows(scene, view, surface);
    _fitLightShadows(scene, view);
    _movers.clear();
    if (past != null &&
        ((temporal.enabled && temporal.objects) ||
            _postOf(view).motionBlur > 0)) {
      _findMovers(view, past, height);
    }
    trace
      ?..end()
      ..begin('Pack joints and lights');
    final joints = skinning == SkinningMode.texture
        ? _packPalettes(scene)
        : null;
    final lightData = _packLights();
    trace
      ?..end()
      ..begin('Record the passes');

    GpuSurfaceFrame? target;
    GpuCommands? commands;
    try {
      commands = device.commands();
      _prepareWorld(commands, scene, view);
      final frameUniforms = device.frameData(
        _frameBlock(
          scene,
          view,
          toDisplay: !hdr,
          shadowed: _cascades > 0,
          past: past,
        ),
      );
      final lightUniforms = device.frameData(_lightsBlock());
      target = surface.acquire();
      _record(
        commands,
        target,
        scene,
        view,
        joints,
        lightData,
        frameUniforms,
        lightUniforms,
        past,
        sceneWidth,
        sceneHeight,
      );
      if (past != null) _endPast(past, view);
    } on Object {
      past?.forget();
      target?.discard();
      commands?.abandon();
      targets.endFrame(frame: frame);
      _returnFloats(joints, lightData);
      _forgetShadowMaps();
      rethrow;
    }

    trace
      ?..end()
      ..begin('Submit');
    final Future<bool> done;
    try {
      final kept = keptBack;
      if (kept == null) {
        done = commands.submit(present: target);
      } else {
        final (list, frame, later) = (commands, target, Completer<bool>());
        kept.add(() => later.complete(list.submit(present: frame)));
        done = later.future;
      }
    } finally {
      targets.endFrame(frame: frame);
    }
    trace?.end();
    _inFlight++;
    unawaited(
      done.then(
        (_) {
          _inFlight--;
          _returnFloats(joints, lightData);
        },
        onError: (Object _) {
          _inFlight--;
        },
      ),
    );
    return done;
  }

  /// What the kept shadow maps hold is not known any more: a frame that
  /// was to draw into them was not drawn.
  void _forgetShadowMaps() {
    _lightShadows.clear();
    _sun
      ..kept = null
      ..held = 0;
  }

  /// Records a frame's passes: shadow maps, the scene, the sky, lines,
  /// then bloom, tonemapping and FXAA.
  void _record(
    GpuCommands commands,
    GpuSurfaceFrame target,
    Render3DScene scene,
    Render3DView view,
    GpuTexture? joints,
    GpuTexture? lightData,
    GpuBufferView frameUniforms,
    GpuBufferView lightUniforms,
    _ViewPast? past,
    int width,
    int height,
  ) {
    final caps = device.caps;
    final hdr = _hdr;
    final samples = msaa && caps.msaa && !(hdr && temporal.enabled) ? 4 : 1;
    final trace = this.trace?..begin('Shadow maps');
    final sunMap = _cascades > 0 ? _sunShadowPass(commands, joints) : null;
    _lightShadowPass(commands, joints);
    trace
      ?..end()
      ..begin('Scene');
    final env = scene.environment;
    final bindings = _LitBindings(
      frameUniforms,
      lightUniforms,
      sunMap ?? defaults.white,
      _lightShadows.atlas ?? defaults.white,
      lightData ?? defaults.white,
      joints,
      env.map?.texture ?? defaults.blackCube,
      past?.contactKnown ?? false ? past!.contact! : defaults.white,
    );

    final clear = (
      env.clearColor.$1,
      env.clearColor.$2,
      env.clearColor.$3,
      hdr ? _farCode : 1.0,
    );
    final colorFormat = hdr ? GpuFormat.rgba16f : target.texture.desc.format;
    final depth = targets.acquire(
      GpuTextureDesc(
        width: width,
        height: height,
        format: caps.depthFormat,
        storage: GpuStorage.transient,
        samples: samples,
        renderTarget: true,
        shaderRead: false,
      ),
    );
    // Where the scene is resolved to: an HDR texture, or the surface itself.
    final GpuTexture resolved = hdr
        ? targets.acquire(
            GpuTextureDesc(
              width: width,
              height: height,
              format: GpuFormat.rgba16f,
              renderTarget: true,
            ),
          )
        : target.texture;
    final GpuColorTarget color = samples > 1
        ? GpuColorTarget(
            targets.acquire(
              GpuTextureDesc(
                width: width,
                height: height,
                format: colorFormat,
                storage: GpuStorage.transient,
                samples: samples,
                renderTarget: true,
                shaderRead: false,
              ),
            ),
            clear: clear,
            resolve: resolved,
            store: GpuStore.resolve,
          )
        : GpuColorTarget(resolved, clear: clear);

    final filled = viewMode != Render3DViewMode.wireframe;
    // Soft particles fade against the scene's depth, and projected decals
    // find what they lie on in it: drawn first, round them all.
    final surfaces = filled && (_opaque.isNotEmpty || _batches.isNotEmpty);
    final soft =
        surfaces &&
        _depthMaps &&
        softParticles &&
        _wantsSceneDepth(scene, view);
    final projected =
        surfaces &&
        _depthMaps &&
        projectedDecals &&
        scene.projectedDecals.isNotEmpty &&
        _collectProjectedDecals(scene, widen: soft);
    final sceneDepth = soft || projected
        ? _sceneDepthPass(
            commands,
            joints,
            width,
            height,
            scale: projected ? 1 : softParticleScale,
            view: view.view,
          )
        : null;
    final pass = commands.beginPass(
      GpuRenderTargets([color], depth: GpuDepthTarget(depth, clearDepth: 0)),
    );
    _viewForParticles = view.view;
    if (filled) {
      _drawList(pass, _opaque, bindings, transparent: false);
      _drawBatches(pass, bindings);
      _drawImpostors(pass, bindings);
      // Decals over what they lie on, before the sky and anything seen
      // through.
      if (_decals.isNotEmpty) {
        _drawList(pass, _decals, bindings, transparent: true);
      }
      if (projected) _drawProjectedDecals(pass, sceneDepth!);
    }
    if (env.sky) _drawSky(pass, scene, view, toDisplay: !hdr);
    if (filled) _drawWaters(pass, scene, view, bindings);
    if (filled && _transparent.isNotEmpty) {
      _drawList(pass, _transparent, bindings, transparent: true);
    }
    if (filled) {
      _drawParticles(pass, scene, frameUniforms, soft ? sceneDepth : null);
      _drawSplashes(pass, scene, view, frameUniforms);
      _drawPrecipitation(pass, scene, view, frameUniforms);
    }
    // First-person hands over it all, through their own lens, their depth
    // in the nearest sliver of the range: the world never covers them.
    if (filled &&
        (_viewmodelOpaque.isNotEmpty || _viewmodelTransparent.isNotEmpty)) {
      final viewmodel = _LitBindings(
        device.frameData(
          _frameBlock(
            scene,
            view,
            toDisplay: !hdr,
            shadowed: _cascades > 0,
            viewProjection: _gpuViewmodelViewProjection,
            held: true,
          ),
        ),
        bindings.lights,
        bindings.shadowMap,
        bindings.lightShadowMap,
        bindings.lightData,
        joints,
        bindings.environment,
        bindings.contact,
      );
      _drawList(pass, _viewmodelOpaque, viewmodel, transparent: false);
      _drawList(pass, _viewmodelTransparent, viewmodel, transparent: true);
    }
    // Lines last: a wireframe's every edge, then what is drawn over the
    // scene (a selection's highlight).
    if (!filled) _drawWireframe(pass, joints);
    if (scene.overlays.isNotEmpty) _drawOverlays(pass, scene.overlays, joints);

    trace?.end();
    if (hdr) {
      trace?.begin('Finish the picture');
      _postProcess(commands, target, scene, view, past, joints, resolved);
      trace?.end();
    }
  }

  /// The viewmodel layer's view-projection for [view]: its own lens (or
  /// the world's), its depth squeezed into the nearest
  /// [Render3DView.viewmodelDepth] of the range.
  void _viewmodelViewProjection(Render3DView view) {
    final out = _gpuViewmodelProjection;
    ClipFixup.flipY(view.viewmodelProjection ?? view.projection, out);
    // Column-major: row 2 (clip z) is elements 2, 6, 10 and 14. Scaling it
    // scales z / w, the depth written.
    final s = out.storage;
    const k = Render3DView.viewmodelDepth;
    s[2] *= k;
    s[6] *= k;
    s[10] *= k;
    s[14] *= k;
    ClipFixup.reverseDepth(out);
    _jitter(out);
    _gpuViewmodelViewProjection.setProduct(out, view.view);
  }

  void _drawSky(
    GpuPass pass,
    Render3DScene scene,
    Render3DView view, {
    required bool toDisplay,
  }) {
    final sky = _pipelines[Renderer3DPipelines.sky];
    final env = scene.environment;
    pass
      ..setPipeline(sky)
      ..setUniforms(
        'Sky',
        device.frameData(_skyBlock(sky, scene, view, toDisplay: toDisplay)),
      )
      ..setTexture(
        'environment_texture',
        env.map?.texture ?? defaults.blackCube,
        sampler: GpuSampler.linearClamp,
      )
      ..setTexture(
        'sky_view',
        _world.skyView ?? defaults.black,
        sampler: _allRound,
      )
      ..setTexture(
        'sky_noise',
        _world.sky ?? defaults.black,
        sampler: GpuSampler.linearRepeat,
      )
      ..setVertexBuffer(0, _fullscreen.view())
      ..setDepth(write: false, compare: GpuCompare.greaterEqual)
      ..setCull(GpuCull.none)
      ..setBlend(GpuBlend.off)
      ..draw(3);
    stats.drawCalls++;
  }

  void _resetStats() {
    stats
      ..drawCalls = 0
      ..shadowDrawCalls = 0
      ..velocityDrawCalls = 0
      ..instances = 0
      ..skinnedInstances = 0
      ..shadowCasters = 0
      ..triangles = 0
      ..culled = 0
      ..batches = 0
      ..lights = 0
      ..lightsDropped = 0
      ..shadowedLights = 0
      ..shadowFaces = 0
      ..shadowCascades = 0
      ..joints = 0
      ..particles = 0
      ..splashes = 0
      ..ribbonTriangles = 0
      ..depthDrawCalls = 0
      ..decals = 0
      ..projectedDecals = 0
      ..lodCulled = 0
      ..lodFading = 0
      ..lodPartsDropped = 0
      ..lodShadowsDropped = 0
      ..lodBatchesSplit = 0
      ..impostors = 0
      ..occluders = 0
      ..hlodProxies = 0
      ..hlodHidden = 0
      ..occluderTriangles = 0
      ..occluded = 0
      ..occlusionMicros = 0
      ..occluderMicros = 0
      ..occludedNotSplit = 0
      ..lodLevels.fillRange(0, stats.lodLevels.length, 0);
  }
}
