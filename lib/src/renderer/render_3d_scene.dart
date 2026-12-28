import 'dart:math' as math;
import 'dart:typed_data';

import 'package:just_dart/just_dart.dart';
import 'package:meta/meta.dart' show internal;

import 'gpu_model.dart';
import 'hlod.dart';
import 'instance_batch.dart';
import 'lighting_3d.dart';
import 'lod_group.dart';
import 'occlusion.dart';
import 'overlay_draw.dart';
import 'particle_draw.dart';
import 'posed_model.dart';
import 'projected_decal.dart';
import 'skinning.dart';
import 'still_instances.dart';
import 'water.dart';

/// glTF is +Y up; the engine is +Y down with +Z into the screen. A 180°
/// turn about X takes one to the other. It is a rotation, not a mirror, so
/// triangle winding is kept.
///
/// Shared by every caller and read-only: multiply by it or copy it, never
/// change it in place (`gltfToEngine.scale(…)` would move every model
/// placed after).
final Matrix4 gltfToEngine = Matrix4.diagonal3Values(1, -1, -1);

/// Which of a frame's passes draws a [MeshInstance].
enum MeshLayer {
  /// The world, seen through the view's lens.
  world,

  /// First-person hands and what they hold: drawn after the world and over
  /// it, through the view's own viewmodel lens
  /// ([Render3DView.viewmodelProjection]), so they never sink into a wall
  /// and keep their shape whatever the world's field of view. Lit and
  /// shadowed by the world where they are; they cast no shadows themselves.
  viewmodel,
}

/// One primitive drawn somewhere in the world.
final class MeshInstance {
  /// [primitive] with [material], placed by [world].
  MeshInstance(GpuPrimitive primitive, this.material, Matrix4 world)
    : _primitive = primitive {
    this.world.setFrom(world);
  }

  /// What is drawn. A shape whose sizes change is given another.
  GpuPrimitive get primitive => _primitive;
  set primitive(GpuPrimitive value) {
    if (identical(value, _primitive)) return;
    _primitive = value;
    _stale();
  }

  GpuPrimitive _primitive;

  /// How it looks. A shape whose look changes is given another.
  GpuMaterial material;

  /// An sRGB colour (0xRRGGBB) its material's is multiplied by, or null:
  /// things that differ only in colour then share one material and are
  /// drawn in one call. Not for a layered material, whose vertex colours
  /// weigh its layers; a model's impostor is drawn without it.
  int? get tint => _tint == 0 ? null : _tint - 1;
  set tint(int? value) {
    final code = value == null ? 0 : (value & 0xffffff) + 1;
    if (code == _tint) return;
    _tint = code;
    stillPacked = null;
  }

  int _tint = 0;

  /// [tint] as the shaders take it: 0 for none, else one more than it.
  @internal
  int get tintCode => _tint;

  /// Whether its texture is laid out once per metre of the world, at the
  /// size it is drawn: only for a mesh whose every face looks along one of
  /// its axes (a box, a plane), and not for a cut-out material (its shadow
  /// is cut by the mesh's own coordinates).
  bool get uvInMetres => _uvInMetres;
  set uvInMetres(bool value) {
    if (value == _uvInMetres) return;
    _uvInMetres = value;
    stillPacked = null;
  }

  bool _uvInMetres = false;

  /// How far it leans in the scene's wind ([Environment.wind]): metres a
  /// metre of its height in a strong one, more the higher it is. 0.1 for a
  /// tree, 0.4 for grass; 0 stands still. It is rooted at its own origin.
  /// Not for a skinned mesh or an impostor.
  double get sway => _sway;
  set sway(double value) {
    if (value == _sway) return;
    _sway = value;
    stillPacked = null;
  }

  double _sway = 0;

  /// World from local.
  final Matrix4 world = Matrix4.identity();

  /// Drawn at all.
  bool get visible => _visible;
  set visible(bool value) {
    if (value == _visible) return;
    _visible = value;
    if (!_shadowOnly) stillOwner?.countDrawable(value ? 1 : -1);
  }

