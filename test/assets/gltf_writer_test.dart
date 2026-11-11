// Writing a model's nodes and clips back as an animation-only .glb: read
// again, the same tree, names, rests and keys.
import 'package:flutter_test/flutter_test.dart';
import 'package:just_graphics_engine/assets.dart';
import 'package:just_graphics_engine/testing.dart';

void main() {
  test('a mannequin\'s clips written and read back', () async {
    final source = await loadModelData(mannequinGlb(), name: 'mannequin');
    final bytes = writeAnimationGlb(source, source.animations);
    final back = await loadModelData(bytes, name: 'clips.glb');
    expect(back.meshes, isEmpty);
    expect(back.nodes, hasLength(source.nodes.length));
    for (var n = 0; n < source.nodes.length; n++) {
      expect(back.nodes[n].name, source.nodes[n].name);
      expect(back.nodes[n].children, source.nodes[n].children);
      final a = source.nodes[n].local.storage, b = back.nodes[n].local.storage;
      for (var i = 0; i < 16; i++) {
        expect(b[i], closeTo(a[i], 1e-6));
      }
    }
    expect(back.roots, source.roots);
    expect(back.animations.map((a) => a.name), ['walk', 'idle']);
    final walk = back.animations.first, was = source.animations.first;
    expect(walk.duration, was.duration);
    expect(walk.channels, hasLength(was.channels.length));
    for (var c = 0; c < walk.channels.length; c++) {
      expect(walk.channels[c].node, was.channels[c].node);
      expect(walk.channels[c].path, was.channels[c].path);
      final s = walk.samplers[walk.channels[c].sampler];
      final t = was.samplers[was.channels[c].sampler];
      expect(s.input, t.input);
      expect(s.output, t.output);
      expect(s.interpolation, t.interpolation);
    }
    // And they pose it as before.
    final p = Pose.rest(source), q = Pose.rest(back);
    AnimationClip(was).sample(0.3, p);
    AnimationClip(walk).sample(0.3, q);
    expect(q.rotations, p.rotations);
    expect(q.translations, p.translations);
  });

  test('nodes only, no clips', () async {
    final chain = await loadModelData(jointChainGlb(3), name: 'chain');
    final back = await loadModelData(
      writeAnimationGlb(chain, const []),
      name: 'bare.glb',
    );
    expect(back.nodes, hasLength(chain.nodes.length));
    expect(back.animations, isEmpty);
  });
}
