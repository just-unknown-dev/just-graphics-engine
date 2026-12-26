import 'dart:async';
import 'dart:math' as math;

import '../assets/texture_image.dart';
import '../gpu/gpu_device.dart';
import '../gpu/gpu_formats.dart';
import 'gpu_model.dart';

/// One texture whose big mip levels stream: a model's map uploaded from
/// [TextureStreaming.startSize] down ([small], always there), its bigger
/// levels read again ([load]) and put in its materials' place while it is
/// seen big enough to need them, dropped once it has not been for a while.
final class StreamedTexture {
  /// A texture drawn as [small] until its bigger levels are [load]ed.
  StreamedTexture({
    required this.small,
    required this.fullSize,
    required this.levels,
    required this.load,
    required this.format,
  });

  /// Its levels from [TextureStreaming.startSize] down: what is drawn
  /// while the big ones are not there.
  final GpuTexture small;

  /// Its top level's larger side, in pixels.
  final int fullSize;

  /// How many levels the whole texture has.
  final int levels;

  /// Reads its whole chain again (largest first); null when it cannot.
  final Future<List<LevelImage>?> Function() load;

  /// The format it is made in.
  final GpuFormat format;

  /// The materials and map slots it is in, and the samplers they read it
  /// with.
  final List<(GpuMaterial, int)> users = [];

  /// Its bigger levels, while they are in.
  GpuTexture? big;

  /// [big]'s larger side; 0 while it is not in.
  int bigSize = 0;

  /// The most pixels across any of its materials covered on screen in
  /// [wantedFrame].
  double wanted = 0;

  /// The frame [wanted] is of.
  int wantedFrame = -1;

  /// The last frame it was seen needing more than [small].
  int neededFrame = -1;

  /// Whether its levels are being read.
  bool loading = false;

  /// Whether reading them failed (not tried again).
  bool failed = false;

  /// Bytes [big] holds.
  int get bytes => big?.desc.bytes ?? 0;

  /// Bytes it takes from a level [size] pixels on its larger side down.
  int bytesAt(int size) {
    final s = small.desc;
    var w = s.width, h = s.height;
    while (math.max(w, h) < size) {
      w *= 2;
      h *= 2;
    }
    return format.bytesFor(w, h) * 4 ~/ 3;
  }

  /// Its larger side as drawn now.
  int get size => bigSize > 0 ? bigSize : math.max(small.desc.width, small.desc.height);

  /// Seen covering [pixels] across in frame [frame].
  void want(double pixels, int frame) {
    if (wantedFrame != frame) {
      wantedFrame = frame;
      wanted = 0;
    }
    if (pixels > wanted) wanted = pixels;
  }

  /// [texture] in its materials' place.
  void swapIn(GpuTexture texture) {
    for (final (material, slot) in users) {
      final (_, sampler) = material.textures[slot];
      material.textures[slot] = (texture, sampler);
    }
  }
}

/// Texture mip streaming ([Renderer3D.textureStreaming]): a model's maps
/// bigger than [startSize] are uploaded from that size down; while one is
/// drawn covering more pixels on screen than it holds ([texelsPerPixel]
/// texels a pixel), its bigger levels are read again and put in — at most
/// [loadsAtOnce] at a time — and once it has not needed them for
/// [dropAfterFrames] frames, or the big levels in exceed [budgetBytes]
/// (those needed longest ago going first), they are dropped again.
///
/// Off by default: switch it on before models are uploaded (the uploader
/// splits textures as it uploads). A model streams only when its loader
/// can read it again (`ModelUploader.upload`'s `reload`): the engine's
/// model loader can.
final class TextureStreaming {
  /// Whether textures are split as they are uploaded.
  bool enabled = false;

  /// The larger side, in pixels, textures start at.
  int startSize = 128;

  /// Texels wanted a pixel a material covers on screen: more for maps
  /// that repeat across a mesh, less to save memory.
  double texelsPerPixel = 1;

  /// Textures read at once.
  int loadsAtOnce = 2;

  /// Frames a texture keeps its big levels after it last needed them.
  int dropAfterFrames = 180;

  /// How many bytes of big levels may be in; null: no limit.
  int? budgetBytes;

  final List<StreamedTexture> _textures = [];

  /// Every texture streaming.
  List<StreamedTexture> get textures => List.unmodifiable(_textures);

  // ── Numbers ──

  /// Big levels put in and dropped so far.
  int upgrades = 0, downgrades = 0;

  /// Textures with their big levels in, and the bytes those hold.
  int get bigCount => _textures.where((t) => t.big != null).length;

  /// Bytes of big levels in.
  int get bigBytes => _textures.fold(0, (n, t) => n + t.bytes);

  /// Starts streaming [texture].
  void add(StreamedTexture texture) => _textures.add(texture);

