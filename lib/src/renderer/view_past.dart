part of 'renderer_3d.dart';

/// What a view keeps from one frame to the next: where it was seen from,
/// and the pictures the next frame reads (contact shade, the temporal
/// history, the exposure the eye has adapted to). One for each surface.
final class _ViewPast {
  /// Whether there was a frame before that this one goes on from.
  bool known = false;

  /// World -> clip (the engine's, without jitter) of the frame before, in
  /// this frame's world.
  final Matrix4 viewProjection = Matrix4.identity();

  /// The frame before's view depth: its dot with a point, in this frame's
  /// world.
  final Float64List forward = Float64List(4);

  final Vector3 camera = Vector3.zero();
  final Vector3 origin = Vector3.zero();
  double time = 0;

  /// Which of the places in a pixel comes next.
  int sample = 0;

  /// Whether what moved between the frames can be told: not over a move of
  /// the world's origin.
  bool sameWorld = true;

  GpuTexture? contact;
  bool contactKnown = false;

  final List<GpuTexture?> _pictures = [null, null];
  int _picture = 0;
  bool pictureKnown = false;

  final List<GpuTexture?> _exposures = [null, null];
  int _exposure = 0;
  bool exposureKnown = false;

  /// Seconds since the frame before.
  double elapsed = 1 / 60;

  /// The last picture made, or null.
  GpuTexture? get picture => pictureKnown ? _pictures[_picture] : null;

  /// The exposure last made, or null.
  GpuTexture? get exposure => exposureKnown ? _exposures[_exposure] : null;

  /// A picture to make the next one in, never the last.
  GpuTexture nextPicture(GpuDevice device, int width, int height) {
    _picture = 1 - _picture;
    return _pictures[_picture] = _sized(
      device,
      _pictures[_picture],
      width,
      height,
    );
  }

  GpuTexture nextExposure(GpuDevice device) {
    _exposure = 1 - _exposure;
    return _exposures[_exposure] = _sized(
      device,
      _exposures[_exposure],
      1,
      1,
    );
  }

  GpuTexture contactFor(GpuDevice device, int width, int height) =>
      contact = _sized(device, contact, width, height);

  static GpuTexture _sized(
    GpuDevice device,
    GpuTexture? texture,
    int width,
    int height,
  ) {
    if (texture != null &&
        texture.desc.width == width &&
        texture.desc.height == height) {
      return texture;
    }
    return device.createTexture(
      GpuTextureDesc(
        width: width,
        height: height,
        format: GpuFormat.rgba16f,
        renderTarget: true,
        kept: true,
      ),
    );
  }

  /// Nothing of the frames before goes for the next one.
  void forget() {
    known = false;
    contactKnown = false;
    pictureKnown = false;
    exposureKnown = false;
  }
}

/// Following a view from frame to frame.
extension _Past on Renderer3D {
  /// The settings [view]'s picture is finished with.
  PostSettings3D _postOf(Render3DView view) => view.post ?? post;

  /// Makes ready what [surface]'s frame before left, or null where nothing
  /// drawn now needs it.
  _ViewPast? _beginPast(
    Render3DScene scene,
    Render3DView view,
    GpuSurface surface,
  ) {
    final finish = _postOf(view);
    if (!_hdr ||
        !(temporal.enabled ||
            contactShade.enabled ||
            finish.autoExposure ||
            _world.waterSeen ||
            finish.motionBlur > 0)) {
      _pasts[surface] = null;
      return null;
    }
    final past = _pasts[surface] ??= _ViewPast();
    final now = _lodClock.elapsedMicroseconds / 1e6;
    past.elapsed = (now - past.time).clamp(1e-4, 0.25);
    past.time = now;
    final shift = scene.origin - past.origin;
    past.sameWorld = shift.lengthSquared == 0;
    if (past.known && !past.sameWorld) {
      // What was at p is now at p - shift.
      past.viewProjection.multiply(
        Matrix4.translationValues(shift.x, shift.y, shift.z),
      );
      final f = past.forward;
      f[3] += f[0] * shift.x + f[1] * shift.y + f[2] * shift.z;
      past.camera.sub(shift);
    }
    past.origin.setFrom(scene.origin);
    if (past.known) {
      // A jump of the camera starts afresh.
      final v = view.view.storage, f = past.forward;
      final turned = v[2] * f[0] + v[6] * f[1] + v[10] * f[2];
      if (view.cut ||
          turned < 0.6 ||
          past.camera.distanceToSquared(view.cameraPosition) > 400) {
        past.forget();
      }
    }
    view.cut = false;
    return past;
  }

  /// This frame is the frame before of the next.
  void _endPast(_ViewPast past, Render3DView view) {
    past.viewProjection.setFrom(_engineViewProjection);
    final v = view.view.storage;
    past.forward
      ..[0] = v[2]
      ..[1] = v[6]
      ..[2] = v[10]
      ..[3] = v[14];
    past.camera.setFrom(view.cameraPosition);
    past.known = true;
  }

  /// Moves the scene a part of a pixel in [projection] (the GPU's), by
  /// [_jitterX], [_jitterY] of its width and height.
  void _jitter(Matrix4 projection) {
    if (_jitterX == 0 && _jitterY == 0) return;
    final s = projection.storage;
    for (var c = 0; c < 16; c += 4) {
      s[c] += 2 * _jitterX * s[c + 3];
      s[c + 1] -= 2 * _jitterY * s[c + 3];
    }
  }

  /// Picks the place in a pixel this frame is drawn at.
  void _pickJitter(_ViewPast? past, int width, int height, double scale) {
    _jitterX = _jitterY = 0;
    if (past == null || !temporal.enabled) return;
    // Fewer pixels need more places to cover the whole picture's.
    final places = (temporal.samples / (scale * scale)).round().clamp(1, 64);
    past.sample = (past.sample + 1) % places;
    _jitterX = (_radicalInverse(past.sample + 1, 2) - 0.5) / width;
    _jitterY = (_radicalInverse(past.sample + 1, 3) - 0.5) / height;
  }

  static double _radicalInverse(int n, int base) {
    var result = 0.0, f = 1.0;
    while (n > 0) {
      f /= base;
      result += f * (n % base);
      n ~/= base;
    }
    return result;
  }
}
