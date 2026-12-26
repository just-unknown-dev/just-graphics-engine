import '../gpu/gpu_device.dart';

/// Contact shade: the darkening where surfaces meet (ambient occlusion).
/// Only the light from all round is darkened, not the sun's or a lamp's.
///
/// It is looked for in the depth the frame before left, so it costs three
/// small passes at half size and no draws, and the first frame of a view
/// has none. Needs an HDR device; for desktops, not phones.
final class ContactShadeSettings {
  /// Whether it is drawn. Off by default.
  bool enabled = false;

  /// How far a surface shades another, metres.
  double radius = 0.8;

  /// How dark it gets: 1 as it is, more for more, 0 for none.
  double strength = 1.4;

  /// How far from the camera it reaches, metres.
  double distance = 80;
}

/// Temporal anti-aliasing: every frame drawn a part of a pixel further on
/// and laid over the ones before, which smooths edges, thin things and
/// glints that multisampling leaves, at the cost of one pass. It takes the
/// place of [Renderer3D.msaa] and [Renderer3D.fxaa] while on.
///
/// It can also draw the scene smaller than the view and make up the rest
/// from the frames before ([Render3DView.sceneScale]).
///
/// Needs an HDR device.
final class TemporalSettings {
  /// Whether it is used. Off by default.
  bool enabled = false;

  /// The share of each new frame in the picture, 0.02..1: less is smoother
  /// and slower to change.
  double share = 0.1;

  /// How much the picture is sharpened after, 0..1.
  double sharpness = 0.35;

  /// Whether things that move by themselves are drawn once more to tell
  /// how they moved; without it they smear a little.
  bool objects = true;

  /// How many different places in a pixel the scene is drawn at.
  int samples = 8;
}

/// What is done to the finished picture before it is shown: how bright, in
/// what colours, what is in focus. Every value's default changes nothing.
///
/// [Renderer3D.post] goes for every view; [Render3DView.post] for one.
/// Needs an HDR device.
final class PostSettings3D {
  /// Exposure on top of [Environment.exposure], in stops (1: twice as
  /// bright).
  double exposure = 0;

  /// Whether the exposure adapts to how bright the picture is, as an eye
  /// does.
  bool autoExposure = false;

  /// The grey the picture is brought to, linear.
  double autoGrey = 0.16;

  /// The least auto-exposure may multiply the light by.
  double autoMin = 0.25;

  /// The most auto-exposure may multiply the light by.
  double autoMax = 6;

  /// How far it goes towards what it wants, 0..1.
  double autoAmount = 1;

  /// How fast it adapts to brighter light, per second.
  double autoSpeedUp = 3;

  /// How fast it adapts to the dark, per second.
  double autoSpeedDown = 1.2;

  /// Warmer above 0, colder below, -1..1.
  double temperature = 0;

  /// Towards magenta above 0, green below, -1..1.
  double tint = 0;

  /// Multiplied into the light.
  (double, double, double) filter = (1, 1, 1);

  /// How strong the colours are: 1 as they are, 0 grey.
  double saturation = 1;

  /// How far dark and bright are apart: 1 as they are.
  double contrast = 1;

  /// Added to the shadows, about -0.2..0.2.
  (double, double, double) lift = (0, 0, 0);

  /// Brightens the middle above 1, darkens it below.
  (double, double, double) gamma = (1, 1, 1);

  /// Multiplied into the highlights.
  (double, double, double) gain = (1, 1, 1);

  /// A lookup table for the colours: N slices of N by N pixels side by
  /// side (256 x 16, 1024 x 32), blue growing from slice to slice, red
  /// along one and green down it, in sRGB both ways. Null for none.
  GpuTexture? lut;

  /// How much of [lut] is used, 0..1.
  double lutStrength = 1;

  /// How dark the corners get, 0..1.
  double vignette = 0;

  /// Where the corners' darkening starts: 0 the middle, 1 the corner.
  double vignetteStart = 0.45;

  /// Film grain, about 0..0.2.
  double grain = 0;

  /// How strong the blur of what is out of focus is, 0..1; 0 costs nothing.
  double focusBlur = 0;

