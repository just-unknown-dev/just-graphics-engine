// Every GPU test of the package, as an app for the browser: tests run
// themselves where no test runner does, and print how they went to the
// browser's console.
//   flutter build web -t integration_test/web_gpu_tests.dart
// then serve build/web and open it (add --wasm for a WebAssembly build,
// --debug to check WebGL for errors after every submission).
import 'package:flutter_test/flutter_test.dart';

import '../../test/gpu/device_test.dart' as device;
import '../../test/renderer/cooked_gpu_test.dart' as cooked;
import '../../test/renderer/editor_views_gpu_test.dart' as editor_views;
import '../../test/renderer/far_depth_gpu_test.dart' as far_depth;
import '../../test/renderer/finish_gpu_test.dart' as finish;
import '../../test/renderer/ibl_gpu_test.dart' as ibl;
import '../../test/renderer/impostor_gpu_test.dart' as impostor;
import '../../test/renderer/lights_gpu_test.dart' as lights;
import '../../test/renderer/look_gpu_test.dart' as look;
import '../../test/renderer/packed_textures_gpu_test.dart' as packed_textures;
import '../../test/renderer/particles_gpu_test.dart' as particles;
import '../../test/renderer/projected_decals_gpu_test.dart' as projected_decals;
import '../../test/renderer/renderer_test.dart' as renderer;
import '../../test/renderer/scene_3d_view_gpu_test.dart' as scene_3d_view;
import '../../test/renderer/skinning_gpu_test.dart' as skinning;
import '../../test/renderer/srgb_gpu_test.dart' as srgb;
import '../../test/renderer/texture_streaming_gpu_test.dart'
    as texture_streaming;
import '../../test/renderer/world_gpu_test.dart' as world;

void main() {
  group('device_test.dart', device.main);
  group('cooked_gpu_test.dart', cooked.main);
  group('editor_views_gpu_test.dart', editor_views.main);
  group('far_depth_gpu_test.dart', far_depth.main);
  group('finish_gpu_test.dart', finish.main);
  group('ibl_gpu_test.dart', ibl.main);
  group('impostor_gpu_test.dart', impostor.main);
  group('lights_gpu_test.dart', lights.main);
  group('look_gpu_test.dart', look.main);
  group('packed_textures_gpu_test.dart', packed_textures.main);
  group('particles_gpu_test.dart', particles.main);
  group('projected_decals_gpu_test.dart', projected_decals.main);
  group('renderer_test.dart', renderer.main);
  group('scene_3d_view_gpu_test.dart', scene_3d_view.main);
  group('skinning_gpu_test.dart', skinning.main);
  group('srgb_gpu_test.dart', srgb.main);
  group('texture_streaming_gpu_test.dart', texture_streaming.main);
  group('world_gpu_test.dart', world.main);
}
