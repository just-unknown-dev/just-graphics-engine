import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:meta/meta.dart';

import 'gpu_device.dart';

/// A texture whose pixels can be read without an image in between (WebGL's).
@internal
abstract interface class ReadableGpuTexture implements GpuTexture {
  /// Its pixels as RGBA bytes, rows from the top, or null when they can't
  /// be read.
  Uint8List? readRgba();
}

/// [texture]'s pixels as RGBA bytes, rows from the top, or null when they
/// can't be read. Wait for the commands that draw it first.
@internal
Future<Uint8List?> readBack(GpuTexture texture) async {
  if (texture is ReadableGpuTexture) return texture.readRgba();
  final image = texture.toImage();
  try {
    return await readImage(image);
  } finally {
    image.dispose();
  }
}

/// [image]'s pixels as RGBA bytes, rows from the top, or null when they
/// can't be read.
///
/// They are read from a picture [image] is drawn into, not from [image]
/// itself. Flutter reads a texture's image on another thread, with an
/// OpenGL ES context of its own, which may not see what the raster thread
/// has drawn yet: on Android it read back as zeros. A picture is drawn and
/// read on the raster thread itself.
@internal
Future<Uint8List?> readImage(ui.Image image) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImage(
    image,
    ui.Offset.zero,
    ui.Paint()
      ..blendMode = ui.BlendMode.src
      ..filterQuality = ui.FilterQuality.none,
  );
  final picture = recorder.endRecording();
  try {
    final copy = await picture.toImage(image.width, image.height);
    try {
      final data = await copy.toByteData(format: ui.ImageByteFormat.rawRgba);
      return data?.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      copy.dispose();
    }
  } finally {
    picture.dispose();
  }
}
