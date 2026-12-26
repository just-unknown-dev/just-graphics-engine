import 'dart:math' as math;

import 'package:just_dart/just_dart.dart';
import 'package:meta/meta.dart' show internal;

import '../assets/model_lods.dart';
import 'render_3d_scene.dart' show MeshInstance;

/// How a renderer picks levels of detail, for every [LodGroup] it draws:
/// `Renderer3D.lod`.
final class LodSettings3D {
  /// Multiplies how big every model looks before its level is picked: 2
  /// keeps detail twice as far, 0.5 halves it (a phone's).
  double bias = 1;

  /// The coarsest level any model is drawn at (its own levels past this
  /// are never used); a large number for no limit.
  int maxLevel = 64;

  /// Draws every model at this level (the editor's preview); -1 picks by
  /// size.
  int forceLevel = -1;

  /// How much bigger a model must look to go back to a finer level than
  /// the size that took it coarser: 0.1 is 10%, so a model on the line
  /// does not flicker between two.
  double hysteresis = 0.1;

  /// Whether a [LodTransition.crossFade] fades (off: every change pops; a
  /// low-end phone saves the second draw while a model fades).
  bool crossFade = true;

  /// A model whose group gives no cull size of its own is not drawn below
  /// this screen size; 0 never.
  double cullScreenSize = 0;

  /// A model is not drawn into the shadow maps below this screen size: its
  /// shadow would be a few pixels. 0 always.
  double shadowScreenSize = 0.01;

  /// Each model's level, coloured: the renderer draws them with
  /// [debugMaterials] (one a level) when it has them.
  bool debugView = false;
}

/// A model's instances seen as one for their level of detail: they switch
/// level together, by how big the model looks, and are culled together.
/// The engine makes one a model it places (`Render3DScene.addModel`'s
/// `lod`), and keeps its settings; the renderer picks its level each frame.
final class LodGroup {
  /// A group for a model with [info]'s levels (none when null: it is still
  /// culled by size and distance).
  LodGroup([this.info]);

  /// The model's levels of detail.
  ModelLodInfo? info;

  /// Multiplies how big the model looks (2 keeps detail twice as far).
  double bias = 1;

  /// Draws the model at this level; -1 picks by size.
  int forcedLevel = -1;

  /// How the model changes level; null: its own ([ModelLodInfo.transition]).
  LodTransition? transition;

  /// Below this screen size the model is not drawn; null: its own
  /// ([ModelLodInfo.cullScreenSize]), or the renderer's.
  double? cullScreenSize;

  /// Beyond this distance from the camera the model is not drawn.
  double drawDistance = double.infinity;

  /// Beyond this distance it casts no shadow.
  double shadowDistance = double.infinity;

  /// How many levels coarser its shadow is drawn than the model.
  int shadowLevelOffset = 1;

  // ── What the renderer decided (for the view it was last picked in) ──

  /// The level drawn.
  int level = 0;

  /// The level fading out while [level] fades in; -1 when not fading.
  int fromLevel = -1;

  /// How far a fade has gone, 0 to 1.
  double fade = 1;

  /// Whether it is not drawn (too small or too far), its fade out done.
  bool culled = false;

  /// How much of it shows: 1 whole; less while it fades out at its cull
  /// size or draw distance (or back in), screen-door dithered like a
  /// level's cross-fade; 0 once [culled].
  double presence = 1;

  /// Whether it is fading out at its cull size or draw distance, or back
  /// in.
  bool get fadingAway => presence < 1 && !culled;

  /// How big it looks: its bounding sphere's diameter as a share of the
  /// view's height, before any bias.
  double screenSize = 0;

  /// How far its centre is from the camera.
  double distance = 0;

  /// Whether a fade is under way.
  bool get fading => fromLevel >= 0 && fade < 1;

  /// Whether any of its instances was in the view it was last picked in.
  bool get inView => seenFrame == _pickedFrame;

  /// The frame one of its instances was last in view (the renderer's).
  @internal
  int seenFrame = -1;

  /// How many levels it has, its own included.
  int get levelCount => info?.levelCount ?? 1;

  // ── The renderer's bookkeeping ──

  /// The frame its level was last counted in the renderer's stats.
  @internal
  int countedFrame = -1;

  /// The frame the renderer last listed it in (to pick once).
  @internal
  int listedFrame = -1;

  /// The frame its bounds were last tested for occlusion.
  @internal
  int occlusionFrame = -1;

  /// Where in that frame's test.
  @internal
  int occlusionSlot = -1;

  /// All its instances' bounds together this frame.
  @internal
  Aabb3 get unionBounds => _bounds;

  final Aabb3 _bounds = Aabb3();
  // Whether it is beyond its cull size or draw distance (the margin
  // against flicker keeps it so); [presence] follows.
  bool _hidden = false;
  int _boundsFrame = -1;
  int _pickedFrame = -1;
  Object? _view;
  double _time = 0;
  bool _placed = false;
  final Vector3 _centre = Vector3.zero();

  // Its instances in a scene's stills, and whether their bounds together
  // are to be worked out again.
  List<MeshInstance>? _stills;
  bool _stillsChanged = false;

  /// [instance], of this group, is among a scene's stills now.
  @internal
  void addStill(MeshInstance instance) {
    (_stills ??= []).add(instance);
    _stillsChanged = true;
  }

  /// [instance] no longer is.
  @internal
  void removeStill(MeshInstance instance) {
    _stills?.remove(instance);
    _stillsChanged = true;
  }

  /// One of its still instances moved.
  @internal
  void stillChanged() => _stillsChanged = true;

