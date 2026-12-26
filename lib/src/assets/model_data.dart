import 'dart:typed_data';

import 'package:just_dart/just_dart.dart';
import 'package:meta/meta.dart';

import 'model_lods.dart';
import 'texture_image.dart';

/// Floats per vertex in [PrimitiveData.vertices]: position (3), normal (3),
/// tangent (4, w = handedness; all zero when the file had none), uv (2),
/// colour (4).
const int kVertexFloats = 16;

/// Floats per vertex in [PrimitiveData.skin]: four joint indices (as
/// floats) and their four weights, which sum to 1.
const int kSkinFloats = 8;

/// Byte offsets of each attribute inside one vertex.
abstract final class VertexOffsets {
  /// Position, 3 floats.
  static const int position = 0;

  /// Normal, 3 floats.
  static const int normal = 12;

  /// Tangent, 4 floats.
  static const int tangent = 24;

  /// Texture coordinate, 2 floats.
  static const int uv = 40;

  /// Vertex colour, 4 floats (linear).
  static const int color = 48;

  /// Bytes per vertex.
  static const int stride = kVertexFloats * 4;
}

/// A model, ready for the GPU: meshes as interleaved vertices and indices,
/// materials, encoded images, the node tree and its lights. In the file's
/// own axes (glTF: +Y up); the renderer corrects axes once, at the root.
///
/// Plain data with no GPU objects, so it can be built in a background
/// isolate and sent back.
final class ModelData {
  /// A model.
  ModelData({
    required this.name,
    required this.meshes,
    required this.materials,
    required this.textures,
    required this.images,
    required this.nodes,
    required this.roots,
    required this.lights,
    required this.bounds,
    this.skins = const [],
    this.animations = const [],
    this.warnings = const [],
    this.lods,
  });

  /// Where it came from.
  final String name;

  /// Its levels of detail, when they were built (each primitive's in
  /// [PrimitiveData.lods]); null for none.
  final ModelLodInfo? lods;

  /// Where each mesh node's morph target weights sit in a pose.
  late final MorphLayout morphs = MorphLayout._of(this);

  /// Meshes, by glTF mesh index.
  final List<MeshData> meshes;

  /// Materials, by glTF material index.
  final List<Material3DData> materials;

  /// Textures, by glTF texture index.
  final List<TextureData> textures;

  /// Images (still encoded), by glTF image index.
  final List<ImageData> images;

  /// Nodes, by glTF node index.
  final List<NodeData> nodes;

  /// The nodes of the scene shown, with no parent.
  final List<int> roots;

  /// Lights (`KHR_lights_punctual`), by index.
  final List<Light3DData> lights;

  /// Bounds of every mesh instance in the scene, in model space (skinned
  /// meshes in their bind pose).
  final Aabb3 bounds;

  /// Skins, by glTF skin index.
  final List<SkinData> skins;

  /// Animations, by glTF animation index.
  final List<AnimationData> animations;

  /// Things the loader skipped or approximated, for the editor to show.
  final List<String> warnings;

  /// This model with every image's pixels let go of (its bytes and levels
  /// empty; mime types and names kept): what is kept once the textures are
  /// on the GPU, so a cooked file's or a GLB's buffer can be freed.
  ModelData withoutImages() => ModelData(
    name: name,
    meshes: meshes,
    materials: materials,
    textures: textures,
    images: [
      for (final image in images)
        ImageData(Uint8List(0), image.mimeType, image.name),
    ],
    nodes: nodes,
    roots: roots,
    lights: lights,
    bounds: bounds,
    skins: skins,
    animations: animations,
    warnings: warnings,
    lods: lods,
  );

  /// Calls [visit] for every node of the shown scene, parents first, with
  /// its transform relative to the model's root.
  void forEachNode(void Function(int node, Matrix4 modelFromNode) visit) {
    void walk(int index, Matrix4 parent) {
      final node = nodes[index];
      final world = parent.multiplied(node.local);
      visit(index, world);
      for (final child in node.children) {
        walk(child, world);
      }
    }

    for (final root in roots) {
      walk(root, Matrix4.identity());
    }
  }
}

/// One glTF mesh.
final class MeshData {
  /// A mesh of [primitives], its morph targets at [weights] at rest and
  /// called [targetNames].
  const MeshData(
    this.name,
    this.primitives, {
    this.weights = const [],
    this.targetNames = const [],
  });

