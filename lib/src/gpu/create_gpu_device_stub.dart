import 'gpu_device.dart';

/// Where there is neither Flutter GPU nor WebGL: always null, with the
/// reason given to [onUnsupported].
GpuDevice? createGpuDevice({void Function(String reason)? onUnsupported}) {
  onUnsupported?.call(
    'There is neither Flutter GPU nor WebGL 2 on this platform.',
  );
  return null;
}
