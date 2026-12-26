part of 'renderer_3d.dart';

/// One square of the light shadow atlas: what a spot light sees, or one of
/// the six ways a point light looks.
final class _ShadowFace {
  _ShadowFace(this.tile);

  /// Its place in the atlas.
  final int tile;

  /// How it is looked through.
  final ShadowFit fit = ShadowFit();

  /// Half its width a metre away, metres.
  double spread = 1;

  /// What stood in it when it was drawn, and what stands in it now
  /// ([_LightShadowPass._watch]); -1: never drawn.
  int drawn = -1, now = 0;

  /// The frame it last matched what stands in it.
  int since = 0;
}

/// A light's shadow maps, kept from frame to frame.
final class _LightShadow {
  _LightShadow(this.light);

  Punctual3DLight light;
  final List<_ShadowFace> faces = [];

  /// The last frame it was wanted.
  int frame = -1;

  // The light as its faces were placed.
  double _x = 0, _y = 0, _z = 0;
  double _dx = 0, _dy = 0, _dz = 0;
  double _angle = 0, _near = 0;
  double reach = 0;

  /// Takes [light]'s place; whether it moved (a millimetre, a twentieth of
  /// a degree) or changed its reach.
  bool follow(Punctual3DLight light, double reach) {
    this.light = light;
    final p = light.position, d = light.direction;
    final spot = light.kind == Light3DKind.spot;
    final angle = spot ? light.outerConeAngle : 0.0;
    final x = p.x - _x, y = p.y - _y, z = p.z - _z;
    if (x * x + y * y + z * z < 1e-6 &&
        (!spot || d.x * _dx + d.y * _dy + d.z * _dz > 0.9999996) &&
        (angle - _angle).abs() < 1e-3 &&
        (reach - this.reach).abs() < 0.01 * reach &&
        light.shadowNear == _near) {
      return false;
    }
    _x = p.x;
    _y = p.y;
    _z = p.z;
    _dx = d.x;
    _dy = d.y;
    _dz = d.z;
    _angle = angle;
    _near = light.shadowNear;
    this.reach = reach;
    return true;
  }
}

/// The point and spot lights' shadow maps: who has which squares of the
/// atlas.
final class _LightShadows {
  final Map<Object, _LightShadow> byKey = {};

  /// This frame's, brightest first.
  final List<_LightShadow> wanted = [];

  /// The faces to draw this frame.
  final List<_ShadowFace> toDraw = [];
  final List<int> free = [];
  GpuTexture? atlas;
  int mapSize = 0, tiles = 0, across = 1;

  int get facesInUse {
    var n = 0;
    for (final shadow in wanted) {
      n += shadow.faces.length;
    }
    return n;
  }

  void clear() {
    byKey.clear();
    wanted.clear();
    toDraw.clear();
    free.clear();
    atlas = null;
    mapSize = tiles = 0;
  }

  /// Writes the wanted lights' faces to [data] from texel [first] on, and
  /// where each light's start on the light.
  void write(Float32List data, int first) {
    var texel = first;
    for (final shadow in wanted) {
      shadow.light.shadowTexel = texel;
      for (final face in shadow.faces) {
        final m = face.fit.viewProjection.storage;
        final p = face.fit.projection.storage;
        final o = texel * 4;
        for (var row = 0; row < 3; row++) {
          // Clip x, clip y, and w: how far ahead.
          final r = row == 2 ? 3 : row;
          data[o + row * 4] = m[r];
          data[o + row * 4 + 1] = m[r + 4];
          data[o + row * 4 + 2] = m[r + 8];
          data[o + row * 4 + 3] = m[r + 12];
        }
        data[o + 12] = (face.tile % across * mapSize).toDouble();
        data[o + 13] = (face.tile ~/ across * mapSize).toDouble();
        data[o + 14] = mapSize.toDouble();
        data[o + 15] = face.fit.texelSize * _offsetTexels;
        data[o + 16] = p[10];
        data[o + 17] = p[14];
        data[o + 18] = _bias;
        data[o + 19] = 0;
        texel += _LightPass.faceTexels;
      }
    }
  }

