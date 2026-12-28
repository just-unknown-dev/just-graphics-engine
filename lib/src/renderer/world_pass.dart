part of 'renderer_3d.dart';

/// What the sky and the weather are drawn from, one for a renderer: made on
/// other isolates the first time they are wanted.
final class _WorldState {
  // The air: its tables here and on the GPU, and the sky drawn from them.
  AtmosphereTables? air;
  Future<void>? airComing;
  GpuTexture? through, scattered;
  GpuTexture? skyView;
  final Float64List skyFor = Float64List(16);
  bool skyKnown = false;
  double hazeNow = 1;

  // The noise clouds, puddles, ripples and foam are cut from.
  GpuTexture? sky, water;
  Future<void>? noiseComing;

  // The highest thing at each spot round the camera.
  GpuTexture? cover;
  Render3DScene? coverOf;
  final Vector3 coverAt = Vector3.zero();
  int coverAge = 0;
  bool coverKnown = false;
  final ShadowFit coverFit = ShadowFit();
  final _DrawQueue coverCasters = _DrawQueue();
  final List<_BatchDraw> coverBatches = [];

  // Rain: a drop's strip, where drops start, how far they have fallen.
  GpuBuffer? drop, seeds;
  int seedCount = 0;
  double rainTime = 0;
  final Vector3 fallen = Vector3.zero();

  // Water: a round sheet and a square one.
  _Sheet? round, square;
  bool waterSeen = false;
  WaterSurface? above;
}

/// A grid of points in a plane, and its triangles.
final class _Sheet {
  _Sheet(this.vertices, this.indices, this.count);

  final GpuBuffer vertices, indices;
  final int count;
}

/// The sky, clouds, rain and water.
extension _WorldPass on Renderer3D {
  /// How many metres the cover map is across, and its texels.
  static const double _coverSize = 128;
  static const int _coverTexels = 256;

  /// How far over the camera it starts, and how deep it is (COVER_DEEP).
  static const double _coverAbove = 220, _coverDeep = 440;

  bool _skyFromAir(Environment env) =>
      _hdr && env.sky && !env.skybox && env.atmosphere.enabled;

  bool _wantsNoise(Render3DScene scene) {
    final env = scene.environment;
    return env.clouds.cover > 0 ||
        env.clouds.wisps > 0 ||
        env.wetness > 0 ||
        scene.waters.isNotEmpty ||
        (env.atmosphere.enabled && env.atmosphere.moonSize > 0);
  }

  Future<void> _makeAir(double haze) => _world.airComing ??= () async {
    try {
      final air = await AtmosphereTables.build(haze: haze);
      await _gate?.open();
      GpuTexture upload(Float32List table, int width, int height) =>
          device.createTexture(
            GpuTextureDesc(
              width: width,
              height: height,
              format: GpuFormat.rgba16f,
              storage: GpuStorage.host,
            ),
          )..upload(AtmosphereTables.halfFloatsOf(table));
      _world
        ..through = upload(
          air.transmittance,
          AtmosphereTables.throughWidth,
          AtmosphereTables.throughHeight,
        )
        ..scattered = upload(
          air.scattered,
          AtmosphereTables.scatteredWidth,
          AtmosphereTables.scatteredHeight,
        )
        ..air = air
        ..skyKnown = false;
    } finally {
      _world.airComing = null;
    }
  }();

  Future<void> _makeNoise() => _world.noiseComing ??= () async {
    try {
      const size = WorldNoiseData.size;
      final data = await WorldNoiseData.build(
        maxLevels: device.maxMipLevels(size, size),
      );
      await _gate?.open();
      GpuTexture upload(List<Uint8List> levels) {
        final texture = device.createTexture(
          GpuTextureDesc(
            width: size,
            height: size,
            storage: GpuStorage.host,
            mipLevels: levels.length,
          ),
        );
        for (var level = 0; level < levels.length; level++) {
          texture.upload(
            levels[level].buffer.asByteData(
              levels[level].offsetInBytes,
              levels[level].lengthInBytes,
            ),
            mipLevel: level,
          );
        }
        return texture;
      }

      _world
        ..sky = upload(data.sky)
        ..water = upload(data.water);
    } finally {
      _world.noiseComing = null;
    }
  }();

