import 'dart:math' as math;
import 'dart:ui' as ui;

import '../gpu/gpu_caps.dart';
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
    required this.submitMs,
    required this.noiseMs,
    required this.parts,
    this.halfPixelsMs,
  });

  /// The picture's size.
  final int width, height;

  /// The whole picture's time on the GPU, a frame: from the first command
  /// handed over to the last one done.
  final double gpuMs;

  /// Of [gpuMs], the UI thread's time handing the commands over. Near all of
  /// it, the graphics driver takes the time and not the GPU: fewer draw
  /// calls help, fewer pixels don't.
  final double submitMs;

  /// How far off the [parts] may be, from what else the computer did: one
  /// that costs less can't be told from nothing.
  final double noiseMs;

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
/// timers everywhere). The pictures of a run are recorded first and then
/// given to the GPU together, so the time is its own: at most [frames] of
/// them, and [rounds] runs of each part, of which the middle one counts.
/// A slow GPU gets fewer of both, to be done in about [most].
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
  int rounds = 6,
  Duration most = const Duration(seconds: 15),
  void Function(double done)? onProgress,
}) async {
  final parts = _partsOf(renderer, scene, view);
  final surface = renderer.device.createSurface(view.width, view.height);
  final scale = view.sceneScale;
  // Each picture of a run is one more texture of its size: 128 MB of them
  // at most.
  var count = math.max(
    2,
    math.min(frames, (128 << 20) ~/ (view.width * view.height * 4)),
  );
  // OpenGL ES says a frame is done once its commands are made, not drawn:
  // there the picture is read back, which waits for it.
  final readsBack = renderer.device.caps.api == GpuApi.openGles;

  Future<void> drawn() async {
    if (!readsBack) return;
    final image = surface.image;
    if (image == null) return;
    await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
  }

  Future<_Took> run() async {
    // The first ones make their targets, and fill what is kept from frame
    // to frame.
    for (var i = 0; i < 3; i++) {
      await renderer.render(scene, view, surface);
    }
    await drawn();
    // What reading back takes by itself is no part of the picture.
    final wait = Stopwatch()..start();
    await drawn();
    wait.stop();

    final record = Stopwatch()..start();
    final kept = renderer.keptBack = [];
    final done = <Future<bool>>[];
    try {
      for (var i = 0; i < count; i++) {
        done.add(renderer.render(scene, view, surface));
      }
    } finally {
      renderer.keptBack = null;
      record.stop();
    }
    final gpu = Stopwatch()..start();
    for (final submit in kept) {
      submit();
    }
    final submitted = gpu.elapsedMicroseconds;
    await Future.wait(done);
    await drawn();
    gpu.stop();
    final us =
        gpu.elapsedMicroseconds - (readsBack ? wait.elapsedMicroseconds : 0);
    return (
      gpu: math.max(0, us) / 1000 / count,
      record: record.elapsedMicroseconds / 1000 / count,
      submit: submitted / 1000 / count,
    );
  }

  Future<_Took> without(void Function() Function() off) async {
    final back = off();
    try {
      return await run();
    } finally {
      back();
    }
  }

  final variants = <(String, void Function() Function())>[
    if (renderer.hdr)
      (
        _half,
        () {
          view.sceneScale = scale * math.sqrt1_2;
          return () => view.sceneScale = scale;
        },
      ),
    ...parts,
  ];
  // Each beside the whole picture drawn just before and just after it:
  // what else the computer does comes and goes, and the clocks change.
  final wholes = <double>[], records = <double>[], submits = <double>[];
  final saved = {for (final (name, _) in variants) name: <double>[]};
  void whole(_Took took) {
    wholes.add(took.gpu);
    records.add(took.record);
    submits.add(took.submit);
  }

  // A quick look first: a picture that takes long tells itself apart from
  // the noise without many of them.
  final fits = count;
  count = 2;
  final look = await run();
  count = (40 / math.max(look.gpu, 0.01)).ceil().clamp(2, fits);
  final took = Stopwatch()..start();
  whole(await run());
  final times = most.inMicroseconds ~/ math.max(took.elapsedMicroseconds, 1);
  rounds = (times ~/ math.max(2 * variants.length, 1)).clamp(
    math.min(rounds, 2),
    rounds,
  );
  var done = 0;
  for (var round = 0; round < rounds; round++) {
    for (final (name, off) in variants) {
      final took = await without(off);
      whole(await run());
      final around = (wholes[wholes.length - 2] + wholes.last) / 2;
      saved[name]!.add(around - took.gpu);
      onProgress?.call(++done / (rounds * variants.length));
    }
  }
  final total = _middle(wholes);
  final half = saved.remove(_half);
  return GpuCostReport(
    width: view.width,
    height: view.height,
    gpuMs: total,
    recordMs: _middle(records),
    submitMs: _middle(submits),
    // How far one time is from the middle one, over what the middle of
    // [rounds] of them evens out.
    noiseMs:
        _middle([for (final w in wholes) (w - total).abs()]) *
        1.48 /
        math.sqrt(rounds),
    halfPixelsMs: half == null ? null : math.max(0, total - _middle(half)),
    parts: [
      for (final MapEntry(:key, :value) in saved.entries)
        GpuPartCost(key, math.max(0, _middle(value))),
    ]..sort((a, b) => b.ms.compareTo(a.ms)),
  );
}

const String _half = '/2';

typedef _Took = ({double gpu, double record, double submit});

/// The middle of [values], or between the two there.
double _middle(List<double> values) {
  final sorted = List.of(values)..sort();
  final at = sorted.length ~/ 2;
  return sorted.length.isOdd ? sorted[at] : (sorted[at - 1] + sorted[at]) / 2;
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
    if (env.wetness > 0 && env.surfaceRain.reach > 0)
      (
        'Rain on surfaces',
        () {
          final reach = env.surfaceRain.reach;
          env.surfaceRain.reach = 0;
          return () => env.surfaceRain.reach = reach;
        },
      ),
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