  double _offsetTexels = 2, _bias = 0.03;
}

/// The point and spot lights' shadows: who gets maps, which of them have
/// to be drawn again, and drawing them.
extension _LightShadowPass on Renderer3D {
  /// The ways a point light's faces look, in the order the shaders pick
  /// them: +x, -x, +y, -y, +z, -z.
  static const List<(double, double, double)> _ways = [
    (1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1), //
  ];

  /// Texels at a face's edge no light of its own reaches: what the shaders'
  /// filter reads past the face.
  static const double _guard = 3;

  /// Gives the brightest lights that cast shadows their maps, and gathers
  /// what casts into those to be drawn again this frame.
  void _fitLightShadows(Render3DScene scene, Render3DView view) {
    final s = lightShadows;
    final state = _lightShadows;
    state.wanted.clear();
    state.toDraw.clear();
    if (!s.enabled ||
        s.strength <= 0 ||
        !_depthMaps ||
        !device.caps.floatTextures ||
        viewMode != Render3DViewMode.lit) {
      return;
    }
    final tiles = s.faces.clamp(1, 64);
    final size = s.mapSize.clamp(32, 2048);
    if (state.tiles != tiles || state.mapSize != size) {
      state
        ..clear()
        ..tiles = tiles
        ..mapSize = size
        ..across = math.sqrt(tiles * 2).ceil().clamp(1, tiles);
      for (var i = tiles - 1; i >= 0; i--) {
        state.free.add(i);
      }
    }
    state
      .._offsetTexels = s.normalOffsetTexels
      .._bias = s.depthBias;

    // Who gets them: the brightest at the camera, while there is room.
    final frame = _lodFrame;
    var left = tiles;
    var refused = 0.0;
    void consider(Punctual3DLight light) {
      if (!light.castShadows) return;
      final need = light.kind == Light3DKind.spot ? 1 : 6;
      if (state.wanted.length >= s.maxLights || need > left) {
        refused = math.max(refused, light.weight);
        return;
      }
      left -= need;
      final key = light.shadowKey ?? light;
      var shadow = state.byKey[key];
      if (shadow != null && shadow.faces.length != need) {
        _dropShadow(key);
        shadow = null;
      }
      shadow ??= state.byKey[key] = _LightShadow(light);
      shadow
        ..light = light
        ..frame = frame;
      state.wanted.add(shadow);
    }

    // Both lists are in order; the block's are the brighter where both are.
    var a = 0, b = 0;
    final some = _lights.everywhere, more = _lights.gridded;
    while (a < some.length || b < more.length) {
      final first =
          b >= more.length ||
          (a < some.length && some[a].weight >= more[b].weight);
      consider(first ? some[a++] : more[b++]);
    }
    if (state.wanted.isEmpty) return;

    final index = _indexOf(scene);
    for (final shadow in state.wanted) {
      final light = shadow.light;
      final need = light.kind == Light3DKind.spot ? 1 : 6;
      while (shadow.faces.length < need) {
        if (state.free.isEmpty) _freeOldest();
        shadow.faces.add(_ShadowFace(state.free.removeLast()));
      }
      // Its shadows are gone before it loses them to a brighter light.
      final over = refused > 0 ? (light.weight / refused - 1) / 0.15 : 1.0;
      light.shadowStrength = (s.strength * over.clamp(0.0, 1.0)).clamp(
        0.0,
        1.0,
      );
      final range = light.range ?? 0;
      final reach = range > 0
          ? range
          : math.sqrt(light.intensity / 0.02).clamp(1.0, 100.0);
      if (shadow.follow(light, reach)) {
        for (var i = 0; i < need; i++) {
          _placeFace(shadow, i);
          shadow.faces[i].drawn = -1;
        }
      }
      _watch(scene, index, view, shadow);
      for (final face in shadow.faces) {
        if (face.now == face.drawn) {
          face.since = frame;
        } else if (face.drawn == -1) {
          face.since = -1; // before any other
          state.toDraw.add(face);
        } else {
          state.toDraw.add(face);
        }
      }
    }
    // The longest waiting, as many as a frame may draw; new ones whatever
    // the count.
    final draw = state.toDraw..sort((a, b) => a.since.compareTo(b.since));
    var count = 0;
    while (count < draw.length &&
        (draw[count].drawn == -1 || count < s.facesPerFrame)) {
      count++;
    }
    draw.length = count;
    while (_faceCasters.length < count) {
      _faceCasters.add(_DrawQueue());
      _faceBatches.add([]);
    }
    for (var i = 0; i < count; i++) {
      final face = draw[i];
      face
        ..drawn = face.now
        ..since = frame;
      _collectCasters(scene, index, view, face.fit, _faceCasters[i]);
      _collectBatchCasters(scene, index, view, face.fit, _faceBatches[i]);
    }
    stats
      ..shadowedLights = state.wanted.length
      ..shadowFaces = count;
  }