  /// Asks for what [scene]'s sky and weather need and is not there yet;
  /// finds which water the camera is under.
  void _beginWorld(Render3DScene scene, Render3DView view) {
    final env = scene.environment;
    final world = _world;
    if (_skyFromAir(env)) {
      final haze = (env.atmosphere.haze.clamp(0.0, 40.0) * 4).round() / 4;
      if (world.air?.haze != haze) unawaited(_makeAir(haze));
    }
    if (world.sky == null && _wantsNoise(scene)) unawaited(_makeNoise());
    world
      ..waterSeen = false
      ..above = null;
    for (final water in scene.waters) {
      if (!water.visible) continue;
      final eye = view.cameraPosition;
      if (water.covers(eye.x, eye.z) && eye.y > water.heightAt(eye.x, eye.z)) {
        world.above = water;
      }
      if (_waterInView(water, eye)) world.waterSeen = true;
    }
  }

  bool _waterInView(WaterSurface water, Vector3 eye) {
    if (water.width <= 0 || water.depth <= 0) return true;
    final c = math.cos(water.turn).abs(), s = math.sin(water.turn).abs();
    final x = (water.width * c + water.depth * s) / 2;
    final z = (water.width * s + water.depth * c) / 2;
    var high = 0.1;
    for (final wave in water.waves) {
      high += wave.height;
    }
    final at = water.centre;
    _waterBox.min.setValues(at.x - x - high, at.y - high, at.z - z - high);
    _waterBox.max.setValues(at.x + x + high, at.y + high, at.z + z + high);
    return _frustum.intersectsAabb(_waterBox);
  }

  /// The weather's part of the `Frame` block.
  void _writeWeather(
    UniformWriter w,
    int Function(String member) at,
    Render3DScene scene,
  ) {
    final env = scene.environment;
    final world = _world;
    final noise = world.sky != null;
    final (x, z, per, threshold) = _cloudPlace(scene);
    w
      ..vec4(at('clouds'), x, z, per, noise ? threshold : 2)
      ..vec4(
        at('cloud_shadow'),
        env.clouds.height + scene.origin.y,
        env.clouds.softness.clamp(0.02, 1.0),
        noise && env.clouds.cover > 0 ? env.clouds.shadows.clamp(0.0, 1.0) : 0,
        0,
      )
      ..vec4(
        at('wet'),
        noise ? env.wetness.clamp(0.0, 1.0) : 0,
        env.puddles.clamp(0.0, 1.0),
        env.night.clamp(0.0, 1.0),
        world.coverKnown ? 1 : 0,
      )
      ..vec4(
        at('cover_map'),
        world.coverAt.x - _coverSize / 2,
        world.coverAt.z - _coverSize / 2,
        1 / _coverSize,
        world.coverAt.y - _coverAbove,
      );
    _writeWind(w, at('wind'), env.wind);
    final rain = env.surfaceRain, falling = env.precipitation;
    w
      ..vec4(
        at('rain'),
        rain.drops.clamp(0.0, 1.0),
        rain.runs.clamp(0.0, 1.0),
        falling.snow ? 0 : falling.amount.clamp(0.0, 1.0),
        rain.splashes.clamp(0.0, 1.0),
      )
      ..vec4(
        at('rain_shape'),
        rain.size.clamp(0.1, 10.0),
        math.max(rain.reach, 0),
        0,
        0,
      );
  }

  void _writeWind(UniformWriter w, int at, WindSettings3D wind) => w.vec4(
    at,
    wind.x,
    // A sine of a float has few places left after hours.
    wind.time % 3600,
    wind.z,
    wind.gusts.clamp(0.0, 1.0),
  );

  /// Where the clouds' layer is (added to uv, uv a metre) and the noise
  /// above which there is cloud.
  (double, double, double, double) _cloudPlace(Render3DScene scene) {
    final clouds = scene.environment.clouds;
    final per = 1 / math.max(clouds.size, 1.0);
    final cover = clouds.cover.clamp(0.0, 1.0);
    return (
      ((scene.origin.x - clouds.x) * per) % 1.0,
      ((scene.origin.z - clouds.z) * per) % 1.0,
      per,
      cover <= 0 ? 2 : 1 - cover * (1 + clouds.softness * 0.6),
    );
  }