  /// Its name in the file.
  final String? name;

  /// Its parts, each with one material.
  final List<PrimitiveData> primitives;

  /// Its morph targets' weights at rest (glTF `mesh.weights`), one per
  /// target; empty for all 0.
  final List<double> weights;

  /// Its morph targets' names (glTF `extras.targetNames`), one per target;
  /// empty when the file gives none.
  final List<String> targetNames;

  /// How many morph targets it has.
  int get targetCount {
    var n = weights.length;
    for (final p in primitives) {
      if (p.targets.length > n) n = p.targets.length;
    }
    return n;
  }

  /// Target [index]'s name: the file's, else `target <index>`.
  String targetName(int index) =>
      index < targetNames.length && targetNames[index].isNotEmpty
      ? targetNames[index]
      : 'target $index';
}

/// One morph target of a primitive — a face shape: how far each vertex
/// moves, and its normal turns, at full weight.
final class MorphTargetData {
  /// A target moving positions by [positions] and normals by [normals].
  const MorphTargetData({this.positions, this.normals});

  /// Three floats per vertex: each position's offset; null for none.
  final Float32List? positions;

  /// Three floats per vertex: each normal's offset; null for none.
  final Float32List? normals;
}

/// Where each mesh node's morph target weights sit in a pose's weights
/// ([ModelData.morphs]): a run per node whose mesh has targets, in node
/// order.
final class MorphLayout {
  MorphLayout._(this.offsets, this.counts, this.defaults, this.names);

  factory MorphLayout._of(ModelData model) {
    final offsets = Int32List(model.nodes.length)
      ..fillRange(0, model.nodes.length, -1);
    final counts = Int32List(model.nodes.length);
    final defaults = <double>[];
    final names = <String>[];
    for (var n = 0; n < model.nodes.length; n++) {
      final m = model.nodes[n].mesh;
      if (m == null || m >= model.meshes.length) continue;
      final mesh = model.meshes[m];
      final count = mesh.targetCount;
      if (count == 0) continue;
      offsets[n] = defaults.length;
      counts[n] = count;
      for (var t = 0; t < count; t++) {
        defaults.add(t < mesh.weights.length ? mesh.weights[t] : 0);
        names.add(mesh.targetName(t));
      }
    }
    return MorphLayout._(
      offsets,
      counts,
      Float32List.fromList(defaults),
      List.unmodifiable(names),
    );
  }

  /// Per node: where its weights start, or -1 for none.
  final Int32List offsets;

  /// Per node: how many weights it has.
  final Int32List counts;

  /// Every weight at rest.
  final Float32List defaults;

  /// Every weight's target name.
  final List<String> names;

  /// How many weights in all.
  int get length => defaults.length;
}

/// Triangles with one material.
final class PrimitiveData {
  /// A triangle list.
  PrimitiveData({
    required this.vertices,
    required this.indices,
    required this.material,
    required this.bounds,
    required this.hasTangents,
    this.skin,
    this.targets = const [],
    this.lods = const [],
  });

  /// [kVertexFloats] floats per vertex.
  final Float32List vertices;

  /// Three per triangle.
  final Uint32List indices;

  /// Material index, or null for the default material.
  final int? material;

  /// Local bounds of the positions.
  final Aabb3 bounds;

  /// Whether tangents came from the file (otherwise the shader derives them).
  final bool hasTangents;

  /// [kSkinFloats] floats per vertex (joints, weights) when the primitive is
  /// skinned, else null.
  final Float32List? skin;

  /// Its morph targets, in the mesh's order; empty for none.
  final List<MorphTargetData> targets;

  /// Its levels of detail after its own (level 1 on): each the same
  /// vertices with fewer triangles, empty where the part is dropped. One a
  /// level of the model's ([ModelData.lods]); none when it has none.
  final List<PrimitiveLod> lods;

  /// How many vertices there are.
  int get vertexCount => vertices.length ~/ kVertexFloats;

  /// [vertices] and [skin] as the GPU holds them (`VertexPacking`), when
  /// whatever read the model made them ready: the upload takes them, and
  /// lets go of them.
  @internal
  ({ByteData vertices, ByteData? skin})? packed;
}

/// How a material treats alpha.
enum AlphaMode {
  /// Alpha ignored.
  opaque,

  /// Fragments below the cutoff are discarded.
  mask,

  /// Blended, drawn after opaque geometry, back to front.
  blend,
}