  void _dropShadow(Object key) {
    final shadow = _lightShadows.byKey.remove(key);
    if (shadow == null) return;
    for (final face in shadow.faces) {
      _lightShadows.free.add(face.tile);
    }
    shadow.faces.clear();
  }

  /// Takes the maps of the light longest without a use for them.
  void _freeOldest() {
    Object? oldest;
    var frame = _lodFrame;
    for (final MapEntry(:key, :value) in _lightShadows.byKey.entries) {
      if (value.frame < frame) {
        oldest = key;
        frame = value.frame;
      }
    }
    // This frame's never want more than there are.
    _dropShadow(oldest!);
  }

  /// Places face [i] of [shadow]'s light.
  void _placeFace(_LightShadow shadow, int i) {
    final light = shadow.light;
    final face = shadow.faces[i];
    final spot = light.kind == Light3DKind.spot;
    final d = light.direction;
    final (dx, dy, dz) = spot ? (d.x, d.y, d.z) : _ways[i];
    final fit = face.fit;
    _way.setValues(dx, dy, dz);
    if (_way.lengthSquared < 1e-12) _way.setValues(0, 1, 0);
    ShadowFitter.lookAlong(_way, fit.view);
    final v = fit.view.storage;
    final p = light.position;
    v[12] = -(v[0] * p.x + v[4] * p.y + v[8] * p.z);
    v[13] = -(v[1] * p.x + v[5] * p.y + v[9] * p.z);
    v[14] = -(v[2] * p.x + v[6] * p.y + v[10] * p.z);
    final size = _lightShadows.mapSize;
    // Half-angles up to 80°: past that a map is all edge.
    final half = spot
        ? math.min(light.outerConeAngle, 80 * math.pi / 180)
        : math.pi / 4;
    final spread = math.tan(half) * size / (size - 2 * _guard);
    final far = math.max(shadow.reach, light.shadowNear * 2);
    final near = math.max(light.shadowNear, far * 1e-4);
    final m = (fit.projection..setZero()).storage;
    m[0] = 1 / spread;
    m[5] = 1 / spread;
    m[10] = far / (far - near);
    m[11] = 1;
    m[14] = -near * far / (far - near);
    fit.viewProjection.setProduct(fit.projection, fit.view);
    fit.frustum.setFromViewProjection(fit.viewProjection);
    fit
      ..radius = spread * far
      ..texelSize =
          2 *
          spread /
          size // a metre away
      ..depthRange = far - near;
    face.spread = spread;
  }