  /// The light round the scene, averaged over the sky above.
  (double, double, double) _lightAbove(Environment env) {
    final map = env.map;
    if (map == null) return env.ambientSky;
    final sh = map.sh;
    double of(int c) => math.max(
      0,
      (sh[c] * 0.282095 -
              sh[3 + c] * 0.488603 -
              sh[18 + c] * 0.315392 -
              sh[24 + c] * 0.546274) *
          env.mapBrightness,
    );
    return (of(0), of(1), of(2));
  }

  /// Draws the sky's picture where the sun, moon or air has changed since
  /// the last, and the map of what lies under something where rain falls.
  void _prepareWorld(
    GpuCommands commands,
    Render3DScene scene,
    Render3DView view,
  ) {
    final env = scene.environment;
    if (_skyFromAir(env) && _world.air != null) _skyViewPass(commands, env);
    if (_depthMaps &&
        viewMode == Render3DViewMode.lit &&
        (env.wetness > 0 || env.precipitation.amount > 0)) {
      _coverPass(commands, scene, view);
    } else {
      _world.coverKnown = false;
    }
  }

  void _skyViewPass(GpuCommands commands, Environment env) {
    final world = _world, air = env.atmosphere;
    final now = _skyKey;
    now
      ..[0] = air.sun.x
      ..[1] = air.sun.y
      ..[2] = air.sun.z
      ..[3] = air.sunLight.$1
      ..[4] = air.sunLight.$2
      ..[5] = air.sunLight.$3
      ..[6] = air.moon.x
      ..[7] = air.moon.y
      ..[8] = air.moon.z
      ..[9] = air.moonLight.$1
      ..[10] = air.moonLight.$2
      ..[11] = air.moonLight.$3
      ..[12] = world.air!.haze;
    if (world.skyKnown) {
      var same = true;
      for (var i = 0; i < 13; i++) {
        // A twentieth of a degree of the sun, a two-hundredth of its light.
        if ((now[i] - world.skyFor[i]).abs() > 9e-4 * math.max(1, now[i])) {
          same = false;
          break;
        }
      }
      if (same) return;
    }
    world.skyFor.setAll(0, now);
    final target = world.skyView ??= device.createTexture(
      const GpuTextureDesc(
        width: 256,
        height: 128,
        format: GpuFormat.rgba16f,
        renderTarget: true,
        kept: true,
      ),
    );
    _over(commands, Renderer3DPipelines.skyView, target, (pass, pipeline) {
      final block = pipeline.uniformBlock('SkyView')!;
      final moonlit = now[9] + now[10] + now[11] > 0;
      final w = _writers.of(block)
        ..vec4(block.offsetOf('sun')!, now[0], now[1], now[2], 0.05)
        ..vec4(block.offsetOf('sun_light')!, now[3], now[4], now[5], now[12])
        ..vec4(block.offsetOf('moon')!, now[6], now[7], now[8], moonlit ? 1 : 0)
        ..vec4(block.offsetOf('moon_light')!, now[9], now[10], now[11], 0);
      pass
        ..setUniforms('SkyView', device.frameData(w.bytes))
        ..setTexture('through_texture', world.through!)
        ..setTexture('scattered_texture', world.scattered!);
    });
    world.skyKnown = true;
  }

