import 'dart:typed_data';

import 'model_data.dart';

/// How a model changes from one level of detail to the next.
enum LodTransition {
  /// A short screen-door fade: both levels drawn for a moment, the coarser
  /// one dithered in as the finer one dithers out. Nothing pops.
  crossFade,

  /// An instant switch (with a margin, so it doesn't flicker back).
  pop,
}

/// One level of detail of a model: how far it is simplified, and when it
/// is drawn.
final class LodLevelSettings {
  /// A level of [ratio] of the model's triangles, at most [maxError] off its
  /// shape (relative to its size), drawn while the model looks smaller than
  /// [screenSize].
  const LodLevelSettings({required this.ratio, this.maxError = 0.05, required this.screenSize});

  /// Reads a level saved by [toJson]; anything missing keeps a default.
  factory LodLevelSettings.fromJson(Map<String, dynamic> json) => LodLevelSettings(
    ratio: _num(json['ratio']) ?? 0.5,
    maxError: _num(json['maxError']) ?? 0.05,
    screenSize: _num(json['screenSize']) ?? 0.25,
  );

  /// The share of the model's triangles kept (0–1).
  final double ratio;

  /// How far the level may be off the model's shape, relative to its size
  /// (0.01 = 1%): it keeps more triangles than [ratio] rather than go
  /// further.
  final double maxError;

  /// The level is drawn once the model looks smaller than this: its
  /// bounding sphere's diameter as a share of the view's height (1 fills
  /// the screen top to bottom).
  final double screenSize;

  /// The level as saved.
  Map<String, dynamic> toJson() => {'ratio': ratio, 'maxError': maxError, 'screenSize': screenSize};

  @override
  bool operator ==(Object other) =>
      other is LodLevelSettings &&
      other.ratio == ratio &&
      other.maxError == maxError &&
      other.screenSize == screenSize;

  @override
  int get hashCode => Object.hash(ratio, maxError, screenSize);
}

/// How a model's levels of detail are built (when it is cooked) and used.
/// Part of its import settings (`ModelImportSettings.lods`).
final class ModelLodSettings {
  /// Levels of detail, coarsest last.
  const ModelLodSettings({
    this.levels = const [],
    this.cullScreenSize = 0,
    this.transition = LodTransition.crossFade,
    this.fadeSeconds = 0.25,
    this.partScreenSize = 0,
    this.normalWeight = 0.5,
    this.uvWeight = 0.5,
    this.skinWeight = 1,
  });

  /// For a character: three levels from a few metres away, 2% off at
  /// most up close, its small parts dropped when it is a few pixels tall.
  static const ModelLodSettings character = ModelLodSettings(
    levels: [
      LodLevelSettings(ratio: 0.5, maxError: 0.01, screenSize: 0.3),
      LodLevelSettings(ratio: 0.2, maxError: 0.03, screenSize: 0.12),
      LodLevelSettings(ratio: 0.06, maxError: 0.1, screenSize: 0.05),
    ],
    cullScreenSize: 0.004,
    partScreenSize: 0.02,
  );

  /// For a prop: two levels, then gone when it is a dot.
  static const ModelLodSettings prop = ModelLodSettings(
    levels: [
      LodLevelSettings(ratio: 0.4, maxError: 0.02, screenSize: 0.2),
      LodLevelSettings(ratio: 0.12, maxError: 0.08, screenSize: 0.06),
    ],
    cullScreenSize: 0.01,
    partScreenSize: 0.03,
  );

  /// Reads settings saved by [toJson]; anything missing keeps a default.
  factory ModelLodSettings.fromJson(Map<String, dynamic> json) => ModelLodSettings(
    levels: [
      for (final l in (json['levels'] as List? ?? const []))
        if (l is Map) LodLevelSettings.fromJson(l.cast<String, dynamic>()),
    ],
    cullScreenSize: _num(json['cullScreenSize']) ?? 0,
    transition: LodTransition.values.firstWhere(
      (t) => t.name == json['transition'],
      orElse: () => LodTransition.crossFade,
    ),
    fadeSeconds: _num(json['fadeSeconds']) ?? 0.25,
    partScreenSize: _num(json['partScreenSize']) ?? 0,
    normalWeight: _num(json['normalWeight']) ?? 0.5,
    uvWeight: _num(json['uvWeight']) ?? 0.5,
    skinWeight: _num(json['skinWeight']) ?? 1,
  );

  /// The levels after the model as it is (level 0), finest first: each
  /// with fewer triangles and a smaller [LodLevelSettings.screenSize] than
  /// the one before.
  final List<LodLevelSettings> levels;

  /// Below this screen size the model is not drawn at all; 0 never culls.
  final double cullScreenSize;

  /// How the model changes level, unless an entity says otherwise.
  final LodTransition transition;

  /// How long a cross-fade takes.
  final double fadeSeconds;

  /// A part of the model (a primitive: a rifle's trigger, a bolt) smaller
  /// than this share of the model's size is dropped from the levels the
  /// model is drawn so small at that the part would be under a pixel or two:
  /// fewer draws. 0 keeps every part.
  final double partScreenSize;

  /// How much normals weigh against position in what simplifying keeps.
  final double normalWeight;

  /// How much texture coordinates weigh.
  final double uvWeight;

  /// How much skin weights weigh: a vertex between bones that bend apart
  /// keeps its place longer.
  final double skinWeight;

  /// Whether it makes any level.
  bool get isEmpty => levels.isEmpty;