/// A glTF metallic-roughness material, with the extensions this renderer
/// reads (`KHR_materials_unlit`, `KHR_materials_emissive_strength`,
/// `KHR_texture_transform`).
final class Material3DData {
  /// A material; defaults are the glTF spec's.
  const Material3DData({
    this.name,
    this.baseColor = const (1.0, 1.0, 1.0, 1.0),
    this.baseColorTexture,
    this.metallic = 1.0,
    this.roughness = 1.0,
    this.metallicRoughnessTexture,
    this.normalTexture,
    this.normalScale = 1.0,
    this.occlusionTexture,
    this.occlusionStrength = 1.0,
    this.emissive = const (0.0, 0.0, 0.0),
    this.emissiveTexture,
    this.emissiveStrength = 1.0,
    this.alphaMode = AlphaMode.opaque,
    this.alphaCutoff = 0.5,
    this.doubleSided = false,
    this.unlit = false,
    this.uvMode = UvMode.natural,
    this.layered = false,
    this.layerTiling = const (1.0, 1.0, 1.0, 1.0),
    this.glowsAtNight = false,
  });

  /// The material used where a primitive names none.
  static const Material3DData fallback = Material3DData(name: 'default');

  /// Name in the file.
  final String? name;

  /// Linear RGBA multiplier.
  final (double, double, double, double) baseColor;

  /// sRGB base colour texture.
  final TextureRef? baseColorTexture;

  /// Metalness, 0..1.
  final double metallic;

  /// Roughness, 0..1.
  final double roughness;

  /// Roughness in G, metalness in B.
  final TextureRef? metallicRoughnessTexture;

  /// Tangent-space normal map.
  final TextureRef? normalTexture;

  /// Scale of the normal map's x and y.
  final double normalScale;

  /// Ambient occlusion in R.
  final TextureRef? occlusionTexture;

  /// How much occlusion applies, 0..1.
  final double occlusionStrength;

  /// Linear emissive colour.
  final (double, double, double) emissive;

  /// sRGB emissive texture.
  final TextureRef? emissiveTexture;

  /// `KHR_materials_emissive_strength` multiplier.
  final double emissiveStrength;

  /// How alpha is used.
  final AlphaMode alphaMode;

  /// Cutoff for [AlphaMode.mask].
  final double alphaCutoff;

  /// Whether back faces are drawn too.
  final bool doubleSided;

  /// `KHR_materials_unlit`: base colour only, no lighting.
  final bool unlit;

  /// Where its textures are read: the mesh's own UVs, or the world's
  /// coordinates seen along the face's main axis — tiled per metre by the
  /// base colour texture's scale, the same on every face and size.
  final UvMode uvMode;

  /// Four colour layers instead of the maps: base colour, metal-rough,
  /// normal and occlusion hold the layers, blended by the vertex colour
  /// (R, G, B, A weigh them) and read in world coordinates tiled per metre
  /// by [layerTiling]. What a terrain is painted with. No normal map then.
  final bool layered;

  /// How many times each of the four layers repeats per metre.
  final (double, double, double, double) layerTiling;

  /// Whether its emissive glows by night only, as much as the scene's
  /// `Environment.night` says: lit windows, street lamps. Not for a
  /// [layered] material, which has no emissive.
  final bool glowsAtNight;