  /// Draws the height of the highest thing at each spot round the camera,
  /// as rain falling straight down meets it.
  void _coverPass(
    GpuCommands commands,
    Render3DScene scene,
    Render3DView view,
  ) {
    final world = _world, eye = view.cameraPosition;
    const texel = _coverSize / _coverTexels;
    final x = (eye.x / 8).roundToDouble() * 8;
    final z = (eye.z / 8).roundToDouble() * 8;
    world.coverAge++;
    if (world.coverKnown &&
        identical(world.coverOf, scene) &&
        world.coverAge < 120 &&
        world.coverAt.x == x &&
        world.coverAt.z == z &&
        (world.coverAt.y - eye.y).abs() < 40) {
      return;
    }
    world
      ..coverOf = scene
      ..coverAge = 0
      ..coverAt.setValues(x, eye.y, z);
    // Looking down the world's +Y: x across, z down the picture.
    const half = _coverSize / 2;
    final fit = world.coverFit;
    fit.projection.storage
      ..fillRange(0, 16, 0)
      ..[0] = 1 / half
      ..[9] = 1 / half
      ..[6] = 1 / _coverDeep
      ..[12] = -x / half
      ..[13] = -z / half
      ..[14] = (_coverAbove - eye.y) / _coverDeep
      ..[15] = 1;
    fit
      ..view.setIdentity()
      ..viewProjection.setFrom(fit.projection)
      ..frustum.setFromViewProjection(fit.viewProjection)
      ..radius = half
      ..texelSize = texel
      ..depthRange = _coverDeep;
    final index = _indexOf(scene);
    _collectCasters(
      scene,
      index,
      view,
      fit,
      world.coverCasters,
      least: 0.3,
      posed: false,
      // The map is kept a while: a car passing would leave its roof there.
      rested: 60,
      // Ground seldom casts a shadow, but rain lands on it.
      ground: true,
    );
    _collectBatchCasters(scene, index, view, fit, world.coverBatches);
    final map = world.cover ??= device.createTexture(
      const GpuTextureDesc(
        width: _coverTexels,
        height: _coverTexels,
        format: GpuFormat.r32f,
        renderTarget: true,
        kept: true,
      ),
    );
    final pass = commands.beginPass(
      GpuRenderTargets([
        GpuColorTarget(map, load: GpuLoad.load),
      ], depth: GpuDepthTarget(_transientDepth(_coverTexels, _coverTexels))),
    );
    _wipeRegion(pass);
    ClipFixup.flipY(fit.projection, _gpuShadowProjection);
    _drawCasters(
      pass,
      null,
      _gpuShadowProjection,
      world.coverCasters,
      world.coverBatches,
      shadow: true,
    );
    world.coverKnown = true;
  }

  /// A drop's strip, and seeds for [count] drops or more.
  void _makeDrops(PrecipitationSettings falling, int count) {
    final world = _world;
    world.drop ??= device.createBuffer(
      Float32List.fromList([
        -1, 0, 1, 0, 1, 1, //
        -1, 0, 1, 1, -1, 1,
      ]).buffer.asByteData(),
    );
    if (world.seedCount >= count) return;
    final random = math.Random(11);
    final seeds = Float32List(falling.most.clamp(count, 60000) * 4);
    for (var i = 0; i < seeds.length; i++) {
      seeds[i] = random.nextDouble();
    }
    world
      ..seeds = device.createBuffer(seeds.buffer.asByteData())
      ..seedCount = seeds.length ~/ 4;
  }

  /// The light drops falling [bright] times as brightly as what lights them
  /// give.
  (double, double, double) _dropLight(Render3DScene scene, double bright) {
    final (r, g, b) = _lightAbove(scene.environment);
    final sun = scene.sun, lit = sun.enabled ? 0.06 * sun.intensity : 0.0;
    return (
      (r + lit * sun.color.$1) * bright,
      (g + lit * sun.color.$2) * bright,
      (b + lit * sun.color.$3) * bright,
    );
  }

  /// What rain throws up where it hits, close to the camera.
  void _drawSplashes(
    GpuPass pass,
    Render3DScene scene,
    Render3DView view,
    GpuBufferView frame,
  ) {
    final env = scene.environment, falling = env.precipitation;
    final world = _world, rain = env.surfaceRain;
    // Without the map of what rain falls on there is nowhere to put them.
    if (falling.snow || world.above != null || !world.coverKnown) return;
    final amount = falling.amount.clamp(0.0, 1.0);
    final shown = rain.splashes.clamp(0.0, 1.0);
    final reach = math.min(rain.reach, 14.0);
    if (reach <= 0) return;
    // As many a square metre whatever the reach.
    final near = reach / 14;
    final count =
        (falling.most.clamp(0, 60000) * 0.6 * amount * shown * near * near)
            .round();
    if (count == 0) return;
    _makeDrops(falling, count);
    final wide = reach * 2;
    final eye = view.cameraPosition, origin = scene.origin;
    final pipeline = _pipelines[Renderer3DPipelines.splash];
    final block = pipeline.uniformBlock('Splash')!;
    final (r, g, b) = _dropLight(scene, falling.brightness * 2.4);
    final w = _writers.of(block)
      ..vec4(
        block.offsetOf('box')!,
        wide,
        0.07 * rain.size.clamp(0.1, 10.0),
        3.6,
        reach,
      )
      ..vec4(
        block.offsetOf('moved')!,
        ((eye.x + origin.x) / wide) % 1.0,
        ((eye.z + origin.z) / wide) % 1.0,
        0,
        0,
      )
      ..vec4(block.offsetOf('color')!, r, g, b, 0.8);
    pass
      ..setPipeline(pipeline)
      ..setUniforms('Frame', frame)
      ..setUniforms('Splash', device.frameData(w.bytes))
      ..setTexture(
        'cover_texture',
        world.cover!,
        sampler: GpuSampler.nearestClamp,
        vertexStage: true,
      )
      ..setVertexBuffer(0, world.drop!.view())
      ..setVertexBuffer(1, world.seeds!.view())
      ..setDepth(write: false, compare: GpuCompare.greater)
      ..setCull(GpuCull.none)
      ..setBlend(GpuBlend.premultiplied)
      ..draw(6, instances: count);
    stats
      ..drawCalls += 1
      ..splashes += count;
  }

