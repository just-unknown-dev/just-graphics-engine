import 'dart:ffi';

import 'package:meta/meta.dart';

/// Whether Flutter gives its OpenGL ES context up after every frame here,
/// by the Android system properties [property] reads: on Android 10 and
/// older with MediaTek's MT6762 and MT6765 (Helio P22 and P35), whose
/// driver crashes otherwise. The same rule as Flutter's own
/// `ShouldClearContextBetweenFrames` (android_surface_gl_impeller.cc).
///
/// No pipeline can be made there: the raster thread never holds the context
/// when Flutter GPU asks it to (see `GlContextGate`).
@internal
bool dropsContextBetweenFrames([
  String Function(String name) property = androidProperty,
]) {
  final sdk = int.tryParse(property('ro.build.version.sdk')) ?? 0;
  if (sdk == 0 || sdk > 29) return false;
  bool affected(String name) {
    final platform = property(name).toLowerCase();
    return platform.startsWith('mt6762') || platform.startsWith('mt6765');
  }

  return affected('ro.board.platform') ||
      affected('ro.vendor.mediatek.platform');
}

/// The Android system property [name], or an empty string when it is not
/// set or can't be read.
@internal
String androidProperty(String name) {
  const maxLength = 92; // PROP_VALUE_MAX
  try {
    final libc = DynamicLibrary.open('libc.so');
    final calloc = libc
        .lookupFunction<
          Pointer<Uint8> Function(Size, Size),
          Pointer<Uint8> Function(int, int)
        >('calloc');
    final free = libc
        .lookupFunction<
          Void Function(Pointer<Uint8>),
          void Function(Pointer<Uint8>)
        >('free');
    final get = libc
        .lookupFunction<
          Int32 Function(Pointer<Uint8>, Pointer<Uint8>),
          int Function(Pointer<Uint8>, Pointer<Uint8>)
        >('__system_property_get');
    final key = calloc(name.length + 1, 1);
    final value = calloc(maxLength, 1);
    try {
      if (key == nullptr || value == nullptr) return '';
      key.asTypedList(name.length).setAll(0, name.codeUnits);
      final length = get(key, value);
      return length <= 0 ? '' : String.fromCharCodes(value.asTypedList(length));
    } finally {
      free(key);
      free(value);
    }
  } on Object {
    return '';
  }
}
