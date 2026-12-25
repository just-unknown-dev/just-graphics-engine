// Impostors on the GPU: a model's pictures taken (each mip level drawn as
// itself), then copies drawn as cards that look like the model from where
// they are seen.
@Tags(['gpu'])
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/gpu.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/testing.dart';

const _size = 128;

/// A box [w] wide and [h] tall standing on the origin (glTF: +Y up): its
/// +X half red, its -X half blue.
GlbWriter _post(double w, double h) {
  final w2 = GlbWriter();
  int half(double x0, double x1, List<double> rgba) {
    final positions = <double>[], normals = <double>[], indices = <int>[];
    void face(List<List<double>> corners, List<double> n) {
      final base = positions.length ~/ 3;
      for (final c in corners) {
        positions.addAll(c);
        normals.addAll(n);
      }
      indices.addAll([base, base + 1, base + 2, base, base + 2, base + 3]);
    }

    final z0 = -w / 2, z1 = w / 2, y0 = 0.0, y1 = h;
    // wound anticlockwise seen from outside (glTF)
    face([[x0, y0, z1], [x1, y0, z1], [x1, y1, z1], [x0, y1, z1]], [0, 0, 1]);
    face([[x1, y0, z0], [x0, y0, z0], [x0, y1, z0], [x1, y1, z0]], [0, 0, -1]);
    face([[x1, y0, z1], [x1, y0, z0], [x1, y1, z0], [x1, y1, z1]], [1, 0, 0]);
    face([[x0, y0, z0], [x0, y0, z1], [x0, y1, z1], [x0, y1, z0]], [-1, 0, 0]);
    face([[x0, y1, z1], [x1, y1, z1], [x1, y1, z0], [x0, y1, z0]], [0, 1, 0]);
    return w2.addMesh([
      {
        'attributes': {
          'POSITION': w2.addFloats(positions, 'VEC3', withBounds: true),
          'NORMAL': w2.addFloats(normals, 'VEC3'),
        },
        'indices': w2.addInts(indices, 'SCALAR', 5123, indices: true),
        'material': w2.addMaterial({
          'pbrMetallicRoughness': {'baseColorFactor': rgba, 'metallicFactor': 0, 'roughnessFactor': 0.9},
        }),
      },
    ]);
  }

  final red = half(0, w / 2, [0.9, 0.1, 0.1, 1]);
  final blue = half(-w / 2, 0, [0.1, 0.1, 0.9, 1]);
  w2.setScene([
    w2.addNode({'mesh': red}),
    w2.addNode({'mesh': blue}),
  ]);
  return w2;
}

