import 'dart:math' as math;
import 'dart:ui' as ui;

import 'render_3d_scene.dart';
import 'render_3d_view.dart';
import 'renderer_3d.dart';

/// What one part of a picture costs, as [GpuCostReport] found it.
final class GpuPartCost {
  /// [name] takes [ms] of the GPU's time.
  const GpuPartCost(this.name, this.ms);

  /// The part: `Sun shadows`, `Bloom`.
  final String name;

  /// Milliseconds a frame it adds to the picture as it is. Two parts that
  /// share work (lamps and their shadows) each count it.
  final double ms;
}

/// What a picture and its parts cost the GPU ([measureGpuCost]).
final class GpuCostReport {
  /// The numbers of one measurement.
  const GpuCostReport({
    required this.width,
    required this.height,
    required this.gpuMs,
    required this.recordMs,
    required this.parts,
    this.halfPixelsMs,
  });

  /// The picture's size.
  final int width, height;

  /// The whole picture's time on the GPU, a frame.
  final double gpuMs;

  /// The UI thread's time working out what to draw, a frame.
  final double recordMs;

  /// What each part that was on adds, the dearest first.
  final List<GpuPartCost> parts;

  /// The whole picture's time with half as many pixels, or null where the
  /// scene can't be drawn smaller. Near [gpuMs], it is the shapes that cost;
  /// near half of it, the pixels.
  final double? halfPixelsMs;
}

/// One part that can be left out: [off] leaves it out and gives what puts
/// it back.
typedef _Part = (String name, void Function() Function() off);

/// Finds what each part of [scene]'s picture from [view] costs the GPU: it
/// is drawn over and over with everything as it is, then without each part
/// that is on, and the differences are the parts' (graphics APIs offer no
/// timers everywhere). [frames] pictures a run, [rounds] runs of each, of
/// which the quickest counts.
///
/// Takes a second or a few, on a surface of its own: nothing is shown, and
/// everything is as it was afterwards. The scene must not change meanwhile,
/// and nothing else should draw: what does is counted too. A debug build
/// is slower on the UI thread only, which [GpuCostReport.recordMs] keeps
/// apart.
Future<GpuCostReport> measureGpuCost(
  Renderer3D renderer,
  Render3DScene scene,
  Render3DView view, {
  int frames = 12,
  int rounds = 3,
  void Function(double done)? onProgress,
}) async {
  final parts = _partsOf(renderer, scene, view);
  final surface = renderer.device.createSurface(view.width, view.height);
  final scale = view.sceneScale;

  Future<void> settle() async {
    final image = surface.image;
    if (image == null) return;
    // Read back, so that all of it has really been drawn.
    await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
  }

  Future<({double gpu, double record})> run() async {
    // The first ones make their targets, and fill what is kept from frame
    // to frame.
    for (var i = 0; i < 3; i++) {
      await renderer.render(scene, view, surface);
    }
    await settle();
    final all = Stopwatch()..start(), record = Stopwatch();
    for (var i = 0; i < frames; i++) {
      record.start();
      final done = renderer.render(scene, view, surface);
      record.stop();
      await done;
    }
    await settle();
    all.stop();
    return (
      gpu:
          math.max(0, all.elapsedMicroseconds - record.elapsedMicroseconds) /
          1000 /
          frames,
      record: record.elapsedMicroseconds / 1000 / frames,
    );
  }

  const whole = '', half = '/2';
  final names = [whole, half, for (final (name, _) in parts) name];
  final best = <String, double>{};
  var record = double.infinity, done = 0;
  for (var round = 0; round < rounds; round++) {
    for (final name in names) {
      final ({double gpu, double record}) took;
      switch (name) {
        case whole:
          took = await run();
          record = math.min(record, took.record);
        case half:
          view.sceneScale = scale * math.sqrt1_2;
          try {
            took = await run();
          } finally {
            view.sceneScale = scale;
          }
        default:
          final back = parts.firstWhere((p) => p.$1 == name).$2();
          try {
            took = await run();
          } finally {
            back();
          }
      }
      best[name] = math.min(best[name] ?? double.infinity, took.gpu);
      onProgress?.call(++done / (rounds * names.length));
    }
  }
  final total = best[whole]!;
  return GpuCostReport(
    width: view.width,
    height: view.height,
    gpuMs: total,
    recordMs: record,
    halfPixelsMs: renderer.hdr ? best[half] : null,
    parts: [
      for (final (name, _) in parts)
        GpuPartCost(name, math.max(0, total - best[name]!)),
    ]..sort((a, b) => b.ms.compareTo(a.ms)),
  );
}

