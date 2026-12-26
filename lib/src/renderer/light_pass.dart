part of 'renderer_3d.dart';

/// A frame's point and spot lights: which are drawn, and how they reach
/// the shaders. Kept between frames, so picking them allocates nothing.
final class _FrameLights {
  /// The lights in the `Lights` block, for every fragment to go through:
  /// all of them when they are few, else those without a range.
  final List<Punctual3DLight> everywhere = [];

  /// The lights in the grid (all ranged), the ones that matter most first.
  final List<Punctual3DLight> gridded = [];

  /// Scratch: the lights in view.
  final List<Punctual3DLight> seen = [];

  final LightGrid grid = LightGrid();

  /// Where the light texture holds the grid's cells and their lists.
  int gridTexel = 0, listTexel = 0;

  /// What the light texture is given.
  Float32List data = Float32List(0);

  bool get inGrid => gridded.isNotEmpty;

  static int byWeight(Punctual3DLight a, Punctual3DLight b) =>
      b.weight.compareTo(a.weight);
}

/// The point and spot lights of a frame: picked, sorted into the view's
/// cells (`light_grid.dart`), and written to the light texture and the
/// `Lights` block (`shaders/core/lights.glsl`).
extension _LightPass on Renderer3D {
  /// Lights in the `Lights` block, at most.
  static const int blockLights = 8;

  /// Texels in a row of the light texture.
  static const int rowTexels = 256;

  /// Texels to a light, and to one of its shadow faces.
  static const int lightTexels = 4, faceTexels = 5;

  /// Lights in the light texture, at most.
  static const int mostLights = 1024;

  /// Picks the lights this frame is drawn with: those that reach into the
  /// view, the ones brightest at the camera first. Up to 8 go to the
  /// `Lights` block; more, into the grid.
  void _pickLights(Render3DScene scene, Render3DView view) {
    final frame = _lights;
    final seen = frame.seen..clear();
    frame.everywhere.clear();
    frame.gridded.clear();
    final eye = view.cameraPosition;
    var unranged = 0;
    for (final light in scene.lights) {
      if (light.intensity <= 0) continue;
      if ((light.range ?? 0) > 0) {
        placeReach(light);
        final c = light.reachCentre;
        if (!_inFrustum(c.x, c.y, c.z, light.reachRadius)) continue;
      } else {
        light.reachRadius = double.infinity;
        unranged++;
      }
      light
        ..weight = light.intensity / (1 + light.position.distanceToSquared(eye))
        ..fade = 1
        ..shadowTexel = 0
        ..shadowStrength = 0;
      seen.add(light);
    }
    seen.sort(_FrameLights.byWeight);

    const block = blockLights;
    if (seen.length <= block || !device.caps.floatTextures) {
      for (var i = 0; i < seen.length && i < block; i++) {
        frame.everywhere.add(seen[i]);
      }
    } else {
      // Those without a range reach every cell: the brightest in the block.
      final most =
          lights.maxLights.clamp(block, mostLights) - math.min(unranged, block);
      var cutoff = 0.0;
      for (final light in seen) {
        if (light.reachRadius.isInfinite) {
          if (frame.everywhere.length < block) frame.everywhere.add(light);
        } else if (frame.gridded.length < most) {
          frame.gridded.add(light);
        } else {
          cutoff = math.max(cutoff, light.weight);
        }
      }
      // One about to give way to a brighter one is faded out by then.
      if (cutoff > 0) {
        for (var i = frame.gridded.length - 1; i >= 0; i--) {
          final light = frame.gridded[i];
          final over = (light.weight / cutoff - 1) / 0.15;
          if (over >= 1) break;
          light.fade = over;
        }
      }
      frame.grid.build(
        view,
        frame.gridded,
        frame.gridded.length,
        perCell: lights.maxPerCell,
      );
      stats.lightsDropped = frame.grid.dropped;
    }
    stats.lights = frame.everywhere.length + frame.gridded.length;
  }