  /// Rain or snow over the scene.
  void _drawPrecipitation(
    GpuPass pass,
    Render3DScene scene,
    Render3DView view,
    GpuBufferView frame,
  ) {
    final env = scene.environment, falling = env.precipitation;
    final world = _world;
    final amount = falling.amount.clamp(0.0, 1.0);
    if (amount <= 0 || world.above != null) return;
    final count = (falling.most.clamp(0, 60000) * amount).round();
    if (count == 0) return;
    _makeDrops(falling, count);
    final snow = falling.snow;
    final wind = env.wind;
    final fall = _way
      ..setValues(
        wind.x * (snow ? 5 : 7),
        snow ? 1.5 : 9.5,
        wind.z * (snow ? 5 : 7),
      );
    final seconds = (wind.time - world.rainTime).clamp(0.0, 0.25);
    world.rainTime = wind.time;
    world.fallen.setValues(
      world.fallen.x + fall.x * seconds,
      world.fallen.y + fall.y * seconds,
      world.fallen.z + fall.z * seconds,
    );
    // Flakes are seen less far off than streaks, and closer together.
    final wide = falling.reach.clamp(4.0, 80.0) * (snow ? 0.9 : 2);
    final high = math.min(wide, snow ? 16.0 : 24.0);
    final eye = view.cameraPosition, origin = scene.origin;
    // The drops stay where they are in the world as the camera moves.
    double moved(double fallen, double eye, double box) =>
        ((fallen - eye) / box) % 1.0;
    final pipeline = _pipelines[Renderer3DPipelines.rain];
    final block = pipeline.uniformBlock('Rain')!;
    final (r, g, b) = _dropLight(
      scene,
      falling.brightness * (snow ? 1.6 : 2.2),
    );
    const streak = 0.055;
    final w = _writers.of(block)
      ..vec4(block.offsetOf('box')!, wide, high, wide, snow ? 0.026 : 0.0045)
      ..vec4(
        block.offsetOf('moved')!,
        moved(world.fallen.x, eye.x + origin.x, wide),
        moved(world.fallen.y, eye.y + origin.y, high),
        moved(world.fallen.z, eye.z + origin.z, wide),
        0,
      )
      ..vec4(
        block.offsetOf('way')!,
        fall.x * streak,
        fall.y * streak,
        fall.z * streak,
        snow ? 1 : 0,
      )
      ..vec4(block.offsetOf('color')!, r, g, b, snow ? 0.9 : 0.42);
    final drops = pipeline.uniformBlock('Drops')!;
    final uniforms = device.frameData(w.bytes);
    final options = _writers.of(drops)
      ..vec4(drops.offsetOf('options')!, snow ? 1 : 0, 0, 0, 0);
    pass
      ..setPipeline(pipeline)
      ..setUniforms('Frame', frame)
      ..setUniforms('Rain', uniforms)
      ..setUniforms('Drops', device.frameData(options.bytes))
      ..setTexture(
        'cover_texture',
        world.coverKnown ? world.cover! : defaults.white,
        sampler: GpuSampler.nearestClamp,
        vertexStage: true,
      )
      ..setVertexBuffer(0, world.drop!.view())
      ..setVertexBuffer(1, world.seeds!.view())
      ..setDepth(write: false, compare: GpuCompare.greater)
      ..setCull(GpuCull.none)
      ..setBlend(GpuBlend.premultiplied)
      ..draw(6, instances: count);
    stats
      ..drawCalls += 1
      ..particles += count;
  }

