import '../gpu/gpu.dart' show createGpuDevice;

/// Why the GPU can't be drawn with here, or null when it can.
///
/// Tests that render call this first and skip when it returns a reason. This
/// is the web's: it asks for WebGL 2.
String? gpuUnavailableReason() {
  String? reason;
  final device = createGpuDevice(onUnsupported: (r) => reason = r);
  return device == null ? reason ?? 'No GPU device.' : null;
}