  /// Stops streaming [model]'s maps: it was let go of.
  void removeModel(GpuModel model) {
    final materials = model.materials.toSet();
    _textures.removeWhere((t) => t.users.every((u) => materials.contains(u.$1)));
  }

  /// After frame [frame] was drawn: reads what is seen too small, drops
  /// what has not been needed for a while or is over budget. [make] makes
  /// a texture of levels in [StreamedTexture.format].
  void update(int frame, GpuTexture Function(StreamedTexture texture, List<LevelImage> levels) make) {
    _frame = frame;
    if (_textures.isEmpty) return;
    var reading = _textures.where((t) => t.loading).length;
    for (final t in _textures) {
      final seen = t.wantedFrame >= frame - 1;
      final want = seen ? _sizeFor(t.wanted * texelsPerPixel, t) : 0;
      if (want > math.max(t.small.desc.width, t.small.desc.height)) t.neededFrame = frame;
      // more than it holds: read the bigger levels, if there is room
      if (want > t.size && !t.loading && !t.failed && reading < loadsAtOnce && _roomFor(want, t, frame)) {
        reading++;
        t.loading = true;
        unawaited(
          t.load().then(
            (levels) {
              t.loading = false;
              if (levels == null || levels.isEmpty) {
                t.failed = true;
                return;
              }
              // from the level the screen asks for down
              var first = 0;
              while (first < levels.length - 1 && math.max(levels[first].width, levels[first].height) > want) {
                first++;
              }
              while (first > 0 && !levels[first].canBeTop) {
                first--;
              }
              final top = math.max(levels[first].width, levels[first].height);
              if (top <= math.max(t.small.desc.width, t.small.desc.height) || top <= t.bigSize) return;
              final budget = budgetBytes;
              if (budget != null && bigBytes - t.bytes + t.bytesAt(top) > budget) return;
              final texture = make(t, levels.sublist(first));
              t
                ..big = texture
                ..bigSize = top
                ..swapIn(texture);
              upgrades++;
            },
            onError: (Object _) {
              t
                ..loading = false
                ..failed = true;
            },
          ),
        );
      }
      // not needed for a while: back to the small one
      if (t.big != null && frame - t.neededFrame > dropAfterFrames) _drop(t);
    }
    final budget = budgetBytes;
    if (budget != null) {
      var bytes = bigBytes;
      if (bytes > budget) {
        final big = _textures.where((t) => t.big != null).toList()..sort((a, b) => a.neededFrame.compareTo(b.neededFrame));
        for (final t in big) {
          if (bytes <= budget) break;
          bytes -= t.bytes;
          _drop(t);
        }
      }
    }
  }

  /// Drops big levels not needed in the last frames, those needed longest
  /// ago first, until about [bytes] are free (all of them when null).
  /// Returns how much went. What is needed now stays: [budgetBytes] is
  /// what holds that down.
  int release(int? bytes) {
    final big = _textures.where((t) => t.big != null).toList()..sort((a, b) => a.neededFrame.compareTo(b.neededFrame));
    var freed = 0;
    for (final t in big) {
      if (t.neededFrame >= _frame - 2 || (bytes != null && freed >= bytes)) break;
      freed += t.bytes;
      _drop(t);
    }
    return freed;
  }

  /// The last frame [update] was for.
  int _frame = 0;

  /// Whether [t] can take [size] pixels within [budgetBytes]: room made by
  /// dropping what was needed longest ago (not in [frame]); false when
  /// there is not enough even so.
  bool _roomFor(int size, StreamedTexture t, int frame) {
    final budget = budgetBytes;
    if (budget == null) return true;
    final need = t.bytesAt(size) - t.bytes;
    var bytes = bigBytes;
    if (bytes + need <= budget) return true;
    final idle = _textures.where((o) => o != t && o.big != null && o.neededFrame < frame).toList()
      ..sort((a, b) => a.neededFrame.compareTo(b.neededFrame));
    var freeable = 0;
    for (final o in idle) {
      freeable += o.bytes;
    }
    if (bytes - freeable + need > budget) return false;
    for (final o in idle) {
      if (bytes + need <= budget) break;
      bytes -= o.bytes;
      _drop(o);
    }
    return true;
  }

  void _drop(StreamedTexture t) {
    t
      ..swapIn(t.small)
      ..big = null
      ..bigSize = 0;
    downgrades++;
  }

  /// The texture size covering [texels] across: the next power of two,
  /// at most its full size.
  static int _sizeFor(double texels, StreamedTexture t) {
    if (texels <= 0) return 0;
    var size = 1;
    while (size < texels && size < t.fullSize) {
      size *= 2;
    }
    return math.min(size, t.fullSize);
  }
}