  /// This material with the given fields changed; every other field,
  /// [uvMode], [layered] and [layerTiling] included, kept.
  Material3DData copyWith({
    String? name,
    (double, double, double, double)? baseColor,
    TextureRef? baseColorTexture,
    double? metallic,
    double? roughness,
    TextureRef? metallicRoughnessTexture,
    TextureRef? normalTexture,
    double? normalScale,
    TextureRef? occlusionTexture,
    double? occlusionStrength,
    (double, double, double)? emissive,
    TextureRef? emissiveTexture,
    double? emissiveStrength,
    AlphaMode? alphaMode,
    double? alphaCutoff,
    bool? doubleSided,
    bool? unlit,
    UvMode? uvMode,
    bool? layered,
    (double, double, double, double)? layerTiling,
    bool? glowsAtNight,
  }) => Material3DData(
    name: name ?? this.name,
    baseColor: baseColor ?? this.baseColor,
    baseColorTexture: baseColorTexture ?? this.baseColorTexture,
    metallic: metallic ?? this.metallic,
    roughness: roughness ?? this.roughness,
    metallicRoughnessTexture:
        metallicRoughnessTexture ?? this.metallicRoughnessTexture,
    normalTexture: normalTexture ?? this.normalTexture,
    normalScale: normalScale ?? this.normalScale,
    occlusionTexture: occlusionTexture ?? this.occlusionTexture,
    occlusionStrength: occlusionStrength ?? this.occlusionStrength,
    emissive: emissive ?? this.emissive,
    emissiveTexture: emissiveTexture ?? this.emissiveTexture,
    emissiveStrength: emissiveStrength ?? this.emissiveStrength,
    alphaMode: alphaMode ?? this.alphaMode,
    alphaCutoff: alphaCutoff ?? this.alphaCutoff,
    doubleSided: doubleSided ?? this.doubleSided,
    unlit: unlit ?? this.unlit,
    uvMode: uvMode ?? this.uvMode,
    layered: layered ?? this.layered,
    layerTiling: layerTiling ?? this.layerTiling,
    glowsAtNight: glowsAtNight ?? this.glowsAtNight,
  );
}

/// Where a material's textures are read.
enum UvMode {
  /// The mesh's own texture coordinates.
  natural,

  /// The world's, seen along each face's main axis: a texture tiles the
  /// same way on every face, whatever the mesh's size.
  world,
}

/// A material's use of a texture.
final class TextureRef {
  /// Texture [texture] read with UV set [texCoord] and an optional
  /// `KHR_texture_transform`.
  const TextureRef(
    this.texture, {
    this.texCoord = 0,
    this.offset = const (0.0, 0.0),
    this.scale = const (1.0, 1.0),
    this.rotation = 0.0,
  });

  /// Texture index.
  final int texture;

  /// UV set. Only set 0 is loaded: a texture naming another reads set 0,
  /// and the loader says so in `ModelData.warnings`.
  final int texCoord;

  /// UV offset.
  final (double, double) offset;

  /// UV scale.
  final (double, double) scale;

  /// UV rotation, radians.
  final double rotation;

  /// Whether it moves UVs at all.
  bool get hasTransform =>
      offset != (0.0, 0.0) || scale != (1.0, 1.0) || rotation != 0.0;
}

/// A texture: an image and how to sample it.
final class TextureData {
  /// Image [image] (null when the file's source is unsupported).
  const TextureData(this.image, this.sampler);

  /// Image index.
  final int? image;

  /// Sampling.
  final SamplerData sampler;
}

/// glTF sampler state (GL enum values).
final class SamplerData {
  /// Defaults: linear, linear-mipmap-linear, repeat.
  const SamplerData({
    this.magFilter = 9729,
    this.minFilter = 9987,
    this.wrapS = 10497,
    this.wrapT = 10497,
  });

  /// GL_NEAREST 9728 or GL_LINEAR 9729.
  final int magFilter;

  /// GL minification filter.
  final int minFilter;

  /// GL wrap mode for u: 33071 clamp, 33648 mirror, 10497 repeat.
  final int wrapS;

  /// GL wrap mode for v.
  final int wrapT;
}

/// An image as stored in the file (PNG, JPEG, …).
final class ImageData {
  /// Encoded [bytes] of [mimeType]; or, from a cooked model, ready
  /// [levels] (and [bytes] empty).
  const ImageData(
    this.bytes,
    this.mimeType,
    this.name, {
    this.levels,
    this.levelsSrgb = true,
  });

  /// The encoded image.
  final Uint8List bytes;

  /// Decoded levels, largest first, made when the model was cooked: plain
  /// pixels ([RgbaImage]) or packed in the GPU's blocks ([PackedImage]) —
  /// null for an image still to be decoded. The upload uses them as they
  /// are, without decoding or building mips.
  final List<LevelImage>? levels;

  /// Whether [levels] were averaged in sRGB (a colour map's) rather than
  /// linearly (a data map's).
  final bool levelsSrgb;

  /// `image/png`, `image/jpeg`, … or null when the file did not say.
  final String? mimeType;

  /// Name or URI, for messages.
  final String? name;
}

/// A node of the model's tree.
final class NodeData {
  /// A node with its [local] transform.
  NodeData({
    required this.name,
    required this.local,
    required this.children,
    this.mesh,
    this.skin,
    this.light,
    this.translation,
    this.rotation,
    this.scale,
  });

  /// Name in the file.
  final String? name;

