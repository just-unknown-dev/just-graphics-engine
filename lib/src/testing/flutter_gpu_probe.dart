import 'dart:async';

import 'package:flutter_gpu/gpu.dart' as gpu;

/// Why the GPU can't be drawn with here, or null when it can.
///
/// Tests that render call this first and skip when it returns a reason, so a
/// plain `flutter test` stays green. Run them with
/// `flutter test --enable-impeller --enable-flutter-gpu --tags gpu`, or in a
/// browser with `flutter test --platform chrome --tags gpu`.
String? gpuUnavailableReason() {
  try {
    gpu.gpuContext;
    return null;
  } on Object catch (e) {
    return '$e';
  }
}

/// Submits [commandBuffer] and completes once the GPU has finished it.
///
/// Reading an image back straight after `submit()` can return stale or empty
/// pixels (seen on the OpenGL ES backend). Waiting for completion first makes
/// readback reliable. Completes with false if the GPU reports a failure, and
/// throws a [TimeoutException] after [timeout]. Not on the web, which has no
/// Flutter GPU.
Future<bool> submitAndWait(
  gpu.CommandBuffer commandBuffer, {
  Duration timeout = const Duration(seconds: 5),
}) {
  final done = Completer<bool>();
  commandBuffer.submit(completionCallback: done.complete);
  return done.future.timeout(timeout);
}
