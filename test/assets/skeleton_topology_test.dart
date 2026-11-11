// A model's node tree as arrays (SkeletonTopology): parents, a parents-first
// order with contiguous subtrees, names, paths, the rest pose in model space
// — and the skeleton re-working one subtree as it did the whole tree. Also
// the clip set: own clips, added ones, a resolver asked once.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_dart/just_dart.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/renderer.dart';
import 'package:just_graphics_engine/testing.dart';

void main() {
  late ModelData mannequin;
  late ModelData chain;

  setUpAll(() async {
    mannequin = await loadModelData(mannequinGlb(), name: 'mannequin');
    chain = await loadModelData(jointChainGlb(4), name: 'chain');
  });

  group('topology', () {
    test('is built once per model', () {
      expect(
        identical(
          SkeletonTopology.of(mannequin),
          SkeletonTopology.of(mannequin),
        ),
        isTrue,
      );
    });

    test('visits every node after its parent, subtrees in one run', () {
      final t = SkeletonTopology.of(mannequin);
      expect(t.order.toSet(), hasLength(t.nodeCount));
      final seen = <int>{};
      for (final n in t.order) {
        final p = t.parents[n];
        if (p >= 0) expect(seen, contains(p), reason: 'parent first');
        seen.add(n);
        expect(t.order[t.orderIndex[n]], n);
        expect(t.depths[n], p < 0 ? 0 : t.depths[p] + 1);
      }
      for (var n = 0; n < t.nodeCount; n++) {
        final sub = t.subtreeOf(n);
        expect(sub.first, n);
        expect(sub, hasLength(t.subtreeSizes[n]));
        for (final m in sub.skip(1)) {
          expect(t.isAncestor(n, m), isTrue);
        }
        for (final c in t.childrenOf(n)) {
          expect(t.parents[c], n);
        }
      }
    });

    test('finds nodes by name, paths between them, the top joint', () {
      final t = SkeletonTopology.of(mannequin);
      final hips = t.indexOf('hips');
      final foot = t.indexOf('foot.L');
      expect(hips, isNot(-1));
      expect(t.nameOf(foot), 'foot.L');
      expect(t.indexOf('tail'), -1);
      final path = t.pathBetween(hips, foot);
      expect(path.map(t.nameOf), ['hips', 'thigh.L', 'shin.L', 'foot.L']);
      expect(t.pathBetween(foot, hips), isEmpty, reason: 'not below');
      expect(t.isAncestor(hips, foot), isTrue);
      expect(t.isAncestor(foot, hips), isFalse);
      expect(t.rootJoint, hips);
      expect(t.isJoint[hips], 1);
    });

    test('the rest pose in model space is what the skeleton evaluates', () {
      for (final model in [mannequin, chain]) {
        final t = SkeletonTopology.of(model);
        final out = Float32List(t.nodeCount * 16);
        Skeleton(model).evaluate(Pose.rest(model), out);
        for (var i = 0; i < out.length; i++) {
          expect(t.restModelSpace[i], closeTo(out[i], 1e-5));
        }
      }
    });
  });

  test('a subtree is worked out again as the whole tree would be', () {
    final skeleton = Skeleton(chain);
    final t = skeleton.topology;
    final pose = Pose.rest(chain);
    final all = Float32List(t.nodeCount * 16);
    final some = Float32List(t.nodeCount * 16);
    skeleton.evaluate(pose, some);
    // Bend the second joint: only its subtree moves.
    final joint = chain.skins.single.joints[1];
    final q = Quaternion.axisAngle(Vector3(0, 0, 1), 0.7);
    pose.rotations
      ..[joint * 4] = q.x
      ..[joint * 4 + 1] = q.y
      ..[joint * 4 + 2] = q.z
      ..[joint * 4 + 3] = q.w;
    skeleton.evaluateSubtree(pose, some, joint);
    skeleton.evaluate(pose, all);
    for (var i = 0; i < all.length; i++) {
      expect(some[i], closeTo(all[i], 1e-6), reason: 'float $i');
    }
  });

  group('clip set', () {
    test('holds the model\'s own clips by name', () {
      final clips = ModelClipSet(mannequin.animations);
      expect(clips.ownNames.toSet(), {'idle', 'walk'});
      expect(clips['walk']!.data.name, 'walk');
      expect(clips['run'], isNull);
      expect(clips.has('walk'), isTrue);
    });

    test('asks its resolver once per key; reads what it adds', () {
      final clips = ModelClipSet(mannequin.animations);
      final asked = <String>[];
      clips.resolver = asked.add;
      expect(clips['a.glb#run'], isNull);
      expect(clips['a.glb#run'], isNull);
      expect(asked, ['a.glb#run']);
      expect(clips.isPending('a.glb#run'), isTrue);
      final run = AnimationClip(mannequin.animations.first);
      clips.add('a.glb#run', run);
      expect(clips['a.glb#run'], same(run));
      expect(clips.isPending('a.glb#run'), isFalse);
      expect(clips.keys, contains('a.glb#run'));
      clips.add('walk', run);
      expect(clips['walk'], isNot(same(run)), reason: 'own clips stay');
    });

    test('a resolver that adds at once is read at once', () {
      final clips = ModelClipSet(const []);
      final idle = AnimationClip(mannequin.animations.first);
      clips.resolver = (key) => clips.add(key, idle);
      expect(clips['b.glb#idle'], same(idle));
    });

    test('invalidated keys are asked for again', () {
      final clips = ModelClipSet(const []);
      final asked = <String>[];
      clips.resolver = asked.add;
      final idle = AnimationClip(mannequin.animations.first);
      clips['a.glb#x'];
      clips.add('a.glb#x', idle);
      clips['b.glb#y'];
      clips.invalidate((key) => key.startsWith('a.glb#'));
      expect(clips.has('a.glb#x'), isFalse);
      expect(clips['a.glb#x'], isNull);
      expect(clips['b.glb#y'], isNull);
      expect(asked, ['a.glb#x', 'b.glb#y', 'a.glb#x']);
    });
  });
}