  /// Sums up what stands in each of [shadow]'s faces: another sum, and the
  /// face is drawn again. A posed body counts as always moving.
  void _watch(
    Render3DScene scene,
    _SceneIndex index,
    Render3DView view,
    _LightShadow shadow,
  ) {
    final light = shadow.light;
    final p = light.position;
    final r = shadow.reach;
    final faces = shadow.faces;
    for (final face in faces) {
      face.now = 0;
    }
    _reachBox.min.setValues(p.x - r, p.y - r, p.z - r);
    _reachBox.max.setValues(p.x + r, p.y + r, p.z + r);
    void add(Aabb3 box, int what) {
      if (faces.length == 1) {
        if (faces[0].fit.frustum.intersectsAabb(box)) faces[0].now += what;
        return;
      }
      final x0 = box.min.x - p.x, x1 = box.max.x - p.x;
      final y0 = box.min.y - p.y, y1 = box.max.y - p.y;
      final z0 = box.min.z - p.z, z1 = box.max.z - p.z;
      // The nearest it comes to the light along each axis.
      final x = x0 > 0 ? x0 : (x1 < 0 ? -x1 : 0.0);
      final y = y0 > 0 ? y0 : (y1 < 0 ? -y1 : 0.0);
      final z = z0 > 0 ? z0 : (z1 < 0 ? -z1 : 0.0);
      // A face holds what is further along it than aside, and a little over.
      final wide = faces[0].spread;
      void side(int face, double along) {
        if (along <= 0) return;
        final a = along * wide;
        final other = switch (face >> 1) {
          0 => math.max(y, z),
          1 => math.max(x, z),
          _ => math.max(x, y),
        };
        if (other <= a) faces[face].now += what;
      }

      side(0, x1);
      side(1, -x0);
      side(2, y1);
      side(3, -y0);
      side(4, z1);
      side(5, -z0);
    }

    void visit(MeshInstance instance) {
      if (!instance.visible || !instance.castShadows) return;
      if (instance.hlodFrame == _lodFrame && instance.hlodHidden) return;
      if (instance.material.data.alphaMode == AlphaMode.blend) return;
      final group = instance.lod;
      if (group != null) {
        if (instance.stillOwner != null) _pickStill(group, view);
        if (group.shadowLevel(lod) < 0) return;
      }
      add(
        instance.bounds,
        Object.hash(
          identityHashCode(instance),
          instance.boundsRevision,
          _skinned(instance) ? _lodFrame : 0,
        ),
      );
    }

    index.instances.queryBox(_reachBox, (i, _) => visit(i));
    scene.stills.queryBox(_reachBox, visit);
    void batch(InstanceBatch batch) {
      if (!batch.visible || !batch.castShadows || batch.count == 0) return;
      if (!_withinReach(batch, view)) return;
      add(batch.bounds, Object.hash(identityHashCode(batch), batch.revision));
    }

    index.batches.queryBox(_reachBox, (b, _) => batch(b));
    for (final b in scene.particleMeshes) {
      if (_reachBox.intersects(b.bounds)) batch(b);
    }
  }

  /// Draws this frame's faces into the atlas, the rest of it kept.
  void _lightShadowPass(GpuCommands commands, GpuTexture? joints) {
    final state = _lightShadows;
    if (state.toDraw.isEmpty) return;
    final size = state.mapSize, across = state.across;
    final width = across * size;
    final height = (state.tiles + across - 1) ~/ across * size;
    final atlas = state.atlas ??= device.createTexture(
      GpuTextureDesc(
        width: width,
        height: height,
        format: GpuFormat.r32f,
        renderTarget: true,
        kept: true,
      ),
    );
    final pass = commands.beginPass(
      GpuRenderTargets([
        GpuColorTarget(atlas, load: GpuLoad.load),
      ], depth: GpuDepthTarget(_transientDepth(width, height))),
    );
    for (var i = 0; i < state.toDraw.length; i++) {
      final face = state.toDraw[i];
      pass.setRegion(
        face.tile % across * size,
        face.tile ~/ across * size,
        size,
        size,
      );
      _wipeRegion(pass);
      ClipFixup.flipY(face.fit.projection, _gpuShadowProjection);
      _gpuShadowViewProjection.setProduct(_gpuShadowProjection, face.fit.view);
      _drawCasters(
        pass,
        joints,
        _gpuShadowViewProjection,
        _faceCasters[i],
        _faceBatches[i],
        shadow: true,
      );
    }
  }
}
