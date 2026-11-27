// Morph targets (face shapes): a face's four targets loaded — a sparse one
// too — with their names and rest weights; a clip playing their weights,
// four of them not taken for a turn; the vertices they make worked out;
// a posed copy drawing a morphed buffer only while a weight is not 0, and
// writing it again only when one changes; and a cooked file keeping it all.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/just_graphics_engine.dart'
    show
        MorphedPrimitive,
        NullGpuDevice,
        PosedModel,
        Render3DScene,
        Renderer3D,
        morphVertices,
        rendererNullShaders;
import 'package:just_graphics_engine/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ModelData face;
  setUpAll(
    () async => face = await loadModelData(morphFaceGlb(), name: 'face'),
  );

  test('the targets load with their names and rest weights', () {
    final mesh = face.meshes.single;
    expect(mesh.targetCount, 4);
    expect(
      [for (var t = 0; t < 4; t++) mesh.targetName(t)],
      ['smile', 'open', 'blinkL', 'blinkR'],
    );
    expect(mesh.weights, [0, 0.25, 0, 0]);
    final targets = mesh.primitives.single.targets;
    expect(targets[0].positions!.sublist(0, 3), [0, 0.5, 0], reason: 'sparse');
    expect(targets[0].positions!.sublist(3), everyElement(0));
    expect(targets[1].normals![6], 1);
    expect(face.morphs.length, 4);
    expect(face.morphs.offsets.single, 0);
    expect(face.morphs.names, ['smile', 'open', 'blinkL', 'blinkR']);
    expect(face.warnings, isEmpty);
  });

  test('a pose holds them; a clip plays them, not as a turn', () {
    final pose = Pose.rest(face);
    expect(pose.weights, [0, 0.25, 0, 0]);
    final talk = AnimationClip(face.animations.single);
    talk.sample(0.5, pose);
    // Four weights: a rotation would be slerped and made unit (0.707…).
    expect(pose.weights[0], closeTo(0.5, 1e-6));
    expect(pose.weights[1], closeTo(0.5, 1e-6));
    expect(pose.weights[2], 0);
    final other = Pose(1)..setFrom(pose);
    expect(other.weights, pose.weights);
    final rest = Pose.rest(face);
    final half = Pose(1)..blend(rest, pose, 0.5);
    expect(half.weights[0], closeTo(0.25, 1e-6));
    expect(half.weights[1], closeTo(0.375, 1e-6));
  });

  test('the vertices a set of weights makes', () {
    final p = face.meshes.single.primitives.single;
    final out = Float32List(p.vertices.length);
    final bounds = Aabb3();
    morphVertices(p, Float32List.fromList([1, 1, 0.5, 0]), 0, out, bounds);
    double at(int v, int k) => out[v * kVertexFloats + k];
    expect(at(0, 1), closeTo(0.5, 1e-6), reason: 'smiled');
    expect(at(1, 0), closeTo(1.05, 1e-6), reason: 'half a blink');
    expect(at(2, 1), closeTo(0.75, 1e-6), reason: 'opened');
    // Vertex 2's normal turned halfway to +X, and unit.
    expect(at(2, 3), closeTo(math.sqrt(0.5), 1e-5));
    expect(at(2, 5), closeTo(math.sqrt(0.5), 1e-5));
    expect(at(3, 5), 1, reason: 'untouched');
    expect(bounds.max.y, closeTo(0.75, 1e-6));
    expect(bounds.min.y, 0);
  });

  test(
    'a posed copy draws a morphed buffer, written only on a change',
    () async {
      final device = NullGpuDevice(shaders: rendererNullShaders);
      final renderer = await Renderer3D.create(device);
      final model = await renderer.uploader.upload(face);
      final posed = PosedModel(model);
      final scene = Render3DScene();
      final instance = scene
          .addModel(model, Matrix4.identity(), posed: posed)
          .single;
      final base = model.meshes.single.single;
      // At rest `open` is 0.25: a morphed copy.
      posed.update();
      expect(identical(instance.primitive, base), isFalse);
      posed.update();
      posed.pose.weights.fillRange(0, 4, 0);
      posed.update();
      expect(identical(instance.primitive, base), isTrue, reason: 'all 0');
      posed.pose.weights[0] = 1;
      posed.update();
      final morphed = instance.primitive;
      expect(identical(morphed, base), isFalse);
      expect(morphed.bounds.max.y, closeTo(1, 1e-6));
      expect(identical(morphed.indices, base.indices), isTrue);
      posed.update();
      expect(identical(instance.primitive, morphed), isTrue, reason: 'kept');
      expect(MorphedPrimitive.ring, 3);
    },
  );

  test('a cooked model keeps its targets, weights and names', () {
    final back = CookedModel.read(CookedModel.write(face), name: 'face');
    final mesh = back.meshes.single;
    expect(mesh.weights, [0, 0.25, 0, 0]);
    expect(mesh.targetNames, ['smile', 'open', 'blinkL', 'blinkR']);
    final t = mesh.primitives.single.targets;
    expect(t, hasLength(4));
    expect(
      t[1].normals,
      face.meshes.single.primitives.single.targets[1].normals,
    );
    expect(t[0].normals, isNull);
    expect(CookedModel.version, greaterThanOrEqualTo(3), reason: 'morph targets came in format 3');
  });
}