  /// The distance in focus, metres.
  double focusDistance = 5;

  /// How far either side of it is still sharp, metres.
  double focusRange = 1.5;

  /// How far before the sharp part things are wholly blurred, metres; 0
  /// leaves what is near sharp.
  double focusNear = 2;

  /// How far behind the sharp part things are wholly blurred, metres; 0
  /// leaves what is far sharp.
  double focusFar = 12;

  /// The widest blur, as a share of the picture's height.
  double focusSize = 0.012;

  /// Motion blur: the share of the time between frames a shutter is open,
  /// 0..1; 0 costs nothing. Things that move by themselves blur with it
  /// too.
  double motionBlur = 0;

  /// The bloom's strength in this view; null as [Renderer3D.bloom] says.
  double? bloom;

  /// Whether the colours are changed at all.
  bool get grades =>
      temperature != 0 ||
      tint != 0 ||
      filter != _one ||
      saturation != 1 ||
      contrast != 1 ||
      lift != _zero ||
      gamma != _one ||
      gain != _one ||
      (lut != null && lutStrength > 0);

  static const _one = (1.0, 1.0, 1.0);
  static const _zero = (0.0, 0.0, 0.0);

  /// Takes on every value of [other].
  void copyFrom(PostSettings3D other) => blend(other, other, 1);

  /// Becomes [a] a share [t] of the way to [b]: numbers in between, what
  /// is on or off as the nearer says.
  void blend(PostSettings3D a, PostSettings3D b, double t) {
    double n(double x, double y) => x == y ? x : x + (y - x) * t;
    (double, double, double) c(
      (double, double, double) x,
      (double, double, double) y,
    ) => (n(x.$1, y.$1), n(x.$2, y.$2), n(x.$3, y.$3));
    final near = t < 0.5 ? a : b;
    // One side without a table is the other's at no strength.
    final from = a.lut == null ? 0.0 : a.lutStrength;
    final to = b.lut == null ? 0.0 : b.lutStrength;
    final table = near.lut ?? a.lut ?? b.lut;
    final strength = table == null ? near.lutStrength : n(from, to);
    // Focus blurs in at the side's own distance.
    final focus = a.focusBlur <= 0 ? b : (b.focusBlur <= 0 ? a : null);
    double f(double Function(PostSettings3D s) of) =>
        focus == null ? n(of(a), of(b)) : of(focus);
    exposure = n(a.exposure, b.exposure);
    autoExposure = near.autoExposure;
    autoGrey = n(a.autoGrey, b.autoGrey);
    autoMin = n(a.autoMin, b.autoMin);
    autoMax = n(a.autoMax, b.autoMax);
    autoAmount = n(a.autoAmount, b.autoAmount);
    autoSpeedUp = n(a.autoSpeedUp, b.autoSpeedUp);
    autoSpeedDown = n(a.autoSpeedDown, b.autoSpeedDown);
    temperature = n(a.temperature, b.temperature);
    tint = n(a.tint, b.tint);
    filter = c(a.filter, b.filter);
    saturation = n(a.saturation, b.saturation);
    contrast = n(a.contrast, b.contrast);
    lift = c(a.lift, b.lift);
    gamma = c(a.gamma, b.gamma);
    gain = c(a.gain, b.gain);
    lut = table;
    lutStrength = strength;
    vignette = n(a.vignette, b.vignette);
    vignetteStart = n(a.vignetteStart, b.vignetteStart);
    grain = n(a.grain, b.grain);
    final distance = f((s) => s.focusDistance);
    final range = f((s) => s.focusRange);
    final before = f((s) => s.focusNear);
    final behind = f((s) => s.focusFar);
    final size = f((s) => s.focusSize);
    focusBlur = n(a.focusBlur, b.focusBlur);
    focusDistance = distance;
    focusRange = range;
    focusNear = before;
    focusFar = behind;
    focusSize = size;
    motionBlur = n(a.motionBlur, b.motionBlur);
    bloom = switch ((a.bloom, b.bloom)) {
      (final double x, final double y) => n(x, y),
      _ => near.bloom,
    };
  }
}