  bool _visible = true;

  /// Casts shadows.
  bool castShadows = true;

  /// Which pass draws it.
  MeshLayer layer = MeshLayer.world;

  /// Drawn into shadow maps alone (when it [castShadows]), never seen
  /// itself: a first-person body known only by its shadow.
  bool get shadowOnly => _shadowOnly;
  set shadowOnly(bool value) {
    if (value == _shadowOnly) return;
    _shadowOnly = value;
    if (_visible) stillOwner?.countDrawable(value ? -1 : 1);
  }

  bool _shadowOnly = false;

  /// The node of its model that placed it, or -1.
  int node = -1;

  /// A skinned instance's posed palette: when set (and the primitive is
  /// skinned) it is drawn skinned.
  SkinPalette? skin;

  /// Its bounds in its own space when they are not its primitive's (a
  /// posed skin's reach); null uses the primitive's. Changed in place:
  /// [markMoved].
  Aabb3? get localBounds => _localBounds;
  set localBounds(Aabb3? value) {
    _localBounds = value;
    _stale();
  }

  Aabb3? _localBounds;

  /// The model it is part of, for levels of detail: the instances of one
  /// group switch level together, and are culled together. Null: drawn as
  /// it is.
  LodGroup? lod;

  /// Where it was drawn, while the renderer needs to know.
  @internal
  InstanceMotion? motion;

  /// What the renderer draws this frame (its primitive at the group's
  /// level); null: [primitive].
  @internal
  GpuPrimitive? lodDrawn;

  /// The screen-door fade it is drawn with this frame: above 0 fading in,
  /// below 0 fading out, 0 whole.
  @internal
  double lodFade = 0;

  /// Its other half while its group fades between levels: the level going.
  @internal
  MeshInstance? lodTwin;

  /// What the debug view draws it with this frame; null: [material].
  @internal
  GpuMaterial? lodMaterial;

  /// What its shadow is drawn from this frame (its primitive at its group's
  /// shadow level); null: [primitive].
  @internal
  GpuPrimitive? lodShadow;

  /// Its shape as an occluder — what hides what lies behind it, when it is
  /// big enough on screen (`Renderer3D.occlusion`); null: it hides nothing.
  /// The engine gives an opaque shape its own triangles.
  OccluderMesh? occluder;

  /// Where [occluder] is placed; null: [world].
  Matrix4? occluderWorld;

  /// Whether [occluder]'s back faces are skipped (a closed or one-sided
  /// shape; false for a double-sided one).
  bool occluderCullBack = true;

  /// Whether occlusion culling may hide it.
  bool occludable = true;

  /// Whether its [occluder] blocks the view while it is not [visible]
  /// itself: a shape a static batch draws, which blocks with its own few
  /// triangles rather than the batch's many.
  bool occludesWhileHidden = false;

  /// Its box's place in this frame's occlusion test (its group's for a
  /// model), or -1.
  @internal
  int occlusionSlot = -1;

  /// The frame it was last found hidden behind occluders.
  @internal
  int hiddenFrame = -1;

  /// The frame its HLOD cluster last decided for it, and what: not drawn
  /// at all, or its screen-door fade (0 whole).
  @internal
  int hlodFrame = -1;

  /// Whether its HLOD cluster hides it this frame.
  @internal
  bool hlodHidden = false;

  /// Its fade from its HLOD cluster this frame.
  @internal
  double hlodFade = 0;

  /// The LOD debug view's colour for it as an HLOD proxy, or -1.
  @internal
  int hlodDebug = -1;

  final Aabb3 _bounds = Aabb3();
  bool _boundsStale = true;

  /// Bumped whenever its [bounds] may have changed: what the renderer's
  /// spatial index (and HLOD) watch.
  int boundsRevision = 0;

  /// Which spatial index it is in (the renderer's), or null.
  @internal
  Object? indexOwner;

  /// Its proxy in that index.
  @internal
  int indexProxy = -1;