/// The parts of [scene]'s picture that are on.
List<_Part> _partsOf(
  Renderer3D renderer,
  Render3DScene scene,
  Render3DView view,
) {
  final post = view.post ?? renderer.post;
  final env = scene.environment;
  void Function() emptied<T>(List<T> list) {
    final kept = List.of(list);
    list.clear();
    return () => list
      ..clear()
      ..addAll(kept);
  }

  return [
    if (renderer.shadows.enabled)
      (
        'Sun shadows',
        () {
          renderer.shadows.enabled = false;
          return () => renderer.shadows.enabled = true;
        },
      ),
    if (scene.lights.isNotEmpty)
      ('Lamps and their shadows', () => emptied(scene.lights)),
    if (scene.lights.any((l) => l.castShadows))
      (
        'Lamp shadows',
        () {
          final cast = [
            for (final l in scene.lights)
              if (l.castShadows) l..castShadows = false,
          ];
          return () {
            for (final l in cast) {
              l.castShadows = true;
            }
          };
        },
      ),
    if (env.sky)
      (
        'Sky and clouds',
        () {
          env.sky = false;
          return () => env.sky = true;
        },
      ),
    if (scene.waters.isNotEmpty) ('Water', () => emptied(scene.waters)),
    if (scene.particles.isNotEmpty ||
        scene.ribbons.isNotEmpty ||
        scene.particleMeshes.isNotEmpty)
      (
        'Particles',
        () {
          final back = [
            emptied(scene.particles),
            emptied(scene.ribbons),
            emptied(scene.particleMeshes),
          ];
          return () {
            for (final b in back) {
              b();
            }
          };
        },
      ),
    if (scene.decals.isNotEmpty || scene.projectedDecals.isNotEmpty)
      (
        'Decals',
        () {
          final back = [emptied(scene.decals), emptied(scene.projectedDecals)];
          return () {
            for (final b in back) {
              b();
            }
          };
        },
      ),
    if (renderer.temporal.enabled)
      (
        'Temporal anti-aliasing',
        () {
          final msaa = renderer.msaa;
          renderer
            ..temporal.enabled = false
            ..msaa = false;
          return () => renderer
            ..temporal.enabled = true
            ..msaa = msaa;
        },
      )
    else if (renderer.msaa)
      (
        '4x anti-aliasing',
        () {
          renderer.msaa = false;
          return () => renderer.msaa = true;
        },
      ),
    if (renderer.contactShade.enabled)
      (
        'Contact shade',
        () {
          renderer.contactShade.enabled = false;
          return () => renderer.contactShade.enabled = true;
        },
      ),
    if (renderer.bloom.enabled)
      (
        'Bloom',
        () {
          renderer.bloom.enabled = false;
          return () => renderer.bloom.enabled = true;
        },
      ),
    if (post.autoExposure)
      (
        'Auto exposure',
        () {
          post.autoExposure = false;
          return () => post.autoExposure = true;
        },
      ),
    if (post.focusBlur > 0)
      (
        'Focus blur',
        () {
          final kept = post.focusBlur;
          post.focusBlur = 0;
          return () => post.focusBlur = kept;
        },
      ),
    if (post.motionBlur > 0)
      (
        'Motion blur',
        () {
          final kept = post.motionBlur;
          post.motionBlur = 0;
          return () => post.motionBlur = kept;
        },
      ),
  ];
}