  /// The light texture: the grid's lights, the shadow faces, then the grid
  /// itself. Null when the frame has neither.
  GpuTexture? _packLights() {
    final frame = _lights;
    final faces = _lightShadows.facesInUse;
    if (!frame.inGrid && faces == 0) return null;
    // Texel 0 is never a shadow face's: 0 stands for none.
    final n = math.max(1, frame.gridded.length);
    final firstFace = n * lightTexels;
    var texels = firstFace + faces * faceTexels;
    if (frame.inGrid) {
      frame.gridTexel = texels;
      texels += LightGrid.cells ~/ 4;
      frame.listTexel = texels;
      texels += (frame.grid.length + 3) ~/ 4;
    }
    final rows = (texels + rowTexels - 1) ~/ rowTexels;
    var height = 1;
    while (height < rows) {
      height *= 2;
    }
    final floats = rowTexels * height * 4;
    if (frame.data.length < floats) frame.data = Float32List(floats);
    final data = frame.data;

    // Faces first: a light says where its own start.
    _lightShadows.write(data, firstFace);
    for (var i = 0; i < frame.gridded.length; i++) {
      _writeLight(frame.gridded[i], (at, x, y, z, w) {
        final o = (i * lightTexels + at) * 4;
        data[o] = x;
        data[o + 1] = y;
        data[o + 2] = z;
        data[o + 3] = w;
      });
    }
    if (frame.inGrid) {
      final grid = frame.grid;
      var o = frame.gridTexel * 4;
      for (var cell = 0; cell < LightGrid.cells; cell++) {
        data[o++] = (grid.firsts[cell] * 64 + grid.counts[cell]).toDouble();
      }
      o = frame.listTexel * 4;
      for (var i = 0; i < grid.length; i++) {
        data[o++] = grid.list[i].toDouble();
      }
    }
    return _floatTexture(_spareLightData, rowTexels, height, data);
  }

  /// [light]'s four vectors, as the shaders take them.
  void _writeLight(
    Punctual3DLight light,
    void Function(int at, double x, double y, double z, double w) write,
  ) {
    final p = light.position;
    write(0, p.x, p.y, p.z, light.range ?? 0);
    final c = light.color;
    final bright = light.intensity * light.fade;
    write(1, c.$1 * bright, c.$2 * bright, c.$3 * bright, light.shadowStrength);
    final spot = light.kind == Light3DKind.spot;
    final d = light.direction;
    write(2, d.x, d.y, d.z, spot ? 1 : 0);
    final face = light.shadowTexel.toDouble();
    if (spot) {
      final outer = math.cos(light.outerConeAngle);
      final inner = math.cos(light.innerConeAngle);
      write(3, outer, 1 / math.max(1e-4, inner - outer), face, 0);
    } else {
      write(3, 0, 0, face, 1);
    }
  }

  ByteData _lightsBlock() {
    final block = _pipelines[Renderer3DPipelines.lit].uniformBlock('Lights')!;
    final w = _writers.of(block);
    int at(String member) => block.offsetOf(member)!;
    final frame = _lights;
    final members = [
      at('position_range'),
      at('color'),
      at('direction'),
      at('cone'),
    ];
    for (var i = 0; i < frame.everywhere.length; i++) {
      _writeLight(
        frame.everywhere[i],
        (member, x, y, z, v) => w.vec4(members[member] + i * 16, x, y, z, v),
      );
    }
    final grid = frame.grid;
    w.vec4(
      at('count'),
      frame.everywhere.length.toDouble(),
      frame.inGrid ? 1 : 0,
      frame.gridTexel.toDouble(),
      frame.listTexel.toDouble(),
    );
    if (frame.inGrid) {
      final m = _engineViewProjection.storage;
      w
        ..vec4(at('slices'), grid.sliceScale, grid.sliceBias, 0, 0)
        ..vec4(at('clip_x'), m[0], m[4], m[8], m[12])
        ..vec4(at('clip_y'), m[1], m[5], m[9], m[13])
        ..vec4(at('clip_w'), m[3], m[7], m[11], m[15]);
    }
    return w.bytes;
  }
}