  /// The bounds revision it was placed in the index at.
  @internal
  int indexRevision = -1;

  /// The frame its scene's index last found it in the scene.
  @internal
  int indexStamp = -1;

  /// The frame that index last found it had moved.
  @internal
  int indexMoved = -1000;

  /// Where it was then, in the true world.
  @internal
  double indexX = 0;

  /// Down.
  @internal
  double indexY = 0;

  /// The third axis.
  @internal
  double indexZ = 0;

  /// The [Render3DScene.stills] it is in, or null.
  @internal
  StillInstances? stillOwner;

  /// Where it is in [stillOwner].
  @internal
  int stillSlot = -1;

  /// Its proxy in the stills' index.
  @internal
  int stillProxy = -1;

  /// Still: whether its transform turns its triangles' winding round.
  @internal
  bool stillMirrored = false;

  /// Still: what the GPU is given of it, worked out once; null until it is
  /// drawn.
  @internal
  Float32List? stillPacked;

  void _stale() {
    _boundsStale = true;
    boundsRevision++;
  }

  /// Moves the instance.
  void setWorld(Matrix4 m) {
    world.setFrom(m);
    _stale();
  }

  /// [world] (or [localBounds]) was changed in place: recompute bounds.
  void markMoved() => _stale();

  /// World-space bounds.
  Aabb3 get bounds {
    if (_boundsStale) {
      (_localBounds ?? primitive.bounds).transformInto(world, _bounds);
      _boundsStale = false;
    }
    return _bounds;
  }
}

/// Where an instance was drawn, this frame and the one before.
@internal
final class InstanceMotion {
  int _frame = -10;
  int _revision = -1;

  /// Its world matrix now.
  final Matrix4 now = Matrix4.identity();

  /// Its world matrix a frame ago.
  final Matrix4 before = Matrix4.identity();

  /// Whether they differ.
  bool moved = false;

  /// Takes down where [instance] is in frame [frame] (counted one by one;
  /// more than once a frame is once).
  void note(MeshInstance instance, int frame) {
    if (frame == _frame) return;
    final follows = frame == _frame + 1;
    _frame = frame;
    if (follows && _revision == instance.boundsRevision) {
      if (moved) before.setFrom(now);
      moved = false;
      return;
    }
    _revision = instance.boundsRevision;
    before.setFrom(follows ? now : instance.world);
    now.setFrom(instance.world);
    moved = follows && !_same(now, before);
  }

  static bool _same(Matrix4 a, Matrix4 b) {
    final x = a.storage, y = b.storage;
    for (var i = 0; i < 16; i++) {
      if (x[i] != y[i]) return false;
    }
    return true;
  }

  /// About how far something [radius] metres across its middle moved.
  double travel(double radius) {
    final a = now.storage, b = before.storage;
    var turned = 0.0, gone = 0.0;
    for (var c = 0; c < 12; c += 4) {
      for (var r = c; r < c + 3; r++) {
        turned = math.max(turned, (a[r] - b[r]).abs());
      }
    }
    for (var r = 12; r < 15; r++) {
      gone = math.max(gone, (a[r] - b[r]).abs());
    }
    return gone + turned * radius;
  }
}

/// Everything the renderer draws in one view.
final class Render3DScene {
  /// How far the world's origin has been moved in all ([shiftOrigin]).
  final Vector3 origin = Vector3.zero();

  /// The world's origin moved by [by]: every point is that much less from
  /// now on. Moves [stills] and [waters]; the rest is for whoever placed
  /// it. What a view keeps from the frame before stays right.
  void shiftOrigin(Vector3 by) {
    stills.shift(by);
    for (final water in waters) {
      water.shiftOrigin(by);
    }
    origin.add(by);
  }

  /// Mesh instances that may move: gone through every frame.
  final List<MeshInstance> instances = [];

  /// Mesh instances that stay where they are: drawn as [instances] are, but
  /// only those in view cost anything. What a level is built of.
  final StillInstances stills = StillInstances();

