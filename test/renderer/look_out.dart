import 'dart:io';
import 'dart:typed_data';

import 'package:just_graphics_engine/testing.dart';

/// To look at: with LOOK_OUT set to a folder, [pixels] as a PPM file there.
void keep(String name, RgbaPixels pixels) {
  const set = String.fromEnvironment('LOOK_OUT');
  final out = set.isEmpty ? Platform.environment['LOOK_OUT'] : set;
  if (out == null) return;
  final b = BytesBuilder()
    ..add('P6 ${pixels.width} ${pixels.height} 255\n'.codeUnits);
  for (var y = 0; y < pixels.height; y++) {
    for (var x = 0; x < pixels.width; x++) {
      b.add(pixels.at(x, y).sublist(0, 3));
    }
  }
  File('$out/$name.ppm').writeAsBytesSync(b.toBytes());
}

/// [keep] for RGBA8 bytes [width] wide, their alpha as a grey picture.
void keepRgba(String name, Uint8List bytes, int width) {
  final out = Platform.environment['LOOK_OUT'];
  if (out == null) return;
  final height = bytes.length ~/ 4 ~/ width;
  final colour = BytesBuilder()..add('P6 $width $height 255\n'.codeUnits);
  final alpha = BytesBuilder()..add('P6 $width $height 255\n'.codeUnits);
  for (var i = 0; i < bytes.length; i += 4) {
    colour.add(bytes.sublist(i, i + 3));
    alpha.add([bytes[i + 3], bytes[i + 3], bytes[i + 3]]);
  }
  File('$out/$name.ppm').writeAsBytesSync(colour.toBytes());
  File('$out/${name}_a.ppm').writeAsBytesSync(alpha.toBytes());
}