  static const int _rings = 96, _spokes = 192, _side = 128;

  /// Rings about a middle, each 1.075 times as far out as the last.
  _Sheet _roundSheet() => _world.round ??= () {
    final points = Float32List((1 + _rings * _spokes) * 2);
    final indices = <int>[];
    for (var r = 0; r < _rings; r++) {
      final out = math.pow(1.095, r - _rings + 1).toDouble();
      for (var s = 0; s < _spokes; s++) {
        final a = 2 * math.pi * (s + (r.isOdd ? 0.5 : 0)) / _spokes;
        final o = (1 + r * _spokes + s) * 2;
        points[o] = math.cos(a) * out;
        points[o + 1] = math.sin(a) * out;
        final next = (s + 1) % _spokes;
        int at(int ring, int spoke) => 1 + ring * _spokes + spoke;
        if (r == 0) {
          indices.addAll([0, at(0, s), at(0, next)]);
        } else {
          indices.addAll([
            at(r - 1, s), at(r, s), at(r - 1, next), //
            at(r - 1, next), at(r, s), at(r, next),
          ]);
        }
      }
    }
    return _sheet(points, indices);
  }();

  _Sheet _squareSheet() => _world.square ??= () {
    const n = _side + 1;
    final points = Float32List(n * n * 2);
    final indices = <int>[];
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        final o = y * n + x;
        points[o * 2] = 2 * x / _side - 1;
        points[o * 2 + 1] = 2 * y / _side - 1;
        if (x < _side && y < _side) {
          indices.addAll([o, o + 1, o + n, o + 1, o + n + 1, o + n]);
        }
      }
    }
    return _sheet(points, indices);
  }();

  _Sheet _sheet(Float32List points, List<int> indices) => _Sheet(
    device.createBuffer(points.buffer.asByteData()),
    device.createBuffer(Uint16List.fromList(indices).buffer.asByteData()),
    indices.length,
  );

  /// The scene's waters, over what is drawn so far.
  void _drawWaters(
    GpuPass pass,
    Render3DScene scene,
    Render3DView view,
    _LitBindings b,
  ) {
    final world = _world;
    if (!world.waterSeen) return;
    final pipeline = _pipelines[Renderer3DPipelines.water];
    final block = pipeline.uniformBlock('Water')!;
    pass
      ..setPipeline(pipeline)
      ..setUniforms('Frame', b.frame)
      ..setUniforms('Lights', b.lights);
    _bindScene(pass, b, cover: false);
    pass
      ..setTexture(
        'water_noise',
        world.water ?? defaults.flatNormal,
        sampler: GpuSampler.linearRepeat,
      )
      ..setTexture(
        'sky_view',
        world.skyView ?? defaults.black,
        sampler: _allRound,
      )
      ..setDepth(compare: GpuCompare.greater)
      ..setCull(GpuCull.none)
      ..setBlend(GpuBlend.premultiplied);
    for (final water in scene.waters) {
      if (!water.visible || !_waterInView(water, view.cameraPosition)) continue;
      final uniforms = device.frameData(
        _waterBlock(
          block,
          scene,
          water,
          known: !identical(b.contact, defaults.white),
        ),
      );
      final endless = water.width <= 0 || water.depth <= 0;
      final sheet = endless ? _roundSheet() : _squareSheet();
      pass
        ..setUniforms('Water', uniforms)
        ..setVertexBuffer(0, sheet.vertices.view())
        ..setIndexBuffer(sheet.indices.view(), GpuIndexType.uint16)
        ..drawIndexed(sheet.count);
      stats
        ..drawCalls += 1
        ..triangles += sheet.count ~/ 3;
    }
  }

  ByteData _waterBlock(
    GpuUniformBlock block,
    Render3DScene scene,
    WaterSurface water, {
    required bool known,
  }) {
    int at(String member) => block.offsetOf(member)!;
    final w = _writers.of(block);
    final endless = water.width <= 0 || water.depth <= 0;
    final count = math.min(water.waves.length, WaterWave.most);
    final centre = water.centre;
    w
      ..vec4(at('place'), centre.x, centre.y, centre.z, 9000)
      ..vec4(
        at('shape'),
        math.cos(water.turn),
        math.sin(water.turn),
        endless ? 0 : water.width / 2,
        endless ? 0 : water.depth / 2,
      );
    var steepest = 0.0;
    for (var i = 0; i < count; i++) {
      final wave = water.waves[i];
      final k = 2 * math.pi / math.max(wave.length, 0.01);
      final lean = water.leanOf(i);
      steepest += lean * k;
      w
        ..vec4(
          at('waves') + i * 16,
          math.cos(wave.direction),
          math.sin(wave.direction),
          k,
          wave.height / 2,
        )
        ..vec4(at('motion') + i * 16, water.phaseOf(i), lean, 0, 0);
    }
    final per = 1 / math.max(water.rippleSize, 0.1);
    final time = water.time * water.speed;
    double drift(double metres, double speed, double per) =>
        (metres * per + speed * time * per) % 1.0;
    final o = water.origin;
    w
      ..vec4(
        at('body'),
        water.color.$1,
        water.color.$2,
        water.color.$3,
        water.clarity,
      )
      ..vec4(
        at('foam'),
        water.foamColor.$1,
        water.foamColor.$2,
        water.foamColor.$3,
        _world.water == null ? 0 : water.foam.clamp(0.0, 1.0),
      )
      ..vec4(
        at('foam_shape'),
        math.max(water.shore, 1e-3),
        // Crests foam where the waves together lean hard.
        1 - steepest * 0.62,
        1 / 4.5,
        0,
      )
      ..vec4(
        at('ripples'),
        water.ripples.clamp(0.0, 2.0) * 0.55,
        per,
        water.roughness,
        count.toDouble(),
      )
      ..vec4(
        at('drift'),
        drift(o.x, 0.35, per),
        drift(o.z, 0.22, per),
        drift(o.x, -0.42, per * 0.37),
        drift(o.z, 0.5, per * 0.37),
      )
      ..vec4(
        at('options'),
        known ? 1 : 0,
        identical(_world.above, water) ? 1 : 0,
        0,
        0,
      );
    return w.bytes;
  }

  /// How far what the scene shows is, for the next frame's water, where
  /// contact shade does not leave it.
  void _sceneDepthForWater(
    GpuCommands commands,
    _ViewPast past,
    GpuTexture scene,
  ) {
    final depth = past.contactFor(
      device,
      math.max(1, scene.desc.width ~/ 2),
      math.max(1, scene.desc.height ~/ 2),
    );
    _over(commands, Renderer3DPipelines.sceneDepth, depth, (pass, _) {
      pass.setTexture('scene', scene, sampler: GpuSampler.nearestClamp);
    });
    past.contactKnown = true;
  }

  /// Binds the pictures every lit surface reads, and with [cover] what
  /// lies under something: water is wet as it is, and binding a picture a
  /// shader was compiled without crashes Flutter GPU.
  void _bindScene(GpuPass pass, _LitBindings b, {bool cover = true}) {
    if (cover) {
      pass.setTexture(
        'cover_texture',
        _world.coverKnown ? _world.cover! : defaults.white,
        sampler: GpuSampler.nearestClamp,
      );
    }
    pass
      ..setTexture(
        'shadow_texture',
        b.shadowMap,
        sampler: GpuSampler.nearestClamp,
      )
      ..setTexture(
        'light_shadow_texture',
        b.lightShadowMap,
        sampler: GpuSampler.nearestClamp,
      )
      ..setTexture('light_data', b.lightData, sampler: GpuSampler.nearestClamp)
      ..setTexture(
        'contact_texture',
        b.contact,
        sampler: GpuSampler.nearestClamp,
      )
      ..setTexture(
        'environment_texture',
        b.environment,
        sampler: GpuSampler.linearClamp,
      )
      ..setTexture(
        'sky_noise',
        _world.sky ?? defaults.white,
        sampler: GpuSampler.linearRepeat,
      );
  }
}

/// The sky's picture: it goes all round.
const GpuSampler _allRound = GpuSampler(addressU: GpuAddress.repeat);
