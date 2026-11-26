import 'dart:typed_data';

import '../gpu/gpu_device.dart';

/// Floats per particle in a [ParticleDraw3D]'s [ParticleDraw3D.data]:
///
/// | Floats | What |
/// |---|---|
/// | 0–3 | centre (world, engine axes), then width (metres) |
/// | 4–7 | axis (world), then height (metres): for [ParticleQuadFacing.stretched] the tail — its way and length; for [ParticleQuadFacing.flat] the normal of the plane it lies in |
/// | 8–11 | colour: linear RGB premultiplied by alpha (and as bright as wanted, above 1 for bloom), then alpha — 0 for light added |
/// | 12–15 | the texture's rectangle: u0, v0, u1, v1 |
/// | 16–19 | turn (radians, about the facing), then [ParticleQuadFacing] index, then softness (metres it fades over before what is behind it; 0 for none — see [ParticleDraw3D.soft]), then one unused |
const int kParticleFloats = 20;

/// Which way a particle's quad faces, as the index written at float 17.
enum ParticleQuadFacing {
  /// At the camera, turned by the particle's turn.
  billboard,

  /// At the camera, long along its axis: the head at its centre, the tail
  /// behind it as long as the axis.
  stretched,

  /// Lying in the plane its axis is the normal of, turned in it.
  flat,
}

/// Particles drawn in one instanced call: camera-facing (or stretched, or
/// flat) quads, each [kParticleFloats] floats of [data], all with one
/// texture ([texture], or the renderer's built-in sprites when null) and
/// blended premultiplied — so light added (alpha 0) and smoke laid over
/// draw together, in the order they are written: write them back to front.
///
/// Drawn after the scene's transparent meshes, tested against the depth but
/// not writing it, into the HDR target (bright particles bloom).
final class ParticleDraw3D {
  /// An empty draw.
  ParticleDraw3D();

  /// The particles, [kParticleFloats] each; [count] of them used.
  Float32List data = Float32List(0);

  /// How many particles of [data] are drawn.
  int count = 0;

  /// What they are drawn with: an RGBA texture (straight alpha), or null
  /// for the renderer's built-in sprites (`ParticleAtlasData`).
  GpuTexture? texture;

  /// Whether a particle in it has a softness (float 18): the renderer then
  /// draws the scene's depth once more, for them to fade against
  /// (`Renderer3D.softParticles`).
  bool soft = false;

  /// Makes room for [particles] particles, keeping what is written.
  void reserve(int particles) {
    final need = particles * kParticleFloats;
    if (data.length >= need) return;
    var length = data.isEmpty ? 256 * kParticleFloats : data.length;
    while (length < need) {
      length *= 2;
    }
    data = Float32List(length)..setAll(0, data);
  }
}

/// Floats per vertex in a [ParticleRibbonDraw3D]: the position (world),
/// the texture coordinate (u across the strip, v along it), then the
/// colour — linear RGB premultiplied by alpha, then alpha (0 for light
/// added), as a particle's.
const int kRibbonVertexFloats = 9;

/// Strips drawn in one call: particle trails, built on the CPU as
/// triangles ([kRibbonVertexFloats] floats a vertex, three a triangle, six
/// a segment), all with one texture ([texture], or the built-in sprites
/// when null), blended premultiplied as particles are, in the order
/// written.
///
/// Drawn in the particle pass before the particles themselves (a trail
/// lies under the spark that leaves it), tested against the depth and not
/// writing it.
final class ParticleRibbonDraw3D {
  /// An empty draw.
  ParticleRibbonDraw3D();

  /// The vertices, [kRibbonVertexFloats] each; [vertexCount] of them used.
  Float32List data = Float32List(0);

  /// How many vertices of [data] are drawn: three a triangle.
  int vertexCount = 0;

  /// What they are drawn with, as [ParticleDraw3D.texture].
  GpuTexture? texture;

  /// Makes room for [vertices] vertices, keeping what is written.
  void reserve(int vertices) {
    final need = vertices * kRibbonVertexFloats;
    if (data.length >= need) return;
    var length = data.isEmpty ? 1536 * kRibbonVertexFloats : data.length;
    while (length < need) {
      length *= 2;
    }
    data = Float32List(length)..setAll(0, data);
  }
}