  /// The settings as saved.
  Map<String, dynamic> toJson() => {
    'levels': [for (final l in levels) l.toJson()],
    'cullScreenSize': cullScreenSize,
    'transition': transition.name,
    'fadeSeconds': fadeSeconds,
    'partScreenSize': partScreenSize,
    'normalWeight': normalWeight,
    'uvWeight': uvWeight,
    'skinWeight': skinWeight,
  };

  /// These settings with some changed.
  ModelLodSettings copyWith({
    List<LodLevelSettings>? levels,
    double? cullScreenSize,
    LodTransition? transition,
    double? fadeSeconds,
    double? partScreenSize,
    double? normalWeight,
    double? uvWeight,
    double? skinWeight,
  }) => ModelLodSettings(
    levels: levels ?? this.levels,
    cullScreenSize: cullScreenSize ?? this.cullScreenSize,
    transition: transition ?? this.transition,
    fadeSeconds: fadeSeconds ?? this.fadeSeconds,
    partScreenSize: partScreenSize ?? this.partScreenSize,
    normalWeight: normalWeight ?? this.normalWeight,
    uvWeight: uvWeight ?? this.uvWeight,
    skinWeight: skinWeight ?? this.skinWeight,
  );

  @override
  bool operator ==(Object other) =>
      other is ModelLodSettings &&
      _sameLevels(other.levels, levels) &&
      other.cullScreenSize == cullScreenSize &&
      other.transition == transition &&
      other.fadeSeconds == fadeSeconds &&
      other.partScreenSize == partScreenSize &&
      other.normalWeight == normalWeight &&
      other.uvWeight == uvWeight &&
      other.skinWeight == skinWeight;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(levels),
    cullScreenSize,
    transition,
    fadeSeconds,
    partScreenSize,
    normalWeight,
    uvWeight,
    skinWeight,
  );

  static bool _sameLevels(List<LodLevelSettings> a, List<LodLevelSettings> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// What a model holds of its levels of detail once they are built: when each
/// is drawn, and what each made. Level 0 is the model as it is; level i
/// (from 1) is drawn below `screenSizes[i - 1]`.
final class ModelLodInfo {
  /// What a model's levels of detail made, and when each is drawn.
  const ModelLodInfo({
    required this.screenSizes,
    this.cullScreenSize = 0,
    this.transition = LodTransition.crossFade,
    this.fadeSeconds = 0.25,
    this.triangles = const [],
    this.errors = const [],
  });

  /// Reads info saved by [toJson].
  factory ModelLodInfo.fromJson(Map<String, dynamic> json) => ModelLodInfo(
    screenSizes: [for (final s in (json['screenSizes'] as List? ?? const [])) (s as num).toDouble()],
    cullScreenSize: _num(json['cullScreenSize']) ?? 0,
    transition: LodTransition.values.firstWhere(
      (t) => t.name == json['transition'],
      orElse: () => LodTransition.crossFade,
    ),
    fadeSeconds: _num(json['fadeSeconds']) ?? 0.25,
    triangles: [for (final t in (json['triangles'] as List? ?? const [])) t as int],
    errors: [for (final e in (json['errors'] as List? ?? const [])) (e as num).toDouble()],
  );

  /// The screen size below which each level after the first is drawn,
  /// falling.
  final List<double> screenSizes;

  /// Below this the model is not drawn; 0 never.
  final double cullScreenSize;

  /// How the model changes level, unless an entity says otherwise.
  final LodTransition transition;

  /// How long a cross-fade takes.
  final double fadeSeconds;

  /// Triangles at each level, the first the model's own.
  final List<int> triangles;

  /// How far each level is off the model's shape, relative to its size.
  final List<double> errors;

  /// How many levels in all, the model's own included.
  int get levelCount => screenSizes.length + 1;

  /// The info as saved.
  Map<String, dynamic> toJson() => {
    'screenSizes': screenSizes,
    'cullScreenSize': cullScreenSize,
    'transition': transition.name,
    'fadeSeconds': fadeSeconds,
    'triangles': triangles,
    'errors': errors,
  };
}

/// One primitive at one level of detail: its triangles, indexing the
/// primitive's own vertices. Empty when the part is dropped at that level.
final class PrimitiveLod {
  /// A level of [indices], [error] off the primitive's shape.
  const PrimitiveLod(this.indices, {this.error = 0});

  /// Its triangles: three indices each, into the primitive's vertices.
  final Uint32List indices;

  /// How far it is off the primitive's shape, relative to its size.
  final double error;

  /// Whether the part is dropped at this level.
  bool get isEmpty => indices.isEmpty;
}

/// Builds a model's levels of detail when it is cooked (`cookModel`): given
/// to the cooker by whatever can simplify meshes (just_lod_kit's, on
/// meshoptimizer). Returns [data] with each primitive's
/// [PrimitiveData.lods] and the model's [ModelData.lods].
abstract interface class ModelLodBuilder {
  /// What tools that cook models (an editor's) build levels of detail with:
  /// set by a kit that can (just_lod_kit's `LodKit.install`). Null: models
  /// are cooked without them, with a warning.
  static ModelLodBuilder? installed;

  /// A name for what built them, kept in what the cooker stamps (so models
  /// are cooked again when it changes).
  String get id;

  /// [data] with its levels of detail built by [settings].
  ModelData build(ModelData data, ModelLodSettings settings);
}

double? _num(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