  /// Transform relative to its parent.
  final Matrix4 local;

  /// Child node indices.
  final List<int> children;

  /// Mesh index.
  final int? mesh;

  /// Skin index.
  final int? skin;

  /// Light index (`KHR_lights_punctual`).
  final int? light;

  /// The rest pose's translation, rotation and scale, when the file gave
  /// them (an animated node always does); null for a node given as a
  /// matrix, which can't be animated.
  final Vector3? translation;

  /// See [translation].
  final Quaternion? rotation;

  /// See [translation].
  final Vector3? scale;
}

/// A glTF skin: the nodes that are its joints and how the mesh sat on them.
final class SkinData {
  /// A skin over [joints].
  const SkinData({
    this.name,
    required this.joints,
    required this.inverseBindMatrices,
    this.skeleton,
  });

  /// Name in the file.
  final String? name;

  /// Node index of each joint; a vertex's joint index points into this.
  final List<int> joints;

  /// One column-major 4x4 matrix (16 floats) per joint, taking a vertex
  /// from model space to the joint's space at bind time.
  final Float32List inverseBindMatrices;

  /// The skeleton's root node, when the file names it.
  final int? skeleton;
}

/// What an animation channel moves.
enum AnimationPath {
  /// A node's translation.
  translation,

  /// A node's rotation.
  rotation,

  /// A node's scale.
  scale,

  /// Morph target weights (not played yet).
  weights,
}

/// How values between keys are found.
enum AnimationInterpolation {
  /// Straight lines; rotations by spherical interpolation.
  linear,

  /// Each key's value holds until the next.
  step,

  /// Hermite curves with tangents stored beside each key.
  cubicSpline,
}

/// Keyframes: times and values.
final class AnimationSamplerData {
  /// Keys at [input] times with [output] values ([width] floats each; three
  /// per key for [AnimationInterpolation.cubicSpline]: in-tangent, value,
  /// out-tangent).
  const AnimationSamplerData({
    required this.input,
    required this.output,
    required this.interpolation,
    required this.width,
  });

  /// Key times in seconds, increasing.
  final Float32List input;

  /// Key values.
  final Float32List output;

  /// How to interpolate.
  final AnimationInterpolation interpolation;

  /// Floats per value: 3 (translation, scale) or 4 (rotation).
  final int width;
}

/// One animated property of one node.
final class AnimationChannelData {
  /// [path] of [node] driven by sampler [sampler].
  const AnimationChannelData({
    required this.sampler,
    required this.node,
    required this.path,
  });

  /// Sampler index in its animation.
  final int sampler;

  /// Node index.
  final int node;

  /// What it moves.
  final AnimationPath path;
}

/// A glTF animation (a clip).
final class AnimationData {
  /// An animation of [channels] reading [samplers].
  const AnimationData({
    required this.name,
    required this.channels,
    required this.samplers,
    required this.duration,
  });

  /// Its name: the file's, or `animation <index>`.
  final String name;

  /// What it moves.
  final List<AnimationChannelData> channels;

  /// Keyframes.
  final List<AnimationSamplerData> samplers;

  /// The last key time, in seconds.
  final double duration;
}

/// The kind of a 3-D light: what a model's light ([Light3DData]) is, what
/// the renderer draws (`Punctual3DLight`), and what just_game_engine's
/// `Light3DComponent` saves (by value name).
enum Light3DKind {
  /// Light from far away along one direction: the sun.
  directional,

  /// Light from a position in every direction.
  point,

  /// A cone of light from a position along one direction.
  spot,
}

/// `KHR_lights_punctual`: a light pointing down its node's -Z.
final class Light3DData {
  /// A light.
  const Light3DData({
    required this.kind,
    this.name,
    this.color = const (1.0, 1.0, 1.0),
    this.intensity = 1.0,
    this.range,
    this.innerConeAngle = 0.0,
    this.outerConeAngle = 0.7853981633974483,
  });

  /// Directional, point or spot.
  final Light3DKind kind;

  /// Name in the file.
  final String? name;

  /// Linear colour.
  final (double, double, double) color;

  /// Lux (directional) or candela (point, spot).
  final double intensity;

  /// Where it stops, or null for no limit.
  final double? range;

  /// Spot: full intensity inside this angle.
  final double innerConeAngle;

  /// Spot: no light outside this angle.
  final double outerConeAngle;
}