  /// [pick], for a group of still instances: asked when a frame first comes
  /// upon one of them, so not in every frame. One come upon again after a
  /// while is at once as it should be; nobody saw what it was.
  @internal
  void pickStill(Object view, int frame, Vector3 eye, Matrix4 projection, double time, LodSettings3D settings) {
    if (_pickedFrame == frame) return;
    if (_stillsChanged) {
      _stillsChanged = false;
      _bounds.setEmpty();
      for (final i in _stills ?? const <MeshInstance>[]) {
        _bounds.addBox(i.bounds);
      }
    }
    if (_placed && time - _time > 0.25) {
      _placed = false;
      fromLevel = -1;
      fade = 1;
    }
    pick(view, frame, eye, projection, time, settings);
  }

  /// The union of its instances' bounds this frame: the renderer calls it
  /// for each instance, and the first of a frame starts it afresh.
  @internal
  void include(Aabb3 bounds, int frame) {
    if (_boundsFrame != frame) {
      _boundsFrame = frame;
      _bounds.setFrom(bounds);
      return;
    }
    _bounds.addBox(bounds);
  }

  /// Picks its level for a frame ([frame]) seen from [eye] with
  /// [projection] at [time] seconds, once a frame. The view it was first
  /// picked in ([view]) keeps its state (the margin against flicker,
  /// fades); another view picks without them and changes nothing.
  @internal
  void pick(Object view, int frame, Vector3 eye, Matrix4 projection, double time, LodSettings3D settings) {
    if (_pickedFrame == frame) return;
    _pickedFrame = frame;
    _bounds.centerInto(_centre);
    final dx = _bounds.max.x - _bounds.min.x, dy = _bounds.max.y - _bounds.min.y, dz = _bounds.max.z - _bounds.min.z;
    final radius = 0.5 * math.sqrt(dx * dx + dy * dy + dz * dz);
    final d = _centre.distanceTo(eye);
    final p = projection.storage;
    // perspective: the view is 2·d/p5 high at d; orthographic: 2/p5
    final perspective = p[15] == 0;
    final size = perspective ? (d <= radius ? double.infinity : radius * p[5] / d) : radius * p[5];
    final stateful = _view == null || identical(_view, view);
    if (!stateful) {
      // another view: what it sees, without touching this view's state
      return;
    }
    _view = view;
    screenSize = size;
    distance = d;
    final s = size * bias * settings.bias;
    final info = this.info;
    final cull = cullScreenSize ?? (info != null && info.cullScreenSize > 0 ? info.cullScreenSize : settings.cullScreenSize);
    final dt = _placed ? math.max(0.0, time - _time) : 0.0;
    _time = time;
    final crossFade =
        settings.crossFade && (transition ?? info?.transition ?? LodTransition.crossFade) == LodTransition.crossFade;
    final seconds = info?.fadeSeconds ?? 0.25;
    // hidden: too far, or too small (back once a margin bigger / nearer)
    if (d > drawDistance * (_hidden ? 1 - settings.hysteresis * 0.5 : 1)) {
      _hidden = true;
    } else if (cull > 0) {
      _hidden = _hidden ? s < cull * (1 + settings.hysteresis) : s < cull;
    } else {
      _hidden = false;
    }
    // ...and faded out (or in) over a cross-fade's time, or at once
    if (crossFade && _placed && seconds > 0) {
      final step = dt / seconds;
      presence = _hidden ? math.max(0, presence - step) : math.min(1, presence + step);
    } else {
      presence = _hidden ? 0 : 1;
    }
    culled = presence <= 0;
    final levels = levelCount;
    var target = 0;
    final forced = forcedLevel >= 0 ? forcedLevel : settings.forceLevel;
    if (forced >= 0) {
      target = math.min(forced, levels - 1);
    } else if (info != null) {
      final sizes = info.screenSizes;
      for (var i = 0; i < sizes.length; i++) {
        // a level already reached is left only a margin bigger
        final threshold = i + 1 <= level ? sizes[i] * (1 + settings.hysteresis) : sizes[i];
        if (s < threshold) target = i + 1;
      }
    }
    target = math.min(target, math.min(settings.maxLevel, levels - 1));
    if (target != level) {
      // one fade at a time: a level changing as it fades away pops
      if (crossFade && _placed && seconds > 0 && presence >= 1) {
        fromLevel = level;
        fade = 0;
      } else {
        fromLevel = -1;
        fade = 1;
      }
      level = target;
    } else if (fromLevel >= 0) {
      fade = seconds <= 0 || presence < 1 ? 1 : math.min(1, fade + dt / seconds);
      if (fade >= 1) fromLevel = -1;
    }
    _placed = true;
  }

  /// What its instances' screen-door fade is this frame (the instance's
  /// `normal_0.w`): the level coming in's share while it cross-fades, how
  /// much shows while it fades away, else 0 (drawn whole).
  double get drawnFade => fading
      ? math.max(fade, 1e-3)
      : presence < 1
      ? math.max(presence, 1e-3)
      : 0;

  /// The level a shadow is drawn at, or -1 for none: too far, too small or
  /// culled.
  @internal
  int shadowLevel(LodSettings3D settings) {
    if (culled || distance > shadowDistance) return -1;
    if (screenSize * bias * settings.bias < settings.shadowScreenSize) return -1;
    return math.min(level + shadowLevelOffset, math.min(settings.maxLevel, levelCount - 1));
  }

  /// Starts it afresh: its next pick takes its level at once, no fade.
  void reset() {
    _placed = false;
    _view = null;
    fromLevel = -1;
    fade = 1;
    culled = false;
    _hidden = false;
    presence = 1;
  }
}