  /// Hierarchical levels of detail: groups of [instances] drawn from far
  /// away as one proxy each (also in [instances]), cells before the
  /// regions that hold them or after: the renderer asks parents first.
  final List<HlodCluster> hlodClusters = [];

  /// Many copies of a mesh each, drawn in a call each: grass, tiles.
  final List<InstanceBatch> batches = [];

  /// Lines drawn over everything else: a selection's highlight.
  final List<OverlayDraw> overlays = [];

  /// Decals: marks laid on surfaces, cut from their triangles (blended lit
  /// materials). Drawn after the opaque meshes and batches, in this order
  /// (a later one over an earlier), before anything transparent; never
  /// casting shadows.
  final List<MeshInstance> decals = [];

  /// Projected decals: darkening whatever is drawn in their boxes, read
  /// from the scene's depth. Drawn after [decals] in one instanced call,
  /// while [Renderer3D.projectedDecals] is on.
  final List<ProjectedDecal3D> projectedDecals = [];

  /// Particles, drawn after the transparent meshes in this order: one
  /// instanced call each (write them back to front).
  final List<ParticleDraw3D> particles = [];

  /// Particle trails, drawn in the particle pass before [particles]: one
  /// call each.
  final List<ParticleRibbonDraw3D> ribbons = [];

  /// Mesh particles: batches drawn with [batches] (culled, lit and
  /// shadowed as they are), kept apart so whoever fills [batches] from a
  /// world never clears them. Usually [InstanceBatch.streamed].
  final List<InstanceBatch> particleMeshes = [];

  /// Seas, lakes and pools, drawn after the sky and what is solid, before
  /// what is seen through.
  final List<WaterSurface> waters = [];

  /// The sun.
  final Directional3DLight sun = Directional3DLight();

  /// Point and spot lights: as many as [Renderer3D.lights] allows light a
  /// frame, the brightest at the camera first.
  final List<Punctual3DLight> lights = [];

  /// Sky and ambient.
  final Environment environment = Environment();

  /// Adds an instance for every primitive of every mesh node of [model],
  /// placed at [worldFromModel] (engine world from the model's root). glTF
  /// axes are converted to the engine's unless [correctAxes] is false.
  ///
  /// With [posed], the instances follow its pose (see
  /// [PosedModel.place]) and skinned primitives are drawn skinned;
  /// without, the model shows its rest pose and skins their bind pose.
  /// With [lod], its instances are one model for levels of detail: they
  /// switch level together ([LodGroup]). With [still] they go to [stills],
  /// and nothing may move them unsaid ([StillInstances.changed]).
  List<MeshInstance> addModel(
    GpuModel model,
    Matrix4 worldFromModel, {
    bool correctAxes = true,
    PosedModel? posed,
    LodGroup? lod,
    bool still = false,
  }) {
    final added = <MeshInstance>[];
    final root = correctAxes
        ? worldFromModel.multiplied(gltfToEngine)
        : Matrix4.copy(worldFromModel);
    final skins = model.data.skins.length;
    model.data.forEachNode((node, modelFromNode) {
      final data = model.data.nodes[node];
      final mesh = data.mesh;
      if (mesh == null || mesh >= model.meshes.length) return;
      final skin = data.skin != null && data.skin! < skins ? data.skin : null;
      // A skinned mesh is placed by its joints, not by its node.
      final world = skin != null
          ? Matrix4.copy(root)
          : root.multiplied(modelFromNode);
      for (final primitive in model.meshes[mesh]) {
        final instance = MeshInstance(
          primitive,
          model.materialOf(primitive),
          world,
        )
          ..node = node
          ..lod = lod;
        if (posed != null && skin != null && primitive.skin != null) {
          instance
            ..skin = posed.palettes[skin]
            ..localBounds = posed.skinBounds[skin];
        }
        added.add(instance);
      }
    });
    if (still) {
      stills.addAll(added);
    } else {
      instances.addAll(added);
    }
    if (posed != null) {
      posed.instances.addAll(added);
      posed.place(root);
    }
    return added;
  }
}