void main() {
  final skip = gpuUnavailableReason();
  late GpuDevice device;
  late Renderer3D renderer;
  late GpuModel post;

  setUpAll(() async {
    if (skip != null) return;
    device = createGpuDevice()!;
    renderer = await Renderer3D.create(device);
    post = await renderer.uploader.upload(await loadModelData(_post(1, 3).toGlb(), name: 'post'));
  });

  Render3DView camera(Vector3 eye, Vector3 target) {
    final view = Render3DView()
      ..width = _size
      ..height = _size;
    view.lookAt(eye, target);
    view.projection.setPerspectiveYDown(math.pi / 9, 1, 0.1, 100);
    return view;
  }

  Future<RgbaPixels> draw(Render3DScene scene, Render3DView view, {String? save}) async {
    final surface = device.createSurface(_size, _size);
    expect(await renderer.render(scene, view, surface), isTrue);
    if (save != null && const bool.fromEnvironment('SAVE_IMPOSTORS')) {
      final png = await surface.image!.toByteData(format: ui.ImageByteFormat.png);
      Directory('build').createSync(recursive: true);
      File('build/$save.png').writeAsBytesSync(png!.buffer.asUint8List());
    }
    return readPixels(surface.image!);
  }

  /// The post as a batch of one copy at [at]: its mesh, or its impostor
  /// (an impostor batch, the mesh never drawn).
  Render3DScene scene(ImpostorSlot slot, {required bool impostor}) {
    final s = Render3DScene()..sun.direction.setValues(0.3, 1, 0.4);
    final parts = [for (final i in s.addModel(post, Matrix4.identity())) i];
    s.instances.clear();
    final box = Aabb3(), one = Aabb3();
    for (final p in parts) {
      p.primitive.bounds.transformInto(p.world, one);
      box.addBox(one);
    }
    final centre = Vector3.zero();
    box.centerInto(centre);
    final radius = 0.5 * (box.max - box.min).length;
    for (final p in parts) {
      final batch = InstanceBatch(p.primitive, p.material)
        ..castShadows = false
        ..lod = BatchLod(
          centre: centre,
          radius: radius,
          impostor: slot,
          impostorScreenSize: impostor ? 100 : 0,
        );
      batch.setInstances([p.world]);
      s.batches.add(batch);
    }
    final cards = InstanceBatch(parts.first.primitive, parts.first.material)
      ..castShadows = false
      ..localBounds = box
      ..lod = BatchLod(
        centre: centre,
        radius: radius,
        impostor: slot,
        impostorScreenSize: impostor ? 100 : 0,
        impostorBatch: true,
      );
    cards.setInstances([Matrix4.identity()]);
    s.batches.add(cards);
    return s;
  }

  /// The post's impostor, its parts where the model puts them.
  ImpostorSlot slotFor({int pixels = 64}) {
    final parts = [
      for (final i in Render3DScene().addModel(post, Matrix4.identity())) (i.primitive, i.material, i.world),
    ];
    return renderer.impostorOf(post, parts, settings: ImpostorSettings(framePixels: pixels));
  }

  /// How many of the post's pixels seen from [eye] the card shows as the
  /// mesh does, as a share.
  Future<double> likeness(ImpostorSlot slot, Vector3 eye, {String? save}) async {
    final view = camera(eye, Vector3(0, -1.5, 0));
    final mesh = await draw(scene(slot, impostor: false), view, save: save == null ? null : '${save}_mesh');
    final card = await draw(scene(slot, impostor: true), view, save: save == null ? null : '${save}_card');
    expect(renderer.stats.impostors, 1);
    String kind(List<int> p) =>
        p[0] > p[2] + 40 ? 'red' : (p[2] > p[0] + 40 && p[2] > p[1] + 40 && p[1] < 120 ? 'blue' : 'other');
    var same = 0, solid = 0;
    for (var y = 0; y < _size; y++) {
      for (var x = 0; x < _size; x++) {
        final a = kind(mesh.at(x, y)), b = kind(card.at(x, y));
        if (a != 'other') solid++;
        if (a != 'other' && a == b) same++;
      }
    }
    expect(solid, greaterThan(200), reason: 'the post is in view from $eye');
    return same / solid;
  }

  test('its pictures are taken at the start of the next frame', () async {
    final probe = scene(ImpostorSlot(), impostor: false);
    final slot = slotFor();
    expect(slot.impostor, isNull);
    await draw(probe, camera(Vector3(0, -1.5, -6), Vector3(0, -1.5, 0)));
    expect(slot.error, isNull);
    expect(slot.impostor, isNotNull);
    // elsewhere (a phone with OpenGL ES) its smaller levels come later
    if (renderer.device.caps.renderToMipLevel) {
      expect(slot.impostor!.albedo.desc.mipLevels, greaterThan(1));
    }
  }, skip: skip);

  test('a card looks like the model from where it is seen', () async {
    final slot = slotFor();
    await draw(scene(slot, impostor: false), camera(Vector3(0, -1.5, -6), Vector3(0, -1.5, 0)));
    var n = 0;
    // as far as an impostor is drawn: a few times its size away (nearer,
    // the mesh's near faces look bigger than a card through its middle)
    for (final eye in [Vector3(0, -1.5, -14), Vector3(9, -7, -9), Vector3(-12, -2, 5)]) {
      final view = camera(eye, Vector3(0, -1.5, 0));
      n++;
      final mesh = await draw(scene(slot, impostor: false), view, save: 'impostor_mesh_$n');
      final card = await draw(scene(slot, impostor: true), view, save: 'impostor_card_$n');
      expect(renderer.stats.impostors, 1);
      // where each is red, blue, or the sky: mostly the same pixels
      String kind(List<int> p) =>
          p[0] > p[2] + 40 ? 'red' : (p[2] > p[0] + 40 && p[2] > p[1] + 40 && p[1] < 120 ? 'blue' : 'other');
      var same = 0, solid = 0;
      for (var y = 0; y < _size; y++) {
        for (var x = 0; x < _size; x++) {
          final a = kind(mesh.at(x, y)), b = kind(card.at(x, y));
          if (a != 'other') solid++;
          if (a != 'other' && a == b) same++;
        }
      }
      expect(solid, greaterThan(200), reason: 'the post is in view from $eye');
      expect(same / solid, greaterThan(0.75), reason: 'from $eye: $same of $solid pixels match');
    }
  }, skip: skip);

  test('as on OpenGL ES: the full size drawn, smaller levels made from it read back', () async {
    renderer.impostorMipsByReadback = true;
    addTearDown(() => renderer.impostorMipsByReadback = false);
    final slot = slotFor(pixels: 32);
    final view = camera(Vector3(0, -1.5, -14), Vector3(0, -1.5, 0));
    await draw(scene(slot, impostor: false), view);
    // (a browser may have made the smaller levels by now)
    if (slot.revision < 2) {
      expect(slot.impostor!.albedo.desc.mipLevels, 1, reason: 'drawn: its full size only');
    }
    for (var i = 0; i < 100 && slot.revision < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(slot.error, isNull);
    expect(slot.revision, 2, reason: 'its smaller levels arrived');
    expect(slot.impostor!.albedo.desc.mipLevels, greaterThan(1));
    expect(await likeness(slot, Vector3(0, -1.5, -14)), greaterThan(0.75), reason: 'read back the right way up');
    expect(await likeness(slot, Vector3(9, -7, -9)), greaterThan(0.7));
  }, skip: skip);
}
